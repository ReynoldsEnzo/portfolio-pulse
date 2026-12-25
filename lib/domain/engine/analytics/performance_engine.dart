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

    // Pre-pair internal account & portfolio transfers across the ENTIRE client
    // (including delayed legs where Day T out arrives on Day T+2 in, even if [end]
    // falls mid-transit) so:
    // 1. Delayed internal transfers hold cash/shares in transit instead of causing
    //    a fake crash on Day T and stranding TTWROR at -99.99% when wealth hits 0.
    // 2. Cross-envelope / unpaired transfers (e.g. single-portfolio filtered views)
    //    are treated as external flows valued at market value on the transfer date.
    final pairedAccTxUuids = <String>{};
    final inTransitCashDeltasByDay = <int, List<(String currency, double delta)>>{};
    if (client.accounts.length >= 2) {
      final accInByUuid = <String, (Account acc, AccountTransaction tx)>{};
      final unmatchedOuts = <(Account acc, AccountTransaction tx)>[];
      final unmatchedIns = <(Account acc, AccountTransaction tx)>[];
      for (final acc in client.accounts) {
        for (final tx in acc.transactions) {
          if (tx.type == AccountTransactionType.transferIn) {
            accInByUuid[tx.uuid] = (acc, tx);
          }
        }
      }
      void registerAccPair(AccountTransaction outTx, AccountTransaction inTx) {
        pairedAccTxUuids.add(outTx.uuid);
        pairedAccTxUuids.add(inTx.uuid);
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

      for (final acc in client.accounts) {
        for (final tx in acc.transactions) {
          if (tx.type == AccountTransactionType.transferOut) {
            final toTxUuid = tx.crossEntry?.accountToTxUuid;
            final target = toTxUuid != null ? accInByUuid[toTxUuid] : null;
            if (target != null && target.$1.uuid != acc.uuid) {
              registerAccPair(tx, target.$2);
            } else {
              unmatchedOuts.add((acc, tx));
            }
          }
        }
      }
      for (final entry in accInByUuid.values) {
        if (!pairedAccTxUuids.contains(entry.$2.uuid)) {
          unmatchedIns.add(entry);
        }
      }
      unmatchedOuts.sort((a, b) => a.$2.date.compareTo(b.$2.date));
      unmatchedIns.sort((a, b) => a.$2.date.compareTo(b.$2.date));
      final usedIns = <int>{};
      for (final (outAcc, outTx) in unmatchedOuts) {
        int bestIdx = -1;
        int bestScore = 1 << 30;
        for (int i = 0; i < unmatchedIns.length; i++) {
          if (usedIns.contains(i)) continue;
          final (inAcc, inTx) = unmatchedIns[i];
          if (inAcc.uuid == outAcc.uuid) continue;
          if (inTx.currencyCode.toUpperCase() != outTx.currencyCode.toUpperCase()) continue;
          if (inTx.amountRaw != outTx.amountRaw) continue;
          final deltaDays = PortfolioAnalyticsEngine._calendarDaysBetween(outTx.date, inTx.date);
          if (deltaDays.abs() > 30) continue;
          final score = deltaDays >= 0 ? deltaDays : 100 + deltaDays.abs();
          if (score < bestScore) {
            bestScore = score;
            bestIdx = i;
          }
        }
        if (bestIdx >= 0) {
          usedIns.add(bestIdx);
          registerAccPair(outTx, unmatchedIns[bestIdx].$2);
        }
      }
    }

    final pairedPortTxUuids = <String>{};
    final inTransitSharesDeltasByDay = <int, List<(String secUuid, double delta)>>{};
    if (client.portfolios.length >= 2) {
      final portInByUuid = <String, (Portfolio port, PortfolioTransaction tx)>{};
      final unmatchedOuts = <(Portfolio port, PortfolioTransaction tx)>[];
      final unmatchedIns = <(Portfolio port, PortfolioTransaction tx)>[];
      for (final port in client.portfolios) {
        for (final tx in port.transactions) {
          if (tx.type == PortfolioTransactionType.transferIn) {
            portInByUuid[tx.uuid] = (port, tx);
          }
        }
      }
      void registerPortPair(PortfolioTransaction outTx, PortfolioTransaction inTx) {
        pairedPortTxUuids.add(outTx.uuid);
        pairedPortTxUuids.add(inTx.uuid);
        final outDay = PortfolioAnalyticsEngine._dayKey(outTx.date);
        final inDay = PortfolioAnalyticsEngine._dayKey(inTx.date);
        if (outDay < inDay) {
          inTransitSharesDeltasByDay
              .putIfAbsent(outDay, () => [])
              .add((outTx.securityUuid, outTx.shares));
          inTransitSharesDeltasByDay
              .putIfAbsent(inDay, () => [])
              .add((outTx.securityUuid, -outTx.shares));
        } else if (inDay < outDay) {
          inTransitSharesDeltasByDay
              .putIfAbsent(inDay, () => [])
              .add((inTx.securityUuid, -inTx.shares));
          inTransitSharesDeltasByDay
              .putIfAbsent(outDay, () => [])
              .add((inTx.securityUuid, inTx.shares));
        }
      }

      for (final port in client.portfolios) {
        for (final tx in port.transactions) {
          if (tx.type == PortfolioTransactionType.transferOut) {
            final toTxUuid = tx.crossEntry?.portfolioToTxUuid;
            final target = toTxUuid != null ? portInByUuid[toTxUuid] : null;
            if (target != null && target.$1.uuid != port.uuid) {
              registerPortPair(tx, target.$2);
            } else {
              unmatchedOuts.add((port, tx));
            }
          }
        }
      }
      for (final entry in portInByUuid.values) {
        if (!pairedPortTxUuids.contains(entry.$2.uuid)) {
          unmatchedIns.add(entry);
        }
      }
      unmatchedOuts.sort((a, b) => a.$2.date.compareTo(b.$2.date));
      unmatchedIns.sort((a, b) => a.$2.date.compareTo(b.$2.date));
      final usedIns = <int>{};
      for (final (outPort, outTx) in unmatchedOuts) {
        int bestIdx = -1;
        int bestScore = 1 << 30;
        for (int i = 0; i < unmatchedIns.length; i++) {
          if (usedIns.contains(i)) continue;
          final (inPort, inTx) = unmatchedIns[i];
          if (inPort.uuid == outPort.uuid) continue;
          if (inTx.securityUuid != outTx.securityUuid) continue;
          if ((inTx.shares - outTx.shares).abs() > 1e-6) continue;
          final deltaDays = PortfolioAnalyticsEngine._calendarDaysBetween(outTx.date, inTx.date);
          if (deltaDays.abs() > 30) continue;
          final score = deltaDays >= 0 ? deltaDays : 100 + deltaDays.abs();
          if (score < bestScore) {
            bestScore = score;
            bestIdx = i;
          }
        }
        if (bestIdx >= 0) {
          usedIns.add(bestIdx);
          registerPortPair(outTx, unmatchedIns[bestIdx].$2);
        }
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

    final securityByUuid = {for (final s in client.securities) s.uuid: s};
    final accountByUuid = {for (final a in client.accounts) a.uuid: a};

    final sharesBySec = <String, double>{};
    final inTransitSharesBySec = <String, double>{};
    final cashByAcc = <String, double>{};
    final inTransitCashByCurr = <String, double>{};
    final lastTxPriceBaseBySec = <String, double>{};

    // State tracked across the whole history for heatmap + requested period
    double cumulativeInvested = 0.0;
    double ttwrorFactor = 1.0;
    double prevWealth = 0.0;
    double prevSecVal = 0.0;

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
    double periodPeakFactor = 1.0;
    double maxDrawdown = 0.0;
    int weekendDaysInPeriod = 0;
    int activeCryptoWeekendDaysInPeriod = 0;

    var cur = simStart;
    while (!cur.isAfter(end)) {
      double dayInflows = 0.0;
      double dayOutflows = 0.0;
      double dayInvestedDelta = 0.0;
      final curKey = PortfolioAnalyticsEngine._dayKey(cur);

      // Apply scheduled in-transit clearing deltas for delayed internal transfers
      final transitCashDeltas = inTransitCashDeltasByDay[curKey];
      if (transitCashDeltas != null) {
        for (final (curr, delta) in transitCashDeltas) {
          final key = curr.toUpperCase();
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
          if (tx.shares > 1e-8 &&
              (tx.type == PortfolioTransactionType.buy ||
                  tx.type == PortfolioTransactionType.deliveryInbound ||
                  tx.type == PortfolioTransactionType.sell ||
                  tx.type == PortfolioTransactionType.deliveryOutbound)) {
            final grossNative = tx.grossValue;
            if (grossNative > 1e-9) {
              final grossBase = PortfolioAnalyticsEngine._txAmountInBase(
                client,
                grossNative,
                tx.currencyCode,
                cur,
                tx.units,
              );
              lastTxPriceBaseBySec[tx.securityUuid] = grossBase / tx.shares;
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
            final sec = securityByUuid[tx.securityUuid];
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
            } else if (lastTxPriceBaseBySec[tx.securityUuid] != null) {
              transferFlowBase = tx.shares * lastTxPriceBaseBySec[tx.securityUuid]!;
            } else {
              final carriedLots = client.transientTransferFifoLots[tx.uuid];
              if (carriedLots != null && carriedLots.isNotEmpty) {
                transferFlowBase =
                    carriedLots.fold(0.0, (sum, lot) => sum + lot.costBasisBase);
              }
            }
            if (tx.type == PortfolioTransactionType.transferIn) {
              if (tx.shares > 1e-8 &&
                  transferFlowBase > 1e-9 &&
                  lastTxPriceBaseBySec[tx.securityUuid] == null) {
                lastTxPriceBaseBySec[tx.securityUuid] = transferFlowBase / tx.shares;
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
      double secVal = 0.0;
      final isWeekend = cur.weekday == DateTime.saturday || cur.weekday == DateTime.sunday;
      final prevDay = isWeekend ? DateTime(cur.year, cur.month, cur.day - 1) : cur;
      bool hasWeekendSecurityPriceMove = false;
      final allSecUuids = {...sharesBySec.keys, ...inTransitSharesBySec.keys};
      for (final secUuid in allSecUuids) {
        final effectiveShares =
            (sharesBySec[secUuid] ?? 0.0) + (inTransitSharesBySec[secUuid] ?? 0.0);
        if (effectiveShares.abs() > 1e-8) {
          final sec = securityByUuid[secUuid];
          if (sec != null) {
            final quotedNative = sec.getPriceOnOrNull(cur);
            if (quotedNative != null) {
              final nativeVal = effectiveShares * quotedNative;
              secVal += client.convertCurrency(nativeVal, sec.currencyCode, client.baseCurrency, cur);
              if (isWeekend && !hasWeekendSecurityPriceMove) {
                final prevQuotedNative = sec.getPriceOnOrNull(prevDay);
                if (prevQuotedNative != null &&
                    (quotedNative - prevQuotedNative).abs() > 1e-12) {
                  hasWeekendSecurityPriceMove = true;
                }
              }
            } else {
              // Purchase predates available quote history: value at last execution price
              // instead of backfilling a future quote onto earlier dates.
              final fallbackUnitBase = lastTxPriceBaseBySec[secUuid];
              if (fallbackUnitBase != null) {
                secVal += effectiveShares * fallbackUnitBase;
              }
            }
          }
        }
      }

      double cashVal = 0.0;
      cashByAcc.forEach((accUuid, bal) {
        if (bal.abs() > 1e-6) {
          final acc = accountByUuid[accUuid];
          if (acc != null) {
            cashVal += client.convertCurrency(bal, acc.currencyCode, client.baseCurrency, cur);
          }
        }
      });
      inTransitCashByCurr.forEach((curr, bal) {
        if (bal.abs() > 1e-6) {
          cashVal += client.convertCurrency(bal, curr, client.baseCurrency, cur);
        }
      });

      final totalWealth = secVal + cashVal;

      // Compute daily TTWROR return (exact Portfolio Performance convention:
      // inflows enter at start of day -> denom = prevWealth + dayInflows;
      // outflows leave at end of day -> endAdjusted = totalWealth + dayOutflows).
      // When starting wealth is negative (overdraft/unfunded buy) or denom <= 0,
      // normalize dayGain by gross capital at risk so drawdown & recovery are tracked
      // accurately instead of freezing at 0% or exploding near zero equity.
      final denom = prevWealth + dayInflows;
      final endAdjusted = totalWealth + dayOutflows;
      final dayGain = endAdjusted - denom;
      double effectiveDenom;
      if (prevWealth >= -1e-4 && denom > 1e-4) {
        effectiveDenom = denom;
      } else {
        effectiveDenom = max(denom, max(prevWealth.abs(), prevSecVal.abs()));
        if (effectiveDenom <= 1e-4 && secVal > 1e-4 && dayGain.abs() > 1e-9) {
          // Day-1 unfunded buy (cash = -cost, sec = value, prevWealth = 0):
          // deployed security cost is (secVal - dayGain).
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
        // Total wipeout: clamp to -99.99% instead of erasing a real crash to 0.0%
        dailyReturn = -0.9999;
      }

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
          }
        }

        if (dayExternalFlow.abs() > 1e-6) {
          netExternalFlowsInPeriod += dayExternalFlow;
          irrCashFlows.add((cur, -dayExternalFlow));
        }

        ttwrorFactor *= (1.0 + dailyReturn);
        // Track only invested active trading days so uninvested weekdays never dilute
        // volatility/Sharpe/Sortino with fake 0.0 returns, and only actual weekend
        // security price moves (not weekend dividends/FX ticks) classify 24/7 crypto.
        // For 24/7 assets scaled by 365.25, keep ALL invested calendar days (including
        // zero-return weekend days) so flat weekends are never dropped from the sample.
        if (isInvestedDay) {
          allCalendarReturnsInPeriod.add(dailyReturn);
          if (isWeekend) {
            weekendDaysInPeriod++;
            if (hasWeekendSecurityPriceMove) {
              activeCryptoWeekendDaysInPeriod++;
            }
            if (dailyReturn.abs() > 1e-10) {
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
      // Calendar-day increment (NEVER Duration(days: 1) which shifts by +1h on DST spring forward!)
      cur = DateTime(cur.year, cur.month, cur.day + 1);
    }

    final baseIrrCashFlows = List<(DateTime, double)>.of(irrCashFlows);
    final endWealth = periodSeries.isNotEmpty ? periodSeries.last.totalWealth : 0.0;
    if (endWealth.abs() > 1e-4 || irrCashFlows.isNotEmpty) {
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
    // Classify 24/7 crypto vs Mon-Fri equities strictly from actual weekend security
    // price activity (requires >= 2 active weekend days and > 35% of invested weekend
    // days so a single weekend dividend or FX move on an equity week never triggers 365.25).
    final is24x7Asset = weekendDaysInPeriod > 0 &&
        activeCryptoWeekendDaysInPeriod >= 2 &&
        (activeCryptoWeekendDaysInPeriod / weekendDaysInPeriod) > 0.35;
    final periodsPerYear = is24x7Asset ? 365.25 : 252.0;
    final dailyReturnsForRisk =
        is24x7Asset ? allCalendarReturnsInPeriod : tradingDayReturnsInPeriod;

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
      if (pt.totalWealth.abs() > 1e-4 || prefixFlows.isNotEmpty) {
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
        sampleValues[s] = damped.clamp(-1.0, 5.0);
      } else {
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
