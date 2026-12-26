part of '../portfolio_analytics.dart';

class _RiskMetricsEngine {
  /// Solves annualized XIRR in dimensionless log-return space `u = x * maxT`
  /// (`x = ln(1 + r)`) using damped Newton-Raphson with dynamically expanded
  /// bracket + bisection fallback.
  ///
  /// Solving in `u = x * maxT` eliminates arbitrary rate ceilings on short-period
  /// moves (e.g. > +14.7% or < -12.8% over 1 day) while keeping every `exp(-u * tau)`
  /// strictly bounded inside IEEE-754 double range. Total wipeouts (negative capital
  /// inflows with zero/non-positive terminal wealth and no positive payouts) return `-1.0`.
  static double _solveIrr(List<(DateTime, double)> cashFlows) {
    if (cashFlows.length < 2) return 0.0;
    final hasPos = cashFlows.any((e) => e.$2 > 1e-12);
    final hasNeg = cashFlows.any((e) => e.$2 < -1e-12);
    // Total wipeout: capital was invested (negative flows) with zero/negative
    // recovery and no positive cash outflows -> exact -100% return.
    if (!hasPos && hasNeg) return -1.0;
    if (!hasPos || !hasNeg) return 0.0;

    // Exclude zero-amount flows (e.g. trailing (end, 0.0) markers) before computing
    // the active time span so idle zero-wealth tails never distort maxT.
    final active = cashFlows.where((e) => e.$2.abs() > 1e-12).toList();
    if (active.length < 2) return 0.0;

    DateTime t0 = active.first.$1;
    for (int i = 1; i < active.length; i++) {
      if (active[i].$1.isBefore(t0)) t0 = active[i].$1;
    }

    final times = active
        .map((e) => PortfolioAnalyticsEngine._calendarDaysBetween(t0, e.$1) / 365.25)
        .toList();
    double maxT = 0.0;
    double maxAbsAmt = 0.0;
    for (int i = 0; i < active.length; i++) {
      if (times[i] > maxT) maxT = times[i];
      final a = active[i].$2.abs();
      if (a > maxAbsAmt) maxAbsAmt = a;
    }
    if (maxT <= 1e-6 || maxAbsAmt <= 1e-12) return 0.0;

    final amounts = active.map((e) => e.$2 / maxAbsAmt).toList();
    final taus = times.map((t) => t / maxT).toList();

    // Dimensionless exponent bound: since 0 <= tau <= 1, |u * tau| <= 300.0
    // keeps exp(-u * tau) strictly within IEEE-754 double range (~1e±130)
    // for ANY period length (from 1 day to 100+ years).
    const uLimit = 300.0;

    double npv(double u) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        sum += amounts[i] * exp(-u * taus[i]);
      }
      return sum;
    }

    double dNpv(double u) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        if (taus[i] == 0.0) continue;
        sum -= taus[i] * amounts[i] * exp(-u * taus[i]);
      }
      return sum;
    }

    // Cap extreme positive annualized exponent at 690 (~4.6e299, finite even after *100%)
    // instead of letting exp(x) overflow to infinity and silently collapse to 0.0%.
    double toRate(double u) {
      final x = u / maxT;
      if (!x.isFinite) return 0.0;
      if (x > 690.0) return exp(690.0) - 1.0;
      final r = exp(x) - 1.0;
      return r.isFinite ? r : (x > 0 ? exp(690.0) - 1.0 : -1.0);
    }

    // 1. Damped Newton-Raphson in dimensionless u-space starting from u = 0 (r = 0%)
    double? tryNewton(double startU) {
      double u = startU;
      for (int iter = 0; iter < 80; iter++) {
        final f = npv(u);
        if (!f.isFinite) return null;
        if (f.abs() < 1e-12) return u;
        final df = dNpv(u);
        if (!df.isFinite || df.abs() < 1e-15) return null;
        final step = (f / df).clamp(-5.0, 5.0);
        final next = u - step;
        if (!next.isFinite || next.abs() > uLimit) return null;
        if ((next - u).abs() < 1e-12 && npv(next).abs() < 1e-9) {
          return next;
        }
        u = next;
      }
      return npv(u).abs() < 1e-9 ? u : null;
    }

    final newtonRoot = tryNewton(0.0);
    if (newtonRoot != null) return toRate(newtonRoot);

    double? bisect(double low, double high, double fLow, double fHigh) {
      if (fLow.abs() < 1e-12) return low;
      if (fHigh.abs() < 1e-12) return high;
      if (!fLow.isFinite || !fHigh.isFinite || fLow * fHigh > 0) return null;
      double lo = low;
      double hi = high;
      double fl = fLow;
      for (int i = 0; i < 120; i++) {
        final mid = (lo + hi) * 0.5;
        final fMid = npv(mid);
        if (!fMid.isFinite) return null;
        if (fMid.abs() < 1e-12 || (hi - lo) < 1e-12 * max(1.0, mid.abs())) {
          return mid;
        }
        if (fl * fMid <= 0) {
          hi = mid;
        } else {
          lo = mid;
          fl = fMid;
        }
      }
      return (lo + hi) * 0.5;
    }

    // 2. Partitioned multi-bracket scan across [-uLimit, +uLimit] anchored at u = 0.
    // Handles non-monotonic cash flows (e.g. sign changes where dNpv(0) == 0 and both
    // tails have the same sign, which symmetric [-k, +k] expansion misses).
    const positiveGrid = <double>[
      0.01,
      0.02,
      0.05,
      0.1,
      0.2,
      0.35,
      0.5,
      0.75,
      1.0,
      1.5,
      2.0,
      3.0,
      4.5,
      6.0,
      9.0,
      12.0,
      18.0,
      25.0,
      40.0,
      60.0,
      90.0,
      130.0,
      180.0,
      240.0,
      uLimit,
    ];
    final probePoints = <double>[
      for (int i = positiveGrid.length - 1; i >= 0; i--) -positiveGrid[i],
      0.0,
      ...positiveGrid,
    ];

    double? bestRoot;
    void considerRoot(double candidate) {
      if (!candidate.isFinite || candidate.abs() > uLimit) return;
      if (npv(candidate).abs() > 1e-6) return;
      if (bestRoot == null || candidate.abs() < bestRoot!.abs()) {
        bestRoot = candidate;
      }
    }

    double prevU = probePoints.first;
    double prevF = npv(prevU);
    if (prevF.isFinite && prevF.abs() < 1e-12) considerRoot(prevU);
    for (int i = 1; i < probePoints.length; i++) {
      final curU = probePoints[i];
      final curF = npv(curU);
      if (curF.isFinite && curF.abs() < 1e-12) {
        considerRoot(curU);
      } else if (prevF.isFinite && curF.isFinite && prevF * curF < 0) {
        final root = bisect(prevU, curU, prevF, curF);
        if (root != null) considerRoot(root);
      }
      prevU = curU;
      prevF = curF;
    }
    if (bestRoot != null) return toRate(bestRoot!);

    // 3. Secondary shifted Newton fallback (catches tangent / tightly-spaced roots)
    for (final seed in const [-2.0, -0.5, 0.5, 2.0, -8.0, 8.0]) {
      final root = tryNewton(seed);
      if (root != null) considerRoot(root);
    }
    return bestRoot != null ? toRate(bestRoot!) : 0.0;
  }

  static double _computeAnnualizedVolatility(
    List<double> dailyReturns, {
    double periodsPerYear = 252.0,
  }) {
    if (dailyReturns.length < 2) return 0.0;
    final mean = dailyReturns.reduce((a, b) => a + b) / dailyReturns.length;
    double variance = 0.0;
    for (final r in dailyReturns) {
      final diff = r - mean;
      variance += diff * diff;
    }
    variance /= (dailyReturns.length - 1);
    return sqrt(variance) * sqrt(periodsPerYear);
  }

  static (double, double) _computeSharpeAndSortino(
    List<double> dailyReturns, {
    required double annualizedVolatility,
    double riskFreeRate = 0.03,
    double periodsPerYear = 252.0,
  }) {
    if (dailyReturns.length < 5) return (0.0, 0.0);
    // Compute annualized excess return directly on the same daily time basis as
    // volatility & downside deviation so short periods (< 30 days) never compare
    // a non-annualized return against an annual risk-free rate.
    final meanDaily = dailyReturns.reduce((a, b) => a + b) / dailyReturns.length;
    final dailyRf = riskFreeRate / periodsPerYear;
    final annualizedExcess = (meanDaily - dailyRf) * periodsPerYear;

    final sharpe = annualizedVolatility > 1e-6 ? annualizedExcess / annualizedVolatility : 0.0;

    double downsideSqSum = 0.0;
    for (final r in dailyReturns) {
      final diff = r - dailyRf;
      if (diff < 0) downsideSqSum += diff * diff;
    }
    // Use (N - 1) sample denominator matching _computeAnnualizedVolatility so Sharpe
    // and Sortino are computed on the exact same unbiased variance basis.
    final downsideDev =
        sqrt(downsideSqSum / (dailyReturns.length - 1)) * sqrt(periodsPerYear);
    // When annualized excess return is positive with zero downside deviations, report a
    // high finite cap (99.99) instead of 0.0 so zero-downside outperformers are never
    // ranked below portfolios with actual downside volatility.
    final sortino = downsideDev > 1e-6
        ? annualizedExcess / downsideDev
        : (annualizedExcess > 1e-6 ? 99.99 : 0.0);
    return (sharpe, sortino);
  }

  /// Generates a normalized cumulative return series (matching [dates]) for either
  /// a constant annualized benchmark (e.g. Livret A 3%, Inflation 2%) or a Security.
  ///
  /// When [client] is supplied for a [security] benchmark, prices are converted into
  /// `client.baseCurrency` on every date so foreign benchmarks (e.g. USD S&P 500 vs
  /// EUR portfolio) include exact FX return, and returns are anchored to `dates.first - 1 day`
  /// to match [PerformanceReport]'s period baseline without a 1-day shift.
  static List<double> computeBenchmarkCumulativeReturns({
    required List<DateTime> dates,
    Security? security,
    double? constantAnnualRate,
    PortfolioClient? client,
  }) {
    if (dates.isEmpty) return const [];
    final start = PortfolioAnalyticsEngine._dayOnly(dates.first);
    final baselineDate = DateTime(start.year, start.month, start.day - 1);

    if (security != null) {
      double? priceInBase(DateTime d) {
        final raw = security.getPriceOnOrNull(d);
        if (raw == null || raw <= 1e-9) return null;
        if (client == null) return raw;
        return client.convertCurrency(raw, security.currencyCode, client.baseCurrency, d);
      }

      double? basePrice = priceInBase(baselineDate);
      final result = <double>[];
      for (final d in dates) {
        final p = priceInBase(d);
        if (basePrice == null) {
          if (p != null) {
            basePrice = p;
          }
          result.add(0.0);
        } else if (p != null) {
          result.add(p / basePrice - 1.0);
        } else {
          result.add(result.isNotEmpty ? result.last : 0.0);
        }
      }
      return result;
    }

    final rate = constantAnnualRate ?? 0.03;
    return dates.map((d) {
      final years = PortfolioAnalyticsEngine._calendarDaysBetween(baselineDate, d) / 365.25;
      return pow(1.0 + rate, years).toDouble() - 1.0;
    }).toList();
  }

  /// Computes currency exposure (currencyCode -> value in baseCurrency).
  static Map<String, double> computeCurrencyExposure(
    PortfolioClient client, {
    StatementOfAssets? statement,
  }) {
    final stmt = statement ?? PortfolioAnalyticsEngine.computeStatementOfAssets(client);
    final exposure = <String, double>{};
    for (final p in stmt.positions) {
      final c = PortfolioClient.resolveCurrencyUnit(p.security.currencyCode).major;
      exposure[c] = (exposure[c] ?? 0.0) + p.marketValueBase;
    }
    for (final a in stmt.cashAccounts) {
      final c = PortfolioClient.resolveCurrencyUnit(a.account.currencyCode).major;
      exposure[c] = (exposure[c] ?? 0.0) + a.balanceBase;
    }
    return exposure;
  }

  /// Computes Pearson correlation matrix across top securities over the last year
  /// in [client.baseCurrency], anchored DST-safely to [asOfDate] (or [statement.asOfDate]).
  static ({List<Security> securities, List<List<double>> matrix}) computeCorrelationMatrix(
    PortfolioClient client, {
    StatementOfAssets? statement,
    int maxAssets = 6,
    DateTime? asOfDate,
  }) {
    final stmt = statement ??
        PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOfDate);
    final topSecs = stmt.positions
        .map((p) => p.security)
        .where((s) => s.prices.length >= 10)
        .take(maxAssets)
        .toList();
    final n = topSecs.length;
    if (n == 0) return (securities: const [], matrix: const []);

    final anchor = PortfolioAnalyticsEngine._dayOnly(asOfDate ?? stmt.asOfDate);
    final sampleDates = List<DateTime>.generate(
      52,
      (i) => DateTime(anchor.year, anchor.month, anchor.day - (51 - i) * 7),
    );

    final returnsByAsset = <List<double?>>[];
    for (final sec in topSecs) {
      final rets = <double?>[];
      for (int i = 1; i < sampleDates.length; i++) {
        final d0 = sampleDates[i - 1];
        final d1 = sampleDates[i];
        final raw0 = sec.getPriceOnOrNull(d0);
        final raw1 = sec.getPriceOnOrNull(d1);
        if (raw0 != null && raw1 != null && raw0 > 1e-6 && raw1 > 1e-6) {
          final p0 = client.convertCurrency(raw0, sec.currencyCode, client.baseCurrency, d0);
          final p1 = client.convertCurrency(raw1, sec.currencyCode, client.baseCurrency, d1);
          if (p0 > 1e-9 && p1 > 1e-9) {
            rets.add(p1 / p0 - 1.0);
          } else {
            rets.add(null);
          }
        } else {
          // Omit weeks predating quote history instead of polluting correlation with fake 0.0s
          rets.add(null);
        }
      }
      returnsByAsset.add(rets);
    }

    double pearson(List<double?> x, List<double?> y) {
      final xs = <double>[];
      final ys = <double>[];
      final len = min(x.length, y.length);
      for (int i = 0; i < len; i++) {
        final xv = x[i];
        final yv = y[i];
        if (xv != null && yv != null) {
          xs.add(xv);
          ys.add(yv);
        }
      }
      final m = xs.length;
      if (m < 3) return 0.0;
      final mx = xs.reduce((a, b) => a + b) / m;
      final my = ys.reduce((a, b) => a + b) / m;
      double num = 0, dx = 0, dy = 0;
      for (int i = 0; i < m; i++) {
        final a = xs[i] - mx;
        final b = ys[i] - my;
        num += a * b;
        dx += a * a;
        dy += b * b;
      }
      final denom = sqrt(dx * dy);
      return denom > 1e-9 ? (num / denom).clamp(-1.0, 1.0) : 0.0;
    }

    final matrix = List.generate(
      n,
      (i) => List.generate(
        n,
        (j) => i == j ? 1.0 : pearson(returnsByAsset[i], returnsByAsset[j]),
      ),
    );
    return (securities: topSecs, matrix: matrix);
  }

  /// Computes cumulative fees & taxes grouped by year.
  static ({Map<int, double> feesByYear, Map<int, double> taxesByYear, double totalFees, double totalTaxes})
      computeFeesAndTaxesByYear(PortfolioClient client) {
    final feesByYear = <int, double>{};
    final taxesByYear = <int, double>{};
    double totalFees = 0.0;
    double totalTaxes = 0.0;

    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        final f = PortfolioAnalyticsEngine._txUnitTotalInBase(
          client,
          tx.units,
          TransactionUnitType.fee,
          tx.currencyCode,
          tx.date,
        );
        final t = PortfolioAnalyticsEngine._txUnitTotalInBase(
          client,
          tx.units,
          TransactionUnitType.tax,
          tx.currencyCode,
          tx.date,
        );
        if (f > 0) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) + f;
          totalFees += f;
        }
        if (t > 0) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) + t;
          totalTaxes += t;
        }
      }
    }

    for (final a in client.accounts) {
      for (final tx in a.transactions) {
        final amt = PortfolioAnalyticsEngine._txAmountInBase(
          client,
          tx.amount,
          tx.currencyCode,
          tx.date,
          tx.units,
        );
        if (tx.type == AccountTransactionType.fees) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) + amt;
          totalFees += amt;
        } else if (tx.type == AccountTransactionType.feesRefund) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) - amt;
          totalFees -= amt;
        } else if (tx.type == AccountTransactionType.taxes) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) + amt;
          totalTaxes += amt;
        } else if (tx.type == AccountTransactionType.taxRefund) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) - amt;
          totalTaxes -= amt;
        } else if (tx.type != AccountTransactionType.buy &&
            tx.type != AccountTransactionType.sell) {
          final uFee = PortfolioAnalyticsEngine._txUnitTotalInBase(
            client,
            tx.units,
            TransactionUnitType.fee,
            tx.currencyCode,
            tx.date,
          );
          final uTax = PortfolioAnalyticsEngine._txUnitTotalInBase(
            client,
            tx.units,
            TransactionUnitType.tax,
            tx.currencyCode,
            tx.date,
          );
          if (uFee > 0) {
            feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) + uFee;
            totalFees += uFee;
          }
          if (uTax > 0) {
            taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) + uTax;
            totalTaxes += uTax;
          }
        }
      }
    }

    return (
      feesByYear: feesByYear,
      taxesByYear: taxesByYear,
      totalFees: totalFees,
      totalTaxes: totalTaxes,
    );
  }

}
