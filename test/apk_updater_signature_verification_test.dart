import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';

class _MockHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest req) handler;
  _MockHttpClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => handler(request);
}

class _SignatureRecordingPlatformBridge implements PlatformBridge {
  final List<({String path, String? expectedCertSha256, bool existedDuringCheck})> verifyCalls = [];
  final List<({String path, String? expectedCertSha256})> installedApkCalls = [];
  Future<bool> Function(String filePath, String? expectedCertSha256)? onVerifySignature;

  @override
  bool get supportsScreenshotProtection => true;
  @override
  bool get supportsShakeToDiscreet => false;
  @override
  bool get supportsLocalNotifications => false;
  @override
  bool get supportsBackgroundAlerts => false;
  @override
  bool get supportsHomeWidget => false;
  @override
  bool get supportsSaf => false;
  @override
  bool get supportsApkInstall => true;
  @override
  bool get supportsBackupExclusion => false;
  @override
  bool get shouldDispatchHomeWidgetUpdate => false;
  @override
  bool get shouldDispatchHomeWidgetClear => false;

  @override
  void registerShakeListener(VoidCallback? callback) {}
  @override
  Future<bool> setShakeDetectorEnabled(bool enabled) async => false;
  @override
  Future<bool> setFlagSecure(bool enabled) async => true;
  @override
  Future<bool> updateHomeWidget({
    required String name,
    required String wealth,
    required String perf,
    required String updated,
    String daily = '',
    List<double> sparkline = const [],
    bool discreet = false,
    bool? isPerfNegative,
    bool? isDailyNegative,
  }) async =>
      false;
  @override
  Future<bool> clearHomeWidget() async => false;
  @override
  Future<bool> hasNotificationPermission() async => false;
  @override
  Future<bool> requestNotificationPermission() async => false;
  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String lang = '',
  }) async =>
      false;
  @override
  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) async =>
      false;
  @override
  Future<bool> isIosGoogleSignInConfigured() async => false;
  @override
  Future<String> getDeviceAbi() async => 'arm64-v8a';

  @override
  Future<bool> verifyApkMatchesInstalledSignature(
    String filePath, {
    String? expectedCertSha256,
  }) async {
    final existed = await File(filePath).exists();
    verifyCalls.add((
      path: filePath,
      expectedCertSha256: expectedCertSha256,
      existedDuringCheck: existed,
    ));
    final fn = onVerifySignature;
    if (fn != null) {
      return fn(filePath, expectedCertSha256);
    }
    return true;
  }

  @override
  Future<void> installApk(String filePath, {String? expectedCertSha256}) async {
    installedApkCalls.add((path: filePath, expectedCertSha256: expectedCertSha256));
  }

  @override
  Future<String?> getAppVersion() async => '1.12.1';
  @override
  Future<String?> extractPdfText(Uint8List pdfBytes) async => null;
  @override
  Future<({String uri, String name, Uint8List bytes})?> openSafDocument() async => null;
  @override
  Future<Uint8List?> readSafUri(String uri) async => null;
  @override
  Future<bool> writeSafUri(String uri, Uint8List bytes) async => false;
  @override
  Future<bool> excludeFromBackup(String path) async => false;
}

