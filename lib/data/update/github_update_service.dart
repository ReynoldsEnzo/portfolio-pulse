import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/config/build_config.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/security/native_bridge.dart';

class GitHubReleaseInfo {
  final String tagName;
  final String version;
  final String title;
  final String releaseNotes;
  final String htmlUrl;
  final String? apkAssetName;
  final String? apkDownloadUrl;
  final int? apkSizeBytes;
  final String? sha256SumsUrl;
  final bool isUpdateAvailable;

  GitHubReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.releaseNotes,
    required this.htmlUrl,
    this.apkAssetName,
    this.apkDownloadUrl,
    this.apkSizeBytes,
    this.sha256SumsUrl,
    required this.isUpdateAvailable,
  });
}

/// Checks GitHub Releases for newer versions of Portfolio Pulse, downloads the
/// ABI-matched APK over HTTPS from strictly pinned repository release URLs,
/// computes its SHA-256 in streaming O(1) RAM into a unique temp file,
/// strictly enforces fail-closed checksum & version downgrade verification,
/// atomically renames the verified APK, cleans up stale APKs, and invokes
/// the native Android package installer.
class GitHubUpdateService {
  /// Fallback version (used on non-Android platforms or tests); on Android,
  /// [getInstalledVersion] dynamically reads PackageManager's `versionName`.
  static const String currentVersion = '1.13.0';
  static const String repoOwner = String.fromEnvironment(
    'GITHUB_REPO_OWNER',
    defaultValue: 'ReynoldsEnzo',
  );
  static const String repoName = String.fromEnvironment(
    'GITHUB_REPO_NAME',
    defaultValue: 'portfolio-pulse',
  );
  /// Optional compile-time pinned SHA-256 signing certificate fingerprint of the
  /// official release keystore (injected by `.github/workflows/release.yml` via
  /// `--dart-define=RELEASE_SIGNING_CERT_SHA256=...`).
  static const String pinnedReleaseSigningCertSha256 = String.fromEnvironment(
    'RELEASE_SIGNING_CERT_SHA256',
    defaultValue: '',
  );
  static const String apkSubdirName = 'apk_updates';
  static const int maxApkBytes = 250 * 1024 * 1024; // 250 MB safety cap
  static const int maxMetadataBytes = 5 * 1024 * 1024; // 5 MB JSON / SHA256SUMS cap
  static const int maxRedirects = 5;
  static const Duration streamChunkTimeout = Duration(seconds: 30);
  static const Duration totalDownloadTimeout = Duration(minutes: 5);

  static final Random _secureRandom = Random.secure();

  final http.Client _http;
  final PlatformBridge? platform;
  final Directory? cacheDirOverride;
  final int _maxApkBytes;
  final Duration _streamChunkTimeout;
  final Duration _totalDownloadTimeout;
  final String _expectedSigningCertSha256;

  GitHubUpdateService({
    http.Client? httpClient,
    this.platform,
    this.cacheDirOverride,
    int? maxApkBytes,
    Duration? streamChunkTimeout,
    Duration? totalDownloadTimeout,
    String? expectedSigningCertSha256,
  })  : _http = httpClient ?? http.Client(),
        _maxApkBytes = maxApkBytes ?? GitHubUpdateService.maxApkBytes,
        _streamChunkTimeout = streamChunkTimeout ?? GitHubUpdateService.streamChunkTimeout,
        _totalDownloadTimeout = totalDownloadTimeout ?? GitHubUpdateService.totalDownloadTimeout,
        _expectedSigningCertSha256 = expectedSigningCertSha256 ?? pinnedReleaseSigningCertSha256;

  void close() => _http.close();

  static bool _isRedirectStatus(int code) =>
      code == 301 || code == 302 || code == 303 || code == 307 || code == 308;

