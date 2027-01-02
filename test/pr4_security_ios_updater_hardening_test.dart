import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocalAuth extends LocalAuthentication {
  bool canCheck = true;
  bool deviceSupported = true;
  List<BiometricType> availableBiometrics = [BiometricType.fingerprint];
  Future<bool> Function(String reason, AuthenticationOptions options)? onAuthenticate;
  int authCalls = 0;

  @override
  Future<bool> get canCheckBiometrics async => canCheck;

  @override
  Future<bool> isDeviceSupported() async => deviceSupported;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => availableBiometrics;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<Object> authMessages = const [],
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    authCalls++;
    final handler = onAuthenticate;
    if (handler != null) {
      return handler(localizedReason, options);
    }
    return true;
  }
}

class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> data = {};
  final Set<String> failWriteKeys = {};
  final Set<String> failDeleteKeys = {};
  final List<String> writeLog = [];

  _FakeSecureStorage() : super();

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writeLog.add(key);
    if (failWriteKeys.contains(key)) {
      throw PlatformException(code: 'STORAGE_WRITE_ERROR', message: 'Simulated write failure on $key');
    }
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return data[key];
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failDeleteKeys.contains(key)) {
      throw PlatformException(code: 'STORAGE_DELETE_ERROR', message: 'Simulated delete failure on $key');
    }
    data.remove(key);
  }
}

class _MockClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest req) handler;

  _MockClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => handler(request);
}

