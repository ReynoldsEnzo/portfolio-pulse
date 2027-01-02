part of '../portfolio_analytics.dart';

/// O(1)-amortized monotonic price cursor for sequential day-by-day valuation.
/// Produces exact parity with [Security.getPriceOnOrNull] while eliminating
/// hundreds of thousands of binary searches and `_dayKey` recomputations on
/// multi-year, multi-security portfolios.
class _MonotonicPriceCursor {
  final List<SecurityPrice> _prices;
  final Int32List _dayKeys;
  final int _latestKey;
  final double _latestVal;
  final bool _hasLatest;
  int _idx = -1;
  int _lastQueryKey = -1;

  _MonotonicPriceCursor(Security sec)
      : _prices = sec.prices,
        _dayKeys = _buildDayKeys(sec.prices),
        _hasLatest = sec.latest != null,
        _latestKey = sec.latest != null ? PortfolioAnalyticsEngine._dayKey(sec.latest!.date) : -1,
        _latestVal = sec.latest != null ? sec.latest!.value : 0.0;

  static Int32List _buildDayKeys(List<SecurityPrice> prices) {
    final keys = Int32List(prices.length);
    for (int i = 0; i < prices.length; i++) {
      keys[i] = PortfolioAnalyticsEngine._dayKey(prices[i].date);
    }
    return keys;
  }

  double? priceOnKey(int targetKey) {
    final n = _dayKeys.length;
    if (n > 0) {
      if (targetKey < _lastQueryKey) {
        int lo = 0;
        int hi = n - 1;
        int best = -1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          if (_dayKeys[mid] <= targetKey) {
            best = mid;
            lo = mid + 1;
          } else {
            hi = mid - 1;
          }
        }
        _idx = best;
      } else {
        while (_idx + 1 < n && _dayKeys[_idx + 1] <= targetKey) {
          _idx++;
        }
      }
      _lastQueryKey = targetKey;
    }

