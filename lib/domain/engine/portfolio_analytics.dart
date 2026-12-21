import 'dart:math';
import '../models/portfolio_models.dart';

enum ReportingPeriod {
  p1M,
  p3M,
  p6M,
  ytd,
  p1Y,
  p3Y,
  p5Y,
  max,
  custom,
}

class SecurityPosition {
  final Security security;
  final double shares;
  final double latestPriceNative;
  final double previousClosePriceNative;
  final double marketValueBase;
  final double dailyChangeBase;
  final double dailyChangeRatio;
  final double fifoCostBasisBase;
  final double totalInvestedBase;
  final double realizedGainBase;
  final double dividendsBase;
  final double feesBase;
  final double taxesBase;
  final double weightInPortfolio;
  final DateTime? firstTransactionDate;

  SecurityPosition({
    required this.security,
    required this.shares,
    required this.latestPriceNative,
    this.previousClosePriceNative = 0.0,
    required this.marketValueBase,
    this.dailyChangeBase = 0.0,
    this.dailyChangeRatio = 0.0,
    required this.fifoCostBasisBase,
    this.totalInvestedBase = 0.0,
    required this.realizedGainBase,
    required this.dividendsBase,
    required this.feesBase,
    required this.taxesBase,
    required this.weightInPortfolio,
    this.firstTransactionDate,
  });

  double get averageCostBase => shares > 1e-9 ? fifoCostBasisBase / shares : 0.0;
  double get unrealizedGainBase => marketValueBase - fifoCostBasisBase;
  double get unrealizedGainRatio =>
      fifoCostBasisBase > 1e-6 ? unrealizedGainBase / fifoCostBasisBase : 0.0;
  double get totalGainBase => unrealizedGainBase + realizedGainBase + dividendsBase;

  /// Uses total historical capital invested (never smaller than remaining FIFO cost)
  /// so partial sales do not artificially inflate the total gain percentage.
  double get totalGainRatio {
    final denom = max(fifoCostBasisBase, totalInvestedBase);
    return denom > 1e-6 ? totalGainBase / denom : 0.0;
  }
}

class AccountBalanceItem {
  final Account account;
  final double balanceNative;
  final double balanceBase;
  final double weightInPortfolio;

  AccountBalanceItem({
    required this.account,
    required this.balanceNative,
    required this.balanceBase,
    required this.weightInPortfolio,
  });
}

class StatementOfAssets {
  final DateTime asOfDate;
  final String baseCurrency;
  final List<SecurityPosition> positions;
  final List<AccountBalanceItem> cashAccounts;
  final double totalSecuritiesBase;
  final double totalCashBase;
  final double totalCostBasisBase;
  final double totalUnrealizedGainBase;
  final double totalRealizedGainBase;
  final double totalDividendsBase;
  final double totalInterestBase;
  final double totalFeesBase;
  final double totalTaxesBase;
  final List<String> fallbackFxCurrencies;

  StatementOfAssets({
    required this.asOfDate,
    required this.baseCurrency,
    required this.positions,
    required this.cashAccounts,
    required this.totalSecuritiesBase,
    required this.totalCashBase,
    required this.totalCostBasisBase,
    required this.totalUnrealizedGainBase,
    required this.totalRealizedGainBase,
    required this.totalDividendsBase,
    required this.totalInterestBase,
    required this.totalFeesBase,
    required this.totalTaxesBase,
    this.fallbackFxCurrencies = const [],
  });

  bool get usedStaticFxFallback => fallbackFxCurrencies.isNotEmpty;

  double get totalWealthBase => totalSecuritiesBase + totalCashBase;
  double get unrealizedGainRatio =>
      totalCostBasisBase > 1e-6 ? totalUnrealizedGainBase / totalCostBasisBase : 0.0;
  double get totalDailyChangeBase =>
      positions.fold(0.0, (sum, p) => sum + p.dailyChangeBase);
  double get totalDailyChangeRatio {
    final prevSecurities = totalSecuritiesBase - totalDailyChangeBase;
    return prevSecurities > 1e-6 ? totalDailyChangeBase / prevSecurities : 0.0;
  }
}

class DailyValuationPoint {
  final DateTime date;
  final double totalWealth;
  final double securitiesValue;
  final double cashValue;
  final double investedCapital;
  final double externalFlow;
  final double cumulativeTtwror;

  DailyValuationPoint({
    required this.date,
    required this.totalWealth,
    required this.securitiesValue,
    required this.cashValue,
    required this.investedCapital,
    required this.externalFlow,
    required this.cumulativeTtwror,
  });
}

class PerformanceReport {
  final DateTime startDate;
  final DateTime endDate;
  final double startWealth;
  final double endWealth;
  final double netExternalFlows;
  final double absoluteGain;
  final double ttwror;
  final double ttwrorAnnualized;
  final double irr;
  final double dividendsInPeriod;
  final double interestInPeriod;
  final double feesInPeriod;
  final double taxesInPeriod;
  final double maxDrawdown;
  final double volatilityAnnualized;
  final double sharpeRatio;
  final double sortinoRatio;
  final List<DailyValuationPoint> series;

  /// Year -> (Month 1..12 -> monthly TTWROR return)
  final Map<int, Map<int, double>> monthlyHeatmap;

  /// Year -> annual TTWROR return
  final Map<int, double> yearlyReturns;

  PerformanceReport({
    required this.startDate,
    required this.endDate,
    required this.startWealth,
    required this.endWealth,
    required this.netExternalFlows,
    required this.absoluteGain,
    required this.ttwror,
    required this.ttwrorAnnualized,
    required this.irr,
    required this.dividendsInPeriod,
    required this.interestInPeriod,
    required this.feesInPeriod,
    required this.taxesInPeriod,
    required this.maxDrawdown,
    required this.volatilityAnnualized,
    this.sharpeRatio = 0.0,
    this.sortinoRatio = 0.0,
    required this.series,
    required this.monthlyHeatmap,
    required this.yearlyReturns,
  });
}

