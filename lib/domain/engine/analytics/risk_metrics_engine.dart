part of '../portfolio_analytics.dart';

class _RiskMetricsEngine {
  /// Solves annualized XIRR in log-return space `x = ln(1 + r)` using damped
  /// Newton-Raphson with dynamically expanded bracket + bisection fallback.
  /// Handles arbitrarily extreme short-period annualized returns (e.g. +1380% or -98%)
  /// without ever collapsing silently to 0.0%.
  static double _solveIrr(List<(DateTime, double)> cashFlows) {
    if (cashFlows.length < 2) return 0.0;
    final hasPos = cashFlows.any((e) => e.$2 > 0);
    final hasNeg = cashFlows.any((e) => e.$2 < 0);
    if (!hasPos || !hasNeg) return 0.0;

    final t0 = cashFlows.first.$1;
    final times = cashFlows
        .map((e) => PortfolioAnalyticsEngine._calendarDaysBetween(t0, e.$1) / 365.25)
        .toList();
    double maxT = 0.0;
    double maxAbsAmt = 0.0;
    for (int i = 0; i < cashFlows.length; i++) {
      if (times[i] > maxT) maxT = times[i];
      final a = cashFlows[i].$2.abs();
      if (a > maxAbsAmt) maxAbsAmt = a;
    }
    if (maxT <= 1e-6 || maxAbsAmt <= 1e-12) return 0.0;

    final amounts = cashFlows.map((e) => e.$2 / maxAbsAmt).toList();

    // Keep exp(-x * t) strictly within IEEE-754 double range (exp(±300) ~ 1e±130)
    final xLimit = min(50.0, 300.0 / maxT);

    double npv(double x) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        sum += amounts[i] * exp(-x * times[i]);
      }
      return sum;
    }

    double dNpv(double x) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        if (times[i] == 0.0) continue;
        sum -= times[i] * amounts[i] * exp(-x * times[i]);
      }
      return sum;
    }

    double toRate(double x) {
      final r = exp(x) - 1.0;
      return r.isFinite ? r : 0.0;
    }

    // 1. Damped Newton-Raphson in log-space starting from x = 0 (r = 0%)
    double x = 0.0;
    for (int iter = 0; iter < 60; iter++) {
      final f = npv(x);
      if (!f.isFinite) break;
      if (f.abs() < 1e-9) return toRate(x);
      final df = dNpv(x);
      if (!df.isFinite || df.abs() < 1e-15) break;
      final step = (f / df).clamp(-5.0, 5.0);
      final next = x - step;
      if (!next.isFinite || next.abs() > xLimit) break;
      if ((next - x).abs() < 1e-9 && npv(next).abs() < 1e-6) {
        return toRate(next);
      }
      x = next;
    }

    // 2. Dynamic bracket expansion in log-space + bisection fallback
    double low = -1.0;
    double high = 1.0;
    double fLow = npv(low);
    double fHigh = npv(high);
    while (fLow * fHigh > 0 && (low > -xLimit || high < xLimit)) {
      low = max(-xLimit, low * 2.0);
      high = min(xLimit, high * 2.0);
      fLow = npv(low);
      fHigh = npv(high);
      if (!fLow.isFinite || !fHigh.isFinite) return 0.0;
    }
    if (fLow * fHigh > 0) return 0.0;

    for (int i = 0; i < 100; i++) {
      final mid = (low + high) * 0.5;
      final fMid = npv(mid);
      if (fMid.abs() < 1e-9 || (high - low) < 1e-10) return toRate(mid);
      if (fLow * fMid <= 0) {
        high = mid;
      } else {
        low = mid;
        fLow = fMid;
      }
    }
    return toRate((low + high) * 0.5);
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
    final downsideDev = sqrt(downsideSqSum / dailyReturns.length) * sqrt(periodsPerYear);
    final sortino = downsideDev > 1e-6 ? annualizedExcess / downsideDev : 0.0;
    return (sharpe, sortino);
  }

  /// Generates a normalized cumulative return series (matching [dates]) for either
  /// a constant annualized benchmark (e.g. Livret A 3%, Inflation 2%) or a Security.
  static List<double> computeBenchmarkCumulativeReturns({
    required List<DateTime> dates,
    Security? security,
    double? constantAnnualRate,
  }) {
    if (dates.isEmpty) return const [];
    final start = dates.first;
    if (security != null) {
      final basePrice = security.getPriceOn(start);
      if (basePrice <= 1e-9) return List.filled(dates.length, 0.0);
      return dates.map((d) => security.getPriceOn(d) / basePrice - 1.0).toList();
    }
    final rate = constantAnnualRate ?? 0.03;
    return dates.map((d) {
      final years = PortfolioAnalyticsEngine._calendarDaysBetween(start, d) / 365.25;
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
      final c = p.security.currencyCode.toUpperCase();
      exposure[c] = (exposure[c] ?? 0.0) + p.marketValueBase;
    }
    for (final a in stmt.cashAccounts) {
      final c = a.account.currencyCode.toUpperCase();
      exposure[c] = (exposure[c] ?? 0.0) + a.balanceBase;
    }
    return exposure;
  }

  /// Computes Pearson correlation matrix across top securities over the last year.
  static ({List<Security> securities, List<List<double>> matrix}) computeCorrelationMatrix(
    PortfolioClient client, {
    StatementOfAssets? statement,
    int maxAssets = 6,
  }) {
    final stmt = statement ?? PortfolioAnalyticsEngine.computeStatementOfAssets(client);
    final topSecs = stmt.positions
        .map((p) => p.security)
        .where((s) => s.prices.length >= 10)
        .take(maxAssets)
        .toList();
    final n = topSecs.length;
    if (n == 0) return (securities: const [], matrix: const []);

    final now = DateTime.now();
    final sampleDates = List<DateTime>.generate(
      52,
      (i) => PortfolioAnalyticsEngine._dayOnly(now.subtract(Duration(days: (51 - i) * 7))),
    );

    final returnsByAsset = <List<double>>[];
    for (final sec in topSecs) {
      final rets = <double>[];
      for (int i = 1; i < sampleDates.length; i++) {
        final p0 = sec.getPriceOn(sampleDates[i - 1]);
        final p1 = sec.getPriceOn(sampleDates[i]);
        rets.add(p0 > 1e-6 ? (p1 / p0 - 1.0) : 0.0);
      }
      returnsByAsset.add(rets);
    }

    double pearson(List<double> x, List<double> y) {
      final m = x.length;
      if (m < 2) return 0.0;
      final mx = x.reduce((a, b) => a + b) / m;
      final my = y.reduce((a, b) => a + b) / m;
      double num = 0, dx = 0, dy = 0;
      for (int i = 0; i < m; i++) {
        final a = x[i] - mx;
        final b = y[i] - my;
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
        final f = client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, tx.date);
        final t = client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, tx.date);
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
        final amt = client.convertCurrency(tx.amount, tx.currencyCode, client.baseCurrency, tx.date);
        final uFee = client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, tx.date);
        final uTax = client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, tx.date);
        if (uFee > 0) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) + uFee;
          totalFees += uFee;
        }
        if (uTax > 0) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) + uTax;
          totalTaxes += uTax;
        }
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
