import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/background_alerts_scheduler.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/fire/fire_simulator_screen.dart';
import 'package:portfolio_pulse/features/holdings/holdings_screen.dart';
import 'package:portfolio_pulse/features/performance/performance_screen.dart';
import 'package:portfolio_pulse/features/risk/risk_and_fees_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/features/taxonomies/taxonomies_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemVault extends SecureVaultService {
  String? alertsJson;

  @override
  Future<String?> readPriceAlertsJson() async => alertsJson;

  @override
  Future<void> savePriceAlertsJson(String json) async {
    alertsJson = json;
  }

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => null;

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {}

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {}
}

class _MemPrefs implements AppPreferencesStore {
  final Map<String, Object> _map = {};

  @override
  Future<bool?> getBool(String key) async => _map[key] as bool?;

  @override
  Future<int?> getInt(String key) async => _map[key] as int?;

  @override
  Future<String?> getString(String key) async => _map[key] as String?;

  @override
  Future<bool> containsKey(String key) async => _map.containsKey(key);

  @override
  Future<void> setBool(String key, bool value) async => _map[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _map[key] = value;

  @override
  Future<void> setString(String key, String value) async => _map[key] = value;

  @override
  Future<void> remove(String key) async => _map.remove(key);
}

class _SpyPlatformBridge extends MethodChannelPlatformBridge {
  int requestPermissionCalls = 0;
  bool? lastScheduleRequestPermission;
  String? lastDcaJson;

  @override
  bool get supportsLocalNotifications => true;

  @override
  Future<bool> requestNotificationPermission() async {
    requestPermissionCalls++;
    return true;
  }

  @override
  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) async {
    lastDcaJson = dcaJson;
    lastScheduleRequestPermission = requestPermission;
    return true;
  }
}

