import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/background_alerts_scheduler.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlatformBridge implements PlatformBridge {
  @override
  final bool supportsScreenshotProtection;
  @override
  final bool supportsShakeToDiscreet;
  @override
  final bool supportsLocalNotifications;
  @override
  final bool supportsBackgroundAlerts;
  @override
  final bool supportsHomeWidget;
  @override
  final bool supportsSaf;
  @override
  bool get supportsApkInstall => false;
  @override
  bool get supportsBackupExclusion => false;

  bool iosGoogleConfigured = false;
  bool flagSecureResult = true;
  bool shakeResult = true;
  bool notificationPermissionGranted = true;

  int requestNotificationPermissionCalls = 0;
  int scheduleBackgroundAlertsCalls = 0;
  String? lastScheduledDcaJson;
  String? lastScheduledAlertsJson;
  final List<int> postedNotificationIds = [];
  final List<bool> flagSecureCalls = [];
  final List<bool> shakeCalls = [];

  _FakePlatformBridge({
    this.supportsScreenshotProtection = false,
    this.supportsShakeToDiscreet = false,
    this.supportsLocalNotifications = false,
    this.supportsBackgroundAlerts = false,
    this.supportsHomeWidget = false,
    this.supportsSaf = false,
  });

  @override
  bool get shouldDispatchHomeWidgetUpdate => supportsHomeWidget;

  @override
  bool get shouldDispatchHomeWidgetClear => supportsHomeWidget;

  @override
  void registerShakeListener(VoidCallback? callback) {}

  @override
  Future<bool> setShakeDetectorEnabled(bool enabled) async {
    if (!supportsShakeToDiscreet) return false;
    shakeCalls.add(enabled);
    return shakeResult;
  }

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    if (!supportsScreenshotProtection) return false;
    flagSecureCalls.add(enabled);
    return flagSecureResult;
  }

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
      supportsHomeWidget;

  @override
  Future<bool> clearHomeWidget() async => supportsHomeWidget;

  @override
  Future<bool> hasNotificationPermission() async =>
      supportsLocalNotifications && notificationPermissionGranted;

  @override
  Future<bool> requestNotificationPermission() async {
    if (!supportsLocalNotifications) return false;
    requestNotificationPermissionCalls++;
    return notificationPermissionGranted;
  }

  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String lang = '',
  }) async {
    if (!supportsLocalNotifications) return false;
    postedNotificationIds.add(id);
    return true;
  }

  @override
  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) async {
    if (!supportsBackgroundAlerts) return false;
    scheduleBackgroundAlertsCalls++;
    lastScheduledAlertsJson = alertsJson;
    lastScheduledDcaJson = dcaJson;
    return true;
  }

  @override
  Future<bool> isIosGoogleSignInConfigured() async => iosGoogleConfigured;

  @override
  Future<String> getDeviceAbi() async => 'arm64-v8a';

  @override
  Future<bool> verifyApkMatchesInstalledSignature(
    String filePath, {
    String? expectedCertSha256,
  }) async =>
      true;

  @override
  Future<void> installApk(String filePath, {String? expectedCertSha256}) async {}

  @override
  Future<String?> getAppVersion() async => '1.10.6';

  @override
  Future<String?> extractPdfText(Uint8List pdfBytes) async => null;

  @override
  Future<({String uri, String name, Uint8List bytes})?> openSafDocument() async => null;

  @override
  Future<Uint8List?> readSafUri(String uri) async => null;

  @override
  Future<bool> writeSafUri(String uri, Uint8List bytes) async => false;

  @override
  Future<bool> excludeFromBackup(String path) async => supportsBackupExclusion;
}

class _InMemoryVault extends SecureVaultService {
  final Map<String, String> _passwords = {};
  (String, String, String)? webDav;
  String? _alertsJson;

  _InMemoryVault({this.webDav});

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    _passwords[portfolioId] = password;
  }

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => _passwords[portfolioId];

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {
    _passwords.remove(portfolioId);
  }

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => webDav;

  @override
  Future<void> saveWebDavCredentials({
    required String url,
    required String username,
    required String password,
  }) async {
    webDav = (url, username, password);
  }

  @override
  Future<String?> readPriceAlertsJson() async => _alertsJson;

  @override
  Future<void> savePriceAlertsJson(String json) async {
    _alertsJson = json;
  }
}

class _UnconfiguredIosDriveTransport implements GoogleDriveTransport {
  int signInCalls = 0;

