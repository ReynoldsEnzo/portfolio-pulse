import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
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
/// ABI-matched APK over HTTPS, computes its SHA-256 in streaming O(1) RAM,
/// strictly enforces fail-closed checksum verification against `SHA256SUMS.txt`,
/// and invokes the native Android package installer.
class GitHubUpdateService {
  /// Fallback version (used on non-Android platforms or tests); on Android,
  /// [getInstalledVersion] dynamically reads PackageManager's `versionName`.
  static const String currentVersion = '1.10.6';
  static const String repoOwner = String.fromEnvironment(
    'GITHUB_REPO_OWNER',
    defaultValue: 'ReynoldsEnzo',
  );
  static const String repoName = String.fromEnvironment(
    'GITHUB_REPO_NAME',
    defaultValue: 'portfolio-pulse',
  );
  static const String apkSubdirName = 'apk_updates';
  static const int maxApkBytes = 250 * 1024 * 1024; // 250 MB safety cap
  static const int maxMetadataBytes = 5 * 1024 * 1024; // 5 MB JSON / SHA256SUMS cap
  static const int maxRedirects = 5;
  static const Duration streamChunkTimeout = Duration(seconds: 30);
  static const Duration totalDownloadTimeout = Duration(minutes: 5);

  final http.Client _http;
  final Directory? cacheDirOverride;
  final int _maxApkBytes;
  final Duration _streamChunkTimeout;
  final Duration _totalDownloadTimeout;

  GitHubUpdateService({
    http.Client? httpClient,
    this.cacheDirOverride,
    int? maxApkBytes,
    Duration? streamChunkTimeout,
    Duration? totalDownloadTimeout,
  })  : _http = httpClient ?? http.Client(),
        _maxApkBytes = maxApkBytes ?? GitHubUpdateService.maxApkBytes,
        _streamChunkTimeout = streamChunkTimeout ?? GitHubUpdateService.streamChunkTimeout,
        _totalDownloadTimeout = totalDownloadTimeout ?? GitHubUpdateService.totalDownloadTimeout;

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

  /// Validates that [uri] uses HTTPS, has no embedded credentials, and targets an
  /// allowlisted GitHub domain.
  static bool isAllowedUpdateUri(Uri uri) {
    return uri.scheme.toLowerCase() == 'https' &&
        isAllowedUpdateHost(uri.host) &&
        uri.userInfo.isEmpty;
  }