    final bestKey = _idx >= 0 ? _dayKeys[_idx] : -1;
    if (_hasLatest && _latestKey <= targetKey && (_idx < 0 || _latestKey >= bestKey)) {
      return _latestVal;
    }
    return _idx >= 0 ? _prices[_idx].value : null;
  }

  /// Exact equivalent of `sec.getPriceOnOrNull(prevDay)` called immediately after
  /// [priceOnKey] for `curDay` (`prevDayKey` = `curDay - 1 calendar day`), in O(1).
  double? priceOnPrevDayKey(int prevDayKey) {
    final prevIdx = (_idx >= 0 && _dayKeys[_idx] > prevDayKey) ? _idx - 1 : _idx;
    final bestKey = prevIdx >= 0 ? _dayKeys[prevIdx] : -1;
    if (_hasLatest && _latestKey <= prevDayKey && (prevIdx < 0 || _latestKey >= bestKey)) {
      return _latestVal;
    }
    return prevIdx >= 0 ? _prices[prevIdx].value : null;
  }
}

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

    // Pre-pair internal account & portfolio transfers across the ENTIRE client
    // (including delayed legs where Day T out arrives on Day T+2 in, even if [end]
    // falls mid-transit) so:
    // 1. Delayed internal transfers hold cash/shares in transit instead of causing
    //    a fake crash on Day T and stranding TTWROR at -99.99% when wealth hits 0.
    // 2. Cross-envelope / unpaired transfers (e.g. single-portfolio filtered views)
    //    are treated as external flows valued at market value on the transfer date.
    final accTransferInfo = PortfolioAnalyticsEngine._pairInternalAccountTransfers(client);
    final pairedAccTxUuids = accTransferInfo.pairedTxUuids;
    final inTransitCashDeltasByDay = <int, List<(String currency, double delta)>>{};
    for (final (outTx, inTx) in accTransferInfo.pairs) {
      final outDay = PortfolioAnalyticsEngine._dayKey(outTx.date);
      final inDay = PortfolioAnalyticsEngine._dayKey(inTx.date);
      if (outDay < inDay) {
        inTransitCashDeltasByDay
            .putIfAbsent(outDay, () => [])
            .add((outTx.currencyCode, outTx.amount));
        inTransitCashDeltasByDay
            .putIfAbsent(inDay, () => [])
            .add((outTx.currencyCode, -outTx.amount));
      } else if (inDay < outDay) {
        inTransitCashDeltasByDay
            .putIfAbsent(inDay, () => [])
            .add((inTx.currencyCode, -inTx.amount));
        inTransitCashDeltasByDay
            .putIfAbsent(outDay, () => [])
            .add((inTx.currencyCode, inTx.amount));
      }
    }

    final portTransferInfo = PortfolioAnalyticsEngine._pairInternalPortfolioTransfers(client);
    final pairedPortTxUuids = portTransferInfo.pairedTxUuids;
    final inTransitSharesDeltasByDay = <int, List<(String secUuid, double delta)>>{};
    for (final pair in portTransferInfo.pairs) {
      final outDay = PortfolioAnalyticsEngine._dayKey(pair.outTx.date);
      final inDay = PortfolioAnalyticsEngine._dayKey(pair.inTx.date);
      if (outDay < inDay) {
        inTransitSharesDeltasByDay
            .putIfAbsent(outDay, () => [])
            .add((pair.outTx.securityUuid, pair.outTx.shares));
        inTransitSharesDeltasByDay
            .putIfAbsent(inDay, () => [])
            .add((pair.outTx.securityUuid, -pair.outTx.shares));
      } else if (inDay < outDay) {
        inTransitSharesDeltasByDay
            .putIfAbsent(inDay, () => [])
            .add((pair.inTx.securityUuid, -pair.inTx.shares));
        inTransitSharesDeltasByDay
            .putIfAbsent(outDay, () => [])
            .add((pair.inTx.securityUuid, pair.inTx.shares));
      }
    }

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
    // Sort multi-tx days identically to _StatementEngine (inflows before outflows, then
    // timestamp & UUID) so unquoted last-execution-price valuation always agrees.
    for (final dayList in portTxByDay.values) {
      if (dayList.length > 1) {
        dayList.sort((a, b) {
          final aIn = a.type.isPurchaseOrInbound ? 0 : 1;
          final bIn = b.type.isPurchaseOrInbound ? 0 : 1;
          if (aIn != bIn) return aIn.compareTo(bIn);
          final tsCmp = a.date.compareTo(b.date);
          if (tsCmp != 0) return tsCmp;
          return a.uuid.compareTo(b.uuid);
        });
      }
    }

    final securityByUuid = {for (final s in client.securities) s.uuid: s};
    final priceCursorBySecUuid = {
      for (final s in client.securities) s.uuid: _MonotonicPriceCursor(s),
    };
    final accountByUuid = {for (final a in client.accounts) a.uuid: a};
    final trimmedBaseCurr = client.baseCurrency.trim();
    final dayFxToBase = <String, double>{};

    final sharesBySec = <String, double>{};
    final inTransitSharesBySec = <String, double>{};
    final cashByAcc = <String, double>{};
    final inTransitCashByCurr = <String, double>{};
    final lastTxPriceNativeBySec = <String, double>{};

    // State tracked across the whole history for heatmap + requested period
    double cumulativeInvested = 0.0;
    double impliedUnfundedCapital = 0.0;
    double ttwrorFactor = 1.0;
    double prevWealth = 0.0;
    double prevSecVal = 0.0;
    double prevCashVal = 0.0;

    final periodSeries = <DailyValuationPoint>[];
    final tradingDayReturnsInPeriod = <double>[];
    final allCalendarReturnsInPeriod = <double>[];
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
    bool hasIrrFlowBeforeEnd = false;
    double endDayInflows = 0.0;
    double endDayOutflows = 0.0;
    double periodPeakFactor = 1.0;
    double maxDrawdown = 0.0;
    int weekendDaysInPeriod = 0;
    int activeCryptoWeekendDaysInPeriod = 0;
    int activeAnyWeekendDaysInPeriod = 0;

    var cur = simStart;
    while (!cur.isAfter(end)) {
      double dayInflows = 0.0;
      double dayOutflows = 0.0;
      double dayInvestedDelta = 0.0;
      double dayBuyCashBase = 0.0;
      final curKey = PortfolioAnalyticsEngine._dayKey(cur);

      // Apply scheduled in-transit clearing deltas for delayed internal transfers
      final transitCashDeltas = inTransitCashDeltasByDay[curKey];
      if (transitCashDeltas != null) {
        for (final (curr, delta) in transitCashDeltas) {
          final key = PortfolioClient.normalizeCurrencyCode(curr);
          inTransitCashByCurr[key] = (inTransitCashByCurr[key] ?? 0.0) + delta;
        }
      }
      final transitShareDeltas = inTransitSharesDeltasByDay[curKey];
      if (transitShareDeltas != null) {
        for (final (secUuid, delta) in transitShareDeltas) {
          inTransitSharesBySec[secUuid] = (inTransitSharesBySec[secUuid] ?? 0.0) + delta;
        }
      }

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
            if (isSyntheticSweep) {
              // Offsetting deposit for an excluded-account security tax/fee represents an
              // end-of-day performance drag (not start-of-day invested capital), so deduct
              // it from endAdjusted rather than inflating dayInflows in the TTWROR denominator.
              dayOutflows -= baseAmt;
            } else {
              dayInflows += baseAmt;
              dayInvestedDelta += baseAmt;
            }
          } else if (tx.type == AccountTransactionType.removal) {
            dayOutflows += baseAmt;
            if (!isSyntheticSweep) dayInvestedDelta -= baseAmt;
          } else if (tx.type == AccountTransactionType.transferIn &&
              !pairedAccTxUuids.contains(tx.uuid)) {
            dayInflows += baseAmt;
            dayInvestedDelta += baseAmt;
          } else if (tx.type == AccountTransactionType.transferOut &&
              !pairedAccTxUuids.contains(tx.uuid)) {
            dayOutflows += baseAmt;
            dayInvestedDelta -= baseAmt;
          } else if (tx.type == AccountTransactionType.buy) {
            dayBuyCashBase += baseAmt;
          }

          if (!cur.isBefore(start)) {
            if (tx.type == AccountTransactionType.dividends) {
              dividendsInPeriod += baseAmt;
              taxesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
                client,
                tx.units,
                TransactionUnitType.tax,
                tx.currencyCode,
                cur,
              );
              feesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
                client,
                tx.units,
                TransactionUnitType.fee,
                tx.currencyCode,
                cur,
              );
            } else if (tx.type == AccountTransactionType.interest) {
              interestInPeriod += baseAmt;
              taxesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
                client,
                tx.units,
                TransactionUnitType.tax,
                tx.currencyCode,
                cur,
              );
              feesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
                client,
                tx.units,
                TransactionUnitType.fee,
                tx.currencyCode,
                cur,
              );
            } else if (tx.type == AccountTransactionType.interestCharge) {
              interestInPeriod -= baseAmt;
              taxesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
                client,
                tx.units,
                TransactionUnitType.tax,
                tx.currencyCode,
                cur,
              );
              feesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
                client,
                tx.units,
                TransactionUnitType.fee,
                tx.currencyCode,
                cur,
              );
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
          final txSec = securityByUuid[tx.securityUuid];
          if (tx.shares > 1e-8 &&
              (tx.type == PortfolioTransactionType.buy ||
                  tx.type == PortfolioTransactionType.deliveryInbound ||
                  tx.type == PortfolioTransactionType.sell ||
                  tx.type == PortfolioTransactionType.deliveryOutbound)) {
            final grossInSec = PortfolioAnalyticsEngine._txGrossInSecurityCurrency(
              client,
              tx,
              txSec,
            );
            if (grossInSec != null && grossInSec > 1e-9) {
              lastTxPriceNativeBySec[tx.securityUuid] = grossInSec / tx.shares;
            }
          }

          // Inbound/outbound deliveries are external flows (they don't touch a cash account).
          // Unpaired portfolio transfers (e.g. single-portfolio filtered views) are also external
          // flows valued at market value on [cur] so amountRaw == 0 never blows up TTWROR.
          if (tx.type == PortfolioTransactionType.deliveryInbound) {
            dayInflows += baseAmt;
            dayInvestedDelta += baseAmt;
          } else if (tx.type == PortfolioTransactionType.deliveryOutbound) {
            dayOutflows += baseAmt;
            dayInvestedDelta -= baseAmt;
          } else if ((tx.type == PortfolioTransactionType.transferIn ||
                  tx.type == PortfolioTransactionType.transferOut) &&
              !pairedPortTxUuids.contains(tx.uuid)) {
            double transferFlowBase = 0.0;
            final sec = txSec;
            final quotedNative = sec?.getPriceOnOrNull(cur);
            if (sec != null && quotedNative != null && quotedNative > 1e-9) {
              transferFlowBase = client.convertCurrency(
                tx.shares * quotedNative,
                sec.currencyCode,
                client.baseCurrency,
                cur,
              );
            } else if (baseAmt > 1e-9) {
              transferFlowBase = baseAmt;
            } else if (sec != null && lastTxPriceNativeBySec[tx.securityUuid] != null) {
              transferFlowBase = client.convertCurrency(
                tx.shares * lastTxPriceNativeBySec[tx.securityUuid]!,
                sec.currencyCode,
                client.baseCurrency,
                cur,
              );
            } else {
              final carriedLots = client.transientTransferFifoLots[tx.uuid];
              if (carriedLots != null && carriedLots.isNotEmpty) {
                transferFlowBase =
                    carriedLots.fold(0.0, (sum, lot) => sum + lot.costBasisBase);
              }
            }
            if (tx.type == PortfolioTransactionType.transferIn) {
              if (sec != null &&
                  tx.shares > 1e-8 &&
                  transferFlowBase > 1e-9 &&
                  lastTxPriceNativeBySec[tx.securityUuid] == null) {
                final unitNative = client.convertCurrency(
                  transferFlowBase / tx.shares,
                  client.baseCurrency,
                  sec.currencyCode,
                  cur,
                );
                if (unitNative > 1e-9) {
                  lastTxPriceNativeBySec[tx.securityUuid] = unitNative;
                }
              }
              dayInflows += transferFlowBase;
              dayInvestedDelta += transferFlowBase;
            } else {
              dayOutflows += transferFlowBase;
              dayInvestedDelta -= transferFlowBase;
            }
          }

          if (!cur.isBefore(start)) {
            feesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
              client,
              tx.units,
              TransactionUnitType.fee,
              tx.currencyCode,
              cur,
            );
            taxesInPeriod += PortfolioAnalyticsEngine._txUnitTotalInBase(
              client,
              tx.units,
              TransactionUnitType.tax,
              tx.currencyCode,
              cur,
            );
          }
        }
      }

      final dayExternalFlow = dayInflows - dayOutflows;
      cumulativeInvested += dayInvestedDelta;

      // Compute end-of-day valuation (including in-transit assets for delayed internal transfers)
      dayFxToBase.clear();
      double convertDayToBase(double amount, String fromCurr) {
        final fTrim = fromCurr.trim();
        if (fTrim.isEmpty || trimmedBaseCurr.isEmpty || fTrim == trimmedBaseCurr) {
          return amount;
        }
        final cached = dayFxToBase[fTrim];
        if (cached != null) return amount * cached;
        final rate = client.getExchangeRate(fTrim, trimmedBaseCurr, cur);
        dayFxToBase[fTrim] = rate;
        return amount * rate;
      }

      double secVal = 0.0;
      final isWeekend = cur.weekday == DateTime.saturday || cur.weekday == DateTime.sunday;
      final prevDayKey = isWeekend
          ? PortfolioAnalyticsEngine._dayKey(DateTime(cur.year, cur.month, cur.day - 1))
          : curKey;
      bool hasWeekendSecurityPriceMove = false;

      void valuateSecurity(String secUuid, double effectiveShares) {
        if (effectiveShares.abs() <= 1e-8) return;
        final sec = securityByUuid[secUuid];
        if (sec == null) return;
        final cursor = priceCursorBySecUuid[secUuid];
        final quotedNative = cursor != null ? cursor.priceOnKey(curKey) : sec.getPriceOnOrNull(cur);
        if (quotedNative != null) {
          secVal += convertDayToBase(effectiveShares * quotedNative, sec.currencyCode);
          if (isWeekend && !hasWeekendSecurityPriceMove) {
            final prevQuotedNative = cursor != null
                ? cursor.priceOnPrevDayKey(prevDayKey)
                : sec.getPriceOnOrNull(DateTime(cur.year, cur.month, cur.day - 1));
            if (prevQuotedNative != null && (quotedNative - prevQuotedNative).abs() > 1e-12) {
              hasWeekendSecurityPriceMove = true;
            }
          }
        } else {
          // Purchase predates available quote history: value at last execution price
          // in the security's native currency converted at [cur]'s FX rate so FX
          // appreciation/depreciation is accurately captured without fabricating quotes.
          final fallbackUnitNative = lastTxPriceNativeBySec[secUuid];
          if (fallbackUnitNative != null) {
            secVal += convertDayToBase(effectiveShares * fallbackUnitNative, sec.currencyCode);
          }
        }
      }

      if (inTransitSharesBySec.isEmpty) {
        for (final entry in sharesBySec.entries) {
          valuateSecurity(entry.key, entry.value);
        }
      } else {
        for (final entry in sharesBySec.entries) {
          valuateSecurity(entry.key, entry.value + (inTransitSharesBySec[entry.key] ?? 0.0));
        }
        for (final entry in inTransitSharesBySec.entries) {
          if (!sharesBySec.containsKey(entry.key)) {
            valuateSecurity(entry.key, entry.value);
          }
        }
      }

      double cashVal = 0.0;
      cashByAcc.forEach((accUuid, bal) {
        if (bal.abs() > 1e-6) {
          final acc = accountByUuid[accUuid];
          if (acc != null) {
            cashVal += convertDayToBase(bal, acc.currencyCode);
          }
        }
      });
      inTransitCashByCurr.forEach((curr, bal) {
        if (bal.abs() > 1e-6) {
          cashVal += convertDayToBase(bal, curr);
        }
      });

      final totalWealth = secVal + cashVal;

      // Compute daily TTWROR return (exact Portfolio Performance convention:
      // inflows enter at start of day -> denom = prevWealth + dayInflows;
      // outflows leave at end of day -> endAdjusted = totalWealth + dayOutflows).
      //
      // For funded portfolios (including margin with negative cash, short positions,
      // and retained-profit margin after withdrawing initial capital), equity at risk
      // is strictly `denom = prevWealth + dayInflows`, so leveraged gains are never
      // halved and 100% wipeouts report exact -100%.
      //
      // Only when a buy creates an unfunded overdraft with zero/negligible equity
      // (e.g. PP Desktop files recording BUY without a prior DEPOSIT: denom <= 0 or
      // > 100x leverage on the buy) do we track `impliedUnfundedCapital` as the
      // implicit missing deposit so geometric returns telescope cleanly without
      // exploding to +10,000% or masking real margin wipeouts.
      if (dayInflows > 1e-9) {
        impliedUnfundedCapital = max(0.0, impliedUnfundedCapital - dayInflows);
      }
      final denom = prevWealth + dayInflows;
      final endAdjusted = totalWealth + dayOutflows;
      final dayGain = endAdjusted - denom;
      final startDebt = max(0.0, -(prevCashVal + dayInflows));
      final endDebt = max(0.0, -cashVal);
      final newBuyOverdraft = dayBuyCashBase > 1e-9
          ? min(dayBuyCashBase, max(0.0, endDebt - startDebt - dayOutflows))
          : 0.0;
      if (newBuyOverdraft > 1e-4 &&
          (impliedUnfundedCapital > 1e-4 ||
              denom <= 1e-4 ||
              newBuyOverdraft > 100.0 * denom)) {
        impliedUnfundedCapital += newBuyOverdraft;
      }

      double effectiveDenom = denom + impliedUnfundedCapital;
      if (effectiveDenom <= 1e-4 || (prevWealth < -1e-4 && impliedUnfundedCapital <= 1e-4)) {
        effectiveDenom = max(effectiveDenom, max(prevWealth.abs(), prevSecVal.abs()));
        if (effectiveDenom <= 1e-4 && secVal.abs() > 1e-4 && dayGain.abs() > 1e-9) {
          effectiveDenom = (secVal - dayGain).abs();
        }
      }

      double dailyReturn = 0.0;
      if (effectiveDenom > 1e-4 && dayGain.abs() > 1e-12) {
        dailyReturn = dayGain / effectiveDenom;
      }
      if (dailyReturn.isNaN || dailyReturn.isInfinite) {
        dailyReturn = 0.0;
      } else if (dailyReturn <= -1.0) {
        dailyReturn = -1.0;
      }

      // Clamp implied unfunded capital to actual remaining cash overdraft at EOD.
      impliedUnfundedCapital = min(impliedUnfundedCapital, max(0.0, -cashVal));

      // Accumulate global monthly & yearly heatmap factors
      final isInvestedDay =
          effectiveDenom > 1e-4 || totalWealth.abs() > 1e-4 || prevWealth.abs() > 1e-4 || secVal.abs() > 1e-4;
      if (isInvestedDay) {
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
            hasIrrFlowBeforeEnd = true;
          }
        }

        if (dayExternalFlow.abs() > 1e-6) {
          netExternalFlowsInPeriod += dayExternalFlow;
          irrCashFlows.add((cur, -dayExternalFlow));
          if (cur.isBefore(end)) {
            hasIrrFlowBeforeEnd = true;
          }
        }
        if (cur == end) {
          endDayInflows = dayInflows;
          endDayOutflows = dayOutflows;
        }

        ttwrorFactor *= (1.0 + dailyReturn);
        // Track only invested active trading days so uninvested weekdays never dilute
        // volatility/Sharpe/Sortino with fake 0.0 returns. Distinguish 24/7 assets
        // (crypto with weekend price moves or daily-accruing 7-day accounts) from
        // weekday series, and annualize by the series' true annual observation rate.
        if (isInvestedDay) {
          allCalendarReturnsInPeriod.add(dailyReturn);
          if (isWeekend) {
            weekendDaysInPeriod++;
            if (hasWeekendSecurityPriceMove) {
              activeCryptoWeekendDaysInPeriod++;
            }
            if (dailyReturn.abs() > 1e-10) {
              activeAnyWeekendDaysInPeriod++;
              tradingDayReturnsInPeriod.add(dailyReturn);
            }
          } else {
            tradingDayReturnsInPeriod.add(dailyReturn);
          }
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
      prevSecVal = secVal;
      prevCashVal = cashVal;
      // Calendar-day increment (NEVER Duration(days: 1) which shifts by +1h on DST spring forward!)
      cur = DateTime(cur.year, cur.month, cur.day + 1);
    }

    final baseIrrCashFlows = List<(DateTime, double)>.of(irrCashFlows);
    final endWealth = periodSeries.isNotEmpty ? periodSeries.last.totalWealth : 0.0;
    final List<(DateTime, double)> finalIrrCashFlows;
    if (!hasIrrFlowBeforeEnd && endDayInflows > 1e-6) {
      // Single-day inflow on [end] (e.g. 1-day period start == end or first inflow on end):
      // inflows enter at start of day (end - 1 EOD) while outflows & endWealth are at EOD [end],
      // preventing same-day timestamp collision (maxT == 0) from collapsing XIRR to 0%.
      finalIrrCashFlows = <(DateTime, double)>[
        (DateTime(end.year, end.month, end.day - 1), -endDayInflows),
        if (endDayOutflows.abs() > 1e-6) (end, endDayOutflows),
        if (endWealth.abs() > 1e-4) (end, endWealth),
      ];
    } else {
      finalIrrCashFlows = List<(DateTime, double)>.of(irrCashFlows);
      if (endWealth.abs() > 1e-4 || finalIrrCashFlows.isNotEmpty) {
        finalIrrCashFlows.add((end, endWealth));
      }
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

    final irr = PortfolioAnalyticsEngine._solveIrr(finalIrrCashFlows);
    final enrichedSeries = _populateIrrSeries(
      periodSeries,
      baseIrrCashFlows,
      finalIrr: irr,
      totalDays: totalDays,
    );
    // Classify 24/7 assets (crypto with weekend price activity, or 7-day calendar-accruing
    // portfolios with sustained weekend activity) vs weekday series, and annualize weekday
    // series over multi-week windows by their true annual observation rate (~261 weekdays/yr)
    // instead of understating volatility/Sharpe by applying sqrt(252) to 261+ weekday samples.
    final isCrypto24x7 = weekendDaysInPeriod > 0 &&
        activeCryptoWeekendDaysInPeriod >= 2 &&
        (activeCryptoWeekendDaysInPeriod / weekendDaysInPeriod) > 0.35;
    final isCalendarDaily24x7 = weekendDaysInPeriod >= 4 &&
        activeAnyWeekendDaysInPeriod >= 4 &&
        (activeAnyWeekendDaysInPeriod / weekendDaysInPeriod) > 0.35;
    final is24x7Asset = isCrypto24x7 || isCalendarDaily24x7;
    final investedCalendarDays = allCalendarReturnsInPeriod.length;
    final double periodsPerYear;
    final List<double> dailyReturnsForRisk;
    if (is24x7Asset) {
      periodsPerYear = 365.25;
      dailyReturnsForRisk = allCalendarReturnsInPeriod;
    } else {
      dailyReturnsForRisk = tradingDayReturnsInPeriod;
      if (investedCalendarDays >= 28 && tradingDayReturnsInPeriod.isNotEmpty) {
        periodsPerYear = (tradingDayReturnsInPeriod.length * 365.25 / investedCalendarDays)
            .clamp(252.0, 365.25);
      } else {
        periodsPerYear = 252.0;
      }
    }

    final volatility = PortfolioAnalyticsEngine._computeAnnualizedVolatility(
      dailyReturnsForRisk,
      periodsPerYear: periodsPerYear,
    );
    final (sharpe, sortino) = PortfolioAnalyticsEngine._computeSharpeAndSortino(
      dailyReturnsForRisk,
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
    final clampedFinalIrr = finalIrr.isFinite ? finalIrr.clamp(-1.0, 10.0) : 0.0;
    if (n == 1) return [series.first.copyWith(cumulativeIrr: clampedFinalIrr)];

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
        sampleValues[s] = clampedFinalIrr;
        continue;
      }
      if (idx == 0 || prefixFlows.isEmpty) {
        sampleValues[s] = 0.0;
        continue;
      }

      final flows = List<(DateTime, double)>.of(prefixFlows);
      if (pt.totalWealth.abs() > 1e-4 || prefixFlows.isNotEmpty) {
        flows.add((pt.date, pt.totalWealth));
      }
      final logAnn = PortfolioAnalyticsEngine._solveIrrLogRate(flows);
      if (logAnn == null) {
        sampleValues[s] = 0.0;
        continue;
      }
      if (logAnn == double.negativeInfinity) {
        sampleValues[s] = -1.0;
        continue;
      }
      if (!logAnn.isFinite) {
        sampleValues[s] = 0.0;
        continue;
      }

      final elapsedDays =
          PortfolioAnalyticsEngine._calendarDaysBetween(prefixFlows.first.$1, pt.date);
      final dampWindow = min(30, totalDays);
      if (elapsedDays > 0 && elapsedDays < dampWindow && totalDays >= 14) {
        // Recover true unannualized cumulative log-return `logCum` directly from `logAnn`
        // (avoiding exp(x)-1 -> log(1+r) float64 cancellation on sharp Day-1 losses),
        // then ramp the annualization multiplier smoothly from 1.0x on Day 1 to
        // `365.25 / dampWindow` at `dampWindow` (exact full annualization).
        final logCum = logAnn * (elapsedDays / 365.25);
        final progress = (elapsedDays - 1) / (dampWindow - 1);
        final effectiveFactor = pow(365.25 / dampWindow, progress).toDouble();
        final damped = exp((logCum * effectiveFactor).clamp(-50.0, 20.0)) - 1.0;
        sampleValues[s] = damped.clamp(-1.0, 10.0);
      } else {
        final rawIrr = logAnn > 20.0 ? 10.0 : (exp(logAnn.clamp(-50.0, 20.0)) - 1.0);
        sampleValues[s] = rawIrr.clamp(-1.0, 10.0);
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