class _FakePlatformBridge implements PlatformBridge {
  final List<String> installedApkPaths = [];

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
  bool get supportsBackupExclusion => true;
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
  }) async =>
      true;
  @override
  Future<void> installApk(String filePath, {String? expectedCertSha256}) async {
    installedApkPaths.add(filePath);
  }
  @override
  Future<String?> getAppVersion() async => '1.11.1';
  @override
  Future<String?> extractPdfText(Uint8List pdfBytes) async => null;
  @override
  Future<({String uri, String name, Uint8List bytes})?> openSafDocument() async => null;
  @override
  Future<Uint8List?> readSafUri(String uri) async => null;
  @override
  Future<bool> writeSafUri(String uri, Uint8List bytes) async => false;
  @override
  Future<bool> excludeFromBackup(String path) async => true;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('de_DE');
  });

  group('1. BiometricLockService Concurrency & Lockout Hardening', () {
    test('Overlapping authenticate() call fails closed and does NOT clear isAuthenticating prematurely', () async {
      final firstCompleter = Completer<bool>();
      final fakeAuth = _FakeLocalAuth()
        ..onAuthenticate = (reason, options) {
          return firstCompleter.future;
        };
      final service = BiometricLockService(
        auth: fakeAuth,
        platformSupportedOverride: true,
      );

      final firstFuture = service.authenticate(reason: 'First prompt');
      // Let microtasks advance to _auth.authenticate
      await Future<void>.delayed(Duration.zero);
      expect(service.isAuthenticating, isTrue);

      // Overlapping call while first prompt is still open
      final secondResult = await service.authenticate(reason: 'Overlapping prompt');
      expect(secondResult, isFalse);
      // CRITICAL: isAuthenticating MUST remain true while first prompt is still open!
      expect(service.isAuthenticating, isTrue);
      // Overlapping call must not have invoked OS authenticate a second time
      expect(fakeAuth.authCalls, 1);

      firstCompleter.complete(true);
      expect(await firstFuture, isTrue);
      expect(service.isAuthenticating, isFalse);
    });

    test('OS biometric lockout (LockedOut / PermanentlyLockedOut) fails closed without PIN fallback bypass', () async {
      final seenBiometricOnly = <bool>[];
      final fakeAuth = _FakeLocalAuth()
        ..onAuthenticate = (reason, options) async {
          seenBiometricOnly.add(options.biometricOnly);
          throw PlatformException(code: 'LockedOut', message: 'Too many failed attempts');
        };
      final service = BiometricLockService(
        auth: fakeAuth,
        platformSupportedOverride: true,
      );

      // Strict biometric lockout MUST NOT retry with biometricOnly=false
      expect(await service.authenticate(biometricOnly: true), isFalse);
      expect(seenBiometricOnly, [true]);
      expect(service.isAuthenticating, isFalse);

      // Non-strict (device PIN fallback allowed) lockout also fails closed
      fakeAuth.onAuthenticate = (reason, options) async {
        seenBiometricOnly.add(options.biometricOnly);
        throw PlatformException(code: 'PermanentlyLockedOut', message: 'Permanently locked');
      };
      expect(await service.authenticate(biometricOnly: false), isFalse);
      expect(seenBiometricOnly, [true, false]);
      expect(service.isAuthenticating, isFalse);
    });
  });

  group('2. SecureVaultService Atomic WebDAV & Error Propagation', () {
    test('saveWebDavCredentials writes a single atomic JSON bundle so failure never mixes old/new creds', () async {
      final storage = _FakeSecureStorage();
      final vault = SecureVaultService(storage: storage);

      await vault.saveWebDavCredentials(
        url: 'https://old.example.com/dav',
        username: 'old_user',
        password: 'old_password',
      );
      expect(storage.writeLog, ['webdav_credentials_v2']);
      expect(await vault.readWebDavCredentials(), ('https://old.example.com/dav', 'old_user', 'old_password'));

      // Simulate write failure when updating to a new server
      storage.failWriteKeys.add('webdav_credentials_v2');
      await expectLater(
        vault.saveWebDavCredentials(
          url: 'https://new.example.com/dav',
          username: 'new_user',
          password: 'new_password',
        ),
        throwsA(isA<PlatformException>()),
      );

      // Existing atomic bundle must remain intact with old URL + old password (NEVER mixed!)
      expect(await vault.readWebDavCredentials(), ('https://old.example.com/dav', 'old_user', 'old_password'));
    });

    test('readWebDavCredentials transparently migrates legacy 3-key credentials to atomic bundle and scrubs legacy keys', () async {
      final storage = _FakeSecureStorage()
        ..data['webdav_url'] = 'https://legacy.example.com/dav'
        ..data['webdav_user'] = 'legacy_user'
        ..data['webdav_pass'] = 'legacy_pass';
      final vault = SecureVaultService(storage: storage);

      final creds = await vault.readWebDavCredentials();
      expect(creds, ('https://legacy.example.com/dav', 'legacy_user', 'legacy_pass'));

      // Migrated into single atomic JSON key and legacy keys deleted
      expect(storage.data.containsKey('webdav_credentials_v2'), isTrue);
      expect(storage.data.containsKey('webdav_url'), isFalse);
      expect(storage.data.containsKey('webdav_user'), isFalse);
      expect(storage.data.containsKey('webdav_pass'), isFalse);

      // clearWebDavCredentials removes the atomic bundle cleanly
      await vault.clearWebDavCredentials();
      expect(storage.data.containsKey('webdav_credentials_v2'), isFalse);
      expect(await vault.readWebDavCredentials(), isNull);
    });

    test('clearPriceAlertsJson propagates storage delete errors instead of swallowing them', () async {
      final storage = _FakeSecureStorage()
        ..data['pp_price_alerts_v1'] = '[]'
        ..failDeleteKeys.add('pp_price_alerts_v1');
      final vault = SecureVaultService(storage: storage);

      await expectLater(
        vault.clearPriceAlertsJson(),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  group('3. iOS Privacy Veil, Window Z-Order & Honest Settings Copy', () {
    test('AppDelegate & SceneDelegate veil on biometric lock even when capture toggle is off and use dedicated overlay UIWindow', () {
      final appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      final sceneDelegate = File('ios/Runner/SceneDelegate.swift').readAsStringSync();

      // App-switcher veil must check biometric lock preference (flutter.app_biometric_lock)
      expect(appDelegate, contains('flutter.app_biometric_lock'));
      expect(appDelegate, contains('shouldVeilAppSwitcher'));

      // Proper high Z-order overlay UIWindow per UIWindowScene
      expect(appDelegate, contains('UIWindow(windowScene:'));
      expect(appDelegate, contains('.alert + 1'));
      expect(appDelegate, contains('UIScreen.screens'));

      // SceneDelegate cleans up scene overlay on disconnect and updates all scenes on screen capture change
      expect(sceneDelegate, contains('removeOverlay'));
      expect(sceneDelegate, contains('updateForScreenCapture'));
    });

    testWidgets('SettingsAndSyncScreen shows honest iOS privacy shield description on iOS without claiming FLAG_SECURE', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      SharedPreferences.setMockInitialValues({});
      late Directory tempDir;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('pp_ios_settings_copy_');
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = SecureVaultService(storage: _FakeSecureStorage());
      final platform = _FakePlatformBridge();
      final prefs = InMemoryPreferencesStore();
      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        preferences: prefs,
        platform: platform,
        autoInit: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformBridgeProvider.overrideWithValue(platform),
            appPreferencesProvider.overrideWithValue(prefs),
            secureVaultProvider.overrideWithValue(vault),
            storageRepositoryProvider.overrideWithValue(repo),
            portfolioProvider.overrideWith((_) => ctrl),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme.copyWith(platform: TargetPlatform.iOS),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const SettingsAndSyncScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('App switcher & screen recording shield'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('App switcher & screen recording shield'), findsOneWidget);
      expect(find.textContaining('FLAG_SECURE'), findsNothing);
    });
  });

  group('4. GitHubUpdateService Pinning, Downgrade Block, Stream Cancel & Atomic Rename', () {
    final owner = GitHubUpdateService.repoOwner;
    final repo = GitHubUpdateService.repoName;
    final validApkUrl = 'https://github.com/$owner/$repo/releases/download/v2.0.0/app-arm64.apk';
    final validSumsUrl = 'https://github.com/$owner/$repo/releases/download/v2.0.0/SHA256SUMS.txt';

    test('isAllowedReleaseDownloadUri pins strictly to repoOwner/repoName releases/download', () {
      expect(GitHubUpdateService.isAllowedReleaseDownloadUri(Uri.parse(validApkUrl)), isTrue);
      expect(GitHubUpdateService.isAllowedReleaseDownloadUri(Uri.parse(validSumsUrl)), isTrue);

      // Other GitHub repos, arbitrary paths, raw.githubusercontent.com, traversal -> REJECTED!
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://github.com/attacker/evil-repo/releases/download/v2.0.0/app.apk'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://github.com/$owner/other-repo/releases/download/v2.0.0/app.apk'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://raw.githubusercontent.com/$owner/$repo/main/app.apk'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://objects.githubusercontent.com/some/blob.apk'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://github.com/$owner/$repo/releases/download/v2.0.0/../../other/evil.apk'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://github.com/$owner/$repo/releases/download/v2.0.0/%2e%2e/evil.apk'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://github.com/$owner/$repo/releases/download/v2.0.0/app.apk?token=1'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('https://github.com/$owner/$repo/releases/download/v2.0.0/nested/app.apk'),
        ),
        isFalse,
      );
      expect(
        GitHubUpdateService.isAllowedReleaseDownloadUri(
          Uri.parse('http://github.com/$owner/$repo/releases/download/v2.0.0/app.apk'),
        ),
        isFalse,
      );
    });

    test('downloadVerifyAndInstall rejects same-repo older-tag URL spoof and mismatched asset metadata', () async {
      final noCallClient = _MockClient((req) async {
        fail('Must reject mismatched/spoofed tag URL before network: ${req.url}');
      });
      final svc = GitHubUpdateService(httpClient: noCallClient);

      // Spoofed release claiming v9.9.9 but pointing URLs at an older v1.0.0 tag in the same repo
      final spoofedOlderTag = GitHubReleaseInfo(
        tagName: 'v9.9.9',
        version: '9.9.9',
        title: 'v9.9.9',
        releaseNotes: '',
        htmlUrl: 'https://github.com/$owner/$repo',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl: 'https://github.com/$owner/$repo/releases/download/v1.0.0/app-arm64.apk',
        sha256SumsUrl: 'https://github.com/$owner/$repo/releases/download/v1.0.0/SHA256SUMS.txt',
        isUpdateAvailable: true,
      );
      await expectLater(
        svc.downloadVerifyAndInstall(
          spoofedOlderTag,
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.11.1',
        ),
        throwsA(isA<FormatException>()),
      );

      // Even if tagName is also set to v1.0.0 while version claims 9.9.9, URL tag downgrade check blocks it
      final tagVersionSplit = GitHubReleaseInfo(
        tagName: 'v1.0.0',
        version: '9.9.9',
        title: 'v9.9.9',
        releaseNotes: '',
        htmlUrl: 'https://github.com/$owner/$repo',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl: 'https://github.com/$owner/$repo/releases/download/v1.0.0/app-arm64.apk',
        sha256SumsUrl: 'https://github.com/$owner/$repo/releases/download/v1.0.0/SHA256SUMS.txt',
        isUpdateAvailable: true,
      );
      await expectLater(
        svc.downloadVerifyAndInstall(
          tagVersionSplit,
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.11.1',
        ),
        throwsA(isA<Exception>()),
      );
    });

    test('downloadVerifyAndInstall rejects redirects to other GitHub repos or raw.githubusercontent.com', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_upd_pin_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final client = _MockClient((req) async {
        return http.StreamedResponse(
          const Stream<List<int>>.empty(),
          302,
          headers: {
            'location': 'https://github.com/attacker/evil/releases/download/v9.9.9/SHA256SUMS.txt',
          },
        );
      });
      final svc = GitHubUpdateService(httpClient: client, cacheDirOverride: tempDir);
      final release = GitHubReleaseInfo(
        tagName: 'v2.0.0',
        version: '2.0.0',
        title: 'v2.0.0',
        releaseNotes: '',
        htmlUrl: 'https://github.com/$owner/$repo/releases/tag/v2.0.0',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl: validApkUrl,
        sha256SumsUrl: validSumsUrl,
        isUpdateAvailable: true,
      );

      await expectLater(
        svc.downloadVerifyAndInstall(
          release,
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.11.1',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('downloadVerifyAndInstall refuses version downgrade or same-version reinstall before network calls', () async {
      final noCallClient = _MockClient((req) async {
        fail('Must not make any HTTP request for downgrade/reinstall: ${req.url}');
      });
      final svc = GitHubUpdateService(httpClient: noCallClient);

      for (final version in ['1.11.1', '1.11.0', '1.11.1-beta.1', '']) {
        final tag = version.isEmpty ? 'v1.11.1' : 'v$version';
        final release = GitHubReleaseInfo(
          tagName: tag,
          version: version,
          title: tag,
          releaseNotes: '',
          htmlUrl: 'https://github.com/$owner/$repo',
          apkAssetName: 'app-arm64.apk',
          apkDownloadUrl: 'https://github.com/$owner/$repo/releases/download/$tag/app-arm64.apk',
          sha256SumsUrl: 'https://github.com/$owner/$repo/releases/download/$tag/SHA256SUMS.txt',
          isUpdateAvailable: false,
        );
        await expectLater(
          svc.downloadVerifyAndInstall(
            release,
            onProgress: (_, _) {},
            overrideCurrentVersion: '1.11.1',
          ),
          throwsA(isA<Exception>()),
          reason: 'Version "$version" must be rejected against installed 1.11.1',
        );
      }
    });

    test('Oversized APK aborts and explicitly cancels HTTP response stream (header & mid-stream)', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_upd_cancel_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final fakeSha = 'a' * 64;

      // Case 1: Content-Length header exceeds maxApkBytes
      var headerStreamCancelled = false;
      final headerController = StreamController<List<int>>(
        onCancel: () {
          headerStreamCancelled = true;
        },
      );
      addTearDown(() {
        if (!headerController.isClosed) headerController.close();
      });

      final clientHeader = _MockClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(Stream.value(utf8.encode('$fakeSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(headerController.stream, 200, contentLength: 5000);
      });
      final svcHeader = GitHubUpdateService(
        httpClient: clientHeader,
        cacheDirOverride: tempDir,
        maxApkBytes: 1000,
      );
      final release = GitHubReleaseInfo(
        tagName: 'v2.0.0',
        version: '2.0.0',
        title: 'v2.0.0',
        releaseNotes: '',
        htmlUrl: 'https://github.com/$owner/$repo',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl: validApkUrl,
        sha256SumsUrl: validSumsUrl,
        isUpdateAvailable: true,
      );

      await expectLater(
        svcHeader.downloadVerifyAndInstall(
          release,
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.11.1',
        ),
        throwsA(isA<Exception>()),
      );
      expect(headerStreamCancelled, isTrue, reason: 'Oversized Content-Length stream must be cancelled');

      // Case 2: Mid-stream bytes exceed maxApkBytes
      var midStreamCancelled = false;
      final midController = StreamController<List<int>>(
        onCancel: () {
          midStreamCancelled = true;
        },
      );
      midController.add(List<int>.filled(600, 1));
      midController.add(List<int>.filled(600, 2));
      addTearDown(() {
        if (!midController.isClosed) midController.close();
      });

      final clientMid = _MockClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(Stream.value(utf8.encode('$fakeSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(midController.stream, 200);
      });
      final svcMid = GitHubUpdateService(
        httpClient: clientMid,
        cacheDirOverride: tempDir,
        maxApkBytes: 1000,
      );

      await expectLater(
        svcMid.downloadVerifyAndInstall(
          release,
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.11.1',
        ),
        throwsA(isA<Exception>()),
      );
      expect(midStreamCancelled, isTrue, reason: 'Mid-stream oversized APK response must be cancelled');

      // Case 3: iterator.cancel() throwing in finally MUST NOT leak fileSink or leave .part file
      final throwingCancelController = StreamController<List<int>>(
        onCancel: () => Future<void>.error(StateError('Simulated socket reset on cancel')),
      );
      throwingCancelController.add(List<int>.filled(600, 1));
      throwingCancelController.add(List<int>.filled(600, 2));
      addTearDown(() {
        if (!throwingCancelController.isClosed) throwingCancelController.close();
      });

      final clientThrowCancel = _MockClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(Stream.value(utf8.encode('$fakeSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(throwingCancelController.stream, 200);
      });
      final svcThrowCancel = GitHubUpdateService(
        httpClient: clientThrowCancel,
        cacheDirOverride: tempDir,
        maxApkBytes: 1000,
      );

      await expectLater(
        svcThrowCancel.downloadVerifyAndInstall(
          release,
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.11.1',
        ),
        throwsA(isA<Exception>().having((e) => e.toString(), 'msg', contains('exceeds size limit'))),
      );
      final updatesDir = Directory(p.join(tempDir.path, GitHubUpdateService.apkSubdirName));
      if (await updatesDir.exists()) {
        expect(await updatesDir.list().toList(), isEmpty, reason: 'No .apk.part temp file may remain');
      }
    });

    test('Downloads to unique temp file, atomically renames only after SHA-256 verification, and cleans stale APKs', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_upd_atomic_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final updatesDir = Directory(p.join(tempDir.path, GitHubUpdateService.apkSubdirName));
      await updatesDir.create(recursive: true);
      final staleApk = File(p.join(updatesDir.path, 'update_1.9.0.apk'));
      await staleApk.writeAsBytes([9, 9, 9]);
      final stalePart = File(p.join(updatesDir.path, 'update_1.10.0_old.apk.part'));
      await stalePart.writeAsBytes([8, 8, 8]);

      final apkBytes = Uint8List.fromList(List<int>.generate(256, (i) => i));
      final goodSha = sha256.convert(apkBytes).toString();
      final badSha = 'f' * 64;
      final fakePlatform = _FakePlatformBridge();

      // 1. Bad SHA-256 must NOT create final update_2.0.0.apk and must delete temp file
      final badClient = _MockClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(Stream.value(utf8.encode('$badSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(Stream.value(apkBytes), 200);
      });
      final svcBad = GitHubUpdateService(
        httpClient: badClient,
        cacheDirOverride: tempDir,
        platform: fakePlatform,
      );
      final release = GitHubReleaseInfo(
        tagName: 'v2.0.0',
        version: '2.0.0',
        title: 'v2.0.0',
        releaseNotes: '',
        htmlUrl: 'https://github.com/$owner/$repo',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl: validApkUrl,
        sha256SumsUrl: validSumsUrl,
        isUpdateAvailable: true,
      );

      await expectLater(
        svcBad.downloadVerifyAndInstall(
          release,
          onProgress: (_, _) {},
          overrideCurrentVersion: '1.11.1',
        ),
        throwsA(isA<Exception>()),
      );
      expect(await File(p.join(updatesDir.path, 'update_2.0.0.apk')).exists(), isFalse);
      expect(fakePlatform.installedApkPaths, isEmpty);

      // 2. Valid SHA-256 (via allowed GitHub CDN redirect) atomically renames & cleans stale APKs
      final goodClient = _MockClient((req) async {
        if (req.url.host == 'github.com' && req.url.path.endsWith('app-arm64.apk')) {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {
              'location': 'https://objects.githubusercontent.com/github-production-release-asset/app-arm64.apk',
            },
          );
        }
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(Stream.value(utf8.encode('$goodSha  app-arm64.apk\n')), 200);
        }
        return http.StreamedResponse(Stream.value(apkBytes), 200);
      });
      final svcGood = GitHubUpdateService(
        httpClient: goodClient,
        cacheDirOverride: tempDir,
        platform: fakePlatform,
      );

      await svcGood.downloadVerifyAndInstall(
        release,
        onProgress: (_, _) {},
        overrideCurrentVersion: '1.11.1',
      );

      final finalApk = File(p.join(updatesDir.path, 'update_2.0.0.apk'));
      expect(await finalApk.exists(), isTrue);
      expect(await finalApk.readAsBytes(), apkBytes);
      expect(fakePlatform.installedApkPaths, [finalApk.path]);
      // Stale old APK and old temp files must be cleaned up!
      expect(await staleApk.exists(), isFalse);
      expect(await stalePart.exists(), isFalse);
    });
  });

  group('5. Release CI & Gradle Configuration-Cache Hardening', () {
    test('release.yml avoids raw regex interpolation of GITHUB_REF_NAME in awk and cleans keystore with if: always()', () {
      final yaml = File('.github/workflows/release.yml').readAsStringSync();
      expect(yaml, isNot(contains(r'$0 ~ "^## " tag')));
      expect(yaml, contains('if: always()'));
      expect(yaml, contains('upload-keystore.jks'));
      expect(yaml, contains('key.properties'));
    });

    test('android/app/build.gradle.kts verifyFossDependencies is Gradle 9 configuration-cache compatible', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('VerifyFossDependenciesTask'));
      expect(gradle, contains('@TaskAction'));
      expect(gradle, isNot(contains('tasks.register("verifyFossDependencies")')));
    });
  });
}
