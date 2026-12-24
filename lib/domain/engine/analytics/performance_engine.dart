part of '../portfolio_analytics.dart';

class _PerformanceEngine {
  /// Computes full daily performance report: TTWROR, annualized TTWROR, IRR/TRI,
  /// daily valuation & invested capital curve, volatility, max drawdown, and monthly heatmap.
  static PerformanceReport computePerformance(
    PortfolioClient client, {
    required DateTime startDate,
    DateTime? endDate,
    double riskFreeRate = 0.03,
  }) {
    final end = PortfolioAnalyticsEngine._dayOnly(endDate ?? DateTime.now());
    var start = PortfolioAnalyticsEngine._dayOnly(startDate);
    if (start.isAfter(end)) start = end;

    final firstActivity = PortfolioAnalyticsEngine.getFirstActivityDate(client, start);
    final simStart = firstActivity.isBefore(start) ? firstActivity : start;

    // Index all transactions by integer YYYYMMDD day key (100% immune to DST timezone shifts!)
    final accTxByDay = <int, List<(Account, AccountTransaction)>>{};
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        final d = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (!d.isAfter(end)) {
          accTxByDay.putIfAbsent(PortfolioAnalyticsEngine._dayKey(d), () => []).add((acc, tx));
        }
      }
    }

    final portTxByDay = <int, List<PortfolioTransaction>>{};
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        final d = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (!d.isAfter(end)) {
          portTxByDay.putIfAbsent(PortfolioAnalyticsEngine._dayKey(d), () => []).add(tx);
        }
      }
    }

    final securityByUuid = {for (final s in client.securities) s.uuid: s};
    final accountByUuid = {for (final a in client.accounts) a.uuid: a};

    final sharesBySec = <String, double>{};
    final cashByAcc = <String, double>{};

    // State tracked across the whole history for heatmap + requested period
    double cumulativeInvested = 0.0;
    double ttwrorFactor = 1.0;
    double prevWealth = 0.0;

    final periodSeries = <DailyValuationPoint>[];
    final dailyReturnsInPeriod = <double>[];
    final irrCashFlows = <(DateTime, double)>[];

    double startWealth = 0.0;
    double netExternalFlowsInPeriod = 0.0;
    double dividendsInPeriod = 0.0;
    double interestInPeriod = 0.0;
    double feesInPeriod = 0.0;
    double taxesInPeriod = 0.0;

    // Monthly & yearly TTWROR accumulators (over full history for rich heatmap!)
    final monthlyFactor = <int, Map<int, double>>{};
    final yearlyFactor = <int, double>{};

    bool periodStarted = false;
    double periodPeakFactor = 1.0;
    double maxDrawdown = 0.0;
    int weekendDaysInPeriod = 0;
    int activeWeekendDaysInPeriod = 0;

    var cur = simStart;
    while (!cur.isAfter(end)) {
      double dayInflows = 0.0;
      double dayOutflows = 0.0;
      double dayInvestedDelta = 0.0;
      final curKey = PortfolioAnalyticsEngine._dayKey(cur);

      // Apply account transactions for cur
      final dayAccTxs = accTxByDay[curKey];
      if (dayAccTxs != null) {
        for (final (acc, tx) in dayAccTxs) {
          final signedNative = tx.type.isCredit ? tx.amount : -tx.amount;
          cashByAcc[acc.uuid] = (cashByAcc[acc.uuid] ?? 0.0) + signedNative;

          final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(client, tx.amount, tx.currencyCode, cur, tx.units);
          final isSyntheticSweep =
              tx.source == PortfolioAnalyticsEngine._envelopeDividendSweepSource;
          if (tx.type == AccountTransactionType.deposit) {
            dayInflows += baseAmt;
            if (!isSyntheticSweep) dayInvestedDelta += baseAmt;
          } else if (tx.type == AccountTransactionType.removal) {
            dayOutflows += baseAmt;
            if (!isSyntheticSweep) dayInvestedDelta -= baseAmt;
          }

          if (!cur.isBefore(start)) {
            if (tx.type == AccountTransactionType.dividends) {
              dividendsInPeriod += baseAmt;
              taxesInPeriod += client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, cur);
              feesInPeriod += client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, cur);
            } else if (tx.type == AccountTransactionType.interest) {
              interestInPeriod += baseAmt;
              taxesInPeriod += client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, cur);
            } else if (tx.type == AccountTransactionType.interestCharge) {
              interestInPeriod -= baseAmt;
            } else if (tx.type == AccountTransactionType.fees) {
              feesInPeriod += baseAmt;
            } else if (tx.type == AccountTransactionType.feesRefund) {
              feesInPeriod -= baseAmt;
            } else if (tx.type == AccountTransactionType.taxes) {
              taxesInPeriod += baseAmt;
            } else if (tx.type == AccountTransactionType.taxRefund) {
              taxesInPeriod -= baseAmt;
            }
          }
        }
      }

      // Apply portfolio transactions for cur
      final dayPortTxs = portTxByDay[curKey];
      if (dayPortTxs != null) {
        for (final tx in dayPortTxs) {
          final deltaShares = tx.type.isPurchaseOrInbound ? tx.shares : -tx.shares;
          sharesBySec[tx.securityUuid] = (sharesBySec[tx.securityUuid] ?? 0.0) + deltaShares;

          final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(client, tx.amount, tx.currencyCode, cur, tx.units);
          // Inbound/outbound deliveries are external flows (they don't touch a cash account)
          if (tx.type == PortfolioTransactionType.deliveryInbound) {
            dayInflows += baseAmt;
            dayInvestedDelta += baseAmt;
          } else if (tx.type == PortfolioTransactionType.deliveryOutbound) {
            dayOutflows += baseAmt;
            dayInvestedDelta -= baseAmt;
          }

          if (!cur.isBefore(start)) {
            feesInPeriod += client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, cur);
            taxesInPeriod += client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, cur);
          }
        }
      }

      final dayExternalFlow = dayInflows - dayOutflows;
      cumulativeInvested += dayInvestedDelta;

      // Compute end-of-day valuation
      double secVal = 0.0;
      sharesBySec.forEach((secUuid, shares) {
        if (shares.abs() > 1e-8) {
          final sec = securityByUuid[secUuid];
          if (sec != null) {
            final nativeVal = shares * sec.getPriceOn(cur);
            secVal += client.convertCurrency(nativeVal, sec.currencyCode, client.baseCurrency, cur);
          }
        }
      });

      double cashVal = 0.0;
      cashByAcc.forEach((accUuid, bal) {
        if (bal.abs() > 1e-6) {
          final acc = accountByUuid[accUuid];
          if (acc != null) {
            cashVal += client.convertCurrency(bal, acc.currencyCode, client.baseCurrency, cur);
          }
        }
      });

      final totalWealth = secVal + cashVal;

      // Compute daily TTWROR return (exact Portfolio Performance convention:
      // inflows enter at start of day -> denom = prevWealth + dayInflows;
      // outflows leave at end of day -> endAdjusted = totalWealth + dayOutflows).
      // Guard against negative starting equity (overdraft/margin debt) so a deposit
      // covering a negative balance never creates a near-zero denominator explosion.
      double dailyReturn = 0.0;
      final denom = prevWealth + dayInflows;
      if (prevWealth >= -1e-4 && denom > 1e-4) {
        final endAdjusted = totalWealth + dayOutflows;
        dailyReturn = (endAdjusted / denom) - 1.0;
      }
      if (dailyReturn.isNaN || dailyReturn.isInfinite) {
        dailyReturn = 0.0;
      } else if (dailyReturn <= -1.0) {
        // Total wipeout: clamp to -99.99% instead of erasing a real crash to 0.0%
        dailyReturn = -0.9999;
      }

      // Accumulate global monthly & yearly heatmap factors
      if (totalWealth > 1e-4 || prevWealth > 1e-4) {
        final yMap = monthlyFactor.putIfAbsent(cur.year, () => {});
        yMap[cur.month] = (yMap[cur.month] ?? 1.0) * (1.0 + dailyReturn);
        yearlyFactor[cur.year] = (yearlyFactor[cur.year] ?? 1.0) * (1.0 + dailyReturn);
      }

      // Track requested reporting period
      if (!cur.isBefore(start)) {
        if (!periodStarted) {
          periodStarted = true;
          startWealth = prevWealth;
          ttwrorFactor = 1.0;
          periodPeakFactor = 1.0;
          if (startWealth.abs() > 1e-4) {
            irrCashFlows.add((DateTime(cur.year, cur.month, cur.day - 1), -startWealth));
          }
        }

        if (dayExternalFlow.abs() > 1e-6) {
          netExternalFlowsInPeriod += dayExternalFlow;
          irrCashFlows.add((cur, -dayExternalFlow));
        }

        ttwrorFactor *= (1.0 + dailyReturn);
        // Track only active trading days (Mon-Fri, plus weekends ONLY if non-zero e.g. crypto)
        final isWeekend = cur.weekday == DateTime.saturday || cur.weekday == DateTime.sunday;
        if (isWeekend) {
          weekendDaysInPeriod++;
          if (dailyReturn.abs() > 1e-10) {
            activeWeekendDaysInPeriod++;
            dailyReturnsInPeriod.add(dailyReturn);
          }
        } else {
          dailyReturnsInPeriod.add(dailyReturn);
        }

        if (ttwrorFactor > periodPeakFactor) {
          periodPeakFactor = ttwrorFactor;
        } else if (periodPeakFactor > 0) {
          final dd = (ttwrorFactor - periodPeakFactor) / periodPeakFactor;
          if (dd < maxDrawdown) maxDrawdown = dd;
        }

        periodSeries.add(
          DailyValuationPoint(
            date: cur,
            totalWealth: totalWealth,
            securitiesValue: secVal,
            cashValue: cashVal,
            investedCapital: cumulativeInvested,
            externalFlow: dayExternalFlow,
            cumulativeTtwror: ttwrorFactor - 1.0,
          ),
        );
      }

      prevWealth = totalWealth;
      // Calendar-day increment (NEVER Duration(days: 1) which shifts by +1h on DST spring forward!)
      cur = DateTime(cur.year, cur.month, cur.day + 1);
    }

    final baseIrrCashFlows = List<(DateTime, double)>.of(irrCashFlows);
    final endWealth = periodSeries.isNotEmpty ? periodSeries.last.totalWealth : 0.0;
    if (endWealth.abs() > 1e-4) {
      irrCashFlows.add((end, endWealth));
    }

    final ttwror = ttwrorFactor - 1.0;
    // DST-safe inclusive calendar day count (Jan 1..Dec 31 = 365 days)
    final totalDays = max(1, PortfolioAnalyticsEngine._calendarDaysBetween(start, end) + 1);
    // Avoid wild annualization extrapolation on very short periods (< 30 days)
    final ttwrorAnnualized = totalDays < 30
        ? ttwror
        : ((1.0 + ttwror) > 0
            ? pow(1.0 + ttwror, 365.25 / totalDays).toDouble() - 1.0
            : -1.0);

    final irr = PortfolioAnalyticsEngine._solveIrr(irrCashFlows);
    final enrichedSeries = _populateIrrSeries(
      periodSeries,
      baseIrrCashFlows,
      finalIrr: irr,
      totalDays: totalDays,
    );
    // Classify 24/7 crypto vs Mon-Fri equities based on actual weekend trading activity
    // (immune to short Mon-Fri windows where calendar days == trading days).
    final is24x7Asset = weekendDaysInPeriod > 0 &&
        (activeWeekendDaysInPeriod / weekendDaysInPeriod) > 0.35;
    final periodsPerYear = is24x7Asset ? 365.25 : 252.0;

    final volatility = PortfolioAnalyticsEngine._computeAnnualizedVolatility(
      dailyReturnsInPeriod,
      periodsPerYear: periodsPerYear,
    );
    final (sharpe, sortino) = PortfolioAnalyticsEngine._computeSharpeAndSortino(
      dailyReturnsInPeriod,
      annualizedVolatility: volatility,
      riskFreeRate: riskFreeRate,
      periodsPerYear: periodsPerYear,
    );

    final heatmap = <int, Map<int, double>>{};
    monthlyFactor.forEach((year, months) {
      heatmap[year] = months.map((m, factor) => MapEntry(m, factor - 1.0));
    });
    final yearlyReturns = yearlyFactor.map((y, f) => MapEntry(y, f - 1.0));

    final absoluteGain = endWealth - startWealth - netExternalFlowsInPeriod;

    return PerformanceReport(
      startDate: start,
      endDate: end,
      startWealth: startWealth,
      endWealth: endWealth,
      netExternalFlows: netExternalFlowsInPeriod,
      absoluteGain: absoluteGain,
      ttwror: ttwror,
      ttwrorAnnualized: ttwrorAnnualized,
      irr: irr,
      dividendsInPeriod: dividendsInPeriod,
      interestInPeriod: interestInPeriod,
      feesInPeriod: feesInPeriod,
      taxesInPeriod: taxesInPeriod,
      maxDrawdown: maxDrawdown,
      volatilityAnnualized: volatility,
      sharpeRatio: sharpe,
      sortinoRatio: sortino,
      series: enrichedSeries,
      monthlyHeatmap: heatmap,
      yearlyReturns: yearlyReturns,
    );
  }

  /// Populates `cumulativeIrr` along [series] by solving exact XIRR at up to 90 evenly-spaced
  /// sample points (always including first and last, matching [finalIrr] on the final point) and
  /// linearly interpolating between sample points. Early points (< 14 days) are continuously damped
  /// so day-1 annualization noise never distorts the chart Y-axis.
  static List<DailyValuationPoint> _populateIrrSeries(
    List<DailyValuationPoint> series,
    List<(DateTime, double)> baseCashFlows, {
    required double finalIrr,
    required int totalDays,
  }) {
    final n = series.length;
    if (n == 0) return series;
    if (n == 1) return [series.first.copyWith(cumulativeIrr: finalIrr)];

    const maxSamples = 90;
    final sampleIndices = <int>[];
    if (n <= maxSamples) {
      for (int i = 0; i < n; i++) {
        sampleIndices.add(i);
      }
    } else {
      final step = (n - 1) / (maxSamples - 1);
      for (int k = 0; k < maxSamples; k++) {
        final idx = (k * step).round().clamp(0, n - 1);
        if (sampleIndices.isEmpty || sampleIndices.last != idx) {
          sampleIndices.add(idx);
        }
      }
      if (sampleIndices.last != n - 1) {
        sampleIndices.add(n - 1);
      }
    }

    final prefixFlows = <(DateTime, double)>[];
    int cfCursor = 0;
    final sampleValues = List<double>.filled(sampleIndices.length, 0.0);

    for (int s = 0; s < sampleIndices.length; s++) {
      final idx = sampleIndices[s];
      final pt = series[idx];
      while (cfCursor < baseCashFlows.length && !baseCashFlows[cfCursor].$1.isAfter(pt.date)) {
        prefixFlows.add(baseCashFlows[cfCursor]);
        cfCursor++;
      }

      if (idx == n - 1) {
        sampleValues[s] = finalIrr.isFinite ? finalIrr : 0.0;
        continue;
      }
      if (idx == 0 || prefixFlows.isEmpty) {
        sampleValues[s] = 0.0;
        continue;
      }

      final flows = List<(DateTime, double)>.of(prefixFlows);
      if (pt.totalWealth.abs() > 1e-4) {
        flows.add((pt.date, pt.totalWealth));
      }
      final rawIrr = PortfolioAnalyticsEngine._solveIrr(flows);
      if (!rawIrr.isFinite) {
        sampleValues[s] = 0.0;
        continue;
      }

      final elapsedDays =
          PortfolioAnalyticsEngine._calendarDaysBetween(prefixFlows.first.$1, pt.date);
      if (elapsedDays > 0 && elapsedDays < 14 && totalDays >= 14) {
        final base = 1.0 + rawIrr;
        final damped = base > 0 ? pow(base, elapsedDays / 14.0).toDouble() - 1.0 : rawIrr;
        sampleValues[s] = damped.clamp(-0.99, 5.0);
      } else {
        sampleValues[s] = rawIrr.clamp(-0.99, 10.0);
      }
    }

    final result = List<DailyValuationPoint>.of(series, growable: false);
    for (int s = 0; s < sampleIndices.length; s++) {
      final startIdx = sampleIndices[s];
      final startVal = sampleValues[s];
      result[startIdx] = result[startIdx].copyWith(cumulativeIrr: startVal);
      if (s + 1 < sampleIndices.length) {
        final endIdx = sampleIndices[s + 1];
        final endVal = sampleValues[s + 1];
        final span = endIdx - startIdx;
        for (int i = startIdx + 1; i < endIdx; i++) {
          final t = (i - startIdx) / span;
          result[i] = result[i].copyWith(cumulativeIrr: startVal + (endVal - startVal) * t);
        }
      }
    }
    return result;
  }

}
