import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations_en.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/transactions/transaction_search_index.dart';

/// Builds a deterministic 10-year, 10,000-unified-transaction, 50-security
/// multi-currency portfolio (EUR, USD, GBP, CHF, JPY) with realistic daily
/// quotes, FX series, FIFO buys/sells, dividends, deposits, fees, taxes,
/// paired cross-entries, and a multi-level taxonomy.
PortfolioClient buildLargeScalePortfolio({
  int seed = 42,
  int securityCount = 50,
  int targetUnifiedTransactions = 10000,
  int years = 10,
}) {
  final rng = Random(seed);
  final endDate = DateTime(2026, 6, 15);
  final startDate = DateTime(endDate.year - years, endDate.month, endDate.day);
  final totalCalendarDays =
      DateTime.utc(endDate.year, endDate.month, endDate.day)
          .difference(DateTime.utc(startDate.year, startDate.month, startDate.day))
          .inDays;

  const currencies = ['EUR', 'USD', 'GBP', 'CHF', 'JPY'];
  const baseFx = {'EUR': 1.0, 'USD': 0.92, 'GBP': 1.17, 'CHF': 1.04, 'JPY': 0.0063};

  // Generate weekday dates over the 10-year window
  final tradingDays = <DateTime>[];
  for (int d = 0; d <= totalCalendarDays; d++) {
    final dt = DateTime(startDate.year, startDate.month, startDate.day + d);
    if (dt.weekday != DateTime.saturday && dt.weekday != DateTime.sunday) {
      tradingDays.add(dt);
    }
  }

  // Generate historical FX series for every non-EUR currency
  final exchangeRates = <String, Map<DateTime, double>>{};
  for (final curr in currencies) {
    if (curr == 'EUR') continue;
    final series = <DateTime, double>{};
    double rate = baseFx[curr]!;
    for (int i = 0; i < tradingDays.length; i += 5) {
      rate = (rate * (1.0 + (rng.nextDouble() - 0.5) * 0.006))
          .clamp(baseFx[curr]! * 0.75, baseFx[curr]! * 1.25);
      series[tradingDays[i]] = rate;
    }
    series[endDate] = rate;
    exchangeRates['$curr/EUR'] = series;
  }

  // Generate 50 multi-currency securities with weekly-to-daily historical quotes
  // (~520+ price bars each, 26,000+ total historical quotes across 10 years)
  final securities = <Security>[];
  final priceAtDayIndex = <List<double>>[];
  for (int s = 0; s < securityCount; s++) {
    final curr = currencies[s % currencies.length];
    final startPrice = curr == 'JPY' ? 3500.0 + s * 120.0 : 40.0 + s * 7.5;
    final prices = <SecurityPrice>[];
    final sampled = List<double>.filled(tradingDays.length, startPrice);
    double price = startPrice;
    for (int i = 0; i < tradingDays.length; i++) {
      final drift = 0.00025 + (s % 7) * 0.00004;
      final shock = (rng.nextDouble() - 0.495) * 0.018;
      price = max(1.0, price * (1.0 + drift + shock));
      sampled[i] = price;
      // Record ~520 quotes per security (every 5 trading days + first + last)
      if (i % 5 == 0 || i == tradingDays.length - 1) {
        prices.add(SecurityPrice.fromDouble(date: tradingDays[i], price: price));
      }
    }
    priceAtDayIndex.add(sampled);
    securities.add(
      Security(
        uuid: 'sec-${s.toString().padLeft(3, '0')}',
        name: 'Global Asset ${s.toString().padLeft(2, '0')} ($curr)',
        currencyCode: curr,
        isin: 'EU000000${(1000 + s).toString()}',
        tickerSymbol: 'AST${s.toString().padLeft(2, '0')}',
        feed: 'YAHOO',
        prices: prices,
        latest: LatestSecurityPrice(
          date: endDate,
          valueRaw: PpScale.doubleToPrice(price),
        ),
      ),
    );
  }

  // 4 cash accounts (EUR, USD, GBP, CHF) and 2 portfolios
  final accounts = <Account>[
    Account(uuid: 'acc-eur', name: 'Main Cash EUR', currencyCode: 'EUR'),
    Account(uuid: 'acc-usd', name: 'Broker Cash USD', currencyCode: 'USD'),
    Account(uuid: 'acc-gbp', name: 'Broker Cash GBP', currencyCode: 'GBP'),
    Account(uuid: 'acc-chf', name: 'Broker Cash CHF', currencyCode: 'CHF'),
  ];
  final accByCurr = {
    'EUR': accounts[0],
    'USD': accounts[1],
    'GBP': accounts[2],
    'CHF': accounts[3],
    'JPY': accounts[0], // JPY trades settle in EUR account via FX
  };
  final portfolios = <Portfolio>[
    Portfolio(
      uuid: 'port-main',
      name: 'Core Global Depot',
      referenceAccountUuid: accounts[0].uuid,
    ),
    Portfolio(
      uuid: 'port-sat',
      name: 'Satellite Depot',
      referenceAccountUuid: accounts[1].uuid,
    ),
  ];

  // Track held shares per (portfolioIdx, secIdx) so sells stay realistic
  final heldShares = List.generate(
    portfolios.length,
    (_) => List<double>.filled(securityCount, 0.0),
  );

  int txCounter = 0;
  String nextUuid(String prefix) => '$prefix-${(++txCounter).toString().padLeft(6, '0')}';

  // Seed initial funding deposits on Day 0
  for (final acc in accounts) {
    final initAmt = acc.currencyCode == 'EUR' ? 250000.0 : 80000.0;
    acc.transactions.add(
      AccountTransaction(
        uuid: nextUuid('dep'),
        date: startDate,
        currencyCode: acc.currencyCode,
        amountRaw: PpScale.doubleToAmount(initAmt),
        type: AccountTransactionType.deposit,
        note: 'Initial funding ${acc.currencyCode}',
      ),
    );
  }

  // Generate remaining transactions evenly spread across the 10-year trading days
  final remaining = targetUnifiedTransactions - accounts.length;
  for (int i = 0; i < remaining; i++) {
    final dayIdx = (i * (tradingDays.length - 1)) ~/ max(1, remaining - 1);
    final dt = tradingDays[dayIdx];
    final portIdx = i % portfolios.length;
    final port = portfolios[portIdx];
    final secIdx = (i * 13 + rng.nextInt(5)) % securityCount;
    final sec = securities[secIdx];
    final acc = accByCurr[sec.currencyCode]!;
    final price = priceAtDayIndex[secIdx][dayIdx];

    final bucket = i % 20;
    if (bucket == 0 || bucket == 10) {
      // 10% periodic deposits
      final depAmt = 1200.0 + (i % 5) * 250.0;
      acc.transactions.add(
        AccountTransaction(
          uuid: nextUuid('dep'),
          date: dt,
          currencyCode: acc.currencyCode,
          amountRaw: PpScale.doubleToAmount(depAmt),
          type: AccountTransactionType.deposit,
          note: 'Monthly savings contribution #${i ~/ 10}',
        ),
      );
    } else if (bucket == 4 || bucket == 9 || bucket == 14 || bucket == 19) {
      // 20% dividends
      final held = heldShares[portIdx][secIdx];
      final divShares = held > 1.0 ? held : 5.0;
      final grossDiv = max(1.0, divShares * price * 0.005);
      final tax = grossDiv * 0.15;
      final netDiv = max(0.5, grossDiv - tax);
      final txCurr = acc.currencyCode;
      final netInAcc = sec.currencyCode == txCurr
          ? netDiv
          : netDiv * (baseFx[sec.currencyCode]! / baseFx[txCurr]!);
      final taxInAcc = sec.currencyCode == txCurr
          ? tax
          : tax * (baseFx[sec.currencyCode]! / baseFx[txCurr]!);
      acc.transactions.add(
        AccountTransaction(
          uuid: nextUuid('div'),
          date: dt,
          currencyCode: txCurr,
          amountRaw: PpScale.doubleToAmount(netInAcc),
          sharesRaw: PpScale.doubleToShares(divShares),
          type: AccountTransactionType.dividends,
          securityUuid: sec.uuid,
          note: 'Quarterly dividend ${sec.tickerSymbol}',
          units: [
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: txCurr,
              amountRaw: PpScale.doubleToAmount(taxInAcc),
            ),
          ],
        ),
      );
    } else if (bucket == 18) {
      // 5% standalone account fees / interest
      final isInterest = i % 40 == 18;
      acc.transactions.add(
        AccountTransaction(
          uuid: nextUuid(isInterest ? 'int' : 'fee'),
          date: dt,
          currencyCode: acc.currencyCode,
          amountRaw: PpScale.doubleToAmount(isInterest ? 14.50 : 2.95),
          type: isInterest ? AccountTransactionType.interest : AccountTransactionType.fees,
          note: isInterest ? 'Cash interest' : 'Custody fee',
        ),
      );
    } else if ((bucket == 7 || bucket == 15 || bucket == 17) &&
        heldShares[portIdx][secIdx] >= 4.0) {
      // ~15% paired SELL trades (consumes FIFO lots)
      final sellShares = (heldShares[portIdx][secIdx] * 0.35).clamp(1.0, 20.0);
      heldShares[portIdx][secIdx] -= sellShares;
      final grossNative = sellShares * price;
      final txCurr = acc.currencyCode;
      final grossInAcc = sec.currencyCode == txCurr
          ? grossNative
          : grossNative * (baseFx[sec.currencyCode]! / baseFx[txCurr]!);
      final fee = 1.99;
      final netProceeds = max(1.0, grossInAcc - fee);
      final pUuid = nextUuid('psell');
      final aUuid = nextUuid('asell');
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: pUuid,
        accountUuid: acc.uuid,
        accountTransactionUuid: aUuid,
      );
      port.transactions.add(
        PortfolioTransaction(
          uuid: pUuid,
          date: dt,
          currencyCode: txCurr,
          amountRaw: PpScale.doubleToAmount(netProceeds),
          sharesRaw: PpScale.doubleToShares(sellShares),
          type: PortfolioTransactionType.sell,
          securityUuid: sec.uuid,
          note: 'Rebalance sell ${sec.tickerSymbol}',
          crossEntry: cross,
          units: [
            TransactionUnit(
              type: TransactionUnitType.fee,
              currencyCode: txCurr,
              amountRaw: PpScale.doubleToAmount(fee),
            ),
          ],
        ),
      );
      acc.transactions.add(
        AccountTransaction(
          uuid: aUuid,
          date: dt,
          currencyCode: txCurr,
          amountRaw: PpScale.doubleToAmount(netProceeds),
          type: AccountTransactionType.sell,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );
    } else {
      // ~50% paired BUY trades
      final buyShares = 2.0 + (i % 8);
      heldShares[portIdx][secIdx] += buyShares;
      final grossNative = buyShares * price;
      final txCurr = acc.currencyCode;
      final grossInAcc = sec.currencyCode == txCurr
          ? grossNative
          : grossNative * (baseFx[sec.currencyCode]! / baseFx[txCurr]!);
      final fee = 1.50;
      final totalDebit = grossInAcc + fee;
      final pUuid = nextUuid('pbuy');
      final aUuid = nextUuid('abuy');
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: pUuid,
        accountUuid: acc.uuid,
        accountTransactionUuid: aUuid,
      );
      port.transactions.add(
        PortfolioTransaction(
          uuid: pUuid,
          date: dt,
          currencyCode: txCurr,
          amountRaw: PpScale.doubleToAmount(totalDebit),
          sharesRaw: PpScale.doubleToShares(buyShares),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          note: 'DCA buy ${sec.tickerSymbol}',
          crossEntry: cross,
          units: [
            TransactionUnit(
              type: TransactionUnitType.fee,
              currencyCode: txCurr,
              amountRaw: PpScale.doubleToAmount(fee),
            ),
          ],
        ),
      );
      acc.transactions.add(
        AccountTransaction(
          uuid: aUuid,
          date: dt,
          currencyCode: txCurr,
          amountRaw: PpScale.doubleToAmount(totalDebit),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );
    }
  }

  // Asset allocation taxonomy covering all 50 securities + 4 cash accounts
  final equityNode = Classification(
    id: 'cls-eq',
    name: 'Equities',
    weight: 7000,
    rank: 1,
    assignments: [
      for (int s = 0; s < 35; s++)
        ClassificationAssignment(
          vehicleType: InvestmentVehicleType.security,
          vehicleUuid: securities[s].uuid,
          weight: PpScale.weightFactor,
          rank: s,
        ),
    ],
  );
  final bondNode = Classification(
    id: 'cls-bond',
    name: 'Bonds & Alternatives',
    weight: 2000,
    rank: 2,
    assignments: [
      for (int s = 35; s < securityCount; s++)
        ClassificationAssignment(
          vehicleType: InvestmentVehicleType.security,
          vehicleUuid: securities[s].uuid,
          weight: PpScale.weightFactor,
          rank: s,
        ),
    ],
  );
  final cashNode = Classification(
    id: 'cls-cash',
    name: 'Cash',
    weight: 1000,
    rank: 3,
    assignments: [
      for (int a = 0; a < accounts.length; a++)
        ClassificationAssignment(
          vehicleType: InvestmentVehicleType.account,
          vehicleUuid: accounts[a].uuid,
          weight: PpScale.weightFactor,
          rank: a,
        ),
    ],
  );
  final taxonomy = Taxonomy(
    id: 'tax-alloc',
    name: 'Asset Allocation',
    root: Classification(
      id: 'cls-root',
      name: 'Total Portfolio',
      weight: PpScale.weightFactor,
      children: [equityNode, bondNode, cashNode],
    ),
  );

  return PortfolioClient(
    version: 66,
    baseCurrency: 'EUR',
    securities: securities,
    accounts: accounts,
    portfolios: portfolios,
    taxonomies: [taxonomy],
    exchangeRates: exchangeRates,
  );
}