  static void _validateUpdateUri(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'Sécurité : redirection vers une URL non HTTPS refusée.',
      );
    }
    if (uri.userInfo.isNotEmpty || !isAllowedUpdateHost(uri.host)) {
      throw FormatException(
        'Sécurité : domaine non autorisé pour la mise à jour (${uri.host}).',
      );
    }
  }

  static bool _isSameOrigin(Uri a, Uri b) =>
      a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
      a.host.toLowerCase() == b.host.toLowerCase() &&
      a.port == b.port;

  /// Sends an HTTPS GET request while manually validating every redirect hop:
  /// - Blocks HTTPS -> HTTP downgrades
  /// - Enforces an allowlist of official GitHub domains on initial & redirected hops
  /// - Strips caller-supplied headers whenever a redirect crosses origin
  Future<http.StreamedResponse> _sendHttpsGetFollowingRedirects(
    Uri initialUri, {
    Map<String, String>? headers,
    Duration requestTimeout = const Duration(seconds: 30),
  }) async {
    Uri currentUri = initialUri;
    Map<String, String>? activeHeaders =
        (headers != null && headers.isNotEmpty) ? Map<String, String>.of(headers) : null;

    for (int hop = 0; hop <= maxRedirects; hop++) {
      _validateUpdateUri(currentUri);
      final req = http.Request('GET', currentUri)..followRedirects = false;
      if (activeHeaders != null && activeHeaders.isNotEmpty) {
        req.headers.addAll(activeHeaders);
      }
      final streamed = await _http.send(req).timeout(requestTimeout);
      if (!_isRedirectStatus(streamed.statusCode)) {
        return streamed;
      }

      try {
        await streamed.stream.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {}

      final location = streamed.headers['location']?.trim();
      if (location == null || location.isEmpty) {
        throw const FormatException(
          'Sécurité : redirection HTTP sans en-tête Location valide.',
        );
      }
      if (hop == maxRedirects) {
        throw const FormatException(
          'Sécurité : trop de redirections lors du téléchargement de la mise à jour.',
        );
      }
      final nextUri = currentUri.resolve(location);
      _validateUpdateUri(nextUri);
      if (!_isSameOrigin(currentUri, nextUri)) {
        activeHeaders = null;
      }
      currentUri = nextUri;
    }
    throw const FormatException(
      'Sécurité : trop de redirections lors du téléchargement de la mise à jour.',
    );
  }

  Future<String> _readBoundedText(
    http.StreamedResponse streamed, {
    int maxBytes = maxMetadataBytes,
  }) async {
    final builder = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(_totalDownloadTimeout);
    int received = 0;
    await for (final chunk in streamed.stream.timeout(_streamChunkTimeout)) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('Téléchargement expiré.', _totalDownloadTimeout);
      }
      received += chunk.length;
      if (received > maxBytes) {
        throw const FormatException('Réponse GitHub trop volumineuse.');
      }
      builder.add(chunk);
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

  static Future<String> getInstalledVersion() async {
    final nativeVer = await NativeBridge.getAppVersion();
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
    final installedVersion = overrideCurrentVersion ?? await getInstalledVersion();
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
      try {
        await streamed.stream.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {}
      throw Exception('Impossible de contacter GitHub (HTTP ${streamed.statusCode})');
    }

    final body = await _readBoundedText(streamed);
    final json = jsonDecode(body) as Map<String, dynamic>;
    final tag = (json['tag_name'] as String? ?? '').trim();
    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    final assets = (json['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    const isFossBuild = bool.fromEnvironment('FOSS_BUILD', defaultValue: false);
    final abi = await NativeBridge.getDeviceAbi();
    final apkAsset = selectBestApkAsset(assets, abi, foss: isFossBuild);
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

  /// Downloads the release APK, streams its SHA-256 checksum in O(1) RAM, strictly
  /// enforces fail-closed verification against `SHA256SUMS.txt`, and launches
  /// Android's native package installer.
  Future<void> downloadVerifyAndInstall(
    GitHubReleaseInfo release, {
    required void Function(double progress, String status) onProgress,
  }) async {
    final apkUrl = release.apkDownloadUrl;
    final apkName = release.apkAssetName;
    if (apkUrl == null || apkName == null) {
      throw Exception('Aucun fichier APK disponible dans cette release GitHub.');
    }
    final parsedApkUri = Uri.tryParse(apkUrl);
    if (parsedApkUri == null) {
      throw const FormatException('Sécurité : URL de téléchargement invalide.');
    }
    _validateUpdateUri(parsedApkUri);

    // 1. MANDATORY (fail-closed) SHA256SUMS.txt fetch & lookup
    final sumsUrl = release.sha256SumsUrl;
    if (sumsUrl == null) {
      throw Exception(
        'Sécurité : fichier SHA256SUMS.txt manquant dans cette release. Installation refusée.',
      );
    }
    final parsedSumsUri = Uri.tryParse(sumsUrl);
    if (parsedSumsUri == null) {
      throw const FormatException('Sécurité : URL SHA256SUMS.txt invalide.');
    }
    _validateUpdateUri(parsedSumsUri);

    final l10n = currentAppL10n;
    onProgress(0.02, l10n.dataUpdateFetchingSha);
    final sumStreamed = await _sendHttpsGetFollowingRedirects(
      parsedSumsUri,
      requestTimeout: const Duration(seconds: 15),
    );
    if (sumStreamed.statusCode != 200) {
      try {
        await sumStreamed.stream.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {}
      throw Exception(
        'Sécurité : impossible de récupérer SHA256SUMS.txt (HTTP ${sumStreamed.statusCode}). Installation refusée.',
      );
    }
    final sumsBody = await _readBoundedText(sumStreamed, maxBytes: 1024 * 1024);
    final sums = parseSha256Sums(sumsBody);
    final expectedSha256 = sums[apkName];
    if (expectedSha256 == null || expectedSha256.length != 64) {
      throw Exception(
        'Sécurité : aucune empreinte SHA-256 trouvée pour $apkName. Installation refusée.',
      );
    }

    // 2. Stream APK download directly to disk while computing SHA-256 in O(1) RAM
    onProgress(0.05, l10n.dataUpdateDownloadingFile(apkName));
    final streamed = await _sendHttpsGetFollowingRedirects(
      parsedApkUri,
      requestTimeout: const Duration(seconds: 30),
    );
    if (streamed.statusCode != 200) {
      try {
        await streamed.stream.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {}
      throw Exception('Échec téléchargement APK (HTTP ${streamed.statusCode})');
    }

    final totalBytes = streamed.contentLength ?? release.apkSizeBytes ?? 0;
    if (totalBytes > _maxApkBytes) {
      throw Exception(
        'APK trop volumineux (> ${(_maxApkBytes / (1024 * 1024)).toStringAsFixed(0)} Mo).',
      );
    }

    final cacheDir = cacheDirOverride ?? await getTemporaryDirectory();
    final updatesDir = Directory(p.join(cacheDir.path, apkSubdirName));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }
    final safeVer = sanitizeVersionForFilename(release.version);
    final apkFile = File(p.join(updatesDir.path, 'update_$safeVer.apk'));
    final fileSink = apkFile.openWrite();
    final digestCapture = _SingleDigestSink();
    final shaSink = sha256.startChunkedConversion(digestCapture);
    final deadline = DateTime.now().add(_totalDownloadTimeout);

    int received = 0;
    bool downloadSucceeded = false;
    try {
      await for (final chunk in streamed.stream.timeout(_streamChunkTimeout)) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('Téléchargement APK expiré.', _totalDownloadTimeout);
        }
        received += chunk.length;
        if (received > _maxApkBytes) {
          throw Exception(
            'APK trop volumineux (> ${(_maxApkBytes / (1024 * 1024)).toStringAsFixed(0)} Mo).',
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
      await fileSink.close();
      if (!downloadSucceeded && await apkFile.exists()) {
        try {
          await apkFile.delete();
        } catch (_) {}
      }
    }

    // 3. Strict fail-closed SHA-256 comparison
    onProgress(0.95, l10n.dataUpdateVerifyingSha);
    final actualHash = digestCapture.digest?.toString().toLowerCase();
    if (actualHash == null || actualHash != expectedSha256) {
      if (await apkFile.exists()) await apkFile.delete();
      throw Exception(
        'Alerte sécurité : empreinte SHA-256 invalide ! Téléchargement supprimé.',
      );
    }

    // 4. Launch native Android installer
    onProgress(1.0, l10n.dataUpdateLaunchingInstaller);
    await NativeBridge.installApk(apkFile.path);
  }
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}