  /// Returns `true` only for official GitHub release/API/CDN hosts.
  static bool isAllowedUpdateHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty) return false;
    return h == 'github.com' ||
        h.endsWith('.github.com') ||
        h == 'githubusercontent.com' ||
        h.endsWith('.githubusercontent.com');
  }

  /// Returns `true` only for official GitHub Release asset CDN hosts that
  /// `https://github.com/<owner>/<repo>/releases/download/...` redirects to.
  static bool isAllowedReleaseCdnHost(String host) {
    final h = host.trim().toLowerCase();
    return h == 'objects.githubusercontent.com' ||
        h == 'release-assets.githubusercontent.com' ||
        h == 'github-releases.githubusercontent.com';
  }

  /// Validates that [uri] uses HTTPS, has no embedded credentials, and targets an
  /// allowlisted GitHub domain.
  static bool isAllowedUpdateUri(Uri uri) {
    return uri.scheme.toLowerCase() == 'https' &&
        isAllowedUpdateHost(uri.host) &&
        uri.userInfo.isEmpty;
  }

  /// Strictly pins initial release download URLs (`apkDownloadUrl`, `sha256SumsUrl`)
  /// to `https://github.com/<owner>/<repo>/releases/download/<tag>/<asset>`, rejecting
  /// arbitrary hosts, other GitHub repositories, `raw.githubusercontent.com`, embedded
  /// credentials, non-443 ports, query/fragment smuggling, and path-traversal or
  /// encoded-separator tricks.
  static bool isAllowedReleaseDownloadUri(
    Uri uri, {
    String owner = repoOwner,
    String repo = repoName,
  }) {
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.host.toLowerCase() != 'github.com') return false;
    if (uri.hasPort && uri.port != 443) return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasQuery || uri.hasFragment) return false;

    final rawPath = uri.path;
    if (rawPath.contains('\\')) return false;
    final lowerRawPath = rawPath.toLowerCase();
    if (lowerRawPath.contains('%2f') ||
        lowerRawPath.contains('%5c') ||
        lowerRawPath.contains('%2e')) {
      return false;
    }
    final rawSegments = rawPath.split('/').where((s) => s.isNotEmpty).toList();
    if (rawSegments.any((s) => s == '.' || s == '..')) {
      return false;
    }

    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs.length != 6) return false;
    if (segs.any((s) => s == '.' || s == '..')) return false;
    if (segs[0].toLowerCase() != owner.toLowerCase()) return false;
    if (segs[1].toLowerCase() != repo.toLowerCase()) return false;
    if (segs[2] != 'releases' || segs[3] != 'download') return false;
    if (segs[4].isEmpty || segs[5].isEmpty) return false;
    return true;
  }

  static void _validateUpdateUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'Security: redirect to non-HTTPS URL rejected.',
      );
    }
    if (uri.userInfo.isNotEmpty || !isAllowedUpdateHost(uri.host)) {
      throw FormatException(
        'Security: disallowed update host (${uri.host}).',
      );
    }
  }

  static void _validateReleaseDownloadUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'Security: non-HTTPS release download URL rejected.',
      );
    }
    if (!isAllowedReleaseDownloadUri(uri)) {
      throw FormatException(
        'Security: release download URL must belong to https://github.com/$repoOwner/$repoName/releases/download/ (got ${uri.host}${uri.path}).',
      );
    }
  }

  static void _validateReleaseRedirectUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'Security: redirect to non-HTTPS URL rejected.',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      throw const FormatException(
        'Security: redirect with embedded credentials rejected.',
      );
    }
    if (isAllowedReleaseDownloadUri(uri)) {
      return;
    }
    if (isAllowedReleaseCdnHost(uri.host) && (!uri.hasPort || uri.port == 443)) {
      return;
    }
    throw FormatException(
      'Security: disallowed release redirect destination (${uri.host}${uri.path}).',
    );
  }

  static bool _isSameOrigin(Uri a, Uri b) =>
      a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
      a.host.toLowerCase() == b.host.toLowerCase() &&
      a.port == b.port;

  static Future<void> _abortStream(http.ByteStream stream) async {
    try {
      final sub = stream.listen((_) {}, onError: (_, _) {});
      await sub.cancel();
    } catch (_) {}
  }

  /// Sends an HTTPS GET request while manually validating every redirect hop:
  /// - Blocks HTTPS -> HTTP downgrades
  /// - When [strictReleaseDownload] is `true`, pins hop 0 to
  ///   `https://github.com/$repoOwner/$repoName/releases/download/...` and
  ///   restricts redirects strictly to the same repo release path or official
  ///   GitHub release asset CDN hosts (`objects.githubusercontent.com`, etc.)
  /// - Strips caller-supplied headers whenever a redirect crosses origin
  Future<http.StreamedResponse> _sendHttpsGetFollowingRedirects(
    Uri initialUri, {
    Map<String, String>? headers,
    Duration requestTimeout = const Duration(seconds: 30),
    bool strictReleaseDownload = false,
  }) async {
    Uri currentUri = initialUri;
    Map<String, String>? activeHeaders =
        (headers != null && headers.isNotEmpty) ? Map<String, String>.of(headers) : null;

    for (int hop = 0; hop <= maxRedirects; hop++) {
      if (strictReleaseDownload) {
        if (hop == 0) {
          _validateReleaseDownloadUri(currentUri);
        } else {
          _validateReleaseRedirectUri(currentUri);
        }
      } else {
        _validateUpdateUri(currentUri);
      }
      final req = http.Request('GET', currentUri)..followRedirects = false;
      if (activeHeaders != null && activeHeaders.isNotEmpty) {
        req.headers.addAll(activeHeaders);
      }
      final streamed = await _http.send(req).timeout(requestTimeout);
      if (!_isRedirectStatus(streamed.statusCode)) {
        return streamed;
      }

      await _abortStream(streamed.stream);

      final location = streamed.headers['location']?.trim();
      if (location == null || location.isEmpty) {
        throw const FormatException(
          'Security: HTTP redirect missing a valid Location header.',
        );
      }
      if (hop == maxRedirects) {
        throw const FormatException(
          'Security: too many redirects while downloading update.',
        );
      }
      final nextUri = currentUri.resolve(location);
      if (strictReleaseDownload) {
        _validateReleaseRedirectUri(nextUri);
      } else {
        _validateUpdateUri(nextUri);
      }
      if (!_isSameOrigin(currentUri, nextUri)) {
        activeHeaders = null;
      }
      currentUri = nextUri;
    }
    throw const FormatException(
      'Security: too many redirects while downloading update.',
    );
  }

  Future<String> _readBoundedText(
    http.StreamedResponse streamed, {
    int maxBytes = maxMetadataBytes,
  }) async {
    final builder = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(_totalDownloadTimeout);
    int received = 0;
    final iterator = StreamIterator(streamed.stream.timeout(_streamChunkTimeout));
    try {
      while (await iterator.moveNext()) {
        final chunk = iterator.current;
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('Download timed out.', _totalDownloadTimeout);
        }
        received += chunk.length;
        if (received > maxBytes) {
          throw const FormatException('GitHub response exceeded safety limit.');
        }
        builder.add(chunk);
      }
    } finally {
      try {
        await iterator.cancel();
      } catch (_) {}
    }
    return utf8.decode(builder.toBytes(), allowMalformed: true);
  }

  /// Sanitizes a release version tag so it can never inject path separators or `..`.
  static String sanitizeVersionForFilename(String version) {
    final clean = version
        .replaceAll('..', '_')
        .replaceAll(RegExp(r'[^0-9A-Za-z._\-]'), '_');
    return clean.isEmpty ? 'latest' : clean;
  }

  static final RegExp _sha256HexRe = RegExp(r'^[0-9a-f]{64}$');

  /// Normalizes an optional SHA-256 certificate fingerprint (stripping `:` and
  /// whitespace, lowercasing) and rejects non-empty malformed values fail-closed.
  static String? normalizeSigningCertSha256(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final cleaned = raw.replaceAll(':', '').replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (!_sha256HexRe.hasMatch(cleaned)) {
      throw const FormatException(
        'Security: malformed RELEASE_SIGNING_CERT_SHA256 certificate fingerprint.',
      );
    }
    return cleaned;
  }

  static Future<String> getInstalledVersion() async {
    final nativeVer = await NativeBridge.getAppVersion();
    if (nativeVer != null && nativeVer.trim().isNotEmpty) {
      return nativeVer.trim();
    }
    return currentVersion;
  }

  Future<String> _resolveInstalledVersion(String? overrideCurrentVersion) async {
    if (overrideCurrentVersion != null && overrideCurrentVersion.trim().isNotEmpty) {
      return overrideCurrentVersion.trim();
    }
    final bridge = platform ?? NativeBridge.bridge;
    final nativeVer = await bridge.getAppVersion();
    if (nativeVer != null && nativeVer.trim().isNotEmpty) {
      return nativeVer.trim();
    }
    return currentVersion;
  }

  static final RegExp _digitsOnlyRe = RegExp(r'^[0-9]+$');

  /// Compares two SemVer 2.0.0 version strings (e.g., `"v1.11.0"` vs `"1.11.0-beta.1"`).
  /// Returns > 0 if [a] > [b], 0 if equal, < 0 if [a] < [b].
  ///
  /// Build metadata (`+...`) is ignored. Pre-release identifiers (`-alpha`, `-beta.1`,
  /// `-rc.2`, etc.) have strictly lower precedence than the corresponding stable release,
  /// and numeric pre-release identifiers are compared numerically (`beta.2 < beta.10`).
  static int compareVersions(String a, String b) {
    ({List<int> core, List<String> preRelease}) parse(String v) {
      final noMeta = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
      final dashIdx = noMeta.indexOf('-');
      final coreStr = dashIdx >= 0 ? noMeta.substring(0, dashIdx) : noMeta;
      final preStr = dashIdx >= 0 ? noMeta.substring(dashIdx + 1).trim() : '';
      final core = coreStr.split('.').map((part) => int.tryParse(part) ?? 0).toList();
      final pre = preStr.isEmpty
          ? const <String>[]
          : preStr.split('.').where((part) => part.isNotEmpty).toList();
      return (core: core, preRelease: pre);
    }

    final pa = parse(a);
    final pb = parse(b);
    final coreLen = pa.core.length > pb.core.length ? pa.core.length : pb.core.length;
    for (int i = 0; i < coreLen; i++) {
      final va = i < pa.core.length ? pa.core[i] : 0;
      final vb = i < pb.core.length ? pb.core[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }

    final aPre = pa.preRelease;
    final bPre = pb.preRelease;
    if (aPre.isEmpty && bPre.isEmpty) return 0;
    if (aPre.isEmpty) return 1; // Stable > pre-release
    if (bPre.isEmpty) return -1; // Pre-release < stable

    final minLen = aPre.length < bPre.length ? aPre.length : bPre.length;
    for (int i = 0; i < minLen; i++) {
      final idA = aPre[i];
      final idB = bPre[i];
      if (idA == idB) continue;
      final aNum = _digitsOnlyRe.hasMatch(idA);
      final bNum = _digitsOnlyRe.hasMatch(idB);
      if (aNum && bNum) {
        final cmp = BigInt.parse(idA).compareTo(BigInt.parse(idB));
        if (cmp != 0) return cmp;
      } else if (aNum != bNum) {
        // SemVer 2.0.0: numeric identifiers always have lower precedence than non-numeric.
        return aNum ? -1 : 1;
      } else {
        return idA.compareTo(idB);
      }
    }
    return aPre.length.compareTo(bPre.length);
  }

  /// Parses `SHA256SUMS.txt` content (`<hex>  <filename>`) into a map filename -> lowercase sha256.
  static Map<String, String> parseSha256Sums(String content) {
    final map = <String, String>{};
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final match = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$').firstMatch(trimmed);
      if (match != null) {
        map[match.group(2)!.trim()] = match.group(1)!.toLowerCase();
      }
    }
    return map;
  }

  static const List<String> _knownSimpleAbiTokens = [
    'armeabi',
    'arm-v7a',
    'arm_v7a',
    'armv7a',
    'arm64',
    'armv7',
    'armv8',
    'aarch64',
    'x86',
    'x64',
    'amd64',
    'i386',
    'i686',
    'mips64',
    'mips',
    'riscv64',
  ];

  // Compound ABI tokens that contain an internal `-` or `_` separator.
  // Matched first on `[^a-z0-9]` boundaries and masked out before matching
  // shorter tokens so `_` acts as a normal filename boundary (e.g.,
  // `app_arm64-v8a.apk`, `app_universal.apk`) while `x86` never matches inside
  // `x86_64` / `x86-64` and `armeabi` never matches inside `armeabi-v7a`.
  static final RegExp _compoundAbiTokenPattern = RegExp(
    r'(?<![a-z0-9])(arm64[-_]v8a|armeabi[-_]v7a|x86[-_]64)(?![a-z0-9])',
  );

  static final RegExp _knownSimpleAbiTokenPattern = RegExp(
    '(?<![a-z0-9])(?:${_knownSimpleAbiTokens.map(RegExp.escape).join('|')})(?![a-z0-9])',
  );

  static String? _canonicalCompoundAbi(String lowerToken) {
    switch (lowerToken) {
      case 'arm64-v8a':
      case 'arm64_v8a':
        return 'arm64-v8a';
      case 'armeabi-v7a':
      case 'armeabi_v7a':
        return 'armeabi-v7a';
      case 'x86_64':
      case 'x86-64':
        return 'x86_64';
      default:
        return null;
    }
  }

  static bool _matchesAssetToken(String lowerName, String lowerToken) {
    if (lowerToken.isEmpty) return false;
    final canonicalCompound = _canonicalCompoundAbi(lowerToken);
    if (canonicalCompound != null) {
      for (final match in _compoundAbiTokenPattern.allMatches(lowerName)) {
        if (_canonicalCompoundAbi(match.group(1)!) == canonicalCompound) {
          return true;
        }
      }
      return false;
    }
    final maskedName = lowerName.replaceAll(_compoundAbiTokenPattern, ' ');
    final pattern = RegExp('(?<![a-z0-9])${RegExp.escape(lowerToken)}(?![a-z0-9])');
    return pattern.hasMatch(maskedName);
  }

  static bool _hasAnyKnownAbiToken(String lowerName) {
    return _compoundAbiTokenPattern.hasMatch(lowerName) ||
        _knownSimpleAbiTokenPattern.hasMatch(lowerName);
  }

  /// Selects the best APK asset matching [deviceAbi] on exact token boundaries
  /// (so `x86` never matches `x86_64`), filtered to match the build flavor
  /// ([foss] vs. standard) so standard builds never accidentally downgrade to
  /// a FOSS APK (or vice versa). Falls back only to a `universal` APK or a
  /// single untagged APK with no architecture qualifier. Returns `null` when
  /// no compatible APK exists instead of picking an incompatible ABI.
  static Map<String, dynamic>? selectBestApkAsset(
    List<Map<String, dynamic>> assets,
    String deviceAbi, {
    bool foss = false,
  }) {
    final apks = assets.where((a) {
      final name = (a['name'] as String? ?? '').toLowerCase();
      if (!name.endsWith('.apk')) return false;
      return _matchesAssetToken(name, 'foss') == foss;
    }).toList();
    if (apks.isEmpty) return null;

    final targetAbi = deviceAbi.trim().toLowerCase();
    if (targetAbi.isNotEmpty) {
      for (final a in apks) {
        final name = (a['name'] as String).toLowerCase();
        if (_matchesAssetToken(name, targetAbi)) return a;
      }
    }
    for (final a in apks) {
      final name = (a['name'] as String).toLowerCase();
      if (_matchesAssetToken(name, 'universal')) return a;
    }
    if (apks.length == 1) {
      final onlyName = (apks.first['name'] as String).toLowerCase();
      if (!_hasAnyKnownAbiToken(onlyName)) {
        return apks.first;
      }
    }
    return null;
  }

  Future<GitHubReleaseInfo> checkForUpdate({String? overrideCurrentVersion}) async {
    final installedVersion = await _resolveInstalledVersion(overrideCurrentVersion);
    final uri = Uri.parse(
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest',
    );
    final streamed = await _sendHttpsGetFollowingRedirects(
      uri,
      headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'PortfolioPulse/$installedVersion',
      },
      requestTimeout: const Duration(seconds: 15),
    );

    if (streamed.statusCode != 200) {
      await _abortStream(streamed.stream);
      throw Exception('Impossible de contacter GitHub (HTTP ${streamed.statusCode})');
    }

    final body = await _readBoundedText(streamed);
    final json = jsonDecode(body) as Map<String, dynamic>;
    final tag = (json['tag_name'] as String? ?? '').trim();
    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    final assets = (json['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    final abi = await (platform ?? NativeBridge.bridge).getDeviceAbi();
    final apkAsset = selectBestApkAsset(assets, abi, foss: kIsFossBuild);
    final shaAsset = assets
        .where((a) => (a['name'] as String? ?? '').toUpperCase() == 'SHA256SUMS.TXT')
        .firstOrNull;

    final hasUpdate = compareVersions(version, installedVersion) > 0;

    return GitHubReleaseInfo(
      tagName: tag,
      version: version,
      title: (json['name'] as String? ?? tag).trim(),
      releaseNotes: (json['body'] as String? ?? '').trim(),
      htmlUrl: json['html_url'] as String? ??
          'https://github.com/$repoOwner/$repoName/releases',
      apkAssetName: apkAsset?['name'] as String?,
      apkDownloadUrl: apkAsset?['browser_download_url'] as String?,
      apkSizeBytes: (apkAsset?['size'] as num?)?.toInt(),
      sha256SumsUrl: shaAsset?['browser_download_url'] as String?,
      isUpdateAvailable: hasUpdate,
    );
  }

  /// Cleans up stale APK and partial download files in [updatesDir], preserving
  /// only [keepFileName] when provided.
  Future<void> _cleanupStaleUpdates(Directory updatesDir, {String? keepFileName}) async {
    try {
      await for (final entity in updatesDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (keepFileName != null && name == keepFileName) continue;
        try {
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Downloads the release APK from strictly pinned repository release URLs,
  /// rejects version downgrades/reinstalls, streams SHA-256 into a unique temp
  /// file in O(1) RAM, strictly enforces fail-closed checksum verification,
  /// atomically renames only after verification, cleans up stale APKs, and
  /// launches Android's native package installer.
  Future<void> downloadVerifyAndInstall(
    GitHubReleaseInfo release, {
    required void Function(double progress, String status) onProgress,
    String? overrideCurrentVersion,
  }) async {
    final apkUrl = release.apkDownloadUrl;
    final apkName = release.apkAssetName;
    if (apkUrl == null || apkName == null) {
      throw Exception('No APK asset available in this GitHub release.');
    }
    final parsedApkUri = Uri.tryParse(apkUrl);
    if (parsedApkUri == null) {
      throw const FormatException('Security: invalid download URL.');
    }
    _validateReleaseDownloadUri(parsedApkUri);

    // 1. MANDATORY (fail-closed) SHA256SUMS.txt URL check
    final sumsUrl = release.sha256SumsUrl;
    if (sumsUrl == null) {
      throw Exception(
        'Security: SHA256SUMS.txt missing from this release. Installation refused.',
      );
    }
    final parsedSumsUri = Uri.tryParse(sumsUrl);
    if (parsedSumsUri == null) {
      throw const FormatException('Security: invalid SHA256SUMS.txt URL.');
    }
    _validateReleaseDownloadUri(parsedSumsUri);

    // 2. Bind URL tag & asset filenames to release metadata and enforce version
    // downgrade / same-version protection before any network call.
    final apkSegs = parsedApkUri.pathSegments.where((s) => s.isNotEmpty).toList();
    final sumsSegs = parsedSumsUri.pathSegments.where((s) => s.isNotEmpty).toList();
    final urlTag = apkSegs[4];
    final sumsTag = sumsSegs[4];
    final urlApkName = apkSegs[5];
    final urlSumsName = sumsSegs[5];
    if (urlTag != sumsTag ||
        urlTag != release.tagName.trim() ||
        urlApkName != apkName ||
        urlSumsName.toUpperCase() != 'SHA256SUMS.TXT') {
      throw const FormatException(
        'Security: release download URLs do not match release tag or asset metadata.',
      );
    }

    final expectedSigningCert = normalizeSigningCertSha256(_expectedSigningCertSha256);

    final installedVersion = await _resolveInstalledVersion(overrideCurrentVersion);
    if (release.version.trim().isEmpty ||
        compareVersions(release.version, installedVersion) <= 0 ||
        compareVersions(urlTag, installedVersion) <= 0) {
      throw Exception(
        'Security: refusing to install version "${release.version}" (tag "$urlTag", '
        'current version is "$installedVersion"). Downgrade or reinstall blocked.',
      );
    }

    final l10n = currentAppL10n;
    onProgress(0.02, l10n.dataUpdateFetchingSha);
    final sumStreamed = await _sendHttpsGetFollowingRedirects(
      parsedSumsUri,
      requestTimeout: const Duration(seconds: 15),
      strictReleaseDownload: true,
    );
    if (sumStreamed.statusCode != 200) {
      await _abortStream(sumStreamed.stream);
      throw Exception(
        'Security: unable to fetch SHA256SUMS.txt (HTTP ${sumStreamed.statusCode}). Installation refused.',
      );
    }
    final sumsBody = await _readBoundedText(sumStreamed, maxBytes: 1024 * 1024);
    final sums = parseSha256Sums(sumsBody);
    final expectedSha256 = sums[apkName];
    if (expectedSha256 == null || expectedSha256.length != 64) {
      throw Exception(
        'Security: no SHA-256 checksum found for $apkName. Installation refused.',
      );
    }

    // 3. Stream APK download into a unique temp file while computing SHA-256 in O(1) RAM
    onProgress(0.05, l10n.dataUpdateDownloadingFile(apkName));
    final streamed = await _sendHttpsGetFollowingRedirects(
      parsedApkUri,
      requestTimeout: const Duration(seconds: 30),
      strictReleaseDownload: true,
    );
    if (streamed.statusCode != 200) {
      await _abortStream(streamed.stream);
      throw Exception('APK download failed (HTTP ${streamed.statusCode})');
    }

    final totalBytes = streamed.contentLength ?? release.apkSizeBytes ?? 0;
    if (totalBytes > _maxApkBytes) {
      await _abortStream(streamed.stream);
      throw Exception(
        'APK exceeds size limit (> ${(_maxApkBytes / (1024 * 1024)).toStringAsFixed(0)} MB).',
      );
    }

    final cacheDir = cacheDirOverride ?? await getTemporaryDirectory();
    final updatesDir = Directory(p.join(cacheDir.path, apkSubdirName));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }
    final safeVer = sanitizeVersionForFilename(release.version);
    final nonce =
        '${DateTime.now().microsecondsSinceEpoch}_${_secureRandom.nextInt(1 << 32).toRadixString(16)}';
    final tempFile = File(p.join(updatesDir.path, 'update_${safeVer}_$nonce.apk.part'));
    final stagingApkFile = File(p.join(updatesDir.path, 'update_${safeVer}_$nonce.staging.apk'));
    final finalApkFile = File(p.join(updatesDir.path, 'update_$safeVer.apk'));

    final fileSink = tempFile.openWrite();
    final digestCapture = _SingleDigestSink();
    final shaSink = sha256.startChunkedConversion(digestCapture);
    final deadline = DateTime.now().add(_totalDownloadTimeout);
    final iterator = StreamIterator(streamed.stream.timeout(_streamChunkTimeout));

    int received = 0;
    bool downloadSucceeded = false;
    try {
      while (await iterator.moveNext()) {
        final chunk = iterator.current;
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('APK download timed out.', _totalDownloadTimeout);
        }
        received += chunk.length;
        if (received > _maxApkBytes) {
          throw Exception(
            'APK exceeds size limit (> ${(_maxApkBytes / (1024 * 1024)).toStringAsFixed(0)} MB).',
          );
        }
        fileSink.add(chunk);
        shaSink.add(chunk);
        if (totalBytes > 0) {
          final frac = (received / totalBytes).clamp(0.0, 1.0);
          onProgress(
            0.05 + frac * 0.88,
            l10n.dataUpdateDownloadingProgress(
              (frac * 100).toStringAsFixed(0),
              (received / 1048576).toStringAsFixed(1),
            ),
          );
        }
      }
      await fileSink.flush();
      shaSink.close();
      downloadSucceeded = true;
    } finally {
      try {
        await iterator.cancel();
      } catch (_) {}
      if (downloadSucceeded) {
        try {
          await fileSink.close();
        } catch (_) {
          if (await tempFile.exists()) {
            try {
              await tempFile.delete();
            } catch (_) {}
          }
          rethrow;
        }
      } else {
        try {
          await fileSink.close();
        } catch (_) {}
        if (await tempFile.exists()) {
          try {
            await tempFile.delete();
          } catch (_) {}
        }
      }
    }

    // 4. Strict fail-closed SHA-256 comparison BEFORE atomic rename
    onProgress(0.95, l10n.dataUpdateVerifyingSha);
    final actualHash = digestCapture.digest?.toString().toLowerCase();
    if (actualHash == null || actualHash != expectedSha256) {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      throw Exception(
        'Security alert: invalid SHA-256 checksum. Downloaded file deleted.',
      );
    }

    // 5. Move SHA-verified download to a staging `.apk` filename (required by Android's
    // PackageManager.getPackageArchiveInfo on API 23-36) and cryptographically verify
    // that the APK's signing certificate matches the currently installed app (and any
    // compile-time pinned release signing cert) BEFORE promoting or installing.
    try {
      await tempFile.rename(stagingApkFile.path);
    } catch (_) {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }

    final bridge = platform ?? NativeBridge.bridge;
    bool signatureVerified = false;
    Object? signatureError;
    try {
      signatureVerified = await bridge.verifyApkMatchesInstalledSignature(
        stagingApkFile.path,
        expectedCertSha256: expectedSigningCert,
      );
    } catch (e) {
      signatureError = e;
      signatureVerified = false;
    }

    if (!signatureVerified) {
      if (await stagingApkFile.exists()) {
        try {
          await stagingApkFile.delete();
        } catch (_) {}
      }
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      if (signatureError != null) {
        throw Exception(
          'Security alert: APK signing certificate verification failed '
          '($signatureError). Downloaded file deleted.',
        );
      }
      throw Exception(
        'Security alert: APK signing certificate does not match the installed app. '
        'Downloaded file deleted.',
      );
    }

    // 6. Atomically promote SHA- & signature-verified APK and clean up stale files
    try {
      await stagingApkFile.rename(finalApkFile.path);
    } catch (_) {
      if (await stagingApkFile.exists()) {
        try {
          await stagingApkFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
    await _cleanupStaleUpdates(updatesDir, keepFileName: p.basename(finalApkFile.path));

    // 7. Launch native Android installer (passing pinned cert for defense-in-depth re-check)
    onProgress(1.0, l10n.dataUpdateLaunchingInstaller);
    await bridge.installApk(
      finalApkFile.path,
      expectedCertSha256: expectedSigningCert,
    );
  }
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}