void main() {
  group('Large-Portfolio Scale Benchmark (10y / 10,000 txs / 50 multi-currency securities)', () {
    late PortfolioClient client;
    late DateTime asOfDate;
    late DateTime startDate;

    setUpAll(() {
      asOfDate = DateTime(2026, 6, 15);
      startDate = DateTime(2016, 6, 15);
      client = buildLargeScalePortfolio();
    });

    test('XML and Protobuf encode/decode round-trip at 10,000 transactions within scale budgets', () {
      final swProtoEnc = Stopwatch()..start();
      final protoBytes = PortfolioProtobufCodec.encode(client);
      swProtoEnc.stop();

      final swProtoDec = Stopwatch()..start();
      final protoDecoded = PortfolioProtobufCodec.decode(protoBytes);
      swProtoDec.stop();

      final swXmlEnc = Stopwatch()..start();
      final xmlString = PortfolioXmlCodec.encodeXml(client);
      swXmlEnc.stop();

      final swXmlDec = Stopwatch()..start();
      final xmlDecoded = PortfolioXmlCodec.decodeXml(xmlString);
      swXmlDec.stop();

      final rawPortTxs = client.portfolios.fold<int>(0, (s, p) => s + p.transactions.length);
      final rawAccTxs = client.accounts.fold<int>(0, (s, a) => s + a.transactions.length);
      // ignore: avoid_print
      print(
        '[BENCH 10k-tx Codecs] rawTxs=${rawPortTxs + rawAccTxs} (port=$rawPortTxs, acc=$rawAccTxs) | '
        'protoEnc=${swProtoEnc.elapsedMilliseconds}ms (${(protoBytes.length / 1024).toStringAsFixed(0)} KB), '
        'protoDec=${swProtoDec.elapsedMilliseconds}ms | '
        'xmlEnc=${swXmlEnc.elapsedMilliseconds}ms (${(xmlString.length / 1024).toStringAsFixed(0)} KB), '
        'xmlDec=${swXmlDec.elapsedMilliseconds}ms',
      );

      expect(protoDecoded.securities.length, 50);
      expect(
        protoDecoded.portfolios.fold<int>(0, (s, p) => s + p.transactions.length),
        rawPortTxs,
      );
      expect(
        protoDecoded.accounts.fold<int>(0, (s, a) => s + a.transactions.length),
        rawAccTxs,
      );

      expect(xmlDecoded.securities.length, 50);
      expect(
        xmlDecoded.portfolios.fold<int>(0, (s, p) => s + p.transactions.length),
        rawPortTxs,
      );
      expect(
        xmlDecoded.accounts.fold<int>(0, (s, a) => s + a.transactions.length),
        rawAccTxs,
      );

      // Generous regression ceilings catching any O(N^2) regression on CI/dev hosts
      expect(swProtoEnc.elapsedMilliseconds, lessThan(2000));
      expect(swProtoDec.elapsedMilliseconds, lessThan(2000));
      expect(swXmlEnc.elapsedMilliseconds, lessThan(5000));
      expect(swXmlDec.elapsedMilliseconds, lessThan(5000));
    });

    test('StatementOfAssets, PerformanceReport, ReportingEngine & buildUnifiedTransactions scale smoothly', () {
      final swStmt = Stopwatch()..start();
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOfDate);
      swStmt.stop();

      final swPerf = Stopwatch()..start();
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: startDate,
        endDate: asOfDate,
      );
      swPerf.stop();

      final swDiv = Stopwatch()..start();
      final divs = PortfolioAnalyticsEngine.computeDividends(
        client,
        asOfDate: asOfDate,
        statement: stmt,
      );
      swDiv.stop();

      final swTax = Stopwatch()..start();
      final taxReport = PortfolioAnalyticsEngine.computeTaxonomyReport(
        client,
        client.taxonomies.first,
        statement: stmt,
      );
      swTax.stop();

      final swUnified = Stopwatch()..start();
      final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(client);
      swUnified.stop();

      // ignore: avoid_print
      print(
        '[BENCH 10k-tx Analytics] unifiedTxs=${unified.length} | '
        'stmt=${swStmt.elapsedMilliseconds}ms (wealth=${stmt.totalWealthBase.toStringAsFixed(0)}), '
        'perf10y=${swPerf.elapsedMilliseconds}ms (days=${perf.series.length}, ttwror=${(perf.ttwror * 100).toStringAsFixed(2)}%, irr=${(perf.irr * 100).toStringAsFixed(2)}%), '
        'dividends=${swDiv.elapsedMilliseconds}ms, '
        'taxonomy=${swTax.elapsedMilliseconds}ms, '
        'unified=${swUnified.elapsedMilliseconds}ms',
      );

      expect(unified.length, 10000);
      expect(stmt.positions.length, 50);
      expect(stmt.totalWealthBase, greaterThan(0));
      expect(perf.series.length, greaterThan(3600));
      expect(perf.ttwror.isFinite, isTrue);
      expect(perf.irr.isFinite, isTrue);
      expect(divs.totalAllTime, greaterThan(0));
      expect(taxReport.totalAssignedBase, closeTo(stmt.totalWealthBase, 1.0));

      // Regression ceilings ensuring sub-second analytics on 10k transactions
      expect(swStmt.elapsedMilliseconds, lessThan(1000));
      expect(swPerf.elapsedMilliseconds, lessThan(2500));
      expect(swDiv.elapsedMilliseconds, lessThan(1000));
      expect(swTax.elapsedMilliseconds, lessThan(500));
      expect(swUnified.elapsedMilliseconds, lessThan(1000));
    });

    test('TransactionSearchIndex & SecuritySearchIndex filter 10,000 transactions without UI jank', () {
      final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(client);
      final l10n = AppLocalizationsEn();

      final swBuild = Stopwatch()..start();
      final txIndex = TransactionSearchIndex(unified, l10n: l10n);
      final secIndex = SecuritySearchIndex(client.securities);
      swBuild.stop();

      // Simulate 20 rapid keystrokes across filters & global search
      final queries = ['a', 'as', 'ast', 'ast0', 'ast05', 'div', 'rebalance', '1200.00', 'zzz_none', ''];
      final swQueries = Stopwatch()..start();
      int totalHits = 0;
      for (final q in queries) {
        totalHits += txIndex.filter(filter: TransactionFilterKind.all, query: q).length;
        totalHits += txIndex.filter(filter: TransactionFilterKind.trades, query: q).length;
        totalHits += txIndex.searchGlobal(query: q, discreet: false, limit: 6).length;
        totalHits += secIndex.search(q, limit: 8).length;
      }
      swQueries.stop();

      // ignore: avoid_print
      print(
        '[BENCH 10k-tx Search] indexBuild=${swBuild.elapsedMilliseconds}ms, '
        '40_queries_total=${swQueries.elapsedMilliseconds}ms '
        '(avg=${(swQueries.elapsedMicroseconds / 40000.0).toStringAsFixed(2)}ms/query, hits=$totalHits)',
      );

      expect(txIndex.filter(filter: TransactionFilterKind.all).length, 10000);
      expect(txIndex.filter(filter: TransactionFilterKind.dividends, query: 'dividend'), isNotEmpty);
      expect(txIndex.searchGlobal(query: '1200.00', discreet: false, limit: 6), isNotEmpty);
      expect(txIndex.searchGlobal(query: '1200.00', discreet: true, limit: 6), isEmpty);
      expect(secIndex.search('AST05'), hasLength(1));

      expect(swBuild.elapsedMilliseconds, lessThan(200));
      expect(swQueries.elapsedMilliseconds, lessThan(200));
    });
  });
}
