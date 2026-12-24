part of '../portfolio_analytics.dart';

class _FifoLot {
  double shares;
  double costBasisBase;
  _FifoLot(this.shares, this.costBasisBase);
}


class _StatementEngine {
  /// Computes complete Statement of Assets (Holdings + Cash + FIFO Cost Basis + Realized/Unrealized Gains).
  static StatementOfAssets computeStatementOfAssets(
    PortfolioClient client, {
    DateTime? asOfDate,
  }) {
    final end = PortfolioAnalyticsEngine._dayOnly(asOfDate ?? DateTime.now());
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59);

    // 1. Collect all portfolio transactions chronologically for FIFO lots
    final allPortTxs = <PortfolioTransaction>[];
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        if (!tx.date.isAfter(endOfDay)) allPortTxs.add(tx);
      }
    }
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

    final lotsBySec = <String, List<_FifoLot>>{};
    final shortLotsBySec = <String, List<_FifoLot>>{};
    final totalInvestedBySec = <String, double>{};
    final realizedBySec = <String, double>{};
    final feesBySec = <String, double>{};
    final taxesBySec = <String, double>{};
    final firstTxBySec = <String, DateTime>{};

    double totalFees = 0.0;
    double totalTaxes = 0.0;
    final fallbackFxCurrencies = <String>{};

    double convertTracked(double amt, String fromCurr, DateTime dt) {
      if (fromCurr.isEmpty || fromCurr.toUpperCase() == client.baseCurrency.toUpperCase()) {
        return amt;
      }
      final info = client.getExchangeRateInfo(fromCurr, client.baseCurrency, dt);
      if (info.isFallback) fallbackFxCurrencies.add(fromCurr.toUpperCase());
      return amt * info.rate;
    }

    for (final tx in allPortTxs) {
      final secUuid = tx.securityUuid;
      firstTxBySec.putIfAbsent(secUuid, () => tx.date);
      final lots = lotsBySec.putIfAbsent(secUuid, () => []);
      final shortLots = shortLotsBySec.putIfAbsent(secUuid, () => []);

      final amountBase = PortfolioAnalyticsEngine._txAmountInBase(
        client,
        tx.amount,
        tx.currencyCode,
        tx.date,
        tx.units,
        onFallbackCurrency: fallbackFxCurrencies.add,
      );
      final feeBase = tx.fees > 0
          ? PortfolioAnalyticsEngine._txAmountInBase(
              client,
              tx.fees,
              tx.currencyCode,
              tx.date,
              tx.units,
              onFallbackCurrency: fallbackFxCurrencies.add,
            )
          : 0.0;
      final taxBase = tx.taxes > 0
          ? PortfolioAnalyticsEngine._txAmountInBase(
              client,
              tx.taxes,
              tx.currencyCode,
              tx.date,
              tx.units,
              onFallbackCurrency: fallbackFxCurrencies.add,
            )
          : 0.0;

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
                realizedBySec[secUuid] =
                    (realizedBySec[secUuid] ?? 0.0) + (sLot.costBasisBase - coverCost);
                remainingToBuy -= sLot.shares;
                remainingCost -= coverCost;
                shortLots.removeAt(0);
              } else {
                final ratio = remainingToBuy / sLot.shares;
                final proceedsPart = sLot.costBasisBase * ratio;
                realizedBySec[secUuid] =
                    (realizedBySec[secUuid] ?? 0.0) + (proceedsPart - remainingCost);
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
                lots.removeAt(0);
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
        case PortfolioTransactionType.transferOut:
          // Internal portfolio transfers cancel out across the total client FIFO pool
          break;
      }
    }

    // 2. Account transactions for dividends, interest, fees, taxes, and cash balances
    final dividendsBySec = <String, double>{};
    double totalDividends = 0.0;
    double totalInterest = 0.0;

    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (tx.date.isAfter(endOfDay)) continue;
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
        final feeBase = tx.fees > 0
            ? PortfolioAnalyticsEngine._txAmountInBase(
                client,
                tx.fees,
                tx.currencyCode,
                tx.date,
                tx.units,
                onFallbackCurrency: fallbackFxCurrencies.add,
              )
            : 0.0;
        final taxBase = tx.taxes > 0
            ? PortfolioAnalyticsEngine._txAmountInBase(
                client,
                tx.taxes,
                tx.currencyCode,
                tx.date,
                tx.units,
                onFallbackCurrency: fallbackFxCurrencies.add,
              )
            : 0.0;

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
          case AccountTransactionType.fees:
            totalFees += amountBase;
            if (tx.securityUuid != null) {
              feesBySec[tx.securityUuid!] = (feesBySec[tx.securityUuid!] ?? 0.0) + amountBase;
            }
          case AccountTransactionType.feesRefund:
            totalFees -= amountBase;
            if (tx.securityUuid != null) {
              feesBySec[tx.securityUuid!] = (feesBySec[tx.securityUuid!] ?? 0.0) - amountBase;
            }
          case AccountTransactionType.taxes:
            totalTaxes += amountBase;
            if (tx.securityUuid != null) {
              taxesBySec[tx.securityUuid!] = (taxesBySec[tx.securityUuid!] ?? 0.0) + amountBase;
            }
          case AccountTransactionType.taxRefund:
            totalTaxes -= amountBase;
            if (tx.securityUuid != null) {
              taxesBySec[tx.securityUuid!] = (taxesBySec[tx.securityUuid!] ?? 0.0) - amountBase;
            }
          default:
            break;
        }
      }
    }

    // 3. Cash account balances
    double totalCashBase = 0.0;
    final rawCash = <(Account, double, double)>[];
    for (final acc in client.accounts) {
      final nativeBal = acc.balanceOn(end);
      final baseBal = convertTracked(nativeBal, acc.currencyCode, end);
      totalCashBase += baseBal;
      if (!acc.isRetired || baseBal.abs() > 0.01) {
        rawCash.add((acc, nativeBal, baseBal));
      }
    }

    // 4. Security positions
    double totalSecBase = 0.0;
    double totalCostBasis = 0.0;
    double totalRealized = 0.0;
    final tempPositions = <SecurityPosition>[];

    for (final sec in client.securities) {
      final lots = lotsBySec[sec.uuid] ?? const [];
      final shortLots = shortLotsBySec[sec.uuid] ?? const [];
      final longShares = lots.fold(0.0, (s, l) => s + l.shares);
      final shortShares = shortLots.fold(0.0, (s, l) => s + l.shares);
      final shares = longShares - shortShares;
      final costBasis = lots.fold(0.0, (s, l) => s + l.costBasisBase) -
          shortLots.fold(0.0, (s, l) => s + l.costBasisBase);
      final realized = realizedBySec[sec.uuid] ?? 0.0;
      totalRealized += realized;

      if (shares.abs() <= 1e-8) continue;

      final priceNative = sec.getPriceOn(end);
      final valueNative = shares * priceNative;
      final valueBase = convertTracked(valueNative, sec.currencyCode, end);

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
      totalCostBasis += costBasis;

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
      totalUnrealizedGainBase: totalSecBase - totalCostBasis,
      totalRealizedGainBase: totalRealized,
      totalDividendsBase: totalDividends,
      totalInterestBase: totalInterest,
      totalFeesBase: totalFees,
      totalTaxesBase: totalTaxes,
      fallbackFxCurrencies: fallbackFxCurrencies.toList()..sort(),
    );
  }

}
