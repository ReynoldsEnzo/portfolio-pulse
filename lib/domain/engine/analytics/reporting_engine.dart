part of '../portfolio_analytics.dart';

class _ReportingEngine {
  /// Computes dividend & interest analytics across all accounts.
  static DividendAnalytics computeDividends(
    PortfolioClient client, {
    DateTime? asOfDate,
    StatementOfAssets? statement,
  }) {
    final end = PortfolioAnalyticsEngine._dayOnly(asOfDate ?? DateTime.now());
    // Exact trailing 12-month window (J-1yr, J]: excludes J-1yr to avoid 366-day double-counting
    final oneYearAgo = PortfolioAnalyticsEngine._subtractMonths(end, 12);
    final ttmStart = DateTime(oneYearAgo.year, oneYearAgo.month, oneYearAgo.day + 1);
    final stmt = statement ?? PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: end);
    final currentSharesBySec = {for (final p in stmt.positions) p.security.uuid: p.shares};

    // Build cumulative share timelines per security so portfolio-level YoC scales
    // TTM dividends by current held shares (consistent with per-security YoC).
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
      return best >= 0 ? tl[best].$2 : 0.0;
    }

    double totalAll = 0.0;
    double ttm = 0.0;
    double ttmHeldSecDividends = 0.0;
    double ytd = 0.0;
    final byYear = <int, double>{};
    final byYearMonth = <String, double>{};
    final bySec = <String, double>{};

    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        final txDay = PortfolioAnalyticsEngine._dayOnly(tx.date);
        if (txDay.isAfter(end)) continue;
        if (tx.type != AccountTransactionType.dividends &&
            tx.type != AccountTransactionType.interest &&
            tx.type != AccountTransactionType.interestCharge) {
          continue;
        }
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(
          client,
          tx.amount,
          tx.currencyCode,
          tx.date,
          tx.units,
        );
        final signedAmt = tx.type == AccountTransactionType.interestCharge ? -baseAmt : baseAmt;
        totalAll += signedAmt;
        final inTtm = !txDay.isBefore(ttmStart);
        if (inTtm) {
          ttm += signedAmt;
          if (tx.type == AccountTransactionType.dividends && tx.securityUuid != null) {
            final curShares = currentSharesBySec[tx.securityUuid!] ?? 0.0;
            if (curShares > 1e-8) {
              final pastShares = tx.shares > 1e-8 ? tx.shares : sharesOnDate(tx.securityUuid!, txDay);
              final scaledAmt = (pastShares > 1e-8 && (curShares / pastShares).isFinite)
                  ? baseAmt * (curShares / pastShares)
                  : baseAmt;
              ttmHeldSecDividends += scaledAmt;
            }
          }
        }
        if (txDay.year == end.year) ytd += signedAmt;

        byYear[txDay.year] = (byYear[txDay.year] ?? 0.0) + signedAmt;
        final ymKey = '${txDay.year}-${txDay.month.toString().padLeft(2, '0')}';
        byYearMonth[ymKey] = (byYearMonth[ymKey] ?? 0.0) + signedAmt;

        final secKey = tx.securityUuid ?? 'account:${acc.uuid}';
        bySec[secKey] = (bySec[secKey] ?? 0.0) + signedAmt;
      }
    }

    // YoC divides only TTM dividends of currently held securities by their FIFO cost basis
    // (excluding cash interest and dividends from already-sold securities).
    final yieldOnCost =
        stmt.totalCostBasisBase > 1e-6 ? ttmHeldSecDividends / stmt.totalCostBasisBase : 0.0;

    return DividendAnalytics(
      totalAllTime: totalAll,
      trailing12Months: ttm,
      currentYearTotal: ytd,
      averageMonthlyTtm: ttm / 12.0,
      yieldOnCost: yieldOnCost,
      byYear: byYear,
      byYearMonth: byYearMonth,
      bySecurityUuid: bySec,
    );
  }

  /// Computes recursive Taxonomy allocations & rebalancing amounts.
  static TaxonomyReport computeTaxonomyReport(
    PortfolioClient client,
    Taxonomy taxonomy, {
    StatementOfAssets? statement,
  }) {
    final stmt = statement ?? PortfolioAnalyticsEngine.computeStatementOfAssets(client);
    final secValMap = {for (final p in stmt.positions) p.security.uuid: p.marketValueBase};
    final accValMap = {for (final a in stmt.cashAccounts) a.account.uuid: a.balanceBase};

    final rawValues = Map<Classification, double>.identity();
    double sumRawValue(Classification cls) {
      final cached = rawValues[cls];
      if (cached != null) return cached;
      double val = 0.0;
      for (final a in cls.assignments) {
        final baseVal = a.vehicleType == InvestmentVehicleType.account
            ? (accValMap[a.vehicleUuid] ?? 0.0)
            : (secValMap[a.vehicleUuid] ?? 0.0);
        val += baseVal * a.weightRatio;
      }
      for (final c in cls.children) {
        val += sumRawValue(c);
      }
      rawValues[cls] = val;
      return val;
    }

    final totalAssigned = sumRawValue(taxonomy.root);
    final totalBasis = totalAssigned > 1e-6 ? totalAssigned : stmt.totalWealthBase;

    ClassificationReportNode buildNode(
      Classification cls,
      double parentTargetWeight, {
      bool isRoot = false,
    }) {
      final actual = sumRawValue(cls);
      // Guard against Desktop files whose taxonomy root weight is 0 (must behave as 100%)
      final localTargetWeight =
          (isRoot && cls.targetWeightRatio <= 1e-6) ? 1.0 : cls.targetWeightRatio;
      // Compound target weight from root so both actualWeightRatio and targetWeightRatio
      // are expressed on the exact same portfolio/taxonomy basis at every nesting depth.
      final effectiveTargetWeight = parentTargetWeight * localTargetWeight;
      final targetValue = totalBasis * effectiveTargetWeight;
      final children = cls.children
          .map((c) => buildNode(c, effectiveTargetWeight))
          .toList()
        ..sort((a, b) => a.classification.rank.compareTo(b.classification.rank));

      return ClassificationReportNode(
        classification: cls,
        actualValueBase: actual,
        actualWeightRatio: totalBasis > 1e-6 ? actual / totalBasis : 0.0,
        targetWeightRatio: effectiveTargetWeight,
        targetValueBase: targetValue,
        rebalanceDeltaBase: targetValue - actual,
        children: children,
      );
    }

    final rootNode = buildNode(taxonomy.root, 1.0, isRoot: true);
    final unassigned = max(0.0, stmt.totalWealthBase - totalAssigned);

    return TaxonomyReport(
      taxonomy: taxonomy,
      totalAssignedBase: totalAssigned,
      unassignedBase: unassigned,
      totalPortfolioBase: stmt.totalWealthBase,
      root: rootNode,
    );
  }

  /// Builds a unified, deduplicated chronological transaction feed (newest first).
  static List<UnifiedTransaction> buildUnifiedTransactions(PortfolioClient client) {
    final result = <UnifiedTransaction>[];
    final linkedAccountTxUuids = <String>{};

    // 1. Portfolio transactions first (and track linked account tx so Buy/Sell isn't duplicated)
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        Account? linkedAcc;
        AccountTransaction? linkedAccTx;
        if (tx.crossEntry?.type == CrossEntryType.buySell &&
            tx.crossEntry?.accountTransactionUuid != null) {
          linkedAccountTxUuids.add(tx.crossEntry!.accountTransactionUuid!);
          linkedAcc = client.findAccountByUuid(tx.crossEntry!.accountUuid);
          if (linkedAcc != null) {
            for (final atx in linkedAcc.transactions) {
              if (atx.uuid == tx.crossEntry!.accountTransactionUuid) {
                linkedAccTx = atx;
                break;
              }
            }
          }
        }
        final sec = client.findSecurityByUuid(tx.securityUuid);
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(client, tx.amount, tx.currencyCode, tx.date, tx.units);
        result.add(
          UnifiedTransaction(
            id: tx.uuid,
            date: tx.date,
            title: sec?.name ?? 'Titre inconnu',
            typeLabelKey: tx.type.xmlName,
            amountNative: tx.amount,
            currencyCode: tx.currencyCode,
            amountBase: baseAmt,
            shares: tx.shares,
            fees: tx.fees,
            taxes: tx.taxes,
            note: tx.note,
            security: sec,
            account: linkedAcc,
            portfolio: port,
            portfolioTx: tx,
            accountTx: linkedAccTx,
            isPositiveCashflow: !tx.type.isPurchaseOrInbound,
          ),
        );
      }
    }

    // 2. Standalone account transactions
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (linkedAccountTxUuids.contains(tx.uuid)) continue;
        if (tx.source == PortfolioAnalyticsEngine._envelopeDividendSweepSource) continue;
        final sec = client.findSecurityByUuid(tx.securityUuid);
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(client, tx.amount, tx.currencyCode, tx.date, tx.units);
        result.add(
          UnifiedTransaction(
            id: tx.uuid,
            date: tx.date,
            title: sec != null ? sec.name : acc.name,
            typeLabelKey: tx.type.xmlName,
            amountNative: tx.amount,
            currencyCode: tx.currencyCode,
            amountBase: baseAmt,
            shares: tx.shares,
            fees: tx.fees,
            taxes: tx.taxes,
            note: tx.note,
            security: sec,
            account: acc,
            accountTx: tx,
            isPositiveCashflow: tx.type.isCredit,
          ),
        );
      }
    }

    result.sort((a, b) => b.date.compareTo(a.date));
    return result;
  }

}
