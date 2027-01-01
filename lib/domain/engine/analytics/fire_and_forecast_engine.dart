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

    // Iterative buy-only water-filling solver over actual signed category values
    // (never clamping negative margin/short categories to 0 during target solving,
    // so deficits receive the exact cash needed to reach their post-investment target).
    final active = List<bool>.generate(nodes.length, (i) => normWeights[i] > 1e-9);
    final alloc = List<double>.filled(nodes.length, 0.0);

    for (int iter = 0; iter < nodes.length + 1; iter++) {
      double activeCurrentSum = 0.0;
      double activeWeightSum = 0.0;
      for (int i = 0; i < nodes.length; i++) {
        if (active[i]) {
          activeCurrentSum += nodes[i].actualValueBase;
          activeWeightSum += normWeights[i];
        }
      }
      if (activeWeightSum <= 1e-9) break;

      final targetTotalForActive = activeCurrentSum + cashToInvest;
      if (targetTotalForActive <= 1e-9) {
        // Never multiply a negative active total by target weights (which would invert
        // weights by demanding a more negative balance for higher-weight categories).
        // First evict any positive categories so cash prioritizes reducing deficits.
        bool evictedPositive = false;
        for (int i = 0; i < nodes.length; i++) {
          if (active[i] && nodes[i].actualValueBase > 1e-6) {
            active[i] = false;
            alloc[i] = 0.0;
            evictedPositive = true;
          }
        }
        if (evictedPositive) continue;
        // All remaining active categories are non-positive and net total stays <= 0:
        // allocate cash proportionally to their target weights.
        for (int i = 0; i < nodes.length; i++) {
          alloc[i] = active[i] ? cashToInvest * (normWeights[i] / activeWeightSum) : 0.0;
        }
        break;
      }

      bool removedAny = false;
      for (int i = 0; i < nodes.length; i++) {
        if (!active[i]) {
          alloc[i] = 0.0;
          continue;
        }
        final desired = targetTotalForActive * (normWeights[i] / activeWeightSum);
        final need = desired - nodes[i].actualValueBase;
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

    final safeCurrentTotal = nodes.fold(0.0, (s, n) => s + max(0.0, n.actualValueBase));
    final safePostTotal = List<double>.generate(
      nodes.length,
      (i) => max(0.0, nodes[i].actualValueBase + alloc[i]),
    ).fold(0.0, (s, v) => s + v);

    final items = <CashFlowRebalanceItem>[];
    for (int i = 0; i < nodes.length; i++) {
      final n = nodes[i];
      final buyAmt = alloc[i];
      final safeCurrentVal = max(0.0, n.actualValueBase);
      final safePostVal = max(0.0, n.actualValueBase + buyAmt);
      items.add(
        CashFlowRebalanceItem(
          classification: n.classification,
          currentValueBase: n.actualValueBase,
          buyAmountBase: buyAmt,
          currentWeightRatio: safeCurrentTotal > 1e-6 ? safeCurrentVal / safeCurrentTotal : 0.0,
          postWeightRatio: safePostTotal > 1e-6 ? safePostVal / safePostTotal : 0.0,
          targetWeightRatio: normWeights[i],
        ),
      );
    }

    return CashFlowRebalancePlan(cashToInvest: cashToInvest, items: items);
  }

  /// Estimates average monthly net savings (deposits + inbound deliveries + unpaired
  /// external transfers) over the trailing 12 months (or since first activity if shorter).
  static double estimateAverageMonthlySavings(PortfolioClient client, {DateTime? asOfDate}) {
    final end = PortfolioAnalyticsEngine._dayOnly(asOfDate ?? DateTime.now());
    final first = PortfolioAnalyticsEngine.getFirstActivityDate(client, end);
    final oneYearAgoBase = PortfolioAnalyticsEngine._subtractMonths(end, 12);
    final oneYearAgo = DateTime(oneYearAgoBase.year, oneYearAgoBase.month, oneYearAgoBase.day + 1);
    final windowStart = first.isAfter(oneYearAgo) ? first : oneYearAgo;

    final pairedAccTxUuids =
        PortfolioAnalyticsEngine._pairInternalAccountTransfers(client).pairedTxUuids;
    final pairedPortTxUuids =
        PortfolioAnalyticsEngine._pairInternalPortfolioTransfers(client).pairedTxUuids;
    final securityByUuid = {for (final s in client.securities) s.uuid: s};
    final isStandaloneCashView = client.portfolios.isEmpty;

    double netFlows = 0.0;
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (tx.source == PortfolioAnalyticsEngine._envelopeDividendSweepSource) continue;
        final d = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (d.isBefore(windowStart) || d.isAfter(end)) continue;
        // In a standalone cash-account filtered view, _EnvelopeFilterEngine rewrites
        // security buys/sells/dividends into security-linked removals/deposits for
        // cash-account TTWROR. Exclude those rewritten security legs so investing cash
        // into securities does not cancel out the user's monthly deposits.
        if (isStandaloneCashView &&
            tx.securityUuid != null &&
            (tx.type == AccountTransactionType.deposit ||
                tx.type == AccountTransactionType.removal)) {
          continue;
        }
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(
          client,
          tx.amount,
          tx.currencyCode,
          d,
          tx.units,
        );
        if (tx.type == AccountTransactionType.deposit ||
            (tx.type == AccountTransactionType.transferIn &&
                !pairedAccTxUuids.contains(tx.uuid))) {
          netFlows += baseAmt;
        } else if (tx.type == AccountTransactionType.removal ||
            (tx.type == AccountTransactionType.transferOut &&
                !pairedAccTxUuids.contains(tx.uuid))) {
          netFlows -= baseAmt;
        }
      }
    }
    final lastTxPriceNativeBySec = <String, double>{};
    for (final port in client.portfolios) {
      final sortedTxs = List<PortfolioTransaction>.of(port.transactions)
        ..sort((a, b) => a.date.compareTo(b.date));
      for (final tx in sortedTxs) {
        final d = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (d.isAfter(end)) continue;
        final sec = securityByUuid[tx.securityUuid];
        if (tx.shares > 1e-8 &&
            (tx.type == PortfolioTransactionType.buy ||
                tx.type == PortfolioTransactionType.deliveryInbound ||
                tx.type == PortfolioTransactionType.sell ||
                tx.type == PortfolioTransactionType.deliveryOutbound)) {
          final grossInSec = PortfolioAnalyticsEngine._txGrossInSecurityCurrency(client, tx, sec);
          if (grossInSec != null && grossInSec > 1e-9) {
            lastTxPriceNativeBySec[tx.securityUuid] = grossInSec / tx.shares;
          }
        }
        if (d.isBefore(windowStart)) continue;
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
        } else if ((tx.type == PortfolioTransactionType.transferIn ||
                tx.type == PortfolioTransactionType.transferOut) &&
            !pairedPortTxUuids.contains(tx.uuid)) {
          double transferFlowBase = 0.0;
          final quotedNative = sec?.getPriceOnOrNull(d);
          if (sec != null && quotedNative != null && quotedNative > 1e-9) {
            transferFlowBase = client.convertCurrency(
              tx.shares * quotedNative,
              sec.currencyCode,
              client.baseCurrency,
              d,
            );
          } else if (baseAmt > 1e-9) {
            transferFlowBase = baseAmt;
          } else if (sec != null && lastTxPriceNativeBySec[tx.securityUuid] != null) {
            transferFlowBase = client.convertCurrency(
              tx.shares * lastTxPriceNativeBySec[tx.securityUuid]!,
              sec.currencyCode,
              client.baseCurrency,
              d,
            );
          } else {
            final carriedLots = client.transientTransferFifoLots[tx.uuid];
            if (carriedLots != null && carriedLots.isNotEmpty) {
              transferFlowBase = carriedLots.fold(0.0, (sum, lot) => sum + lot.costBasisBase);
            }
          }
          if (tx.type == PortfolioTransactionType.transferIn) {
            netFlows += transferFlowBase;
          } else {
            netFlows -= transferFlowBase;
          }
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

    final resolvePastShares = PortfolioAnalyticsEngine._buildDividendPastSharesResolver(client);

    // Aggregate projected amounts by calendar month (1..12) and share-scaled TTM by security
    final projectedByMonthOfYear = <int, double>{for (int m = 1; m <= 12; m++) m: 0.0};
    final scaledTtmBySec = <String, double>{};
    final nowKey = PortfolioAnalyticsEngine._dayKey(now);

    for (final acc in client.accounts) {
      // Pre-build cumulative cash balance timeline for this account in O(T log T)
      // so every historical interest / interestCharge balance lookup is O(log T)
      // instead of O(T^2) via acc.balanceOn(d) inside the loop!
      final balDeltas = <(int dayKey, double delta)>[
        for (final tx in acc.transactions)
          (PortfolioAnalyticsEngine._dayKey(tx.date), tx.type.isCredit ? tx.amount : -tx.amount),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      final balTimeline = <(int dayKey, double cumBal)>[];
      double runningBal = 0.0;
      for (final item in balDeltas) {
        runningBal += item.$2;
        if (balTimeline.isNotEmpty && balTimeline.last.$1 == item.$1) {
          balTimeline[balTimeline.length - 1] = (item.$1, runningBal);
        } else {
          balTimeline.add((item.$1, runningBal));
        }
      }

      double balanceAtOrBeforeKey(int targetKey) {
        int lo = 0;
        int hi = balTimeline.length - 1;
        int best = -1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          if (balTimeline[mid].$1 <= targetKey) {
            best = mid;
            lo = mid + 1;
          } else {
            hi = mid - 1;
          }
        }
        return best >= 0 ? balTimeline[best].$2 : 0.0;
      }

      double balanceStrictlyBeforeKey(int targetKey) {
        int lo = 0;
        int hi = balTimeline.length - 1;
        int best = -1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          if (balTimeline[mid].$1 < targetKey) {
            best = mid;
            lo = mid + 1;
          } else {
            hi = mid - 1;
          }
        }
        return best >= 0 ? balTimeline[best].$2 : 0.0;
      }

      final currentAccBalance = balanceAtOrBeforeKey(nowKey);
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
            final pastShares = resolvePastShares(tx.securityUuid!, d, tx);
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
            final dKey = PortfolioAnalyticsEngine._dayKey(d);
            // Prefer the start-of-day balance (before same-day withdrawals or large deposits)
            // when positive, falling back to end-of-day balance only if opened on day [d].
            final beforeBal = balanceStrictlyBeforeKey(dKey);
            final pastAccBalance =
                beforeBal > 1e-6 ? beforeBal : balanceAtOrBeforeKey(dKey);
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
            final dKey = PortfolioAnalyticsEngine._dayKey(d);
            // Prefer the start-of-day debt balance (before same-day paydown or new borrow)
            // when negative, falling back to end-of-day debt only if debt started on day [d].
            final beforeBal = balanceStrictlyBeforeKey(dKey);
            final pastAccBalance =
                beforeBal < -1e-6 ? beforeBal : balanceAtOrBeforeKey(dKey);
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
