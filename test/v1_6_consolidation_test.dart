import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';

void main() {
  group('v1.6.0 Consolidation — Financial Math, FX, Security, Batching & Alerts', () {
    test('createFilteredClient converts out-of-scope cash transferIn/Out to deposit/removal (no TTWROR spike)', () {
      final accBank = Account(name: 'Compte Courant', currencyCode: 'EUR');
      final accLivret = Account(name: 'Livret A', currencyCode: 'EUR');

      // Initial deposit on Livret A: 1000€ on Jan 1
      accLivret.transactions.add(
        AccountTransaction(
          date: DateTime(2026, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      // Internal transfer of 5000€ from Compte Courant -> Livret A on Jan 10
      final outTx = AccountTransaction(
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(5000.0),
        type: AccountTransactionType.transferOut,
      );
      final inTx = AccountTransaction(
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(5000.0),
        type: AccountTransactionType.transferIn,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: accBank.uuid,
        accountFromTxUuid: outTx.uuid,
        accountToUuid: accLivret.uuid,
        accountToTxUuid: inTx.uuid,
      );
      outTx.crossEntry = cross;
      inTx.crossEntry = cross;
      accBank.transactions.add(outTx);
      accLivret.transactions.add(inTx);

      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [accBank, accLivret]);
      final livretScoped = PortfolioAnalyticsEngine.createFilteredClient(
        client,
        accountUuid: accLivret.uuid,
      );
      final perf = PortfolioAnalyticsEngine.computePerformance(
        livretScoped,
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 1, 15),
      );

      expect(perf.endWealth, closeTo(6000.0, 0.01));
      // Pure cash transfer -> TTWROR MUST be 0.00%, NOT +500%!
      expect(perf.ttwror, closeTo(0.0, 0.0001));
    });

    test('TransactionUnit.exchangeRate uses exact PP direction (amount / exchangeRate) when forexAmount absent', () {
      // PP convention: USD transaction (1000 USD) with exchangeRate = 1.10 (USD per EUR) -> 1000 / 1.10 = 909.09 EUR
      final sec = Security(name: 'US ETF', currencyCode: 'USD')
        ..upsertPrice(DateTime(2026, 2, 1), 100.0);
      final port = Portfolio(name: 'CTO', transactions: [
        PortfolioTransaction(
          date: DateTime(2026, 2, 1),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(1000.0),
              forexCurrencyCode: 'EUR',
              forexAmountRaw: null,
              exchangeRate: 1.10,
            ),
          ],
        ),
      ]);
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: DateTime(2026, 2, 1));
      expect(stmt.positions.first.fifoCostBasisBase, closeTo(1000.0 / 1.10, 0.05));
    });

    test('FX cache invalidates cleanly when an existing date rate is updated in place', () {
      final client = PortfolioClient(baseCurrency: 'EUR');
      client.setExchangeRate('USD/EUR', DateTime(2026, 1, 1), 0.90);
      expect(client.getExchangeRate('USD', 'EUR', DateTime(2026, 1, 5)), closeTo(0.90, 1e-6));

      // Update rate on the exact same date -> floor lookup for Jan 5 MUST reflect 0.95!
      client.setExchangeRate('USD/EUR', DateTime(2026, 1, 1), 0.95);
      expect(client.getExchangeRate('USD', 'EUR', DateTime(2026, 1, 5)), closeTo(0.95, 1e-6));
    });

    test('totalGainRatio stays accurate after selling 90% of a winning position', () {
      final sec = Security(name: 'Winner', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 1, 1), 100.0)
        ..upsertPrice(DateTime(2026, 6, 1), 200.0);
      final port = Portfolio(name: 'PEA', transactions: [
        // Buy 10 shares @ 100€ = 1000€ total invested
        PortfolioTransaction(
          date: DateTime(2026, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
        // Sell 9 shares @ 200€ = 1800€ (+900€ realized, 1 share remaining @ 100€ cost / 200€ value)
        PortfolioTransaction(
          date: DateTime(2026, 6, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1800.0),
          sharesRaw: PpScale.doubleToShares(9.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: sec.uuid,
        ),
      ]);
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: DateTime(2026, 6, 1));
      final pos = stmt.positions.first;

      // Total gain = +900€ realized + 100€ unrealized = +1000€ on 1000€ total invested -> +100% (NOT +1000%!)
      expect(pos.totalGainBase, closeTo(1000.0, 0.01));
      expect(pos.totalGainRatio, closeTo(1.0, 0.01));
    });

    test('computeTaxonomyReport handles root weight = 0 gracefully without zeroing targets', () {
      final sec = Security(name: 'ETF', currencyCode: 'EUR')..upsertPrice(DateTime(2026, 1, 1), 100.0);
      final port = Portfolio(name: 'PEA', transactions: [
        PortfolioTransaction(
          date: DateTime(2026, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      ]);
      final cat = Classification(
        name: 'Equities',
        weight: 10000,
        assignments: [ClassificationAssignment(vehicleType: InvestmentVehicleType.security, vehicleUuid: sec.uuid)],
      );
      final tax = Taxonomy(
        name: 'Asset Class',
        root: Classification(name: 'Root', weight: 0, children: [cat]),
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port], taxonomies: [tax]);
      final report = PortfolioAnalyticsEngine.computeTaxonomyReport(client, tax);

      expect(report.root.children.first.targetValueBase, closeTo(1000.0, 0.01));
    });

    test('WebDavSyncService blocks HTTP 302 redirect (followRedirects = false)', () async {
      final mockClient = MockClient.streaming((req, _) async {
        expect(req.followRedirects, isFalse);
        return http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {'location': 'http://evil.example.com/steal'},
        );
      });
      final svc = WebDavSyncService(httpClient: mockClient);
      await expectLater(
        () => svc.downloadFile(
          baseUrl: 'https://cloud.example.com/dav/',
          fileHrefOrName: 'test.portfolio',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<FormatException>()),
      );
      svc.close();
    });

    test('GitHubUpdateService.sanitizeVersionForFilename strips path traversal characters', () {
      expect(GitHubUpdateService.sanitizeVersionForFilename('../../etc/passwd'), '____etc_passwd');
      expect(GitHubUpdateService.sanitizeVersionForFilename('1.6.0-beta.1'), '1.6.0-beta.1');
    });

    test('LiveQuoteService batches all CoinGecko spot quotes in 1 HTTP call and fetches daily history', () async {
      int simplePriceCount = 0;
      int marketChartCount = 0;
      final mockClient = MockClient((req) async {
        if (req.url.path.contains('/simple/price')) {
          simplePriceCount++;
          return http.Response(
            jsonEncode({
              'bitcoin': {'eur': 85000.0},
              'ethereum': {'eur': 3200.0},
            }),
            200,
          );
        }
        marketChartCount++;
        return http.Response(jsonEncode({'prices': <dynamic>[]}), 200);
      });
      final btc = Security(name: 'BTC', onlineId: 'bitcoin', currencyCode: 'EUR', feed: 'COINGECKO');
      final eth = Security(name: 'ETH', onlineId: 'ethereum', currencyCode: 'EUR', feed: 'COINGECKO');
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [btc, eth]);

      final svc = LiveQuoteService(httpClient: mockClient);
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      expect(simplePriceCount, 1); // 1 single batched spot HTTP call for 2 coins!
      expect(marketChartCount, 2); // 1 daily history call per coin missing history
      expect(summary.updatedSecurities, 2);
      expect(btc.latestPrice, closeTo(85000.0, 0.01));
      expect(eth.latestPrice, closeTo(3200.0, 0.01));

      // Verify Security.upsertPricesBatch sorts properly in a single pass
      btc.upsertPricesBatch({
        DateTime(2025, 3, 1): 70000.0,
        DateTime(2025, 1, 1): 60000.0,
        DateTime(2025, 2, 1): 65000.0,
      });
      expect(btc.getPriceOn(DateTime(2025, 1, 15)), closeTo(60000.0, 0.01));
      expect(btc.getPriceOn(DateTime(2025, 2, 15)), closeTo(65000.0, 0.01));
    });

    test('computeNextDcaDate respects upcoming current-month date and quarterly phase', () {
      // Monthly plan starting 2025-01-20; today is 2026-06-10 -> next due is 2026-06-20 (same month!)
      final nextMonthly = computeNextDcaDate(
        DateTime(2025, 1, 20),
        1,
        now: DateTime(2026, 6, 10),
      );
      expect(nextMonthly, DateTime(2026, 6, 20));

      // Quarterly plan starting 2025-01-15 (Jan, Apr, Jul, Oct); today is 2026-05-01 -> next due is 2026-07-15!
      final nextQuarterly = computeNextDcaDate(
        DateTime(2025, 1, 15),
        3,
        now: DateTime(2026, 5, 1),
      );
      expect(nextQuarterly, DateTime(2026, 7, 15));
    });
  });
}
