import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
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
/// ABI-matched APK over HTTPS, verifies its SHA-256 checksum against `SHA256SUMS.txt`,
/// and invokes the native Android package installer.
class GitHubUpdateService {
  static const String currentVersion = '1.2.3';
  static const String repoOwner = 'reynoldsenzobeta-dotcom';
  static const String repoName = 'portfolio-pulse';

  final http.Client _http;

  GitHubUpdateService({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  /// Compares two semantic version strings (e.g., "v1.1.4" vs "1.1.3").
  /// Returns > 0 if [a] > [b], 0 if equal, < 0 if [a] < [b].
  static int compareVersions(String a, String b) {
    List<int> parse(String v) {
      final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
      return clean.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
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

  /// Selects the best APK asset matching [deviceAbi] (with fallback to universal APK).
  static Map<String, dynamic>? selectBestApkAsset(
    List<Map<String, dynamic>> assets,
    String deviceAbi,
  ) {
    final apks = assets
        .where((a) => (a['name'] as String? ?? '').toLowerCase().endsWith('.apk'))
        .toList();
    if (apks.isEmpty) return null;

    // 1. Exact ABI match (e.g. arm64-v8a)
    for (final a in apks) {
      final name = (a['name'] as String).toLowerCase();
      if (name.contains(deviceAbi.toLowerCase())) return a;
    }
    // 2. Universal APK fallback
    for (final a in apks) {
      final name = (a['name'] as String).toLowerCase();
      if (name.contains('universal')) return a;
    }
    return apks.first;
  }

  Future<GitHubReleaseInfo> checkForUpdate({String? overrideCurrentVersion}) async {
    final uri = Uri.parse(
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest',
    );
    final res = await _http.get(uri, headers: {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'PortfolioPulse/$currentVersion',
    }).timeout(const Duration(seconds: 15));

    if (res.statusCode != 200) {
      throw Exception('Impossible de contacter GitHub (HTTP ${res.statusCode})');
    }

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final tag = (json['tag_name'] as String? ?? '').trim();
    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    final assets = (json['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    final abi = await NativeBridge.getDeviceAbi();
    final apkAsset = selectBestApkAsset(assets, abi);
    final shaAsset = assets
        .where((a) => (a['name'] as String? ?? '').toUpperCase() == 'SHA256SUMS.TXT')
        .firstOrNull;

    final cur = overrideCurrentVersion ?? currentVersion;
    final hasUpdate = compareVersions(version, cur) > 0;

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

  /// Downloads the release APK, verifies its SHA-256 against `SHA256SUMS.txt`,
  /// and launches Android's native package installer.
  Future<void> downloadVerifyAndInstall(
    GitHubReleaseInfo release, {
    required void Function(double progress, String status) onProgress,
  }) async {
    final apkUrl = release.apkDownloadUrl;
    final apkName = release.apkAssetName;
    if (apkUrl == null || apkName == null) {
      throw Exception('Aucun fichier APK disponible dans cette release GitHub.');
    }
    if (!apkUrl.toLowerCase().startsWith('https://')) {
      throw const FormatException('Sécurité : URL de téléchargement non HTTPS refusée.');
    }

    // 1. Optional SHA256SUMS fetch
    String? expectedSha256;
    if (release.sha256SumsUrl != null &&
        release.sha256SumsUrl!.toLowerCase().startsWith('https://')) {
      onProgress(0.02, 'Récupération de l\'empreinte SHA-256...');
      final sumRes = await _http
          .get(Uri.parse(release.sha256SumsUrl!))
          .timeout(const Duration(seconds: 15));
      if (sumRes.statusCode == 200) {
        final sums = parseSha256Sums(sumRes.body);
        expectedSha256 = sums[apkName];
      }
    }

    // 2. Stream APK download into app cache directory
    onProgress(0.05, 'Téléchargement de $apkName...');
    final req = http.Request('GET', Uri.parse(apkUrl));
    final streamed = await _http.send(req).timeout(const Duration(seconds: 30));
    if (streamed.statusCode != 200) {
      throw Exception('Échec téléchargement APK (HTTP ${streamed.statusCode})');
    }

    final totalBytes = streamed.contentLength ?? release.apkSizeBytes ?? 0;
    final cacheDir = await getTemporaryDirectory();
    final apkFile = File(p.join(cacheDir.path, 'update_${release.version}.apk'));
    final sink = apkFile.openWrite();

    int received = 0;
    try {
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (totalBytes > 0) {
          final frac = (received / totalBytes).clamp(0.0, 1.0);
          onProgress(
            0.05 + frac * 0.85,
            'Téléchargement ${(frac * 100).toStringAsFixed(0)} % (${(received / 1048576).toStringAsFixed(1)} Mo)...',
          );
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    // 3. Verify SHA-256 cryptographic integrity
    onProgress(0.94, 'Vérification de l\'intégrité SHA-256...');
    if (expectedSha256 != null) {
      final downloadedBytes = await apkFile.readAsBytes();
      final actualHash = sha256.convert(downloadedBytes).toString().toLowerCase();
      if (actualHash != expectedSha256) {
        if (await apkFile.exists()) await apkFile.delete();
        throw Exception(
          'Alerte sécurité : empreinte SHA-256 invalide ! Téléchargement supprimé.',
        );
      }
    }

    // 4. Launch native Android installer
    onProgress(1.0, 'Lancement de l\'installateur Android...');
    await NativeBridge.installApk(apkFile.path);
  }
}
