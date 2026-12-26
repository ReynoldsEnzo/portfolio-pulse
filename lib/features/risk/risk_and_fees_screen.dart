import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../state/portfolio_providers.dart';

class RiskAndFeesScreen extends ConsumerWidget {
  const RiskAndFeesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pState = ref.watch(portfolioProvider);
    final isComputing = ref.watch(isComputingAnalyticsProvider);
    final riskData = ref.watch(riskAndFeesAnalyticsProvider);
    final perf = ref.watch(performanceReportProvider);
    final discreet = ref.watch(appSettingsProvider.select((s) => s.discreetMode));
    final l10n = context.l10n;

    if (riskData == null || perf == null) {
      if (pState.isLoading || (pState.client != null && isComputing)) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      return Scaffold(
        appBar: AppBar(title: Text(l10n.riskAppBar)),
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

    final curr = riskData.baseCurrency;
    final theme = Theme.of(context);
    final cardSurface = theme.cardTheme.color ?? theme.colorScheme.surface;
    final fxEntries = riskData.fxEntries;
    final corr = riskData.correlation;
    final feesReport = riskData.feesReport;
    final allYears = riskData.feeAndTaxYears;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.riskAppBar)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
        children: [
          // 1. Advanced Risk Ratios
          Row(
            children: [
              Expanded(
                child: KpiMetricTile(
                  label: l10n.riskSharpeRatio,
                  value: perf.sharpeRatio.toStringAsFixed(2),
                  valueColor: perf.sharpeRatio >= 1.0 ? AppColors.gain : AppColors.primaryLight,
                  subtitle: l10n.riskFreeRateSubtitle,
                  icon: Icons.analytics_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: l10n.riskSortinoRatio,
                  value: perf.sortinoRatio.toStringAsFixed(2),
                  valueColor: perf.sortinoRatio >= 1.5 ? AppColors.gain : AppColors.secondary,
                  subtitle: l10n.riskDownsideOnlySubtitle,
                  icon: Icons.shield_outlined,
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
                  icon: Icons.waves_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: l10n.maxDrawdown,
                  value: AppFormatters.percent(perf.maxDrawdown),
                  valueColor: AppColors.loss,
                  icon: Icons.south_east_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // 2. Currency Exposure
          Text(l10n.riskCurrencyExposureTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              children: [
                for (int i = 0; i < fxEntries.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  Builder(builder: (_) {
                    final e = fxEntries[i];
                    final ratio = riskData.totalWealthBase > 0
                        ? e.value / riskData.totalWealthBase
                        : 0.0;
                    final color = AppColors.chartPalette[i % AppColors.chartPalette.length];
                    return Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text(
                              '${AppFormatters.currency(e.value, currencyCode: curr, discreet: discreet)} (${(ratio * 100).toStringAsFixed(1)} %)',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: LinearProgressIndicator(
                            value: ratio.clamp(0.0, 1.0),
                            minHeight: 7,
                            color: color,
                            backgroundColor: theme.colorScheme.outline.withValues(alpha: 0.25),
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ],
            ),
          ),

          const SizedBox(height: 18),

          // 3. Asset Correlation Matrix
          Text(l10n.riskCorrelationTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: corr.securities.length < 2
                ? Text(l10n.riskCorrelationMinSecurities)
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const SizedBox(width: 68),
                            ...corr.securities.map(
                              (s) => SizedBox(
                                width: 52,
                                child: Center(
                                  child: Text(
                                    (s.tickerSymbol ?? s.name).split('.').first.substring(
                                          0,
                                          (s.tickerSymbol ?? s.name).split('.').first.length.clamp(0, 5),
                                        ),
                                    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        for (int i = 0; i < corr.securities.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 68,
                                  child: Text(
                                    (corr.securities[i].tickerSymbol ?? corr.securities[i].name)
                                        .split('.')
                                        .first,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                for (int j = 0; j < corr.securities.length; j++)
                                  Builder(builder: (_) {
                                    final c = corr.matrix[i][j];
                                    final cellColor = i == j
                                        ? AppColors.primary.withValues(alpha: 0.45)
                                        : c > 0.6
                                            ? AppColors.loss.withValues(alpha: 0.55)
                                            : c < 0.2
                                                ? AppColors.gain.withValues(alpha: 0.45)
                                                : AppColors.warning.withValues(alpha: 0.45);
                                    return Container(
                                      width: 48,
                                      height: 30,
                                      margin: const EdgeInsets.symmetric(horizontal: 2),
                                      decoration: BoxDecoration(
                                        color: cellColor,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        c.toStringAsFixed(2),
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.contrastingTextOn(
                                            cellColor,
                                            cardSurface,
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
          ),

          const SizedBox(height: 18),

          // 4. Cumulative Fees & Taxes
          Text(l10n.riskCumulativeFeesTaxesTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: KpiMetricTile(
                  label: l10n.riskTotalFees,
                  value: AppFormatters.currency(feesReport.totalFees, currencyCode: curr, discreet: discreet),
                  valueColor: AppColors.loss,
                  icon: Icons.receipt_long_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KpiMetricTile(
                  label: l10n.riskTotalTaxes,
                  value: AppFormatters.currency(feesReport.totalTaxes, currencyCode: curr, discreet: discreet),
                  valueColor: AppColors.warning,
                  icon: Icons.account_balance_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FintechCard(
            child: allYears.isEmpty
                ? Text(l10n.riskNoFeesOrTaxes)
                : Column(
                    children: [
                      for (int i = 0; i < allYears.length; i++) ...[
                        if (i > 0) const Divider(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('${allYears[i]}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text(
                              l10n.riskYearlyFeesTaxesRow(
                                AppFormatters.currency(
                                  feesReport.feesByYear[allYears[i]] ?? 0,
                                  currencyCode: curr,
                                  discreet: discreet,
                                ),
                                AppFormatters.currency(
                                  feesReport.taxesByYear[allYears[i]] ?? 0,
                                  currencyCode: curr,
                                  discreet: discreet,
                                ),
                              ),
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
