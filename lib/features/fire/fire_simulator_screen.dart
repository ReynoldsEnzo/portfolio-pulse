import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../state/portfolio_providers.dart';

class FireSimulatorScreen extends ConsumerStatefulWidget {
  const FireSimulatorScreen({super.key});

  @override
  ConsumerState<FireSimulatorScreen> createState() => _FireSimulatorScreenState();
}

class _FireSimulatorScreenState extends ConsumerState<FireSimulatorScreen> {
  Object? _initializedScopeKey;
  double _initialCapital = 10000;
  double _monthlySavings = 400;
  double _expectedReturnPct = 7.0;
  double _inflationPct = 2.5;
  double _withdrawalTaxPct = 15.0;
  int _horizonYears = 20;
  double _targetMonthlyIncome = 2000;
  double _estimatedMonthlySavings = 400;

  static double _roundUpNice(double value, double minVal) {
    final v = max(value, minVal);
    if (v <= 0) return minVal;
    final mag = pow(10, (log(v) / ln10).floor()).toDouble();
    final step = mag / 2.0;
    return (v / step).ceil() * step;
  }

  @override
  Widget build(BuildContext context) {
    final pState = ref.watch(portfolioProvider);
    final isComputing = ref.watch(isComputingAnalyticsProvider);
    final client = ref.watch(filteredClientProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final perf = ref.watch(performanceReportProvider);
    final discreet = ref.watch(appSettingsProvider).discreetMode;
    final l10n = context.l10n;

    if (client == null || stmt == null) {
      if (pState.isLoading || (pState.client != null && isComputing)) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      return Scaffold(
        appBar: AppBar(title: Text(l10n.fireSimulatorTitle)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              pState.errorMessage ?? l10n.noData,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final scopeKey = (
      pState.activeEntry?.id,
      pState.selectedPortfolioUuid,
      pState.selectedAccountUuid,
      stmt.baseCurrency,
    );
    if (_initializedScopeKey != scopeKey) {
      _initializedScopeKey = scopeKey;
      final wealth = max(0.0, stmt.totalWealthBase);
      _initialCapital = wealth;
      final estMonthly = PortfolioAnalyticsEngine.estimateAverageMonthlySavings(client);
      _estimatedMonthlySavings = estMonthly;
      _monthlySavings = estMonthly > 10 ? (estMonthly / 10).round() * 10.0 : 300.0;
      _expectedReturnPct =
          (perf != null && perf.ttwrorAnnualized > 0.01 && perf.ttwrorAnnualized < 0.18)
              ? (perf.ttwrorAnnualized * 100 * 2).round() / 2.0
              : 7.0;
      // Scale default monthly passive income target to wealth (works for EUR, USD, JPY, KRW...)
      final fourPctMonthly = wealth * 0.04 / 12.0;
      _targetMonthlyIncome = fourPctMonthly > 2000.0
          ? _roundUpNice(fourPctMonthly, 2000.0)
          : 2000.0;
    }

    final curr = stmt.baseCurrency;
    final theme = Theme.of(context);
    final initialCapMax = _roundUpNice(max(_initialCapital, stmt.totalWealthBase) * 2.0, 100000.0);
    final initialCapStep = max(100.0, initialCapMax / 1000.0);
    final monthlyMax = _roundUpNice(max(_monthlySavings, _estimatedMonthlySavings) * 3.0, 5000.0);
    final monthlyStep = max(50.0, monthlyMax / 100.0);
    final targetIncomeMax = _roundUpNice(
      max(max(_targetMonthlyIncome * 2.0, stmt.totalWealthBase * 0.015), 10000.0),
      10000.0,
    );
    final targetIncomeMin = min(500.0, targetIncomeMax / 20.0);
    final targetIncomeStep = max(100.0, (targetIncomeMax - targetIncomeMin) / 100.0);
    final report = PortfolioAnalyticsEngine.computeFireProjection(
      currentWealth: _initialCapital,
      monthlyContribution: _monthlySavings,
      expectedAnnualReturn: _expectedReturnPct / 100.0,
      horizonYears: _horizonYears,
      targetMonthlyPassiveIncome: _targetMonthlyIncome,
      annualInflationRate: _inflationPct / 100.0,
      withdrawalTaxRate: _withdrawalTaxPct / 100.0,
    );

    final finalPt = report.points.last;
    final totalGainMed = finalPt.medianWealth - finalPt.investedCapital;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.fireSimulatorTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
        children: [
          // KPI Summary
          Row(
            children: [
              Expanded(
                child: KpiMetricTile(
                  label: l10n.fireProjectionInYears(_horizonYears),
                  value: AppFormatters.compactCurrency(
                    finalPt.medianWealth,
                    currencyCode: curr,
                    discreet: discreet,
                  ),
                  valueColor: AppColors.gain,
                  subtitle: l10n.fireCompoundInterestGain(
                    AppFormatters.compactCurrency(totalGainMed, currencyCode: curr, discreet: discreet),
                  ),
                  icon: Icons.auto_graph_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: l10n.firePassiveIncomeLabel,
                  value: l10n.firePerMonthShort(
                    AppFormatters.currency(report.finalMedianMonthlyPassive, currencyCode: curr, discreet: discreet),
                  ),
                  valueColor: AppColors.primaryLight,
                  subtitle: report.fireYearMedian != null
                      ? l10n.fireReachedInYear(report.fireYearMedian!)
                      : l10n.fireTargetCapitalSubtitle(
                          AppFormatters.compactCurrency(report.fireTargetCapital, currencyCode: curr, discreet: discreet),
                        ),
                  icon: Icons.local_fire_department_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 3-Scenario Chart Card
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.fireTrajectoriesTitle, style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _LegendDot(
                      color: AppColors.gain,
                      label: l10n.fireLegendOptimistic((report.optimisticRate * 100).toStringAsFixed(1)),
                    ),
                    _LegendDot(
                      color: AppColors.primaryLight,
                      label: l10n.fireLegendMedian((report.medianRate * 100).toStringAsFixed(1)),
                    ),
                    _LegendDot(
                      color: AppColors.warning,
                      label: l10n.fireLegendConservative((report.pessimisticRate * 100).toStringAsFixed(1)),
                    ),
                    _LegendDot(color: Colors.grey, label: l10n.fireLegendInvested),
                  ],
                ),
                const SizedBox(height: 16),
                _FireChart(
                  report: report,
                  baseCurrency: curr,
                  discreet: discreet,
                ),
                const SizedBox(height: 12),
                // Scenario comparison strip
                Row(
                  children: [
                    Expanded(
                      child: _ScenarioPill(
                        label: l10n.fireScenarioConservative,
                        value: AppFormatters.compactCurrency(
                          finalPt.pessimisticWealth,
                          currencyCode: curr,
                          discreet: discreet,
                        ),
                        fireYear: report.fireYearPessimistic,
                        color: AppColors.warning,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ScenarioPill(
                        label: l10n.fireScenarioMedian,
                        value: AppFormatters.compactCurrency(
                          finalPt.medianWealth,
                          currencyCode: curr,
                          discreet: discreet,
                        ),
                        fireYear: report.fireYearMedian,
                        color: AppColors.primaryLight,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ScenarioPill(
                        label: l10n.fireScenarioOptimistic,
                        value: AppFormatters.compactCurrency(
                          finalPt.optimisticWealth,
                          currencyCode: curr,
                          discreet: discreet,
                        ),
                        fireYear: report.fireYearOptimistic,
                        color: AppColors.gain,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Interactive Sliders
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.fireParametersTitle, style: theme.textTheme.titleMedium),
                const SizedBox(height: 10),
                _SliderRow(
                  label: l10n.fireInitialCapitalLabel,
                  valueLabel: AppFormatters.currency(
                    _initialCapital,
                    currencyCode: curr,
                    discreet: discreet,
                  ),
                  value: _initialCapital.clamp(0.0, initialCapMax),
                  min: 0,
                  max: initialCapMax,
                  divisions: 100,
                  onChanged: (v) => setState(
                    () => _initialCapital = (v / initialCapStep).round() * initialCapStep,
                  ),
                ),
                _SliderRow(
                  label: l10n.fireMonthlySavingsLabel,
                  valueLabel: l10n.fireAmountPerMonth(
                    AppFormatters.currency(_monthlySavings, currencyCode: curr, discreet: discreet),
                  ),
                  value: _monthlySavings.clamp(0.0, monthlyMax),
                  min: 0,
                  max: monthlyMax,
                  divisions: 100,
                  onChanged: (v) => setState(
                    () => _monthlySavings = (v / monthlyStep).round() * monthlyStep,
                  ),
                ),
                _SliderRow(
                  label: l10n.fireExpectedReturnLabel,
                  valueLabel: l10n.firePercentPerYear(_expectedReturnPct.toStringAsFixed(1)),
                  value: _expectedReturnPct.clamp(1.0, 15.0),
                  min: 1.0,
                  max: 15.0,
                  divisions: 28,
                  onChanged: (v) => setState(() => _expectedReturnPct = (v * 2).round() / 2.0),
                ),
                _SliderRow(
                  label: l10n.fireInflationLabel,
                  valueLabel: l10n.firePercentPerYear(_inflationPct.toStringAsFixed(1)),
                  value: _inflationPct.clamp(0.0, 8.0),
                  min: 0.0,
                  max: 8.0,
                  divisions: 16,
                  onChanged: (v) => setState(() => _inflationPct = (v * 2).round() / 2.0),
                ),
                _SliderRow(
                  label: l10n.fireWithdrawalTaxLabel,
                  valueLabel: '${_withdrawalTaxPct.toStringAsFixed(0)} %',
                  value: _withdrawalTaxPct.clamp(0.0, 45.0),
                  min: 0.0,
                  max: 45.0,
                  divisions: 45,
                  onChanged: (v) => setState(() => _withdrawalTaxPct = v.roundToDouble()),
                ),
                _SliderRow(
                  label: l10n.fireHorizonLabel,
                  valueLabel: l10n.fireYearsValue(_horizonYears),
                  value: _horizonYears.toDouble(),
                  min: 5,
                  max: 40,
                  divisions: 35,
                  onChanged: (v) => setState(() => _horizonYears = v.round()),
                ),
                _SliderRow(
                  label: l10n.fireTargetMonthlyIncomeLabel,
                  valueLabel: l10n.fireAmountPerMonth(
                    AppFormatters.currency(_targetMonthlyIncome, currencyCode: curr, discreet: discreet),
                  ),
                  value: _targetMonthlyIncome.clamp(targetIncomeMin, targetIncomeMax),
                  min: targetIncomeMin,
                  max: targetIncomeMax,
                  divisions: 100,
                  onChanged: (v) => setState(
                    () => _targetMonthlyIncome = (v / targetIncomeStep).round() * targetIncomeStep,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FireChart extends StatelessWidget {
  final FireProjectionReport report;
  final String baseCurrency;
  final bool discreet;

  const _FireChart({
    required this.report,
    required this.baseCurrency,
    required this.discreet,
  });

  @override
  Widget build(BuildContext context) {
    final pts = report.points;
    if (pts.length < 2) return const SizedBox(height: 180);
    final theme = Theme.of(context);
    final l10n = context.l10n;

    final maxY = max(
      pts.last.optimisticWealth,
      report.fireTargetCapital > 0 && report.fireTargetCapital < pts.last.optimisticWealth * 1.4
          ? report.fireTargetCapital
          : 0.0,
    );

    return SizedBox(
      height: 220,
      child: LineChart(
        LineChartData(
          minY: 0,
          maxY: max(1000.0, maxY * 1.1),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) => FlLine(
              color: theme.colorScheme.outline.withValues(alpha: 0.3),
              strokeWidth: 1,
            ),
          ),
          borderData: FlBorderData(show: false),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => theme.colorScheme.surface,
              tooltipBorder: BorderSide(color: theme.colorScheme.outline),
              tooltipRoundedRadius: 12,
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItems: (touchedSpots) {
                return [
                  for (int i = 0; i < touchedSpots.length; i++)
                    () {
                      final spot = touchedSpots[i];
                      final idx = spot.x.round().clamp(0, pts.length - 1);
                      final (label, color) = switch (spot.barIndex) {
                        0 => (l10n.fireScenarioOptimistic, AppColors.gain),
                        1 => (l10n.fireScenarioMedian, AppColors.primaryLight),
                        2 => (l10n.fireScenarioConservative, AppColors.warning),
                        _ => (l10n.fireLegendInvested, Colors.grey),
                      };
                      final valStr = AppFormatters.compactCurrency(
                        spot.y,
                        currencyCode: baseCurrency,
                        discreet: discreet,
                      );
                      final prefix = i == 0 ? '${pts[idx].year}\n' : '';
                      return LineTooltipItem(
                        '$prefix$label: $valStr',
                        TextStyle(
                          color: color,
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                        ),
                      );
                    }(),
                ];
              },
            ),
          ),
          extraLinesData: ExtraLinesData(
            horizontalLines: [
              if (report.fireTargetCapital > 0 && report.fireTargetCapital <= maxY * 1.08)
                HorizontalLine(
                  y: report.fireTargetCapital,
                  color: const Color(0xFFEC4899),
                  strokeWidth: 1.4,
                  dashArray: [6, 4],
                  label: HorizontalLineLabel(
                    show: true,
                    alignment: Alignment.topRight,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFEC4899),
                    ),
                    labelResolver: (_) => l10n.fireTargetLineLabel,
                  ),
                ),
            ],
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 56,
                getTitlesWidget: (v, meta) {
                  if (v == meta.max) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text(
                      AppFormatters.compactCurrency(v, currencyCode: baseCurrency, discreet: discreet),
                      style: TextStyle(fontSize: 10, color: theme.textTheme.bodySmall?.color),
                    ),
                  );
                },
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 22,
                interval: max(1, (pts.length / 4).ceilToDouble()),
                getTitlesWidget: (v, _) {
                  final i = v.round().clamp(0, pts.length - 1);
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${pts[i].year}',
                      style: TextStyle(fontSize: 10, color: theme.textTheme.bodySmall?.color),
                    ),
                  );
                },
              ),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [for (int i = 0; i < pts.length; i++) FlSpot(i.toDouble(), pts[i].optimisticWealth)],
              isCurved: true,
              color: AppColors.gain,
              barWidth: 2,
              dotData: const FlDotData(show: false),
            ),
            LineChartBarData(
              spots: [for (int i = 0; i < pts.length; i++) FlSpot(i.toDouble(), pts[i].medianWealth)],
              isCurved: true,
              color: AppColors.primaryLight,
              barWidth: 2.8,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    AppColors.primaryLight.withValues(alpha: 0.22),
                    AppColors.primaryLight.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
            LineChartBarData(
              spots: [for (int i = 0; i < pts.length; i++) FlSpot(i.toDouble(), pts[i].pessimisticWealth)],
              isCurved: true,
              color: AppColors.warning,
              barWidth: 1.8,
              dotData: const FlDotData(show: false),
            ),
            LineChartBarData(
              spots: [for (int i = 0; i < pts.length; i++) FlSpot(i.toDouble(), pts[i].investedCapital)],
              isCurved: false,
              color: Colors.grey,
              barWidth: 1.5,
              dashArray: [5, 4],
              dotData: const FlDotData(show: false),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11)),
      ],
    );
  }
}

class _ScenarioPill extends StatelessWidget {
  final String label;
  final String value;
  final int? fireYear;
  final Color color;

  const _ScenarioPill({
    required this.label,
    required this.value,
    required this.fireYear,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color)),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
          ),
          Text(
            fireYear != null ? l10n.fireYearPill(fireYear!) : l10n.fireBeyondHorizon,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10),
          ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
            Text(
              valueLabel,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
