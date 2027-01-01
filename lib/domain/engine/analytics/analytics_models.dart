part of '../portfolio_analytics.dart';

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
  final double standaloneChargesBase;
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
    this.standaloneChargesBase = 0.0,
    required this.weightInPortfolio,
    this.firstTransactionDate,
  });

  double get averageCostBase => shares.abs() > 1e-9 ? (fifoCostBasisBase / shares).abs() : 0.0;
  double get unrealizedGainBase => marketValueBase - fifoCostBasisBase;
  double get unrealizedGainRatio =>
      fifoCostBasisBase.abs() > 1e-6 ? unrealizedGainBase / fifoCostBasisBase.abs() : 0.0;
  double get totalGainBase =>
      unrealizedGainBase + realizedGainBase + dividendsBase - standaloneChargesBase;

  /// Uses total historical capital invested (never smaller than remaining FIFO cost)
  /// so partial sales do not artificially inflate the total gain percentage.
  double get totalGainRatio {
    final denom = max(fifoCostBasisBase.abs(), totalInvestedBase.abs());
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
    final prevSecurities = positions.isNotEmpty
        ? positions.fold(0.0, (sum, p) => sum + (p.marketValueBase - p.dailyChangeBase).abs())
        : (totalSecuritiesBase - totalDailyChangeBase).abs();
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
  final double cumulativeIrr;

  DailyValuationPoint({
    required this.date,
    required this.totalWealth,
    required this.securitiesValue,
    required this.cashValue,
    required this.investedCapital,
    required this.externalFlow,
    required this.cumulativeTtwror,
    this.cumulativeIrr = 0.0,
  });

  DailyValuationPoint copyWith({double? cumulativeIrr}) => DailyValuationPoint(
        date: date,
        totalWealth: totalWealth,
        securitiesValue: securitiesValue,
        cashValue: cashValue,
        investedCapital: investedCapital,
        externalFlow: externalFlow,
        cumulativeTtwror: cumulativeTtwror,
        cumulativeIrr: cumulativeIrr ?? this.cumulativeIrr,
      );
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
