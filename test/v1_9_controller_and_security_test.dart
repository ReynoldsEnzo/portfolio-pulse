import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/core/logging/app_logger.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('v1.9.0 End-to-End Controller, Analytics Isolate & Security Suite', () {
    test('AsyncAnalyticsNotifier dispatches strictly 1 Isolate per mutation, clears state on portfolio switch & reuses statement on period change', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_ctrl_analytics_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final demoA = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final bytesA = PortfolioXmlCodec.encodeBytes(demoA, format: PortfolioFileFormat.zip);
      final (entryA, _) = await repo.importBytes(displayName: 'Portfolio A', bytes: bytesA);

      final blankB = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(name: 'Cash B', currencyCode: 'EUR')],
        portfolios: [Portfolio(name: 'Port B')],
      );
      final bytesB = PortfolioXmlCodec.encodeBytes(blankB, format: PortfolioFileFormat.zip);
      final (entryB, _) = await repo.importBytes(displayName: 'Portfolio B', bytes: bytesB);

      final container = ProviderContainer(
        overrides: [
          storageRepositoryProvider.overrideWithValue(repo),
          useIsolateAnalyticsProvider.overrideWithValue(true),
          portfolioProvider.overrideWith((ref) {
            return PortfolioController(
              storage: repo,
              autoInit: false,
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      // Keep analyticsBundleProvider alive
      final sub = container.listen(analyticsBundleProvider, (_, _) {});
      addTearDown(sub.close);

      final ctrl = container.read(portfolioProvider.notifier);
      final analyticsNotifier = container.read(analyticsBundleProvider.notifier);

      // 1. Load Portfolio A -> strictly 1 Isolate launch
      await ctrl.switchPortfolio(entryA);
      final countAfterLoadA = analyticsNotifier.isolateLaunchCount;
      expect(countAfterLoadA, 1);

      for (int i = 0; i < 60 && container.read(isComputingAnalyticsProvider); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final stmtA = container.read(statementOfAssetsProvider);
      expect(stmtA, isNotNull);
      expect(stmtA!.totalWealthBase, greaterThan(0));

      // 2. Period-only change -> launches 1 Isolate AND reuses StatementOfAssets
      ctrl.setPeriod(ReportingPeriod.p3M);
      expect(analyticsNotifier.isolateLaunchCount, countAfterLoadA + 1);
      for (int i = 0; i < 60 && container.read(isComputingAnalyticsProvider); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(identical(container.read(statementOfAssetsProvider), stmtA), isTrue);

      // 3. Switch to Portfolio B -> MUST immediately clear Portfolio A's statement (no cross-portfolio flash!)
      await ctrl.switchPortfolio(entryB);
      final stateDuringSwitch = container.read(analyticsBundleProvider);
      if (stateDuringSwitch.isComputing) {
        expect(stateDuringSwitch.statement, isNull);
        expect(stateDuringSwitch.performance, isNull);
      }
      for (int i = 0; i < 60 && container.read(isComputingAnalyticsProvider); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final stmtB = container.read(statementOfAssetsProvider);
      expect(stmtB, isNotNull);
      expect(stmtB!.totalWealthBase, closeTo(0.0, 1e-6));
    });

    test('PortfolioController CRUD & cross-portfolio edit persists cleanly without duplicates', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_ctrl_crud_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final sec = Security(uuid: 'sec-cw8', name: 'Amundi MSCI World', currencyCode: 'USD');
      final acc = Account(uuid: 'acc-1', name: 'PEA Cash', currencyCode: 'EUR');
      final port1 = Portfolio(uuid: 'port-1', name: 'PEA', referenceAccountUuid: acc.uuid);
      final port2 = Portfolio(uuid: 'port-2', name: 'CTO', referenceAccountUuid: acc.uuid);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port1, port2],
      );
      final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
      final (entry, _) = await repo.importBytes(displayName: 'Multi-Env', bytes: bytes);

      final ctrl = PortfolioController(
        storage: repo,
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final crud = PortfolioCrudService(ctrl.mutateClient);

      await ctrl.switchPortfolio(entry);
      final liveClient = ctrl.debugStateClient!;
      final livePort1 = liveClient.findPortfolioByUuid('port-1')!;
      final livePort2 = liveClient.findPortfolioByUuid('port-2')!;
      final liveAcc = liveClient.findAccountByUuid('acc-1')!;
      final liveSec = liveClient.findSecurityByUuid('sec-cw8')!;

      // Insert buy transaction with GROSS_VALUE forex unit & source
      await crud.addBuyOrSell(
        portfolioUuid: livePort1.uuid,
        accountUuid: liveAcc.uuid,
        securityUuid: liveSec.uuid,
        date: DateTime(2026, 2, 10),
        type: PortfolioTransactionType.buy,
        shares: 2.0,
        totalAmount: 1000.0,
        currencyCode: 'EUR',
        fees: 2.0,
        note: 'Initial order',
      );
      final origTx = livePort1.transactions.single;
      origTx.source = 'desktop-import.pdf';
      origTx.units.add(
        TransactionUnit(
          type: TransactionUnitType.grossValue,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(998.0),
          forexCurrencyCode: 'USD',
          forexAmountRaw: PpScale.doubleToAmount(1080.0),
          exchangeRate: 998.0 / 1080.0,
        ),
      );

      // Edit & move transaction from port1 -> port2
      await crud.addBuyOrSell(
        portfolioUuid: livePort2.uuid,
        originalPortfolioUuid: livePort1.uuid,
        accountUuid: liveAcc.uuid,
        securityUuid: liveSec.uuid,
        date: DateTime(2026, 2, 10),
        type: PortfolioTransactionType.buy,
        shares: 2.0,
        totalAmount: 1000.0,
        currencyCode: 'EUR',
        fees: 2.0,
        note: 'Moved to CTO',
        existingTxUuid: origTx.uuid,
      );

      // Reload from disk and verify zero duplication & preserved metadata
      final reloaded = await repo.loadFromEntry(entry);
      expect(reloaded.client.findPortfolioByUuid('port-1')!.transactions, isEmpty);
      final movedTxs = reloaded.client.findPortfolioByUuid('port-2')!.transactions;
      expect(movedTxs, hasLength(1));
      expect(movedTxs.single.note, 'Moved to CTO');
      expect(movedTxs.single.source, 'desktop-import.pdf');
      expect(
        movedTxs.single.units.any((u) => u.type == TransactionUnitType.grossValue),
        isTrue,
      );
    });

    test('WebDavSyncService fetches fresh ETag via HEAD when PUT returns 204 without ETag', () async {
      final methods = <String>[];
      final mockClient = MockClient.streaming((req, _) async {
        methods.add(req.method);
        if (req.method == 'PUT') {
          return http.StreamedResponse(const Stream.empty(), 204); // no ETag header!
        }
        if (req.method == 'HEAD') {
          return http.StreamedResponse(
            const Stream.empty(),
            200,
            headers: {'etag': '"fresh-etag-after-head"'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final svc = WebDavSyncService(httpClient: mockClient);
      addTearDown(svc.close);

      final etag = await svc.uploadFile(
        baseUrl: 'https://nas.example.com/dav/',
        fileName: 'mon_portfolio.portfolio',
        bytes: Uint8List.fromList([1, 2, 3]),
        username: 'user',
        password: 'secret',
        expectedEtag: '"old-etag"',
      );

      expect(methods, ['PUT', 'HEAD']);
      expect(etag, '"fresh-etag-after-head"');
    });

    test('AppLogger.exportAnonymizedText scrubs URLs, emails, paths, auth headers & ISINs', () {
      AppLogger.clear();
      AppLogger.error(
        'WebDAV',
        'Failed https://nextcloud.myserver.fr/dav/test.portfolio for alice@example.org '
            'at /data/user/0/com.portfoliopulse/files/pp.portfolio '
            'Authorization: Basic dXNlcjpwYXNz ISIN FR0010315770',
      );
      final out = AppLogger.exportAnonymizedText();
      expect(out, isNot(contains('nextcloud.myserver.fr')));
      expect(out, isNot(contains('alice@example.org')));
      expect(out, isNot(contains('/data/user/0/')));
      expect(out, isNot(contains('dXNlcjpwYXNz')));
      expect(out, isNot(contains('FR0010315770')));
      expect(out, contains('[URL_REDACTED]'));
      expect(out, contains('[EMAIL_REDACTED]'));
      expect(out, contains('[PATH_REDACTED]'));
      expect(out, contains('Authorization: [REDACTED]'));
      expect(out, contains('[ISIN_REDACTED]'));
      AppLogger.clear();
    });

    test('PortfolioController persists custom chart start date & selected period across restarts', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_ctrl_custom_date_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final bytes = PortfolioXmlCodec.encodeBytes(demo, format: PortfolioFileFormat.zip);
      await repo.importBytes(displayName: 'Date Persist', bytes: bytes);

      // First session: pick custom date, then switch temporarily to 1M
      final ctrl1 = PortfolioController(
        storage: repo,
        autoInit: false,
      );
      addTearDown(ctrl1.dispose);
      await ctrl1.initialize();
      ctrl1.setCustomStartDate(DateTime(2024, 3, 15));
      ctrl1.setPeriod(ReportingPeriod.p1M);
      // Allow unawaited SharedPreferences writes to flush
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Second session: new controller restores saved custom date & 1M period,
      // and 1-tap switching to ReportingPeriod.custom immediately uses 2024-03-15
      final ctrl2 = PortfolioController(
        storage: repo,
        autoInit: false,
      );
      addTearDown(ctrl2.dispose);
      await ctrl2.initialize();

      expect(ctrl2.currentTestState.period, ReportingPeriod.p1M);
      expect(ctrl2.currentTestState.customStartDate, DateTime(2024, 3, 15));

      ctrl2.setPeriod(ReportingPeriod.custom);
      expect(ctrl2.currentTestState.period, ReportingPeriod.custom);
      expect(ctrl2.currentTestState.customStartDate, DateTime(2024, 3, 15));
    });

    test('PerformanceReport populates smooth cumulativeIrr series matching final IRR', () {
      final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final perf = PortfolioAnalyticsEngine.computePerformance(
        demo,
        startDate: DateTime(2025, 6, 15),
        endDate: DateTime(2026, 6, 15),
      );
      expect(perf.series.length, greaterThan(100));
      expect(perf.series.last.cumulativeIrr, closeTo(perf.irr, 1e-6));
      for (final pt in perf.series) {
        expect(pt.cumulativeIrr.isFinite, isTrue);
        expect(pt.cumulativeIrr, inInclusiveRange(-0.99, 10.0));
      }
    });

    test('analyticsBundleProvider invalidates cached StatementOfAssets on calendar-day rollover and shares filteredClientProvider instance', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_rollover_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final acc = Account(
        uuid: 'acc-roll',
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 6, 10),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2026, 6, 11),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            type: AccountTransactionType.deposit,
          ),
        ],
      );
      final port = Portfolio(uuid: 'port-roll', name: 'Depot', referenceAccountUuid: acc.uuid);
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc], portfolios: [port]);
      final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
      final (entry, _) = await repo.importBytes(displayName: 'Rollover', bytes: bytes);

      DateTime fakeNow = DateTime(2026, 6, 10, 23, 55);
      final container = ProviderContainer(
        overrides: [
          storageRepositoryProvider.overrideWithValue(repo),
          useIsolateAnalyticsProvider.overrideWithValue(false),
          analyticsClockProvider.overrideWithValue(() => fakeNow),
          portfolioProvider.overrideWith((ref) {
            return PortfolioController(
              storage: repo,
              autoInit: false,
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(analyticsBundleProvider, (_, _) {});
      addTearDown(sub.close);

      final ctrl = container.read(portfolioProvider.notifier);
      await ctrl.switchPortfolio(entry);
      ctrl.setScopeFilter(portfolioUuid: port.uuid);

      final stmtDay1 = container.read(statementOfAssetsProvider);
      expect(stmtDay1, isNotNull);
      expect(stmtDay1!.asOfDate, DateTime(2026, 6, 10));
      expect(stmtDay1.totalCashBase, closeTo(1000.0, 1e-4));

      // Same day period switch reuses cached StatementOfAssets instance
      ctrl.setPeriod(ReportingPeriod.p3M);
      expect(identical(container.read(statementOfAssetsProvider), stmtDay1), isTrue);

      // Advance clock past midnight: downstream providers stay non-null while idle
      // (using the consistent Day-1 statement) and refresh cleanly once analytics recomputes!
      fakeNow = DateTime(2026, 6, 11, 0, 5);
      expect(container.read(dividendAnalyticsProvider), isNotNull);
      expect(container.read(dividendForecastProvider), isNotNull);

      ctrl.setPeriod(ReportingPeriod.p6M);
      final stmtDay2 = container.read(statementOfAssetsProvider);
      expect(stmtDay2, isNotNull);
      expect(identical(stmtDay2, stmtDay1), isFalse);
      expect(stmtDay2!.asOfDate, DateTime(2026, 6, 11));
      expect(stmtDay2.totalCashBase, closeTo(1500.0, 1e-4));
      expect(container.read(dividendAnalyticsProvider), isNotNull);
      expect(container.read(dividendForecastProvider), isNotNull);

      // filteredClientProvider returns the exact cached scoped instance without rebuilding
      final scoped1 = container.read(filteredClientProvider);
      final scoped2 = container.read(filteredClientProvider);
      expect(scoped1, isNotNull);
      expect(identical(scoped1, scoped2), isTrue);
    });
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get currentTestState => state;
  // ignore: invalid_use_of_protected_member
  PortfolioClient? get debugStateClient => state.client;
}