  @override
  DriveAccount? get currentUser => null;

  @override
  bool get isSignedIn => false;

  @override
  bool get isPlatformSupported => true;

  @override
  Future<bool> isConfigurationReady() async => false;

  @override
  Future<DriveAccount?> signIn({bool silent = false}) async {
    signInCalls++;
    return null;
  }

  @override
  Future<void> signOut() async {}

  @override
  Future<DriveApiSession?> openSession() async => null;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('de_DE');
  });

  group('1. iOS Google Sign-In Guard & Honest Platform Capabilities', () {
    test('GoogleDriveSyncService fails closed when iOS OAuth configuration is missing', () async {
      final transport = _UnconfiguredIosDriveTransport();
      final drive = GoogleDriveSyncService(transport: transport);

      expect(await drive.isConfigurationReady(), isFalse);
      final entry = PortfolioFileEntry(
        id: 'p1',
        name: 'MyPortfolio',
        localPath: '/tmp/nonexistent.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026, 6, 15),
      );
      final res = await drive.syncEntry(entry, localMd5: 'abc');
      expect(res.status, SyncStatus.notConnected);
      expect(transport.signInCalls, 0);
    });

    test('iOS Info.plist declares GIDClientID and CFBundleURLTypes for Google Sign-In', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('<key>GIDClientID</key>'));
      expect(plist, contains('<key>CFBundleURLTypes</key>'));
      expect(plist, contains('REVERSED_GID_CLIENT_ID'));
    });

    test('AppSettingsNotifier never fakes enabled toggles on unsupported platforms (iOS/Linux)', () async {
      final prefs = InMemoryPreferencesStore({
        AppPrefKeys.screenshotProtection: true,
        AppPrefKeys.shakeDiscreet: true,
        AppPrefKeys.widgetDiscreet: true,
      });
      final unsupportedPlatform = _FakePlatformBridge(
        supportsScreenshotProtection: false,
        supportsShakeToDiscreet: false,
        supportsHomeWidget: false,
      );

      final notifier = AppSettingsNotifier(
        preferences: prefs,
        platform: unsupportedPlatform,
      );
      await Future<void>.delayed(Duration.zero);

      expect(notifier.testSettingsState.screenshotProtectionEnabled, isFalse);
      expect(notifier.testSettingsState.shakeToToggleDiscreet, isFalse);
      expect(notifier.testSettingsState.widgetDiscreetMode, isFalse);

      expect(await notifier.setScreenshotProtection(true), isFalse);
      expect(await notifier.setShakeToToggleDiscreet(true), isFalse);
      expect(await notifier.setWidgetDiscreetMode(true), isFalse);
      expect(notifier.testSettingsState.screenshotProtectionEnabled, isFalse);
      expect(notifier.testSettingsState.shakeToToggleDiscreet, isFalse);
      expect(notifier.testSettingsState.widgetDiscreetMode, isFalse);
    });

    test('AppSettingsNotifier enables toggles and invokes PlatformBridge on Android', () async {
      final prefs = InMemoryPreferencesStore();
      final androidPlatform = _FakePlatformBridge(
        supportsScreenshotProtection: true,
        supportsShakeToDiscreet: true,
        supportsHomeWidget: true,
      );

      final notifier = AppSettingsNotifier(
        preferences: prefs,
        platform: androidPlatform,
      );
      await Future<void>.delayed(Duration.zero);

      expect(notifier.testSettingsState.screenshotProtectionEnabled, isTrue);
      expect(notifier.testSettingsState.shakeToToggleDiscreet, isTrue);

      expect(await notifier.setScreenshotProtection(false), isTrue);
      expect(androidPlatform.flagSecureCalls, [false]);
      expect(await prefs.getBool(AppPrefKeys.screenshotProtection), isFalse);

      expect(await notifier.setShakeToToggleDiscreet(false), isTrue);
      expect(androidPlatform.shakeCalls, [false]);
      expect(await prefs.getBool(AppPrefKeys.shakeDiscreet), isFalse);
    });

    testWidgets('SettingsAndSyncScreen disables unsupported platform switches instead of showing fake enabled state',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      late Directory tempDir;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('pp_settings_caps_');
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });
      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVault();
      final unsupported = _FakePlatformBridge(
        supportsScreenshotProtection: false,
        supportsShakeToDiscreet: false,
        supportsHomeWidget: false,
        supportsSaf: false,
      );
      final prefs = InMemoryPreferencesStore();
      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        preferences: prefs,
        platform: unsupported,
        autoInit: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformBridgeProvider.overrideWithValue(unsupported),
            appPreferencesProvider.overrideWithValue(prefs),
            secureVaultProvider.overrideWithValue(vault),
            storageRepositoryProvider.overrideWithValue(repo),
            portfolioProvider.overrideWith((_) => ctrl),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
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
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      for (final label in const [
        'Block screenshots & app switcher preview',
        'Shake to hide / show',
        'Discreet Android widget (% only)',
      ]) {
        await tester.scrollUntilVisible(
          find.text(label),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        final tile = tester.widget<SwitchListTile>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(SwitchListTile),
          ),
        );
        expect(tile.value, isFalse, reason: '$label must not appear enabled when unsupported');
        expect(tile.onChanged, isNull, reason: '$label must be disabled when unsupported');
      }
    });
  });

  group('2. DCA Month-End Clamping, Collision-Free Alert IDs & Permission Request', () {
    test('computeNextDcaDate preserves days 29-31 and clamps to true month-end including leap years', () {
      final start = DateTime(2025, 1, 31);
      expect(computeNextDcaDate(start, 1, now: DateTime(2026, 2, 1)), DateTime(2026, 2, 28));
      expect(computeNextDcaDate(start, 1, now: DateTime(2026, 3, 1)), DateTime(2026, 3, 31));
      expect(computeNextDcaDate(start, 1, now: DateTime(2026, 4, 1)), DateTime(2026, 4, 30));
      expect(computeNextDcaDate(start, 1, now: DateTime(2028, 2, 1)), DateTime(2028, 2, 29));
    });

    test('stableAlertNotificationId is deterministic and avoids index collisions', () {
      final id1 = stableAlertNotificationId('rule-alpha');
      final id2 = stableAlertNotificationId('rule-beta');
      expect(id1, stableAlertNotificationId('rule-alpha'));
      expect(id1, isNot(id2));
      expect(id1, greaterThanOrEqualTo(100000));
    });

    test('BackgroundAlertsScheduler requests notification permission when scheduling interactive updates and sends stable DCA plan IDs',
        () async {
      final prefs = InMemoryPreferencesStore({AppPrefKeys.locale: 'en'});
      final vault = _InMemoryVault();
      final androidPlatform = _FakePlatformBridge(
        supportsLocalNotifications: true,
        supportsBackgroundAlerts: true,
      );

      final sec = Security(uuid: 'sec-1', name: 'MSCI World', tickerSymbol: 'CW8.PA', currencyCode: 'EUR');
      final acc = Account(uuid: 'acc-1', name: 'PEA Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'PEA');
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
        plans: [
          InvestmentPlan(
            name: 'Monthly ETF',
            securityUuid: sec.uuid,
            portfolioUuid: port.uuid,
            accountUuid: acc.uuid,
            startDate: DateTime(2025, 1, 31),
            intervalMonths: 1,
            amountRaw: PpScale.doubleToAmount(500),
          ),
        ],
      );

      final ok = await BackgroundAlertsScheduler.syncForClient(
        client,
        vault: vault,
        platform: androidPlatform,
        preferences: prefs,
        requestPermission: true,
      );

      expect(ok, isTrue);
      expect(androidPlatform.requestNotificationPermissionCalls, 1);
      expect(androidPlatform.scheduleBackgroundAlertsCalls, 1);
      final dcaList = jsonDecode(androidPlatform.lastScheduledDcaJson!) as List<dynamic>;
      expect(dcaList, hasLength(1));
      expect((dcaList.first as Map<String, dynamic>)['id'], isNotEmpty);
      expect((dcaList.first as Map<String, dynamic>)['startDate'], '2025-01-31');
    });
  });

  group('3. Modular Architecture: Focused Services, Shared Singletons & Unified SyncTransport', () {
    test('PortfolioCrudService applies and rolls back multi-currency DCA cleanly in isolation',
        () async {
      PortfolioClient buildClient() {
        final eurAcc = Account(uuid: 'acc-eur', name: 'EUR Cash', currencyCode: 'EUR');
        final port = Portfolio(uuid: 'port-1', name: 'Main');
        final usdSec = Security(
          uuid: 'sec-usd',
          name: 'Apple',
          currencyCode: 'USD',
          prices: [SecurityPrice(date: DateTime(2026, 6, 15), valueRaw: PpScale.doubleToPrice(200.0))],
        );
        final plan = InvestmentPlan(
          name: 'Apple DCA',
          securityUuid: usdSec.uuid,
          portfolioUuid: port.uuid,
          accountUuid: eurAcc.uuid,
          startDate: DateTime(2026, 1, 31),
          intervalMonths: 1,
          amountRaw: PpScale.doubleToAmount(1000.0),
        );
        return PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [eurAcc],
          portfolios: [port],
          securities: [usdSec],
          plans: [plan],
          exchangeRates: {
            'EUR/USD': {DateTime(2026, 6, 15): 1.10},
          },
        );
      }

      // 1. Successful execution creates linked portfolio+account txs with GROSS_VALUE FX unit.
      final okClient = buildClient();
      final okCrud = PortfolioCrudService.inMemory(okClient);
      await okCrud.executeInvestmentPlanNow(
        okClient.plans.single.internalId,
        customDate: DateTime(2026, 6, 15),
      );
      expect(okClient.portfolios.single.transactions, hasLength(1));
      expect(okClient.accounts.single.transactions, hasLength(1));
      expect(okClient.plans.single.transactionUuids, hasLength(1));
      expect(
        okClient.portfolios.single.transactions.single.units
            .any((u) => u.type == TransactionUnitType.grossValue),
        isTrue,
      );

      // 2. Simulated persistence failure triggers full atomic rollback.
      final failClient = buildClient();
      final failCrud = PortfolioCrudService.inMemory(failClient, failPersist: true);
      await expectLater(
        failCrud.executeInvestmentPlanNow(
          failClient.plans.single.internalId,
          customDate: DateTime(2026, 6, 15),
        ),
        throwsStateError,
      );
      expect(failClient.portfolios.single.transactions, isEmpty);
      expect(failClient.accounts.single.transactions, isEmpty);
      expect(failClient.plans.single.transactionUuids, isEmpty);
    });

    test('SyncCoordinator orchestrates WebDAV upload, 412 conflict, and remote reload via WebDavSyncTransport',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_webdav_coord_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVault(
        webDav: ('https://cloud.example.com/dav/', 'alice', 'secret'),
      );
      final prefs = InMemoryPreferencesStore();
      final platform = _FakePlatformBridge();

      final localClient = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      localClient.securities.first.name = 'LOCAL_NAME';
      final localBytes = PortfolioXmlCodec.encodeBytes(localClient, format: PortfolioFileFormat.zip);
      final (entry, _) = await repo.importBytes(displayName: 'WebDavPort', bytes: localBytes);

      final remoteClient = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      remoteClient.securities.first.name = 'REMOTE_SERVER_NAME';
      final remoteBytes =
          PortfolioXmlCodec.encodeBytes(remoteClient, format: PortfolioFileFormat.zip);

      int putAttempt = 0;
      final mockHttp = MockClient.streaming((req, _) async {
        if (req.method == 'PUT') {
          putAttempt++;
          if (putAttempt == 1) {
            return http.StreamedResponse(
              const Stream.empty(),
              204,
              headers: {'etag': '"etag-v1"'},
            );
          }
          // Second PUT triggers HTTP 412 conflict!
          return http.StreamedResponse(const Stream.empty(), 412);
        }
        if (req.method == 'GET') {
          return http.StreamedResponse(
            Stream.value(remoteBytes),
            200,
            headers: {'etag': '"etag-v2"'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final webDavSvc = WebDavSyncService(httpClient: mockHttp);
      addTearDown(webDavSvc.close);

      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        preferences: prefs,
        platform: platform,
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final sync = SyncCoordinator(
        controller: ctrl,
        drive: GoogleDriveSyncService(platformBridge: platform),
        webDav: webDavSvc,
      );

      await ctrl.switchPortfolio(entry);

      // 1. Upload via unified SyncCoordinator/WebDavSyncTransport
      final uploadRes = await sync.syncWithWebDav();
      expect(uploadRes.kind, SyncTransportKind.webDav);
      expect(uploadRes.status, SyncStatus.uploaded);
      expect(ctrl.debugPortfolioState.activeEntry?.webdavEtag, '"etag-v1"');
      expect(ctrl.debugPortfolioState.activeEntry?.hasUnsyncedChanges, isFalse);

      // 2. Subsequent PUT returning 412 maps cleanly to SyncStatus.conflict
      final conflictRes = await sync.syncWithWebDav();
      expect(conflictRes.status, SyncStatus.conflict);
      expect(conflictRes.remoteId, isNotNull);

      // 3. Resolving conflict keeps remote bytes in-place with updated ETag
      final resolved = await sync.resolveWebDavConflictKeepRemote(conflictRes.remoteId!);
      expect(resolved.status, SyncStatus.downloaded);
      expect(ctrl.debugPortfolioState.client?.securities.first.name, 'REMOTE_SERVER_NAME');
      expect(ctrl.debugPortfolioState.activeEntry?.webdavEtag, '"etag-v2"');
    });

    test('Default constructors reuse a single SecureVaultService and AppPreferencesStore instance across all sibling services',
        () {
      final repo = PortfolioStorageRepository();
      final ctrl = PortfolioController(storage: repo, autoInit: false);
      addTearDown(ctrl.dispose);

      // Omitting optional vault/preferences must instantiate each ONCE and share it.
      expect(identical(ctrl.vault, ctrl.homeWidget.vault), isTrue);
      expect(identical(ctrl.preferences, ctrl.homeWidget.preferences), isTrue);

      final files = PortfolioFilesService(ctrl);
      expect(identical(files.storage, ctrl.storage), isTrue);
      expect(identical(files.vault, ctrl.vault), isTrue);

      final quotes = QuoteRefreshService(ctrl, quotes: LiveQuoteService());
      expect(identical(quotes.storage, ctrl.storage), isTrue);
      expect(identical(quotes.preferences, ctrl.preferences), isTrue);

      final sync = SyncCoordinator(controller: ctrl);
      expect(identical(sync.storage, ctrl.storage), isTrue);
      expect(identical(sync.vault, ctrl.vault), isTrue);
      expect(identical(sync.preferences, ctrl.preferences), isTrue);
      expect(identical(sync.webDavTransport.vault, ctrl.vault), isTrue);
      expect(identical(sync.webDavTransport.storage, ctrl.storage), isTrue);
    });

    test('Riverpod providers compose PortfolioController with CRUD, Files, Quotes, and Sync services end-to-end',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_provider_wiring_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVault();
      final prefs = InMemoryPreferencesStore();
      final platform = _FakePlatformBridge();

      final container = ProviderContainer(
        overrides: [
          storageRepositoryProvider.overrideWithValue(repo),
          secureVaultProvider.overrideWithValue(vault),
          appPreferencesProvider.overrideWithValue(prefs),
          platformBridgeProvider.overrideWithValue(platform),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(portfolioProvider.notifier);
      final crud = container.read(portfolioCrudProvider);
      final files = container.read(portfolioFilesProvider);
      final sync = container.read(syncCoordinatorProvider);
      final quotes = container.read(quoteRefreshServiceProvider);

      // Every provider shares the exact container singletons.
      expect(identical(ctrl.vault, vault), isTrue);
      expect(identical(ctrl.homeWidget.vault, vault), isTrue);
      expect(identical(files.vault, vault), isTrue);
      expect(identical(sync.vault, vault), isTrue);
      expect(identical(sync.webDavTransport.vault, vault), isTrue);
      expect(identical(quotes.preferences, prefs), isTrue);

      // Wait for autoInit to settle, then exercise Files -> CRUD -> Snapshot -> Restore flow.
      for (int i = 0; i < 40 && container.read(portfolioProvider).isLoading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }

      await files.createBlankPortfolio('Modular Test', 'EUR');
      expect(container.read(portfolioProvider).activeEntry?.name, 'Modular Test');
      expect(container.read(portfolioProvider).client?.accounts, hasLength(1));

      await files.createManualSnapshot();
      final snapshots = await files.listSnapshotsForActive();
      expect(snapshots, hasLength(1));

      await crud.saveAccount(uuid: 'acc-added', name: 'Added Via Crud', currencyCode: 'EUR');
      expect(
        container.read(portfolioProvider).client?.accounts.any((a) => a.uuid == 'acc-added'),
        isTrue,
      );

      // Restoring snapshot reverts the CRUD addition through PortfolioFilesService.
      await files.restoreSnapshot(snapshots.single);
      expect(
        container.read(portfolioProvider).client?.accounts.any((a) => a.uuid == 'acc-added'),
        isFalse,
      );
    });
  });
}

extension on AppSettingsNotifier {
  // ignore: invalid_use_of_protected_member
  AppSettingsState get testSettingsState => state;
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get debugPortfolioState => state;
}
