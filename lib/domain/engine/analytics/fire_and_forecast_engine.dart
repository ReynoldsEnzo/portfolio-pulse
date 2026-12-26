part of '../portfolio_analytics.dart';

class _FireAndForecastEngine {
  /// Computes an optimal **buy-only** (no selling, ideal for PEA / DCA) rebalancing plan
  /// that allocates [cashToInvest] exclusively to underweight categories to get as close
  /// as possible to the taxonomy's target weights.
  static CashFlowRebalancePlan computeCashFlowRebalance(
    TaxonomyReport report,
    double cashToInvest,
  ) {
    final nodes = report.root.children;
    if (nodes.isEmpty || cashToInvest <= 0) {
      return CashFlowRebalancePlan(
        cashToInvest: max(0.0, cashToInvest),
        items: const [],
      );
    }

    final totalTargetWeight = nodes.fold(0.0, (s, n) => s + max(0.0, n.targetWeightRatio));
    if (totalTargetWeight <= 1e-9) {
      return CashFlowRebalancePlan(cashToInvest: cashToInvest, items: const []);
    }

    final normWeights = [
      for (final n in nodes) max(0.0, n.targetWeightRatio) / totalTargetWeight,
    ];
    final currentTotal = nodes.fold(0.0, (s, n) => s + max(0.0, n.actualValueBase));
    final postTotal = currentTotal + cashToInvest;

    // Iterative buy-only water-filling solver:
    // Any category already overweight gets 0€; remaining cash is distributed so all
    // funded categories reach the exact same proportion of their target weight.
    final active = List<bool>.generate(nodes.length, (i) => normWeights[i] > 1e-9);
    final alloc = List<double>.filled(nodes.length, 0.0);

    for (int iter = 0; iter < nodes.length + 1; iter++) {
      double activeCurrentSum = 0.0;
      double activeWeightSum = 0.0;
      for (int i = 0; i < nodes.length; i++) {
        if (active[i]) {
          activeCurrentSum += max(0.0, nodes[i].actualValueBase);
          activeWeightSum += normWeights[i];
        }
      }
      if (activeWeightSum <= 1e-9) break;

      final targetTotalForActive = activeCurrentSum + cashToInvest;
      bool removedAny = false;
      for (int i = 0; i < nodes.length; i++) {
        if (!active[i]) {
          alloc[i] = 0.0;
          continue;
        }
        final desired = targetTotalForActive * (normWeights[i] / activeWeightSum);
        final need = desired - max(0.0, nodes[i].actualValueBase);
        if (need < -1e-6) {
          active[i] = false;
          alloc[i] = 0.0;
          removedAny = true;
        } else {
          alloc[i] = max(0.0, need);
        }
      }
      if (!removedAny) break;
    }

    // Normalize rounding residuals so sum(alloc) == cashToInvest
    final allocSum = alloc.fold(0.0, (s, v) => s + v);
    if (allocSum > 1e-6) {
      final scale = cashToInvest / allocSum;
      for (int i = 0; i < alloc.length; i++) {
        alloc[i] *= scale;
      }
    }

    final items = <CashFlowRebalanceItem>[];
    for (int i = 0; i < nodes.length; i++) {
      final n = nodes[i];
      final buyAmt = alloc[i];
      final safeCurrentVal = max(0.0, n.actualValueBase);
      final safePostVal = safeCurrentVal + buyAmt;
      items.add(
        CashFlowRebalanceItem(
          classification: n.classification,
          currentValueBase: n.actualValueBase,
          buyAmountBase: buyAmt,
          currentWeightRatio: currentTotal > 1e-6 ? safeCurrentVal / currentTotal : 0.0,
          postWeightRatio: postTotal > 1e-6 ? safePostVal / postTotal : 0.0,
          targetWeightRatio: normWeights[i],
        ),
      );
    }

    return CashFlowRebalancePlan(cashToInvest: cashToInvest, items: items);
  }

