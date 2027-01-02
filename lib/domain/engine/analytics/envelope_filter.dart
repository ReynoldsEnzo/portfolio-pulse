part of '../portfolio_analytics.dart';

class _EnvelopeFilterEngine {
  static const String envelopeDividendAccountPrefix = '__envelope_div_';

  static bool isSyntheticEnvelopeAccountUuid(String uuid) =>
      uuid.startsWith(envelopeDividendAccountPrefix);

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

    // Group by calendar day and topologically order same-day transfer chains (e.g.
    // P1 -> P2 -> P3 on the same day) so P1->P2 executes its transferOut+transferIn
    // pair before P2->P3 pops P2's FIFO lots.
    final byDay = <int, List<(String portUuid, PortfolioTransaction tx)>>{};
    for (final e in allEntries) {
      final dayKey = PortfolioAnalyticsEngine._dayKey(e.$2.date);
      byDay.putIfAbsent(dayKey, () => []).add(e);
    }
    final sortedDays = byDay.keys.toList()..sort();
    final orderedEntries = <(String portUuid, PortfolioTransaction tx)>[];

    int compareEntry(
      (String portUuid, PortfolioTransaction tx) a,
      (String portUuid, PortfolioTransaction tx) b,
    ) {
      final tsCmp = a.$2.date.compareTo(b.$2.date);
      if (tsCmp != 0) return tsCmp;
      return a.$2.uuid.compareTo(b.$2.uuid);
    }

