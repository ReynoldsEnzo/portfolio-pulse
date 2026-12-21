import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../state/portfolio_providers.dart';

class DividendsScreen extends ConsumerStatefulWidget {
  const DividendsScreen({super.key});

  @override
  ConsumerState<DividendsScreen> createState() => _DividendsScreenState();
}

class _DividendsScreenState extends ConsumerState<DividendsScreen> {
  bool _monthlyView = true;

  @override
  Widget build(BuildContext context) {
    final div = ref.watch(dividendAnalyticsProvider);
    final client = ref.watch(portfolioProvider).client;
    final discreet = ref.watch(appSettingsProvider).discreetMode;

    if (div == null || client == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final curr = client.baseCurrency;
    final theme = Theme.of(context);

    // Prepare bar chart data
    final bars = <(String, double)>[];
    if (_monthlyView) {
      final now = DateTime.now();
      for (int i = 11; i >= 0; i--) {
        final d = DateTime(now.year, now.month - i, 1);
        final key = '${d.year}-${d.month.toString().padLeft(2, '0')}';
        bars.add(('${d.month.toString().padLeft(2, '0')}/${d.year.toString().substring(2)}', div.byYearMonth[key] ?? 0.0));
      }
    } else {
      final years = div.byYear.keys.toList()..sort();
      for (final y in years) {
        bars.add(('$y', div.byYear[y] ?? 0.0));
      }
    }

    final maxVal = bars.isEmpty ? 10.0 : max(10.0, bars.map((e) => e.$2).reduce(max) * 1.2);

    // Breakdown by security/account sorted desc
    final breakdown = div.bySecurityUuid.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Scaffold(
      appBar: AppBar(title: const Text('Dividendes & Revenus')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 60),
        children: [
          Row(
            children: [
              Expanded(
                child: KpiMetricTile(
                  label: '12 derniers mois',
                  value: AppFormatters.currency(div.trailing12Months, currencyCode: curr, discreet: discreet),
                  valueColor: AppColors.gain,
                  subtitle: 'Moy. : ${AppFormatters.currency(div.averageMonthlyTtm, currencyCode: curr, discreet: discreet)}/mois',
                  icon: Icons.payments_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: 'Rendement / coût',
                  value: AppFormatters.percent(div.yieldOnCost, signed: false),
                  valueColor: AppColors.secondary,
                  subtitle: 'Cumul : ${AppFormatters.currency(div.totalAllTime, currencyCode: curr, discreet: discreet)}',
                  icon: Icons.percent_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _monthlyView ? 'Revenus (12 mois)' : 'Revenus annuels',
                      style: theme.textTheme.titleMedium,
                    ),
                    SegmentedButton<bool>(
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      segments: const [
                        ButtonSegment(value: true, label: Text('Mois')),
                        ButtonSegment(value: false, label: Text('Années')),
                      ],
                      selected: {_monthlyView},
                      onSelectionChanged: (v) => setState(() => _monthlyView = v.first),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 210,
                  child: bars.isEmpty
                      ? const Center(child: Text('Aucun dividende ou intérêt enregistré'))
                      : BarChart(
                          BarChartData(
                            maxY: maxVal,
                            gridData: const FlGridData(show: true, drawVerticalLine: false),
                            borderData: FlBorderData(show: false),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 48,
                                  getTitlesWidget: (v, _) => Text(
                                    AppFormatters.compactCurrency(v, currencyCode: curr, discreet: discreet),
                                    style: TextStyle(fontSize: 10, color: theme.textTheme.bodySmall?.color),
                                  ),
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  getTitlesWidget: (v, _) {
                                    final idx = v.toInt();
                                    if (idx < 0 || idx >= bars.length) return const SizedBox.shrink();
                                    if (_monthlyView && idx % 2 == 1) return const SizedBox.shrink();
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        bars[idx].$1,
                                        style: TextStyle(fontSize: 10, color: theme.textTheme.bodySmall?.color),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            barGroups: [
                              for (int i = 0; i < bars.length; i++)
                                BarChartGroupData(
                                  x: i,
                                  barRods: [
                                    BarChartRodData(
                                      toY: bars[i].$2,
                                      width: _monthlyView ? 14 : 26,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                                      gradient: const LinearGradient(
                                        begin: Alignment.bottomCenter,
                                        end: Alignment.topCenter,
                                        colors: [AppColors.primary, AppColors.secondary],
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          Text('Répartition par source', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: breakdown.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Aucun revenu perçu.'),
                  )
                : Column(
                    children: [
                      for (int i = 0; i < breakdown.length; i++) ...[
                        if (i > 0) const Divider(indent: 16, endIndent: 16),
                        Builder(builder: (_) {
                          final key = breakdown[i].key;
                          final val = breakdown[i].value;
                          final ratio = div.totalAllTime > 0 ? val / div.totalAllTime : 0.0;
                          String name = 'Source inconnue';
                          if (key.startsWith('account:')) {
                            final acc = client.findAccountByUuid(key.substring(8));
                            name = '${acc?.name ?? 'Compte'} (Intérêts)';
                          } else {
                            name = client.findSecurityByUuid(key)?.name ?? 'Titre';
                          }
                          return ListTile(
                            title: Text(name, style: theme.textTheme.titleMedium),
                            subtitle: LinearProgressIndicator(
                              value: ratio.clamp(0.0, 1.0),
                              borderRadius: BorderRadius.circular(4),
                              color: AppColors.gain,
                              backgroundColor: theme.colorScheme.outline.withValues(alpha: 0.3),
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  AppFormatters.currency(val, currencyCode: curr, discreet: discreet),
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  '${(ratio * 100).toStringAsFixed(1)} %',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
