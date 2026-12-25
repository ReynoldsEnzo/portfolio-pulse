import 'dart:math';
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
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (earliest == null || tx.date.isBefore(earliest)) earliest = tx.date;
      }
    }
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        if (earliest == null || tx.date.isBefore(earliest)) earliest = tx.date;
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

  static double _solveIrr(List<(DateTime, double)> cashFlows) =>
      _RiskMetricsEngine._solveIrr(cashFlows);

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
  }) computeFeesAndTaxesByYear(PortfolioClient client) =>
      _RiskMetricsEngine.computeFeesAndTaxesByYear(client);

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
  }) =>
      _FireAndForecastEngine.computeFireProjection(
        currentWealth: currentWealth,
        monthlyContribution: monthlyContribution,
        expectedAnnualReturn: expectedAnnualReturn,
        horizonYears: horizonYears,
        targetMonthlyPassiveIncome: targetMonthlyPassiveIncome,
        safeWithdrawalRate: safeWithdrawalRate,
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

  /// Sums all [TransactionUnit] entries matching [unitType] in [client.baseCurrency],
  /// honoring both direct forex metadata on the unit itself and broker-embedded
  /// `GROSS_VALUE` forex units on the parent transaction.
  static double _txUnitTotalInBase(
    PortfolioClient client,
    List<TransactionUnit> units,
    TransactionUnitType unitType,
    String txCurrencyCode,
    DateTime date,
  ) {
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
      total += _txAmountInBase(client, u.amount, unitCurr, date, units);
    }
    return total;
  }

}