    for (final day in sortedDays) {
      final dayList = byDay[day]!;
      final buys = <(String, PortfolioTransaction)>[];
      final outs = <(String, PortfolioTransaction)>[];
      final ins = <(String, PortfolioTransaction)>[];
      final sells = <(String, PortfolioTransaction)>[];

      for (final item in dayList) {
        switch (item.$2.type) {
          case PortfolioTransactionType.buy:
          case PortfolioTransactionType.deliveryInbound:
            buys.add(item);
          case PortfolioTransactionType.transferOut:
            outs.add(item);
          case PortfolioTransactionType.transferIn:
            ins.add(item);
          case PortfolioTransactionType.sell:
          case PortfolioTransactionType.deliveryOutbound:
            sells.add(item);
        }
      }

      buys.sort(compareEntry);
      outs.sort(compareEntry);
      ins.sort(compareEntry);
      sells.sort(compareEntry);

      if (outs.isEmpty && ins.isEmpty) {
        orderedEntries.addAll(buys);
        orderedEntries.addAll(sells);
        continue;
      }

      // Pair same-day transferOut -> transferIn legs so chained transfers execute in order
      final inByUuid = <String, (String, PortfolioTransaction)>{
        for (final item in ins) item.$2.uuid: item,
      };
      final consumedInUuids = <String>{};
      final pairs = <({
        (String, PortfolioTransaction) outEntry,
        (String, PortfolioTransaction)? inEntry,
      })>[];

      for (final outItem in outs) {
        final toTxUuid = outItem.$2.crossEntry?.portfolioToTxUuid;
        (String, PortfolioTransaction)? matchedIn;
        if (toTxUuid != null && !consumedInUuids.contains(toTxUuid)) {
          matchedIn = inByUuid[toTxUuid];
        }
        if (matchedIn == null) {
          for (final cand in ins) {
            if (consumedInUuids.contains(cand.$2.uuid)) continue;
            if (cand.$1 != outItem.$1 &&
                cand.$2.securityUuid == outItem.$2.securityUuid &&
                (cand.$2.shares - outItem.$2.shares).abs() <= 1e-6) {
              matchedIn = cand;
              break;
            }
          }
        }
        if (matchedIn != null) {
          consumedInUuids.add(matchedIn.$2.uuid);
        }
        pairs.add((outEntry: outItem, inEntry: matchedIn));
      }

      // Separate buys whose (portUuid, secUuid) also receives a same-day paired
      // transferIn so we preserve exact (timestamp, uuid) ordering between transferIn
      // and buy (matching _StatementEngine's inbound sort), while still keeping buys
      // ahead of same-day sells/transferOuts on that (portUuid, secUuid).
      final pairedDestKeys = <(String, String)>{
        for (final p in pairs)
          if (p.inEntry != null) (p.inEntry!.$1, p.inEntry!.$2.securityUuid),
      };
      final phase1Inbounds = <(String, PortfolioTransaction)>[];
      final deferredBuys = <(String, PortfolioTransaction)>[];
      for (final b in buys) {
        if (pairedDestKeys.contains((b.$1, b.$2.securityUuid))) {
          deferredBuys.add(b);
        } else {
          phase1Inbounds.add(b);
        }
      }
      for (final inItem in ins) {
        if (!consumedInUuids.contains(inItem.$2.uuid)) {
          phase1Inbounds.add(inItem);
        }
      }
      phase1Inbounds.sort(compareEntry);
      orderedEntries.addAll(phase1Inbounds);

      // Kahn's topological sort over same-day Phase 2 events (transfer pairs + deferred buys + sells):
      // - transfer pair i precedes transfer pair j if i delivers S into P and j transfers S out of P
      // - transfer pair i precedes sell k if i delivers S into P and k sells S from P
      // - deferred buy b precedes sell k or transferOut j on the same (P, S)
      // Independent same-day events (e.g. a 09:00 sell and a 14:00 transferOut in P1, or a
      // 09:00 transferIn and a 14:00 buy in P2) have no dependency edge and are emitted in
      // exact (timestamp, uuid) order, matching _StatementEngine's FIFO lot order identically!
      final buyOffset = pairs.length;
      final sellOffset = pairs.length + deferredBuys.length;
      final totalNodes = sellOffset + sells.length;
      if (totalNodes <= 1) {
        for (final pair in pairs) {
          orderedEntries.add(pair.outEntry);
          if (pair.inEntry != null) orderedEntries.add(pair.inEntry!);
        }
        orderedEntries.addAll(deferredBuys);
        orderedEntries.addAll(sells);
      } else {
        final adj = List<List<int>>.generate(totalNodes, (_) => []);
        final inDeg = List<int>.filled(totalNodes, 0);
        for (int i = 0; i < pairs.length; i++) {
          final dest = pairs[i].inEntry;
          if (dest == null) continue;
          // Pair -> Pair dependency (chained transfers P1 -> P2 -> P3)
          for (int j = 0; j < pairs.length; j++) {
            if (i == j) continue;
            if (pairs[j].outEntry.$1 == dest.$1 &&
                pairs[j].outEntry.$2.securityUuid == dest.$2.securityUuid) {
              adj[i].add(j);
              inDeg[j]++;
            }
          }
          // Pair -> Sell dependency (transferIn into P precedes sell in P on same day)
          for (int s = 0; s < sells.length; s++) {
            if (sells[s].$1 == dest.$1 && sells[s].$2.securityUuid == dest.$2.securityUuid) {
              final sellNode = sellOffset + s;
              adj[i].add(sellNode);
              inDeg[sellNode]++;
            }
          }
        }
        // Deferred Buy -> same-(P, S) outflows (transferOut & sell)
        for (int b = 0; b < deferredBuys.length; b++) {
          final buyNode = buyOffset + b;
          final buyEntry = deferredBuys[b];
          for (int j = 0; j < pairs.length; j++) {
            if (pairs[j].outEntry.$1 == buyEntry.$1 &&
                pairs[j].outEntry.$2.securityUuid == buyEntry.$2.securityUuid) {
              adj[buyNode].add(j);
              inDeg[j]++;
            }
          }
          for (int s = 0; s < sells.length; s++) {
            if (sells[s].$1 == buyEntry.$1 &&
                sells[s].$2.securityUuid == buyEntry.$2.securityUuid) {
              final sellNode = sellOffset + s;
              adj[buyNode].add(sellNode);
              inDeg[sellNode]++;
            }
          }
        }

        (String, PortfolioTransaction) nodeSortKey(int node) {
          if (node < buyOffset) return pairs[node].outEntry;
          if (node < sellOffset) return deferredBuys[node - buyOffset];
          return sells[node - sellOffset];
        }

        void emitNode(int node) {
          if (node < buyOffset) {
            orderedEntries.add(pairs[node].outEntry);
            if (pairs[node].inEntry != null) orderedEntries.add(pairs[node].inEntry!);
          } else if (node < sellOffset) {
            orderedEntries.add(deferredBuys[node - buyOffset]);
          } else {
            orderedEntries.add(sells[node - sellOffset]);
          }
        }

        final ready = <int>[
          for (int i = 0; i < totalNodes; i++)
            if (inDeg[i] == 0) i,
        ];
        final emitted = List<bool>.filled(totalNodes, false);
        while (ready.isNotEmpty) {
          ready.sort((a, b) => compareEntry(nodeSortKey(a), nodeSortKey(b)));
          final cur = ready.removeAt(0);
          emitted[cur] = true;
          emitNode(cur);
          for (final next in adj[cur]) {
            inDeg[next]--;
            if (inDeg[next] == 0 && !emitted[next]) {
              ready.add(next);
            }
          }
        }
        // Fallback for any cyclic same-day transfers (e.g. P1->P2 and P2->P1): emit
        // transfer pairs & deferred buys before sells, preserving timestamp order within each.
        final remaining = <int>[
          for (int i = 0; i < totalNodes; i++)
            if (!emitted[i]) i,
        ]..sort((a, b) {
            final aIsSell = a >= sellOffset ? 1 : 0;
            final bIsSell = b >= sellOffset ? 1 : 0;
            if (aIsSell != bIsSell) return aIsSell.compareTo(bIsSell);
            return compareEntry(nodeSortKey(a), nodeSortKey(b));
          });
        for (final node in remaining) {
          emitNode(node);
        }
      }
    }

