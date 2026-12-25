import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';

void main() {
  group('1. Envelope Filter, FIFO Transfers, Synthetic Sweeps & Negative Wealth', () {
    test('Single-portfolio filter preserves FIFO cost basis, books zero fake realized gain, and handles amountRaw == 0 transfers', () {
      final sec = Security(
        name: 'MSCI World',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 50.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 1), price: 110.0),
        ],
      );

      final pOld = Portfolio(uuid: 'port-old', name: 'Old Broker');
      final pNew = Portfolio(uuid: 'port-new', name: 'New Broker');

      // Buy 10 shares @ 50 EUR = 500 EUR in Old Broker on Jan 1
      pOld.transactions.add(
        PortfolioTransaction(
          uuid: 'tx-buy-1',
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      );

      // Internal depot transfer of 10 shares on Jun 1 (price = 100 EUR -> market value 1000 EUR)
      // with amountRaw == 0 (common in Portfolio Performance exports!)
      final cross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: pOld.uuid,
        portfolioFromTxUuid: 'tx-tout',
        portfolioToUuid: pNew.uuid,
        portfolioToTxUuid: 'tx-tin',
      );
      pOld.transactions.add(
        PortfolioTransaction(
          uuid: 'tx-tout',
          date: DateTime(2025, 6, 1),
          currencyCode: 'EUR',
          amountRaw: 0,
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.transferOut,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );
      pNew.transactions.add(
        PortfolioTransaction(
          uuid: 'tx-tin',
          date: DateTime(2025, 6, 1),
          currencyCode: 'EUR',
          amountRaw: 0,
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.transferIn,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [pOld, pNew],
      );

      // Old Broker filtered view: 0 shares left, ZERO fake realized capital gain, +100% TTWROR
      final oldScoped = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: pOld.uuid);
      final oldStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(oldScoped, asOfDate: DateTime(2025, 12, 1));
      final oldPerf = PortfolioAnalyticsEngine.computePerformance(
        oldScoped,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 12, 1),
      );
      expect(oldStmt.positions, isEmpty);
      expect(oldStmt.totalRealizedGainBase, closeTo(0.0, 1e-6));
      expect(oldPerf.ttwror, closeTo(1.0, 1e-4)); // 50 -> 100 = +100%, no crash on transferOut

      // New Broker filtered view: 10 shares, preserved 500 EUR FIFO cost basis, ZERO fake realized gain,
      // and exact +10% TTWROR (100 -> 110) despite amountRaw == 0!
      final newScoped = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: pNew.uuid);
      final newStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(newScoped, asOfDate: DateTime(2025, 12, 1));
      final newPerf = PortfolioAnalyticsEngine.computePerformance(
        newScoped,
        startDate: DateTime(2025, 6, 1),
        endDate: DateTime(2025, 12, 1),
      );
      expect(newStmt.positions, hasLength(1));
      expect(newStmt.positions.single.shares, closeTo(10.0, 1e-6));
      expect(newStmt.positions.single.fifoCostBasisBase, closeTo(500.0, 1e-2));
      expect(newStmt.positions.single.unrealizedGainBase, closeTo(600.0, 1e-2));
      expect(newStmt.totalRealizedGainBase, closeTo(0.0, 1e-6));
      expect(newPerf.ttwror, closeTo(0.10, 1e-4));

      // Now sell 4 shares in New Broker @ 110 EUR (440 EUR) -> true realized gain against original 50 EUR cost = +240 EUR
      pNew.transactions.add(
        PortfolioTransaction(
          uuid: 'tx-sell-after-transfer',
          date: DateTime(2025, 12, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(440.0),
          sharesRaw: PpScale.doubleToShares(4.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: sec.uuid,
        ),
      );
      final newScopedAfterSell = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: pNew.uuid);
      final newStmtAfterSell = PortfolioAnalyticsEngine.computeStatementOfAssets(
        newScopedAfterSell,
        asOfDate: DateTime(2025, 12, 1),
      );
      expect(newStmtAfterSell.positions.single.shares, closeTo(6.0, 1e-6));
      expect(newStmtAfterSell.positions.single.fifoCostBasisBase, closeTo(300.0, 1e-2));
      expect(newStmtAfterSell.totalRealizedGainBase, closeTo(240.0, 1e-2));
    });

    test('Excluded-account security tax synthetic deposit yields exact -10.00% TTWROR (not -9.09%)', () {
      final sharedAcc = Account(name: 'Shared Cash', currencyCode: 'EUR');
      final sec = Security(
        name: 'Taxed ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 6, 15), price: 100.0),
        ],
      );
      final portA = Portfolio(name: 'Port A', referenceAccountUuid: sharedAcc.uuid);
      final portB = Portfolio(name: 'Port B', referenceAccountUuid: sharedAcc.uuid);

      portA.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: CrossEntryRef(
            type: CrossEntryType.buySell,
            portfolioUuid: portA.uuid,
            accountUuid: sharedAcc.uuid,
          ),
        ),
      );

      // 100 EUR security tax paid from shared (excluded) account on Jun 15
      sharedAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.taxes,
          securityUuid: sec.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [sharedAcc],
        portfolios: [portA, portB],
      );

      final scopedA = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: portA.uuid);
      final perfA = PortfolioAnalyticsEngine.computePerformance(
        scopedA,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 6, 15),
      );

      // (1000 - 100) / 1000 - 1 = -10.00%, NOT 1000/(1000+100) - 1 = -9.09%!
      expect(perfA.ttwror, closeTo(-0.10, 1e-6));
      expect(perfA.absoluteGain, closeTo(-100.0, 1e-2));
      expect(perfA.series.last.investedCapital, closeTo(1000.0, 1e-2));
    });

    test('Standalone cash-account view converts stock dividends into external inflows (0% TTWROR, not +500%)', () {
      final sec = Security(name: 'Div Stock', currencyCode: 'EUR');
      final acc = Account(
        name: 'Broker Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.deposit,
          ),
          // 500 EUR stock dividend arrives on Jan 10 -> external inflow for cash-only view!
          AccountTransaction(
            date: DateTime(2025, 1, 10),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            type: AccountTransactionType.dividends,
            securityUuid: sec.uuid,
          ),
          // 5 EUR bank interest on Jan 20 -> genuine internal return of the cash account!
          AccountTransaction(
            date: DateTime(2025, 1, 20),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(6.0),
            type: AccountTransactionType.interest,
          ),
        ],
      );

      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], accounts: [acc]);
      final cashOnly = PortfolioAnalyticsEngine.createFilteredClient(client, accountUuid: acc.uuid);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        cashOnly,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 1, 20),
      );

      expect(perf.endWealth, closeTo(606.0, 1e-2));
      // Only the 6 EUR bank interest on 600 EUR cash (+1.00%) counts as return, NOT +500%!
      expect(perf.ttwror, closeTo(0.01, 1e-4));
      expect(perf.absoluteGain, closeTo(6.0, 1e-2));
    });

    test('Delayed inter-account and inter-portfolio transfers (Day T out, Day T+2 in) never crash or strand TTWROR', () {
      // 1. Delayed inter-account cash transfer hitting 0 on Day T
      final accA = Account(uuid: 'acc-a', name: 'Bank A', currencyCode: 'EUR');
      final accB = Account(uuid: 'acc-b', name: 'Bank B', currencyCode: 'EUR');
      final cashCross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: accA.uuid,
        accountFromTxUuid: 'c-out',
        accountToUuid: accB.uuid,
        accountToTxUuid: 'c-in',
      );
      accA.transactions.addAll([
        AccountTransaction(
          date: DateTime(2025, 3, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.deposit,
        ),
        AccountTransaction(
          uuid: 'c-out',
          date: DateTime(2025, 3, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.transferOut,
          crossEntry: cashCross,
        ),
      ]);
      accB.transactions.add(
        AccountTransaction(
          uuid: 'c-in',
          date: DateTime(2025, 3, 12),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.transferIn,
          crossEntry: cashCross,
        ),
      );

      final cashClient = PortfolioClient(baseCurrency: 'EUR', accounts: [accA, accB]);
      final cashPerf = PortfolioAnalyticsEngine.computePerformance(
        cashClient,
        startDate: DateTime(2025, 3, 1),
        endDate: DateTime(2025, 3, 20),
      );
      expect(cashPerf.ttwror, closeTo(0.0, 1e-6));
      expect(cashPerf.maxDrawdown, closeTo(0.0, 1e-6));
      expect(cashPerf.endWealth, closeTo(1000.0, 1e-2));

      // 2. Delayed inter-portfolio security transfer (Day T out, Day T+2 in) while price rises +10%
      final sec = Security(
        name: 'ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 3, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 3, 10), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 3, 11), price: 105.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 3, 12), price: 110.0),
        ],
      );
      final portA = Portfolio(uuid: 'p-a', name: 'Port A');
      final portB = Portfolio(uuid: 'p-b', name: 'Port B');
      final secCross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: portA.uuid,
        portfolioFromTxUuid: 's-out',
        portfolioToUuid: portB.uuid,
        portfolioToTxUuid: 's-in',
      );
      portA.transactions.addAll([
        PortfolioTransaction(
          date: DateTime(2025, 3, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
        PortfolioTransaction(
          uuid: 's-out',
          date: DateTime(2025, 3, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.transferOut,
          securityUuid: sec.uuid,
          crossEntry: secCross,
        ),
      ]);
      portB.transactions.add(
        PortfolioTransaction(
          uuid: 's-in',
          date: DateTime(2025, 3, 12),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1100.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.transferIn,
          securityUuid: sec.uuid,
          crossEntry: secCross,
        ),
      );

      final portClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [portA, portB],
      );
      final portPerf = PortfolioAnalyticsEngine.computePerformance(
        portClient,
        startDate: DateTime(2025, 3, 1),
        endDate: DateTime(2025, 3, 15),
      );
      expect(portPerf.ttwror, closeTo(0.10, 1e-4));
      expect(portPerf.maxDrawdown, closeTo(0.0, 1e-6));
      expect(portPerf.endWealth, closeTo(1100.0, 1e-2));
    });

    test('Negative wealth (unfunded buy / overdraft) tracks drawdown and recovery instead of freezing at 0%', () {
      final sec = Security(
        name: 'Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 4, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 4, 2), price: 90.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 4, 3), price: 81.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 4, 4), price: 100.0),
        ],
      );
      final acc = Account(name: 'Overdraft Cash', currencyCode: 'EUR');
      final port = Portfolio(name: 'Depot', referenceAccountUuid: acc.uuid);
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: 'pbuy',
        accountUuid: acc.uuid,
        accountTransactionUuid: 'abuy',
      );
      // Unfunded buy: cash goes to -1000, securities = +1000 -> net wealth = 0, then negative on drop!
      acc.transactions.add(
        AccountTransaction(
          uuid: 'abuy',
          date: DateTime(2025, 4, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );
      port.transactions.add(
        PortfolioTransaction(
          uuid: 'pbuy',
          date: DateTime(2025, 4, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 4, 1),
        endDate: DateTime(2025, 4, 4),
      );

      // Day 2: -10%, Day 3: -10% (cumulative -19%), Day 4: +23.4568% -> back to 0.00%
      expect(perf.maxDrawdown, closeTo(-0.19, 1e-4));
      expect(perf.ttwror, closeTo(0.0, 1e-4));
    });
  });

  group('2. Stock Split 90% Cliff, Quote Backfill & No Future-Price Backfill', () {
    test('Yahoo 10:1 retroactive split re-fetches full history and eliminates artificial -90% cliff', () async {
      final requestedRanges = <String>[];
      final splitDate = DateTime(2026, 6, 10);
      final now = DateTime.utc(2026, 6, 12, 18, 0);

      // Build 2 years of pre-split stored prices (~$1000)
      final sec = Security(
        name: 'NVDA',
        currencyCode: 'USD',
        tickerSymbol: 'NVDA',
        feed: 'YAHOO',
      );
      for (int i = 0; i <= 400; i++) {
        final d = DateTime(2025, 5, 1).add(Duration(days: i));
        if (!d.isAfter(DateTime(2026, 6, 9))) {
          sec.upsertPrice(d, 1000.0);
        }
      }

      final mockHttp = MockClient((req) async {
        final range = req.url.queryParameters['range'] ?? '';
        requestedRanges.add(range);

        final timestamps = <int>[];
        final closes = <double>[];
        if (range == 'max') {
          // Full split-adjusted history ($100 throughout)
          for (int i = 0; i <= 406; i++) {
            final d = DateTime.utc(2025, 5, 1, 16, 0).add(Duration(days: i));
            if (!d.isAfter(now)) {
              timestamps.add(d.millisecondsSinceEpoch ~/ 1000);
              closes.add(100.0);
            }
          }
        } else {
          // 1mo window returns retroactively split-adjusted $100 closes
          for (int i = 0; i <= 30; i++) {
            final d = DateTime.utc(2026, 5, 13, 16, 0).add(Duration(days: i));
            if (!d.isAfter(now)) {
              timestamps.add(d.millisecondsSinceEpoch ~/ 1000);
              closes.add(100.0);
            }
          }
        }
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'meta': {
                    'currency': 'USD',
                    'gmtoffset': -14400,
                    'exchangeTimezoneName': 'America/New_York',
                    'regularMarketPrice': 100.0,
                    'regularMarketTime': splitDate.toUtc().millisecondsSinceEpoch ~/ 1000,
                  },
                  'timestamp': timestamps,
                  'indicators': {
                    'quote': [
                      {'close': closes},
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final client = PortfolioClient(baseCurrency: 'USD', securities: [sec]);
      final svc = LiveQuoteService(httpClient: mockHttp, nowProvider: () => now);
      await svc.updateAllQuotes(client);
      svc.close();

      // Initially fetched '1mo', detected 0.10x split ratio against older quotes, re-fetched 'max'!
      expect(requestedRanges, containsAllInOrder(['1mo', 'max']));
      // Old pre-split date (2025-05-01) is now $100 (NO 10x -> 1x -90% cliff!)
      expect(sec.getPriceOn(DateTime(2025, 5, 1)), closeTo(100.0, 1e-6));
      expect(sec.getPriceOn(DateTime(2026, 6, 12)), closeTo(100.0, 1e-6));
    });

    test('chooseAdaptiveRange backfills 5y/max for a new security with only 1 quote today', () {
      final today = DateTime(2026, 6, 15);
      // Single quote today -> gapDays == 0, but existingPriceCount == 1 -> MUST fetch '5y'!
      expect(
        LiveQuoteService.chooseAdaptiveRange(
          today,
          firstPriceDate: today,
          existingPriceCount: 1,
          now: today,
        ),
        '5y',
      );
      // Existing 2Y history (500 points), last quote 5 days ago -> fast '1mo'
      expect(
        LiveQuoteService.chooseAdaptiveRange(
          DateTime(2026, 6, 10),
          firstPriceDate: DateTime(2024, 6, 1),
          existingPriceCount: 500,
          now: today,
        ),
        '1mo',
      );
      // Transaction 7 years ago predating first stored quote -> 'max'
      expect(
        LiveQuoteService.chooseAdaptiveRange(
          DateTime(2026, 6, 10),
          firstPriceDate: DateTime(2024, 6, 1),
          existingPriceCount: 500,
          earliestNeededDate: DateTime(2019, 1, 1),
          now: today,
        ),
        'max',
      );
    });

    test('Pre-history purchase does not create phantom day-1 gain and correlation omits missing weeks', () {
      // Bought 10 shares @ 50 EUR on 2023-01-01; earliest quote is 2025-01-01 @ 150 EUR
      final sec = Security(
        name: 'Late Quote Co',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 150.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 150.0),
        ],
      );
      expect(sec.getPriceOnOrNull(DateTime(2023, 1, 1)), isNull);
      expect(sec.getPriceOn(DateTime(2023, 1, 1)), closeTo(0.0, 1e-9));

      final port = Portfolio(
        name: 'Main',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2023, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);
      final perfEarly = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2023, 1, 1),
        endDate: DateTime(2023, 1, 10),
      );
      // Must NOT show +200% phantom day-1 gain from 2025's 150 EUR price!
      expect(perfEarly.ttwror, closeTo(0.0, 1e-6));
      expect(perfEarly.endWealth, closeTo(500.0, 1e-2));

      // Correlation matrix: secA has 52 weeks of prices, secB only has the last 12 weeks
      // moving identically to secA -> correlation must be ~1.0 (not diluted by 40 fake 0.0 weeks!)
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final secA = Security(name: 'Full 1Y', currencyCode: 'EUR');
      final secB = Security(name: 'Recent 12W', currencyCode: 'EUR');
      double price = 100.0;
      for (int w = 52; w >= 0; w--) {
        final d = today.subtract(Duration(days: w * 7));
        price *= (w % 2 == 0) ? 1.03 : 0.98;
        secA.upsertPrice(d, price);
        if (w <= 12) {
          secB.upsertPrice(d, price * 2.0);
        }
      }
      final corrPort = Portfolio(
        name: 'Corr',
        transactions: [
          PortfolioTransaction(
            date: today.subtract(const Duration(days: 365)),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secA.uuid,
          ),
          PortfolioTransaction(
            date: today.subtract(const Duration(days: 60)),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secB.uuid,
          ),
        ],
      );
      final corrClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secA, secB],
        portfolios: [corrPort],
      );
      final corr = PortfolioAnalyticsEngine.computeCorrelationMatrix(corrClient);
      expect(corr.securities, hasLength(2));
      expect(corr.matrix[0][1], closeTo(1.0, 1e-4));
    });
  });

  group('3. Dividend YoC, Unclamped Forecast, Emptied Cash, FIRE, Benchmark FX, Vol/Sharpe & Date Math', () {
    test('Selling 99% of position keeps YoC at 4% (not 400%), unclamped forecast scales 50x and 0.02x, emptied cash projects 0 interest', () {
      final asOf = DateTime(2026, 6, 15);
      final trimmedSec = Security(name: 'Trimmed', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2025, 1, 1), 100.0)
        ..upsertPrice(asOf, 100.0);
      final dcaSec = Security(name: 'DCA Ramp', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2025, 1, 1), 100.0)
        ..upsertPrice(asOf, 100.0);

      final port = Portfolio(
        name: 'Depot',
        transactions: [
          // Trimmed: Buy 100 shares @ 100 EUR (10,000 EUR), receive 400 EUR dividend (4%/yr), sell 99 shares -> 1 share @ 100 EUR cost
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            sharesRaw: PpScale.doubleToShares(100.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: trimmedSec.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2026, 5, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(9900.0),
            sharesRaw: PpScale.doubleToShares(99.0),
            type: PortfolioTransactionType.deliveryOutbound,
            securityUuid: trimmedSec.uuid,
          ),
          // DCA Ramp: Buy 1 share @ 100 EUR, receive 2 EUR dividend, DCA 49 more shares -> 50 shares (50x!)
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: dcaSec.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2026, 5, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(4900.0),
            sharesRaw: PpScale.doubleToShares(49.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: dcaSec.uuid,
          ),
        ],
      );

      final divAcc = Account(
        name: 'Div Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(400.0),
            type: AccountTransactionType.dividends,
            securityUuid: trimmedSec.uuid,
          ),
          AccountTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(2.0),
            type: AccountTransactionType.dividends,
            securityUuid: dcaSec.uuid,
          ),
        ],
      );

      // Emptied savings account: earned 300 EUR interest, then withdrawn completely to 0 EUR!
      final emptiedSavings = Account(
        name: 'Emptied Livret',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2025, 12, 31),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(300.0),
            type: AccountTransactionType.interest,
          ),
          AccountTransaction(
            date: DateTime(2026, 2, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10300.0),
            type: AccountTransactionType.removal,
          ),
        ],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [trimmedSec, dcaSec],
        accounts: [divAcc, emptiedSavings],
        portfolios: [port],
      );

      final forecast = PortfolioAnalyticsEngine.computeDividendForecast(client, asOfDate: asOf);
      final divReport = PortfolioAnalyticsEngine.computeDividends(client, asOfDate: asOf);

      // Trimmed: 400 * (1 / 100) = 4 EUR -> YoC = 4 / 100 = 4.00% (NOT 400% and NOT clamped to 40 EUR!)
      // DCA Ramp: 2 * (50 / 1) = 100 EUR -> YoC = 100 / 5000 = 2.00% (NOT clamped to 20 EUR!)
      // Emptied savings: 0 EUR projected interest!
      expect(forecast.yieldOnCostBySecurityUuid[trimmedSec.uuid], closeTo(0.04, 1e-4));
      expect(forecast.yieldOnCostBySecurityUuid[dcaSec.uuid], closeTo(0.02, 1e-4));
      expect(forecast.totalNext12Months, closeTo(104.0, 1e-2));
      // Portfolio-level YoC = (4 + 100) / (100 + 5000) = 104 / 5100
      expect(divReport.yieldOnCost, closeTo(104.0 / 5100.0, 1e-4));
    });

    test('FIRE projection remains strictly monotonic for negative expected returns (no scenario inversion)', () {
      final fire = PortfolioAnalyticsEngine.computeFireProjection(
        currentWealth: 100000,
        monthlyContribution: 0,
        expectedAnnualReturn: -0.05,
        horizonYears: 10,
        targetMonthlyPassiveIncome: 2000,
      );
      expect(fire.pessimisticRate, closeTo(-0.07, 1e-9));
      expect(fire.medianRate, closeTo(-0.05, 1e-9));
      expect(fire.optimisticRate, closeTo(-0.03, 1e-9));
      expect(fire.points.last.pessimisticWealth, lessThan(fire.points.last.medianWealth));
      expect(fire.points.last.medianWealth, lessThan(fire.points.last.optimisticWealth));
    });

    test('Benchmark applies FX conversion and aligns baseline to start - 1 day (zero alpha vs self)', () {
      final spy = Security(
        name: 'S&P 500',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 4, 30), price: 500.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 5, 1), price: 510.0), // +2% USD on day 1!
          SecurityPrice.fromDouble(date: DateTime(2026, 5, 10), price: 550.0), // +10% USD total
        ],
      );
      final port = Portfolio(
        name: 'EUR Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 4, 30),
            currencyCode: 'USD',
            amountRaw: PpScale.doubleToAmount(5000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: spy.uuid,
          ),
        ],
      );
      // USD weakens from 1.00 EUR to 0.90 EUR (-10% FX) -> net EUR return = 1.10 * 0.90 - 1 = -1.00%
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [spy],
        portfolios: [port],
        exchangeRates: {
          'USD/EUR': {
            DateTime(2026, 4, 30): 1.00,
            DateTime(2026, 5, 1): 0.98,
            DateTime(2026, 5, 10): 0.90,
          },
        },
      );

      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 5, 1),
        endDate: DateTime(2026, 5, 10),
      );
      final bench = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
        dates: perf.series.map((p) => p.date).toList(),
        security: spy,
        client: client,
      );

      // Day 1 benchmark includes Apr 30 -> May 1 move (no 1-day shift!)
      expect(bench.first, closeTo(perf.series.first.cumulativeTtwror, 1e-6));
      // Final benchmark matches EUR portfolio TTWROR (-1.00%), NOT raw USD +10%!
      expect(bench.last, closeTo(-0.01, 1e-6));
      expect(perf.ttwror - bench.last, closeTo(0.0, 1e-6));
    });

    test('Uninvested weekdays do not dilute volatility/Sharpe, and 1 weekend dividend does not flip equity to 365.25', () {
      // Equity week Mon 2026-06-01 .. Sun 2026-06-07 with a Saturday dividend
      final sec = Security(
        name: 'Equity',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 2), price: 102.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 3), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 4), price: 103.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 5), price: 101.0),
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
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          // Saturday dividend -> non-zero dailyReturn on Saturday, but equity had NO weekend price move!
          AccountTransaction(
            date: DateTime(2026, 6, 6),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10.0),
            type: AccountTransactionType.dividends,
            securityUuid: sec.uuid,
          ),
        ],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );

      // Compare starting on Jun 1 (0 uninvested weekdays) vs starting 60 days earlier (43 uninvested weekdays!)
      final perfInvestedOnly = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 7),
      );
      final perfWithIdleLeadIn = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 4, 1),
        endDate: DateTime(2026, 6, 7),
      );

      // Uninvested weekdays must NOT dilute volatility, Sharpe, or Sortino!
      expect(perfWithIdleLeadIn.volatilityAnnualized, closeTo(perfInvestedOnly.volatilityAnnualized, 1e-6));
      expect(perfWithIdleLeadIn.sharpeRatio, closeTo(perfInvestedOnly.sharpeRatio, 1e-6));
      expect(perfWithIdleLeadIn.sortinoRatio, closeTo(perfInvestedOnly.sortinoRatio, 1e-6));

      // Verify 252 annualization (not 365.25!) despite the Saturday dividend
      final rets = [
        0.0,
        102.0 / 100.0 - 1.0,
        100.0 / 102.0 - 1.0,
        103.0 / 100.0 - 1.0,
        101.0 / 103.0 - 1.0,
        10.0 / 1010.0,
      ];
      final mean = rets.reduce((a, b) => a + b) / rets.length;
      final variance = rets.map((r) => (r - mean) * (r - mean)).reduce((a, b) => a + b) / (rets.length - 1);
      final expectedVol252 = sqrt(variance) * sqrt(252.0);
      expect(perfInvestedOnly.volatilityAnnualized, closeTo(expectedVol252, 1e-4));
    });

    test('resolvePeriodStart clamps month-end & leap-day dates without DateTime overflow', () {
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [
          Account(
            name: 'Cash',
            currencyCode: 'EUR',
            transactions: [
              AccountTransaction(
                date: DateTime(2015, 1, 1),
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(100.0),
                type: AccountTransactionType.deposit,
              ),
            ],
          ),
        ],
      );

      // March 31, 2026 -> 1M = Feb 28, 2026 (NOT March 3!)
      expect(
        PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.p1M, DateTime(2026, 3, 31)),
        DateTime(2026, 2, 28),
      );
      // March 31, 2024 (leap year) -> 1M = Feb 29, 2024
      expect(
        PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.p1M, DateTime(2024, 3, 31)),
        DateTime(2024, 2, 29),
      );
      // May 31, 2026 -> 1M = Apr 30, 2026; 3M = Feb 28, 2026
      expect(
        PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.p1M, DateTime(2026, 5, 31)),
        DateTime(2026, 4, 30),
      );
      expect(
        PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.p3M, DateTime(2026, 5, 31)),
        DateTime(2026, 2, 28),
      );
      // Aug 31, 2026 -> 6M = Feb 28, 2026
      expect(
        PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.p6M, DateTime(2026, 8, 31)),
        DateTime(2026, 2, 28),
      );
      // Feb 29, 2024 -> 1Y = Feb 28, 2023
      expect(
        PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.p1Y, DateTime(2024, 2, 29)),
        DateTime(2023, 2, 28),
      );
    });
  });
}
