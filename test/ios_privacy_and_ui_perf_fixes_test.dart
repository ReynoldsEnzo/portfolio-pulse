import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/dividends/dividends_screen.dart';
import 'package:portfolio_pulse/features/holdings/holdings_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/features/taxonomies/taxonomies_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingWidgetPlatformBridge implements PlatformBridge {
  final List<({String name, String wealth, String perf, bool discreet})> widgetUpdates = [];
  Completer<void>? nextWidgetUpdate;

  @override
  bool get supportsScreenshotProtection => true;
  @override
  bool get supportsShakeToDiscreet => false;
  @override
  bool get supportsLocalNotifications => false;
  @override
  bool get supportsBackgroundAlerts => false;
  @override
  bool get supportsHomeWidget => true;
  @override
  bool get supportsSaf => false;
  @override
  bool get supportsApkInstall => false;
  @override
  bool get supportsBackupExclusion => false;
  @override
  bool get shouldDispatchHomeWidgetUpdate => true;
  @override
  bool get shouldDispatchHomeWidgetClear => true;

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
  }) async {
    widgetUpdates.add((name: name, wealth: wealth, perf: perf, discreet: discreet));
    if (nextWidgetUpdate != null && !nextWidgetUpdate!.isCompleted) {
      nextWidgetUpdate!.complete();
    }
    return true;
  }

  @override
  Future<bool> clearHomeWidget() async => true;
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
  Future<bool> excludeFromBackup(String path) async => false;
}

class _InMemoryVault extends SecureVaultService {
  @override
  Future<String?> readPriceAlertsJson() async => null;