class DividendAnalytics {
  final double totalAllTime;
  final double trailing12Months;
  final double currentYearTotal;
  final double averageMonthlyTtm;
  final double yieldOnCost;
  final Map<int, double> byYear; // year -> amount
  final Map<String, double> byYearMonth; // "YYYY-MM" -> amount
  final Map<String, double> bySecurityUuid; // securityUuid -> total all time

  DividendAnalytics({
    required this.totalAllTime,
    required this.trailing12Months,
    required this.currentYearTotal,
    required this.averageMonthlyTtm,
    required this.yieldOnCost,
    required this.byYear,
    required this.byYearMonth,
    required this.bySecurityUuid,
  });
}

class ClassificationReportNode {
  final Classification classification;
  final double actualValueBase;
  final double actualWeightRatio;
  final double targetWeightRatio;
  final double targetValueBase;
  final double rebalanceDeltaBase; // positive = buy, negative = sell
  final List<ClassificationReportNode> children;

  ClassificationReportNode({
    required this.classification,
    required this.actualValueBase,
    required this.actualWeightRatio,
    required this.targetWeightRatio,
    required this.targetValueBase,
    required this.rebalanceDeltaBase,
    required this.children,
  });
}

class TaxonomyReport {
  final Taxonomy taxonomy;
  final double totalAssignedBase;
  final double unassignedBase;
  final double totalPortfolioBase;
  final ClassificationReportNode root;

  TaxonomyReport({
    required this.taxonomy,
    required this.totalAssignedBase,
    required this.unassignedBase,
    required this.totalPortfolioBase,
    required this.root,
  });
}

class UnifiedTransaction {
  final String id;
  final DateTime date;
  final String title;
  final String typeLabelKey;
  final double amountNative;
  final String currencyCode;
  final double amountBase;
  final double shares;
  final double fees;
  final double taxes;
  final String? note;
  final Security? security;
  final Account? account;
  final Portfolio? portfolio;
  final PortfolioTransaction? portfolioTx;
  final AccountTransaction? accountTx;
  final bool isPositiveCashflow;

  UnifiedTransaction({
    required this.id,
    required this.date,
    required this.title,
    required this.typeLabelKey,
    required this.amountNative,
    required this.currencyCode,
    required this.amountBase,
    required this.shares,
    required this.fees,
    required this.taxes,
    this.note,
    this.security,
    this.account,
    this.portfolio,
    this.portfolioTx,
    this.accountTx,
    required this.isPositiveCashflow,
  });
}

class _FifoLot {
  double shares;
  double costBasisBase;
  _FifoLot(this.shares, this.costBasisBase);
}