void main() {
  final owner = GitHubUpdateService.repoOwner;
  final repo = GitHubUpdateService.repoName;
  final validApkUrl = 'https://github.com/$owner/$repo/releases/download/v2.0.0/app-arm64.apk';
  final validSumsUrl = 'https://github.com/$owner/$repo/releases/download/v2.0.0/SHA256SUMS.txt';

  GitHubReleaseInfo makeRelease() => GitHubReleaseInfo(
        tagName: 'v2.0.0',
        version: '2.0.0',
        title: 'v2.0.0',
        releaseNotes: 'Release 2.0.0',
        htmlUrl: 'https://github.com/$owner/$repo/releases/tag/v2.0.0',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl: validApkUrl,
        sha256SumsUrl: validSumsUrl,
        isUpdateAvailable: true,
      );

  group('Cryptographic APK Updater Signature Verification', () {
    test('normalizeSigningCertSha256 normalizes colon-separated/uppercase hex and rejects malformed input', () {
      final raw = List.generate(32, (i) => i.toRadixString(16).padLeft(2, '0')).join(':').toUpperCase();
      final expected = List.generate(32, (i) => i.toRadixString(16).padLeft(2, '0')).join();
      expect(GitHubUpdateService.normalizeSigningCertSha256(raw), expected);
      expect(GitHubUpdateService.normalizeSigningCertSha256(''), isNull);
      expect(GitHubUpdateService.normalizeSigningCertSha256('   '), isNull);
      expect(GitHubUpdateService.normalizeSigningCertSha256(null), isNull);

      expect(
        () => GitHubUpdateService.normalizeSigningCertSha256('not-a-sha256'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => GitHubUpdateService.normalizeSigningCertSha256('a' * 63),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => GitHubUpdateService.normalizeSigningCertSha256('g' * 64),
        throwsA(isA<FormatException>()),
      );
    });

    test('Matching APK signature + valid SHA-256 passes pinned cert to verifier and installer, promotes atomically, and installs', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_sig_ok_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final apkBytes = Uint8List.fromList(List<int>.generate(512, (i) => (i * 7) & 0xFF));
      final goodSha = sha256.convert(apkBytes).toString();
      final pinnedHex = 'ab' * 32;
      final pinnedColonUpper = List.filled(32, 'AB').join(':');

      final client = _MockHttpClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(Stream.value(utf8.encode('$goodSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(Stream.value(apkBytes), 200);
      });

      final bridge = _SignatureRecordingPlatformBridge()
        ..onVerifySignature = (path, expectedCert) async {
          // Staging file passed to PackageManager MUST end with .apk (API 23-36 compatibility)
          expect(path.endsWith('.staging.apk'), isTrue);
          expect(expectedCert, pinnedHex);
          return true;
        };

      final svc = GitHubUpdateService(
        httpClient: client,
        cacheDirOverride: tempDir,
        platform: bridge,
        expectedSigningCertSha256: pinnedColonUpper,
      );

      await svc.downloadVerifyAndInstall(
        makeRelease(),
        onProgress: (_, _) {},
        overrideCurrentVersion: '1.12.1',
      );

      expect(bridge.verifyCalls, hasLength(1));
      expect(bridge.verifyCalls.single.existedDuringCheck, isTrue);
      expect(bridge.verifyCalls.single.expectedCertSha256, pinnedHex);

      final updatesDir = Directory(p.join(tempDir.path, GitHubUpdateService.apkSubdirName));
      final finalApk = File(p.join(updatesDir.path, 'update_2.0.0.apk'));
      expect(await finalApk.exists(), isTrue);
      expect(await finalApk.readAsBytes(), apkBytes);
      expect(bridge.installedApkCalls, hasLength(1));
      expect(bridge.installedApkCalls.single.path, finalApk.path);
      expect(bridge.installedApkCalls.single.expectedCertSha256, pinnedHex);
      // Staging file must have been promoted cleanly (only final APK remains)
      final remainingNames = (await updatesDir.list().toList()).map((e) => p.basename(e.path)).toList();
      expect(remainingNames, ['update_2.0.0.apk']);
    });

    test('Compromised GitHub release (valid SHA256SUMS.txt but mismatched APK signature) refuses install & deletes APK', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_sig_mismatch_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final attackerApkBytes = Uint8List.fromList(utf8.encode('attacker-signed-apk-payload'));
      final attackerSha = sha256.convert(attackerApkBytes).toString();
      final pinnedHex = 'cd' * 32;

      final client = _MockHttpClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          // Attacker replaced BOTH the APK AND SHA256SUMS.txt on GitHub!
          return http.StreamedResponse(Stream.value(utf8.encode('$attackerSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(Stream.value(attackerApkBytes), 200);
      });

      final bridge = _SignatureRecordingPlatformBridge()
        ..onVerifySignature = (path, expectedCert) async => false;

      final svc = GitHubUpdateService(
        httpClient: client,
        cacheDirOverride: tempDir,
        platform: bridge,
        expectedSigningCertSha256: pinnedHex,
      );

      await expectLater(
        svc.downloadVerifyAndInstall(
          makeRelease(),
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.12.1',
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('signing certificate does not match'),
          ),
        ),
      );

      expect(bridge.verifyCalls, hasLength(1));
      expect(bridge.installedApkCalls, isEmpty, reason: 'Installer MUST NEVER be launched on signature mismatch');

      final updatesDir = Directory(p.join(tempDir.path, GitHubUpdateService.apkSubdirName));
      expect(await updatesDir.list().toList(), isEmpty, reason: 'Downloaded APK MUST be deleted immediately');
    });

    test('Native signature verifier throwing PlatformException fails closed and deletes downloaded APK', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_sig_err_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final apkBytes = Uint8List.fromList(utf8.encode('corrupted-apk-bytes'));
      final goodSha = sha256.convert(apkBytes).toString();

      final client = _MockHttpClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(Stream.value(utf8.encode('$goodSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(Stream.value(apkBytes), 200);
      });

      final bridge = _SignatureRecordingPlatformBridge()
        ..onVerifySignature = (_, _) async {
          throw PlatformException(code: 'SIGNATURE_VERIFY_ERROR', message: 'Failed to parse APK');
        };

      final svc = GitHubUpdateService(
        httpClient: client,
        cacheDirOverride: tempDir,
        platform: bridge,
      );

      await expectLater(
        svc.downloadVerifyAndInstall(
          makeRelease(),
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.12.1',
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('signing certificate verification failed'),
          ),
        ),
      );

      expect(bridge.installedApkCalls, isEmpty);
      final updatesDir = Directory(p.join(tempDir.path, GitHubUpdateService.apkSubdirName));
      expect(await updatesDir.list().toList(), isEmpty, reason: 'Staging APK must be deleted on verifier exception');
    });

    test('Malformed pinned RELEASE_SIGNING_CERT_SHA256 fails closed before any network call', () async {
      final noCallClient = _MockHttpClient((req) async {
        fail('Must reject malformed pinned cert before hitting network: ${req.url}');
      });
      final svc = GitHubUpdateService(
        httpClient: noCallClient,
        platform: _SignatureRecordingPlatformBridge(),
        expectedSigningCertSha256: 'INVALID-FINGERPRINT',
      );

      await expectLater(
        svc.downloadVerifyAndInstall(
          makeRelease(),
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.12.1',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('MethodChannelPlatformBridge fails closed on non-Android host platforms', () async {
      // On Linux test host, supportsApkInstall is false -> must fail closed (false), never true!
      final bridge = MethodChannelPlatformBridge();
      if (!bridge.supportsApkInstall) {
        expect(
          await bridge.verifyApkMatchesInstalledSignature(
            '/tmp/fake.apk',
            expectedCertSha256: 'a' * 64,
          ),
          isFalse,
        );
      }
    });

    test('release.yml extracts DER cert SHA-256 via keytool, guards & pins RELEASE_SIGNING_CERT_SHA256, and verifies APKs with apksigner', () {
      final yaml = File('.github/workflows/release.yml').readAsStringSync();
      expect(yaml, contains('keytool -exportcert'));
      expect(yaml, contains('trap \'rm -f "\$CERT_DER"\' EXIT'));
      expect(yaml, contains('apksigner'));
      expect(yaml, contains('verify --print-certs'));
      expect(
        yaml,
        isNot(contains('/Signer #1 certificate SHA-256 digest:/')),
        reason: 'Android SDK Build-Tools 37+ prints "V2 Signer: certificate SHA-256 digest:" instead of "Signer #1 ..."; parser must handle all build-tools versions',
      );
      expect(yaml, contains('/certificate SHA-256 digest:/'));
      expect(yaml, contains('APKSIGNER_OUTPUT='));
      final matches = RegExp(
        r'--dart-define="RELEASE_SIGNING_CERT_SHA256=\$\{RELEASE_SIGNING_CERT_SHA256\}"',
      ).allMatches(yaml);
      expect(matches.length, 4, reason: 'All 4 release APK builds (standard + FOSS, universal + split) must pin cert');
    });
  });
}
