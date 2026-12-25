part of '../portfolio_analytics.dart';

class _EnvelopeFilterEngine {
  /// Clones [acc] for a scoped envelope view, converting:
  /// 1. Any `transferIn`/`transferOut` whose counterparty account lies outside [includedAccUuids]
  ///    into `deposit`/`removal`.
  /// 2. Any `buy`/`sell` whose counterparty portfolio lies outside [includedPortUuids]
  ///    (for example when viewing a standalone cash account!) into `removal`/`deposit`.
  /// 3. In standalone cash-account views ([includedPortUuids] is empty), any security-linked
  ///    `dividends` or security-linked `taxes`/`taxRefund`/`fees`/`feesRefund` into
  ///    `deposit`/`removal` so external stock payouts/costs never distort cash-account TTWROR.
  /// This ensures TTWROR treats cross-envelope cash flows as external flows with zero false spikes/crashes.
  static Account _scopeAccount(
    Account acc,
    Set<String> includedAccUuids, {
    Set<String> includedPortUuids = const {},
  }) {
    final isStandaloneCashView = includedPortUuids.isEmpty;
    final scopedTxs = acc.transactions.map((tx) {
      if (tx.type == AccountTransactionType.transferIn) {
        final fromUuid = tx.crossEntry?.accountFromUuid;
        if (fromUuid == null || !includedAccUuids.contains(fromUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.deposit,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      } else if (tx.type == AccountTransactionType.transferOut) {
        final toUuid = tx.crossEntry?.accountToUuid;
        if (toUuid == null || !includedAccUuids.contains(toUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.removal,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      } else if (tx.type == AccountTransactionType.buy) {
        final portUuid = tx.crossEntry?.portfolioUuid;
        if (portUuid == null || !includedPortUuids.contains(portUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.removal,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      } else if (tx.type == AccountTransactionType.sell) {
        final portUuid = tx.crossEntry?.portfolioUuid;
        if (portUuid == null || !includedPortUuids.contains(portUuid)) {
          return AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: tx.currencyCode,
            amountRaw: tx.amountRaw,
            sharesRaw: tx.sharesRaw,
            type: AccountTransactionType.deposit,
            securityUuid: tx.securityUuid,
            note: tx.note,
            source: tx.source,
            units: tx.units,
            updatedAt: tx.updatedAt,
          );
        }
      } else if (isStandaloneCashView &&
          (tx.type == AccountTransactionType.dividends ||
              (tx.securityUuid != null &&
                  (tx.type == AccountTransactionType.taxes ||
                      tx.type == AccountTransactionType.taxRefund ||
                      tx.type == AccountTransactionType.fees ||
                      tx.type == AccountTransactionType.feesRefund)))) {
        // Security dividends & security-linked taxes/fees belong to external securities,
        // not internal return of a standalone cash account. Keep only GROSS_VALUE units
        // so FX conversion matches without polluting cash-account tax/fee totals.
        final grossUnits =
            tx.units.where((u) => u.type == TransactionUnitType.grossValue).toList();
        return AccountTransaction(
          uuid: tx.uuid,
          date: tx.date,
          currencyCode: tx.currencyCode,
          amountRaw: tx.amountRaw,
          sharesRaw: 0,
          type: tx.type.isCredit
              ? AccountTransactionType.deposit
              : AccountTransactionType.removal,
          securityUuid: tx.securityUuid,
          note: tx.note,
          source: tx.source,
          units: grossUnits,
          updatedAt: tx.updatedAt,
        );
      }
      return tx;
    }).toList();

    return Account(
      uuid: acc.uuid,
      name: acc.name,
      currencyCode: acc.currencyCode,
      isRetired: acc.isRetired,
      note: acc.note,
      updatedAt: acc.updatedAt,
      transactions: scopedTxs,
    );
  }

  // ===========================================================================
  // v1.3.0 ANALYTICS: ENVELOPE FILTERING, BUY-ONLY REBALANCE, FIRE & FORECAST
  // ===========================================================================

  /// Creates a lightweight filtered view of [client] scoped to a single [portfolioUuid]
  /// or a single [accountUuid]. Any Buy/Sell whose linked cash account is outside the
  /// scope, and any cross-scope cash or security transfer, is transparently converted
  /// to an external flow so TTWROR, IRR, and invested capital remain mathematically exact.
  static PortfolioClient createFilteredClient(
    PortfolioClient client, {
    String? portfolioUuid,
    String? accountUuid,
  }) {
    if (portfolioUuid == null && accountUuid == null) return client;

    if (accountUuid != null) {
      final acc = client.findAccountByUuid(accountUuid);
      if (acc == null) return client;
      final scopedAcc = _scopeAccount(acc, {acc.uuid});
      return PortfolioClient(
        version: client.version,
        baseCurrency: client.baseCurrency,
        securities: client.securities,
        accounts: [scopedAcc],
        portfolios: const [],
        taxonomies: client.taxonomies,
        watchlists: client.watchlists,
        plans: client.plans,
        exchangeRates: client.exchangeRates,
      );
    }

    final port = client.findPortfolioByUuid(portfolioUuid);
    if (port == null) return client;

    // Include reference account only if it belongs exclusively to this portfolio
    final rawAccounts = <Account>[];
    if (port.referenceAccountUuid != null) {
      final refCount = client.portfolios
          .where((p) => p.referenceAccountUuid == port.referenceAccountUuid)
          .length;
      if (refCount == 1) {
        final refAcc = client.findAccountByUuid(port.referenceAccountUuid);
        if (refAcc != null) rawAccounts.add(refAcc);
      }
    }
    final includedAccUuids = rawAccounts.map((a) => a.uuid).toSet();
    final includedAccounts = <Account>[
      for (final acc in rawAccounts)
        _scopeAccount(
          acc,
          includedAccUuids,
          includedPortUuids: {port.uuid},
        ),
    ];

    // Attribute security-linked dividends/taxes/fees from excluded accounts
    // (shared reference accounts where refCount > 1, or secondary multi-currency accounts)
    // via zero-balance pass-through accounts so TTWROR, IRR, absolute gain, dividends,
    // and forecasts remain exact without leaking external cash balances.
    final passThroughAccounts = _buildExcludedSecurityIncomeAccounts(
      client,
      port,
      includedAccUuids,
    );
    includedAccounts.addAll(passThroughAccounts);

    // Preserve exact FIFO cost-basis lots carried across internal depot transfers
    // into [port] before isolating [port] into its own scoped client.
    final transferredFifoLots = _computeTransferredFifoLotsForPortfolio(client, port);

    // Clone portfolio transactions:
    // 1. Convert Buy/Sell whose cash account is excluded into DeliveryInbound/Outbound
    // 2. Keep TransferIn/TransferOut intact (NEVER rewrite to DeliveryInbound/Outbound!)
    //    so statement_engine.dart preserves FIFO cost basis without booking fake realized
    //    capital gains, and performance_engine.dart values cross-envelope transfers at
    //    market value even when amountRaw == 0.
    final scopedTxs = port.transactions.map((tx) {
      final linkedAcc = tx.crossEntry?.accountUuid;
      final accountIncluded = linkedAcc != null && includedAccUuids.contains(linkedAcc);
      if (!accountIncluded && tx.type == PortfolioTransactionType.buy) {
        return PortfolioTransaction(
          uuid: tx.uuid,
          date: tx.date,
          currencyCode: tx.currencyCode,
          amountRaw: tx.amountRaw,
          sharesRaw: tx.sharesRaw,
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: tx.securityUuid,
          note: tx.note,
          units: tx.units,
          updatedAt: tx.updatedAt,
        );
      }
      if (!accountIncluded && tx.type == PortfolioTransactionType.sell) {
        return PortfolioTransaction(
          uuid: tx.uuid,
          date: tx.date,
          currencyCode: tx.currencyCode,
          amountRaw: tx.amountRaw,
          sharesRaw: tx.sharesRaw,
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: tx.securityUuid,
          note: tx.note,
          units: tx.units,
          updatedAt: tx.updatedAt,
        );
      }
      return tx;
    }).toList();

    final scopedPort = Portfolio(
      uuid: port.uuid,
      name: port.name,
      referenceAccountUuid: rawAccounts.isNotEmpty ? rawAccounts.first.uuid : null,
      isRetired: port.isRetired,
      note: port.note,
      transactions: scopedTxs,
      updatedAt: port.updatedAt,
    );

    return PortfolioClient(
      version: client.version,
      baseCurrency: client.baseCurrency,
      securities: client.securities,
      accounts: includedAccounts,
      portfolios: [scopedPort],
      taxonomies: client.taxonomies,
      watchlists: client.watchlists,
      plans: client.plans,
      exchangeRates: client.exchangeRates,
      transientTransferFifoLots: transferredFifoLots,
    );
  }

  /// Runs a chronological per-portfolio FIFO simulation across all portfolios in [client]
  /// to compute the exact carried-over FIFO lots `(shares, costBasisBase)` entering
  /// [targetPort] via `transferIn` transactions.
  static Map<String, List<TransferredFifoLot>> _computeTransferredFifoLotsForPortfolio(
    PortfolioClient client,
    Portfolio targetPort,
  ) {
    final hasTransferIn = targetPort.transactions.any(
      (tx) => tx.type == PortfolioTransactionType.transferIn,
    );
    if (!hasTransferIn) return const {};

    final allEntries = <(String portUuid, PortfolioTransaction tx)>[];
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        allEntries.add((p.uuid, tx));
      }
    }

    int typePriority(PortfolioTransactionType type) {
      switch (type) {
        case PortfolioTransactionType.buy:
        case PortfolioTransactionType.deliveryInbound:
          return 0;
        case PortfolioTransactionType.transferOut:
          return 1;
        case PortfolioTransactionType.transferIn:
          return 2;
        case PortfolioTransactionType.sell:
        case PortfolioTransactionType.deliveryOutbound:
          return 3;
      }
    }

    allEntries.sort((a, b) {
      final dayCmp = PortfolioAnalyticsEngine._dayKey(a.$2.date)
          .compareTo(PortfolioAnalyticsEngine._dayKey(b.$2.date));
      if (dayCmp != 0) return dayCmp;
      final pCmp = typePriority(a.$2.type).compareTo(typePriority(b.$2.type));
      if (pCmp != 0) return pCmp;
      final tsCmp = a.$2.date.compareTo(b.$2.date);
      if (tsCmp != 0) return tsCmp;
      return a.$2.uuid.compareTo(b.$2.uuid);
    });

    final secByUuid = {for (final s in client.securities) s.uuid: s};
    final lotsByPortSec = <String, Map<String, List<_FifoLot>>>{};
    final pendingByToTxUuid = <String, List<TransferredFifoLot>>{};
    final pendingFallbackBySec =
        <String, List<(double shares, List<TransferredFifoLot> lots)>>{};
    final result = <String, List<TransferredFifoLot>>{};

    double fallbackCostBase(PortfolioTransaction tx) {
      final amountBase = PortfolioAnalyticsEngine._txAmountInBase(
        client,
        tx.amount,
        tx.currencyCode,
        tx.date,
        tx.units,
      );
      if (amountBase > 1e-9) return amountBase;
      final sec = secByUuid[tx.securityUuid];
      final priceNative = sec?.getPriceOnOrNull(tx.date);
      if (sec != null && priceNative != null && priceNative > 1e-9) {
        return client.convertCurrency(
          tx.shares * priceNative,
          sec.currencyCode,
          client.baseCurrency,
          tx.date,
        );
      }
      return 0.0;
    }

    for (final (portUuid, tx) in allEntries) {
      if (tx.shares <= 1e-9) continue;
      final portLots = lotsByPortSec.putIfAbsent(portUuid, () => {});
      final lots = portLots.putIfAbsent(tx.securityUuid, () => []);

      switch (tx.type) {
        case PortfolioTransactionType.buy:
        case PortfolioTransactionType.deliveryInbound:
          final amountBase = PortfolioAnalyticsEngine._txAmountInBase(
            client,
            tx.amount,
            tx.currencyCode,
            tx.date,
            tx.units,
          );
          lots.add(_FifoLot(tx.shares, amountBase));

        case PortfolioTransactionType.sell:
        case PortfolioTransactionType.deliveryOutbound:
          double remaining = tx.shares;
          while (remaining > 1e-9 && lots.isNotEmpty) {
            final lot = lots.first;
            if (lot.shares <= remaining + 1e-9) {
              remaining -= lot.shares;
              lots.removeAt(0);
            } else {
              final ratio = remaining / lot.shares;
              lot.costBasisBase -= lot.costBasisBase * ratio;
              lot.shares -= remaining;
              remaining = 0.0;
            }
          }

        case PortfolioTransactionType.transferOut:
          double remaining = tx.shares;
          final popped = <TransferredFifoLot>[];
          while (remaining > 1e-9 && lots.isNotEmpty) {
            final lot = lots.first;
            if (lot.shares <= remaining + 1e-9) {
              popped.add(TransferredFifoLot(
                shares: lot.shares,
                costBasisBase: lot.costBasisBase,
              ));
              remaining -= lot.shares;
              lots.removeAt(0);
            } else {
              final ratio = remaining / lot.shares;
              final costPart = lot.costBasisBase * ratio;
              popped.add(TransferredFifoLot(
                shares: remaining,
                costBasisBase: costPart,
              ));
              lot.shares -= remaining;
              lot.costBasisBase -= costPart;
              remaining = 0.0;
            }
          }
          if (remaining > 1e-9) {
            final fallbackUnit = fallbackCostBase(tx) / tx.shares;
            popped.add(TransferredFifoLot(
              shares: remaining,
              costBasisBase: fallbackUnit * remaining,
            ));
          }
          final toTxUuid = tx.crossEntry?.portfolioToTxUuid;
          if (toTxUuid != null && toTxUuid.isNotEmpty) {
            pendingByToTxUuid[toTxUuid] = popped;
          } else {
            pendingFallbackBySec
                .putIfAbsent(tx.securityUuid, () => [])
                .add((tx.shares, popped));
          }

        case PortfolioTransactionType.transferIn:
          List<TransferredFifoLot>? incoming = pendingByToTxUuid.remove(tx.uuid);
          if (incoming == null) {
            final queue = pendingFallbackBySec[tx.securityUuid];
            if (queue != null && queue.isNotEmpty) {
              final idx = queue.indexWhere((e) => (e.$1 - tx.shares).abs() <= 1e-6);
              if (idx >= 0) {
                incoming = queue.removeAt(idx).$2;
              }
            }
          }
          incoming ??= [
            TransferredFifoLot(
              shares: tx.shares,
              costBasisBase: fallbackCostBase(tx),
            ),
          ];
          for (final l in incoming) {
            lots.add(_FifoLot(l.shares, l.costBasisBase));
          }
          if (portUuid == targetPort.uuid) {
            result[tx.uuid] = List<TransferredFifoLot>.unmodifiable(incoming);
          }
      }
    }

    return result;
  }

  /// Builds retired zero-balance pass-through accounts (one per currency) containing
  /// security-linked dividends/taxes/fees from accounts outside [includedAccUuids]
  /// that belong to [port], paired with offsetting same-day sweep transactions so
  /// cash balances remain 0 while TTWROR, IRR, and absolute gain include the income.
  static List<Account> _buildExcludedSecurityIncomeAccounts(
    PortfolioClient client,
    Portfolio port,
    Set<String> includedAccUuids,
  ) {
    final portSecUuids = <String>{};
    final otherPortSecUuids = <String>{};
    final portDeltas = <String, List<(int dayKey, double delta)>>{};
    final totalDeltas = <String, List<(int dayKey, double delta)>>{};
    final refCountByAcc = <String, int>{};

    for (final p in client.portfolios) {
      final refUuid = p.referenceAccountUuid;
      if (refUuid != null) {
        refCountByAcc[refUuid] = (refCountByAcc[refUuid] ?? 0) + 1;
      }
      final isTarget = p.uuid == port.uuid;
      for (final tx in p.transactions) {
        final dayKey = PortfolioAnalyticsEngine._dayKey(tx.date);
        final delta = tx.type.isPurchaseOrInbound ? tx.shares : -tx.shares;
        totalDeltas.putIfAbsent(tx.securityUuid, () => []).add((dayKey, delta));
        if (isTarget) {
          portSecUuids.add(tx.securityUuid);
          portDeltas.putIfAbsent(tx.securityUuid, () => []).add((dayKey, delta));
        } else {
          otherPortSecUuids.add(tx.securityUuid);
        }
      }
    }

    if (portSecUuids.isEmpty) return const [];

    Map<String, List<(int, double)>> buildTimelines(
      Map<String, List<(int, double)>> raw,
    ) {
      final result = <String, List<(int, double)>>{};
      raw.forEach((secUuid, deltas) {
        deltas.sort((a, b) => a.$1.compareTo(b.$1));
        final tl = <(int, double)>[];
        double running = 0.0;
        for (final d in deltas) {
          running += d.$2;
          if (tl.isNotEmpty && tl.last.$1 == d.$1) {
            tl[tl.length - 1] = (d.$1, running);
          } else {
            tl.add((d.$1, running));
          }
        }
        result[secUuid] = tl;
      });
      return result;
    }

    final portTimelines = buildTimelines(portDeltas);
    final totalTimelines = buildTimelines(totalDeltas);

    double sharesOnDate(Map<String, List<(int, double)>> timelines, String secUuid, DateTime date) {
      final tl = timelines[secUuid];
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

    final txsByCurrency = <String, List<AccountTransaction>>{};

    for (final acc in client.accounts) {
      if (includedAccUuids.contains(acc.uuid)) continue;
      // Skip exclusive reference accounts (refCount == 1) of other portfolios
      // to avoid cross-portfolio dividend double-counting ("dividend theft").
      // Only scan shared reference accounts (refCount > 1) or unreferenced
      // secondary accounts (refCount == 0).
      if (refCountByAcc[acc.uuid] == 1 && port.referenceAccountUuid != acc.uuid) {
        continue;
      }
      for (final tx in acc.transactions) {
        final secUuid = tx.securityUuid;
        if (secUuid == null || !portSecUuids.contains(secUuid)) continue;
        final isIncomeOrCost = tx.type == AccountTransactionType.dividends ||
            tx.type == AccountTransactionType.taxes ||
            tx.type == AccountTransactionType.taxRefund ||
            tx.type == AccountTransactionType.fees ||
            tx.type == AccountTransactionType.feesRefund;
        if (!isIncomeOrCost) continue;

        final portShares = sharesOnDate(portTimelines, secUuid, tx.date);
        final totalShares = sharesOnDate(totalTimelines, secUuid, tx.date);
        double ratio;
        if (portShares > 1e-8) {
          ratio = totalShares > 1e-8 ? (portShares / totalShares).clamp(0.0, 1.0) : 1.0;
        } else if (!otherPortSecUuids.contains(secUuid)) {
          // Ex-dividend / pay-date lag after closing a position exclusive to this portfolio
          ratio = 1.0;
        } else {
          continue;
        }
        if (ratio <= 1e-6) continue;

        final isFull = (ratio - 1.0).abs() < 1e-9;
        final scaledAmountRaw = isFull ? tx.amountRaw : (tx.amountRaw * ratio).round();
        if (scaledAmountRaw == 0) continue;
        final scaledSharesRaw = isFull ? tx.sharesRaw : (tx.sharesRaw * ratio).round();
        final scaledUnits = isFull
            ? tx.units
            : tx.units
                .map(
                  (u) => TransactionUnit(
                    type: u.type,
                    currencyCode: u.currencyCode,
                    amountRaw: (u.amountRaw * ratio).round(),
                    forexCurrencyCode: u.forexCurrencyCode,
                    forexAmountRaw:
                        u.forexAmountRaw == null ? null : (u.forexAmountRaw! * ratio).round(),
                    exchangeRate: u.exchangeRate,
                  ),
                )
                .toList();

        final curr = (tx.currencyCode.isNotEmpty ? tx.currencyCode : acc.currencyCode).trim();
        final bucket = txsByCurrency.putIfAbsent(curr, () => []);

        bucket.add(
          AccountTransaction(
            uuid: tx.uuid,
            date: tx.date,
            currencyCode: curr,
            amountRaw: scaledAmountRaw,
            sharesRaw: scaledSharesRaw,
            type: tx.type,
            securityUuid: secUuid,
            note: tx.note,
            source: tx.source,
            units: scaledUnits,
            updatedAt: tx.updatedAt,
          ),
        );

        // Keep only GROSS_VALUE units on the sweep so FX conversion matches 1:1
        // without double-counting TAX/FEE units.
        final sweepUnits = scaledUnits
            .where((u) => u.type == TransactionUnitType.grossValue)
            .toList();
        bucket.add(
          AccountTransaction(
            uuid: '${tx.uuid}_sweep',
            date: tx.date,
            currencyCode: curr,
            amountRaw: scaledAmountRaw,
            sharesRaw: 0,
            type: tx.type.isCredit
                ? AccountTransactionType.removal
                : AccountTransactionType.deposit,
            source: PortfolioAnalyticsEngine._envelopeDividendSweepSource,
            units: sweepUnits,
            updatedAt: tx.updatedAt,
          ),
        );
      }
    }

    return [
      for (final entry in txsByCurrency.entries)
        Account(
          uuid: '__envelope_div_${port.uuid}_${entry.key}__',
          name: '${port.name} (${entry.key})',
          currencyCode: entry.key,
          isRetired: true,
          transactions: entry.value,
        ),
    ];
  }

}
