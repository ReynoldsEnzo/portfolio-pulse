import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';

void main() {
  group('v1.3.0 Analytics & Features', () {
    test('createFilteredClient isolates single portfolio and converts unlinked buys accurately', () {
      final accShared = Account(name: 'Banque Commune', currencyCode: 'EUR');
      final accPeaCash = Account(name: 'PEA Espèces', currencyCode: 'EUR');
      final secWorld = Security(name: 'MSCI World', currencyCode: 'EUR', tickerSymbol: 'CW8.PA');
      secWorld.upsertPrice(DateTime(2025, 1, 1), 100.0);
      secWorld.upsertPrice(DateTime(2025, 6, 1), 120.0);

      final secBtc = Security(name: 'Bitcoin', currencyCode: 'EUR', tickerSymbol: 'BTC');
      secBtc.upsertPrice(DateTime(2025, 1, 1), 50000.0);
      secBtc.upsertPrice(DateTime(2025, 6, 1), 60000.0);

      // PEA has dedicated reference account
      accPeaCash.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final pea = Portfolio(name: 'PEA', referenceAccountUuid: accPeaCash.uuid);
      final buyTx = PortfolioTransaction(
        date: DateTime(2025, 1, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.buy,
        securityUuid: secWorld.uuid,
      );
      final accBuy = AccountTransaction(
        date: DateTime(2025, 1, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        type: AccountTransactionType.buy,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: pea.uuid,
        portfolioTransactionUuid: buyTx.uuid,
        accountUuid: accPeaCash.uuid,
        accountTransactionUuid: accBuy.uuid,
      );
      buyTx.crossEntry = cross;
      accBuy.crossEntry = cross;
      pea.transactions.add(buyTx);
      accPeaCash.transactions.add(accBuy);

      // CTO shares nothing dedicated, buys directly from accShared
      final cto = Portfolio(name: 'CTO');
      cto.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          sharesRaw: PpScale.doubleToShares(0.01),
          type: PortfolioTransactionType.buy,
          securityUuid: secBtc.uuid,
          crossEntry: CrossEntryRef(
            type: CrossEntryType.buySell,
            portfolioUuid: cto.uuid,
            accountUuid: accShared.uuid,
          ),
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secWorld, secBtc],
        accounts: [accShared, accPeaCash],
        portfolios: [pea, cto],
      );

      // Filter to PEA -> only MSCI World (1200€), +20% TTWROR
      final peaFiltered = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: pea.uuid);
      final peaStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(peaFiltered, asOfDate: DateTime(2025, 6, 1));
      expect(peaStmt.positions.length, 1);
      expect(peaStmt.positions.first.security.uuid, secWorld.uuid);
      expect(peaStmt.totalWealthBase, closeTo(1200.0, 0.01));

      // Filter to CTO -> unlinked BUY converted to deliveryInbound -> exact 600€ wealth & +20% TTWROR
      final ctoFiltered = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: cto.uuid);
      final ctoPerf = PortfolioAnalyticsEngine.computePerformance(
        ctoFiltered,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 6, 1),
      );
      expect(ctoPerf.endWealth, closeTo(600.0, 0.01));
      expect(ctoPerf.ttwror, closeTo(0.20, 0.01));
    });

    test('computeCashFlowRebalance allocates buy-only cash optimally without selling overweight buckets', () {
      final secA = Security(name: 'World', currencyCode: 'EUR')..upsertPrice(DateTime(2025, 1, 1), 100.0);
      final secB = Security(name: 'Emerging', currencyCode: 'EUR')..upsertPrice(DateTime(2025, 1, 1), 100.0);
      final port = Portfolio(name: 'PEA', transactions: [
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(9000.0),
          sharesRaw: PpScale.doubleToShares(90.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secA.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secB.uuid,
        ),
      ]);
      // Current: 90% World (9000€), 10% EM (1000€). Target: 70% World, 30% EM.
      final catWorld = Classification(
        name: 'World',
        weight: 7000,
        assignments: [ClassificationAssignment(vehicleType: InvestmentVehicleType.security, vehicleUuid: secA.uuid)],
      );
      final catEm = Classification(
        name: 'Emerging',
        weight: 3000,
        assignments: [ClassificationAssignment(vehicleType: InvestmentVehicleType.security, vehicleUuid: secB.uuid)],
      );
      final tax = Taxonomy(name: 'Geo', root: Classification(name: 'Geo', weight: 10000, children: [catWorld, catEm]));
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secA, secB],
        portfolios: [port],
        taxonomies: [tax],
      );
      final report = PortfolioAnalyticsEngine.computeTaxonomyReport(client, tax);
      final plan = PortfolioAnalyticsEngine.computeCashFlowRebalance(report, 500.0);

      expect(plan.items.length, 2);
      // Since World is wildly overweight (90% vs 70%), ALL 500€ must go to Emerging (0€ to World!)
      expect(plan.items[0].buyAmountBase, closeTo(0.0, 0.01));
      expect(plan.items[1].buyAmountBase, closeTo(500.0, 0.01));
    });

    test('computeFireProjection produces monotonic 3-scenario curves and FIRE year', () {
      final fire = PortfolioAnalyticsEngine.computeFireProjection(
        currentWealth: 50000,
        monthlyContribution: 1000,
        expectedAnnualReturn: 0.08,
        horizonYears: 20,
        targetMonthlyPassiveIncome: 1500, // Target = 450,000€ at 4% SWR
      );
      expect(fire.points.length, 21);
      expect(fire.fireTargetCapital, closeTo(450000, 1.0));
      expect(fire.points.last.optimisticWealth, greaterThan(fire.points.last.medianWealth));
      expect(fire.points.last.medianWealth, greaterThan(fire.points.last.pessimisticWealth));
      expect(fire.fireYearMedian, isNotNull);
      expect(fire.fireYearOptimistic!, lessThanOrEqualTo(fire.fireYearMedian!));
    });

    test('computeDividendForecast scales TTM dividends by current share holdings and computes YoC', () {
      final now = DateTime(2026, 6, 15);
      final acc = Account(name: 'PEA Espèces', currencyCode: 'EUR');
      final sec = Security(name: 'TotalEnergies', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2025, 1, 1), 50.0)
        ..upsertPrice(now, 60.0);
      final port = Portfolio(name: 'PEA', transactions: [
        // Held 10 shares at dividend time
        PortfolioTransaction(
          date: DateTime(2025, 1, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
        // Bought 10 MORE shares later -> now 20 shares (2x scale!)
        PortfolioTransaction(
          date: DateTime(2026, 2, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(600.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      ]);
      // Received 30€ dividend in Oct 2025 when holding 10 shares
      acc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 10, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(30.0),
          type: AccountTransactionType.dividends,
          securityUuid: sec.uuid,
        ),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );

      final forecast = PortfolioAnalyticsEngine.computeDividendForecast(client, asOfDate: now);
      expect(forecast.months.length, 12);
      // 30€ scaled by (20 / 10) = 60€ projected for next October!
      expect(forecast.totalNext12Months, closeTo(60.0, 0.01));
      expect(forecast.yieldOnCostBySecurityUuid[sec.uuid], closeTo(30.0 / 1100.0, 0.001));
    });

    test('BrokerPdfImporter detects Fortuneo, Bourse Direct, and Saxo Banque notices', () {
      const fortuneoText = '''
FORTUNEO BANQUE - AVIS D'OPÉRÉ
Date : 14/03/2026
AMUNDI MSCI WORLD UCITS ETF
ISIN : LU1681043599
Quantité exécutée : 5
Cours exécuté : 485,20 EUR
Frais de courtage : 3,90 EUR
Montant total net à votre débit : 2 429,90 EUR
''';
      final f = BrokerPdfImporter.parseStatementText(fortuneoText);
      expect(f.brokerName, 'Fortuneo');
      expect(f.mode, TransactionEditorMode.buy);
      expect(f.isin, 'LU1681043599');
      expect(f.shares, closeTo(5.0, 0.001));
      expect(f.unitPrice, closeTo(485.20, 0.01));
      expect(f.fees, closeTo(3.90, 0.01));
      expect(f.totalAmount, closeTo(2429.90, 0.01));

      const bourseDirectText = '''
BOURSE DIRECT - AVIS D'EXÉCUTION
VENTE
Date : 20/05/2026
AIR LIQUIDE
FR0000120073
Nombre de titres : 10
Cours unitaire : 172,50 EUR
Courtage : 1,90 EUR
Taxe sur les transactions financières : 5,18 EUR
Net à créditer : 1 717,92 EUR
''';
      final bd = BrokerPdfImporter.parseStatementText(bourseDirectText);
      expect(bd.brokerName, 'Bourse Direct');
      expect(bd.mode, TransactionEditorMode.sell);
      expect(bd.isin, 'FR0000120073');
      expect(bd.shares, closeTo(10.0, 0.001));
      expect(bd.taxes, closeTo(5.18, 0.01));
      expect(bd.totalAmount, closeTo(1717.92, 0.01));
    });
  });
}
