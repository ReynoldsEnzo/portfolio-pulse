import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';

void main() {
  group('PortfolioAnalyticsEngine', () {
    test('calculates exact FIFO cost basis, unrealized and realized gains', () {
      final client = PortfolioClient(baseCurrency: 'EUR');
      final sec = Security(
        name: 'Test ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 120.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 150.0),
        ],
      );
      client.securities.add(sec);

      final port = Portfolio(name: 'Depot');
      // Buy 10 @ 100 = 1000
      port.transactions.add(PortfolioTransaction(
        date: DateTime(2025, 1, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.deliveryInbound,
        securityUuid: sec.uuid,
      ));
      // Buy 10 @ 120 = 1200
      port.transactions.add(PortfolioTransaction(
        date: DateTime(2025, 6, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1200.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.deliveryInbound,
        securityUuid: sec.uuid,
      ));
      // Sell 15 @ 150 = 2250 -> FIFO consumes 10@100 (1000) + 5@120 (600) = 1600 cost basis
      // Realized gain = 2250 - 1600 = 650
      // Remaining = 5@120 = 600 cost basis, Market value = 5@150 = 750, Unrealized = 150
      port.transactions.add(PortfolioTransaction(
        date: DateTime(2025, 12, 31),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(2250.0),
        sharesRaw: PpScale.doubleToShares(15.0),
        type: PortfolioTransactionType.deliveryOutbound,
        securityUuid: sec.uuid,
      ));
      client.portfolios.add(port);

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2025, 12, 31),
      );
      expect(stmt.positions.length, 1);
      final pos = stmt.positions.first;
      expect(pos.shares, closeTo(5.0, 1e-6));
      expect(pos.fifoCostBasisBase, closeTo(600.0, 1e-2));
      expect(pos.marketValueBase, closeTo(750.0, 1e-2));
      expect(pos.unrealizedGainBase, closeTo(150.0, 1e-2));
      expect(pos.realizedGainBase, closeTo(650.0, 1e-2));
    });

    test('computes exact TTWROR and IRR for a 1-year +10% investment', () {
      final client = PortfolioClient(baseCurrency: 'EUR');
      final sec = Security(
        name: 'Linear Bond',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 110.0),
        ],
      );
      client.securities.add(sec);

      final port = Portfolio(name: 'Depot');
      port.transactions.add(PortfolioTransaction(
        date: DateTime(2025, 1, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.deliveryInbound,
        securityUuid: sec.uuid,
      ));
      client.portfolios.add(port);

      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2026, 1, 1),
      );

      expect(perf.endWealth, closeTo(1100.0, 1e-2));
      expect(perf.absoluteGain, closeTo(100.0, 1e-2));
      expect(perf.ttwror, closeTo(0.10, 1e-3));
      expect(perf.irr, closeTo(0.10, 1e-3));
    });

    test('computes complete demo portfolio analytics, heatmap, dividends, and taxonomy', () {
      final refDate = DateTime(2026, 6, 15);
      final client = DemoPortfolioGenerator.generate(referenceDate: refDate);

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: refDate);
      expect(stmt.positions.length, 7); // 7 held securities, NVDA is watchlist-only
      expect(stmt.totalWealthBase, greaterThan(40000));
      expect(stmt.totalRealizedGainBase.abs(), greaterThan(0));

      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.max, refDate),
        endDate: refDate,
      );
      expect(perf.series.isNotEmpty, isTrue);
      expect(perf.monthlyHeatmap.keys.length, greaterThanOrEqualTo(3));
      expect(perf.ttwror, greaterThan(0.05));
      expect(perf.irr, greaterThan(0.05));

      final div = PortfolioAnalyticsEngine.computeDividends(client, asOfDate: refDate, statement: stmt);
      expect(div.totalAllTime, greaterThan(500));
      expect(div.trailing12Months, greaterThan(100));

      final tax = PortfolioAnalyticsEngine.computeTaxonomyReport(
        client,
        client.taxonomies.first,
        statement: stmt,
      );
      expect(tax.root.children.length, 4);
      final sumWeights = tax.root.children.fold(0.0, (s, n) => s + n.actualWeightRatio);
      expect(sumWeights, closeTo(1.0, 1e-3));
    });

    test('remains 100% accurate across Daylight Saving Time transitions (Spring & Fall)', () {
      final client = PortfolioClient(baseCurrency: 'EUR');
      final acc = Account(name: 'Cash', currencyCode: 'EUR');
      // Before DST spring forward (2026-03-29 in Europe/Paris)
      acc.transactions.add(AccountTransaction(
        date: DateTime(2025, 12, 23),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        type: AccountTransactionType.deposit,
      ));
      // During DST summer time (April & September)
      acc.transactions.add(AccountTransaction(
        date: DateTime(2026, 4, 7),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(4400.0),
        type: AccountTransactionType.deposit,
      ));
      acc.transactions.add(AccountTransaction(
        date: DateTime(2026, 9, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        type: AccountTransactionType.deposit,
      ));
      // After DST fall back (December)
      acc.transactions.add(AccountTransaction(
        date: DateTime(2026, 12, 15),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(600.0),
        type: AccountTransactionType.deposit,
      ));
      client.accounts.add(acc);

      final end = DateTime(2026, 12, 21);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: end);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 12, 23),
        endDate: end,
      );

      expect(stmt.totalWealthBase, closeTo(7000.0, 1e-2));
      expect(perf.endWealth, closeTo(stmt.totalWealthBase, 1e-2));
      expect(perf.netExternalFlows, closeTo(7000.0, 1e-2));
    });

    test('computes 24h change per risk asset and respects custom TTWROR start date', () {
      final client = PortfolioClient(baseCurrency: 'EUR');
      final sec = Security(
        name: 'World ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 14), price: 120.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 126.0),
        ],
      );
      client.securities.add(sec);
      final port = Portfolio(name: 'PEA');
      port.transactions.add(PortfolioTransaction(
        date: DateTime(2026, 1, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.deliveryInbound,
        securityUuid: sec.uuid,
      ));
      client.portfolios.add(port);

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2026, 6, 15),
      );
      final pos = stmt.positions.first;
      // 126 vs 120 = +5% = +60 EUR for 10 shares
      expect(pos.dailyChangeBase, closeTo(60.0, 1e-2));
      expect(pos.dailyChangeRatio, closeTo(0.05, 1e-4));
      expect(pos.totalGainBase, closeTo(260.0, 1e-2));

      final customStart = PortfolioAnalyticsEngine.resolvePeriodStart(
        client,
        ReportingPeriod.custom,
        DateTime(2026, 6, 15),
        customStartDate: DateTime(2026, 6, 14),
      );
      expect(customStart, DateTime(2026, 6, 14));
    });
  });
}