Widget _wrapApp(Widget child, {List<Override> overrides = const []}) {
  return ProviderScope(
    overrides: [
      useIsolateAnalyticsProvider.overrideWithValue(false),
      ...overrides,
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppFormatters.defaultLocale = 'en_US';
  });

  group('1. Analytics & Storage Pass 2 fixes', () {
    test('computeTaxonomyReport normalizes unnormalized sibling weights (> 100%) like kommer.xml', () {
      final secs = List.generate(
        5,
        (i) => Security(
          uuid: 'sec-$i',
          name: 'ETF $i',
          currencyCode: 'EUR',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 100.0)],
        ),
      );
      final port = Portfolio(
        uuid: 'p-1',
        name: 'Depot',
        transactions: [
          for (final s in secs)
            PortfolioTransaction(
              date: DateTime(2026, 1, 1),
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(1000.0),
              sharesRaw: PpScale.doubleToShares(10.0),
              type: PortfolioTransactionType.deliveryInbound,
              securityUuid: s.uuid,
            ),
        ],
      );
      // 5 siblings each with 100% (10000) -> raw sum is 500%, must normalize to 20% each!
      final children = [
        for (int i = 0; i < 5; i++)
          Classification(
            id: 'c-$i',
            name: 'Cat $i',
            weight: PpScale.weightFactor,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: secs[i].uuid,
              ),
            ],
          ),
      ];
      final tax = Taxonomy(
        id: 'tax-1',
        name: 'Kommer',
        root: Classification(id: 'root', name: 'Root', weight: PpScale.weightFactor, children: children),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: secs,
        portfolios: [port],
        taxonomies: [tax],
      );

      final report = PortfolioAnalyticsEngine.computeTaxonomyReport(client, tax);
      final targetSum = report.root.children.fold<double>(0.0, (s, n) => s + n.targetWeightRatio);
      expect(targetSum, closeTo(1.0, 1e-6));
      for (final node in report.root.children) {
        expect(node.targetWeightRatio, closeTo(0.20, 1e-6));
        expect(node.rebalanceDeltaBase, closeTo(0.0, 1e-2));
      }
    });

    test('Sortino uses N-1 sample denominator and returns finite high positive cap for zero-downside outperformers', () {
      // Steadily rising every weekday (+1% per day, strictly beating 3% risk-free rate)
      final sec = Security(
        uuid: 'sec-up',
        name: 'Rocket',
        currencyCode: 'EUR',
        prices: [
          for (int d = 1; d <= 10; d++)
            SecurityPrice.fromDouble(
              date: DateTime(2026, 6, d),
              price: 100.0 * pow(1.01, d - 1),
            ),
        ],
      );
      final port = Portfolio(
        uuid: 'p-up',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 5, 29),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 10),
        riskFreeRate: 0.03,
      );
      expect(perf.sortinoRatio.isFinite, isTrue);
      expect(perf.sortinoRatio, greaterThan(10.0));
    });

    test('computeCashFlowRebalance keeps current & post weight ratios consistent and summing to 1 with negative category', () {
      final clsPos = Classification(id: 'pos', name: 'Equities', weight: 6000);
      final clsNeg = Classification(id: 'neg', name: 'Margin', weight: 4000);
      final root = Classification(id: 'root', name: 'Root', weight: 10000, children: [clsPos, clsNeg]);
      final tax = Taxonomy(id: 't1', name: 'Alloc', root: root);
      final report = TaxonomyReport(
        taxonomy: tax,
        totalAssignedBase: 800.0,
        unassignedBase: 0.0,
        totalPortfolioBase: 800.0,
        root: ClassificationReportNode(
          classification: root,
          actualValueBase: 800.0,
          actualWeightRatio: 1.0,
          targetWeightRatio: 1.0,
          targetValueBase: 800.0,
          rebalanceDeltaBase: 0.0,
          children: [
            ClassificationReportNode(
              classification: clsPos,
              actualValueBase: 1000.0,
              actualWeightRatio: 1.25,
              targetWeightRatio: 0.60,
              targetValueBase: 480.0,
              rebalanceDeltaBase: -520.0,
              children: const [],
            ),
            ClassificationReportNode(
              classification: clsNeg,
              actualValueBase: -200.0,
              actualWeightRatio: -0.25,
              targetWeightRatio: 0.40,
              targetValueBase: 320.0,
              rebalanceDeltaBase: 520.0,
              children: const [],
            ),
          ],
        ),
      );

      final plan = PortfolioAnalyticsEngine.computeCashFlowRebalance(report, 500.0);
      final curWeightSum = plan.items.fold<double>(0.0, (s, i) => s + i.currentWeightRatio);
      final postWeightSum = plan.items.fold<double>(0.0, (s, i) => s + i.postWeightRatio);
      expect(curWeightSum, closeTo(1.0, 1e-6));
      expect(postWeightSum, closeTo(1.0, 1e-6));
      for (final item in plan.items) {
        expect(item.currentWeightRatio, greaterThanOrEqualTo(0.0));
        expect(item.postWeightRatio, greaterThanOrEqualTo(0.0));
      }
    });

    test('Same-day chained transfers P1 -> P2 -> P3 preserve original FIFO cost basis in P3', () {
      final sec = Security(
        uuid: 'sec-chain',
        name: 'Chain ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 2, 1), price: 250.0),
        ],
      );
      final p1 = Portfolio(uuid: 'p1', name: 'P1');
      final p2 = Portfolio(uuid: 'p2', name: 'P2');
      final p3 = Portfolio(uuid: 'p3', name: 'P3');

      p1.transactions.add(
        PortfolioTransaction(
          uuid: 'buy-p1',
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      );

      // Same-day chain on 2026-02-01 (when market price is 250, so market value is 2500 vs FIFO cost 1000!)
      final out1 = PortfolioTransaction(
        uuid: 't1-out',
        date: DateTime(2026, 2, 1),
        currencyCode: 'EUR',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: sec.uuid,
      );
      final in2 = PortfolioTransaction(
        uuid: 't1-in',
        date: DateTime(2026, 2, 1),
        currencyCode: 'EUR',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.transferIn,
        securityUuid: sec.uuid,
      );
      final cross1 = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: p1.uuid,
        portfolioFromTxUuid: out1.uuid,
        portfolioToUuid: p2.uuid,
        portfolioToTxUuid: in2.uuid,
      );
      out1.crossEntry = cross1;
      in2.crossEntry = cross1;

      final out2 = PortfolioTransaction(
        uuid: 't2-out',
        date: DateTime(2026, 2, 1),
        currencyCode: 'EUR',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: sec.uuid,
      );
      final in3 = PortfolioTransaction(
        uuid: 't2-in',
        date: DateTime(2026, 2, 1),
        currencyCode: 'EUR',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.transferIn,
        securityUuid: sec.uuid,
      );
      final cross2 = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: p2.uuid,
        portfolioFromTxUuid: out2.uuid,
        portfolioToUuid: p3.uuid,
        portfolioToTxUuid: in3.uuid,
      );
      out2.crossEntry = cross2;
      in3.crossEntry = cross2;

      p1.transactions.add(out1);
      p2.transactions.addAll([in2, out2]);
      p3.transactions.add(in3);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [p1, p2, p3],
      );

      final scopedP3 = PortfolioAnalyticsEngine.createFilteredClient(
        client,
        portfolioUuid: p3.uuid,
      );
      final stmtP3 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        scopedP3,
        asOfDate: DateTime(2026, 2, 1),
      );
      expect(stmtP3.positions, hasLength(1));
      // Must carry P1's original 1000 EUR FIFO cost basis, NOT 2500 EUR fallback market value!
      expect(stmtP3.positions.first.fifoCostBasisBase, closeTo(1000.0, 0.01));
    });

    test('createManualBackup is serialized through _enqueueWrite and respects renamed paths', () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass2_backup_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final client = PortfolioClient(baseCurrency: 'EUR');
      final (entry, _) = await storage.importBytes(
        displayName: 'BackupPort',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.xml),
      );
      final bak = await storage.createManualBackup(entry);
      expect(bak, isNotNull);
      expect(await bak!.exists(), isTrue);
    });
  });

  group('2. Scheduler, QuoteRefresh, RestoreSnapshot, Formatters & Alerts', () {
    test('BackgroundAlertsScheduler avoids double permission prompt and disambiguates duplicate DCA plan IDs', () async {
      final bridge = _SpyPlatformBridge();
      final vault = _MemVault();
      final prefs = _MemPrefs();
      final sec = Security(uuid: 's1', name: 'ETF', currencyCode: 'EUR');
      final planA = InvestmentPlan(
        name: 'Monthly DCA',
        securityUuid: sec.uuid,
        startDate: DateTime(2026, 1, 5),
        intervalMonths: 1,
        amountRaw: PpScale.doubleToAmount(200.0),
      );
      final planB = InvestmentPlan(
        name: 'Monthly DCA',
        securityUuid: sec.uuid,
        startDate: DateTime(2026, 1, 20),
        intervalMonths: 1,
        amountRaw: PpScale.doubleToAmount(200.0),
      );
      final planDup = InvestmentPlan(
        name: 'Monthly DCA',
        securityUuid: sec.uuid,
        startDate: DateTime(2026, 1, 20),
        intervalMonths: 1,
        amountRaw: PpScale.doubleToAmount(200.0),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        plans: [planA, planB, planDup],
      );

      await BackgroundAlertsScheduler.syncForClient(
        client,
        requestPermission: true,
        platform: bridge,
        vault: vault,
        preferences: prefs,
      );

      expect(bridge.requestPermissionCalls, 1);
      expect(bridge.lastScheduleRequestPermission, isFalse);
      final decodedPlans = (jsonDecode(bridge.lastDcaJson!) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final ids = decodedPlans.map((e) => e['id'] as String).toSet();
      expect(ids.length, 3);
    });

    test('QuoteRefreshService returns error summary instead of null on exception', () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass2_quote_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final vault = _MemVault();
      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: _MemPrefs(),
        autoInit: false,
      );
      final sec = Security(uuid: 's1', name: 'ACME', currencyCode: 'EUR', tickerSymbol: 'ACME');
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final (entry, _) = await storage.importBytes(
        displayName: 'QuotePort',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.xml),
      );
      controller.applyLoadedSession(client: client, entry: entry, entries: [entry]);

      final failingQuotes = LiveQuoteService(
        httpClient: MockClient((_) async => throw const SocketException('Offline')),
      );
      final refreshService = QuoteRefreshService(controller, quotes: failingQuotes, storage: storage);
      final summary = await refreshService.refreshLiveQuotes();
      expect(summary, isNotNull);
      expect(summary!.errors, isNotEmpty);
    });

    test('restoreSnapshot does not advance portfolioEpoch when backup restore fails', () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass2_restore_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final vault = _MemVault();
      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: _MemPrefs(),
        autoInit: false,
      );
      final client = PortfolioClient(baseCurrency: 'EUR');
      final (entry, _) = await storage.importBytes(
        displayName: 'RestorePort',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.xml),
      );
      controller.applyLoadedSession(client: client, entry: entry, entries: [entry]);

      final epochBefore = controller.portfolioEpoch;
      final badBackup = File('${tmp.path}/corrupt.bak')..writeAsStringSync('not-valid-xml');
      final filesService = PortfolioFilesService(controller, storage: storage, vault: vault);

      await expectLater(filesService.restoreSnapshot(badBackup), throwsA(anything));
      expect(controller.portfolioEpoch, epochBefore);
    });

    test('AppFormatters avoids negative zero and supports optional German dot thousands', () {
      expect(AppFormatters.currency(-0.0, currencyCode: 'EUR', locale: 'en_US'), isNot(startsWith('-')));
      expect(AppFormatters.currency(-0.001, currencyCode: 'EUR', locale: 'en_US'), isNot(startsWith('-')));
      expect(AppFormatters.compactCurrency(-0.0, currencyCode: 'EUR', locale: 'en_US'), isNot(startsWith('-')));
      expect(AppFormatters.percent(-0.00001, locale: 'en_US'), isNot(startsWith('-')));
      expect(AppFormatters.shares(-0.0, locale: 'en_US'), isNot(startsWith('-')));

      expect(
        AppFormatters.parseNumber('1.500', locale: 'de_DE', allowLocaleDotThousands: true),
        closeTo(1500.0, 1e-9),
      );
      expect(AppFormatters.parseNumber('1.234', locale: 'de_DE'), closeTo(1.234, 1e-9));
    });

    test('PriceAlertsNotifier keeps valid alerts when one stored alert JSON entry is malformed', () async {
      final vault = _MemVault();
      vault.alertsJson = jsonEncode([
        {'bad': 'entry'},
        {
          'id': 'a1',
          'securityUuid': 'sec-1',
          'securityName': 'Valid ETF',
          'currencyCode': 'EUR',
          'targetPrice': 100.0,
          'triggerAbove': true,
        },
        'not-a-map',
      ]);
      final notifier = PriceAlertsNotifier(
        vault: vault,
        preferences: _MemPrefs(),
        platform: _SpyPlatformBridge(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(notifier.state, hasLength(1));
      expect(notifier.state.first.id, 'a1');
      notifier.dispose();
    });
  });

  group('3. UI Pass 2 fixes (spinners, nested taxonomies, negative pie, benchmarks, FIRE, sub-\$1 chart)', () {
    testWidgets('RiskAndFeesScreen and PerformanceScreen do not spin infinitely when client is null', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('pp_pass2_ui_spin_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(baseDirOverride: tmp),
        vault: _MemVault(),
        preferences: _MemPrefs(),
        initialState: const PortfolioState(isLoading: false, client: null, requiresPassword: true),
        autoInit: false,
      );

      await tester.pumpWidget(
        _wrapApp(
          const RiskAndFeesScreen(),
          overrides: [portfolioProvider.overrideWith((_) => controller)],
        ),
      );
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await tester.pumpWidget(
        _wrapApp(
          const PerformanceScreen(),
          overrides: [portfolioProvider.overrideWith((_) => controller)],
        ),
      );
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('TaxonomiesScreen renders nested depth-2 nodes and handles negative values safely', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('pp_pass2_ui_taxo_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final sec = Security(
        uuid: 'sec-1',
        name: 'US ETF',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 100.0)],
      );
      final accNeg = Account(
        uuid: 'acc-margin',
        name: 'Margin',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 1, 5),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            type: AccountTransactionType.removal,
          ),
        ],
      );
      final port = Portfolio(
        uuid: 'p1',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final childUs = Classification(
        id: 'us',
        name: 'Deep US Subcategory',
        weight: 10000,
        assignments: [
          ClassificationAssignment(vehicleType: InvestmentVehicleType.security, vehicleUuid: sec.uuid),
        ],
      );
      final parentEq = Classification(id: 'eq', name: 'Equities', weight: 7000, children: [childUs]);
      final parentDebt = Classification(
        id: 'debt',
        name: 'Margin Debt',
        weight: 3000,
        assignments: [
          ClassificationAssignment(vehicleType: InvestmentVehicleType.account, vehicleUuid: accNeg.uuid),
        ],
      );
      final tax = Taxonomy(
        id: 't1',
        name: 'Deep Tax',
        root: Classification(id: 'root', name: 'Root', weight: 10000, children: [parentEq, parentDebt]),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [accNeg],
        portfolios: [port],
        taxonomies: [tax],
      );

      final controller = PortfolioController(
        storage: PortfolioStorageRepository(baseDirOverride: tmp),
        vault: _MemVault(),
        preferences: _MemPrefs(),
        initialState: PortfolioState(isLoading: false, client: client),
        autoInit: false,
      );

      await tester.pumpWidget(
        _wrapApp(
          const TaxonomiesScreen(),
          overrides: [portfolioProvider.overrideWith((_) => controller)],
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('Equities'), findsWidgets);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.text('Deep US Subcategory'), findsOneWidget);
    });

    testWidgets('PerformanceScreen exposes 10th security in benchmark dropdown, Holdings handles negative position, FIRE handles JPY, SecurityDetail handles sub-\$1 prices',
        (tester) async {
      final tmp = Directory.systemTemp.createTempSync('pp_pass2_ui_misc_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final secs = List.generate(
        10,
        (i) => Security(
          uuid: 'sec-$i',
          name: 'Asset ${i.toString().padLeft(2, '0')}',
          currencyCode: 'JPY',
          prices: [
            SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: i == 0 ? 0.0042 : 100000.0),
            SecurityPrice.fromDouble(date: DateTime(2026, 2, 1), price: i == 0 ? 0.0055 : 110000.0),
          ],
        ),
      );
      final port = Portfolio(
        uuid: 'p1',
        name: 'JPY Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'JPY',
            amountRaw: PpScale.doubleToAmount(15000000.0),
            sharesRaw: PpScale.doubleToShares(150.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secs[1].uuid,
          ),
          // Unpaired transferOut -> negative short position on secs[2]
          PortfolioTransaction(
            date: DateTime(2026, 1, 2),
            currencyCode: 'JPY',
            amountRaw: 0,
            sharesRaw: PpScale.doubleToShares(5.0),
            type: PortfolioTransactionType.transferOut,
            securityUuid: secs[2].uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'JPY',
        securities: secs,
        portfolios: [port],
      );
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(baseDirOverride: tmp),
        vault: _MemVault(),
        preferences: _MemPrefs(),
        initialState: PortfolioState(isLoading: false, client: client),
        autoInit: false,
      );

      // 1. PerformanceScreen shows Asset 09 (10th security) in benchmark dropdown
      await tester.pumpWidget(
        _wrapApp(
          const PerformanceScreen(),
          overrides: [portfolioProvider.overrideWith((_) => controller)],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Asset 09', skipOffstage: false), findsWidgets);

      // 2. HoldingsScreen renders safely with short position
      await tester.pumpWidget(
        _wrapApp(
          const HoldingsScreen(),
          overrides: [portfolioProvider.overrideWith((_) => controller)],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 3. FireSimulatorScreen renders safely with 15M JPY wealth (no slider max assertion!)
      await tester.pumpWidget(
        _wrapApp(
          const FireSimulatorScreen(),
          overrides: [portfolioProvider.overrideWith((_) => controller)],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 4. SecurityDetailScreen renders sub-$1 security cleanly
      await tester.pumpWidget(
        _wrapApp(
          SecurityDetailScreen(securityUuid: secs[0].uuid),
          overrides: [portfolioProvider.overrideWith((_) => controller)],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
