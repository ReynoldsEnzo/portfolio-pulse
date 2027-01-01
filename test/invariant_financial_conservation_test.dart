import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';

void main() {
  group('Financial Conservation Law 1: Zero External Cash Flows', () {
    /// Helper verifying that over a window [start, end] with ZERO external cash flows,
    /// TTWROR == (endWealth - startWealth) / startWealth AND annualized TTWROR == XIRR.
    void assertZeroFlowConservation(
      PortfolioClient client, {
      required DateTime start,
      required DateTime end,
      required String label,
    }) {
      final startStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: start);
      final endStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: end);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: start,
        endDate: end,
      );

      final startW = startStmt.totalWealthBase;
      final endW = endStmt.totalWealthBase;
      expect(startW.abs(), greaterThan(1e-6), reason: '$label requires non-zero start wealth');

      final expectedSimpleReturn = (endW - startW) / startW;
      expect(
        perf.ttwror,
        closeTo(expectedSimpleReturn, 1e-4),
        reason: '$label: TTWROR must equal (endWealth - startWealth) / startWealth '
            '(start=$startW, end=$endW, expected=$expectedSimpleReturn, got=${perf.ttwror})',
      );

      if (startW > 0 && endW > 0) {
        expect(
          perf.ttwrorAnnualized,
          closeTo(perf.irr, 2e-3),
          reason: '$label: annualized TTWROR (${perf.ttwrorAnnualized}) must match XIRR (${perf.irr})',
        );
      }
    }

    test('Long-only multi-asset portfolios with zero external cash flows (randomized seeds)', () {
      final rng = Random(20260101);
      for (int trial = 0; trial < 15; trial++) {
        final acc = Account(uuid: 'acc-$trial', name: 'Cash', currencyCode: 'EUR');
        final port = Portfolio(
          uuid: 'port-$trial',
          name: 'Depot',
          referenceAccountUuid: acc.uuid,
        );
        final secA = Security(
          uuid: 'secA-$trial',
          name: 'ETF A',
          currencyCode: 'EUR',
          prices: [
            SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 100.0),
            SecurityPrice.fromDouble(
              date: DateTime(2024, 6, 15),
              price: 70.0 + rng.nextDouble() * 80.0,
            ),
            SecurityPrice.fromDouble(
              date: DateTime(2025, 1, 1),
              price: 60.0 + rng.nextDouble() * 120.0,
            ),
          ],
        );
        final secB = Security(
          uuid: 'secB-$trial',
          name: 'ETF B',
          currencyCode: 'EUR',
          prices: [
            SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 50.0),
            SecurityPrice.fromDouble(
              date: DateTime(2024, 6, 15),
              price: 35.0 + rng.nextDouble() * 45.0,
            ),
            SecurityPrice.fromDouble(
              date: DateTime(2025, 1, 1),
              price: 30.0 + rng.nextDouble() * 60.0,
            ),
          ],
        );

        final initialDeposit = 10000.0 + rng.nextInt(20000);
        acc.transactions.add(
          AccountTransaction(
            date: DateTime(2023, 12, 15),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(initialDeposit),
            type: AccountTransactionType.deposit,
          ),
        );

        // Internal trades before start date
        final buyA = PortfolioTransaction(
          date: DateTime(2023, 12, 20),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5000.0),
          sharesRaw: PpScale.doubleToShares(50.0),
          type: PortfolioTransactionType.buy,
          securityUuid: secA.uuid,
        );
        final buyAAcc = AccountTransaction(
          date: DateTime(2023, 12, 20),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5000.0),
          type: AccountTransactionType.buy,
          securityUuid: secA.uuid,
        );
        final crossA = CrossEntryRef(
          type: CrossEntryType.buySell,
          portfolioUuid: port.uuid,
          portfolioTransactionUuid: buyA.uuid,
          accountUuid: acc.uuid,
          accountTransactionUuid: buyAAcc.uuid,
        );
        buyA.crossEntry = crossA;
        buyAAcc.crossEntry = crossA;
        port.transactions.add(buyA);
        acc.transactions.add(buyAAcc);

        // Internal rebalance & dividend INSIDE measurement period (still zero external cash flow!)
        final midPriceB = secB.getPriceOnOrNull(DateTime(2024, 6, 15))!;
        final buyBShares = 20.0;
        final buyBAmt = buyBShares * midPriceB;
        final buyB = PortfolioTransaction(
          date: DateTime(2024, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(buyBAmt),
          sharesRaw: PpScale.doubleToShares(buyBShares),
          type: PortfolioTransactionType.buy,
          securityUuid: secB.uuid,
        );
        final buyBAcc = AccountTransaction(
          date: DateTime(2024, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(buyBAmt),
          type: AccountTransactionType.buy,
          securityUuid: secB.uuid,
        );
        final crossB = CrossEntryRef(
          type: CrossEntryType.buySell,
          portfolioUuid: port.uuid,
          portfolioTransactionUuid: buyB.uuid,
          accountUuid: acc.uuid,
          accountTransactionUuid: buyBAcc.uuid,
        );
        buyB.crossEntry = crossB;
        buyBAcc.crossEntry = crossB;
        port.transactions.add(buyB);
        acc.transactions.add(buyBAcc);

        acc.transactions.add(
          AccountTransaction(
            date: DateTime(2024, 9, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(150.0 + rng.nextInt(300)),
            type: AccountTransactionType.dividends,
            securityUuid: secA.uuid,
          ),
        );

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [acc],
          portfolios: [port],
          securities: [secA, secB],
        );

        assertZeroFlowConservation(
          client,
          start: DateTime(2024, 1, 1),
          end: DateTime(2025, 1, 1),
          label: 'Long trial #$trial',
        );
      }
    });

    test('Margin (negative cash, positive net equity) portfolio with zero external cash flows', () {
      final acc = Account(uuid: 'acc-margin', name: 'Margin Cash', currencyCode: 'EUR');
      final port = Portfolio(
        uuid: 'port-margin',
        name: 'Margin Depot',
        referenceAccountUuid: acc.uuid,
      );
      final sec = Security(
        uuid: 'sec-margin',
        name: 'Leveraged Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2023, 12, 20), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 7, 1), price: 112.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 125.0),
        ],
      );

      // Deposit 10,000, buy 15,000 on margin (-5,000 cash balance, +10,000 net equity)
      acc.transactions.add(
        AccountTransaction(
          date: DateTime(2023, 12, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final buy = PortfolioTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(15000.0),
        sharesRaw: PpScale.doubleToShares(150.0),
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final buyAcc = AccountTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(15000.0),
        type: AccountTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: buy.uuid,
        accountUuid: acc.uuid,
        accountTransactionUuid: buyAcc.uuid,
      );
      buy.crossEntry = cross;
      buyAcc.crossEntry = cross;
      port.transactions.add(buy);
      acc.transactions.add(buyAcc);

      // Margin interest charge inside the period (internal cost, not external cash flow)
      acc.transactions.add(
        AccountTransaction(
          date: DateTime(2024, 6, 30),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(250.0),
          type: AccountTransactionType.interestCharge,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [sec],
      );

      // Start equity = 15,000 - 5,000 = 10,000. End equity = 18,750 - 5,250 = 13,500 (+35%).
      assertZeroFlowConservation(
        client,
        start: DateTime(2024, 1, 1),
        end: DateTime(2025, 1, 1),
        label: 'Margin portfolio',
      );
    }, skip: 'Pending PR 3: TTWROR margin denominator fix in performance_engine.dart');

    test('Short position (with cash collateral, positive net equity) with zero external cash flows', () {
      final acc = Account(uuid: 'acc-short', name: 'Collateral Cash', currencyCode: 'EUR');
      final port = Portfolio(
        uuid: 'port-short',
        name: 'Short Depot',
        referenceAccountUuid: acc.uuid,
      );
      final sec = Security(
        uuid: 'sec-short',
        name: 'Shorted Equity',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2023, 12, 20), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 7, 1), price: 90.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 80.0),
        ],
      );

      // Deposit 10,000 collateral, short-sell 50 shares @ 100 (+5,000 cash -> 15,000 cash - 5,000 short = 10,000 equity)
      acc.transactions.add(
        AccountTransaction(
          date: DateTime(2023, 12, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final shortSell = PortfolioTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(5000.0),
        sharesRaw: PpScale.doubleToShares(50.0),
        type: PortfolioTransactionType.sell,
        securityUuid: sec.uuid,
      );
      final shortAcc = AccountTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(5000.0),
        type: AccountTransactionType.sell,
        securityUuid: sec.uuid,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: shortSell.uuid,
        accountUuid: acc.uuid,
        accountTransactionUuid: shortAcc.uuid,
      );
      shortSell.crossEntry = cross;
      shortAcc.crossEntry = cross;
      port.transactions.add(shortSell);
      acc.transactions.add(shortAcc);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [sec],
      );

      // Price falls from 100 -> 80: short liability shrinks from -5,000 to -4,000 -> equity grows 10,000 -> 11,000 (+10%)
      assertZeroFlowConservation(
        client,
        start: DateTime(2024, 1, 1),
        end: DateTime(2025, 1, 1),
        label: 'Short position portfolio',
      );
    });
  });

  group('Financial Conservation Law 2: Portfolio Split Invariance', () {
    PortfolioClient buildSplitClient(List<double> shareSlices) {
      final acc = Account(uuid: 'shared-cash', name: 'Shared Cash', currencyCode: 'EUR');
      final sec = Security(
        uuid: 'sec-tte',
        name: 'TotalEnergies SE',
        tickerSymbol: 'TTE.PA',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 55.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 6, 15), price: 60.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 64.0),
        ],
      );

      final totalShares = shareSlices.fold<double>(0.0, (s, x) => s + x);
      final initialDeposit = totalShares * 55.0 + 1000.0;
      acc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 1, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(initialDeposit),
          type: AccountTransactionType.deposit,
        ),
      );

      final portfolios = <Portfolio>[];
      for (int i = 0; i < shareSlices.length; i++) {
        final shares = shareSlices[i];
        final cost = shares * 55.0;
        final port = Portfolio(
          uuid: 'port-$i',
          name: 'Depot $i',
          referenceAccountUuid: acc.uuid,
        );
        final ptx = PortfolioTransaction(
          date: DateTime(2025, 1, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(cost),
          sharesRaw: PpScale.doubleToShares(shares),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
        );
        final atx = AccountTransaction(
          date: DateTime(2025, 1, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(cost),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
        );
        final cross = CrossEntryRef(
          type: CrossEntryType.buySell,
          portfolioUuid: port.uuid,
          portfolioTransactionUuid: ptx.uuid,
          accountUuid: acc.uuid,
          accountTransactionUuid: atx.uuid,
        );
        ptx.crossEntry = cross;
        atx.crossEntry = cross;
        port.transactions.add(ptx);
        acc.transactions.add(atx);
        portfolios.add(port);
      }

      // Quarterly dividends paid on the full 150 shares (either combined or per-slice)
      for (final m in [3, 6, 9, 12]) {
        acc.transactions.add(
          AccountTransaction(
            date: DateTime(2025, m, 20),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(totalShares * 0.80),
            sharesRaw: PpScale.doubleToShares(totalShares),
            type: AccountTransactionType.dividends,
            securityUuid: sec.uuid,
          ),
        );
      }

      return PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: portfolios,
        securities: [sec],
      );
    }

    test('Splitting 150 shares of TTE.PA into 1, 2 (100+50), or 3 (60+50+40) portfolios preserves forecast, YoC, wealth, and TTWROR', () {
      final asOf = DateTime(2026, 1, 10);
      final start = DateTime(2025, 1, 5);

      final single = buildSplitClient([150.0]);
      final split2 = buildSplitClient([100.0, 50.0]);
      final split3 = buildSplitClient([60.0, 50.0, 40.0]);

      final refStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(single, asOfDate: asOf);
      final refPerf = PortfolioAnalyticsEngine.computePerformance(
        single,
        startDate: start,
        endDate: asOf,
      );
      final refDiv = PortfolioAnalyticsEngine.computeDividends(
        single,
        asOfDate: asOf,
        statement: refStmt,
      );
      final refForecast = PortfolioAnalyticsEngine.computeDividendForecast(
        single,
        asOfDate: asOf,
        statement: refStmt,
      );

      for (final candidate in [('split2 (100+50)', split2), ('split3 (60+50+40)', split3)]) {
        final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(candidate.$2, asOfDate: asOf);
        final perf = PortfolioAnalyticsEngine.computePerformance(
          candidate.$2,
          startDate: start,
          endDate: asOf,
        );
        final div = PortfolioAnalyticsEngine.computeDividends(
          candidate.$2,
          asOfDate: asOf,
          statement: stmt,
        );
        final forecast = PortfolioAnalyticsEngine.computeDividendForecast(
          candidate.$2,
          asOfDate: asOf,
          statement: stmt,
        );

        expect(stmt.totalWealthBase, closeTo(refStmt.totalWealthBase, 1e-6),
            reason: '${candidate.$1} totalWealthBase');
        expect(stmt.totalCostBasisBase, closeTo(refStmt.totalCostBasisBase, 1e-6),
            reason: '${candidate.$1} totalCostBasisBase');
        expect(perf.ttwror, closeTo(refPerf.ttwror, 1e-6),
            reason: '${candidate.$1} TTWROR');
        expect(div.yieldOnCost, closeTo(refDiv.yieldOnCost, 1e-6),
            reason: '${candidate.$1} portfolio yieldOnCost');
        expect(forecast.totalNext12Months, closeTo(refForecast.totalNext12Months, 1e-6),
            reason: '${candidate.$1} totalNext12Months forecast');
        expect(
          forecast.yieldOnCostBySecurityUuid['sec-tte'],
          closeTo(refForecast.yieldOnCostBySecurityUuid['sec-tte']!, 1e-6),
          reason: '${candidate.$1} per-security YoC',
        );
      }
    });
  });

  group('Financial Conservation Law 3: Envelope Conservation (including Depot Transfers & Same-Day Sell+Transfer)', () {
    test('Sum of scoped portfolios + standalone accounts conserves wealth, FIFO cost basis, dividends, taxes, and fees', () {
      final asOf = DateTime(2026, 6, 15);
      final sharedAcc = Account(uuid: 'acc-shared', name: 'Shared Broker Cash', currencyCode: 'EUR');
      final standaloneAcc = Account(uuid: 'acc-savings', name: 'Savings Account', currencyCode: 'EUR');
      final p1 = Portfolio(uuid: 'port-1', name: 'PEA', referenceAccountUuid: sharedAcc.uuid);
      final p2 = Portfolio(uuid: 'port-2', name: 'CTO', referenceAccountUuid: sharedAcc.uuid);

      final sec = Security(
        uuid: 'sec-cw8',
        name: 'Amundi MSCI World',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 3, 10), price: 120.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 6, 10), price: 130.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 150.0),
        ],
      );

      // Deposits
      sharedAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 1, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(25000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      standaloneAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 1, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      standaloneAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 12, 31),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(120.0),
          type: AccountTransactionType.interest,
        ),
      );

      // Lot 1 in P1: buy 100 @ 100 + 10 fee (total 10,010)
      void addBuy(Portfolio p, Account a, DateTime d, double shares, double amt, double fee) {
        final ptx = PortfolioTransaction(
          date: d,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(amt),
          sharesRaw: PpScale.doubleToShares(shares),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          units: [
            if (fee > 0)
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(fee),
              ),
          ],
        );
        final atx = AccountTransaction(
          date: d,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(amt),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
        );
        final c = CrossEntryRef(
          type: CrossEntryType.buySell,
          portfolioUuid: p.uuid,
          portfolioTransactionUuid: ptx.uuid,
          accountUuid: a.uuid,
          accountTransactionUuid: atx.uuid,
        );
        ptx.crossEntry = c;
        atx.crossEntry = c;
        p.transactions.add(ptx);
        a.transactions.add(atx);
      }

      addBuy(p1, sharedAcc, DateTime(2025, 1, 10), 100.0, 10010.0, 10.0);
      // Lot 2 in P1: buy 50 @ 120 + 5 fee (total 6,005)
      addBuy(p1, sharedAcc, DateTime(2025, 3, 10), 50.0, 6005.0, 5.0);

      // Same-day SELL (20 shares) + DEPOT TRANSFER (60 shares P1 -> P2) on 2025-06-10
      final sellPtx = PortfolioTransaction(
        date: DateTime(2025, 6, 10, 14, 0),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(2580.0), // 20*130 - 15 fee - 5 tax
        sharesRaw: PpScale.doubleToShares(20.0),
        type: PortfolioTransactionType.sell,
        securityUuid: sec.uuid,
        units: [
          TransactionUnit(
            type: TransactionUnitType.fee,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(15.0),
          ),
          TransactionUnit(
            type: TransactionUnitType.tax,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(5.0),
          ),
        ],
      );
      final sellAtx = AccountTransaction(
        date: DateTime(2025, 6, 10, 14, 0),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(2580.0),
        type: AccountTransactionType.sell,
        securityUuid: sec.uuid,
      );
      final sellCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: p1.uuid,
        portfolioTransactionUuid: sellPtx.uuid,
        accountUuid: sharedAcc.uuid,
        accountTransactionUuid: sellAtx.uuid,
      );
      sellPtx.crossEntry = sellCross;
      sellAtx.crossEntry = sellCross;
      p1.transactions.add(sellPtx);
      sharedAcc.transactions.add(sellAtx);

      final tOut = PortfolioTransaction(
        date: DateTime(2025, 6, 10, 10, 0),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(7800.0),
        sharesRaw: PpScale.doubleToShares(60.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: sec.uuid,
      );
      final tIn = PortfolioTransaction(
        date: DateTime(2025, 6, 10, 10, 0),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(7800.0),
        sharesRaw: PpScale.doubleToShares(60.0),
        type: PortfolioTransactionType.transferIn,
        securityUuid: sec.uuid,
      );
      final tCross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: p1.uuid,
        portfolioFromTxUuid: tOut.uuid,
        portfolioToUuid: p2.uuid,
        portfolioToTxUuid: tIn.uuid,
      );
      tOut.crossEntry = tCross;
      tIn.crossEntry = tCross;
      p1.transactions.add(tOut);
      p2.transactions.add(tIn);

      // Dividend with withholding tax paid to shared account after transfer (P1 holds 70, P2 holds 60)
      sharedAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2026, 3, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(260.0),
          sharesRaw: PpScale.doubleToShares(130.0),
          type: AccountTransactionType.dividends,
          securityUuid: sec.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(39.0),
            ),
          ],
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [sharedAcc, standaloneAcc],
        portfolios: [p1, p2],
        securities: [sec],
      );

      final totalStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
      final totalDiv = PortfolioAnalyticsEngine.computeDividends(client, asOfDate: asOf, statement: totalStmt);

      // Partition into disjoint envelopes:
      // P1 (shared ref -> pass-through only), P2 (shared ref -> pass-through only),
      // sharedAcc (standalone cash), standaloneAcc (standalone cash).
      final scopedClients = [
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p1.uuid),
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p2.uuid),
        PortfolioAnalyticsEngine.createFilteredClient(client, accountUuid: sharedAcc.uuid),
        PortfolioAnalyticsEngine.createFilteredClient(client, accountUuid: standaloneAcc.uuid),
      ];

      double sumWealth = 0.0;
      double sumCostBasis = 0.0;
      double sumDividends = 0.0;
      double sumTaxes = 0.0;
      double sumFees = 0.0;

      for (final sc in scopedClients) {
        final s = PortfolioAnalyticsEngine.computeStatementOfAssets(sc, asOfDate: asOf);
        final d = PortfolioAnalyticsEngine.computeDividends(sc, asOfDate: asOf, statement: s);
        sumWealth += s.totalWealthBase;
        sumCostBasis += s.totalCostBasisBase;
        sumDividends += d.totalAllTime;
        sumTaxes += s.totalTaxesBase;
        sumFees += s.totalFeesBase;
      }

      expect(sumWealth, closeTo(totalStmt.totalWealthBase, 1e-4), reason: 'Wealth conservation');
      expect(sumCostBasis, closeTo(totalStmt.totalCostBasisBase, 1e-4),
          reason: 'FIFO cost basis conservation after depot transfer & same-day sell+transfer');
      expect(sumDividends, closeTo(totalDiv.totalAllTime, 1e-4), reason: 'Dividends conservation');
      expect(sumTaxes, closeTo(totalStmt.totalTaxesBase, 1e-4), reason: 'Taxes conservation');
      expect(sumFees, closeTo(totalStmt.totalFeesBase, 1e-4), reason: 'Fees conservation');
    });
  });

  group('Financial Conservation Law 4: Accounting Identities (Randomized Multi-Currency Portfolios)', () {
    test('sum(currencyExposure) == totalWealthBase, assigned + unassigned == totalWealthBase, feesByYear.total == statement.totalFeesBase', () {
      final rng = Random(0xAACC0011);
      final currencies = ['EUR', 'USD', 'GBP', 'CHF'];

      for (int trial = 0; trial < 20; trial++) {
        final fxRates = <String, Map<DateTime, double>>{
          'USD/EUR': {DateTime(2025, 1, 1): 0.90 + rng.nextDouble() * 0.08},
          'GBP/EUR': {DateTime(2025, 1, 1): 1.15 + rng.nextDouble() * 0.08},
          'CHF/EUR': {DateTime(2025, 1, 1): 1.02 + rng.nextDouble() * 0.08},
        };

        final accounts = <Account>[
          for (int i = 0; i < 3; i++)
            Account(
              uuid: 'acc-$trial-$i',
              name: 'Acc $i',
              currencyCode: currencies[rng.nextInt(currencies.length)],
            ),
        ];
        final port = Portfolio(
          uuid: 'port-$trial',
          name: 'Main Depot',
          referenceAccountUuid: accounts.first.uuid,
        );
        final securities = <Security>[
          for (int i = 0; i < 4; i++)
            Security(
              uuid: 'sec-$trial-$i',
              name: 'Sec $i',
              currencyCode: currencies[rng.nextInt(currencies.length)],
              prices: [
                SecurityPrice.fromDouble(
                  date: DateTime(2025, 1, 1),
                  price: 20.0 + rng.nextDouble() * 200.0,
                ),
                SecurityPrice.fromDouble(
                  date: DateTime(2026, 1, 1),
                  price: 20.0 + rng.nextDouble() * 250.0,
                ),
              ],
            ),
        ];

        for (final acc in accounts) {
          acc.transactions.add(
            AccountTransaction(
              date: DateTime(2025, 1, 5),
              currencyCode: acc.currencyCode,
              amountRaw: PpScale.doubleToAmount(5000.0 + rng.nextInt(15000)),
              type: AccountTransactionType.deposit,
            ),
          );
          if (rng.nextBool()) {
            acc.transactions.add(
              AccountTransaction(
                date: DateTime(2025, 7, 10),
                currencyCode: acc.currencyCode,
                amountRaw: PpScale.doubleToAmount(5.0 + rng.nextInt(30)),
                type: AccountTransactionType.fees,
              ),
            );
          }
          if (rng.nextBool()) {
            acc.transactions.add(
              AccountTransaction(
                date: DateTime(2025, 8, 10),
                currencyCode: acc.currencyCode,
                amountRaw: PpScale.doubleToAmount(10.0 + rng.nextInt(40)),
                type: AccountTransactionType.taxes,
              ),
            );
          }
        }

        for (final sec in securities) {
          final acc = accounts[rng.nextInt(accounts.length)];
          final shares = 5.0 + rng.nextInt(30);
          final fee = 2.0 + rng.nextInt(15);
          final tax = rng.nextBool() ? (1.0 + rng.nextInt(10)).toDouble() : 0.0;
          final gross = 400.0 + rng.nextInt(1500);
          final total = gross + fee + tax;
          final ptx = PortfolioTransaction(
            date: DateTime(2025, 2, 1 + rng.nextInt(25)),
            currencyCode: acc.currencyCode,
            amountRaw: PpScale.doubleToAmount(total),
            sharesRaw: PpScale.doubleToShares(shares),
            type: PortfolioTransactionType.buy,
            securityUuid: sec.uuid,
            units: [
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: acc.currencyCode,
                amountRaw: PpScale.doubleToAmount(fee),
              ),
              if (tax > 0)
                TransactionUnit(
                  type: TransactionUnitType.tax,
                  currencyCode: acc.currencyCode,
                  amountRaw: PpScale.doubleToAmount(tax),
                ),
            ],
          );
          final atx = AccountTransaction(
            date: ptx.date,
            currencyCode: acc.currencyCode,
            amountRaw: ptx.amountRaw,
            type: AccountTransactionType.buy,
            securityUuid: sec.uuid,
          );
          final cross = CrossEntryRef(
            type: CrossEntryType.buySell,
            portfolioUuid: port.uuid,
            portfolioTransactionUuid: ptx.uuid,
            accountUuid: acc.uuid,
            accountTransactionUuid: atx.uuid,
          );
          ptx.crossEntry = cross;
          atx.crossEntry = cross;
          port.transactions.add(ptx);
          acc.transactions.add(atx);
        }

        // Partial taxonomy assigning subset of securities & accounts (partial weights <= 100%)
        final tax = Taxonomy(
          name: 'Asset Classes',
          root: Classification(
            name: 'Root',
            weight: PpScale.weightFactor,
            children: [
              Classification(
                name: 'Equities',
                weight: 6000,
                assignments: [
                  ClassificationAssignment(
                    vehicleType: InvestmentVehicleType.security,
                    vehicleUuid: securities[0].uuid,
                    weight: PpScale.weightFactor,
                  ),
                  ClassificationAssignment(
                    vehicleType: InvestmentVehicleType.security,
                    vehicleUuid: securities[1].uuid,
                    weight: 5000,
                  ),
                ],
              ),
              Classification(
                name: 'Cash',
                weight: 4000,
                assignments: [
                  ClassificationAssignment(
                    vehicleType: InvestmentVehicleType.account,
                    vehicleUuid: accounts[0].uuid,
                    weight: PpScale.weightFactor,
                  ),
                ],
              ),
            ],
          ),
        );

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: accounts,
          portfolios: [port],
          securities: securities,
          taxonomies: [tax],
          exchangeRates: fxRates,
        );

        final asOf = DateTime(2026, 1, 1);
        final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
        final fxExp = PortfolioAnalyticsEngine.computeCurrencyExposure(client, statement: stmt);
        final taxReport = PortfolioAnalyticsEngine.computeTaxonomyReport(
          client,
          tax,
          statement: stmt,
        );
        final feesReport = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(client);

        final fxSum = fxExp.values.fold<double>(0.0, (s, v) => s + v);
        expect(
          fxSum,
          closeTo(stmt.totalWealthBase, 1e-4),
          reason: 'Trial #$trial: sum(currencyExposure) must equal totalWealthBase',
        );

        expect(
          taxReport.totalAssignedBase + taxReport.unassignedBase,
          closeTo(stmt.totalWealthBase, 1e-4),
          reason: 'Trial #$trial: assigned + unassigned must equal totalWealthBase',
        );

        expect(
          feesReport.totalFees,
          closeTo(stmt.totalFeesBase, 1e-4),
          reason: 'Trial #$trial: feesByYear.totalFees must equal statement.totalFeesBase',
        );
        expect(
          feesReport.totalTaxes,
          closeTo(stmt.totalTaxesBase, 1e-4),
          reason: 'Trial #$trial: feesByYear.totalTaxes must equal statement.totalTaxesBase',
        );
      }
    });
  });
}
