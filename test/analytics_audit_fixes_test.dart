import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('C. Financial & Analytics Engine Audit Fixes', () {
    test('1. Envelope filter preserves dividends on shared and multi-currency accounts', () {
      final sharedEurAcc = Account(name: 'Shared EUR Cash', currencyCode: 'EUR');
      final secondaryUsdAcc = Account(name: 'Secondary USD Cash', currencyCode: 'USD');

      final secEur = Security(
        name: 'Euro Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 100.0),
        ],
      );
      final secUsd = Security(
        name: 'US Stock',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 100.0),
        ],
      );

      // Two portfolios sharing the same reference account (refCount == 2)
      final portA = Portfolio(name: 'Port A', referenceAccountUuid: sharedEurAcc.uuid);
      final portB = Portfolio(name: 'Port B', referenceAccountUuid: sharedEurAcc.uuid);

      // Port A holds 10 shares of secEur (1000 EUR) and 10 shares of secUsd (1000 USD -> 1000 EUR at 1:1)
      portA.transactions.addAll([
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.buy,
          securityUuid: secEur.uuid,
          crossEntry: CrossEntryRef(
            type: CrossEntryType.buySell,
            portfolioUuid: portA.uuid,
            accountUuid: sharedEurAcc.uuid,
          ),
        ),
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.buy,
          securityUuid: secUsd.uuid,
          crossEntry: CrossEntryRef(
            type: CrossEntryType.buySell,
            portfolioUuid: portA.uuid,
            accountUuid: secondaryUsdAcc.uuid,
          ),
        ),
      ]);

      // Port B also holds 10 shares of secEur (so secEur is split 50/50 between Port A and Port B)
      portB.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.buy,
          securityUuid: secEur.uuid,
          crossEntry: CrossEntryRef(
            type: CrossEntryType.buySell,
            portfolioUuid: portB.uuid,
            accountUuid: sharedEurAcc.uuid,
          ),
        ),
      );

      // Shared account has unrelated cash deposit + 100 EUR dividend on secEur (50 EUR belongs to Port A)
      sharedEurAcc.transactions.addAll([
        AccountTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(50000.0),
          type: AccountTransactionType.deposit,
        ),
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.dividends,
          securityUuid: secEur.uuid,
        ),
      ]);

      // Secondary USD account receives 50 USD dividend on secUsd (100% belongs to Port A)
      secondaryUsdAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 9, 15),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(50.0),
          type: AccountTransactionType.dividends,
          securityUuid: secUsd.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secEur, secUsd],
        accounts: [sharedEurAcc, secondaryUsdAcc],
        portfolios: [portA, portB],
        exchangeRates: {
          'EUR/USD': {DateTime(2025, 1, 1): 1.0},
        },
      );

      final scopedA = PortfolioAnalyticsEngine.createFilteredClient(
        client,
        portfolioUuid: portA.uuid,
      );
      final stmtA = PortfolioAnalyticsEngine.computeStatementOfAssets(
        scopedA,
        asOfDate: DateTime(2025, 12, 31),
      );
      final perfA = PortfolioAnalyticsEngine.computePerformance(
        scopedA,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 12, 31),
      );
      final divA = PortfolioAnalyticsEngine.computeDividends(
        scopedA,
        asOfDate: DateTime(2025, 12, 31),
        statement: stmtA,
      );
      final forecastA = PortfolioAnalyticsEngine.computeDividendForecast(
        scopedA,
        asOfDate: DateTime(2025, 12, 31),
        statement: stmtA,
      );
      final unifiedA = PortfolioAnalyticsEngine.buildUnifiedTransactions(scopedA);

      // External cash balances must NOT leak into Port A
      expect(stmtA.totalCashBase, closeTo(0.0, 1e-6));
      expect(stmtA.cashAccounts, isEmpty);
      expect(stmtA.totalSecuritiesBase, closeTo(2000.0, 1e-2));

      // Port A receives 50 EUR (pro-rata from shared account) + 50 EUR (USD secondary account) = 100 EUR
      expect(stmtA.totalDividendsBase, closeTo(100.0, 1e-2));
      expect(perfA.dividendsInPeriod, closeTo(100.0, 1e-2));
      expect(perfA.absoluteGain, closeTo(100.0, 1e-2));
      expect(perfA.ttwror, greaterThan(0.049));
      expect(perfA.irr, greaterThan(0.049));
      expect(divA.trailing12Months, closeTo(100.0, 1e-2));
      expect(forecastA.totalNext12Months, closeTo(100.0, 1e-2));

      // Synthetic sweep removals must NOT pollute UnifiedTransactions
      expect(
        unifiedA.where((t) => t.typeLabelKey == 'REMOVAL'),
        isEmpty,
      );
    });

    test('1b. Envelope filter does NOT steal dividends from another portfolio\'s exclusive reference account', () {
      final accA = Account(name: 'Acc A', currencyCode: 'EUR');
      final accB = Account(name: 'Acc B', currencyCode: 'EUR');
      final unrefUsdAcc = Account(name: 'Unreferenced USD', currencyCode: 'USD');

      final secAapl = Security(
        name: 'Apple',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 100.0),
        ],
      );

      // Two portfolios, each with its own EXCLUSIVE reference account (refCount == 1)
      final portA = Portfolio(name: 'Portfolio A', referenceAccountUuid: accA.uuid);
      final portB = Portfolio(name: 'Portfolio B', referenceAccountUuid: accB.uuid);

      // Both hold 10 shares of AAPL
      portA.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secAapl.uuid,
        ),
      );
      portB.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secAapl.uuid,
        ),
      );

      // Acc A receives €10 dividend; Acc B receives €10 dividend
      accA.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10.0),
          type: AccountTransactionType.dividends,
          securityUuid: secAapl.uuid,
        ),
      );
      accB.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10.0),
          type: AccountTransactionType.dividends,
          securityUuid: secAapl.uuid,
        ),
      );

      // Unreferenced secondary account (refCount == 0) receives $4 dividend -> split 50/50 ($2 each)
      unrefUsdAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 9, 15),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(4.0),
          type: AccountTransactionType.dividends,
          securityUuid: secAapl.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secAapl],
        accounts: [accA, accB, unrefUsdAcc],
        portfolios: [portA, portB],
        exchangeRates: {
          'EUR/USD': {DateTime(2025, 1, 1): 1.0},
        },
      );

      final scopedA = PortfolioAnalyticsEngine.createFilteredClient(
        client,
        portfolioUuid: portA.uuid,
      );
      final scopedB = PortfolioAnalyticsEngine.createFilteredClient(
        client,
        portfolioUuid: portB.uuid,
      );

      final stmtA = PortfolioAnalyticsEngine.computeStatementOfAssets(
        scopedA,
        asOfDate: DateTime(2025, 12, 31),
      );
      final perfA = PortfolioAnalyticsEngine.computePerformance(
        scopedA,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 12, 31),
      );
      final divA = PortfolioAnalyticsEngine.computeDividends(
        scopedA,
        asOfDate: DateTime(2025, 12, 31),
        statement: stmtA,
      );
      final stmtB = PortfolioAnalyticsEngine.computeStatementOfAssets(
        scopedB,
        asOfDate: DateTime(2025, 12, 31),
      );
      final perfB = PortfolioAnalyticsEngine.computePerformance(
        scopedB,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 12, 31),
      );

      // Each portfolio must get €10 (its own exclusive Acc) + €2 (50% of unreferenced USD Acc) = €12,
      // NEVER €17 (stealing €5 from the other portfolio's exclusive reference account)!
      expect(stmtA.totalDividendsBase, closeTo(12.0, 1e-2));
      expect(perfA.dividendsInPeriod, closeTo(12.0, 1e-2));
      expect(divA.trailing12Months, closeTo(12.0, 1e-2));
      expect(stmtB.totalDividendsBase, closeTo(12.0, 1e-2));
      expect(perfB.dividendsInPeriod, closeTo(12.0, 1e-2));
    });

    test('2. XIRR solver handles extreme short-period returns without collapsing to 0%', () {
      // +3% over 4 days => annualized ~ +1384% (> 10.0)
      final secUp = Security(
        name: 'Fast Up',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 5), price: 103.0),
        ],
      );
      final portUp = Portfolio(
        name: 'Up',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secUp.uuid,
          ),
        ],
      );
      final perfUp = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [secUp], portfolios: [portUp]),
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 1, 5),
      );
      final expectedUp = pow(1.03, 365.25 / 4.0) - 1.0;
      expect(perfUp.irr, closeTo(expectedUp, expectedUp * 0.01));

      // -4% over 4 days => annualized ~ -97.6% (< -0.95)
      final secDown = Security(
        name: 'Fast Down',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 5), price: 96.0),
        ],
      );
      final portDown = Portfolio(
        name: 'Down',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secDown.uuid,
          ),
        ],
      );
      final perfDown = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [secDown], portfolios: [portDown]),
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 1, 5),
      );
      final expectedDown = pow(0.96, 365.25 / 4.0) - 1.0;
      expect(perfDown.irr, closeTo(expectedDown, 0.01));
    });

    test('3. Sharpe and Sortino are positive for +1% gain over 15 days (< 30 days)', () {
      // 15 calendar days (Mon 2026-06-01 to Mon 2026-06-15) with small jitter ending at +1%
      final prices = <SecurityPrice>[
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.00),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 2), price: 100.20),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 3), price: 100.10),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 4), price: 100.35),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 5), price: 100.30),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 8), price: 100.55),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 9), price: 100.45),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 10), price: 100.70),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 11), price: 100.65),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 12), price: 100.85),
        SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 101.00),
      ];
      final sec = Security(name: 'Short ETF', currencyCode: 'EUR', prices: prices);
      final port = Portfolio(
        name: 'PEA',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final perf = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]),
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 15),
        riskFreeRate: 0.03,
      );

      expect(perf.ttwror, closeTo(0.01, 1e-4));
      expect(perf.sharpeRatio, greaterThan(0.0));
      expect(perf.sortinoRatio, greaterThan(0.0));
    });

    test('4. 5-day equity week uses 252 trading periods/year (not 365.25 crypto inflation)', () {
      // Mon 2026-06-01 to Fri 2026-06-05 (5 weekdays, 0 weekend days)
      final sec = Security(
        name: 'Equity',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 2), price: 101.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 3), price: 99.5),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 4), price: 101.5),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 5), price: 100.5),
        ],
      );
      final port = Portfolio(
        name: 'PEA',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final perf = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]),
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 5),
      );

      // Daily returns: 0.0, +0.01, (99.5/101 - 1), (101.5/99.5 - 1), (100.5/101.5 - 1)
      final rets = [0.0, 101.0 / 100.0 - 1, 99.5 / 101.0 - 1, 101.5 / 99.5 - 1, 100.5 / 101.5 - 1];
      final mean = rets.reduce((a, b) => a + b) / rets.length;
      final variance = rets.map((r) => (r - mean) * (r - mean)).reduce((a, b) => a + b) / (rets.length - 1);
      final expectedVol252 = sqrt(variance) * sqrt(252.0);
      expect(perf.volatilityAnnualized, closeTo(expectedVol252, 1e-4));
    });

    test('5. TTM excludes J-1yr (no 366-day double-count), deducts interestCharge, and fixes YoC', () {
      final asOf = DateTime(2026, 6, 15);
      final heldSec = Security(name: 'Held Co', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2025, 1, 1), 100.0)
        ..upsertPrice(asOf, 100.0);
      final soldSec = Security(name: 'Sold Co', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2025, 1, 1), 100.0)
        ..upsertPrice(asOf, 100.0);

      final port = Portfolio(
        name: 'CTO',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: heldSec.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: soldSec.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryOutbound,
            securityUuid: soldSec.uuid,
          ),
        ],
      );

      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          // Annual dividend paid on exact J-1yr (2025-06-15) -> MUST be excluded from TTM!
          AccountTransaction(
            date: DateTime(2025, 6, 15),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(40.0),
            type: AccountTransactionType.dividends,
            securityUuid: heldSec.uuid,
          ),
          // Annual dividend paid on J (2026-06-15) -> included in TTM!
          AccountTransaction(
            date: DateTime(2026, 6, 15),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(40.0),
            type: AccountTransactionType.dividends,
            securityUuid: heldSec.uuid,
          ),
          // Dividend from already-sold security -> included in TTM total, excluded from YoC!
          AccountTransaction(
            date: DateTime(2025, 12, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(200.0),
            type: AccountTransactionType.dividends,
            securityUuid: soldSec.uuid,
          ),
          // Cash interest + interestCharge -> net 70 EUR in TTM total, excluded from YoC!
          AccountTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.interest,
          ),
          AccountTransaction(
            date: DateTime(2026, 4, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(30.0),
            type: AccountTransactionType.interestCharge,
          ),
        ],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [heldSec, soldSec],
        accounts: [acc],
        portfolios: [port],
      );

      final div = PortfolioAnalyticsEngine.computeDividends(client, asOfDate: asOf);
      // TTM = 40 (heldSec on 2026-06-15) + 200 (soldSec) + 100 (interest) - 30 (interestCharge) = 310
      expect(div.trailing12Months, closeTo(310.0, 1e-2));
      // YoC = 40 / 1000 = 4% (NOT 310 / 1000 = 31%!)
      expect(div.yieldOnCost, closeTo(0.04, 1e-4));

      final forecast = PortfolioAnalyticsEngine.computeDividendForecast(client, asOfDate: asOf);
      // Forecast = 40 (heldSec, NOT 80!) + 100 (interest) - 30 (interestCharge) = 110 (soldSec excluded)
      expect(forecast.totalNext12Months, closeTo(110.0, 1e-2));
      expect(forecast.yieldOnCostBySecurityUuid[heldSec.uuid], closeTo(0.04, 1e-4));
      expect(forecast.yieldOnCostBySecurityUuid.containsKey(soldSec.uuid), isFalse);
    });

    test('6. StatementOfAssets honors GROSS_VALUE FX, tracks fallback FX, and attaches dividend taxes/fees', () {
      final sec = Security(name: 'US Corp', currencyCode: 'USD')
        ..upsertPrice(DateTime(2026, 1, 1), 100.0);
      final port = Portfolio(
        name: 'CTO',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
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
                forexAmountRaw: PpScale.doubleToAmount(800.0),
              ),
            ],
          ),
        ],
      );
      // Dividend with explicit broker GROSS_VALUE (100 USD = 85 EUR) + 15 USD tax + 5 USD fee
      final accUsd = Account(
        name: 'USD Cash',
        currencyCode: 'USD',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'USD',
            amountRaw: PpScale.doubleToAmount(80.0),
            type: AccountTransactionType.dividends,
            securityUuid: sec.uuid,
            units: [
              TransactionUnit(
                type: TransactionUnitType.grossValue,
                currencyCode: 'USD',
                amountRaw: PpScale.doubleToAmount(100.0),
                forexCurrencyCode: 'EUR',
                forexAmountRaw: PpScale.doubleToAmount(85.0),
              ),
              TransactionUnit(
                type: TransactionUnitType.tax,
                currencyCode: 'USD',
                amountRaw: PpScale.doubleToAmount(15.0),
              ),
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'USD',
                amountRaw: PpScale.doubleToAmount(5.0),
              ),
            ],
          ),
        ],
      );
      // Separate GBP interest with NO exchange rate series -> must trigger usedStaticFxFallback
      final accGbp = Account(
        name: 'GBP Cash',
        currencyCode: 'GBP',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 4, 1),
            currencyCode: 'GBP',
            amountRaw: PpScale.doubleToAmount(10.0),
            type: AccountTransactionType.interest,
          ),
        ],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [accUsd, accGbp],
        portfolios: [port],
        exchangeRates: {
          'EUR/USD': {DateTime(2026, 1, 1): 1.0},
        },
      );

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2026, 6, 1),
      );
      final pos = stmt.positions.first;
      // 80 USD * (85/100) = 68 EUR (honoring GROSS_VALUE, NOT 80 EUR from 1.0 series)
      expect(pos.dividendsBase, closeTo(68.0, 1e-2));
      expect(stmt.totalDividendsBase, closeTo(68.0, 1e-2));
      // 15 USD * 0.85 = 12.75 EUR tax, 5 USD * 0.85 = 4.25 EUR fee attached to security
      expect(pos.taxesBase, closeTo(12.75, 1e-2));
      expect(pos.feesBase, closeTo(4.25, 1e-2));
      expect(stmt.usedStaticFxFallback, isTrue);
      expect(stmt.fallbackFxCurrencies, contains('GBP'));
    });

    test('7. Nested taxonomy (depth 2) expresses actualWeightRatio and targetWeightRatio on same basis', () {
      final secUs = Security(name: 'US', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 1, 1), 100.0);
      final secEu = Security(name: 'EU', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 1, 1), 100.0);
      final secBond = Security(name: 'Bond', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 1, 1), 100.0);

      final port = Portfolio(
        name: 'Portfolio',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(3000.0),
            sharesRaw: PpScale.doubleToShares(30.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secUs.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(3000.0),
            sharesRaw: PpScale.doubleToShares(30.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secEu.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(4000.0),
            sharesRaw: PpScale.doubleToShares(40.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secBond.uuid,
          ),
        ],
      );

      // Root (100%) -> Equities (60%) -> US (50% of Equities = 30% total) & EU (50% of Equities = 30% total)
      //             -> Bonds (40%)
      final nodeUs = Classification(
        name: 'US',
        weight: 5000,
        assignments: [ClassificationAssignment(vehicleType: InvestmentVehicleType.security, vehicleUuid: secUs.uuid)],
      );
      final nodeEu = Classification(
        name: 'EU',
        weight: 5000,
        assignments: [ClassificationAssignment(vehicleType: InvestmentVehicleType.security, vehicleUuid: secEu.uuid)],
      );
      final nodeEq = Classification(name: 'Equities', weight: 6000, children: [nodeUs, nodeEu]);
      final nodeBonds = Classification(
        name: 'Bonds',
        weight: 4000,
        assignments: [ClassificationAssignment(vehicleType: InvestmentVehicleType.security, vehicleUuid: secBond.uuid)],
      );
      final tax = Taxonomy(
        name: 'Nested',
        root: Classification(name: 'Root', weight: 10000, children: [nodeEq, nodeBonds]),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secUs, secEu, secBond],
        portfolios: [port],
        taxonomies: [tax],
      );
      final report = PortfolioAnalyticsEngine.computeTaxonomyReport(client, tax);
      final eqReport = report.root.children.firstWhere((c) => c.classification.name == 'Equities');
      final usReport = eqReport.children.firstWhere((c) => c.classification.name == 'US');

      expect(eqReport.actualWeightRatio, closeTo(0.60, 1e-4));
      expect(eqReport.targetWeightRatio, closeTo(0.60, 1e-4));
      expect(usReport.actualWeightRatio, closeTo(0.30, 1e-4));
      expect(usReport.targetWeightRatio, closeTo(0.30, 1e-4));
      expect(usReport.rebalanceDeltaBase, closeTo(0.0, 1e-2));
    });

    test('8. 24h change uses consistent base-currency sign and zeros out stale quotes (> 7 days)', () {
      // Fresh USD stock: +0.5% in USD, but USD/EUR falls -2% -> net EUR value DROPS
      final freshUsd = Security(
        name: 'Fresh US',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 14), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 100.5),
        ],
      );
      // Stale EUR stock: last quote is 6 months old
      final staleEur = Security(
        name: 'Stale EU',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 14), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 15), price: 120.0),
        ],
      );

      final port = Portfolio(
        name: 'CTO',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'USD',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: freshUsd.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: staleEur.uuid,
          ),
        ],
      );

      // EUR/USD moves from 1.00 to 1.02 (USD weakens ~2% vs EUR)
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [freshUsd, staleEur],
        portfolios: [port],
        exchangeRates: {
          'EUR/USD': {
            DateTime(2026, 6, 14): 1.00,
            DateTime(2026, 6, 15): 1.02,
          },
        },
      );

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2026, 6, 15),
      );
      final posFresh = stmt.positions.firstWhere((p) => p.security.uuid == freshUsd.uuid);
      final posStale = stmt.positions.firstWhere((p) => p.security.uuid == staleEur.uuid);

      // Both dailyChangeBase and dailyChangeRatio must be negative and consistent!
      expect(posFresh.dailyChangeBase, lessThan(0.0));
      expect(posFresh.dailyChangeRatio, lessThan(0.0));
      final prevValBase = posFresh.marketValueBase - posFresh.dailyChangeBase;
      expect(posFresh.dailyChangeRatio, closeTo(posFresh.dailyChangeBase / prevValBase, 1e-6));

      // Stale 6-month-old quote must NOT show +20% as today's 24h change
      expect(posStale.dailyChangeBase, closeTo(0.0, 1e-9));
      expect(posStale.dailyChangeRatio, closeTo(0.0, 1e-9));
    });

    test('9. Dividend providers never combine new filteredClient with stale statement during Isolate run', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_div_sync_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final now = DateTime.now();
      final recentPriceDate = DateTime(now.year, now.month, now.day);
      final recentDivDate = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 30));
      final buyDate = DateTime(now.year - 1, now.month, now.day);

      final secA = Security(name: 'A', currencyCode: 'EUR')
        ..upsertPrice(buyDate, 100.0)
        ..upsertPrice(recentPriceDate, 100.0);
      final secB = Security(name: 'B', currencyCode: 'EUR')
        ..upsertPrice(buyDate, 100.0)
        ..upsertPrice(recentPriceDate, 100.0);
      final accA = Account(
        name: 'Cash A',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: recentDivDate,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(50.0),
            type: AccountTransactionType.dividends,
            securityUuid: secA.uuid,
          ),
        ],
      );
      final accB = Account(
        name: 'Cash B',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: recentDivDate,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(200.0),
            type: AccountTransactionType.dividends,
            securityUuid: secB.uuid,
          ),
        ],
      );
      final portA = Portfolio(
        name: 'Port A',
        referenceAccountUuid: accA.uuid,
        transactions: [
          PortfolioTransaction(
            date: buyDate,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secA.uuid,
          ),
        ],
      );
      final portB = Portfolio(
        name: 'Port B',
        referenceAccountUuid: accB.uuid,
        transactions: [
          PortfolioTransaction(
            date: buyDate,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(2000.0),
            sharesRaw: PpScale.doubleToShares(20.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secB.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secA, secB],
        accounts: [accA, accB],
        portfolios: [portA, portB],
      );

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
      final (entry, _) = await repo.importBytes(displayName: 'Sync Test', bytes: bytes);

      final container = ProviderContainer(
        overrides: [
          storageRepositoryProvider.overrideWithValue(repo),
          useIsolateAnalyticsProvider.overrideWithValue(true),
          portfolioProvider.overrideWith((ref) {
            return PortfolioController(
              repo,
              LiveQuoteService(),
              GoogleDriveSyncService(),
              autoInit: false,
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final sub1 = container.listen(analyticsBundleProvider, (_, _) {});
      final sub2 = container.listen(dividendAnalyticsProvider, (_, _) {});
      final sub3 = container.listen(dividendForecastProvider, (_, _) {});
      addTearDown(sub1.close);
      addTearDown(sub2.close);
      addTearDown(sub3.close);

      final ctrl = container.read(portfolioProvider.notifier);
      await ctrl.switchPortfolio(entry);

      for (int i = 0; i < 60 && container.read(isComputingAnalyticsProvider); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final initialDiv = container.read(dividendAnalyticsProvider);
      expect(initialDiv, isNotNull);
      expect(initialDiv!.totalAllTime, closeTo(250.0, 1e-2));

      // Switch envelope to Port A: while Isolate is running, statementKey != expectedKey => null (no stale mix!)
      ctrl.setScopeFilter(portfolioUuid: portA.uuid);
      if (container.read(isComputingAnalyticsProvider)) {
        expect(container.read(dividendAnalyticsProvider), isNull);
        expect(container.read(dividendForecastProvider), isNull);
      }

      for (int i = 0; i < 60 && container.read(isComputingAnalyticsProvider); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final scopedDiv = container.read(dividendAnalyticsProvider);
      expect(scopedDiv, isNotNull);
      expect(scopedDiv!.totalAllTime, closeTo(50.0, 1e-2));
      expect(scopedDiv.yieldOnCost, closeTo(0.05, 1e-4));
    });
  });
}
