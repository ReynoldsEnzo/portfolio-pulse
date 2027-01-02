part of '../portfolio_analytics.dart';

class _FifoLot {
  double shares;
  double costBasisBase;
  final bool fromTransfer;
  _FifoLot(this.shares, this.costBasisBase, {this.fromTransfer = false});
}


class _StatementEngine {
  /// Computes complete Statement of Assets (Holdings + Cash + FIFO Cost Basis + Realized/Unrealized Gains).
  static StatementOfAssets computeStatementOfAssets(
    PortfolioClient client, {
    DateTime? asOfDate,
  }) {
    final end = PortfolioAnalyticsEngine._dayOnly(asOfDate ?? DateTime.now());
    final endKey = PortfolioAnalyticsEngine._dayKey(end);

    // 1. Identify paired internal portfolio transfers across ALL portfolios in [client]
    //    (so transfers between two in-scope portfolios cancel out in the global FIFO pool,
    //    while cross-envelope transfers in a filtered single-portfolio view preserve FIFO
    //    cost basis and never book fake realized capital gains).
    final internalTransferTxUuids =
        PortfolioAnalyticsEngine._pairInternalPortfolioTransfers(client).pairedTxUuids;

    // Collect all portfolio transactions chronologically for FIFO lots
    final allPortTxs = <PortfolioTransaction>[];
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        if (PortfolioAnalyticsEngine._dayKey(tx.date) <= endKey) allPortTxs.add(tx);
      }
    }
    final secByUuid = {for (final s in client.securities) s.uuid: s};
    // Sort by calendar day first, always placing purchases/inflows before sales/outflows
    // on the same calendar day (prevents false short-sells when a date-only 00:00 sell
    // shares a day with a timestamped buy), then by timestamp & UUID for determinism.
    allPortTxs.sort((a, b) {
      final dayCmp = PortfolioAnalyticsEngine._dayKey(a.date)
          .compareTo(PortfolioAnalyticsEngine._dayKey(b.date));
      if (dayCmp != 0) return dayCmp;
      final aIn = a.type.isPurchaseOrInbound ? 0 : 1;
      final bIn = b.type.isPurchaseOrInbound ? 0 : 1;
      if (aIn != bIn) return aIn.compareTo(bIn);
      final tsCmp = a.date.compareTo(b.date);
      if (tsCmp != 0) return tsCmp;
      return a.uuid.compareTo(b.uuid);
    });

    final lotsBySec = <String, Queue<_FifoLot>>{};
    final shortLotsBySec = <String, Queue<_FifoLot>>{};
    final totalInvestedBySec = <String, double>{};
    final realizedBySec = <String, double>{};
    final feesBySec = <String, double>{};
    final taxesBySec = <String, double>{};
    final standaloneChargesBySec = <String, double>{};
    final firstTxBySec = <String, DateTime>{};
    final lastTxPriceNativeBySec = <String, double>{};
    final lastTxPriceFallbackCurrBySec = <String, String?>{};

    double totalFees = 0.0;
    double totalTaxes = 0.0;
    final fallbackFxCurrencies = <String>{};

    double convertTracked(double amt, String fromCurr, DateTime dt) {
      final fTrim = fromCurr.trim();
      final bTrim = client.baseCurrency.trim();
      if (fTrim.isEmpty || fTrim == bTrim) {
        return amt;
      }
      final info = client.getExchangeRateInfo(fTrim, bTrim, dt);
      if (info.isFallback) {
        fallbackFxCurrencies.add(PortfolioClient.resolveCurrencyUnit(fTrim).major);
      }
      return amt * info.rate;
    }

    for (final tx in allPortTxs) {
      final secUuid = tx.securityUuid;
      firstTxBySec.putIfAbsent(secUuid, () => tx.date);
      final lots = lotsBySec.putIfAbsent(secUuid, () => Queue<_FifoLot>());
      final shortLots = shortLotsBySec.putIfAbsent(secUuid, () => Queue<_FifoLot>());

      final amountBase = PortfolioAnalyticsEngine._txAmountInBase(
        client,
        tx.amount,
        tx.currencyCode,
        tx.date,
        tx.units,
        onFallbackCurrency: fallbackFxCurrencies.add,
      );
      if (tx.shares > 1e-8 &&
          (tx.type == PortfolioTransactionType.buy ||
              tx.type == PortfolioTransactionType.deliveryInbound ||
              tx.type == PortfolioTransactionType.sell ||
              tx.type == PortfolioTransactionType.deliveryOutbound)) {
        String? grossFallbackCurr;
        final grossInSec = PortfolioAnalyticsEngine._txGrossInSecurityCurrency(
          client,
          tx,
          secByUuid[secUuid],
          onFallbackCurrency: (curr) => grossFallbackCurr = curr,
        );
        if (grossInSec != null && grossInSec > 1e-9) {
          lastTxPriceNativeBySec[secUuid] = grossInSec / tx.shares;
          lastTxPriceFallbackCurrBySec[secUuid] = grossFallbackCurr;
        }
      }
      final feeBase = PortfolioAnalyticsEngine._txUnitTotalInBase(
        client,
        tx.units,
        TransactionUnitType.fee,
        tx.currencyCode,
        tx.date,
        onFallbackCurrency: fallbackFxCurrencies.add,
      );
      final taxBase = PortfolioAnalyticsEngine._txUnitTotalInBase(
        client,
        tx.units,
        TransactionUnitType.tax,
        tx.currencyCode,
        tx.date,
        onFallbackCurrency: fallbackFxCurrencies.add,
      );

      feesBySec[secUuid] = (feesBySec[secUuid] ?? 0.0) + feeBase;
      taxesBySec[secUuid] = (taxesBySec[secUuid] ?? 0.0) + taxBase;
      totalFees += feeBase;
      totalTaxes += taxBase;

      switch (tx.type) {
        case PortfolioTransactionType.buy:
        case PortfolioTransactionType.deliveryInbound:
          if (tx.shares > 0) {
            totalInvestedBySec[secUuid] = (totalInvestedBySec[secUuid] ?? 0.0) + amountBase;
            double remainingToBuy = tx.shares;
            double remainingCost = amountBase;
            // First cover any open short lots in FIFO order
            while (remainingToBuy > 1e-9 && shortLots.isNotEmpty) {
              final sLot = shortLots.first;
              if (sLot.shares <= remainingToBuy + 1e-9) {
                final coverCost = remainingCost * (sLot.shares / remainingToBuy);
                if (!sLot.fromTransfer) {
                  realizedBySec[secUuid] =
                      (realizedBySec[secUuid] ?? 0.0) + (sLot.costBasisBase - coverCost);
                }
                remainingToBuy -= sLot.shares;
                remainingCost -= coverCost;
                shortLots.removeFirst();
              } else {
                final ratio = remainingToBuy / sLot.shares;
                final proceedsPart = sLot.costBasisBase * ratio;
                if (!sLot.fromTransfer) {
                  realizedBySec[secUuid] =
                      (realizedBySec[secUuid] ?? 0.0) + (proceedsPart - remainingCost);
                }
                sLot.shares -= remainingToBuy;
                sLot.costBasisBase -= proceedsPart;
                remainingToBuy = 0.0;
                remainingCost = 0.0;
              }
            }
            if (remainingToBuy > 1e-9) {
              lots.add(_FifoLot(remainingToBuy, remainingCost));
            }
          }
        case PortfolioTransactionType.sell:
        case PortfolioTransactionType.deliveryOutbound:
          if (tx.shares > 0) {
            double remainingToSell = tx.shares;
            double soldLongShares = 0.0;
            double consumedCost = 0.0;
            while (remainingToSell > 1e-9 && lots.isNotEmpty) {
              final lot = lots.first;
              if (lot.shares <= remainingToSell + 1e-9) {
                consumedCost += lot.costBasisBase;
                soldLongShares += lot.shares;
                remainingToSell -= lot.shares;
                lots.removeFirst();
              } else {
                final ratio = remainingToSell / lot.shares;
                final costPart = lot.costBasisBase * ratio;
                consumedCost += costPart;
                soldLongShares += remainingToSell;
                lot.shares -= remainingToSell;
                lot.costBasisBase -= costPart;
                remainingToSell = 0.0;
              }
            }
            double remainingProceeds = amountBase;
            if (soldLongShares > 1e-9) {
              final longProceeds =
                  remainingToSell <= 1e-9 ? amountBase : amountBase * (soldLongShares / tx.shares);
              realizedBySec[secUuid] =
                  (realizedBySec[secUuid] ?? 0.0) + (longProceeds - consumedCost);
              remainingProceeds = amountBase - longProceeds;
            }
            // Any oversold shares open a FIFO short lot (no phantom realized profit before cover)
            if (remainingToSell > 1e-9) {
              shortLots.add(_FifoLot(remainingToSell, remainingProceeds));
            }
          }
        case PortfolioTransactionType.transferIn:
          if (internalTransferTxUuids.contains(tx.uuid)) break;
          if (tx.shares > 0) {
            final incomingLots = <(double shares, double costBasisBase)>[];
            final carriedLots = client.transientTransferFifoLots[tx.uuid];
            if (carriedLots != null && carriedLots.isNotEmpty) {
              for (final cl in carriedLots) {
                if (cl.shares <= 1e-9) continue;
                incomingLots.add((cl.shares, cl.costBasisBase));
              }
            } else {
              double fallbackCost = amountBase;
              if (fallbackCost <= 1e-9) {
                final sec = secByUuid[secUuid];
                final priceNative = sec?.getPriceOnOrNull(tx.date);
                if (sec != null && priceNative != null && priceNative > 1e-9) {
                  fallbackCost = convertTracked(tx.shares * priceNative, sec.currencyCode, tx.date);
                }
              }
              incomingLots.add((tx.shares, fallbackCost));
            }

            double transferTotalBase = 0.0;
            for (final incoming in incomingLots) {
              double remainingIn = incoming.$1;
              double remainingCost = incoming.$2;
              transferTotalBase += remainingCost;
              totalInvestedBySec[secUuid] =
                  (totalInvestedBySec[secUuid] ?? 0.0) + remainingCost;

              // Cover any open FIFO short lots first so transferred-in shares
              // settle negative positions instead of leaving both lots & shortLots open.
              while (remainingIn > 1e-9 && shortLots.isNotEmpty) {
                final sLot = shortLots.first;
                if (sLot.shares <= remainingIn + 1e-9) {
                  final coverCost = remainingCost * (sLot.shares / remainingIn);
                  if (!sLot.fromTransfer) {
                    realizedBySec[secUuid] =
                        (realizedBySec[secUuid] ?? 0.0) + (sLot.costBasisBase - coverCost);
                  }
                  remainingIn -= sLot.shares;
                  remainingCost -= coverCost;
                  shortLots.removeFirst();
                } else {
                  final ratio = remainingIn / sLot.shares;
                  final proceedsPart = sLot.costBasisBase * ratio;
                  if (!sLot.fromTransfer) {
                    realizedBySec[secUuid] =
                        (realizedBySec[secUuid] ?? 0.0) + (proceedsPart - remainingCost);
                  }
                  sLot.shares -= remainingIn;
                  sLot.costBasisBase -= proceedsPart;
                  remainingIn = 0.0;
                  remainingCost = 0.0;
                }
              }
              if (remainingIn > 1e-9) {
                lots.add(_FifoLot(remainingIn, remainingCost));
              }
            }
            final priceBasisBase = amountBase > 1e-9 ? amountBase : transferTotalBase;
            if (priceBasisBase > 1e-9 && lastTxPriceNativeBySec[secUuid] == null) {
              final sec = secByUuid[secUuid];
              if (sec != null) {
                final info = client.getExchangeRateInfo(
                  client.baseCurrency,
                  sec.currencyCode,
                  tx.date,
                );
                final unitNative = (priceBasisBase / tx.shares) * info.rate;
                if (unitNative > 1e-9) {
                  lastTxPriceNativeBySec[secUuid] = unitNative;
                  lastTxPriceFallbackCurrBySec[secUuid] = info.isFallback
                      ? PortfolioClient.resolveCurrencyUnit(sec.currencyCode).major
                      : null;
                }
              }
            }
          }
        case PortfolioTransactionType.transferOut:
          if (internalTransferTxUuids.contains(tx.uuid)) break;
          // Cross-envelope depot transfer out: remove FIFO lots & reduce invested capital
          // WITHOUT booking any realized capital gain (a transfer is not a sale!).
          if (tx.shares > 0) {
            double remainingToTransfer = tx.shares;
            double consumedCost = 0.0;
            while (remainingToTransfer > 1e-9 && lots.isNotEmpty) {
              final lot = lots.first;
              if (lot.shares <= remainingToTransfer + 1e-9) {
                consumedCost += lot.costBasisBase;
                remainingToTransfer -= lot.shares;
                lots.removeFirst();
              } else {
                final ratio = remainingToTransfer / lot.shares;
                final costPart = lot.costBasisBase * ratio;
                consumedCost += costPart;
                lot.shares -= remainingToTransfer;
                lot.costBasisBase -= costPart;
                remainingToTransfer = 0.0;
              }
            }
            if (consumedCost > 0) {
              totalInvestedBySec[secUuid] =
                  max(0.0, (totalInvestedBySec[secUuid] ?? 0.0) - consumedCost);
            }
            // Any unpaired transferOut exceeding long lots opens a short lot rather than
            // silently dropping shares from the position balance.
            if (remainingToTransfer > 1e-9) {
              double shortBasis = 0.0;
              if (amountBase > 1e-9) {
                shortBasis = amountBase * (remainingToTransfer / tx.shares);
              } else {
                final sec = secByUuid[secUuid];
                final priceNative = sec?.getPriceOnOrNull(tx.date);
                if (sec != null && priceNative != null && priceNative > 1e-9) {
                  shortBasis =
                      convertTracked(remainingToTransfer * priceNative, sec.currencyCode, tx.date);
                }
              }
              shortLots.add(_FifoLot(remainingToTransfer, shortBasis, fromTransfer: true));
            }
          }
      }
    }

    // 2. Account transactions for dividends, interest, fees, taxes, and cash balances
    final dividendsBySec = <String, double>{};
    double totalDividends = 0.0;
    double totalInterest = 0.0;

    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (PortfolioAnalyticsEngine._dayKey(tx.date) > endKey) continue;
        if (tx.type != AccountTransactionType.dividends &&
            tx.type != AccountTransactionType.interest &&
            tx.type != AccountTransactionType.interestCharge &&
            tx.type != AccountTransactionType.fees &&
            tx.type != AccountTransactionType.feesRefund &&
            tx.type != AccountTransactionType.taxes &&
            tx.type != AccountTransactionType.taxRefund) {
          continue;
        }
        final amountBase = PortfolioAnalyticsEngine._txAmountInBase(
          client,
          tx.amount,
          tx.currencyCode,
          tx.date,
          tx.units,
          onFallbackCurrency: fallbackFxCurrencies.add,
        );
        final feeBase = PortfolioAnalyticsEngine._txUnitTotalInBase(
          client,
          tx.units,
          TransactionUnitType.fee,
          tx.currencyCode,
          tx.date,
          onFallbackCurrency: fallbackFxCurrencies.add,
        );
        final taxBase = PortfolioAnalyticsEngine._txUnitTotalInBase(
          client,
          tx.units,
          TransactionUnitType.tax,
          tx.currencyCode,
          tx.date,
          onFallbackCurrency: fallbackFxCurrencies.add,
        );

        switch (tx.type) {
          case AccountTransactionType.dividends:
            totalDividends += amountBase;
            if (tx.securityUuid != null) {
              dividendsBySec[tx.securityUuid!] =
                  (dividendsBySec[tx.securityUuid!] ?? 0.0) + amountBase;
              feesBySec[tx.securityUuid!] = (feesBySec[tx.securityUuid!] ?? 0.0) + feeBase;
              taxesBySec[tx.securityUuid!] = (taxesBySec[tx.securityUuid!] ?? 0.0) + taxBase;
            }
            totalTaxes += taxBase;
            totalFees += feeBase;
          case AccountTransactionType.interest:
            totalInterest += amountBase;
            totalTaxes += taxBase;
            totalFees += feeBase;
          case AccountTransactionType.interestCharge:
            totalInterest -= amountBase;
            totalTaxes += taxBase;
            totalFees += feeBase;
          case AccountTransactionType.fees:
            totalFees += amountBase;
            if (tx.securityUuid != null) {
              feesBySec[tx.securityUuid!] = (feesBySec[tx.securityUuid!] ?? 0.0) + amountBase;
              standaloneChargesBySec[tx.securityUuid!] =
                  (standaloneChargesBySec[tx.securityUuid!] ?? 0.0) + amountBase;
            }
          case AccountTransactionType.feesRefund:
            totalFees -= amountBase;
            if (tx.securityUuid != null) {
              feesBySec[tx.securityUuid!] = (feesBySec[tx.securityUuid!] ?? 0.0) - amountBase;
              standaloneChargesBySec[tx.securityUuid!] =
                  (standaloneChargesBySec[tx.securityUuid!] ?? 0.0) - amountBase;
            }
          case AccountTransactionType.taxes:
            totalTaxes += amountBase;
            if (tx.securityUuid != null) {
              taxesBySec[tx.securityUuid!] = (taxesBySec[tx.securityUuid!] ?? 0.0) + amountBase;
              standaloneChargesBySec[tx.securityUuid!] =
                  (standaloneChargesBySec[tx.securityUuid!] ?? 0.0) + amountBase;
            }
          case AccountTransactionType.taxRefund:
            totalTaxes -= amountBase;
            if (tx.securityUuid != null) {
              taxesBySec[tx.securityUuid!] = (taxesBySec[tx.securityUuid!] ?? 0.0) - amountBase;
              standaloneChargesBySec[tx.securityUuid!] =
                  (standaloneChargesBySec[tx.securityUuid!] ?? 0.0) - amountBase;
            }
          default:
            break;
        }
      }
    }

    // 3. Cash account balances (plus explicit in-transit cash buckets for delayed
    //    paired account transfers so sum(cashAccounts) == totalCashBase AND
    //    sum(currencyExposure) == totalWealthBase even on mid-transit dates)
    double totalCashBase = 0.0;
    final rawCash = <(Account, double, double)>[];
    for (final acc in client.accounts) {
      final nativeBal = acc.balanceOn(end);
      final baseBal = convertTracked(nativeBal, acc.currencyCode, end);
      totalCashBase += baseBal;
      if (!acc.isRetired || baseBal.abs() > 1e-6) {
        rawCash.add((acc, nativeBal, baseBal));
      }
    }
    final inTransitByCurrency = <String, double>{};
    final accTransferInfo = PortfolioAnalyticsEngine._pairInternalAccountTransfers(client);
    for (final (outTx, inTx) in accTransferInfo.pairs) {
      final outDay = PortfolioAnalyticsEngine._dayKey(outTx.date);
      final inDay = PortfolioAnalyticsEngine._dayKey(inTx.date);
      if (outDay <= endKey && inDay > endKey) {
        final curr = PortfolioClient.normalizeCurrencyCode(outTx.currencyCode);
        inTransitByCurrency[curr] = (inTransitByCurrency[curr] ?? 0.0) + outTx.amount;
      } else if (inDay <= endKey && outDay > endKey) {
        final curr = PortfolioClient.normalizeCurrencyCode(inTx.currencyCode);
        inTransitByCurrency[curr] = (inTransitByCurrency[curr] ?? 0.0) - inTx.amount;
      }
    }
    inTransitByCurrency.forEach((curr, nativeAmt) {
      if (nativeAmt.abs() <= 1e-6) return;
      final baseAmt = convertTracked(nativeAmt, curr, end);
      totalCashBase += baseAmt;
      final transitAcc = Account(
        uuid: '__in_transit_cash_${curr}__',
        name: 'In-Transit ($curr)',
        currencyCode: curr,
        isRetired: true,
      );
      rawCash.add((transitAcc, nativeAmt, baseAmt));
    });

    // 4. Security positions
    double totalSecBase = 0.0;
    double totalCostBasis = 0.0;
    double totalUnrealizedGain = 0.0;
    double totalRealized = 0.0;
    final tempPositions = <SecurityPosition>[];

    for (final sec in client.securities) {
      final lots = lotsBySec[sec.uuid];
      final shortLots = shortLotsBySec[sec.uuid];
      double longShares = 0.0;
      double longCost = 0.0;
      if (lots != null) {
        for (final l in lots) {
          longShares += l.shares;
          longCost += l.costBasisBase;
        }
      }
      double shortShares = 0.0;
      double shortCost = 0.0;
      if (shortLots != null) {
        for (final l in shortLots) {
          shortShares += l.shares;
          shortCost += l.costBasisBase;
        }
      }
      final shares = longShares - shortShares;
      final costBasis = longCost - shortCost;
      final realized = realizedBySec[sec.uuid] ?? 0.0;
      totalRealized += realized;

      if (shares.abs() <= 1e-8) continue;

      final quotedPriceNative = sec.getPriceOnOrNull(end);
      final double priceNative;
      final double valueBase;
      if (quotedPriceNative != null) {
        priceNative = quotedPriceNative;
        valueBase = convertTracked(shares * priceNative, sec.currencyCode, end);
      } else if (lastTxPriceNativeBySec[sec.uuid] != null) {
        // No quote on or before asOfDate: value at last execution price in the security's
        // native currency (excluding fees/taxes), converted at [end]'s FX rate so FX
        // moves are preserved without fabricating a native price drop.
        final txFallbackCurr = lastTxPriceFallbackCurrBySec[sec.uuid];
        if (txFallbackCurr != null) {
          fallbackFxCurrencies.add(txFallbackCurr);
        }
        priceNative = lastTxPriceNativeBySec[sec.uuid]!;
        valueBase = convertTracked(shares * priceNative, sec.currencyCode, end);
      } else if (costBasis.abs() > 1e-8) {
        valueBase = costBasis;
        final rateToBase = convertTracked(1.0, sec.currencyCode, end);
        priceNative = rateToBase > 1e-9 ? (costBasis / shares).abs() / rateToBase : 0.0;
      } else {
        priceNative = 0.0;
        valueBase = 0.0;
      }

      // Compute 24h / previous trading session change (both amount and ratio in baseCurrency,
      // and strictly zeroed out if the latest or prior quote is stale > 7 calendar days).
      final (prevPriceNative, prevPriceDate, hasFreshDailyChange) =
          PortfolioAnalyticsEngine._previousCloseBefore(sec, end);
      final prevValueBase = (hasFreshDailyChange && prevPriceNative > 1e-9)
          ? convertTracked(shares * prevPriceNative, sec.currencyCode, prevPriceDate)
          : 0.0;
      final dailyChangeBase =
          (hasFreshDailyChange && prevValueBase.abs() > 1e-9) ? valueBase - prevValueBase : 0.0;
      final dailyChangeRatio = (hasFreshDailyChange && prevValueBase.abs() > 1e-9)
          ? dailyChangeBase / prevValueBase.abs()
          : 0.0;

      totalSecBase += valueBase;
      // Sum gross deployed FIFO cost basis (`costBasis.abs()`) so coexisting long and
      // short positions never cancel each other out to near-zero or flip sign, while
      // `totalUnrealizedGain` sums each position's exact algebraic `valueBase - costBasis`.
      totalCostBasis += costBasis.abs();
      totalUnrealizedGain += (valueBase - costBasis);

      tempPositions.add(
        SecurityPosition(
          security: sec,
          shares: shares,
          latestPriceNative: priceNative,
          previousClosePriceNative: prevPriceNative,
          marketValueBase: valueBase,
          dailyChangeBase: dailyChangeBase,
          dailyChangeRatio: dailyChangeRatio,
          fifoCostBasisBase: costBasis,
          totalInvestedBase: totalInvestedBySec[sec.uuid] ?? costBasis,
          realizedGainBase: realized,
          dividendsBase: dividendsBySec[sec.uuid] ?? 0.0,
          feesBase: feesBySec[sec.uuid] ?? 0.0,
          taxesBase: taxesBySec[sec.uuid] ?? 0.0,
          standaloneChargesBase: standaloneChargesBySec[sec.uuid] ?? 0.0,
          weightInPortfolio: 0.0, // filled below
          firstTransactionDate: firstTxBySec[sec.uuid],
        ),
      );
    }

    final totalWealth = totalSecBase + totalCashBase;
    final positions = tempPositions
        .map(
          (p) => SecurityPosition(
            security: p.security,
            shares: p.shares,
            latestPriceNative: p.latestPriceNative,
            previousClosePriceNative: p.previousClosePriceNative,
            marketValueBase: p.marketValueBase,
            dailyChangeBase: p.dailyChangeBase,
            dailyChangeRatio: p.dailyChangeRatio,
            fifoCostBasisBase: p.fifoCostBasisBase,
            totalInvestedBase: p.totalInvestedBase,
            realizedGainBase: p.realizedGainBase,
            dividendsBase: p.dividendsBase,
            feesBase: p.feesBase,
            taxesBase: p.taxesBase,
            standaloneChargesBase: p.standaloneChargesBase,
            weightInPortfolio: totalWealth > 1e-6 ? p.marketValueBase / totalWealth : 0.0,
            firstTransactionDate: p.firstTransactionDate,
          ),
        )
        .toList()
      ..sort((a, b) => b.marketValueBase.compareTo(a.marketValueBase));

    final cashItems = rawCash
        .map(
          (e) => AccountBalanceItem(
            account: e.$1,
            balanceNative: e.$2,
            balanceBase: e.$3,
            weightInPortfolio: totalWealth > 1e-6 ? e.$3 / totalWealth : 0.0,
          ),
        )
        .toList()
      ..sort((a, b) => b.balanceBase.compareTo(a.balanceBase));

    return StatementOfAssets(
      asOfDate: end,
      baseCurrency: client.baseCurrency,
      positions: positions,
      cashAccounts: cashItems,
      totalSecuritiesBase: totalSecBase,
      totalCashBase: totalCashBase,
      totalCostBasisBase: totalCostBasis,
      totalUnrealizedGainBase: totalUnrealizedGain,
      totalRealizedGainBase: totalRealized,
      totalDividendsBase: totalDividends,
      totalInterestBase: totalInterest,
      totalFeesBase: totalFees,
      totalTaxesBase: totalTaxes,
      fallbackFxCurrencies: fallbackFxCurrencies.toList()..sort(),
    );
  }

}
