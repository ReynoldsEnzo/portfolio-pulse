part of '../portfolio_analytics.dart';

class _RiskMetricsEngine {
  /// Solves annualized XIRR using Newton-Raphson with guaranteed Bisection fallback.
  static double _solveIrr(List<(DateTime, double)> cashFlows) {
    if (cashFlows.length < 2) return 0.0;
    final hasPos = cashFlows.any((e) => e.$2 > 0);
    final hasNeg = cashFlows.any((e) => e.$2 < 0);
    if (!hasPos || !hasNeg) return 0.0;

    final t0 = cashFlows.first.$1;
    final times = cashFlows.map((e) => e.$1.difference(t0).inDays / 365.25).toList();
    final amounts = cashFlows.map((e) => e.$2).toList();

    if (times.last <= 1e-6) return 0.0;

    double npv(double r) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        sum += amounts[i] / pow(1.0 + r, times[i]);
      }
      return sum;
    }

    double dNpv(double r) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        if (times[i] == 0) continue;
        sum -= times[i] * amounts[i] / pow(1.0 + r, times[i] + 1.0);
      }
      return sum;
    }

    // 1. Newton-Raphson from r = 0.08
    double r = 0.08;
    for (int iter = 0; iter < 50; iter++) {
      final f = npv(r);
      if (f.abs() < 1e-6) return r;
      final df = dNpv(r);
      if (df.abs() < 1e-12) break;
      final next = r - f / df;
      if (next.isNaN || next.isInfinite || next <= -0.99 || next > 50.0) break;
      if ((next - r).abs() < 1e-7) return next;
      r = next;
    }

    // 2. Bisection fallback on [-0.95, 10.0]
    double low = -0.95;
    double high = 10.0;
    double fLow = npv(low);
    final fHigh = npv(high);
    if (fLow * fHigh > 0) return 0.0;

    for (int i = 0; i < 80; i++) {
      final mid = (low + high) * 0.5;
      final fMid = npv(mid);
      if (fMid.abs() < 1e-6 || (high - low) < 1e-7) return mid;
      if (fLow * fMid <= 0) {
        high = mid;
      } else {
        low = mid;
        fLow = fMid;
      }
    }
    return (low + high) * 0.5;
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
    required double annualizedReturn,
    required double annualizedVolatility,
    double riskFreeRate = 0.03,
    double periodsPerYear = 252.0,
  }) {
    if (dailyReturns.length < 5) return (0.0, 0.0);
    final excess = annualizedReturn - riskFreeRate;
    final sharpe = annualizedVolatility > 1e-6 ? excess / annualizedVolatility : 0.0;

    final dailyRf = riskFreeRate / periodsPerYear;
    double downsideSqSum = 0.0;
    for (final r in dailyReturns) {
      final diff = r - dailyRf;
      if (diff < 0) downsideSqSum += diff * diff;
    }
    final downsideDev = sqrt(downsideSqSum / dailyReturns.length) * sqrt(periodsPerYear);
    final sortino = downsideDev > 1e-6 ? excess / downsideDev : 0.0;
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
      final years = d.difference(start).inDays / 365.25;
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
