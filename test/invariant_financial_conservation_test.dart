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
    });

    test('2x leveraged short position & 100% margin wipeout report -100% (not -50%) and conserve zero-flow returns', () {
      // Case A: 2x leveraged short position with zero external cash flows in window
      // Deposit 10,000 collateral, short-sell 200 shares @ 100 (+20,000 cash -> 30,000 cash, -20,000 short = 10,000 equity)
      final secShort = Security(
        uuid: 'sec-2x-short',
        name: '2x Short Equity',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2023, 12, 20), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 1), price: 85.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 12, 31), price: 80.0),
        ],
      );
      final accShort = Account(uuid: 'acc-2x-short', name: 'Short Margin', currencyCode: 'EUR');
      final portShort = Portfolio(
        uuid: 'port-2x-short',
        name: 'Short Depot',
        referenceAccountUuid: accShort.uuid,
      );
      accShort.transactions.add(
        AccountTransaction(
          date: DateTime(2023, 12, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final sPtx = PortfolioTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(20000.0),
        sharesRaw: PpScale.doubleToShares(200.0),
        type: PortfolioTransactionType.sell,
        securityUuid: secShort.uuid,
      );
      final sAtx = AccountTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(20000.0),
        type: AccountTransactionType.sell,
        securityUuid: secShort.uuid,
      );
      final sCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portShort.uuid,
        portfolioTransactionUuid: sPtx.uuid,
        accountUuid: accShort.uuid,
        accountTransactionUuid: sAtx.uuid,
      );
      sPtx.crossEntry = sCross;
      sAtx.crossEntry = sCross;
      portShort.transactions.add(sPtx);
      accShort.transactions.add(sAtx);

      // Price falls 100 -> 80: short shrinks -20,000 -> -16,000 => equity 10,000 -> 14,000 (+40%)
      assertZeroFlowConservation(
        PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [accShort],
          portfolios: [portShort],
          securities: [secShort],
        ),
        start: DateTime(2024, 1, 1),
        end: DateTime(2024, 12, 31),
        label: '2x leveraged short gain',
      );

      // Case B: 2x leveraged short 100% wipeout (price rises 100 -> 150: equity 10,000 -> 0)
      final secShortWipe = Security(
        uuid: 'sec-2x-short-wipe',
        name: 'Squeezed Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2023, 12, 20), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 15), price: 150.0),
        ],
      );
      final accShortWipe = Account(uuid: 'acc-short-wipe', name: 'Cash', currencyCode: 'EUR');
      final portShortWipe = Portfolio(
        uuid: 'port-short-wipe',
        name: 'Depot',
        referenceAccountUuid: accShortWipe.uuid,
      );
      accShortWipe.transactions.add(
        AccountTransaction(
          date: DateTime(2023, 12, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final swPtx = PortfolioTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(20000.0),
        sharesRaw: PpScale.doubleToShares(200.0),
        type: PortfolioTransactionType.sell,
        securityUuid: secShortWipe.uuid,
      );
      final swAtx = AccountTransaction(
        date: DateTime(2023, 12, 20),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(20000.0),
        type: AccountTransactionType.sell,
        securityUuid: secShortWipe.uuid,
      );
      final swCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portShortWipe.uuid,
        portfolioTransactionUuid: swPtx.uuid,
        accountUuid: accShortWipe.uuid,
        accountTransactionUuid: swAtx.uuid,
      );
      swPtx.crossEntry = swCross;
      swAtx.crossEntry = swCross;
      portShortWipe.transactions.add(swPtx);
      accShortWipe.transactions.add(swAtx);

      final shortWipeClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [accShortWipe],
        portfolios: [portShortWipe],
        securities: [secShortWipe],
      );
      assertZeroFlowConservation(
        shortWipeClient,
        start: DateTime(2024, 1, 1),
        end: DateTime(2024, 1, 15),
        label: '2x short 100% wipeout',
      );
      final shortWipePerf = PortfolioAnalyticsEngine.computePerformance(
        shortWipeClient,
        startDate: DateTime(2024, 1, 1),
        endDate: DateTime(2024, 1, 15),
      );
      expect(shortWipePerf.ttwror, closeTo(-1.0, 1e-6));
      expect(shortWipePerf.irr, closeTo(-1.0, 1e-6));

      // Case C: Same-day 2x margin buy & 100% wipeout (must be -100%, NOT -50%!)
      // Deposit 10,000, buy 20,000 on margin on Day 1 (cash = -10,000), price drops 100 -> 50 on Day 1!
      final secMarginWipe = Security(
        uuid: 'sec-2x-margin-wipe',
        name: '2x Margin Crash',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 2), price: 50.0),
        ],
      );
      final accMarginWipe = Account(uuid: 'acc-mw', name: 'Margin', currencyCode: 'EUR');
      final portMarginWipe = Portfolio(
        uuid: 'port-mw',
        name: 'Depot',
        referenceAccountUuid: accMarginWipe.uuid,
      );
      accMarginWipe.transactions.add(
        AccountTransaction(
          date: DateTime(2023, 12, 31),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final mwPtx = PortfolioTransaction(
        date: DateTime(2024, 1, 2),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(20000.0),
        sharesRaw: PpScale.doubleToShares(200.0),
        type: PortfolioTransactionType.buy,
        securityUuid: secMarginWipe.uuid,
      );
      final mwAtx = AccountTransaction(
        date: DateTime(2024, 1, 2),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(20000.0),
        type: AccountTransactionType.buy,
        securityUuid: secMarginWipe.uuid,
      );
      final mwCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portMarginWipe.uuid,
        portfolioTransactionUuid: mwPtx.uuid,
        accountUuid: accMarginWipe.uuid,
        accountTransactionUuid: mwAtx.uuid,
      );
      mwPtx.crossEntry = mwCross;
      mwAtx.crossEntry = mwCross;
      portMarginWipe.transactions.add(mwPtx);
      accMarginWipe.transactions.add(mwAtx);

      final marginWipeClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [accMarginWipe],
        portfolios: [portMarginWipe],
        securities: [secMarginWipe],
      );
      // Zero external flows between Jan 1 EOD (equity 10,000) and Jan 2 EOD (equity 0): MUST be -100%, NOT -50%!
      assertZeroFlowConservation(
        marginWipeClient,
        start: DateTime(2024, 1, 1),
        end: DateTime(2024, 1, 2),
        label: 'Same-day 2x margin buy & 100% wipeout',
      );
      final marginWipePerf = PortfolioAnalyticsEngine.computePerformance(
        marginWipeClient,
        startDate: DateTime(2024, 1, 2),
        endDate: DateTime(2024, 1, 2),
      );
      expect(marginWipePerf.startWealth, closeTo(10000.0, 1e-4));
      expect(marginWipePerf.endWealth, closeTo(0.0, 1e-4));
      expect(marginWipePerf.ttwror, closeTo(-1.0, 1e-6));
      expect(marginWipePerf.irr, closeTo(-1.0, 1e-6));

      // Case D: Margin funded purely by retained profits after withdrawing initial deposit
      // (cumulativeInvested == 0, yet equity == +10,000!) -> must NOT halve leveraged gains!
      final secProfitMargin = Security(
        uuid: 'sec-profit-margin',
        name: 'Profit Margin Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2023, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2023, 12, 1), price: 200.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 1, 1), price: 200.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 240.0),
        ],
      );
      final accPM = Account(uuid: 'acc-pm', name: 'Cash', currencyCode: 'EUR');
      final portPM = Portfolio(uuid: 'port-pm', name: 'Depot', referenceAccountUuid: accPM.uuid);
      accPM.transactions.addAll([
        AccountTransaction(
          date: DateTime(2023, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
        // Withdraw original 10,000 after stock doubles to 20,000 -> cumulativeInvested = 0, cash = -10,000, sec = +20,000, equity = +10,000!
        AccountTransaction(
          date: DateTime(2023, 12, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.removal,
        ),
      ]);
      final pmBuyP = PortfolioTransaction(
        date: DateTime(2023, 1, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(10000.0),
        sharesRaw: PpScale.doubleToShares(100.0),
        type: PortfolioTransactionType.buy,
        securityUuid: secProfitMargin.uuid,
      );
      final pmBuyA = AccountTransaction(
        date: DateTime(2023, 1, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(10000.0),
        type: AccountTransactionType.buy,
        securityUuid: secProfitMargin.uuid,
      );
      final pmCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portPM.uuid,
        portfolioTransactionUuid: pmBuyP.uuid,
        accountUuid: accPM.uuid,
        accountTransactionUuid: pmBuyA.uuid,
      );
      pmBuyP.crossEntry = pmCross;
      pmBuyA.crossEntry = pmCross;
      portPM.transactions.add(pmBuyP);
      accPM.transactions.add(pmBuyA);

      // Start equity = 20,000 - 10,000 = 10,000; end equity = 24,000 - 10,000 = 14,000 (+40%, NOT +20%!)
      assertZeroFlowConservation(
        PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [accPM],
          portfolios: [portPM],
          securities: [secProfitMargin],
        ),
        start: DateTime(2024, 1, 1),
        end: DateTime(2025, 1, 1),
        label: 'Retained-profit margin (cumulativeInvested == 0)',
      );
    });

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

    test('Multi-portfolio / multi-tranche per-depot tx.shares dividends across K portfolios do NOT multiply forecast or YoC by K', () {
      final asOf = DateTime(2026, 1, 10);
      final sec = Security(
        uuid: 'sec-tte-k',
        name: 'TotalEnergies SE',
        tickerSymbol: 'TTE.PA',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 50.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 60.0),
        ],
      );

      PortfolioClient buildPerDepotDividendsClient(List<double> shareSlices) {
        final accounts = <Account>[];
        final portfolios = <Portfolio>[];
        for (int i = 0; i < shareSlices.length; i++) {
          final shares = shareSlices[i];
          final cost = shares * 50.0;
          final acc = Account(uuid: 'acc-k-$i', name: 'Cash $i', currencyCode: 'EUR');
          final port = Portfolio(uuid: 'port-k-$i', name: 'Depot $i', referenceAccountUuid: acc.uuid);
          acc.transactions.add(
            AccountTransaction(
              date: DateTime(2025, 1, 5),
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(cost),
              type: AccountTransactionType.deposit,
            ),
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

          // Separate per-depot quarterly dividends with each depot's own tx.shares
          // (staggered by i days as different brokers settle on slightly different days!)
          for (final m in [3, 6, 9, 12]) {
            acc.transactions.add(
              AccountTransaction(
                date: DateTime(2025, m, 20 + i),
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(shares * 0.75), // €3.00/sh annual = 6.0% YoC
                sharesRaw: PpScale.doubleToShares(shares),
                type: AccountTransactionType.dividends,
                securityUuid: sec.uuid,
              ),
            );
          }

          accounts.add(acc);
          portfolios.add(port);
        }

        return PortfolioClient(
          baseCurrency: 'EUR',
          accounts: accounts,
          portfolios: portfolios,
          securities: [sec],
        );
      }

      // 150 total shares @ €50 = €7,500 cost; €3.00/sh annual = €450 forecast, 6.0% YoC.
      for (final slices in [
        [150.0],
        [100.0, 50.0],
        [60.0, 50.0, 40.0],
      ]) {
        final c = buildPerDepotDividendsClient(slices);
        final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(c, asOfDate: asOf);
        final div = PortfolioAnalyticsEngine.computeDividends(c, asOfDate: asOf, statement: stmt);
        final forecast =
            PortfolioAnalyticsEngine.computeDividendForecast(c, asOfDate: asOf, statement: stmt);

        expect(
          forecast.totalNext12Months,
          closeTo(450.0, 1e-4),
          reason: 'K=${slices.length}: forecast must be €450, NOT ${slices.length}x (€${450 * slices.length})',
        );
        expect(
          forecast.yieldOnCostBySecurityUuid[sec.uuid],
          closeTo(0.06, 1e-5),
          reason: 'K=${slices.length}: per-security YoC must be 6%, NOT ${slices.length * 6}%',
        );
        expect(
          div.yieldOnCost,
          closeTo(0.06, 1e-5),
          reason: 'K=${slices.length}: portfolio YoC must be 6%, NOT ${slices.length * 6}%',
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

    test('Unreferenced-account depot transfer attributes post-transfer dividends, taxes, and fees without permanent leakage', () {
      final asOf = DateTime(2026, 12, 31);
      final unrefUsdAcc = Account(uuid: 'acc-usd-unref', name: 'USD Dividend Cash', currencyCode: 'USD');
      final p1 = Portfolio(uuid: 'port-src', name: 'Depot A');
      final p2 = Portfolio(uuid: 'port-dst', name: 'Depot B');

      final aapl = Security(
        uuid: 'sec-aapl-unref',
        name: 'Apple Inc',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 12, 31), price: 120.0),
        ],
      );

      unrefUsdAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 1, 5),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
      );

      // P1 buys 100 AAPL via unreferenced USD account
      final buyP = PortfolioTransaction(
        date: DateTime(2025, 1, 10),
        currencyCode: 'USD',
        amountRaw: PpScale.doubleToAmount(10000.0),
        sharesRaw: PpScale.doubleToShares(100.0),
        type: PortfolioTransactionType.buy,
        securityUuid: aapl.uuid,
      );
      final buyA = AccountTransaction(
        date: DateTime(2025, 1, 10),
        currencyCode: 'USD',
        amountRaw: PpScale.doubleToAmount(10000.0),
        type: AccountTransactionType.buy,
        securityUuid: aapl.uuid,
      );
      final buyCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: p1.uuid,
        portfolioTransactionUuid: buyP.uuid,
        accountUuid: unrefUsdAcc.uuid,
        accountTransactionUuid: buyA.uuid,
      );
      buyP.crossEntry = buyCross;
      buyA.crossEntry = buyCross;
      p1.transactions.add(buyP);
      unrefUsdAcc.transactions.add(buyA);

      // Pre-transfer dividend (100% belongs to P1)
      unrefUsdAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.dividends,
          securityUuid: aapl.uuid,
        ),
      );

      // Full depot transfer: all 100 AAPL moved P1 -> P2 on 2025-12-01
      final tOut = PortfolioTransaction(
        date: DateTime(2025, 12, 1),
        currencyCode: 'USD',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(100.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: aapl.uuid,
      );
      final tIn = PortfolioTransaction(
        date: DateTime(2025, 12, 1),
        currencyCode: 'USD',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(100.0),
        type: PortfolioTransactionType.transferIn,
        securityUuid: aapl.uuid,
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

      // Post-transfer dividend, withholding tax, and ADR fee (100% belong to P2!)
      unrefUsdAcc.transactions.addAll([
        AccountTransaction(
          date: DateTime(2026, 6, 15),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(200.0),
          type: AccountTransactionType.dividends,
          securityUuid: aapl.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(30.0),
            ),
          ],
        ),
        AccountTransaction(
          date: DateTime(2026, 9, 15),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(10.0),
          type: AccountTransactionType.fees,
          securityUuid: aapl.uuid,
        ),
      ]);

      final client = PortfolioClient(
        baseCurrency: 'USD',
        accounts: [unrefUsdAcc],
        portfolios: [p1, p2],
        securities: [aapl],
      );

      final sP1 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p1.uuid),
        asOfDate: asOf,
      );
      final sP2 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p2.uuid),
        asOfDate: asOf,
      );

      // P1 gets ONLY the pre-transfer $100 dividend; P2 gets the post-transfer $200 dividend, $30 tax, $10 fee!
      expect(sP1.totalDividendsBase, closeTo(100.0, 1e-4));
      expect(sP2.totalDividendsBase, closeTo(200.0, 1e-4));
      expect(sP1.totalTaxesBase, closeTo(0.0, 1e-4));
      expect(sP2.totalTaxesBase, closeTo(30.0, 1e-4));
      expect(sP1.totalFeesBase, closeTo(0.0, 1e-4));
      expect(sP2.totalFeesBase, closeTo(10.0, 1e-4));
    });

    test('Same-day SELL (09:00) followed by depot transfer (14:00) matches FIFO lot ordering between EnvelopeFilter and StatementOfAssets', () {
      final asOf = DateTime(2026, 6, 15);
      final acc = Account(uuid: 'acc-fifo-order', name: 'Cash', currencyCode: 'EUR');
      final p1 = Portfolio(uuid: 'p1-fifo', name: 'Depot 1', referenceAccountUuid: acc.uuid);
      final p2 = Portfolio(uuid: 'p2-fifo', name: 'Depot 2', referenceAccountUuid: acc.uuid);
      final sec = Security(
        uuid: 'sec-fifo-order',
        name: 'World ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 3, 10), price: 200.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 6, 10), price: 250.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 300.0),
        ],
      );

      // Lot 1: 50 sh @ 100 = 5,000; Lot 2: 50 sh @ 200 = 10,000
      p1.transactions.addAll([
        PortfolioTransaction(
          date: DateTime(2025, 1, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5000.0),
          sharesRaw: PpScale.doubleToShares(50.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2025, 3, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          sharesRaw: PpScale.doubleToShares(50.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
        // Same-day 09:00 SELL of 20 sh -> consumes 20 of Lot 1 (cost 2,000)
        PortfolioTransaction(
          uuid: 'sell-0900',
          date: DateTime(2025, 6, 10, 9, 0),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5000.0),
          sharesRaw: PpScale.doubleToShares(20.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: sec.uuid,
        ),
      ]);

      // Same-day 14:00 TRANSFER_OUT/IN of 60 sh P1 -> P2 -> MUST carry 30 of Lot 1 (3,000) + 30 of Lot 2 (6,000) = 9,000!
      // P1 retains 20 of Lot 2 = 4,000. Total remaining = 13,000!
      final tOut = PortfolioTransaction(
        uuid: 'tout-1400',
        date: DateTime(2025, 6, 10, 14, 0),
        currencyCode: 'EUR',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(60.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: sec.uuid,
      );
      final tIn = PortfolioTransaction(
        uuid: 'tin-1400',
        date: DateTime(2025, 6, 10, 14, 0),
        currencyCode: 'EUR',
        amountRaw: 0,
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

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [p1, p2],
        securities: [sec],
      );

      final totalStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
      final sP1 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p1.uuid),
        asOfDate: asOf,
      );
      final sP2 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p2.uuid),
        asOfDate: asOf,
      );

      expect(totalStmt.totalCostBasisBase, closeTo(13000.0, 1e-4));
      expect(sP1.totalCostBasisBase, closeTo(4000.0, 1e-4));
      expect(sP2.totalCostBasisBase, closeTo(9000.0, 1e-4));
      expect(
        sP1.totalCostBasisBase + sP2.totalCostBasisBase,
        closeTo(totalStmt.totalCostBasisBase, 1e-4),
      );
      expect(
        sP1.totalRealizedGainBase + sP2.totalRealizedGainBase,
        closeTo(totalStmt.totalRealizedGainBase, 1e-4),
      );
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

  group('Financial Conservation Law 5: PR 3 Engine Math, Valuation, Transfers & Performance Invariants', () {
    test('1-day XIRR inflow does not collapse to 0% and Day-1 chart IRR does not distort by ~26x', () {
      // Part A: 1-day period with inflow on start == end and +5% EOD gain
      final sec1d = Security(
        uuid: 'sec-1d-xirr',
        name: 'Intraday Mover',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 105.0),
        ],
      );
      final port1d = Portfolio(
        uuid: 'port-1d',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec1d.uuid,
          ),
        ],
      );
      final perf1d = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [sec1d], portfolios: [port1d]),
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 1),
      );
      expect(perf1d.ttwror, closeTo(0.05, 1e-6));
      final expected1dAnnIrr = pow(1.05, 365.25).toDouble() - 1.0;
      expect(
        perf1d.irr,
        closeTo(expected1dAnnIrr, expected1dAnnIrr * 1e-4),
        reason: '1-day XIRR inflow must NOT return 0% due to same-day EOD timestamp collision',
      );

      // Part B: 30-day period with +1% move on Day 1 -> Day-1 chart cumulativeIrr must NOT
      // be amplified ~26x to +29.6% by the broken (elapsedDays / 14.0) exponent cancellation!
      final sec30d = Security(
        uuid: 'sec-30d-damp',
        name: 'Steady Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 2), price: 101.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 30), price: 103.0),
        ],
      );
      final port30d = Portfolio(
        uuid: 'port-30d',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec30d.uuid,
          ),
        ],
      );
      final perf30d = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [sec30d], portfolios: [port30d]),
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 30),
      );
      // Day 1 (index 1, 2026-06-02) gained exactly +1.0%: chart IRR must be ~+1.0%, NOT +29.6%!
      expect(
        perf30d.series[1].cumulativeIrr,
        closeTo(0.01, 0.005),
        reason: 'Day-1 chart IRR should reflect unannualized +1% return, not ~26x (+29.6%)',
      );
      expect(perf30d.series.last.cumulativeIrr, closeTo(perf30d.irr.clamp(-1.0, 10.0), 1e-6));
    });

    test('Unquoted foreign-currency security reflects FX movement without freezing return or fabricating native price crash', () {
      final unquotedUsd = Security(
        uuid: 'sec-unquoted-usd',
        name: 'Private US Fund',
        currencyCode: 'USD',
        prices: const [], // No price quotes!
      );
      final port = Portfolio(
        uuid: 'port-unquoted',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'USD',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0), // $100/sh
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: unquotedUsd.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [unquotedUsd],
        portfolios: [port],
        exchangeRates: {
          'USD/EUR': {
            DateTime(2025, 1, 1): 1.00,
            DateTime(2025, 6, 1): 1.20, // USD strengthens +20% vs EUR
          },
        },
      );

      final asOf = DateTime(2025, 6, 1);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 1, 1),
        endDate: asOf,
      );

      final pos = stmt.positions.single;
      expect(pos.latestPriceNative, closeTo(100.0, 1e-4),
          reason: 'Native USD price must remain \$100, NOT crash to \$83.33');
      expect(pos.marketValueBase, closeTo(1200.0, 1e-4),
          reason: 'Base EUR value must reflect +20% FX move (€1,200)');
      expect(stmt.totalWealthBase, closeTo(perf.endWealth, 1e-4));
      expect(perf.ttwror, closeTo(0.20, 1e-4),
          reason: 'FX return on unquoted USD security must be +20%, NOT frozen at 0%');
    });

    test('Delayed in-transit cash transfer conserves sum(cashAccounts) == totalCashBase and currencyExposure', () {
      final accA = Account(uuid: 'acc-tr-a', name: 'Bank A', currencyCode: 'USD');
      final accB = Account(uuid: 'acc-tr-b', name: 'Bank B', currencyCode: 'USD');
      final outTx = AccountTransaction(
        date: DateTime(2026, 6, 10),
        currencyCode: 'USD',
        amountRaw: PpScale.doubleToAmount(500.0),
        type: AccountTransactionType.transferOut,
      );
      final inTx = AccountTransaction(
        date: DateTime(2026, 6, 13),
        currencyCode: 'USD',
        amountRaw: PpScale.doubleToAmount(500.0),
        type: AccountTransactionType.transferIn,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: accA.uuid,
        accountFromTxUuid: outTx.uuid,
        accountToUuid: accB.uuid,
        accountToTxUuid: inTx.uuid,
      );
      outTx.crossEntry = cross;
      inTx.crossEntry = cross;
      accA.transactions.addAll([
        AccountTransaction(
          date: DateTime(2026, 6, 1),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(2000.0),
          type: AccountTransactionType.deposit,
        ),
        outTx,
      ]);
      accB.transactions.add(inTx);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [accA, accB],
        exchangeRates: {
          'USD/EUR': {DateTime(2026, 6, 1): 0.90},
        },
      );

      final asOf = DateTime(2026, 6, 11); // Mid-transit!
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
      final fxExp = PortfolioAnalyticsEngine.computeCurrencyExposure(client, statement: stmt);

      final sumCashAccounts = stmt.cashAccounts.fold<double>(0.0, (s, a) => s + a.balanceBase);
      final sumFx = fxExp.values.fold<double>(0.0, (s, v) => s + v);

      expect(stmt.totalCashBase, closeTo(1800.0, 1e-4));
      expect(sumCashAccounts, closeTo(stmt.totalCashBase, 1e-4),
          reason: 'sum(cashAccounts) must equal totalCashBase even mid-transit');
      expect(sumFx, closeTo(stmt.totalWealthBase, 1e-4),
          reason: 'sum(currencyExposure) must include in-transit cash');
    });

    test('Same-day interest + withdrawal in dividend forecast scales by pre-withdrawal balance', () {
      final acc = Account(
        uuid: 'acc-savings-same-day',
        name: 'High-Yield Savings',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            type: AccountTransactionType.deposit,
          ),
          // Earns €300 annual interest on Dec 31 (3% on €10,000)
          AccountTransaction(
            date: DateTime(2025, 12, 31),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(300.0),
            type: AccountTransactionType.interest,
          ),
          // Same-day withdrawal of €9,300 leaves €1,000 in the account
          AccountTransaction(
            date: DateTime(2025, 12, 31),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(9300.0),
            type: AccountTransactionType.removal,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final forecast = PortfolioAnalyticsEngine.computeDividendForecast(
        client,
        asOfDate: DateTime(2026, 1, 15),
      );
      // Must scale €300 * (€1,000 / €10,000) = €30 (NOT €300 on a €1,000 balance!)
      expect(forecast.totalNext12Months, closeTo(30.0, 1e-2));
    });

    test('Long + short mixed portfolio totalCostBasisBase, unrealizedGainRatio, and yieldOnCost do not blow up or flip sign', () {
      final secLong = Security(
        uuid: 'sec-mix-long',
        name: 'Dividend Long',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 110.0),
        ],
      );
      final secShort = Security(
        uuid: 'sec-mix-short',
        name: 'Hedge Short',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 98.0),
        ],
      );
      final acc = Account(
        uuid: 'acc-mix',
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(20000.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2025, 12, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(400.0), // 4% on €10,000 long
            sharesRaw: PpScale.doubleToShares(100.0),
            type: AccountTransactionType.dividends,
            securityUuid: secLong.uuid,
          ),
        ],
      );
      final port = Portfolio(
        uuid: 'port-mix',
        name: 'Long-Short Depot',
        referenceAccountUuid: acc.uuid,
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            sharesRaw: PpScale.doubleToShares(100.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secLong.uuid,
          ),
          // Short 99 shares @ 100 = -9,900 signed basis
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(9900.0),
            sharesRaw: PpScale.doubleToShares(99.0),
            type: PortfolioTransactionType.sell,
            securityUuid: secShort.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [secLong, secShort],
      );
      final asOf = DateTime(2026, 1, 1);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
      final div = PortfolioAnalyticsEngine.computeDividends(client, asOfDate: asOf, statement: stmt);

      // Gross deployed cost basis = 10,000 + 9,900 = 19,900 (NOT +100!)
      // Unrealized gain = (+1,000 long) + (+198 short) = +1,198
      expect(stmt.totalCostBasisBase, closeTo(19900.0, 1e-4));
      expect(stmt.totalUnrealizedGainBase, closeTo(1198.0, 1e-4));
      expect(stmt.unrealizedGainRatio, closeTo(1198.0 / 19900.0, 1e-5));
      expect(div.yieldOnCost, greaterThan(0.01));
      expect(div.yieldOnCost, lessThanOrEqualTo(0.05));
    });

    test('Volatility & Sharpe annualize full-year weekday (~261) and calendar-day (365.25) series consistently', () {
      // Full-year 2025 (365 calendar days, 261 weekdays) alternating +/-1% on every weekday
      final weekdayPrices = <SecurityPrice>[];
      double p = 100.0;
      int wIdx = 0;
      for (var d = DateTime(2025, 1, 1); !d.isAfter(DateTime(2025, 12, 31)); d = DateTime(d.year, d.month, d.day + 1)) {
        if (d.weekday <= DateTime.friday) {
          if (wIdx > 0) {
            p *= (wIdx.isOdd ? 1.01 : 0.99);
          }
          weekdayPrices.add(SecurityPrice.fromDouble(date: d, price: p));
          wIdx++;
        }
      }
      final secEq = Security(uuid: 'sec-vol-wd', name: 'Weekday ETF', currencyCode: 'EUR', prices: weekdayPrices);
      final portEq = Portfolio(
        uuid: 'port-vol-wd',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            sharesRaw: PpScale.doubleToShares(100.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secEq.uuid,
          ),
        ],
      );
      final perfEq = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [secEq], portfolios: [portEq]),
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 12, 31),
      );

      // Compute sample std of the 261 weekday returns: true annualization uses ~261 weekdays/year (not 252!)
      final wdRets = <double>[0.0];
      for (int i = 1; i < wIdx; i++) {
        wdRets.add(i.isOdd ? 0.01 : -0.01);
      }
      final meanWd = wdRets.reduce((a, b) => a + b) / wdRets.length;
      final varWd = wdRets.map((r) => (r - meanWd) * (r - meanWd)).reduce((a, b) => a + b) / (wdRets.length - 1);
      final expectedVolWd = sqrt(varWd) * sqrt(wdRets.length * 365.25 / 365.0);
      expect(perfEq.volatilityAnnualized, closeTo(expectedVolWd, 1e-4));

      // 365-day daily-interest cash account (non-crypto, moves every calendar day!)
      final accDaily = Account(
        uuid: 'acc-daily-int',
        name: 'Daily Interest',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            type: AccountTransactionType.deposit,
          ),
        ],
      );
      for (var d = DateTime(2025, 1, 2); !d.isAfter(DateTime(2025, 12, 31)); d = DateTime(d.year, d.month, d.day + 1)) {
        // Alternating €1 / €3 daily interest on ALL 364 days -> 365 calendar-day series
        final amt = d.day.isEven ? 3.0 : 1.0;
        accDaily.transactions.add(
          AccountTransaction(
            date: d,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(amt),
            type: AccountTransactionType.interest,
          ),
        );
      }
      final perfDaily = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', accounts: [accDaily]),
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 12, 31),
        riskFreeRate: 0.03,
      );
      // Average ~€2/day on ~€10,365 -> ~7.0% annualized vs 3% rf -> strong positive Sharpe!
      // Under old 252 annualization of 365 samples, annualized return was understated by 252/365.25 (31%)!
      expect(perfDaily.sharpeRatio, greaterThan(15.0));
    });

    test('Covering a fromTransfer short lot via buy/deliveryInbound does NOT book phantom realized P&L', () {
      final sec = Security(
        uuid: 'sec-from-transfer-short',
        name: 'Transferred Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 120.0),
        ],
      );
      final port = Portfolio(
        uuid: 'port-ft-short',
        name: 'Depot',
        transactions: [
          // Unpaired transferOut opens a fromTransfer: true short lot (NOT a short sale!)
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: 0,
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.transferOut,
            securityUuid: sec.uuid,
          ),
          // Subsequent buy/deliveryInbound covers the fromTransfer short lot
          PortfolioTransaction(
            date: DateTime(2026, 1, 10),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1200.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]),
        asOfDate: DateTime(2026, 1, 10),
      );
      expect(stmt.positions, isEmpty);
      expect(stmt.totalRealizedGainBase, closeTo(0.0, 1e-6),
          reason: 'Closing a fromTransfer short lot must NOT book phantom realized gain/loss');
    });

    test('computeFeesAndTaxesByYear matches StatementOfAssets (asOfDate & account tx unit types)', () {
      final acc = Account(
        uuid: 'acc-fees-match',
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            type: AccountTransactionType.deposit,
            units: [
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(15.0),
              ),
            ],
          ),
          AccountTransaction(
            date: DateTime(2025, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(25.0),
            type: AccountTransactionType.fees,
          ),
          AccountTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(40.0),
            type: AccountTransactionType.fees,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final asOf = DateTime(2025, 12, 31);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
      final feesReport = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(client, asOfDate: asOf);

      expect(feesReport.totalFees, closeTo(stmt.totalFeesBase, 1e-6));
      expect(feesReport.totalTaxes, closeTo(stmt.totalTaxesBase, 1e-6));
    });

    test('estimateAverageMonthlySavings includes unpaired transfers and does not let scoped buys cancel deposits', () {
      final sec = Security(
        uuid: 'sec-sav',
        name: 'ETF',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0)],
      );
      final acc = Account(uuid: 'acc-sav', name: 'Broker Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-sav', name: 'Depot', referenceAccountUuid: acc.uuid);
      for (int m = 1; m <= 12; m++) {
        // External unpaired transferIn of €500/month
        acc.transactions.add(
          AccountTransaction(
            date: DateTime(2025, m, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            type: AccountTransactionType.transferIn,
          ),
        );
        final ptx = PortfolioTransaction(
          date: DateTime(2025, m, 2),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          sharesRaw: PpScale.doubleToShares(5.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
        );
        final atx = AccountTransaction(
          date: DateTime(2025, m, 2),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
        );
        final c = CrossEntryRef(
          type: CrossEntryType.buySell,
          portfolioUuid: port.uuid,
          portfolioTransactionUuid: ptx.uuid,
          accountUuid: acc.uuid,
          accountTransactionUuid: atx.uuid,
        );
        ptx.crossEntry = c;
        atx.crossEntry = c;
        port.transactions.add(ptx);
        acc.transactions.add(atx);
      }

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [sec],
      );
      final asOf = DateTime(2025, 12, 31);
      final estAll = PortfolioAnalyticsEngine.estimateAverageMonthlySavings(client, asOfDate: asOf);
      expect(estAll, closeTo(500.0, 5.0));

      // Standalone cash account scope: buys must NOT cancel deposits!
      final scopedAcc = PortfolioAnalyticsEngine.createFilteredClient(client, accountUuid: acc.uuid);
      final estAcc = PortfolioAnalyticsEngine.estimateAverageMonthlySavings(scopedAcc, asOfDate: asOf);
      expect(estAcc, closeTo(500.0, 5.0));
    });

    test('computeCashFlowRebalance handles negative category values accurately without clamping away deficits', () {
      final clsEq = Classification(id: 'eq', name: 'Equities', weight: 6000);
      final clsMargin = Classification(id: 'mg', name: 'Margin Cash', weight: 4000);
      final root = Classification(id: 'root', name: 'Root', weight: 10000, children: [clsEq, clsMargin]);
      final tax = Taxonomy(id: 't-neg', name: 'Alloc', root: root);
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
              classification: clsEq,
              actualValueBase: 1000.0,
              actualWeightRatio: 1.25,
              targetWeightRatio: 0.60,
              targetValueBase: 480.0,
              rebalanceDeltaBase: -520.0,
              children: const [],
            ),
            ClassificationReportNode(
              classification: clsMargin,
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

      // With €1,000 cash: postTotal = 800 + 1000 = 1800 -> targets 1080 (60%) & 720 (40%).
      // Must allocate €80 to Equities and €920 to Margin Cash (NOT €200 & €800!).
      final plan = PortfolioAnalyticsEngine.computeCashFlowRebalance(report, 1000.0);
      expect(plan.items[0].buyAmountBase, closeTo(80.0, 1e-4));
      expect(plan.items[1].buyAmountBase, closeTo(920.0, 1e-4));
      expect(plan.items[0].postWeightRatio, closeTo(0.60, 1e-4));
      expect(plan.items[1].postWeightRatio, closeTo(0.40, 1e-4));
    });

    test('Performance benchmark: 1,200+ transaction multi-year multi-currency portfolio completes quickly without O(N^2) blowup', () {
      final accEur = Account(uuid: 'bench-eur', name: 'EUR Cash', currencyCode: 'EUR');
      final accPln = Account(uuid: 'bench-pln', name: 'PLN Cash', currencyCode: 'PLN');
      final port = Portfolio(uuid: 'bench-port', name: 'Main Depot', referenceAccountUuid: accEur.uuid);

      final secPln = Security(uuid: 'bench-sec-pln', name: 'Warsaw ETF', currencyCode: 'PLN');
      final secEur = Security(uuid: 'bench-sec-eur', name: 'Euro ETF', currencyCode: 'EUR');

      // 4-hop FX chain: PLN -> CZK -> CHF -> USD -> EUR (forces _triangulateRate!)
      final fxPlnCzk = <DateTime, double>{};
      final fxCzkChf = <DateTime, double>{};
      final fxChfUsd = <DateTime, double>{};
      final fxUsdEur = <DateTime, double>{};

      final startDate = DateTime(2022, 1, 1);
      final endDate = DateTime(2025, 12, 31); // 4 full years = 1,461 days
      int dayIdx = 0;
      for (var d = startDate; !d.isAfter(endDate); d = DateTime(d.year, d.month, d.day + 1)) {
        if (dayIdx % 7 == 0) {
          fxPlnCzk[d] = 5.5 + (dayIdx % 10) * 0.01;
          fxCzkChf[d] = 0.038;
          fxChfUsd[d] = 1.12;
          fxUsdEur[d] = 0.92;
          secPln.upsertPrice(d, 100.0 + (dayIdx % 40));
          secEur.upsertPrice(d, 50.0 + (dayIdx % 20));
        }
        dayIdx++;
      }

      accEur.transactions.add(
        AccountTransaction(
          date: startDate,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      accPln.transactions.add(
        AccountTransaction(
          date: startDate,
          currencyCode: 'PLN',
          amountRaw: PpScale.doubleToAmount(50000.0),
          type: AccountTransactionType.deposit,
        ),
      );

      // Add 1,200+ transactions (600 paired buySell + 600 daily interest transactions)
      for (int i = 0; i < 600; i++) {
        final d = DateTime(startDate.year, startDate.month, startDate.day + i * 2);
        if (d.isAfter(endDate)) break;
        final isPln = i.isEven;
        final acc = isPln ? accPln : accEur;
        final sec = isPln ? secPln : secEur;
        final ptx = PortfolioTransaction(
          date: d,
          currencyCode: acc.currencyCode,
          amountRaw: PpScale.doubleToAmount(100.0),
          sharesRaw: PpScale.doubleToShares(1.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
        );
        final atx = AccountTransaction(
          date: d,
          currencyCode: acc.currencyCode,
          amountRaw: PpScale.doubleToAmount(100.0),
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

        accEur.transactions.add(
          AccountTransaction(
            date: d,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1.0),
            type: AccountTransactionType.interest,
          ),
        );
      }

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [accEur, accPln],
        portfolios: [port],
        securities: [secPln, secEur],
        exchangeRates: {
          'PLN/CZK': fxPlnCzk,
          'CZK/CHF': fxCzkChf,
          'CHF/USD': fxChfUsd,
          'USD/EUR': fxUsdEur,
        },
      );

      final sw = Stopwatch()..start();
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: endDate);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: startDate,
        endDate: endDate,
      );
      final forecast = PortfolioAnalyticsEngine.computeDividendForecast(
        client,
        asOfDate: endDate,
        statement: stmt,
      );
      final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(client);
      sw.stop();

      expect(unified.length, greaterThanOrEqualTo(1200));
      expect(stmt.totalWealthBase, closeTo(perf.endWealth, 1e-2));
      expect(forecast.totalNext12Months, greaterThan(0.0));
      // Must finish well under 3 seconds (no O(N^2) blowup!)
      expect(
        sw.elapsedMilliseconds,
        lessThan(3000),
        reason: 'Full 4-year 1,200+ tx multi-hop FX analytics took ${sw.elapsedMilliseconds}ms',
      );
    });

    test('Adversarial edge cases: Day-1 -10% chart IRR, margin wipeout with prior withdrawal, short-cover-buy-transfer FIFO, all-negative rebalance, monthly dividend ex-date, and quoted FX fallback hygiene', () {
      // 1. Day-1 -10% loss must plot ~-10% on chart IRR (NOT float64-cancelled -100%!)
      final secLoss = Security(
        uuid: 'sec-day1-loss10',
        name: 'Volatile',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 2), price: 90.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 30), price: 95.0),
        ],
      );
      final perfLoss = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(
          baseCurrency: 'EUR',
          securities: [secLoss],
          portfolios: [
            Portfolio(
              uuid: 'p-loss',
              name: 'Depot',
              transactions: [
                PortfolioTransaction(
                  date: DateTime(2026, 6, 1),
                  currencyCode: 'EUR',
                  amountRaw: PpScale.doubleToAmount(1000.0),
                  sharesRaw: PpScale.doubleToShares(10.0),
                  type: PortfolioTransactionType.deliveryInbound,
                  securityUuid: secLoss.uuid,
                ),
              ],
            ),
          ],
        ),
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 30),
      );
      expect(perfLoss.series[1].cumulativeIrr, closeTo(-0.10, 0.005));

      // 2. Margin wipeout to negative endWealth (-200) after prior partial withdrawal (+100) -> -100% IRR (NOT 0%!)
      final accWipe = Account(
        uuid: 'acc-neg-wipe',
        name: 'Margin',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2026, 2, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.removal,
          ),
          AccountTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1100.0),
            type: AccountTransactionType.interestCharge,
          ),
        ],
      );
      final perfNegWipe = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', accounts: [accWipe]),
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 3, 1),
      );
      expect(perfNegWipe.endWealth, closeTo(-200.0, 1e-4));
      expect(perfNegWipe.irr, closeTo(-1.0, 1e-6));

      // 3. EnvelopeFilter short -> cover -> buy -> transfer preserves exact FIFO cost basis (2000, NOT 900!)
      final secSc = Security(
        uuid: 'sec-short-cover-tr',
        name: 'ShortCover',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 210.0)],
      );
      final p1Sc = Portfolio(uuid: 'p1-sc', name: 'P1');
      final p2Sc = Portfolio(uuid: 'p2-sc', name: 'P2');
      final tOutSc = PortfolioTransaction(
        uuid: 'tout-sc',
        date: DateTime(2026, 1, 4),
        currencyCode: 'EUR',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: secSc.uuid,
      );
      final tInSc = PortfolioTransaction(
        uuid: 'tin-sc',
        date: DateTime(2026, 1, 4),
        currencyCode: 'EUR',
        amountRaw: 0,
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.transferIn,
        securityUuid: secSc.uuid,
      );
      final scCross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: p1Sc.uuid,
        portfolioFromTxUuid: tOutSc.uuid,
        portfolioToUuid: p2Sc.uuid,
        portfolioToTxUuid: tInSc.uuid,
      );
      tOutSc.crossEntry = scCross;
      tInSc.crossEntry = scCross;
      p1Sc.transactions.addAll([
        PortfolioTransaction(
          date: DateTime(2026, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: secSc.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2026, 1, 2),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(900.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secSc.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2026, 1, 3),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(2000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secSc.uuid,
        ),
        tOutSc,
      ]);
      p2Sc.transactions.add(tInSc);
      final scClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secSc],
        portfolios: [p1Sc, p2Sc],
      );
      final scP2Stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioAnalyticsEngine.createFilteredClient(scClient, portfolioUuid: p2Sc.uuid),
        asOfDate: DateTime(2026, 1, 10),
      );
      expect(scP2Stmt.totalCostBasisBase, closeTo(2000.0, 1e-4));

      // 4. computeCashFlowRebalance with all-negative categories allocates proportionally to target weights (no inversion!)
      final clsA = Classification(id: 'a', name: 'A 80%', weight: 8000);
      final clsB = Classification(id: 'b', name: 'B 20%', weight: 2000);
      final rootNeg = Classification(id: 'r', name: 'Root', weight: 10000, children: [clsA, clsB]);
      final negReport = TaxonomyReport(
        taxonomy: Taxonomy(id: 't-all-neg', name: 'AllNeg', root: rootNeg),
        totalAssignedBase: -2000.0,
        unassignedBase: 0.0,
        totalPortfolioBase: -2000.0,
        root: ClassificationReportNode(
          classification: rootNeg,
          actualValueBase: -2000.0,
          actualWeightRatio: 1.0,
          targetWeightRatio: 1.0,
          targetValueBase: -2000.0,
          rebalanceDeltaBase: 0.0,
          children: [
            ClassificationReportNode(
              classification: clsA,
              actualValueBase: -1000.0,
              actualWeightRatio: 0.5,
              targetWeightRatio: 0.80,
              targetValueBase: -1600.0,
              rebalanceDeltaBase: -600.0,
              children: const [],
            ),
            ClassificationReportNode(
              classification: clsB,
              actualValueBase: -1000.0,
              actualWeightRatio: 0.5,
              targetWeightRatio: 0.20,
              targetValueBase: -400.0,
              rebalanceDeltaBase: 600.0,
              children: const [],
            ),
          ],
        ),
      );
      final negPlan = PortfolioAnalyticsEngine.computeCashFlowRebalance(negReport, 500.0);
      expect(negPlan.items[0].buyAmountBase, closeTo(400.0, 1e-4));
      expect(negPlan.items[1].buyAmountBase, closeTo(100.0, 1e-4));

      // 5. Quoted foreign security bought in base currency does NOT pollute fallbackFxCurrencies with baseCurrency
      final quotedUsd = Security(
        uuid: 'sec-quoted-usd',
        name: 'US ETF',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 110.0),
        ],
      );
      final quotedClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [quotedUsd],
        portfolios: [
          Portfolio(
            uuid: 'p-q',
            name: 'Depot',
            transactions: [
              PortfolioTransaction(
                date: DateTime(2026, 1, 1),
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(900.0),
                sharesRaw: PpScale.doubleToShares(10.0),
                type: PortfolioTransactionType.deliveryInbound,
                securityUuid: quotedUsd.uuid,
              ),
            ],
          ),
        ],
        exchangeRates: {
          'USD/EUR': {DateTime(2026, 1, 2): 0.90},
        },
      );
      final qStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        quotedClient,
        asOfDate: DateTime(2026, 6, 1),
      );
      expect(qStmt.usedStaticFxFallback, isFalse);
      expect(qStmt.fallbackFxCurrencies, isEmpty);

      // 6. Monthly dividend payer bought between ex-date & pay-date scales cleanly (not blocked by sibling window!)
      final reit = Security(
        uuid: 'sec-monthly-reit',
        name: 'Monthly REIT',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 3, 20), price: 50.0)],
      );
      final reitPort = Portfolio(
        uuid: 'p-reit',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: reit.uuid,
          ),
          // Buy 90 more shares between Mar 1 ex-date and Mar 15 pay-date
          PortfolioTransaction(
            date: DateTime(2026, 3, 5),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(4500.0),
            sharesRaw: PpScale.doubleToShares(90.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: reit.uuid,
          ),
        ],
      );
      final reitAcc = Account(
        uuid: 'acc-reit',
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 2, 15),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(2.50),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: AccountTransactionType.dividends,
            securityUuid: reit.uuid,
          ),
          AccountTransaction(
            date: DateTime(2026, 3, 15),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(2.50),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: AccountTransactionType.dividends,
            securityUuid: reit.uuid,
          ),
        ],
      );
      final reitForecast = PortfolioAnalyticsEngine.computeDividendForecast(
        PortfolioClient(baseCurrency: 'EUR', securities: [reit], portfolios: [reitPort], accounts: [reitAcc]),
        asOfDate: DateTime(2026, 3, 20),
      );
      // Both Feb 15 and Mar 15 ($2.50 on 10 sh) scale 10x onto 100 current shares = €25 + €25 = €50!
      expect(reitForecast.totalNext12Months, closeTo(50.0, 1e-4));
    });
  });
}