class PortfolioAnalyticsEngine {
  /// Determines earliest activity date in the client.
  static DateTime getFirstActivityDate(PortfolioClient client, DateTime fallback) {
    DateTime? earliest;
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (earliest == null || tx.date.isBefore(earliest)) earliest = tx.date;
      }
    }
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        if (earliest == null || tx.date.isBefore(earliest)) earliest = tx.date;
      }
    }
    if (earliest == null) return _dayOnly(fallback);
    return _dayOnly(earliest);
  }

  static DateTime resolvePeriodStart(
    PortfolioClient client,
    ReportingPeriod period,
    DateTime endDate, {
    DateTime? customStartDate,
  }) {
    final end = _dayOnly(endDate);
    final first = getFirstActivityDate(client, end);
    DateTime candidate;
    switch (period) {
      case ReportingPeriod.p1M:
        candidate = DateTime(end.year, end.month - 1, end.day);
      case ReportingPeriod.p3M:
        candidate = DateTime(end.year, end.month - 3, end.day);
      case ReportingPeriod.p6M:
        candidate = DateTime(end.year, end.month - 6, end.day);
      case ReportingPeriod.ytd:
        candidate = DateTime(end.year, 1, 1);
      case ReportingPeriod.p1Y:
        candidate = DateTime(end.year - 1, end.month, end.day);
      case ReportingPeriod.p3Y:
        candidate = DateTime(end.year - 3, end.month, end.day);
      case ReportingPeriod.p5Y:
        candidate = DateTime(end.year - 5, end.month, end.day);
      case ReportingPeriod.max:
        return first;
      case ReportingPeriod.custom:
        if (customStartDate != null) {
          final d = _dayOnly(customStartDate);
          return d.isAfter(end) ? end : d;
        }
        return first;
    }
    return candidate.isBefore(first) ? first : candidate;
  }

  /// Computes complete Statement of Assets (Holdings + Cash + FIFO Cost Basis + Realized/Unrealized Gains).
  static StatementOfAssets computeStatementOfAssets(
    PortfolioClient client, {
    DateTime? asOfDate,
  }) {
    final end = _dayOnly(asOfDate ?? DateTime.now());
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59);

    // 1. Collect all portfolio transactions chronologically for FIFO lots
    final allPortTxs = <PortfolioTransaction>[];
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        if (!tx.date.isAfter(endOfDay)) allPortTxs.add(tx);
      }
    }
    // Sort chronologically, breaking ties so purchases/inflows always precede sales/outflows
    allPortTxs.sort((a, b) {
      final cmp = a.date.compareTo(b.date);
      if (cmp != 0) return cmp;
      final aIn = a.type.isPurchaseOrInbound ? 0 : 1;
      final bIn = b.type.isPurchaseOrInbound ? 0 : 1;
      return aIn.compareTo(bIn);
    });

    final lotsBySec = <String, List<_FifoLot>>{};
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

      final amountBase = _txAmountInBase(
        client,
        tx.amount,
        tx.currencyCode,
        tx.date,
        tx.units,
        onFallbackCurrency: fallbackFxCurrencies.add,
      );
      final feeBase = convertTracked(tx.fees, tx.currencyCode, tx.date);
      final taxBase = convertTracked(tx.taxes, tx.currencyCode, tx.date);

      feesBySec[secUuid] = (feesBySec[secUuid] ?? 0.0) + feeBase;
      taxesBySec[secUuid] = (taxesBySec[secUuid] ?? 0.0) + taxBase;
      totalFees += feeBase;
      totalTaxes += taxBase;

      switch (tx.type) {
        case PortfolioTransactionType.buy:
        case PortfolioTransactionType.deliveryInbound:
          if (tx.shares > 0) {
            lots.add(_FifoLot(tx.shares, amountBase));
            totalInvestedBySec[secUuid] = (totalInvestedBySec[secUuid] ?? 0.0) + amountBase;
          }
        case PortfolioTransactionType.sell:
        case PortfolioTransactionType.deliveryOutbound:
          double remainingToSell = tx.shares;
          double consumedCost = 0.0;
          while (remainingToSell > 1e-9 && lots.isNotEmpty) {
            final lot = lots.first;
            if (lot.shares <= remainingToSell + 1e-9) {
              consumedCost += lot.costBasisBase;
              remainingToSell -= lot.shares;
              lots.removeAt(0);
            } else {
              final ratio = remainingToSell / lot.shares;
              final costPart = lot.costBasisBase * ratio;
              consumedCost += costPart;
              lot.shares -= remainingToSell;
              lot.costBasisBase -= costPart;
              remainingToSell = 0.0;
            }
          }
          final realized = amountBase - consumedCost;
          realizedBySec[secUuid] = (realizedBySec[secUuid] ?? 0.0) + realized;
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
        final amountBase = client.convertCurrency(
          tx.amount,
          tx.currencyCode,
          client.baseCurrency,
          tx.date,
        );
        final feeBase = client.convertCurrency(
          tx.fees,
          tx.currencyCode,
          client.baseCurrency,
          tx.date,
        );
        final taxBase = client.convertCurrency(
          tx.taxes,
          tx.currencyCode,
          client.baseCurrency,
          tx.date,
        );

        switch (tx.type) {
          case AccountTransactionType.dividends:
            totalDividends += amountBase;
            if (tx.securityUuid != null) {
              dividendsBySec[tx.securityUuid!] =
                  (dividendsBySec[tx.securityUuid!] ?? 0.0) + amountBase;
            }
            totalTaxes += taxBase;
            totalFees += feeBase;
          case AccountTransactionType.interest:
            totalInterest += amountBase;
            totalTaxes += taxBase;
          case AccountTransactionType.interestCharge:
            totalInterest -= amountBase;
          case AccountTransactionType.fees:
            totalFees += amountBase;
          case AccountTransactionType.feesRefund:
            totalFees -= amountBase;
          case AccountTransactionType.taxes:
            totalTaxes += amountBase;
          case AccountTransactionType.taxRefund:
            totalTaxes -= amountBase;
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
      final shares = lots.fold(0.0, (s, l) => s + l.shares);
      final costBasis = lots.fold(0.0, (s, l) => s + l.costBasisBase);
      final realized = realizedBySec[sec.uuid] ?? 0.0;
      totalRealized += realized;

      if (shares <= 1e-8) continue;

      final priceNative = sec.getPriceOn(end);
      final valueNative = shares * priceNative;
      final valueBase = convertTracked(valueNative, sec.currencyCode, end);

      // Compute 24h / previous trading session change
      final (prevPriceNative, prevPriceDate) = _previousCloseBefore(sec, end);
      final prevValueBase = client.convertCurrency(
        shares * prevPriceNative,
        sec.currencyCode,
        client.baseCurrency,
        prevPriceDate,
      );
      final dailyChangeBase = prevPriceNative > 1e-9 ? valueBase - prevValueBase : 0.0;
      final dailyChangeRatio =
          prevPriceNative > 1e-9 ? (priceNative - prevPriceNative) / prevPriceNative : 0.0;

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

  /// Computes full daily performance report: TTWROR, annualized TTWROR, IRR/TRI,
  /// daily valuation & invested capital curve, volatility, max drawdown, and monthly heatmap.
  static PerformanceReport computePerformance(
    PortfolioClient client, {
    required DateTime startDate,
    DateTime? endDate,
    double riskFreeRate = 0.03,
  }) {
    final end = _dayOnly(endDate ?? DateTime.now());
    var start = _dayOnly(startDate);
    if (start.isAfter(end)) start = end;

    final firstActivity = getFirstActivityDate(client, start);
    final simStart = firstActivity.isBefore(start) ? firstActivity : start;

    // Index all transactions by integer YYYYMMDD day key (100% immune to DST timezone shifts!)
    final accTxByDay = <int, List<(Account, AccountTransaction)>>{};
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        final d = _dayOnly(tx.date);
        if (!d.isAfter(end)) {
          accTxByDay.putIfAbsent(_dayKey(d), () => []).add((acc, tx));
        }
      }
    }

    final portTxByDay = <int, List<PortfolioTransaction>>{};
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        final d = _dayOnly(tx.date);
        if (!d.isAfter(end)) {
          portTxByDay.putIfAbsent(_dayKey(d), () => []).add(tx);
        }
      }
    }

    final securityByUuid = {for (final s in client.securities) s.uuid: s};
    final accountByUuid = {for (final a in client.accounts) a.uuid: a};

    final sharesBySec = <String, double>{};
    final cashByAcc = <String, double>{};

    // State tracked across the whole history for heatmap + requested period
    double cumulativeInvested = 0.0;
    double ttwrorFactor = 1.0;
    double prevWealth = 0.0;

    final periodSeries = <DailyValuationPoint>[];
    final dailyReturnsInPeriod = <double>[];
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

    var cur = simStart;
    while (!cur.isAfter(end)) {
      double dayInflows = 0.0;
      double dayOutflows = 0.0;
      final curKey = _dayKey(cur);

      // Apply account transactions for cur
      final dayAccTxs = accTxByDay[curKey];
      if (dayAccTxs != null) {
        for (final (acc, tx) in dayAccTxs) {
          final signedNative = tx.type.isCredit ? tx.amount : -tx.amount;
          cashByAcc[acc.uuid] = (cashByAcc[acc.uuid] ?? 0.0) + signedNative;

          final baseAmt = _txAmountInBase(client, tx.amount, tx.currencyCode, cur, tx.units);
          if (tx.type == AccountTransactionType.deposit) {
            dayInflows += baseAmt;
          } else if (tx.type == AccountTransactionType.removal) {
            dayOutflows += baseAmt;
          }

          if (!cur.isBefore(start)) {
            if (tx.type == AccountTransactionType.dividends) {
              dividendsInPeriod += baseAmt;
              taxesInPeriod += client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, cur);
              feesInPeriod += client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, cur);
            } else if (tx.type == AccountTransactionType.interest) {
              interestInPeriod += baseAmt;
              taxesInPeriod += client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, cur);
            } else if (tx.type == AccountTransactionType.interestCharge) {
              interestInPeriod -= baseAmt;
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

          final baseAmt = _txAmountInBase(client, tx.amount, tx.currencyCode, cur, tx.units);
          // Inbound/outbound deliveries are external flows (they don't touch a cash account)
          if (tx.type == PortfolioTransactionType.deliveryInbound) {
            dayInflows += baseAmt;
          } else if (tx.type == PortfolioTransactionType.deliveryOutbound) {
            dayOutflows += baseAmt;
          }

          if (!cur.isBefore(start)) {
            feesInPeriod += client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, cur);
            taxesInPeriod += client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, cur);
          }
        }
      }

      final dayExternalFlow = dayInflows - dayOutflows;
      cumulativeInvested += dayExternalFlow;

      // Compute end-of-day valuation
      double secVal = 0.0;
      sharesBySec.forEach((secUuid, shares) {
        if (shares.abs() > 1e-8) {
          final sec = securityByUuid[secUuid];
          if (sec != null) {
            final nativeVal = shares * sec.getPriceOn(cur);
            secVal += client.convertCurrency(nativeVal, sec.currencyCode, client.baseCurrency, cur);
          }
        }
      });

      double cashVal = 0.0;
      cashByAcc.forEach((accUuid, bal) {
        if (bal.abs() > 1e-6) {
          final acc = accountByUuid[accUuid];
          if (acc != null) {
            cashVal += client.convertCurrency(bal, acc.currencyCode, client.baseCurrency, cur);
          }
        }
      });

      final totalWealth = secVal + cashVal;

      // Compute daily TTWROR return (exact Portfolio Performance convention:
      // inflows enter at start of day -> denom = prevWealth + dayInflows;
      // outflows leave at end of day -> endAdjusted = totalWealth + dayOutflows).
      // Handles simultaneous deposits AND withdrawals on the exact same day cleanly!
      double dailyReturn = 0.0;
      final denom = prevWealth + dayInflows;
      if (denom > 1e-4) {
        final endAdjusted = totalWealth + dayOutflows;
        dailyReturn = (endAdjusted / denom) - 1.0;
      }
      if (dailyReturn.isNaN || dailyReturn.isInfinite) {
        dailyReturn = 0.0;
      } else if (dailyReturn <= -1.0) {
        // Total wipeout: clamp to -99.99% instead of erasing a real crash to 0.0%
        dailyReturn = -0.9999;
      }

      // Accumulate global monthly & yearly heatmap factors
      if (totalWealth > 1e-4 || prevWealth > 1e-4) {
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
          if (startWealth > 1e-4) {
            irrCashFlows.add((DateTime(cur.year, cur.month, cur.day - 1), -startWealth));
          }
        }

        if (dayExternalFlow.abs() > 1e-6) {
          netExternalFlowsInPeriod += dayExternalFlow;
          irrCashFlows.add((cur, -dayExternalFlow));
        }

        ttwrorFactor *= (1.0 + dailyReturn);
        // Track only active trading days (Mon-Fri, plus weekends ONLY if non-zero e.g. crypto)
        final isWeekend = cur.weekday == DateTime.saturday || cur.weekday == DateTime.sunday;
        if (!isWeekend || dailyReturn.abs() > 1e-10) {
          dailyReturnsInPeriod.add(dailyReturn);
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
      // Calendar-day increment (NEVER Duration(days: 1) which shifts by +1h on DST spring forward!)
      cur = DateTime(cur.year, cur.month, cur.day + 1);
    }

    final endWealth = periodSeries.isNotEmpty ? periodSeries.last.totalWealth : 0.0;
    if (endWealth > 1e-4) {
      irrCashFlows.add((end, endWealth));
    }

    final ttwror = ttwrorFactor - 1.0;
    final totalDays = max(1, end.difference(start).inDays);
    // Avoid wild annualization extrapolation on very short periods (< 30 days)
    final ttwrorAnnualized = totalDays < 30
        ? ttwror
        : ((1.0 + ttwror) > 0
            ? pow(1.0 + ttwror, 365.25 / totalDays).toDouble() - 1.0
            : -1.0);

    final irr = _solveIrr(irrCashFlows);
    final totalDaysForAnnual = max(1, end.difference(start).inDays);
    // Estimate effective trading periods/year from observed active days (~252 for equities, ~365 for 24/7 crypto)
    final observedPerYear = (dailyReturnsInPeriod.length * 365.25 / totalDaysForAnnual)
        .clamp(252.0, 365.25);
    final periodsPerYear = observedPerYear > 300.0 ? 365.25 : 252.0;

    final volatility = _computeAnnualizedVolatility(
      dailyReturnsInPeriod,
      periodsPerYear: periodsPerYear,
    );
    final (sharpe, sortino) = _computeSharpeAndSortino(
      dailyReturnsInPeriod,
      annualizedReturn: ttwrorAnnualized,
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
      series: periodSeries,
      monthlyHeatmap: heatmap,
      yearlyReturns: yearlyReturns,
    );
  }

  /// Computes dividend & interest analytics across all accounts.
  static DividendAnalytics computeDividends(
    PortfolioClient client, {
    DateTime? asOfDate,
    StatementOfAssets? statement,
  }) {
    final end = _dayOnly(asOfDate ?? DateTime.now());
    final ttmStart = DateTime(end.year - 1, end.month, end.day);
    final stmt = statement ?? computeStatementOfAssets(client, asOfDate: end);

    double totalAll = 0.0;
    double ttm = 0.0;
    double ytd = 0.0;
    final byYear = <int, double>{};
    final byYearMonth = <String, double>{};
    final bySec = <String, double>{};

    final endExclusive = DateTime(end.year, end.month, end.day + 1);
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        if (!tx.date.isBefore(endExclusive)) continue;
        if (tx.type != AccountTransactionType.dividends &&
            tx.type != AccountTransactionType.interest) {
          continue;
        }
        final baseAmt = _txAmountInBase(client, tx.amount, tx.currencyCode, tx.date, tx.units);
        totalAll += baseAmt;
        if (!tx.date.isBefore(ttmStart)) ttm += baseAmt;
        if (tx.date.year == end.year) ytd += baseAmt;

        byYear[tx.date.year] = (byYear[tx.date.year] ?? 0.0) + baseAmt;
        final ymKey = '${tx.date.year}-${tx.date.month.toString().padLeft(2, '0')}';
        byYearMonth[ymKey] = (byYearMonth[ymKey] ?? 0.0) + baseAmt;

        final secKey = tx.securityUuid ?? 'account:${acc.uuid}';
        bySec[secKey] = (bySec[secKey] ?? 0.0) + baseAmt;
      }
    }

    final yieldOnCost = stmt.totalCostBasisBase > 1e-6 ? ttm / stmt.totalCostBasisBase : 0.0;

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
    final stmt = statement ?? computeStatementOfAssets(client);
    final secValMap = {for (final p in stmt.positions) p.security.uuid: p.marketValueBase};
    final accValMap = {for (final a in stmt.cashAccounts) a.account.uuid: a.balanceBase};

    double sumRawValue(Classification cls) {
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
      return val;
    }

    final totalAssigned = sumRawValue(taxonomy.root);
    final totalBasis = totalAssigned > 1e-6 ? totalAssigned : stmt.totalWealthBase;

    ClassificationReportNode buildNode(Classification cls, double parentTargetValue, {bool isRoot = false}) {
      final actual = sumRawValue(cls);
      // Guard against Desktop files whose taxonomy root weight is 0 (must behave as 100%)
      final targetWeight = (isRoot && cls.targetWeightRatio <= 1e-6) ? 1.0 : cls.targetWeightRatio;
      final targetValue = parentTargetValue * targetWeight;
      final children = cls.children.map((c) => buildNode(c, targetValue)).toList()
        ..sort((a, b) => a.classification.rank.compareTo(b.classification.rank));

      return ClassificationReportNode(
        classification: cls,
        actualValueBase: actual,
        actualWeightRatio: totalBasis > 1e-6 ? actual / totalBasis : 0.0,
        targetWeightRatio: targetWeight,
        targetValueBase: targetValue,
        rebalanceDeltaBase: targetValue - actual,
        children: children,
      );
    }

    final rootNode = buildNode(taxonomy.root, totalBasis, isRoot: true);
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
        final baseAmt = _txAmountInBase(client, tx.amount, tx.currencyCode, tx.date, tx.units);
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
        final sec = client.findSecurityByUuid(tx.securityUuid);
        final baseAmt = _txAmountInBase(client, tx.amount, tx.currencyCode, tx.date, tx.units);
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

  /// Solves annualized XIRR using Newton-Raphson with guaranteed Bisection fallback.
  static double _solveIrr(List<(DateTime, double)> cashFlows) {
    if (cashFlows.length < 2) return 0.0;
    final hasPos = cashFlows.any((e) => e.$2 > 0);
    final hasNeg = cashFlows.any((e) => e.$2 < 0);
    if (!hasPos || !hasNeg) return 0.0;

    final t0 = cashFlows.first.$1;
    final times = cashFlows.map((e) => e.$1.difference(t0).inDays / 365.25).toList();
    final amounts = cashFlows.map((e) => e.$2).toList();

    if (times.last <= 1e-6) return 0.0;

    double npv(double r) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        sum += amounts[i] / pow(1.0 + r, times[i]);
      }
      return sum;
    }

    double dNpv(double r) {
      double sum = 0.0;
      for (int i = 0; i < amounts.length; i++) {
        if (times[i] == 0) continue;
        sum -= times[i] * amounts[i] / pow(1.0 + r, times[i] + 1.0);
      }
      return sum;
    }

    // 1. Newton-Raphson from r = 0.08
    double r = 0.08;
    for (int iter = 0; iter < 50; iter++) {
      final f = npv(r);
      if (f.abs() < 1e-6) return r;
      final df = dNpv(r);
      if (df.abs() < 1e-12) break;
      final next = r - f / df;
      if (next.isNaN || next.isInfinite || next <= -0.99 || next > 50.0) break;
      if ((next - r).abs() < 1e-7) return next;
      r = next;
    }

    // 2. Bisection fallback on [-0.95, 10.0]
    double low = -0.95;
    double high = 10.0;
    double fLow = npv(low);
    final fHigh = npv(high);
    if (fLow * fHigh > 0) return 0.0;

    for (int i = 0; i < 80; i++) {
      final mid = (low + high) * 0.5;
      final fMid = npv(mid);
      if (fMid.abs() < 1e-6 || (high - low) < 1e-7) return mid;
      if (fLow * fMid <= 0) {
        high = mid;
      } else {
        low = mid;
        fLow = fMid;
      }
    }
    return (low + high) * 0.5;
  }

  static double _computeAnnualizedVolatility(
    List<double> dailyReturns, {
    double periodsPerYear = 252.0,
  }) {
    if (dailyReturns.length < 2) return 0.0;
    final mean = dailyReturns.reduce((a, b) => a + b) / dailyReturns.length;
    double variance = 0.0;
    for (final r in dailyReturns) {
      final diff = r - mean;
      variance += diff * diff;
    }
    variance /= (dailyReturns.length - 1);
    return sqrt(variance) * sqrt(periodsPerYear);
  }

  static (double, double) _computeSharpeAndSortino(
    List<double> dailyReturns, {
    required double annualizedReturn,
    required double annualizedVolatility,
    double riskFreeRate = 0.03,
    double periodsPerYear = 252.0,
  }) {
    if (dailyReturns.length < 5) return (0.0, 0.0);
    final excess = annualizedReturn - riskFreeRate;
    final sharpe = annualizedVolatility > 1e-6 ? excess / annualizedVolatility : 0.0;

    final dailyRf = riskFreeRate / periodsPerYear;
    double downsideSqSum = 0.0;
    for (final r in dailyReturns) {
      final diff = r - dailyRf;
      if (diff < 0) downsideSqSum += diff * diff;
    }
    final downsideDev = sqrt(downsideSqSum / dailyReturns.length) * sqrt(periodsPerYear);
    final sortino = downsideDev > 1e-6 ? excess / downsideDev : 0.0;
    return (sharpe, sortino);
  }

  /// Generates a normalized cumulative return series (matching [dates]) for either
  /// a constant annualized benchmark (e.g. Livret A 3%, Inflation 2%) or a Security.
  static List<double> computeBenchmarkCumulativeReturns({
    required List<DateTime> dates,
    Security? security,
    double? constantAnnualRate,
  }) {
    if (dates.isEmpty) return const [];
    final start = dates.first;
    if (security != null) {
      final basePrice = security.getPriceOn(start);
      if (basePrice <= 1e-9) return List.filled(dates.length, 0.0);
      return dates.map((d) => security.getPriceOn(d) / basePrice - 1.0).toList();
    }
    final rate = constantAnnualRate ?? 0.03;
    return dates.map((d) {
      final years = d.difference(start).inDays / 365.25;
      return pow(1.0 + rate, years).toDouble() - 1.0;
    }).toList();
  }

  /// Computes currency exposure (currencyCode -> value in baseCurrency).
  static Map<String, double> computeCurrencyExposure(
    PortfolioClient client, {
    StatementOfAssets? statement,
  }) {
    final stmt = statement ?? computeStatementOfAssets(client);
    final exposure = <String, double>{};
    for (final p in stmt.positions) {
      final c = p.security.currencyCode.toUpperCase();
      exposure[c] = (exposure[c] ?? 0.0) + p.marketValueBase;
    }
    for (final a in stmt.cashAccounts) {
      final c = a.account.currencyCode.toUpperCase();
      exposure[c] = (exposure[c] ?? 0.0) + a.balanceBase;
    }
    return exposure;
  }

  /// Computes Pearson correlation matrix across top securities over the last year.
  static ({List<Security> securities, List<List<double>> matrix}) computeCorrelationMatrix(
    PortfolioClient client, {
    StatementOfAssets? statement,
    int maxAssets = 6,
  }) {
    final stmt = statement ?? computeStatementOfAssets(client);
    final topSecs = stmt.positions
        .map((p) => p.security)
        .where((s) => s.prices.length >= 10)
        .take(maxAssets)
        .toList();
    final n = topSecs.length;
    if (n == 0) return (securities: const [], matrix: const []);

    final now = DateTime.now();
    final sampleDates = List<DateTime>.generate(
      52,
      (i) => _dayOnly(now.subtract(Duration(days: (51 - i) * 7))),
    );

    final returnsByAsset = <List<double>>[];
    for (final sec in topSecs) {
      final rets = <double>[];
      for (int i = 1; i < sampleDates.length; i++) {
        final p0 = sec.getPriceOn(sampleDates[i - 1]);
        final p1 = sec.getPriceOn(sampleDates[i]);
        rets.add(p0 > 1e-6 ? (p1 / p0 - 1.0) : 0.0);
      }
      returnsByAsset.add(rets);
    }

    double pearson(List<double> x, List<double> y) {
      final m = x.length;
      if (m < 2) return 0.0;
      final mx = x.reduce((a, b) => a + b) / m;
      final my = y.reduce((a, b) => a + b) / m;
      double num = 0, dx = 0, dy = 0;
      for (int i = 0; i < m; i++) {
        final a = x[i] - mx;
        final b = y[i] - my;
        num += a * b;
        dx += a * a;
        dy += b * b;
      }
      final denom = sqrt(dx * dy);
      return denom > 1e-9 ? (num / denom).clamp(-1.0, 1.0) : 0.0;
    }

    final matrix = List.generate(
      n,
      (i) => List.generate(
        n,
        (j) => i == j ? 1.0 : pearson(returnsByAsset[i], returnsByAsset[j]),
      ),
    );
    return (securities: topSecs, matrix: matrix);
  }

  /// Computes cumulative fees & taxes grouped by year.
  static ({Map<int, double> feesByYear, Map<int, double> taxesByYear, double totalFees, double totalTaxes})
      computeFeesAndTaxesByYear(PortfolioClient client) {
    final feesByYear = <int, double>{};
    final taxesByYear = <int, double>{};
    double totalFees = 0.0;
    double totalTaxes = 0.0;

    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        final f = client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, tx.date);
        final t = client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, tx.date);
        if (f > 0) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) + f;
          totalFees += f;
        }
        if (t > 0) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) + t;
          totalTaxes += t;
        }
      }
    }

    for (final a in client.accounts) {
      for (final tx in a.transactions) {
        final amt = client.convertCurrency(tx.amount, tx.currencyCode, client.baseCurrency, tx.date);
        final uFee = client.convertCurrency(tx.fees, tx.currencyCode, client.baseCurrency, tx.date);
        final uTax = client.convertCurrency(tx.taxes, tx.currencyCode, client.baseCurrency, tx.date);
        if (uFee > 0) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) + uFee;
          totalFees += uFee;
        }
        if (uTax > 0) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) + uTax;
          totalTaxes += uTax;
        }
        if (tx.type == AccountTransactionType.fees) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) + amt;
          totalFees += amt;
        } else if (tx.type == AccountTransactionType.feesRefund) {
          feesByYear[tx.date.year] = (feesByYear[tx.date.year] ?? 0.0) - amt;
          totalFees -= amt;
        } else if (tx.type == AccountTransactionType.taxes) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) + amt;
          totalTaxes += amt;
        } else if (tx.type == AccountTransactionType.taxRefund) {
          taxesByYear[tx.date.year] = (taxesByYear[tx.date.year] ?? 0.0) - amt;
          totalTaxes -= amt;
        }
      }
    }

    return (
      feesByYear: feesByYear,
      taxesByYear: taxesByYear,
      totalFees: totalFees,
      totalTaxes: totalTaxes,
    );
  }

  static (double, DateTime) _previousCloseBefore(Security sec, DateTime asOfDate) {
    final target = _dayOnly(asOfDate);
    DateTime? latestDate;
    double latestPrice = sec.getPriceOn(target);

    // Find the date of the latest quote <= target
    for (int i = sec.prices.length - 1; i >= 0; i--) {
      final d = _dayOnly(sec.prices[i].date);
      if (!d.isAfter(target)) {
        latestDate = d;
        break;
      }
    }
    if (sec.latest != null) {
      final ld = _dayOnly(sec.latest!.date);
      if (!ld.isAfter(target) && (latestDate == null || ld.isAfter(latestDate))) {
        latestDate = ld;
      }
    }

    if (latestDate == null) return (latestPrice, target);

    // Find the most recent historical price strictly before latestDate
    for (int i = sec.prices.length - 1; i >= 0; i--) {
      final d = _dayOnly(sec.prices[i].date);
      if (d.isBefore(latestDate)) {
        return (sec.prices[i].value, d);
      }
    }
    return (latestPrice, latestDate);
  }

  static DateTime _dayOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);
  static int _dayKey(DateTime dt) => dt.year * 10000 + dt.month * 100 + dt.day;

  /// Converts a transaction amount to [client.baseCurrency], honoring broker-embedded
  /// `GROSS_VALUE` forex units when present.
  ///
  /// Note on Portfolio Performance `exchangeRate` direction:
  /// In PP, `exchangeRate = txCurrency / forexCurrency` (so `forexAmount = amount / exchangeRate`).
  static double _txAmountInBase(
    PortfolioClient client,
    double amount,
    String currencyCode,
    DateTime date,
    List<TransactionUnit> units, {
    void Function(String currency)? onFallbackCurrency,
  }) {
    final base = client.baseCurrency.toUpperCase();
    final txCurr = currencyCode.toUpperCase();
    if (txCurr.isEmpty || txCurr == base) return amount;

    for (final u in units) {
      if (u.type != TransactionUnitType.grossValue) continue;
      if (u.forexCurrencyCode != null && u.forexCurrencyCode!.toUpperCase() == base) {
        if (u.forexAmount != null && u.forexAmount! > 1e-9 && u.amount > 1e-9) {
          return amount * (u.forexAmount! / u.amount);
        }
        if (u.exchangeRate != null && u.exchangeRate! > 1e-9) {
          return amount / u.exchangeRate!;
        }
      }
    }

    final info = client.getExchangeRateInfo(txCurr, base, date);
    if (info.isFallback) onFallbackCurrency?.call(txCurr);
    return amount * info.rate;
  }

  /// Clones [acc] for a scoped envelope view, converting any `transferIn`/`transferOut`
  /// whose counterparty account lies outside [includedAccUuids] into `deposit`/`removal`
  /// so TTWROR treats cross-envelope cash transfers as external flows (no false spikes!).
  static Account _scopeAccount(Account acc, Set<String> includedAccUuids) {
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
    final includedAccounts = [
      for (final acc in rawAccounts) _scopeAccount(acc, includedAccUuids),
    ];

    // Clone portfolio transactions:
    // 1. Convert Buy/Sell whose cash account is excluded into DeliveryInbound/Outbound
    // 2. Convert TransferIn/TransferOut into DeliveryInbound/Outbound so FIFO holdings
    //    and performance calculations agree 100% on single-portfolio envelopes!
    final scopedTxs = port.transactions.map((tx) {
      final linkedAcc = tx.crossEntry?.accountUuid;
      final accountIncluded = linkedAcc != null && includedAccUuids.contains(linkedAcc);
      if ((!accountIncluded && tx.type == PortfolioTransactionType.buy) ||
          tx.type == PortfolioTransactionType.transferIn) {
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
      if ((!accountIncluded && tx.type == PortfolioTransactionType.sell) ||
          tx.type == PortfolioTransactionType.transferOut) {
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
      referenceAccountUuid: includedAccounts.isNotEmpty ? includedAccounts.first.uuid : null,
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
    );
  }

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
      final postVal = n.actualValueBase + buyAmt;
      items.add(
        CashFlowRebalanceItem(
          classification: n.classification,
          currentValueBase: n.actualValueBase,
          buyAmountBase: buyAmt,
          currentWeightRatio: currentTotal > 1e-6 ? n.actualValueBase / currentTotal : 0.0,
          postWeightRatio: postTotal > 1e-6 ? postVal / postTotal : 0.0,
          targetWeightRatio: normWeights[i],
        ),
      );
    }

    return CashFlowRebalancePlan(cashToInvest: cashToInvest, items: items);
  }

  /// Estimates average monthly net savings (deposits + inbound deliveries) over the
  /// trailing 12 months (or since first activity if shorter).
  static double estimateAverageMonthlySavings(PortfolioClient client, {DateTime? asOfDate}) {
    final end = _dayOnly(asOfDate ?? DateTime.now());
    final first = getFirstActivityDate(client, end);
    final oneYearAgo = DateTime(end.year - 1, end.month, end.day);
    final windowStart = first.isAfter(oneYearAgo) ? first : oneYearAgo;

    double netFlows = 0.0;
    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        final d = _dayOnly(tx.date);
        if (d.isBefore(windowStart) || d.isAfter(end)) continue;
        final baseAmt = client.convertCurrency(tx.amount, tx.currencyCode, client.baseCurrency, d);
        if (tx.type == AccountTransactionType.deposit) {
          netFlows += baseAmt;
        } else if (tx.type == AccountTransactionType.removal) {
          netFlows -= baseAmt;
        }
      }
    }
    for (final port in client.portfolios) {
      for (final tx in port.transactions) {
        final d = _dayOnly(tx.date);
        if (d.isBefore(windowStart) || d.isAfter(end)) continue;
        final baseAmt = client.convertCurrency(tx.amount, tx.currencyCode, client.baseCurrency, d);
        if (tx.type == PortfolioTransactionType.deliveryInbound) {
          netFlows += baseAmt;
        } else if (tx.type == PortfolioTransactionType.deliveryOutbound) {
          netFlows -= baseAmt;
        }
      }
    }
    final months = max(1.0, end.difference(windowStart).inDays / 30.4375);
    return max(0.0, netFlows / months);
  }

  /// Computes a 3-scenario (pessimistic / median / optimistic) compound interest & FIRE projection.
  static FireProjectionReport computeFireProjection({
    required double currentWealth,
    required double monthlyContribution,
    required double expectedAnnualReturn,
    required int horizonYears,
    required double targetMonthlyPassiveIncome,
    double safeWithdrawalRate = 0.04,
  }) {
    final years = horizonYears.clamp(1, 50);
    final rMed = expectedAnnualReturn.clamp(-0.10, 0.30);
    final rPess = (rMed - 0.02).clamp(0.0, 0.28);
    final rOpt = (rMed + 0.02).clamp(0.01, 0.35);
    final fireTarget = safeWithdrawalRate > 1e-6
        ? (targetMonthlyPassiveIncome * 12.0) / safeWithdrawalRate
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
        wPess = wPess * (1.0 + mRatePess) + monthlyContribution;
        wMed = wMed * (1.0 + mRateMed) + monthlyContribution;
        wOpt = wOpt * (1.0 + mRateOpt) + monthlyContribution;
        invested += monthlyContribution;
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
      finalMedianMonthlyPassive: (wMed * safeWithdrawalRate) / 12.0,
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
    final now = _dayOnly(asOfDate ?? DateTime.now());
    final ttmStart = DateTime(now.year - 1, now.month, now.day);
    final stmt = statement ?? computeStatementOfAssets(client, asOfDate: now);

    final currentSharesBySec = {for (final p in stmt.positions) p.security.uuid: p.shares};
    final costBasisBySec = {for (final p in stmt.positions) p.security.uuid: p.fifoCostBasisBase};

    // Pre-build cumulative share timelines per security in O(T log T) so each
    // historical shares lookup is O(log T) instead of O(T) per dividend!
    final rawDeltasBySec = <String, List<(int dayKey, double delta)>>{};
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        rawDeltasBySec
            .putIfAbsent(tx.securityUuid, () => [])
            .add((_dayKey(tx.date), tx.type.isPurchaseOrInbound ? tx.shares : -tx.shares));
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
      final target = _dayKey(date);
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

    // Aggregate projected amounts by calendar month (1..12) and TTM by security
    final projectedByMonthOfYear = <int, double>{for (int m = 1; m <= 12; m++) m: 0.0};
    final ttmBySec = <String, double>{};

    for (final acc in client.accounts) {
      for (final tx in acc.transactions) {
        final d = _dayOnly(tx.date);
        if (d.isBefore(ttmStart) || d.isAfter(now)) continue;
        if (tx.type != AccountTransactionType.dividends &&
            tx.type != AccountTransactionType.interest) {
          continue;
        }
        final baseAmt = client.convertCurrency(tx.amount, tx.currencyCode, client.baseCurrency, d);
        double projectedAmt = baseAmt;

        if (tx.securityUuid != null) {
          ttmBySec[tx.securityUuid!] = (ttmBySec[tx.securityUuid!] ?? 0.0) + baseAmt;
          final curShares = currentSharesBySec[tx.securityUuid!] ?? 0.0;
          if (curShares <= 1e-8) {
            projectedAmt = 0.0; // Position fully sold -> don't project future dividend
          } else {
            final pastShares = sharesOnDate(tx.securityUuid!, d);
            if (pastShares > 1e-8) {
              final scale = (curShares / pastShares).clamp(0.1, 10.0);
              projectedAmt = baseAmt * scale;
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
    ttmBySec.forEach((secUuid, ttmVal) {
      final cost = costBasisBySec[secUuid] ?? 0.0;
      if (cost > 1e-6) {
        yocBySec[secUuid] = ttmVal / cost;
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

class CashFlowRebalanceItem {
  final Classification classification;
  final double currentValueBase;
  final double buyAmountBase;
  final double currentWeightRatio;
  final double postWeightRatio;
  final double targetWeightRatio;

  CashFlowRebalanceItem({
    required this.classification,
    required this.currentValueBase,
    required this.buyAmountBase,
    required this.currentWeightRatio,
    required this.postWeightRatio,
    required this.targetWeightRatio,
  });
}

class CashFlowRebalancePlan {
  final double cashToInvest;
  final List<CashFlowRebalanceItem> items;

  CashFlowRebalancePlan({
    required this.cashToInvest,
    required this.items,
  });
}

class FireProjectionPoint {
  final int year;
  final double investedCapital;
  final double pessimisticWealth;
  final double medianWealth;
  final double optimisticWealth;

  FireProjectionPoint({
    required this.year,
    required this.investedCapital,
    required this.pessimisticWealth,
    required this.medianWealth,
    required this.optimisticWealth,
  });
}

class FireProjectionReport {
  final double fireTargetCapital;
  final double pessimisticRate;
  final double medianRate;
  final double optimisticRate;
  final int? fireYearPessimistic;
  final int? fireYearMedian;
  final int? fireYearOptimistic;
  final double finalMedianMonthlyPassive;
  final List<FireProjectionPoint> points;

  FireProjectionReport({
    required this.fireTargetCapital,
    required this.pessimisticRate,
    required this.medianRate,
    required this.optimisticRate,
    this.fireYearPessimistic,
    this.fireYearMedian,
    this.fireYearOptimistic,
    required this.finalMedianMonthlyPassive,
    required this.points,
  });
}

class ProjectedDividendMonth {
  final int year;
  final int month;
  final double amountBase;

  ProjectedDividendMonth({
    required this.year,
    required this.month,
    required this.amountBase,
  });
}

class DividendForecastReport {
  final List<ProjectedDividendMonth> months;
  final double totalNext12Months;
  final double averageMonthlyNext12;
  final Map<String, double> yieldOnCostBySecurityUuid;

  DividendForecastReport({
    required this.months,
    required this.totalNext12Months,
    required this.averageMonthlyNext12,
    required this.yieldOnCostBySecurityUuid,
  });
}
