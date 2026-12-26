import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../state/portfolio_providers.dart';

class PerformanceScreen extends ConsumerStatefulWidget {
  const PerformanceScreen({super.key});

  @override
  ConsumerState<PerformanceScreen> createState() => _PerformanceScreenState();
}

class _PerformanceScreenState extends ConsumerState<PerformanceScreen> {
  PortfolioChartMode _chartMode = PortfolioChartMode.ttwror;
  String _selectedBenchmark = 'none'; // 'none', 'livret_a', 'inflation', or 'sec:<uuid>'

  @override
  Widget build(BuildContext context) {
    final pState = ref.watch(portfolioProvider);
    final isComputing = ref.watch(isComputingAnalyticsProvider);
    final settings = ref.watch(appSettingsProvider);
    final perf = ref.watch(performanceReportProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final client = pState.client;
    final l10n = context.l10n;

    if (perf == null || stmt == null || client == null) {
      if (pState.isLoading || (client != null && isComputing)) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      return Scaffold(
        appBar: AppBar(title: Text(l10n.navPerformance)),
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

    final curr = stmt.baseCurrency;
    final discreet = settings.discreetMode;
    final theme = Theme.of(context);

    final benchmarkSecurities = List.of(client.securities)
      ..sort((a, b) {
        if (a.isRetired != b.isRetired) return a.isRetired ? 1 : -1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final validBenchmarks = <String>{
      'none',
      'livret_a',
      'inflation',
      for (final s in benchmarkSecurities) 'sec:${s.uuid}',
    };
    final effectiveBenchmark =
        validBenchmarks.contains(_selectedBenchmark) ? _selectedBenchmark : 'none';

    // Compute optional benchmark overlay series
    List<double>? benchReturns;
    String? benchLabel;
    if (_chartMode == PortfolioChartMode.ttwror &&
        effectiveBenchmark != 'none' &&
        perf.series.isNotEmpty) {
      final dates = perf.series.map((e) => e.date).toList();
      if (effectiveBenchmark == 'livret_a') {
        benchLabel = l10n.perfBenchmarkLivretAShort;
        benchReturns = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
          dates: dates,
          constantAnnualRate: 0.03,
        );
      } else if (effectiveBenchmark == 'inflation') {
        benchLabel = l10n.perfBenchmarkInflationShort;
        benchReturns = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
          dates: dates,
          constantAnnualRate: 0.02,
        );
      } else if (effectiveBenchmark.startsWith('sec:')) {
        final sec = client.findSecurityByUuid(effectiveBenchmark.substring(4));
        if (sec != null) {
          benchLabel = sec.tickerSymbol ?? sec.name;
          benchReturns = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
            dates: dates,
            security: sec,
            client: client,
          );
        }
      }
    }
    final alpha = benchReturns != null && benchReturns.isNotEmpty
        ? perf.ttwror - benchReturns.last
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navPerformance),
        actions: [
          IconButton(
            tooltip: l10n.perfRiskTooltip,
            icon: const Icon(Icons.analytics_outlined),
            onPressed: () => context.push('/risk'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          PeriodSelectorBar(
            selected: pState.period,
            customStartDate: pState.customStartDate,
            onPickCustomDate: () async {
              final now = DateTime.now();
              final initial = pState.customStartDate ?? perf.startDate;
              final clampedInitial = initial.isAfter(now) ? now : initial;
              final defaultFirst = DateTime(1900);
              final firstDate =
                  clampedInitial.isBefore(defaultFirst) ? clampedInitial : defaultFirst;
              final picked = await showDatePicker(
                context: context,
                helpText: l10n.perfCustomStartDateHelp,
                initialDate: clampedInitial,
                firstDate: firstDate,
                lastDate: now,
              );
              if (picked != null && mounted) {
                ref.read(portfolioProvider.notifier).setCustomStartDate(picked);
              }
            },
            onChanged: (p) => ref.read(portfolioProvider.notifier).setPeriod(p),
          ),
          const SizedBox(height: 14),

          // Primary KPI Row: TTWROR + IRR
          Row(
            children: [
              Expanded(
                child: KpiMetricTile(
                  label: l10n.ttwror,
                  value: AppFormatters.percent(perf.ttwror),
                  valueColor: perf.ttwror >= 0 ? AppColors.gain : AppColors.loss,
                  subtitle: '${l10n.ttwrorAnnualized} : ${AppFormatters.percent(perf.ttwrorAnnualized)}',
                  icon: Icons.show_chart_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: l10n.irr,
                  value: AppFormatters.percent(perf.irr),
                  valueColor: perf.irr >= 0 ? AppColors.gain : AppColors.loss,
                  subtitle: l10n.perfIrrSubtitle,
                  icon: Icons.timeline_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: KpiMetricTile(
                  label: l10n.perfVolatilityAnn,
                  value: AppFormatters.percent(perf.volatilityAnnualized, signed: false),
                  subtitle: l10n.perfVolatilitySubtitle,
                  icon: Icons.waves_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: l10n.maxDrawdown,
                  value: AppFormatters.percent(perf.maxDrawdown),
                  valueColor: AppColors.loss,
                  subtitle: l10n.perfMaxDrawdownSubtitle,
                  icon: Icons.south_east_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Comparative Chart Card (TTWROR % vs IRR % vs Wealth/Invested)
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  switch (_chartMode) {
                    PortfolioChartMode.ttwror => l10n.perfCumulativeChartTitle,
                    PortfolioChartMode.irr => l10n.perfIrrChartTitle,
                    PortfolioChartMode.value => l10n.perfWealthVsInvestedTitle,
                  },
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<PortfolioChartMode>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: [
                      ButtonSegment(
                        value: PortfolioChartMode.ttwror,
                        label: Text(l10n.dashChartModeTtwror),
                      ),
                      ButtonSegment(
                        value: PortfolioChartMode.irr,
                        label: Text(l10n.dashChartModeIrr),
                      ),
                      ButtonSegment(
                        value: PortfolioChartMode.value,
                        label: Text(l10n.dashChartModeValue(AppFormatters.currencySymbol(curr))),
                      ),
                    ],
                    selected: {_chartMode},
                    onSelectionChanged: (v) => setState(() => _chartMode = v.first),
                  ),
                ),
                const SizedBox(height: 16),
                if (_chartMode == PortfolioChartMode.ttwror) ...[
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('bench_${pState.activeEntry?.id ?? ''}_$effectiveBenchmark'),
                          initialValue: effectiveBenchmark,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: l10n.perfBenchmarkLabel,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                          items: [
                            DropdownMenuItem(value: 'none', child: Text(l10n.perfBenchmarkNone)),
                            DropdownMenuItem(value: 'livret_a', child: Text(l10n.perfBenchmarkLivretA)),
                            DropdownMenuItem(value: 'inflation', child: Text(l10n.perfBenchmarkInflation)),
                            ...benchmarkSecurities.map(
                              (s) => DropdownMenuItem(
                                value: 'sec:${s.uuid}',
                                child: Text(
                                  s.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _selectedBenchmark = v);
                          },
                        ),
                      ),
                      if (alpha != null) ...[
                        const SizedBox(width: 8),
                        GainPill(
                          ratio: alpha,
                          overrideText: 'α ${AppFormatters.percent(alpha)}',
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 14),
                ],
                InteractivePortfolioChart(
                  series: perf.series,
                  baseCurrency: curr,
                  discreet: discreet,
                  chartMode: _chartMode,
                  showInvestedLine: _chartMode == PortfolioChartMode.value,
                  benchmarkCumulativeReturns: benchReturns,
                  benchmarkLabel: benchLabel,
                  height: 230,
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Monthly Returns Heatmap Card
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.grid_view_rounded, size: 18, color: AppColors.primaryLight),
                    const SizedBox(width: 8),
                    Text(l10n.monthlyHeatmap, style: theme.textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 14),
                MonthlyReturnsHeatmap(
                  heatmap: perf.monthlyHeatmap,
                  yearlyReturns: perf.yearlyReturns,
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Portfolio Performance Calculation Breakdown Table (mirrors PC "Calcul" widget)
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.perfCalculationTitle, style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                _CalcLine(
                  label: l10n.perfStartWealth(AppFormatters.dateShort(perf.startDate)),
                  value: AppFormatters.currency(perf.startWealth, currencyCode: curr, discreet: discreet),
                ),
                _CalcLine(
                  label: l10n.perfNetFlows,
                  value: AppFormatters.currency(
                    perf.netExternalFlows,
                    currencyCode: curr,
                    discreet: discreet,
                    signed: true,
                  ),
                ),
                _CalcLine(
                  label: l10n.perfDividendsReceived,
                  value: AppFormatters.currency(
                    perf.dividendsInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                    signed: true,
                  ),
                  color: AppColors.gain,
                ),
                _CalcLine(
                  label: l10n.perfInterest,
                  value: AppFormatters.currency(
                    perf.interestInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                    signed: true,
                  ),
                  color: AppColors.gain,
                ),
                _CalcLine(
                  label: l10n.commonFees,
                  value: AppFormatters.currency(
                    -perf.feesInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                  ),
                  color: AppColors.loss,
                ),
                _CalcLine(
                  label: l10n.perfTaxes,
                  value: AppFormatters.currency(
                    -perf.taxesInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                  ),
                  color: AppColors.loss,
                ),
                const Divider(height: 20),
                _CalcLine(
                  label: l10n.perfAbsoluteGain,
                  value: AppFormatters.currency(
                    perf.absoluteGain,
                    currencyCode: curr,
                    discreet: discreet,
                    signed: true,
                  ),
                  bold: true,
                  color: perf.absoluteGain >= 0 ? AppColors.gain : AppColors.loss,
                ),
                _CalcLine(
                  label: l10n.perfEndWealth(AppFormatters.dateShort(perf.endDate)),
                  value: AppFormatters.currency(perf.endWealth, currencyCode: curr, discreet: discreet),
                  bold: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CalcLine extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? color;

  const _CalcLine({
    required this.label,
    required this.value,
    this.bold = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
