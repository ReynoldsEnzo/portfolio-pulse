import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';

Map<String, Map<DateTime, double>> _loadGoldenFxRates() {
  final raw = jsonDecode(
    File('test/fixtures/pp_golden/fx_rates.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final result = <String, Map<DateTime, double>>{};
  raw.forEach((pair, entries) {
    final series = <DateTime, double>{};
    (entries as Map<String, dynamic>).forEach((dateStr, rate) {
      final parts = dateStr.split('-').map(int.parse).toList();
      series[DateTime(parts[0], parts[1], parts[2])] = (rate as num).toDouble();
    });
    result[pair] = series;
  });
  return result;
}

({
  PortfolioClient xml,
  PortfolioClient zip,
  PortfolioClient protobuf,
}) _loadFixtureAllFormats(
  String stem, {
  Map<String, Map<DateTime, double>>? fxRates,
}) {
  final xmlBytes = File('test/fixtures/pp_golden/$stem.xml').readAsBytesSync();
  final zipBytes = File('test/fixtures/pp_golden/$stem.zip.portfolio').readAsBytesSync();
  final pbBytes = File('test/fixtures/pp_golden/$stem.pb.portfolio').readAsBytesSync();

  final dXml = PortfolioXmlCodec.decodeBytes(xmlBytes);
  final dZip = PortfolioXmlCodec.decodeBytes(zipBytes);
  final dPb = PortfolioXmlCodec.decodeBytes(pbBytes);

  expect(dXml.format, PortfolioFileFormat.xml, reason: '$stem.xml format');
  expect(dZip.format, PortfolioFileFormat.zip, reason: '$stem.zip.portfolio format');
  expect(dPb.format, PortfolioFileFormat.protobuf, reason: '$stem.pb.portfolio format');

  if (fxRates != null) {
    dXml.client.mergeExchangeRates(fxRates);
    dZip.client.mergeExchangeRates(fxRates);
    dPb.client.mergeExchangeRates(fxRates);
  }
  return (xml: dXml.client, zip: dZip.client, protobuf: dPb.client);
}

int _calendarDaysBetween(DateTime start, DateTime end) {
  final s = DateTime.utc(start.year, start.month, start.day);
  final e = DateTime.utc(end.year, end.month, end.day);
  return e.difference(s).inDays;
}

/// Independent XIRR verification: plugs [irr] into the exact discounted cash-flow
/// equation Sum(CF_i / (1 + irr)^(days_i / 365.25)) == 0.
double _computeNpvAtRate(List<(DateTime, double)> cashFlows, double irr) {
  final t0 = cashFlows.map((e) => e.$1).reduce((a, b) => a.isBefore(b) ? a : b);
  double npv = 0.0;
  for (final (dt, cf) in cashFlows) {
    final years = _calendarDaysBetween(t0, dt) / 365.25;
    npv += cf / pow(1.0 + irr, years);
  }
  return npv;
}

void _assertCrossFormatEquivalence(
  String label, {
  required PortfolioClient xml,
  required PortfolioClient zip,
  required PortfolioClient protobuf,
  required DateTime startDate,
  required DateTime endDate,
  double tol = 1e-4,
}) {
  final clients = <(String, PortfolioClient)>[
    ('ZIP', zip),
    ('Protobuf', protobuf),
  ];

  final refStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(xml, asOfDate: endDate);
  final refPerf = PortfolioAnalyticsEngine.computePerformance(
    xml,
    startDate: startDate,
    endDate: endDate,
  );
  final refDiv = PortfolioAnalyticsEngine.computeDividends(
    xml,
    asOfDate: endDate,
    statement: refStmt,
  );
  final refFeesTaxes = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(
    xml,
    asOfDate: endDate,
  );
  final refExposure = PortfolioAnalyticsEngine.computeCurrencyExposure(
    xml,
    statement: refStmt,
  );
  final refUnified = PortfolioAnalyticsEngine.buildUnifiedTransactions(xml);
  final refTaxReports = [
    for (final tax in xml.taxonomies)
      PortfolioAnalyticsEngine.computeTaxonomyReport(xml, tax, statement: refStmt),
  ];

  void assertTaxonomyNodesEqual(
    ClassificationReportNode a,
    ClassificationReportNode b,
    String ctx,
  ) {
    expect(b.classification.id, a.classification.id, reason: '$ctx node id');
    expect(b.actualValueBase, closeTo(a.actualValueBase, tol), reason: '$ctx actualValue');
    expect(b.actualWeightRatio, closeTo(a.actualWeightRatio, tol), reason: '$ctx actualWeight');
    expect(b.targetWeightRatio, closeTo(a.targetWeightRatio, tol), reason: '$ctx targetWeight');
    expect(b.targetValueBase, closeTo(a.targetValueBase, tol), reason: '$ctx targetValue');
    expect(b.rebalanceDeltaBase, closeTo(a.rebalanceDeltaBase, tol), reason: '$ctx rebalanceDelta');
    expect(b.children.length, a.children.length, reason: '$ctx children count');
    for (int i = 0; i < a.children.length; i++) {
      assertTaxonomyNodesEqual(a.children[i], b.children[i], '$ctx/${a.children[i].classification.name}');
    }
  }

  for (final (fmt, candidate) in clients) {
    final prefix = '$label [XML vs $fmt]';
    final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(candidate, asOfDate: endDate);
    final perf = PortfolioAnalyticsEngine.computePerformance(
      candidate,
      startDate: startDate,
      endDate: endDate,
    );
    final div = PortfolioAnalyticsEngine.computeDividends(
      candidate,
      asOfDate: endDate,
      statement: stmt,
    );
    final feesTaxes = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(
      candidate,
      asOfDate: endDate,
    );
    final exposure = PortfolioAnalyticsEngine.computeCurrencyExposure(
      candidate,
      statement: stmt,
    );
    final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(candidate);

    // 1. StatementOfAssets parity
    expect(stmt.totalWealthBase, closeTo(refStmt.totalWealthBase, tol), reason: '$prefix totalWealth');
    expect(stmt.totalSecuritiesBase, closeTo(refStmt.totalSecuritiesBase, tol), reason: '$prefix totalSecurities');
    expect(stmt.totalCashBase, closeTo(refStmt.totalCashBase, tol), reason: '$prefix totalCash');
    expect(stmt.totalCostBasisBase, closeTo(refStmt.totalCostBasisBase, tol), reason: '$prefix totalCostBasis');
    expect(stmt.totalUnrealizedGainBase, closeTo(refStmt.totalUnrealizedGainBase, tol), reason: '$prefix totalUnrealized');
    expect(stmt.totalRealizedGainBase, closeTo(refStmt.totalRealizedGainBase, tol), reason: '$prefix totalRealized');
    expect(stmt.totalDividendsBase, closeTo(refStmt.totalDividendsBase, tol), reason: '$prefix totalDividends');
    expect(stmt.totalInterestBase, closeTo(refStmt.totalInterestBase, tol), reason: '$prefix totalInterest');
    expect(stmt.totalFeesBase, closeTo(refStmt.totalFeesBase, tol), reason: '$prefix totalFees');
    expect(stmt.totalTaxesBase, closeTo(refStmt.totalTaxesBase, tol), reason: '$prefix totalTaxes');

    expect(stmt.positions.length, refStmt.positions.length, reason: '$prefix positions length');
    final posBySec = {for (final p in stmt.positions) p.security.uuid: p};
    for (final refP in refStmt.positions) {
      final p = posBySec[refP.security.uuid];
      expect(p, isNotNull, reason: '$prefix missing position ${refP.security.uuid}');
      expect(p!.shares, closeTo(refP.shares, tol), reason: '$prefix ${refP.security.name} shares');
      expect(p.marketValueBase, closeTo(refP.marketValueBase, tol), reason: '$prefix ${refP.security.name} marketValue');
      expect(p.fifoCostBasisBase, closeTo(refP.fifoCostBasisBase, tol), reason: '$prefix ${refP.security.name} costBasis');
      expect(p.realizedGainBase, closeTo(refP.realizedGainBase, tol), reason: '$prefix ${refP.security.name} realized');
      expect(p.unrealizedGainBase, closeTo(refP.unrealizedGainBase, tol), reason: '$prefix ${refP.security.name} unrealized');
      expect(p.dividendsBase, closeTo(refP.dividendsBase, tol), reason: '$prefix ${refP.security.name} dividends');
      expect(p.feesBase, closeTo(refP.feesBase, tol), reason: '$prefix ${refP.security.name} fees');
      expect(p.taxesBase, closeTo(refP.taxesBase, tol), reason: '$prefix ${refP.security.name} taxes');
    }

    // 2. PerformanceReport parity
    expect(perf.startWealth, closeTo(refPerf.startWealth, tol), reason: '$prefix startWealth');
    expect(perf.endWealth, closeTo(refPerf.endWealth, tol), reason: '$prefix endWealth');
    expect(perf.netExternalFlows, closeTo(refPerf.netExternalFlows, tol), reason: '$prefix netExternalFlows');
    expect(perf.absoluteGain, closeTo(refPerf.absoluteGain, tol), reason: '$prefix absoluteGain');
    expect(perf.ttwror, closeTo(refPerf.ttwror, tol), reason: '$prefix TTWROR');
    expect(perf.ttwrorAnnualized, closeTo(refPerf.ttwrorAnnualized, tol), reason: '$prefix TTWROR annualized');
    expect(perf.irr, closeTo(refPerf.irr, tol), reason: '$prefix IRR');
    expect(perf.dividendsInPeriod, closeTo(refPerf.dividendsInPeriod, tol), reason: '$prefix dividendsInPeriod');
    expect(perf.interestInPeriod, closeTo(refPerf.interestInPeriod, tol), reason: '$prefix interestInPeriod');
    expect(perf.feesInPeriod, closeTo(refPerf.feesInPeriod, tol), reason: '$prefix feesInPeriod');
    expect(perf.taxesInPeriod, closeTo(refPerf.taxesInPeriod, tol), reason: '$prefix taxesInPeriod');
    expect(perf.maxDrawdown, closeTo(refPerf.maxDrawdown, tol), reason: '$prefix maxDrawdown');
    expect(perf.volatilityAnnualized, closeTo(refPerf.volatilityAnnualized, tol), reason: '$prefix volatility');
    expect(perf.sharpeRatio, closeTo(refPerf.sharpeRatio, tol), reason: '$prefix sharpe');
    expect(perf.sortinoRatio, closeTo(refPerf.sortinoRatio, tol), reason: '$prefix sortino');
    expect(perf.yearlyReturns.keys, refPerf.yearlyReturns.keys, reason: '$prefix yearlyReturns keys');
    for (final y in refPerf.yearlyReturns.keys) {
      expect(perf.yearlyReturns[y], closeTo(refPerf.yearlyReturns[y]!, tol), reason: '$prefix year $y return');
    }

    // 3. ReportingEngine parity (dividends, fees/taxes, currency exposure, unified feed, taxonomies)
    expect(div.totalAllTime, closeTo(refDiv.totalAllTime, tol), reason: '$prefix div.totalAllTime');
    expect(div.trailing12Months, closeTo(refDiv.trailing12Months, tol), reason: '$prefix div.ttm');
    expect(div.currentYearTotal, closeTo(refDiv.currentYearTotal, tol), reason: '$prefix div.ytd');
    expect(div.averageMonthlyTtm, closeTo(refDiv.averageMonthlyTtm, tol), reason: '$prefix div.avgMonthlyTtm');
    expect(div.yieldOnCost, closeTo(refDiv.yieldOnCost, tol), reason: '$prefix div.yieldOnCost');
    expect(div.byYear.keys.toSet(), refDiv.byYear.keys.toSet(), reason: '$prefix div.byYear keys');
    for (final y in refDiv.byYear.keys) {
      expect(div.byYear[y], closeTo(refDiv.byYear[y]!, tol), reason: '$prefix div.byYear[$y]');
    }
    expect(div.bySecurityUuid.keys.toSet(), refDiv.bySecurityUuid.keys.toSet(), reason: '$prefix div.bySec keys');
    for (final k in refDiv.bySecurityUuid.keys) {
      expect(div.bySecurityUuid[k], closeTo(refDiv.bySecurityUuid[k]!, tol), reason: '$prefix div.bySec[$k]');
    }

    expect(feesTaxes.totalFees, closeTo(refFeesTaxes.totalFees, tol), reason: '$prefix feesTaxes.totalFees');
    expect(feesTaxes.totalTaxes, closeTo(refFeesTaxes.totalTaxes, tol), reason: '$prefix feesTaxes.totalTaxes');
    expect(feesTaxes.feesByYear.keys.toSet(), refFeesTaxes.feesByYear.keys.toSet());
    expect(feesTaxes.taxesByYear.keys.toSet(), refFeesTaxes.taxesByYear.keys.toSet());
    for (final y in refFeesTaxes.feesByYear.keys) {
      expect(feesTaxes.feesByYear[y], closeTo(refFeesTaxes.feesByYear[y]!, tol));
    }
    for (final y in refFeesTaxes.taxesByYear.keys) {
      expect(feesTaxes.taxesByYear[y], closeTo(refFeesTaxes.taxesByYear[y]!, tol));
    }

    expect(exposure.keys.toSet(), refExposure.keys.toSet(), reason: '$prefix currency exposure keys');
    for (final curr in refExposure.keys) {
      expect(exposure[curr], closeTo(refExposure[curr]!, tol), reason: '$prefix exposure[$curr]');
    }

    expect(unified.length, refUnified.length, reason: '$prefix unified tx count');
    for (int i = 0; i < refUnified.length; i++) {
      expect(unified[i].id, refUnified[i].id, reason: '$prefix unified[$i] deterministic id');
      expect(unified[i].typeLabelKey, refUnified[i].typeLabelKey, reason: '$prefix unified[$i] type');
      expect(unified[i].amountBase, closeTo(refUnified[i].amountBase, tol), reason: '$prefix unified[$i] amountBase');
      expect(unified[i].shares, closeTo(refUnified[i].shares, tol), reason: '$prefix unified[$i] shares');
      expect(unified[i].fees, closeTo(refUnified[i].fees, tol), reason: '$prefix unified[$i] fees');
      expect(unified[i].taxes, closeTo(refUnified[i].taxes, tol), reason: '$prefix unified[$i] taxes');
    }

    expect(candidate.taxonomies.length, xml.taxonomies.length, reason: '$prefix taxonomy count');
    for (int t = 0; t < refTaxReports.length; t++) {
      final taxReport = PortfolioAnalyticsEngine.computeTaxonomyReport(
        candidate,
        candidate.taxonomies[t],
        statement: stmt,
      );
      expect(taxReport.totalAssignedBase, closeTo(refTaxReports[t].totalAssignedBase, tol), reason: '$prefix tax[$t] assigned');
      expect(taxReport.unassignedBase, closeTo(refTaxReports[t].unassignedBase, tol), reason: '$prefix tax[$t] unassigned');
      expect(taxReport.totalPortfolioBase, closeTo(refTaxReports[t].totalPortfolioBase, tol), reason: '$prefix tax[$t] total');
      assertTaxonomyNodesEqual(refTaxReports[t].root, taxReport.root, '$prefix tax[$t]');
    }
  }
}

void main() {
  final fxRates = _loadGoldenFxRates();

  group('PP Desktop Golden-Corpus Parity Suite', () {
    test('01: Multi-currency buy/sell with fees, taxes, broker-embedded USD->EUR GROSS_VALUE, and EUR/USD/GBP/GBp/CHF FX', () {
      final loaded = _loadFixtureAllFormats('01_multicurrency_fx', fxRates: fxRates);
      final start = DateTime(2022, 1, 1);
      final end = DateTime(2025, 12, 31);

      // 1. Cross-format equivalence (XML vs ZIP vs Protobuf)
      _assertCrossFormatEquivalence(
        '01_multicurrency_fx',
        xml: loaded.xml,
        zip: loaded.zip,
        protobuf: loaded.protobuf,
        startDate: start,
        endDate: end,
      );

      // 2. Exact hand-derived PP Desktop reference totals
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(loaded.xml, asOfDate: end);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        loaded.xml,
        startDate: start,
        endDate: end,
      );
      final div = PortfolioAnalyticsEngine.computeDividends(
        loaded.xml,
        asOfDate: end,
        statement: stmt,
      );
      final feesTaxes = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(
        loaded.xml,
        asOfDate: end,
      );
      final exposure = PortfolioAnalyticsEngine.computeCurrencyExposure(
        loaded.xml,
        statement: stmt,
      );

      expect(stmt.usedStaticFxFallback, isFalse);

      // Cash balances at 2025-12-31 FX (USD=0.88, GBP=1.25, CHF=1.08):
      // EUR=5996.50, USD=(9670-1060.50)=8609.50*0.88=7576.36, GBP=2480*1.25=3100.00, CHF=913.20*1.08=986.256
      expect(stmt.totalCashBase, closeTo(17659.116, 1e-4));

      // Securities at 2025-12-31:
      // US=20*150*0.88=2640, UK(GBp)=100*3200*0.0125=4000, CH=40*100*1.08=4320, EU=120*65=7800
      expect(stmt.totalSecuritiesBase, closeTo(18760.0, 1e-4));
      expect(stmt.totalWealthBase, closeTo(36419.116, 1e-4));

      // Verify foreign-currency USD buy of EUR security honored broker-embedded GROSS_VALUE
      // (1060.50 USD @ broker 1.05 = 1010.00 EUR, NOT ECB 0.92 = 975.66 EUR -> 34.34 EUR proof!)
      final euPos = stmt.positions.firstWhere((p) => p.security.uuid == 'f1-sec-eu');
      expect(euPos.shares, closeTo(120.0, 1e-6));
      expect(euPos.fifoCostBasisBase, closeTo(6020.0, 1e-4)); // 5010.00 + 1010.00

      // FIFO cost basis:
      // US rem 20/30 of 3321.20 = 2214.133333, UK = 3024.0, CH = 3088.128, EU = 6020.0
      expect(stmt.totalCostBasisBase, closeTo(14346.261333, 1e-4));
      expect(stmt.totalUnrealizedGainBase, closeTo(4413.738667, 1e-4));
      // Realized gain on US sell of 60 shares: 7866.00 - (4570.00 + 1107.066667) = 2188.933333
      expect(stmt.totalRealizedGainBase, closeTo(2188.933333, 1e-4));

      // Dividends (net credited), Fees (including 10.00 EUR broker-forex fee on USD->EUR buy), Taxes
      expect(stmt.totalDividendsBase, closeTo(211.70, 1e-4));
      expect(stmt.totalFeesBase, closeTo(83.72, 1e-4));
      expect(stmt.totalTaxesBase, closeTo(205.908, 1e-4));

      // PerformanceReport: independent exact hand-derived TTWROR, annualized TTWROR, & XIRR!
      // All deposits occur on 2022-01-05..07 with zero price/FX moves, then zero external flows:
      // TTWROR = (36419.116 - 29840.0) / 29840.0 = 0.2204797587
      // Annualized (1461 days = 4.0000 years) = (1.2204797587)^0.25 - 1 = 0.05107476
      expect(perf.endWealth, closeTo(stmt.totalWealthBase, 1e-4));
      expect(perf.netExternalFlows, closeTo(29840.0, 1e-4));
      expect(perf.absoluteGain, closeTo(6579.116, 1e-4));
      expect(perf.ttwror, closeTo(6579.116 / 29840.0, 1e-4));
      expect(perf.ttwrorAnnualized, closeTo(pow(36419.116 / 29840.0, 0.25) - 1.0, 1e-4));
      expect(perf.irr, closeTo(0.051271, 1e-4));
      expect(perf.dividendsInPeriod, closeTo(211.70, 1e-4));
      expect(perf.feesInPeriod, closeTo(83.72, 1e-4));
      expect(perf.taxesInPeriod, closeTo(205.908, 1e-4));

      // Independent XIRR NPV == 0 proof!
      final irrNpv = _computeNpvAtRate(
        [
          (DateTime(2022, 1, 5), -20000.0),
          (DateTime(2022, 1, 6), -6000.0),
          (DateTime(2022, 1, 7), -3840.0),
          (DateTime(2025, 12, 31), 36419.116),
        ],
        perf.irr,
      );
      expect(irrNpv, closeTo(0.0, 1e-3), reason: 'XIRR must satisfy exact NPV == 0');

      // ReportingEngine: currency exposure merges GBp security into GBP major bucket & sums to totalWealth
      expect(exposure['EUR'], closeTo(13796.50, 1e-4));
      expect(exposure['USD'], closeTo(10216.36, 1e-4));
      expect(exposure['GBP'], closeTo(7100.00, 1e-4));
      expect(exposure['CHF'], closeTo(5306.256, 1e-4));
      expect(
        exposure.values.fold(0.0, (a, b) => a + b),
        closeTo(stmt.totalWealthBase, 1e-4),
      );
      expect(div.totalAllTime, closeTo(211.70, 1e-4));
      expect(div.trailing12Months, closeTo(211.70, 1e-4));
      expect(div.yieldOnCost, closeTo(211.70 / 14346.261333, 1e-4));
      expect(feesTaxes.totalFees, closeTo(83.72, 1e-4));
      expect(feesTaxes.totalTaxes, closeTo(205.908, 1e-4));
    });

    test('02: Stock splits (2:1, 10:1, 1:5 reverse) + pre/post-split dividends + spin-off & deliveries', () {
      final loaded = _loadFixtureAllFormats('02_splits_dividends_spinoff');
      final start = DateTime(2022, 1, 1);
      final end = DateTime(2025, 12, 31);

      // 1. Cross-format equivalence (XML vs ZIP vs Protobuf), including STOCK_SPLIT events!
      _assertCrossFormatEquivalence(
        '02_splits_dividends_spinoff',
        xml: loaded.xml,
        zip: loaded.zip,
        protobuf: loaded.protobuf,
        startDate: start,
        endDate: end,
      );

      for (final client in [loaded.xml, loaded.zip, loaded.protobuf]) {
        expect(client.findSecurityByUuid('f2-sec-split2')!.events.single.splitRatio, closeTo(2.0, 1e-9));
        expect(client.findSecurityByUuid('f2-sec-split10')!.events.single.splitRatio, closeTo(10.0, 1e-9));
        expect(client.findSecurityByUuid('f2-sec-revsplit')!.events.single.splitRatio, closeTo(0.2, 1e-9));
      }

      // 2. Exact hand-derived PP Desktop reference totals
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(loaded.xml, asOfDate: end);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        loaded.xml,
        startDate: start,
        endDate: end,
      );
      final div = PortfolioAnalyticsEngine.computeDividends(
        loaded.xml,
        asOfDate: end,
        statement: stmt,
      );

      // Cash: 10000 - 4010 - 2000 - 1000 + 120 + 160 + 50 + 4785 + 60 + 30 = 8195 EUR
      expect(stmt.totalCashBase, closeTo(8195.0, 1e-4));

      // Securities at 2025-12-31: 6000 + 7800 + 900 + 9000 + 1800 = 25500 EUR
      expect(stmt.totalSecuritiesBase, closeTo(25500.0, 1e-4));
      expect(stmt.totalWealthBase, closeTo(33695.0, 1e-4));

      // FIFO Cost Basis: 4010 + 1200 + 1000 + 10000 + 0 = 16210 EUR
      expect(stmt.totalCostBasisBase, closeTo(16210.0, 1e-4));
      expect(stmt.totalUnrealizedGainBase, closeTo(25500.0 - 16210.0, 1e-4));

      // Realized Gains: split10 sell (3985) + spinoff deliveryOutbound (550) = 4535 EUR
      expect(stmt.totalRealizedGainBase, closeTo(4535.0, 1e-4));

      // Dividends: 120 + 160 + 50 + 60 + 30 = 420 EUR; TTM (2025): 160 + 60 + 30 = 250 EUR
      expect(stmt.totalDividendsBase, closeTo(420.0, 1e-4));
      expect(div.totalAllTime, closeTo(420.0, 1e-4));
      expect(div.trailing12Months, closeTo(250.0, 1e-4));
      expect(div.yieldOnCost, closeTo(250.0 / 16210.0, 1e-4));

      // Fees: 10 + 15 = 25 EUR; Taxes: 40 + 40 = 80 EUR
      expect(stmt.totalFeesBase, closeTo(25.0, 1e-4));
      expect(stmt.totalTaxesBase, closeTo(80.0, 1e-4));

      // Exact hand-derived multi-year TTWROR across the 3 external-flow sub-periods:
      // (9990 / 10000) * (31935 / 19990) * (33695 / 31385) - 1 = 0.71341748
      final expectedTtwror = (9990.0 / 10000.0) * (31935.0 / 19990.0) * (33695.0 / 31385.0) - 1.0;
      expect(perf.netExternalFlows, closeTo(19450.0, 1e-4));
      expect(perf.absoluteGain, closeTo(14245.0, 1e-4));
      expect(perf.ttwror, closeTo(expectedTtwror, 1e-4));
      expect(perf.ttwrorAnnualized, closeTo(pow(1.0 + expectedTtwror, 0.25) - 1.0, 1e-4));

      // Exact Lifetime Accounting Conservation Identity (single currency EUR)
      expect(
        stmt.totalRealizedGainBase +
            stmt.totalUnrealizedGainBase +
            stmt.totalDividendsBase +
            stmt.totalInterestBase,
        closeTo(perf.absoluteGain, 1e-4),
      );

      // Zero-cost Spin-off day (2024-03-15) must have ZERO fake TTWROR shock!
      final spinoffDayPerf = PortfolioAnalyticsEngine.computePerformance(
        loaded.xml,
        startDate: DateTime(2024, 3, 15),
        endDate: DateTime(2024, 3, 15),
      );
      expect(spinoffDayPerf.ttwror, closeTo(0.0, 1e-6));

      // Independent XIRR NPV == 0 proof!
      final irrNpv = _computeNpvAtRate(
        [
          (DateTime(2022, 1, 5), -10000.0),
          (DateTime(2023, 1, 10), -10000.0),
          (DateTime(2025, 6, 1), 550.0),
          (DateTime(2025, 12, 31), 33695.0),
        ],
        perf.irr,
      );
      expect(irrNpv, closeTo(0.0, 1e-3));
      expect(perf.irr, closeTo(0.16661946, 1e-6));
    });

    test('03: Cross-portfolio transfers (same-day sell + transfer, chained P1->P2->P3, unreferenced account)', () {
      final loaded = _loadFixtureAllFormats('03_depot_transfers_and_unreferenced');
      final start = DateTime(2022, 1, 1);
      final end = DateTime(2025, 12, 31);

      // 1. Global cross-format equivalence (XML vs ZIP vs Protobuf)
      _assertCrossFormatEquivalence(
        '03_depot_transfers_global',
        xml: loaded.xml,
        zip: loaded.zip,
        protobuf: loaded.protobuf,
        startDate: start,
        endDate: end,
      );

      // 2. Per-portfolio scoped cross-format equivalence for P1, P2, P3!
      for (final pUuid in ['f3-port-1', 'f3-port-2', 'f3-port-3']) {
        _assertCrossFormatEquivalence(
          '03_scoped_$pUuid',
          xml: PortfolioAnalyticsEngine.createFilteredClient(loaded.xml, portfolioUuid: pUuid),
          zip: PortfolioAnalyticsEngine.createFilteredClient(loaded.zip, portfolioUuid: pUuid),
          protobuf: PortfolioAnalyticsEngine.createFilteredClient(loaded.protobuf, portfolioUuid: pUuid),
          startDate: start,
          endDate: end,
        );
      }

      // 3. Exact hand-derived global & per-portfolio FIFO + performance + unreferenced-account attribution totals!
      final globalStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(loaded.xml, asOfDate: end);
      final globalPerf = PortfolioAnalyticsEngine.computePerformance(
        loaded.xml,
        startDate: start,
        endDate: end,
      );

      expect(globalStmt.totalSecuritiesBase, closeTo(22500.0, 1e-4));
      expect(globalStmt.totalCashBase, closeTo(15160.0, 1e-4));
      expect(globalStmt.totalWealthBase, closeTo(37660.0, 1e-4));
      expect(globalStmt.totalCostBasisBase, closeTo(11500.0, 1e-4));
      expect(globalStmt.totalRealizedGainBase, closeTo(6400.0, 1e-4));
      expect(globalStmt.totalUnrealizedGainBase, closeTo(11000.0, 1e-4));
      expect(globalStmt.totalDividendsBase, closeTo(370.0, 1e-4));
      expect(globalStmt.totalTaxesBase, closeTo(110.0, 1e-4));

      // Exact global zero-subsequent-flow TTWROR, annualized TTWROR, & XIRR:
      // 20,000 -> 37,660 => TTWROR = +88.3000%, ann = 1.883^0.25 - 1 = 17.1423%, XIRR = 1.883^(365.25/1456) - 1 = 17.2057%
      expect(globalPerf.netExternalFlows, closeTo(20000.0, 1e-4));
      expect(globalPerf.absoluteGain, closeTo(17660.0, 1e-4));
      expect(globalPerf.ttwror, closeTo(0.8830, 1e-4));
      expect(globalPerf.ttwrorAnnualized, closeTo(pow(1.883, 0.25) - 1.0, 1e-4));
      expect(globalPerf.irr, closeTo(pow(1.883, 365.25 / 1456.0) - 1.0, 1e-4));

      // Per-portfolio exact FIFO lot preservation, scoped performance, & unreferenced-account attribution:
      final scopedP1 = PortfolioAnalyticsEngine.createFilteredClient(loaded.xml, portfolioUuid: 'f3-port-1');
      final scopedP2 = PortfolioAnalyticsEngine.createFilteredClient(loaded.xml, portfolioUuid: 'f3-port-2');
      final scopedP3 = PortfolioAnalyticsEngine.createFilteredClient(loaded.xml, portfolioUuid: 'f3-port-3');

      final sP1 = PortfolioAnalyticsEngine.computeStatementOfAssets(scopedP1, asOfDate: end);
      final sP2 = PortfolioAnalyticsEngine.computeStatementOfAssets(scopedP2, asOfDate: end);
      final sP3 = PortfolioAnalyticsEngine.computeStatementOfAssets(scopedP3, asOfDate: end);

      final perfP2 = PortfolioAnalyticsEngine.computePerformance(scopedP2, startDate: start, endDate: end);
      final perfP3 = PortfolioAnalyticsEngine.computePerformance(scopedP3, startDate: start, endDate: end);

      // P1: 30 shares @ 150 = 4,500 cost; realized = 4,000; dividends = 150 + 60 = 210; taxes = 30
      expect(sP1.positions.single.shares, closeTo(30.0, 1e-6));
      expect(sP1.totalCostBasisBase, closeTo(4500.0, 1e-4));
      expect(sP1.totalRealizedGainBase, closeTo(4000.0, 1e-4));
      expect(sP1.totalDividendsBase, closeTo(210.0, 1e-4));
      expect(sP1.totalTaxesBase, closeTo(30.0, 1e-4));

      // P2: 10 shares @ 150 = 1,500 cost; realized = 0; dividends = 20; taxes = 10
      // Scoped P2 TTWROR = 1.01 * 0.995 * (250/200) - 1 = +25.61875%; absoluteGain = +510 EUR
      expect(sP2.positions.single.shares, closeTo(10.0, 1e-6));
      expect(sP2.totalCostBasisBase, closeTo(1500.0, 1e-4));
      expect(sP2.totalRealizedGainBase, closeTo(0.0, 1e-6));
      expect(sP2.totalDividendsBase, closeTo(20.0, 1e-4));
      expect(sP2.totalTaxesBase, closeTo(10.0, 1e-4));
      expect(perfP2.absoluteGain, closeTo(510.0, 1e-4));
      expect(perfP2.ttwror, closeTo(1.01 * 0.995 * 1.25 - 1.0, 1e-4));

      // P3 (no reference account!): 50 shares (40 @ 100 + 10 @ 150 = 5,500 cost); realized = 2,400; dividends = 140; taxes = 70
      // Scoped P3 TTWROR matches P2 identically (+25.61875%) despite P3 selling 20 shares mid-way; absoluteGain = +2,970 EUR!
      expect(sP3.positions.single.shares, closeTo(50.0, 1e-6));
      expect(sP3.totalCostBasisBase, closeTo(5500.0, 1e-4));
      expect(sP3.totalRealizedGainBase, closeTo(2400.0, 1e-4));
      expect(sP3.totalDividendsBase, closeTo(140.0, 1e-4));
      expect(sP3.totalTaxesBase, closeTo(70.0, 1e-4));
      expect(perfP3.absoluteGain, closeTo(2970.0, 1e-4));
      expect(perfP3.ttwror, closeTo(1.01 * 0.995 * 1.25 - 1.0, 1e-4));

      // Exact partition conservation across P1 + P2 + P3 == Global!
      expect(
        sP1.positions.single.shares + sP2.positions.single.shares + sP3.positions.single.shares,
        closeTo(globalStmt.positions.single.shares, 1e-6),
      );
      expect(
        sP1.totalCostBasisBase + sP2.totalCostBasisBase + sP3.totalCostBasisBase,
        closeTo(globalStmt.totalCostBasisBase, 1e-4),
      );
      expect(
        sP1.totalRealizedGainBase + sP2.totalRealizedGainBase + sP3.totalRealizedGainBase,
        closeTo(globalStmt.totalRealizedGainBase, 1e-4),
      );
      expect(
        sP1.totalDividendsBase + sP2.totalDividendsBase + sP3.totalDividendsBase,
        closeTo(globalStmt.totalDividendsBase, 1e-4),
      );
      expect(
        sP1.totalTaxesBase + sP2.totalTaxesBase + sP3.totalTaxesBase,
        closeTo(globalStmt.totalTaxesBase, 1e-4),
      );
    });

    test('04: Margin (negative cash, interest charges) and short positions + partial covers (with undiluted long YoC)', () {
      final loaded = _loadFixtureAllFormats('04_margin_interest_and_shorts');
      final start = DateTime(2023, 1, 1);
      final end = DateTime(2025, 12, 31);

      // 1. Cross-format equivalence (XML vs ZIP vs Protobuf)
      _assertCrossFormatEquivalence(
        '04_margin_interest_and_shorts',
        xml: loaded.xml,
        zip: loaded.zip,
        protobuf: loaded.protobuf,
        startDate: start,
        endDate: end,
      );

      // 2. Exact hand-derived PP Desktop reference totals
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(loaded.xml, asOfDate: end);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        loaded.xml,
        startDate: start,
        endDate: end,
      );
      final div = PortfolioAnalyticsEngine.computeDividends(
        loaded.xml,
        asOfDate: end,
        statement: stmt,
      );

      // Negative margin cash: -5,535 EUR
      expect(stmt.totalCashBase, closeTo(-5535.0, 1e-4));

      final longPos = stmt.positions.firstWhere((p) => p.security.uuid == 'f4-sec-long');
      final shortPos = stmt.positions.firstWhere((p) => p.security.uuid == 'f4-sec-short');

      expect(longPos.shares, closeTo(150.0, 1e-6));
      expect(longPos.marketValueBase, closeTo(19500.0, 1e-4));
      expect(longPos.fifoCostBasisBase, closeTo(15015.0, 1e-4));
      expect(longPos.unrealizedGainBase, closeTo(4485.0, 1e-4));

      expect(shortPos.shares, closeTo(-30.0, 1e-6));
      expect(shortPos.marketValueBase, closeTo(-1950.0, 1e-4));
      expect(shortPos.fifoCostBasisBase, closeTo(-2397.0, 1e-4));
      expect(shortPos.unrealizedGainBase, closeTo(447.0, 1e-4));
      expect(shortPos.realizedGainBase, closeTo(1083.0, 1e-4));

      expect(stmt.totalSecuritiesBase, closeTo(17550.0, 1e-4));
      expect(stmt.totalWealthBase, closeTo(12015.0, 1e-4));
      // Gross deployed cost basis = |15015| + |-2397| = 17,412 EUR (long + short never cancel!)
      expect(stmt.totalCostBasisBase, closeTo(17412.0, 1e-4));
      expect(stmt.totalUnrealizedGainBase, closeTo(4932.0, 1e-4));
      expect(stmt.totalRealizedGainBase, closeTo(1083.0, 1e-4));
      expect(stmt.totalDividendsBase, closeTo(300.0, 1e-4));
      expect(stmt.totalInterestBase, closeTo(-300.0, 1e-4));
      expect(stmt.totalFeesBase, closeTo(35.0, 1e-4));
      expect(stmt.totalTaxesBase, closeTo(45.0, 1e-4));

      // Golden bugfix assertion: yieldOnCost MUST divide held long dividends strictly by
      // long FIFO cost basis (300 / 15015 = 1.9980%), NOT diluted by short liabilities (17412)!
      expect(div.totalAllTime, closeTo(0.0, 1e-4));
      expect(div.yieldOnCost, closeTo(300.0 / 15015.0, 1e-5));

      // Exact hand-derived multi-year leveraged TTWROR across the withdrawal:
      // (14445 / 10000) * (12015 / 10445) - 1 = +66.162446%
      final expectedFullTtwror = (14445.0 / 10000.0) * (12015.0 / 10445.0) - 1.0;
      expect(perf.netExternalFlows, closeTo(6000.0, 1e-4));
      expect(perf.absoluteGain, closeTo(6015.0, 1e-4));
      expect(perf.ttwror, closeTo(expectedFullTtwror, 1e-4));
      expect(
        perf.ttwrorAnnualized,
        closeTo(pow(1.0 + expectedFullTtwror, 365.25 / 1096.0) - 1.0, 1e-4),
      );
      expect(
        stmt.totalRealizedGainBase +
            stmt.totalUnrealizedGainBase +
            stmt.totalDividendsBase +
            stmt.totalInterestBase,
        closeTo(perf.absoluteGain, 1e-4),
      );
      expect(perf.interestInPeriod, closeTo(-300.0, 1e-4));
      expect(perf.feesInPeriod, closeTo(35.0, 1e-4));
      expect(perf.taxesInPeriod, closeTo(45.0, 1e-4));

      // Pre-withdrawal leveraged period (2023-01-10 to 2025-06-30): 10,000 -> 14,445 = +44.45%!
      final preWithdrawalPerf = PortfolioAnalyticsEngine.computePerformance(
        loaded.xml,
        startDate: DateTime(2023, 1, 10),
        endDate: DateTime(2025, 6, 30),
      );
      expect(preWithdrawalPerf.endWealth, closeTo(14445.0, 1e-4));
      expect(preWithdrawalPerf.ttwror, closeTo(0.4445, 1e-4));

      // Independent XIRR NPV == 0 proof!
      final irrNpv = _computeNpvAtRate(
        [
          (DateTime(2023, 1, 10), -10000.0),
          (DateTime(2025, 7, 1), 4000.0),
          (DateTime(2025, 12, 31), 12015.0),
        ],
        perf.irr,
      );
      expect(irrNpv, closeTo(0.0, 1e-3));
      expect(perf.irr, closeTo(0.18007527, 1e-6));

      // Golden bugfix assertion: Taxonomy conservation under margin debt (negative unassigned cash)
      // totalAssigned (19,500 LongETF) + unassigned (-1,950 short - 5,535 margin cash = -7,485) == 12,015!
      final marginTax = Taxonomy(
        id: 'f4-tax-margin',
        name: 'Long Only Allocation',
        root: Classification(
          id: 'f4-tax-root',
          name: 'Root',
          weight: 10000,
          children: [
            Classification(
              id: 'f4-tax-eq',
              name: 'Long Equity',
              weight: 10000,
              assignments: [
                ClassificationAssignment(
                  vehicleType: InvestmentVehicleType.security,
                  vehicleUuid: 'f4-sec-long',
                  weight: 10000,
                ),
              ],
            ),
          ],
        ),
      );
      final marginTaxReport = PortfolioAnalyticsEngine.computeTaxonomyReport(
        loaded.xml,
        marginTax,
        statement: stmt,
      );
      expect(marginTaxReport.totalAssignedBase, closeTo(19500.0, 1e-4));
      expect(marginTaxReport.unassignedBase, closeTo(-7485.0, 1e-4));
      expect(
        marginTaxReport.totalAssignedBase + marginTaxReport.unassignedBase,
        closeTo(stmt.totalWealthBase, 1e-4),
      );
    });

    test('05: Multi-level Kommer-style taxonomies with partial security/account weights & rebalancing', () {
      final loaded = _loadFixtureAllFormats('05_taxonomies_multilevel_partial');
      final start = DateTime(2022, 1, 1);
      final end = DateTime(2025, 12, 31);

      // 1. Cross-format equivalence (XML vs ZIP vs Protobuf)
      _assertCrossFormatEquivalence(
        '05_taxonomies_multilevel_partial',
        xml: loaded.xml,
        zip: loaded.zip,
        protobuf: loaded.protobuf,
        startDate: start,
        endDate: end,
      );

      // 2. Exact hand-derived taxonomy allocation & rebalancing math
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(loaded.xml, asOfDate: end);
      expect(stmt.totalCashBase, closeTo(6500.0, 1e-4));
      expect(stmt.totalSecuritiesBase, closeTo(22200.0, 1e-4)); // 4200 + 10000 + 5000 + 3000
      expect(stmt.totalWealthBase, closeTo(28700.0, 1e-4));

      final taxAa = loaded.xml.findTaxonomyById('f5-tax-aa')!;
      final reportAa = PortfolioAnalyticsEngine.computeTaxonomyReport(
        loaded.xml,
        taxAa,
        statement: stmt,
      );
      expect(reportAa.totalAssignedBase, closeTo(24400.0, 1e-4));
      expect(reportAa.unassignedBase, closeTo(4300.0, 1e-4));
      expect(reportAa.totalAssignedBase + reportAa.unassignedBase, closeTo(stmt.totalWealthBase, 1e-4));

      final riskFree = reportAa.root.children[0];
      final risky = reportAa.root.children[1];
      expect(riskFree.classification.name, 'Risk-Free');
      expect(riskFree.actualValueBase, closeTo(9400.0, 1e-4)); // 5200 + 4200
      expect(riskFree.targetWeightRatio, closeTo(0.30, 1e-6));
      expect(riskFree.targetValueBase, closeTo(24400.0 * 0.30, 1e-4)); // 7,320
      expect(riskFree.rebalanceDeltaBase, closeTo(7320.0 - 9400.0, 1e-4)); // -2,080

      expect(risky.classification.name, 'Risky');
      expect(risky.actualValueBase, closeTo(15000.0, 1e-4)); // 6500 + 3500 + 5000
      expect(risky.targetWeightRatio, closeTo(0.70, 1e-6));
      expect(risky.targetValueBase, closeTo(24400.0 * 0.70, 1e-4)); // 17,080

      final dev = risky.children[0];
      final em = risky.children[1];
      final na = dev.children[0];
      final eu = dev.children[1];

      expect(dev.actualValueBase, closeTo(10000.0, 1e-4));
      expect(dev.targetWeightRatio, closeTo(0.49, 1e-6));
      expect(na.actualValueBase, closeTo(6500.0, 1e-4));
      expect(na.targetWeightRatio, closeTo(0.294, 1e-6));
      expect(na.targetValueBase, closeTo(24400.0 * 0.294, 1e-4));
      expect(eu.actualValueBase, closeTo(3500.0, 1e-4));
      expect(eu.targetWeightRatio, closeTo(0.196, 1e-6));
      expect(eu.targetValueBase, closeTo(24400.0 * 0.196, 1e-4));
      expect(em.actualValueBase, closeTo(5000.0, 1e-4));
      expect(em.targetWeightRatio, closeTo(0.21, 1e-6));

      final leafTargetsSum = riskFree.targetWeightRatio +
          na.targetWeightRatio +
          eu.targetWeightRatio +
          em.targetWeightRatio;
      final leafDeltasSum = riskFree.rebalanceDeltaBase +
          na.rebalanceDeltaBase +
          eu.rebalanceDeltaBase +
          em.rebalanceDeltaBase;
      expect(leafTargetsSum, closeTo(1.0, 1e-6));
      expect(leafDeltasSum, closeTo(0.0, 1e-4));

      final plan = PortfolioAnalyticsEngine.computeCashFlowRebalance(reportAa, 3000.0);
      expect(
        plan.items.fold(0.0, (s, item) => s + item.buyAmountBase),
        closeTo(3000.0, 1e-4),
      );

      // Taxonomy 2: Unnormalized Desktop default siblings (4 x 10000 = 400%) + root weight 0 -> 25% each!
      final taxUnnorm = loaded.xml.findTaxonomyById('f5-tax-unnorm')!;
      final reportUnnorm = PortfolioAnalyticsEngine.computeTaxonomyReport(
        loaded.xml,
        taxUnnorm,
        statement: stmt,
      );
      expect(reportUnnorm.root.targetWeightRatio, closeTo(1.0, 1e-6));
      expect(reportUnnorm.totalAssignedBase, closeTo(22200.0, 1e-4));
      expect(reportUnnorm.unassignedBase, closeTo(6500.0, 1e-4));
      for (final child in reportUnnorm.root.children) {
        expect(child.targetWeightRatio, closeTo(0.25, 1e-6));
        expect(child.targetValueBase, closeTo(5550.0, 1e-4));
      }
    });

    test('06: Official PP Desktop kommer.xml cross-format parity (XML vs ZIP vs Protobuf) & structural invariants', () {
      final xmlBytes = File('test/fixtures/kommer.xml').readAsBytesSync();
      final xmlDecoded = PortfolioXmlCodec.decodeBytes(xmlBytes);
      expect(xmlDecoded.format, PortfolioFileFormat.xml);

      final zipBytes = PortfolioXmlCodec.encodeBytes(
        xmlDecoded.client,
        format: PortfolioFileFormat.zip,
      );
      final pbBytes = PortfolioXmlCodec.encodeBytes(
        xmlDecoded.client,
        format: PortfolioFileFormat.protobuf,
      );
      final zipDecoded = PortfolioXmlCodec.decodeBytes(zipBytes);
      final pbDecoded = PortfolioXmlCodec.decodeBytes(pbBytes);

      expect(zipDecoded.format, PortfolioFileFormat.zip);
      expect(pbDecoded.format, PortfolioFileFormat.protobuf);

      final asOf = DateTime(2024, 5, 21);
      _assertCrossFormatEquivalence(
        'kommer_official',
        xml: xmlDecoded.client,
        zip: zipDecoded.client,
        protobuf: pbDecoded.client,
        startDate: DateTime(2019, 1, 1),
        endDate: asOf,
      );

      // Verify concrete structural & financial invariants on official kommer.xml
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(xmlDecoded.client, asOfDate: asOf);
      final exposure = PortfolioAnalyticsEngine.computeCurrencyExposure(xmlDecoded.client, statement: stmt);
      final aaTax = xmlDecoded.client.findTaxonomyById('assetallocation')!;
      final aaReport = PortfolioAnalyticsEngine.computeTaxonomyReport(
        xmlDecoded.client,
        aaTax,
        statement: stmt,
      );

      expect(xmlDecoded.client.portfolios.length, 2);
      expect(stmt.totalSecuritiesBase, greaterThan(10000.0));
      expect(exposure.values.fold(0.0, (a, b) => a + b), closeTo(stmt.totalWealthBase, 1e-4));
      expect(aaReport.totalAssignedBase + aaReport.unassignedBase, closeTo(stmt.totalWealthBase, 1e-4));
      // Asset Allocation root splits 30% Risk-Free / 70% Risk-Based (with 6 children summing to 100%)
      final rfNode = aaReport.root.children.firstWhere((c) => c.classification.name.contains('RiskFree'));
      final rbNode = aaReport.root.children.firstWhere((c) => c.classification.name.contains('RiskBased'));
      expect(rfNode.targetWeightRatio, closeTo(0.30, 1e-6));
      expect(rbNode.targetWeightRatio, closeTo(0.70, 1e-6));
      expect(
        rbNode.children.fold(0.0, (s, c) => s + c.targetWeightRatio),
        closeTo(0.70, 1e-6),
      );
    });
  });
}
