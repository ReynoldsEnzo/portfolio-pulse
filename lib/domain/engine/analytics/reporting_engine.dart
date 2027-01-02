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

    final resolvePastShares = PortfolioAnalyticsEngine._buildDividendPastSharesResolver(client);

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
              final pastShares = resolvePastShares(tx.securityUuid!, txDay, tx);
              final scaledAmt = (pastShares > 1e-8 && (curShares / pastShares).isFinite)
                  ? baseAmt * (curShares / pastShares)
                  : 0.0;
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

    // YoC divides TTM dividends of currently held long securities strictly by their
    // long FIFO cost basis (excluding short liabilities, cash interest, and sold positions).
    final longHeldCostBasis = stmt.positions
        .where((p) => p.shares > 1e-8 && p.fifoCostBasisBase > 0)
        .fold(0.0, (sum, p) => sum + p.fifoCostBasisBase);
    final yieldOnCost =
        longHeldCostBasis > 1e-6 ? ttmHeldSecDividends / longHeldCostBasis : 0.0;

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
      double? normalizedLocalWeight,
      bool isRoot = false,
    }) {
      final actual = sumRawValue(cls);
      // Guard against Desktop files whose taxonomy root weight is 0 (must behave as 100%)
      final localTargetWeight = normalizedLocalWeight ??
          ((isRoot && cls.targetWeightRatio <= 1e-6) ? 1.0 : cls.targetWeightRatio);
      // Compound target weight from root so both actualWeightRatio and targetWeightRatio
      // are expressed on the exact same portfolio/taxonomy basis at every nesting depth.
      final effectiveTargetWeight = parentTargetWeight * localTargetWeight;
      final targetValue = totalBasis * effectiveTargetWeight;

      // Normalize sibling weights when Desktop files assign unnormalized defaults (e.g.
      // kommer.xml's 5 siblings at 100% each = 500%) so targets sum to parentTargetWeight.
      final siblingWeightSum = cls.children.fold<double>(
        0.0,
        (s, c) => s + max(0.0, c.targetWeightRatio),
      );
      final shouldNormalizeSiblings = siblingWeightSum > 1.0 + 1e-6;

      final children = cls.children
          .map(
            (c) => buildNode(
              c,
              effectiveTargetWeight,
              normalizedLocalWeight: shouldNormalizeSiblings
                  ? max(0.0, c.targetWeightRatio) / siblingWeightSum
                  : null,
            ),
          )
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
    final unassigned = stmt.totalWealthBase - totalAssigned;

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

    // Pre-index securities, accounts, and per-account transactions in O(N) so
    // building the unified feed stays O(N log N) instead of O(N^2) on large portfolios.
    final securityByUuid = {for (final s in client.securities) s.uuid: s};
    final accountByUuid = {for (final a in client.accounts) a.uuid: a};
    final accTxByAccAndUuid = <String, Map<String, AccountTransaction>>{
      for (final a in client.accounts)
        a.uuid: {for (final atx in a.transactions) atx.uuid: atx},
    };

    // 1. Portfolio transactions first (and track linked account tx so Buy/Sell isn't duplicated)
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        Account? linkedAcc;
        AccountTransaction? linkedAccTx;
        if (tx.crossEntry?.type == CrossEntryType.buySell &&
            tx.crossEntry?.accountTransactionUuid != null) {
          final accTxUuid = tx.crossEntry!.accountTransactionUuid!;
          linkedAccountTxUuids.add(accTxUuid);
          final accUuid = tx.crossEntry!.accountUuid;
          if (accUuid != null) {
            linkedAcc = accountByUuid[accUuid];
            linkedAccTx = accTxByAccAndUuid[accUuid]?[accTxUuid];
          }
        }
        final sec = securityByUuid[tx.securityUuid];
        final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(client, tx.amount, tx.currencyCode, tx.date, tx.units);
        result.add(
          UnifiedTransaction(
            id: tx.uuid,
            date: tx.date,
            title: sec?.name ?? currentAppL10n.unknownSecurity,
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
        final sec = tx.securityUuid != null ? securityByUuid[tx.securityUuid!] : null;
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

    result.sort((a, b) {
      final dateCmp = b.date.compareTo(a.date);
      if (dateCmp != 0) return dateCmp;
      return a.id.compareTo(b.id);
    });
    return result;
  }

  /// Builds a scope-filtered unified transaction feed directly from the canonical
  /// unfiltered [client] so every returned [UnifiedTransaction] references live
  /// [Portfolio], [Account], [PortfolioTransaction], and [AccountTransaction]
  /// objects (never detached clones, rewritten trade/transfer types, or synthetic
  /// `__envelope_div_*` accounts with fractionally scaled dividends).
  static List<UnifiedTransaction> buildScopedUnifiedTransactions(
    PortfolioClient client, {
    String? portfolioUuid,
    String? accountUuid,
  }) {
    final all = buildUnifiedTransactions(client);
    if (portfolioUuid == null && accountUuid == null) return all;

    if (accountUuid != null) {
      if (client.findAccountByUuid(accountUuid) == null) return all;
      return all.where((tx) => tx.account?.uuid == accountUuid).toList();
    }

    final port = client.findPortfolioByUuid(portfolioUuid);
    if (port == null) return all;

    // Include exclusive reference account (refCount == 1) transactions directly.
    String? exclusiveRefAccUuid;
    if (port.referenceAccountUuid != null) {
      final refCount = client.portfolios
          .where((p) => p.referenceAccountUuid == port.referenceAccountUuid)
          .length;
      if (refCount == 1) {
        exclusiveRefAccUuid = port.referenceAccountUuid;
      }
    }
    final includedAccUuids = <String>{?exclusiveRefAccUuid};

    // Reuse the exact envelope ownership & holding-date attribution engine so
    // shared-account dividends/taxes/fees never leak into unrelated portfolios.
    final attributedExcluded = _EnvelopeFilterEngine._computeExcludedSecurityIncomeEntries(
      client,
      port,
      includedAccUuids,
    );
    final attributedExcludedKeys = <(String accUuid, String txUuid)>{
      for (final item in attributedExcluded) (item.account.uuid, item.tx.uuid),
    };

    return all.where((tx) {
      if (tx.portfolio?.uuid == port.uuid) return true;
      final accUuid = tx.account?.uuid;
      if (exclusiveRefAccUuid != null && accUuid == exclusiveRefAccUuid) return true;

      final aTx = tx.accountTx;
      if (tx.portfolioTx == null &&
          aTx != null &&
          accUuid != null &&
          attributedExcludedKeys.contains((accUuid, aTx.uuid))) {
        return true;
      }
      return false;
    }).toList();
  }

  /// Resolves [tx] (which may originate from a detached scoped/filtered view or a
  /// synthetic `__envelope_div_*` account) back to its canonical live [UnifiedTransaction]
  /// in [client], or `null` if the transaction does not exist in [client].
  static UnifiedTransaction? resolveCanonicalTransaction(
    PortfolioClient client,
    UnifiedTransaction tx,
  ) {
    final targetPortfolioTxUuid = tx.portfolioTx?.uuid;
    final targetAccountTxUuid = tx.accountTx?.uuid;
    final targetId = tx.id;

    // 1. Direct match against canonical portfolio transactions.
    if (targetPortfolioTxUuid != null || targetId.isNotEmpty) {
      for (final port in client.portfolios) {
        for (final pTx in port.transactions) {
          if (pTx.uuid == targetPortfolioTxUuid || pTx.uuid == targetId) {
            return _buildCanonicalPortfolioUnified(client, port, pTx);
          }
        }
      }
    }

    // 2. Match against canonical account transactions (including unwrapping cash legs of buySell).
    final accLookupUuid = targetAccountTxUuid ?? targetId;
    if (accLookupUuid.isNotEmpty) {
      for (final acc in client.accounts) {
        for (final aTx in acc.transactions) {
          if (aTx.uuid != accLookupUuid) continue;
          if (aTx.crossEntry?.type == CrossEntryType.buySell &&
              aTx.crossEntry?.portfolioUuid != null &&
              aTx.crossEntry?.portfolioTransactionUuid != null) {
            final linkedPort = client.findPortfolioByUuid(aTx.crossEntry!.portfolioUuid);
            final linkedPTx = linkedPort?.transactions
                .where((t) => t.uuid == aTx.crossEntry!.portfolioTransactionUuid)
                .firstOrNull;
            if (linkedPort != null && linkedPTx != null) {
              return _buildCanonicalPortfolioUnified(client, linkedPort, linkedPTx);
            }
          }
          final sec = client.findSecurityByUuid(aTx.securityUuid);
          final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(
            client,
            aTx.amount,
            aTx.currencyCode,
            aTx.date,
            aTx.units,
          );
          return UnifiedTransaction(
            id: aTx.uuid,
            date: aTx.date,
            title: sec != null ? sec.name : acc.name,
            typeLabelKey: aTx.type.xmlName,
            amountNative: aTx.amount,
            currencyCode: aTx.currencyCode,
            amountBase: baseAmt,
            shares: aTx.shares,
            fees: aTx.fees,
            taxes: aTx.taxes,
            note: aTx.note,
            security: sec,
            account: acc,
            accountTx: aTx,
            isPositiveCashflow: aTx.type.isCredit,
          );
        }
      }
    }

    return null;
  }

  static UnifiedTransaction _buildCanonicalPortfolioUnified(
    PortfolioClient client,
    Portfolio port,
    PortfolioTransaction tx,
  ) {
    Account? linkedAcc;
    AccountTransaction? linkedAccTx;
    if (tx.crossEntry?.type == CrossEntryType.buySell &&
        tx.crossEntry?.accountTransactionUuid != null) {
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
    final baseAmt = PortfolioAnalyticsEngine._txAmountInBase(
      client,
      tx.amount,
      tx.currencyCode,
      tx.date,
      tx.units,
    );
    return UnifiedTransaction(
      id: tx.uuid,
      date: tx.date,
      title: sec?.name ?? currentAppL10n.unknownSecurity,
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
    );
  }

}