  /// Estimates average monthly net savings (deposits + inbound deliveries) over the
  /// trailing 12 months (or since first activity if shorter).
  static double estimateAverageMonthlySavings(PortfolioClient client, {DateTime? asOfDate}) {
    final end = PortfolioAnalyticsEngine._dayOnly(asOfDate ?? DateTime.now());
    final first = PortfolioAnalyticsEngine.getFirstActivityDate(client, end);
    final oneYearAgoBase = PortfolioAnalyticsEngine._subtractMonths(end, 12);
    final oneYearAgo = DateTime(oneYearAgoBase.year, oneYearAgoBase.month, oneYearAgoBase.day + 1);
    final windowStart = first.isAfter(oneYearAgo) ? first : oneYearAgo;

    double netFlows = 0.0;
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (tx.source == PortfolioAnalyticsEngine._envelopeDividendSweepSource) continue;
        final d = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (d.isBefore(windowStart) || d.isAfter(end)) continue;
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(
          client,
          tx.amount,
          tx.currencyCode,
          d,
          tx.units,
        );
        if (tx.type == AccountTransactionType.deposit) {
          netFlows += baseAmt;
        } else if (tx.type == AccountTransactionType.removal) {
          netFlows -= baseAmt;
        }
      }
    }
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        final d = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (d.isBefore(windowStart) || d.isAfter(end)) continue;
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(
          client,
          tx.amount,
          tx.currencyCode,
          d,
          tx.units,
        );
        if (tx.type == PortfolioTransactionType.deliveryInbound) {
          netFlows += baseAmt;
        } else if (tx.type == PortfolioTransactionType.deliveryOutbound) {
          netFlows -= baseAmt;
        }
      }
    }
    final days = PortfolioAnalyticsEngine._calendarDaysBetween(windowStart, end) + 1;
    final months = max(1.0, days / 30.4375);
    return max(0.0, netFlows / months);
  }

  /// Computes a 3-scenario (pessimistic / median / optimistic) compound interest & FIRE projection
  /// in real purchasing-power terms (deflating nominal returns by [annualInflationRate] via the
  /// Fisher equation and grossing up [fireTargetCapital] / netting passive income for
  /// [withdrawalTaxRate]). Clamps wealth at 0.0 when [monthlyContribution] is negative so
  /// depleted balances never compound negative wealth.
  static FireProjectionReport computeFireProjection({
    required double currentWealth,
    required double monthlyContribution,
    required double expectedAnnualReturn,
    required int horizonYears,
    required double targetMonthlyPassiveIncome,
    double safeWithdrawalRate = 0.04,
    double annualInflationRate = 0.0,
    double withdrawalTaxRate = 0.0,
  }) {
    final years = horizonYears.clamp(1, 50);
    final infl = annualInflationRate.clamp(0.0, 0.20);
    final tax = withdrawalTaxRate.clamp(0.0, 0.70);
    final swr = safeWithdrawalRate.clamp(0.0, 0.25);
    final rMedNom = expectedAnnualReturn.clamp(-0.10, 0.30);
    final rPessNom = (rMedNom - 0.02).clamp(-0.12, 0.28);
    final rOptNom = (rMedNom + 0.02).clamp(-0.08, 0.35);

    // Real (inflation-adjusted) annual returns so wealth curves and target capital
    // are both expressed in today's purchasing power.
    final rMed = (1.0 + rMedNom) / (1.0 + infl) - 1.0;
    final rPess = (1.0 + rPessNom) / (1.0 + infl) - 1.0;
    final rOpt = (1.0 + rOptNom) / (1.0 + infl) - 1.0;

    final netSwr = swr * (1.0 - tax);
    final fireTarget = (netSwr > 1e-6 && targetMonthlyPassiveIncome > 0)
        ? (targetMonthlyPassiveIncome * 12.0) / netSwr
        : 0.0;

    final startYear = DateTime.now().year;
    final points = <FireProjectionPoint>[];

    double wPess = max(0.0, currentWealth);
    double wMed = max(0.0, currentWealth);
    double wOpt = max(0.0, currentWealth);
    double invested = max(0.0, currentWealth);

    int? fireYrPess = wPess >= fireTarget && fireTarget > 0 ? startYear : null;
    int? fireYrMed = wMed >= fireTarget && fireTarget > 0 ? startYear : null;
    int? fireYrOpt = wOpt >= fireTarget && fireTarget > 0 ? startYear : null;

    points.add(
      FireProjectionPoint(
        year: startYear,
        investedCapital: invested,
        pessimisticWealth: wPess,
        medianWealth: wMed,
        optimisticWealth: wOpt,
      ),
    );

    final mRatePess = pow(1.0 + rPess, 1.0 / 12.0).toDouble() - 1.0;
    final mRateMed = pow(1.0 + rMed, 1.0 / 12.0).toDouble() - 1.0;
    final mRateOpt = pow(1.0 + rOpt, 1.0 / 12.0).toDouble() - 1.0;

    for (int y = 1; y <= years; y++) {
      for (int m = 0; m < 12; m++) {
        wPess = max(0.0, wPess * (1.0 + mRatePess) + monthlyContribution);
        wMed = max(0.0, wMed * (1.0 + mRateMed) + monthlyContribution);
        wOpt = max(0.0, wOpt * (1.0 + mRateOpt) + monthlyContribution);
        invested = max(0.0, invested + monthlyContribution);
      }
      final yr = startYear + y;
      if (fireTarget > 0) {
        fireYrPess ??= wPess >= fireTarget ? yr : null;
        fireYrMed ??= wMed >= fireTarget ? yr : null;
        fireYrOpt ??= wOpt >= fireTarget ? yr : null;
      }
      points.add(
        FireProjectionPoint(
          year: yr,
          investedCapital: invested,
          pessimisticWealth: wPess,
          medianWealth: wMed,
          optimisticWealth: wOpt,
        ),
      );
    }

    return FireProjectionReport(
      fireTargetCapital: fireTarget,
      pessimisticRate: rPess,
      medianRate: rMed,
      optimisticRate: rOpt,
      fireYearPessimistic: fireYrPess,
      fireYearMedian: fireYrMed,
      fireYearOptimistic: fireYrOpt,
      finalMedianMonthlyPassive: (wMed * netSwr) / 12.0,
      points: points,
    );
  }

  /// Projects the next 12 months of dividends & interest based on trailing 12-month
  /// payouts scaled by current held shares, plus per-security Yield on Cost (YoC).
  static DividendForecastReport computeDividendForecast(
    PortfolioClient client, {
    DateTime? asOfDate,
    StatementOfAssets? statement,
  }) {
    final now = PortfolioAnalyticsEngine._dayOnly(asOfDate ?? DateTime.now());
    // Exact trailing 12-month window (J-1yr, J]: excludes J-1yr to avoid 366-day double-counting
    final oneYearAgo = PortfolioAnalyticsEngine._subtractMonths(now, 12);
    final ttmStart = DateTime(oneYearAgo.year, oneYearAgo.month, oneYearAgo.day + 1);
    final stmt = statement ?? PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: now);

    final currentSharesBySec = {for (final p in stmt.positions) p.security.uuid: p.shares};
    final costBasisBySec = {for (final p in stmt.positions) p.security.uuid: p.fifoCostBasisBase};

    // Pre-build cumulative share timelines per security in O(T log T) so each
    // historical shares lookup is O(log T) instead of O(T) per dividend!
    final rawDeltasBySec = <String, List<(int dayKey, double delta)>>{};
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        rawDeltasBySec
            .putIfAbsent(tx.securityUuid, () => [])
            .add((PortfolioAnalyticsEngine._dayKey(tx.date), tx.type.isPurchaseOrInbound ? tx.shares : -tx.shares));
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

    double sharesOnDate(String secUuid, DateTime date) {
      final tl = cumSharesBySec[secUuid];
      if (tl == null || tl.isEmpty) return 0.0;
      final target = PortfolioAnalyticsEngine._dayKey(date);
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
      // Position sold between ex-date and pay-date -> look back to the most recent
      // positive holding that ended within 90 days of pay-date so we scale by ex-date
      // shares rather than projecting an unscaled payout onto a small rebought lot.
      final targetDay = PortfolioAnalyticsEngine._dayOnly(date);
      for (int i = best - 1; i >= 0; i--) {
        final endedKey = tl[i + 1].$1;
        final endedDay = DateTime(endedKey ~/ 10000, (endedKey ~/ 100) % 100, endedKey % 100);
        if (PortfolioAnalyticsEngine._calendarDaysBetween(endedDay, targetDay) > 90) {
          break;
        }
        if (tl[i].$2 > 1e-8) return tl[i].$2;
      }
      return 0.0;
    }

    // Aggregate projected amounts by calendar month (1..12) and share-scaled TTM by security
    final projectedByMonthOfYear = <int, double>{for (int m = 1; m <= 12; m++) m: 0.0};
    final scaledTtmBySec = <String, double>{};

    for (final acc in client.accounts) {
      final currentAccBalance = acc.balanceOn(now);
      for (final tx in acc.transactions) {
        final d = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (d.isBefore(ttmStart) || d.isAfter(now)) continue;
        if (tx.type != AccountTransactionType.dividends &&
            tx.type != AccountTransactionType.interest &&
            tx.type != AccountTransactionType.interestCharge) {
          continue;
        }
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(
          client,
          tx.amount,
          tx.currencyCode,
          d,
          tx.units,
        );
        double projectedAmt = tx.type == AccountTransactionType.interestCharge ? -baseAmt : baseAmt;

        if (tx.type == AccountTransactionType.dividends && tx.securityUuid != null) {
          final curShares = currentSharesBySec[tx.securityUuid!] ?? 0.0;
          if (curShares <= 1e-8) {
            projectedAmt = 0.0; // Position fully sold -> don't project future dividend
          } else {
            final pastShares = tx.shares > 1e-8 ? tx.shares : sharesOnDate(tx.securityUuid!, d);
            if (pastShares > 1e-8) {
              final scale = curShares / pastShares;
              projectedAmt = (scale.isFinite && scale > 0) ? baseAmt * scale : 0.0;
            } else {
              // No verifiable share count at or shortly before pay-date: never project
              // an unscaled payout onto a later/smaller holding (prevents 10x YoC blow-ups).
              projectedAmt = 0.0;
            }
            // Accumulate share-scaled TTM payout so Yield on Cost reflects current held shares
            // (selling 99% of a position never divides unscaled TTM by the tiny remaining FIFO cost).
            if (projectedAmt > 0) {
              scaledTtmBySec[tx.securityUuid!] =
                  (scaledTtmBySec[tx.securityUuid!] ?? 0.0) + projectedAmt;
            }
          }
        } else if (tx.type == AccountTransactionType.interest) {
          // Emptied, overdrawn, or retired cash accounts must not keep projecting historical interest.
          if (acc.isRetired || currentAccBalance <= 1e-6) {
            projectedAmt = 0.0;
          } else {
            final pastAccBalance = acc.balanceOn(d);
            if (pastAccBalance > 1e-6 && currentAccBalance < pastAccBalance) {
              projectedAmt = baseAmt * (currentAccBalance / pastAccBalance);
            }
          }
        } else if (tx.type == AccountTransactionType.interestCharge) {
          // Debt-free (zero or positive cash) or retired accounts must not project
          // historical margin/overdraft interest charges.
          if (acc.isRetired || currentAccBalance >= -1e-6) {
            projectedAmt = 0.0;
          } else {
            final pastAccBalance = acc.balanceOn(d);
            if (pastAccBalance < -1e-6 && currentAccBalance > pastAccBalance) {
              projectedAmt = -baseAmt * (currentAccBalance / pastAccBalance);
            }
          }
        }
        projectedByMonthOfYear[d.month] = (projectedByMonthOfYear[d.month] ?? 0.0) + projectedAmt;
      }
    }

    final next12 = <ProjectedDividendMonth>[];
    double totalProjected = 0.0;
    for (int i = 1; i <= 12; i++) {
      final target = DateTime(now.year, now.month + i, 1);
      final amt = projectedByMonthOfYear[target.month] ?? 0.0;
      totalProjected += amt;
      next12.add(ProjectedDividendMonth(year: target.year, month: target.month, amountBase: amt));
    }

    final yocBySec = <String, double>{};
    scaledTtmBySec.forEach((secUuid, scaledTtmVal) {
      final cost = costBasisBySec[secUuid] ?? 0.0;
      if (cost > 1e-6) {
        yocBySec[secUuid] = scaledTtmVal / cost;
      }
    });

    return DividendForecastReport(
      months: next12,
      totalNext12Months: totalProjected,
      averageMonthlyNext12: totalProjected / 12.0,
      yieldOnCostBySecurityUuid: yocBySec,
    );
  }
}
