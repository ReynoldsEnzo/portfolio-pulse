import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';
import '../../core/l10n/l10n_ext.dart';
import '../models/portfolio_models.dart';

part 'analytics/analytics_models.dart';
part 'analytics/statement_engine.dart';
part 'analytics/performance_engine.dart';
part 'analytics/reporting_engine.dart';
part 'analytics/risk_metrics_engine.dart';
part 'analytics/envelope_filter.dart';
part 'analytics/fire_and_forecast_engine.dart';

class PortfolioAnalyticsEngine {
  /// Determines earliest activity date in the client.
  static DateTime getFirstActivityDate(PortfolioClient client, DateTime fallback) {
    DateTime? earliest;
    int earliestKey = 1 << 30;
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        final k = _dayKey(tx.date);
        if (earliest == null || k < earliestKey) {
          earliest = tx.date;
          earliestKey = k;
        }
      }
    }
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        final k = _dayKey(tx.date);
        if (earliest == null || k < earliestKey) {
          earliest = tx.date;
          earliestKey = k;
        }
      }
    }
    if (earliest == null) return _dayOnly(fallback);
    return _dayOnly(earliest);
  }

  static DateTime resolvePeriodStart(
    PortfolioClient client,
    ReportingPeriod period,
    DateTime endDate, {
    DateTime? customStartDate,
  }) {
    final end = _dayOnly(endDate);
    final first = getFirstActivityDate(client, end);
    DateTime candidate;
    switch (period) {
      case ReportingPeriod.p1M:
        candidate = _subtractMonths(end, 1);
      case ReportingPeriod.p3M:
        candidate = _subtractMonths(end, 3);
      case ReportingPeriod.p6M:
        candidate = _subtractMonths(end, 6);
      case ReportingPeriod.ytd:
        candidate = DateTime(end.year, 1, 1);
      case ReportingPeriod.p1Y:
        candidate = _subtractMonths(end, 12);
      case ReportingPeriod.p3Y:
        candidate = _subtractMonths(end, 36);
      case ReportingPeriod.p5Y:
        candidate = _subtractMonths(end, 60);
      case ReportingPeriod.max:
        return first;
      case ReportingPeriod.custom:
        if (customStartDate != null) {
          final d = _dayOnly(customStartDate);
          return d.isAfter(end) ? end : d;
        }
        return first;
    }
    return candidate.isBefore(first) ? first : candidate;
  }


  static StatementOfAssets computeStatementOfAssets(
    PortfolioClient client, {
    DateTime? asOfDate,
  }) =>
      _StatementEngine.computeStatementOfAssets(client, asOfDate: asOfDate);

  static PerformanceReport computePerformance(
    PortfolioClient client, {
    required DateTime startDate,
    DateTime? endDate,
    double riskFreeRate = 0.03,
  }) =>
      _PerformanceEngine.computePerformance(
        client,
        startDate: startDate,
        endDate: endDate,
        riskFreeRate: riskFreeRate,
      );

  static DividendAnalytics computeDividends(
    PortfolioClient client, {
    DateTime? asOfDate,
    StatementOfAssets? statement,
  }) =>
      _ReportingEngine.computeDividends(
        client,
        asOfDate: asOfDate,
        statement: statement,
      );

  static TaxonomyReport computeTaxonomyReport(
    PortfolioClient client,
    Taxonomy taxonomy, {
    StatementOfAssets? statement,
  }) =>
      _ReportingEngine.computeTaxonomyReport(
        client,
        taxonomy,
        statement: statement,
      );

  static List<UnifiedTransaction> buildUnifiedTransactions(PortfolioClient client) =>
      _ReportingEngine.buildUnifiedTransactions(client);

  static List<UnifiedTransaction> buildScopedUnifiedTransactions(
    PortfolioClient client, {
    String? portfolioUuid,
    String? accountUuid,
  }) =>
      _ReportingEngine.buildScopedUnifiedTransactions(
        client,
        portfolioUuid: portfolioUuid,
        accountUuid: accountUuid,
      );

  static UnifiedTransaction? resolveCanonicalTransaction(
    PortfolioClient client,
    UnifiedTransaction tx,
  ) =>
      _ReportingEngine.resolveCanonicalTransaction(client, tx);

  static bool isSyntheticEnvelopeAccountUuid(String uuid) =>
      _EnvelopeFilterEngine.isSyntheticEnvelopeAccountUuid(uuid);

  static bool isInTransitCashAccountUuid(String uuid) =>
      uuid.startsWith('__in_transit_cash_');

  static double _solveIrr(List<(DateTime, double)> cashFlows) =>
      _RiskMetricsEngine._solveIrr(cashFlows);

  static double? _solveIrrLogRate(List<(DateTime, double)> cashFlows) =>
      _RiskMetricsEngine._solveIrrLogRate(cashFlows);

  static double _computeAnnualizedVolatility(
    List<double> dailyReturns, {
    double periodsPerYear = 252.0,
  }) =>
      _RiskMetricsEngine._computeAnnualizedVolatility(
        dailyReturns,
        periodsPerYear: periodsPerYear,
      );

  static (double, double) _computeSharpeAndSortino(
    List<double> dailyReturns, {
    required double annualizedVolatility,
    double riskFreeRate = 0.03,
    double periodsPerYear = 252.0,
  }) =>
      _RiskMetricsEngine._computeSharpeAndSortino(
        dailyReturns,
        annualizedVolatility: annualizedVolatility,
        riskFreeRate: riskFreeRate,
        periodsPerYear: periodsPerYear,
      );

  static List<double> computeBenchmarkCumulativeReturns({
    required List<DateTime> dates,
    Security? security,
    double? constantAnnualRate,
    PortfolioClient? client,
  }) =>
      _RiskMetricsEngine.computeBenchmarkCumulativeReturns(
        dates: dates,
        security: security,
        constantAnnualRate: constantAnnualRate,
        client: client,
      );

  static Map<String, double> computeCurrencyExposure(
    PortfolioClient client, {
    StatementOfAssets? statement,
  }) =>
      _RiskMetricsEngine.computeCurrencyExposure(
        client,
        statement: statement,
      );

  static ({List<Security> securities, List<List<double>> matrix}) computeCorrelationMatrix(
    PortfolioClient client, {
    StatementOfAssets? statement,
    int maxAssets = 6,
    DateTime? asOfDate,
  }) =>
      _RiskMetricsEngine.computeCorrelationMatrix(
        client,
        statement: statement,
        maxAssets: maxAssets,
        asOfDate: asOfDate,
      );

  static ({
    Map<int, double> feesByYear,
    Map<int, double> taxesByYear,
    double totalFees,
    double totalTaxes,
  }) computeFeesAndTaxesByYear(PortfolioClient client, {DateTime? asOfDate}) =>
      _RiskMetricsEngine.computeFeesAndTaxesByYear(client, asOfDate: asOfDate);

  static PortfolioClient createFilteredClient(
    PortfolioClient client, {
    String? portfolioUuid,
    String? accountUuid,
  }) =>
      _EnvelopeFilterEngine.createFilteredClient(
        client,
        portfolioUuid: portfolioUuid,
        accountUuid: accountUuid,
      );

  static CashFlowRebalancePlan computeCashFlowRebalance(
    TaxonomyReport report,
    double cashToInvest,
  ) =>
      _FireAndForecastEngine.computeCashFlowRebalance(
        report,
        cashToInvest,
      );

  static double estimateAverageMonthlySavings(
    PortfolioClient client, {
    DateTime? asOfDate,
  }) =>
      _FireAndForecastEngine.estimateAverageMonthlySavings(
        client,
        asOfDate: asOfDate,
      );

  static FireProjectionReport computeFireProjection({
    required double currentWealth,
    required double monthlyContribution,
    required double expectedAnnualReturn,
    required int horizonYears,
    required double targetMonthlyPassiveIncome,
    double safeWithdrawalRate = 0.04,
    double annualInflationRate = 0.0,
    double withdrawalTaxRate = 0.0,
  }) =>
      _FireAndForecastEngine.computeFireProjection(
        currentWealth: currentWealth,
        monthlyContribution: monthlyContribution,
        expectedAnnualReturn: expectedAnnualReturn,
        horizonYears: horizonYears,
        targetMonthlyPassiveIncome: targetMonthlyPassiveIncome,
        safeWithdrawalRate: safeWithdrawalRate,
        annualInflationRate: annualInflationRate,
        withdrawalTaxRate: withdrawalTaxRate,
      );

  static DividendForecastReport computeDividendForecast(
    PortfolioClient client, {
    DateTime? asOfDate,
    StatementOfAssets? statement,
  }) =>
      _FireAndForecastEngine.computeDividendForecast(
        client,
        asOfDate: asOfDate,
        statement: statement,
      );

  /// Internal marker on synthetic offsetting sweep transactions injected by
  /// [_EnvelopeFilterEngine] so dividends/taxes on shared or secondary accounts
  /// are reflected in TTWROR, IRR, and absolute gain without inflating cash balances.
  static const String _envelopeDividendSweepSource = '__envelope_dividend_sweep__';

  /// Maximum calendar-day gap for a quote to be considered a fresh 24h / prior-session move.
  static const int _maxDailyChangeStaleDays = 7;

  static (double, DateTime, bool) _previousCloseBefore(Security sec, DateTime asOfDate) {
    final target = _dayOnly(asOfDate);
    DateTime? latestDate;
    final double latestPrice = sec.getPriceOn(target);

    // Find the date of the latest quote <= target
    for (int i = sec.prices.length - 1; i >= 0; i--) {
      final d = _dayOnly(sec.prices[i].date);
      if (!d.isAfter(target)) {
        latestDate = d;
        break;
      }
    }
    if (sec.latest != null) {
      final ld = _dayOnly(sec.latest!.date);
      if (!ld.isAfter(target) && (latestDate == null || ld.isAfter(latestDate))) {
        latestDate = ld;
      }
    }

    if (latestDate == null) return (latestPrice, target, false);
    if (_calendarDaysBetween(latestDate, target) > _maxDailyChangeStaleDays) {
      return (latestPrice, latestDate, false);
    }

    // Find the most recent historical price strictly before latestDate
    for (int i = sec.prices.length - 1; i >= 0; i--) {
      final d = _dayOnly(sec.prices[i].date);
      if (d.isBefore(latestDate)) {
        final isFresh = _calendarDaysBetween(d, latestDate) <= _maxDailyChangeStaleDays;
        return (sec.prices[i].value, d, isFresh);
      }
    }
    return (latestPrice, latestDate, false);
  }

  static DateTime _dayOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);
  static int _dayKey(DateTime dt) => dt.year * 10000 + dt.month * 100 + dt.day;

  /// Subtracts [months] calendar months from [date], clamping the day of month
  /// to the last valid day of the target month (e.g. Mar 31 - 1M -> Feb 28/29,
  /// Feb 29 - 1Y -> Feb 28) instead of overflowing into the next month.
  static DateTime _subtractMonths(DateTime date, int months) {
    final totalMonths = date.year * 12 + (date.month - 1) - months;
    final targetYear = totalMonths ~/ 12;
    final targetMonth = (totalMonths % 12) + 1;
    final lastDayOfTargetMonth = DateTime(targetYear, targetMonth + 1, 0).day;
    final clampedDay = min(date.day, lastDayOfTargetMonth);
    return DateTime(targetYear, targetMonth, clampedDay);
  }

  /// DST-safe calendar day difference (strictly UTC, never loses a day on spring-forward).
  static int _calendarDaysBetween(DateTime start, DateTime end) {
    final s = DateTime.utc(start.year, start.month, start.day);
    final e = DateTime.utc(end.year, end.month, end.day);
    return e.difference(s).inDays;
  }

  /// Converts a transaction amount to [client.baseCurrency], honoring broker-embedded
  /// `GROSS_VALUE` forex units when present.
  ///
  /// Note on Portfolio Performance `exchangeRate` direction:
  /// In PP, `exchangeRate = txCurrency / forexCurrency` (so `forexAmount = amount / exchangeRate`).
  static double _txAmountInBase(
    PortfolioClient client,
    double amount,
    String currencyCode,
    DateTime date,
    List<TransactionUnit> units, {
    void Function(String currency)? onFallbackCurrency,
  }) {
    final rawBase = client.baseCurrency.trim();
    final rawTxCurr = currencyCode.trim();
    if (rawTxCurr.isEmpty || rawTxCurr == rawBase) return amount;
    final baseUnit = PortfolioClient.resolveCurrencyUnit(rawBase);

    for (final u in units) {
      if (u.type != TransactionUnitType.grossValue) continue;
      if (u.currencyCode.trim().isNotEmpty &&
          !PortfolioClient.isSameCurrencyUnit(u.currencyCode, rawTxCurr)) {
        continue;
      }
      final forexRaw = u.forexCurrencyCode?.trim();
      if (forexRaw != null && forexRaw.isNotEmpty) {
        final forexUnit = PortfolioClient.resolveCurrencyUnit(forexRaw);
        if (forexUnit.major == baseUnit.major) {
          final forexToBaseScale = baseUnit.divisor / forexUnit.divisor;
          if (u.forexAmount != null && u.forexAmount! > 1e-9 && u.amount > 1e-9) {
            return amount * (u.forexAmount! / u.amount) * forexToBaseScale;
          }
          if (u.exchangeRate != null && u.exchangeRate! > 1e-9) {
            return (amount / u.exchangeRate!) * forexToBaseScale;
          }
        }
      }
    }

    final info = client.getExchangeRateInfo(rawTxCurr, rawBase, date);
    if (info.isFallback) {
      onFallbackCurrency?.call(PortfolioClient.resolveCurrencyUnit(rawTxCurr).major);
    }
    return amount * info.rate;
  }

  /// Converts a portfolio transaction's gross value (`tx.grossValue`) into the
  /// security's own native currency (`sec.currencyCode`) on `tx.date`, honoring
  /// broker-embedded `GROSS_VALUE` forex units when present so unquoted foreign
  /// securities preserve their true native execution price and reflect subsequent FX moves.
  static double? _txGrossInSecurityCurrency(
    PortfolioClient client,
    PortfolioTransaction tx,
    Security? sec, {
    void Function(String currency)? onFallbackCurrency,
  }) {
    if (sec == null) return null;
    final grossNative = tx.grossValue;
    if (grossNative <= 1e-9) return null;
    final rawTxCurr = tx.currencyCode.trim();
    final rawSecCurr = sec.currencyCode.trim();
    if (rawTxCurr.isEmpty || rawSecCurr.isEmpty) return grossNative;
    if (PortfolioClient.isSameCurrencyUnit(rawTxCurr, rawSecCurr)) {
      return grossNative;
    }

    final secUnit = PortfolioClient.resolveCurrencyUnit(rawSecCurr);
    for (final u in tx.units) {
      if (u.type != TransactionUnitType.grossValue) continue;
      if (u.currencyCode.trim().isNotEmpty &&
          !PortfolioClient.isSameCurrencyUnit(u.currencyCode, rawTxCurr)) {
        continue;
      }
      final forexRaw = u.forexCurrencyCode?.trim();
      if (forexRaw != null && forexRaw.isNotEmpty) {
        final forexUnit = PortfolioClient.resolveCurrencyUnit(forexRaw);
        if (forexUnit.major == secUnit.major) {
          final forexToSecScale = secUnit.divisor / forexUnit.divisor;
          if (u.forexAmount != null && u.forexAmount! > 1e-9 && u.amount > 1e-9) {
            return grossNative * (u.forexAmount! / u.amount) * forexToSecScale;
          }
          if (u.exchangeRate != null && u.exchangeRate! > 1e-9) {
            return (grossNative / u.exchangeRate!) * forexToSecScale;
          }
        }
      }
    }

    final info = client.getExchangeRateInfo(rawTxCurr, rawSecCurr, tx.date);
    if (info.isFallback) {
      final txMajor = PortfolioClient.resolveCurrencyUnit(rawTxCurr).major;
      final baseMajor = PortfolioClient.resolveCurrencyUnit(client.baseCurrency).major;
      onFallbackCurrency?.call(txMajor == baseMajor ? secUnit.major : txMajor);
    }
    return grossNative * info.rate;
  }

  /// Pairs internal portfolio transfers across [client] (both explicit crossEntry links
  /// and unmatched same-security/same-shares transfers within 30 calendar days) so
  /// performance, statements, savings estimation, and envelope transfer attribution
  /// all agree on internal vs cross-envelope transfers.
  static ({
    Set<String> pairedTxUuids,
    List<({Portfolio outPort, PortfolioTransaction outTx, Portfolio inPort, PortfolioTransaction inTx})>
        pairs,
  }) _pairInternalPortfolioTransfers(PortfolioClient client) {
    final pairedTxUuids = <String>{};
    final pairs =
        <({Portfolio outPort, PortfolioTransaction outTx, Portfolio inPort, PortfolioTransaction inTx})>[];
    if (client.portfolios.length < 2) {
      return (pairedTxUuids: pairedTxUuids, pairs: pairs);
    }

    final portInByUuid = <String, (Portfolio port, PortfolioTransaction tx)>{};
    final unmatchedOuts = <(Portfolio port, PortfolioTransaction tx)>[];
    final unmatchedIns = <(Portfolio port, PortfolioTransaction tx)>[];
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        if (tx.type == PortfolioTransactionType.transferIn) {
          portInByUuid[tx.uuid] = (port, tx);
        }
      }
    }

    void registerPair(
      Portfolio outPort,
      PortfolioTransaction outTx,
      Portfolio inPort,
      PortfolioTransaction inTx,
    ) {
      pairedTxUuids.add(outTx.uuid);
      pairedTxUuids.add(inTx.uuid);
      pairs.add((outPort: outPort, outTx: outTx, inPort: inPort, inTx: inTx));
    }

    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        if (tx.type == PortfolioTransactionType.transferOut) {
          final toTxUuid = tx.crossEntry?.portfolioToTxUuid;
          final target = toTxUuid != null ? portInByUuid[toTxUuid] : null;
          if (target != null && target.$1.uuid != port.uuid) {
            registerPair(port, tx, target.$1, target.$2);
          } else {
            unmatchedOuts.add((port, tx));
          }
        }
      }
    }
    for (final entry in portInByUuid.values) {
      if (!pairedTxUuids.contains(entry.$2.uuid)) {
        unmatchedIns.add(entry);
      }
    }
    unmatchedOuts.sort((a, b) => a.$2.date.compareTo(b.$2.date));
    unmatchedIns.sort((a, b) => a.$2.date.compareTo(b.$2.date));
    // Group unmatched inbound transfers by securityUuid so pairing stays O(U)
    // instead of scanning all unmatched transfers quadratically.
    final unmatchedInsBySec = <String, List<int>>{};
    for (int i = 0; i < unmatchedIns.length; i++) {
      unmatchedInsBySec.putIfAbsent(unmatchedIns[i].$2.securityUuid, () => []).add(i);
    }
    final usedIns = <int>{};
    for (final (outPort, outTx) in unmatchedOuts) {
      final candidates = unmatchedInsBySec[outTx.securityUuid];
      if (candidates == null) continue;
      int bestIdx = -1;
      int bestScore = 1 << 30;
      for (final i in candidates) {
        if (usedIns.contains(i)) continue;
        final (inPort, inTx) = unmatchedIns[i];
        if (inPort.uuid == outPort.uuid) continue;
        if ((inTx.shares - outTx.shares).abs() > 1e-6) continue;
        final deltaDays = _calendarDaysBetween(outTx.date, inTx.date);
        if (deltaDays.abs() > 30) continue;
        final score = deltaDays >= 0 ? deltaDays : 100 + deltaDays.abs();
        if (score < bestScore) {
          bestScore = score;
          bestIdx = i;
        }
      }
      if (bestIdx >= 0) {
        usedIns.add(bestIdx);
        registerPair(outPort, outTx, unmatchedIns[bestIdx].$1, unmatchedIns[bestIdx].$2);
      }
    }

    return (pairedTxUuids: pairedTxUuids, pairs: pairs);
  }

  /// Builds cumulative per-security share timelines and dividend payout day indices
  /// so both `computeDividends` and `computeDividendForecast` scale per-depot or
  /// multi-tranche dividends by total client shares on payout date (preventing Kx
  /// forecast/YoC multiplication across K portfolios while preserving ex-date scaling).
  static double Function(String secUuid, DateTime txDay, AccountTransaction tx)
      _buildDividendPastSharesResolver(PortfolioClient client) {
    final rawDeltasBySec = <String, List<(int dayKey, double delta)>>{};
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        rawDeltasBySec
            .putIfAbsent(tx.securityUuid, () => [])
            .add((_dayKey(tx.date), tx.type.isPurchaseOrInbound ? tx.shares : -tx.shares));
      }
    }
    final cumSharesBySec = <String, List<(int dayKey, double cumShares)>>{};
    rawDeltasBySec.forEach((secUuid, deltas) {
      deltas.sort((a, b) => a.$1.compareTo(b.$1));
      final timeline = <(int, double)>[];
      double running = 0.0;
      for (final d in deltas) {
        running += d.$2;
        if (timeline.isNotEmpty && timeline.last.$1 == d.$1) {
          timeline[timeline.length - 1] = (d.$1, running);
        } else {
          timeline.add((d.$1, running));
        }
      }
      cumSharesBySec[secUuid] = timeline;
    });

    // Index all dividend transactions per security sorted by calendar date so sibling
    // tranche/per-depot payouts within ±30 days are detected in O(log D).
    final divDaysBySec = <String, List<(DateTime day, AccountTransaction tx)>>{};
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (tx.type == AccountTransactionType.dividends && tx.securityUuid != null) {
          divDaysBySec.putIfAbsent(tx.securityUuid!, () => []).add((_dayOnly(tx.date), tx));
        }
      }
    }
    for (final list in divDaysBySec.values) {
      list.sort((a, b) => a.$1.compareTo(b.$1));
    }

    double sharesOnDate(String secUuid, DateTime date, {bool allowExDateLookback = true}) {
      final tl = cumSharesBySec[secUuid];
      if (tl == null || tl.isEmpty) return 0.0;
      final target = _dayKey(date);
      int lo = 0;
      int hi = tl.length - 1;
      int best = -1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (tl[mid].$1 <= target) {
          best = mid;
          lo = mid + 1;
        } else {
          hi = mid - 1;
        }
      }
      if (best < 0) return 0.0;
      if (tl[best].$2 > 1e-8) return tl[best].$2;
      if (!allowExDateLookback) return 0.0;
      final targetDay = _dayOnly(date);
      for (int i = best - 1; i >= 0; i--) {
        final endedKey = tl[i + 1].$1;
        final endedDay = DateTime(endedKey ~/ 10000, (endedKey ~/ 100) % 100, endedKey % 100);
        if (_calendarDaysBetween(endedDay, targetDay) > 90) {
          break;
        }
        if (tl[i].$2 > 1e-8) return tl[i].$2;
      }
      return 0.0;
    }

    bool hasSiblingDividendWithin10Days(String secUuid, DateTime txDay, AccountTransaction tx) {
      final list = divDaysBySec[secUuid];
      if (list == null || list.length < 2) return false;
      int lo = 0;
      int hi = list.length - 1;
      int firstIdx = list.length;
      final minDay = DateTime(txDay.year, txDay.month, txDay.day - 10);
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        if (!list[mid].$1.isBefore(minDay)) {
          firstIdx = mid;
          hi = mid - 1;
        } else {
          lo = mid + 1;
        }
      }
      final maxDay = DateTime(txDay.year, txDay.month, txDay.day + 10);
      for (int i = firstIdx; i < list.length && !list[i].$1.isAfter(maxDay); i++) {
        if (!identical(list[i].$2, tx)) return true;
      }
      return false;
    }

    return (String secUuid, DateTime txDay, AccountTransaction tx) {
      final totalOnDate = sharesOnDate(secUuid, txDay);
      if (tx.shares <= 1e-8) return totalOnDate;
      if (totalOnDate <= 1e-8 || tx.shares >= totalOnDate - 1e-6) return tx.shares;
      // tx.shares < totalOnDate: distinguish multi-depot / multi-tranche payouts
      // (where scaling each depot by curShares / depotShares would multiply by K!)
      // from a single-depot purchase made strictly between ex-date and pay-date.
      // Use a ±10-day sibling window so monthly dividend payers (28-31 days apart)
      // are never misclassified as multi-depot sibling tranches.
      if (hasSiblingDividendWithin10Days(secUuid, txDay, tx)) {
        return totalOnDate;
      }
      final priorDate = DateTime(txDay.year, txDay.month, txDay.day - 45);
      final shares45DaysAgo = sharesOnDate(secUuid, priorDate, allowExDateLookback: false);
      if (shares45DaysAgo > tx.shares + 1e-6) {
        return totalOnDate;
      }
      return tx.shares;
    };
  }

  /// Pairs internal account transfers across [client] (both explicit crossEntry links
  /// and unmatched same-currency/same-amount transfers within 30 days) so both
  /// [_StatementEngine] and [_PerformanceEngine] account identically for delayed
  /// in-transit cash.
  static ({
    Set<String> pairedTxUuids,
    List<(AccountTransaction outTx, AccountTransaction inTx)> pairs,
  }) _pairInternalAccountTransfers(PortfolioClient client) {
    final pairedTxUuids = <String>{};
    final pairs = <(AccountTransaction, AccountTransaction)>[];
    if (client.accounts.length < 2) {
      return (pairedTxUuids: pairedTxUuids, pairs: pairs);
    }

    final accInByUuid = <String, (Account acc, AccountTransaction tx)>{};
    final unmatchedOuts = <(Account acc, AccountTransaction tx)>[];
    final unmatchedIns = <(Account acc, AccountTransaction tx)>[];
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (tx.type == AccountTransactionType.transferIn) {
          accInByUuid[tx.uuid] = (acc, tx);
        }
      }
    }

    void registerPair(AccountTransaction outTx, AccountTransaction inTx) {
      pairedTxUuids.add(outTx.uuid);
      pairedTxUuids.add(inTx.uuid);
      pairs.add((outTx, inTx));
    }

    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (tx.type == AccountTransactionType.transferOut) {
          final toTxUuid = tx.crossEntry?.accountToTxUuid;
          final target = toTxUuid != null ? accInByUuid[toTxUuid] : null;
          if (target != null && target.$1.uuid != acc.uuid) {
            registerPair(tx, target.$2);
          } else {
            unmatchedOuts.add((acc, tx));
          }
        }
      }
    }
    for (final entry in accInByUuid.values) {
      if (!pairedTxUuids.contains(entry.$2.uuid)) {
        unmatchedIns.add(entry);
      }
    }
    unmatchedOuts.sort((a, b) => a.$2.date.compareTo(b.$2.date));
    unmatchedIns.sort((a, b) => a.$2.date.compareTo(b.$2.date));
    // Group unmatched inbound account transfers by (majorCurrency, divisor, amountRaw)
    // to eliminate O(U^2) scanning on large unmatched transfer sets.
    final unmatchedInsByKey = <(String, double, int), List<int>>{};
    for (int i = 0; i < unmatchedIns.length; i++) {
      final u = PortfolioClient.resolveCurrencyUnit(unmatchedIns[i].$2.currencyCode);
      unmatchedInsByKey
          .putIfAbsent((u.major, u.divisor, unmatchedIns[i].$2.amountRaw), () => [])
          .add(i);
    }
    final usedIns = <int>{};
    for (final (outAcc, outTx) in unmatchedOuts) {
      final u = PortfolioClient.resolveCurrencyUnit(outTx.currencyCode);
      final candidates = unmatchedInsByKey[(u.major, u.divisor, outTx.amountRaw)];
      if (candidates == null) continue;
      int bestIdx = -1;
      int bestScore = 1 << 30;
      for (final i in candidates) {
        if (usedIns.contains(i)) continue;
        final (inAcc, inTx) = unmatchedIns[i];
        if (inAcc.uuid == outAcc.uuid) continue;
        final deltaDays = _calendarDaysBetween(outTx.date, inTx.date);
        if (deltaDays.abs() > 30) continue;
        final score = deltaDays >= 0 ? deltaDays : 100 + deltaDays.abs();
        if (score < bestScore) {
          bestScore = score;
          bestIdx = i;
        }
      }
      if (bestIdx >= 0) {
        usedIns.add(bestIdx);
        registerPair(outTx, unmatchedIns[bestIdx].$2);
      }
    }

    return (pairedTxUuids: pairedTxUuids, pairs: pairs);
  }

  /// Sums all [TransactionUnit] entries matching [unitType] in [client.baseCurrency],
  /// honoring both direct forex metadata on the unit itself and broker-embedded
  /// `GROSS_VALUE` forex units on the parent transaction.
  static double _txUnitTotalInBase(
    PortfolioClient client,
    List<TransactionUnit> units,
    TransactionUnitType unitType,
    String txCurrencyCode,
    DateTime date, {
    void Function(String currency)? onFallbackCurrency,
  }) {
    final rawBase = client.baseCurrency.trim();
    final baseUnit = PortfolioClient.resolveCurrencyUnit(rawBase);
    double total = 0.0;
    for (final u in units) {
      if (u.type != unitType || u.amount <= 0) continue;
      final forexRaw = u.forexCurrencyCode?.trim();
      if (forexRaw != null && forexRaw.isNotEmpty) {
        final forexUnit = PortfolioClient.resolveCurrencyUnit(forexRaw);
        if (forexUnit.major == baseUnit.major) {
          final forexToBaseScale = baseUnit.divisor / forexUnit.divisor;
          if (u.forexAmount != null && u.forexAmount! > 1e-9) {
            total += u.forexAmount! * forexToBaseScale;
            continue;
          }
          if (u.exchangeRate != null && u.exchangeRate! > 1e-9) {
            total += (u.amount / u.exchangeRate!) * forexToBaseScale;
            continue;
          }
        }
      }
      final unitCurr = u.currencyCode.trim().isNotEmpty ? u.currencyCode : txCurrencyCode;
      total += _txAmountInBase(
        client,
        u.amount,
        unitCurr,
        date,
        units,
        onFallbackCurrency: onFallbackCurrency,
      );
    }
    return total;
  }

}