    final secByUuid = {for (final s in client.securities) s.uuid: s};
    final lotsByPortSec = <String, Map<String, Queue<_FifoLot>>>{};
    final shortLotsByPortSec = <String, Map<String, Queue<_FifoLot>>>{};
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

    for (final (portUuid, tx) in orderedEntries) {
      if (tx.shares <= 1e-9) continue;
      final portLots = lotsByPortSec.putIfAbsent(portUuid, () => {});
      final lots = portLots.putIfAbsent(tx.securityUuid, () => Queue<_FifoLot>());
      final portShortLots = shortLotsByPortSec.putIfAbsent(portUuid, () => {});
      final shortLots = portShortLots.putIfAbsent(tx.securityUuid, () => Queue<_FifoLot>());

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
          double remainingToBuy = tx.shares;
          double remainingCost = amountBase;
          // Mirror _StatementEngine: cover open short lots in FIFO order first so
          // short-cover buys never create phantom long lots!
          while (remainingToBuy > 1e-9 && shortLots.isNotEmpty) {
            final sLot = shortLots.first;
            if (sLot.shares <= remainingToBuy + 1e-9) {
              final coverCost = remainingCost * (sLot.shares / remainingToBuy);
              remainingToBuy -= sLot.shares;
              remainingCost -= coverCost;
              shortLots.removeFirst();
            } else {
              final ratio = remainingToBuy / sLot.shares;
              sLot.costBasisBase -= sLot.costBasisBase * ratio;
              sLot.shares -= remainingToBuy;
              remainingToBuy = 0.0;
              remainingCost = 0.0;
            }
          }
          if (remainingToBuy > 1e-9) {
            lots.add(_FifoLot(remainingToBuy, remainingCost));
          }

        case PortfolioTransactionType.sell:
        case PortfolioTransactionType.deliveryOutbound:
          final amountBase = PortfolioAnalyticsEngine._txAmountInBase(
            client,
            tx.amount,
            tx.currencyCode,
            tx.date,
            tx.units,
          );
          double remaining = tx.shares;
          while (remaining > 1e-9 && lots.isNotEmpty) {
            final lot = lots.first;
            if (lot.shares <= remaining + 1e-9) {
              remaining -= lot.shares;
              lots.removeFirst();
            } else {
              final ratio = remaining / lot.shares;
              lot.costBasisBase -= lot.costBasisBase * ratio;
              lot.shares -= remaining;
              remaining = 0.0;
            }
          }
          if (remaining > 1e-9) {
            final shortProceeds = amountBase * (remaining / tx.shares);
            shortLots.add(_FifoLot(remaining, shortProceeds));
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
              lots.removeFirst();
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
            final fallbackBasis = fallbackUnit * remaining;
            popped.add(TransferredFifoLot(
              shares: remaining,
              costBasisBase: fallbackBasis,
            ));
            shortLots.add(_FifoLot(remaining, fallbackBasis, fromTransfer: true));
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
            double remainingIn = l.shares;
            double remainingCost = l.costBasisBase;
            while (remainingIn > 1e-9 && shortLots.isNotEmpty) {
              final sLot = shortLots.first;
              if (sLot.shares <= remainingIn + 1e-9) {
                final coverCost = remainingCost * (sLot.shares / remainingIn);
                remainingIn -= sLot.shares;
                remainingCost -= coverCost;
                shortLots.removeFirst();
              } else {
                final ratio = remainingIn / sLot.shares;
                sLot.costBasisBase -= sLot.costBasisBase * ratio;
                sLot.shares -= remainingIn;
                remainingIn = 0.0;
                remainingCost = 0.0;
              }
            }
            if (remainingIn > 1e-9) {
              lots.add(_FifoLot(remainingIn, remainingCost));
            }
          }
          if (portUuid == targetPort.uuid) {
            result[tx.uuid] = List<TransferredFifoLot>.unmodifiable(incoming);
          }
      }
    }

    return result;
  }

  /// Computes the security-linked income/cost transactions from accounts outside
  /// [includedAccUuids] that are attributed to [port], along with each transaction's
  /// ownership ratio `(0, 1]`. Shared by both `_buildExcludedSecurityIncomeAccounts`
  /// (for scoped analytics) and `buildScopedUnifiedTransactions` (for scoped UI lists)
  /// so ownership rules can never diverge.
  static List<({Account account, AccountTransaction tx, double ratio})>
      _computeExcludedSecurityIncomeEntries(
    PortfolioClient client,
    Portfolio port,
    Set<String> includedAccUuids,
  ) {
    final portSecUuids = <String>{};
    final allPortUuids = <String>{};
    final secUuidsByPort = <String, Set<String>>{};
    final deltasByPort = <String, Map<String, List<(int dayKey, double delta)>>>{};
    final refOwnersByAcc = <String, Set<String>>{};
    final crossEntryOwnersByAccSec = <(String accUuid, String secUuid), Set<String>>{};

    for (final p in client.portfolios) {
      allPortUuids.add(p.uuid);
      final refUuid = p.referenceAccountUuid;
      if (refUuid != null) {
        refOwnersByAcc.putIfAbsent(refUuid, () => <String>{}).add(p.uuid);
      }
      final pSecs = secUuidsByPort.putIfAbsent(p.uuid, () => <String>{});
      final pDeltas = deltasByPort.putIfAbsent(p.uuid, () => {});
      final isTarget = p.uuid == port.uuid;
      for (final tx in p.transactions) {
        final dayKey = PortfolioAnalyticsEngine._dayKey(tx.date);
        final delta = tx.type.isPurchaseOrInbound ? tx.shares : -tx.shares;
        pSecs.add(tx.securityUuid);
        pDeltas.putIfAbsent(tx.securityUuid, () => []).add((dayKey, delta));
        if (isTarget) {
          portSecUuids.add(tx.securityUuid);
        }
        final linkedAcc = tx.crossEntry?.accountUuid;
        if (linkedAcc != null &&
            (tx.type == PortfolioTransactionType.buy ||
                tx.type == PortfolioTransactionType.sell)) {
          crossEntryOwnersByAccSec
              .putIfAbsent((linkedAcc, tx.securityUuid), () => <String>{})
              .add(p.uuid);
        }
      }
    }

    if (portSecUuids.isEmpty) return const [];

    // Build per-security depot transfer graph (P_from -> P_to) so portfolios that
    // received transferred shares inherit dividend/tax/fee eligibility on unreferenced
    // accounts instead of permanently attributing post-transfer payouts to the sender!
    final transferTargetsBySec = <String, Map<String, Set<String>>>{};
    final portTransfers = PortfolioAnalyticsEngine._pairInternalPortfolioTransfers(client);
    for (final pair in portTransfers.pairs) {
      transferTargetsBySec
          .putIfAbsent(pair.outTx.securityUuid, () => {})
          .putIfAbsent(pair.outPort.uuid, () => <String>{})
          .add(pair.inPort.uuid);
    }
    final exclusiveRefAccByPort = <String, String>{};
    for (final p in client.portfolios) {
      final refUuid = p.referenceAccountUuid;
      if (refUuid != null && refOwnersByAcc[refUuid]?.length == 1) {
        exclusiveRefAccByPort[p.uuid] = refUuid;
      }
    }

    Set<String> expandWithTransfers(
      Set<String> seeds,
      String secUuid, {
      bool skipExclusiveRefTargets = false,
    }) {
      final graph = transferTargetsBySec[secUuid];
      if (graph == null || graph.isEmpty) return seeds;
      final visited = <String>{...seeds};
      final queue = <String>[...seeds];
      while (queue.isNotEmpty) {
        final cur = queue.removeLast();
        final nexts = graph[cur];
        if (nexts == null) continue;
        for (final next in nexts) {
          if (skipExclusiveRefTargets && exclusiveRefAccByPort.containsKey(next)) {
            continue;
          }
          if (visited.add(next)) {
            queue.add(next);
          }
        }
      }
      return visited;
    }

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

    final timelinesByPort = <String, Map<String, List<(int, double)>>>{
      for (final entry in deltasByPort.entries) entry.key: buildTimelines(entry.value),
    };

    int upperBoundIdx(List<(int, double)> tl, int target) {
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
      return best;
    }

    double sharesOnDate(
      Map<String, List<(int, double)>>? timelines,
      String secUuid,
      int targetDayKey,
    ) {
      final tl = timelines?[secUuid];
      if (tl == null || tl.isEmpty) return 0.0;
      final best = upperBoundIdx(tl, targetDayKey);
      return best >= 0 ? tl[best].$2 : 0.0;
    }

    /// Finds the most recent positive holding of [secUuid] closed on or before
    /// [targetDayKey] (e.g. sold between ex-date and pay-date), returning
    /// `(closeDayKey, sharesHeldBeforeClose)`.
    ({int closeDayKey, double shares})? lastPositiveHoldingBefore(
      Map<String, List<(int, double)>>? timelines,
      String secUuid,
      int targetDayKey,
    ) {
      final tl = timelines?[secUuid];
      if (tl == null || tl.isEmpty) return null;
      final best = upperBoundIdx(tl, targetDayKey);
      if (best <= 0) return null;
      for (int i = best - 1; i >= 0; i--) {
        if (tl[i].$2 > 1e-8) {
          return (closeDayKey: tl[i + 1].$1, shares: tl[i].$2);
        }
      }
      return null;
    }

    final attributed = <({Account account, AccountTransaction tx, double ratio})>[];

    for (final acc in client.accounts) {
      if (includedAccUuids.contains(acc.uuid)) continue;
      final refOwners = refOwnersByAcc[acc.uuid];
      // Exclusive reference account of another portfolio: already included 100%
      // in that owner portfolio's scoped view, so never double-count it here.
      if (refOwners != null && refOwners.length == 1 && !refOwners.contains(port.uuid)) {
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

        // Partition income/costs strictly among the portfolios eligible for (acc, secUuid):
        // - Shared reference account (refCount > 1): its referencing portfolios (plus any
        //   portfolio with a direct buy/sell cross-entry for this security on this account,
        //   and any transfer recipients that lack their own exclusive reference account).
        // - Unreferenced secondary account (refCount == 0): transitive transfer closure of
        //   portfolios with a direct buy/sell cross-entry for this security on this account,
        //   or all portfolios if none.
        final directOwners = crossEntryOwnersByAccSec[(acc.uuid, secUuid)];
        final Set<String> eligiblePorts;
        if (refOwners != null && refOwners.length > 1) {
          final basePorts = directOwners == null || directOwners.isEmpty
              ? refOwners
              : {...refOwners, ...directOwners};
          eligiblePorts = expandWithTransfers(
            basePorts,
            secUuid,
            skipExclusiveRefTargets: true,
          );
        } else {
          eligiblePorts = (directOwners != null && directOwners.isNotEmpty)
              ? expandWithTransfers(directOwners, secUuid)
              : allPortUuids;
        }
        if (!eligiblePorts.contains(port.uuid)) continue;

        final txDayKey = PortfolioAnalyticsEngine._dayKey(tx.date);
        final portShares = sharesOnDate(timelinesByPort[port.uuid], secUuid, txDayKey);
        double totalPositiveShares = 0.0;
        for (final pUuid in eligiblePorts) {
          final s = sharesOnDate(timelinesByPort[pUuid], secUuid, txDayKey);
          if (s > 1e-8) totalPositiveShares += s;
        }

        double ratio;
        if (totalPositiveShares > 1e-8) {
          if (portShares > 1e-8) {
            ratio = (portShares / totalPositiveShares).clamp(0.0, 1.0);
          } else {
            continue;
          }
        } else {
          // No eligible portfolio holds positive shares on pay-date (e.g. sold between
          // ex-date and pay-date): attribute to the eligible portfolio(s) that most
          // recently closed a positive position on or before pay-date.
          int maxCloseDay = -1;
          final recentByPort = <String, ({int closeDayKey, double shares})>{};
          for (final pUuid in eligiblePorts) {
            final lastPos = lastPositiveHoldingBefore(timelinesByPort[pUuid], secUuid, txDayKey);
            if (lastPos != null) {
              recentByPort[pUuid] = lastPos;
              if (lastPos.closeDayKey > maxCloseDay) {
                maxCloseDay = lastPos.closeDayKey;
              }
            }
          }
          if (maxCloseDay >= 0) {
            final portRecent = recentByPort[port.uuid];
            if (portRecent == null || portRecent.closeDayKey != maxCloseDay) {
              continue;
            }
            double recentTotalShares = 0.0;
            for (final entry in recentByPort.values) {
              if (entry.closeDayKey == maxCloseDay) {
                recentTotalShares += entry.shares;
              }
            }
            if (recentTotalShares <= 1e-8) continue;
            ratio = (portRecent.shares / recentTotalShares).clamp(0.0, 1.0);
          } else {
            // Fallback when no eligible portfolio held positive shares on or before tx.date:
            // attribute only if this portfolio is the sole eligible portfolio that ever held it.
            int eligibleHolderCount = 0;
            for (final pUuid in eligiblePorts) {
              if (secUuidsByPort[pUuid]?.contains(secUuid) ?? false) {
                eligibleHolderCount++;
              }
            }
            if (eligibleHolderCount == 1) {
              ratio = 1.0;
            } else {
              continue;
            }
          }
        }
        if (ratio <= 1e-6) continue;
        attributed.add((account: acc, tx: tx, ratio: ratio));
      }
    }

    return attributed;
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
    final attributed = _computeExcludedSecurityIncomeEntries(client, port, includedAccUuids);
    if (attributed.isEmpty) return const [];

    final txsByCurrency = <String, List<AccountTransaction>>{};
    for (final item in attributed) {
      final acc = item.account;
      final tx = item.tx;
      final ratio = item.ratio;
      final secUuid = tx.securityUuid!;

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
      final sweepUnits =
          scaledUnits.where((u) => u.type == TransactionUnitType.grossValue).toList();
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

    return [
      for (final entry in txsByCurrency.entries)
        Account(
          uuid: '$envelopeDividendAccountPrefix${port.uuid}_${entry.key}__',
          name: '${port.name} (${entry.key})',
          currencyCode: entry.key,
          isRetired: true,
          transactions: entry.value,
        ),
    ];
  }

}
