import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/generated/app_localizations.dart';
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
  bool _percentageChartMode = true;
  String _selectedBenchmark = 'none'; // 'none', 'livret_a', 'inflation', or 'sec:<uuid>'

  @override
  Widget build(BuildContext context) {
    final pState = ref.watch(portfolioProvider);
    final settings = ref.watch(appSettingsProvider);
    final perf = ref.watch(performanceReportProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final client = pState.client;

    if (perf == null || stmt == null || client == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final curr = stmt.baseCurrency;
    final discreet = settings.discreetMode;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    // Compute optional benchmark overlay series
    List<double>? benchReturns;
    String? benchLabel;
    if (_percentageChartMode && _selectedBenchmark != 'none' && perf.series.isNotEmpty) {
      final dates = perf.series.map((e) => e.date).toList();
      if (_selectedBenchmark == 'livret_a') {
        benchLabel = 'Livret A (3%)';
        benchReturns = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
          dates: dates,
          constantAnnualRate: 0.03,
        );
      } else if (_selectedBenchmark == 'inflation') {
        benchLabel = 'Inflation (2%)';
        benchReturns = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
          dates: dates,
          constantAnnualRate: 0.02,
        );
      } else if (_selectedBenchmark.startsWith('sec:')) {
        final sec = client.findSecurityByUuid(_selectedBenchmark.substring(4));
        if (sec != null) {
          benchLabel = sec.tickerSymbol ?? sec.name;
          benchReturns = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
            dates: dates,
            security: sec,
          );
        }
      }
    }
    final alpha = benchReturns != null && benchReturns.isNotEmpty
        ? perf.ttwror - benchReturns.last
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n?.navPerformance ?? 'Performance'),
        actions: [
          IconButton(
            tooltip: 'Risques, Sharpe & Corrélation',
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
              final picked = await showDatePicker(
                context: context,
                helpText: 'Date de début de la période',
                initialDate: initial.isAfter(now) ? now : initial,
                firstDate: DateTime(1990),
                lastDate: now,
              );
              if (picked != null) {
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
                  label: l10n?.ttwror ?? 'TTWROR (cumulé)',
                  value: AppFormatters.percent(perf.ttwror),
                  valueColor: perf.ttwror >= 0 ? AppColors.gain : AppColors.loss,
                  subtitle: '${l10n?.ttwrorAnnualized ?? 'Annualisé'} : ${AppFormatters.percent(perf.ttwrorAnnualized)}',
                  icon: Icons.show_chart_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: l10n?.irr ?? 'TRI (IRR)',
                  value: AppFormatters.percent(perf.irr),
                  valueColor: perf.irr >= 0 ? AppColors.gain : AppColors.loss,
                  subtitle: 'Rendement pondéré flux',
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
                  label: 'Volatilité (ann.)',
                  value: AppFormatters.percent(perf.volatilityAnnualized, signed: false),
                  subtitle: 'Écart-type annualisé',
                  icon: Icons.waves_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: 'Max Drawdown',
                  value: AppFormatters.percent(perf.maxDrawdown),
                  valueColor: AppColors.loss,
                  subtitle: 'Pire baisse pic-creux',
                  icon: Icons.south_east_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Comparative Chart Card (TTWROR % vs Wealth/Invested €)
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _percentageChartMode ? 'Performance cumulée (%)' : 'Patrimoine vs Investi',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const [
                      ButtonSegment(value: true, label: Text('TTWROR %')),
                      ButtonSegment(value: false, label: Text('Valeur (€)')),
                    ],
                    selected: {_percentageChartMode},
                    onSelectionChanged: (v) => setState(() => _percentageChartMode = v.first),
                  ),
                ),
                const SizedBox(height: 16),
                if (_percentageChartMode) ...[
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedBenchmark,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Comparer avec un benchmark',
                            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                          items: [
                            const DropdownMenuItem(value: 'none', child: Text('Aucun benchmark')),
                            const DropdownMenuItem(value: 'livret_a', child: Text('Livret A (3,0 % / an)')),
                            const DropdownMenuItem(value: 'inflation', child: Text('Inflation (2,0 % / an)')),
                            ...client.securities.take(8).map(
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
                  percentageMode: _percentageChartMode,
                  showInvestedLine: !_percentageChartMode,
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
                    Text('Heatmap des rendements mensuels (%)', style: theme.textTheme.titleMedium),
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
                Text('Calcul de la performance (période)', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                _CalcLine(
                  label: 'Patrimoine initial (${AppFormatters.dateShort(perf.startDate)})',
                  value: AppFormatters.currency(perf.startWealth, currencyCode: curr, discreet: discreet),
                ),
                _CalcLine(
                  label: 'Apports / Retraits nets',
                  value: AppFormatters.currency(
                    perf.netExternalFlows,
                    currencyCode: curr,
                    discreet: discreet,
                    signed: true,
                  ),
                ),
                _CalcLine(
                  label: 'Dividendes perçus',
                  value: AppFormatters.currency(
                    perf.dividendsInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                    signed: true,
                  ),
                  color: AppColors.gain,
                ),
                _CalcLine(
                  label: 'Intérêts',
                  value: AppFormatters.currency(
                    perf.interestInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                    signed: true,
                  ),
                  color: AppColors.gain,
                ),
                _CalcLine(
                  label: 'Frais',
                  value: AppFormatters.currency(
                    -perf.feesInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                  ),
                  color: AppColors.loss,
                ),
                _CalcLine(
                  label: 'Taxes & Impôts',
                  value: AppFormatters.currency(
                    -perf.taxesInPeriod,
                    currencyCode: curr,
                    discreet: discreet,
                  ),
                  color: AppColors.loss,
                ),
                const Divider(height: 20),
                _CalcLine(
                  label: 'Gain absolu sur la période',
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
                  label: 'Patrimoine final (${AppFormatters.dateShort(perf.endDate)})',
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
