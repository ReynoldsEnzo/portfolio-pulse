import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/generated/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../state/portfolio_providers.dart';

class DividendsScreen extends ConsumerStatefulWidget {
  const DividendsScreen({super.key});

  @override
  ConsumerState<DividendsScreen> createState() => _DividendsScreenState();
}

enum _DivView { monthly, yearly, forecast }

class _DividendsScreenState extends ConsumerState<DividendsScreen> {
  _DivView _view = _DivView.monthly;

  @override
  Widget build(BuildContext context) {
    final div = ref.watch(dividendAnalyticsProvider);
    final forecast = ref.watch(dividendForecastProvider);
    final client = ref.watch(filteredClientProvider);
    final discreet = ref.watch(appSettingsProvider).discreetMode;

    if (div == null || client == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final curr = client.baseCurrency;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    // Prepare bar chart data
    final bars = <(String, double)>[];
    if (_view == _DivView.monthly) {
      final now = DateTime.now();
      for (int i = 11; i >= 0; i--) {
        final d = DateTime(now.year, now.month - i, 1);
        final key = '${d.year}-${d.month.toString().padLeft(2, '0')}';
        bars.add((
          '${d.month.toString().padLeft(2, '0')}/${d.year.toString().substring(2)}',
          div.byYearMonth[key] ?? 0.0,
        ));
      }
    } else if (_view == _DivView.forecast && forecast != null) {
      for (final pm in forecast.months) {
        bars.add((
          '${pm.month.toString().padLeft(2, '0')}/${pm.year.toString().substring(2)}',
          pm.amountBase,
        ));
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
      appBar: AppBar(title: Text(l10n?.dividendsIncomeTitle ?? 'Dividendes & Revenus')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 60),
        children: [
          Row(
            children: [
              Expanded(
                child: KpiMetricTile(
                  label: _view == _DivView.forecast ? 'Prévisionnel 12M' : '12 derniers mois',
                  value: AppFormatters.currency(
                    _view == _DivView.forecast
                        ? (forecast?.totalNext12Months ?? 0.0)
                        : div.trailing12Months,
                    currencyCode: curr,
                    discreet: discreet,
                  ),
                  valueColor: AppColors.gain,
                  subtitle:
                      'Moy. : ${AppFormatters.currency(_view == _DivView.forecast ? (forecast?.averageMonthlyNext12 ?? 0.0) : div.averageMonthlyTtm, currencyCode: curr, discreet: discreet)}/mois',
                  icon: Icons.payments_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: 'Yield on Cost (YoC)',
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
                Text(
                  switch (_view) {
                    _DivView.monthly => 'Revenus perçus (12 derniers mois)',
                    _DivView.yearly => 'Revenus annuels',
                    _DivView.forecast => 'Calendrier prévisionnel (12 prochains mois)',
                  },
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<_DivView>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const [
                      ButtonSegment(value: _DivView.monthly, label: Text('Mois')),
                      ButtonSegment(value: _DivView.yearly, label: Text('Années')),
                      ButtonSegment(value: _DivView.forecast, label: Text('Prévision')),
                    ],
                    selected: {_view},
                    onSelectionChanged: (v) => setState(() => _view = v.first),
                  ),
                ),
                if (_view == _DivView.forecast) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Estimation basée sur les versements des 12 derniers mois ajustés au nombre actuel de parts détenues.',
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                ],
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
                                    if (_view != _DivView.yearly && idx % 2 == 1) {
                                      return const SizedBox.shrink();
                                    }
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
                                      width: _view != _DivView.yearly ? 14 : 26,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                                      gradient: LinearGradient(
                                        begin: Alignment.bottomCenter,
                                        end: Alignment.topCenter,
                                        colors: _view == _DivView.forecast
                                            ? const [AppColors.gain, AppColors.secondary]
                                            : const [AppColors.primary, AppColors.secondary],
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
          Text('Répartition par source & Yield on Cost', style: theme.textTheme.titleLarge),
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
                          final yoc = forecast?.yieldOnCostBySecurityUuid[key];
                          String name = 'Source inconnue';
                          if (key.startsWith('account:')) {
                            final acc = client.findAccountByUuid(key.substring(8));
                            name = '${acc?.name ?? 'Compte'} (Intérêts)';
                          } else {
                            name = client.findSecurityByUuid(key)?.name ?? 'Titre';
                          }
                          return ListTile(
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                if (yoc != null && yoc > 0) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.gainSoft,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'YoC ${(yoc * 100).toStringAsFixed(1)} %',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.gain,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: LinearProgressIndicator(
                                value: ratio.clamp(0.0, 1.0),
                                borderRadius: BorderRadius.circular(4),
                                color: AppColors.gain,
                                backgroundColor: theme.colorScheme.outline.withValues(alpha: 0.3),
                              ),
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