  @override
  Future<void> savePriceAlertsJson(String json) async {}
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('de_DE');
  });

  group('1. iOS Screenshot & App-Switcher Privacy Overlay', () {
    test('SceneDelegate and AppDelegate implement native iOS privacy overlay & setFlagSecure bridge', () {
      final sceneDelegate = File('ios/Runner/SceneDelegate.swift').readAsStringSync();
      final appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      final nativeBridge = File('lib/core/security/native_bridge.dart').readAsStringSync();

      expect(sceneDelegate, contains('sceneWillResignActive'));
      expect(sceneDelegate, contains('sceneDidEnterBackground'));
      expect(sceneDelegate, contains('sceneDidBecomeActive'));
      expect(sceneDelegate, contains('capturedDidChangeNotification'));
      expect(sceneDelegate, contains('PrivacyOverlayManager.shared.showOverlay'));
      expect(sceneDelegate, contains('PrivacyOverlayManager.shared.hideOverlay'));

      expect(appDelegate, contains('case "setFlagSecure":'));
      expect(appDelegate, contains('class PrivacyOverlayManager'));
      expect(appDelegate, contains('applicationWillResignActive'));
      expect(appDelegate, contains('applicationDidBecomeActive'));

      expect(
        nativeBridge,
        contains('bool get supportsScreenshotProtection => Platform.isAndroid || Platform.isIOS;'),
      );
    });
  });

  group('2. Zero statSync() in UI build() & Async SnapshotFileInfo', () {
    test('UI screens contain zero statSync() calls and PortfolioFilesService resolves SnapshotFileInfo asynchronously',
        () async {
      SharedPreferences.setMockInitialValues({});
      final recoverySrc =
          File('lib/features/dashboard/widgets/dashboard_recovery_view.dart').readAsStringSync();
      final settingsSrc =
          File('lib/features/settings/settings_and_sync_screen.dart').readAsStringSync();
      expect(recoverySrc, isNot(contains('statSync(')));
      expect(settingsSrc, isNot(contains('statSync(')));

      final tempDir = await Directory.systemTemp.createTemp('pp_snap_meta_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
      );
      final (entry, _) = await repo.importBytes(
        displayName: 'Snap Meta Test',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip),
      );
      await repo.createManualBackup(entry);

      final ctrl = PortfolioController(
        storage: repo,
        vault: _InMemoryVault(),
        preferences: InMemoryPreferencesStore(),
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      await ctrl.initialize();

      final files = PortfolioFilesService(ctrl);
      final infos = await files.listSnapshotInfosForActive();
      expect(infos, hasLength(1));
      expect(infos.single.sizeBytes, greaterThan(0));
      expect(infos.single.file.existsSync(), isTrue);
    });
  });

  group('3. Isolate-Offloaded Correlation Matrix & Zero Duplicate Home Widget Isolates', () {
    test('riskAndFeesBundleProvider computes correlation matrix off the UI thread via Isolate.run', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_risk_iso_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final (entry, _) = await repo.importBytes(
        displayName: 'Risk Isolate Test',
        bytes: PortfolioXmlCodec.encodeBytes(demo, format: PortfolioFileFormat.zip),
      );

      final container = ProviderContainer(
        overrides: [
          storageRepositoryProvider.overrideWithValue(repo),
          secureVaultProvider.overrideWithValue(_InMemoryVault()),
          useIsolateAnalyticsProvider.overrideWithValue(true),
          portfolioProvider.overrideWith((ref) {
            return PortfolioController.withServices(
              storage: repo,
              vault: ref.read(secureVaultProvider),
              preferences: InMemoryPreferencesStore(),
              homeWidget: ref.read(homeWidgetSyncServiceProvider),
              autoInit: false,
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final analyticsDone = Completer<void>();
      final riskDone = Completer<void>();
      final subAnalytics = container.listen(analyticsBundleProvider, (_, next) {
        if (next.statement != null && !next.isComputing && !analyticsDone.isCompleted) {
          analyticsDone.complete();
        }
      });
      final subRisk = container.listen(riskAndFeesBundleProvider, (_, next) {
        if (next.data != null && !next.isComputing && !riskDone.isCompleted) {
          riskDone.complete();
        }
      });
      addTearDown(subAnalytics.close);
      addTearDown(subRisk.close);

      final ctrl = container.read(portfolioProvider.notifier);
      final riskNotifier = container.read(riskAndFeesBundleProvider.notifier);

      await ctrl.switchPortfolio(entry);
      await analyticsDone.future.timeout(const Duration(seconds: 10));
      await riskDone.future.timeout(const Duration(seconds: 10));

      expect(riskNotifier.isolateLaunchCount, 1);
      final risk = container.read(riskAndFeesAnalyticsProvider);
      expect(risk, isNotNull);
      expect(risk!.correlation.securities.length, greaterThanOrEqualTo(2));
      expect(risk.correlation.matrix[0][0], closeTo(1.0, 1e-9));
    });

    test('HomeWidgetSyncService reuses analyticsBundleProvider output with zero duplicate Isolate spawns', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_widget_dedup_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final (entry, _) = await repo.importBytes(
        displayName: 'Widget Dedup',
        bytes: PortfolioXmlCodec.encodeBytes(demo, format: PortfolioFileFormat.zip),
      );

      final platform = _RecordingWidgetPlatformBridge();
      final prefs = InMemoryPreferencesStore();
      final vault = _InMemoryVault();

      final container = ProviderContainer(
        overrides: [
          platformBridgeProvider.overrideWithValue(platform),
          appPreferencesProvider.overrideWithValue(prefs),
          secureVaultProvider.overrideWithValue(vault),
          storageRepositoryProvider.overrideWithValue(repo),
          useIsolateAnalyticsProvider.overrideWithValue(true),
          portfolioProvider.overrideWith((ref) {
            return PortfolioController.withServices(
              storage: repo,
              vault: vault,
              preferences: prefs,
              homeWidget: ref.read(homeWidgetSyncServiceProvider),
              autoInit: false,
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      // Mount analyticsBundleProvider so it attaches the home widget analytics bridge.
      final sub = container.listen(analyticsBundleProvider, (_, _) {});
      addTearDown(sub.close);

      final homeWidgetSvc = container.read(homeWidgetSyncServiceProvider);
      final ctrl = container.read(portfolioProvider.notifier);

      // 1. Load portfolio -> analyticsBundleProvider runs 1 Isolate and pushes widget payload directly.
      platform.nextWidgetUpdate = Completer<void>();
      await ctrl.switchPortfolio(entry);
      await platform.nextWidgetUpdate!.future.timeout(const Duration(seconds: 10));

      expect(platform.widgetUpdates, hasLength(1));
      expect(platform.widgetUpdates.last.name, 'Widget Dedup');
      expect(homeWidgetSvc.isolateSpawnCount, 0);

      // 2. Period change -> analyticsBundleProvider updates widget directly with 0 widget Isolates.
      platform.nextWidgetUpdate = Completer<void>();
      ctrl.setPeriod(ReportingPeriod.p3M);
      await platform.nextWidgetUpdate!.future.timeout(const Duration(seconds: 10));
      expect(platform.widgetUpdates, hasLength(2));
      expect(homeWidgetSvc.isolateSpawnCount, 0);

      // 3. Discreet toggle -> hits cached widget metrics with 0 widget Isolates.
      platform.nextWidgetUpdate = Completer<void>();
      await ctrl.refreshHomeWidgetNow(overrideDiscreet: true);
      await platform.nextWidgetUpdate!.future.timeout(const Duration(seconds: 5));
      expect(platform.widgetUpdates, hasLength(3));
      expect(platform.widgetUpdates.last.discreet, isTrue);
      expect(homeWidgetSvc.isolateSpawnCount, 0);
    });
  });

  group('4. Memoized Taxonomy Report (Zero Recompute per Keystroke) & Virtualized Lists', () {
    Widget wrapApp(
      Widget child, {
      required PortfolioController controller,
      required PortfolioStorageRepository repo,
    }) {
      return ProviderScope(
        overrides: [
          useIsolateAnalyticsProvider.overrideWithValue(false),
          storageRepositoryProvider.overrideWithValue(repo),
          secureVaultProvider.overrideWithValue(_InMemoryVault()),
          appPreferencesProvider.overrideWithValue(InMemoryPreferencesStore()),
          portfolioProvider.overrideWith((_) => controller),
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
          home: child,
        ),
      );
    }

    testWidgets('Typing into TaxonomiesScreen buy-only rebalance field does not recompute taxonomyReportProvider',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = Directory.systemTemp.createTempSync('pp_taxo_memo_');
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final entry = PortfolioFileEntry(
        id: 'taxo-entry',
        name: 'Taxo Test',
        localPath: '${tempDir.path}/taxo.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026, 6, 15),
      );
      final ctrl = PortfolioController(
        storage: repo,
        vault: _InMemoryVault(),
        autoInit: false,
        initialState: PortfolioState(
          isLoading: false,
          client: demo,
          activeEntry: entry,
          entries: [entry],
          revision: 1,
        ),
      );

      await tester.pumpWidget(wrapApp(const TaxonomiesScreen(), controller: ctrl, repo: repo));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(TaxonomiesScreen)));
      final taxId = demo.taxonomies.first.id;
      final reportBefore = container.read(taxonomyReportProvider(taxId));
      expect(reportBefore, isNotNull);

      // Type multiple keystrokes into the buy-only cash input
      final cashField = find.byType(TextField).first;
      await tester.enterText(cashField, '1250');
      await tester.pump();
      await tester.enterText(cashField, '2500');
      await tester.pump();

      final reportAfter = container.read(taxonomyReportProvider(taxId));
      expect(identical(reportBefore, reportAfter), isTrue);
    });

    testWidgets('Dashboard, Holdings, SecurityDetail, and Dividends lazily virtualize large datasets via SliverList',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = Directory.systemTemp.createTempSync('pp_virt_');
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final acc = Account(uuid: 'acc-1', name: 'Main Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Main Depot', referenceAccountUuid: acc.uuid);
      final secs = <Security>[];

      for (int i = 0; i < 120; i++) {
        final sec = Security(
          uuid: 'sec-$i',
          name: 'Virtualized Asset #$i',
          tickerSymbol: 'VA$i',
          currencyCode: 'EUR',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 100.0 + i)],
        );
        secs.add(sec);
        port.transactions.add(
          PortfolioTransaction(
            uuid: 'ptx-$i',
            date: DateTime(2026, 1, 1).add(Duration(days: i)),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        );
        acc.transactions.add(
          AccountTransaction(
            uuid: 'div-$i',
            date: DateTime(2026, 2, 1).add(Duration(days: i % 90)),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(15.0 + i),
            type: AccountTransactionType.dividends,
            securityUuid: sec.uuid,
          ),
        );
      }

      // Add 120 transactions on sec-0 to verify SecurityDetailScreen transaction history virtualization
      for (int t = 0; t < 120; t++) {
        port.transactions.add(
          PortfolioTransaction(
            uuid: 'sec0-tx-$t',
            date: DateTime(2025, 1, 1).add(Duration(days: t)),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(50.0 + t),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.buy,
            securityUuid: 'sec-0',
          ),
        );
      }

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: secs,
      );
      final entry = PortfolioFileEntry(
        id: 'virt-entry',
        name: 'Large Portfolio',
        localPath: '${tempDir.path}/large.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026, 6, 15),
      );
      PortfolioController makeCtrl() => PortfolioController(
            storage: repo,
            vault: _InMemoryVault(),
            autoInit: false,
            initialState: PortfolioState(
              isLoading: false,
              client: client,
              activeEntry: entry,
              entries: [entry],
              revision: 1,
            ),
          );

      // 1. DashboardScreen uses CustomScrollView + SliverList and does NOT eagerly build offscreen item #1 (lowest value -> sorted last)
      await tester.pumpWidget(wrapApp(const DashboardScreen(), controller: makeCtrl(), repo: repo));
      await tester.pumpAndSettle();
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(SliverList, skipOffstage: false), findsOneWidget);
      expect(find.text('Virtualized Asset #1'), findsNothing);

      // 2. HoldingsScreen uses CustomScrollView + SliverList and lazily virtualizes 120 positions
      await tester.pumpWidget(wrapApp(const HoldingsScreen(), controller: makeCtrl(), repo: repo));
      await tester.pumpAndSettle();
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(SliverList, skipOffstage: false), findsAtLeastNWidgets(1));
      expect(find.text('Virtualized Asset #1'), findsNothing);

      // 3. SecurityDetailScreen uses CustomScrollView + SliverList for 121 security transactions
      await tester.pumpWidget(
        wrapApp(const SecurityDetailScreen(securityUuid: 'sec-0'), controller: makeCtrl(), repo: repo),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(SliverList, skipOffstage: false), findsOneWidget);

      // 4. DividendsScreen uses CustomScrollView + SliverList for 120 dividend breakdown rows
      await tester.pumpWidget(wrapApp(const DividendsScreen(), controller: makeCtrl(), repo: repo));
      await tester.pumpAndSettle();
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(SliverList, skipOffstage: false), findsOneWidget);
      expect(find.text('Virtualized Asset #1'), findsNothing);
    });
  });
}
