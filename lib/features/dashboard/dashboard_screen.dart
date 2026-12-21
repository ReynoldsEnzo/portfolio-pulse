import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatting/formatters.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../state/portfolio_providers.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pState = ref.watch(portfolioProvider);
    final settings = ref.watch(appSettingsProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final perf = ref.watch(performanceReportProvider);
    final div = ref.watch(dividendAnalyticsProvider);

    if (pState.isLoading || stmt == null || perf == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final curr = stmt.baseCurrency;
    final discreet = settings.discreetMode;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => context.push('/settings'),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppColors.primary, AppColors.secondary],
                  ),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.show_chart_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pState.activeEntry?.name ?? 'Portfolio Pulse',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      pState.activeEntry?.hasUnsyncedChanges == true
                          ? 'Modifications locales non synchronisées'
                          : 'Synchronisé • $curr',
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 10.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Mode discret',
            icon: Icon(
              discreet ? Icons.visibility_off_rounded : Icons.visibility_rounded,
              size: 21,
            ),
            onPressed: () => ref.read(appSettingsProvider.notifier).toggleDiscreetMode(),
          ),
          IconButton(
            tooltip: 'Actualiser les cours',
            icon: pState.isUpdatingQuotes
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 22),
            onPressed: pState.isUpdatingQuotes
                ? null
                : () async {
                    final summary = await ref.read(portfolioProvider.notifier).refreshLiveQuotes();
                    if (context.mounted && summary != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Cours mis à jour : ${summary.updatedSecurities} titres, ${summary.updatedFxPairs} devises'
                            '${summary.errors.isNotEmpty ? ' (${summary.errors.length} erreurs)' : ''}',
                          ),
                        ),
                      );
                    }
                  },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(portfolioProvider.notifier).refreshLiveQuotes(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
          children: [
            // Hero Total Wealth Card
            FintechCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Patrimoine total', style: theme.textTheme.bodySmall),
                      GainPill(ratio: perf.ttwror),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    AppFormatters.currency(
                      stmt.totalWealthBase,
                      currencyCode: curr,
                      discreet: discreet,
                    ),
                    style: theme.textTheme.headlineLarge,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        'Gain période : ',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        AppFormatters.currency(
                          perf.absoluteGain,
                          currencyCode: curr,
                          discreet: discreet,
                          signed: true,
                        ),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: perf.absoluteGain >= 0 ? AppColors.gain : AppColors.loss,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'TRI : ${AppFormatters.percent(perf.irr)}',
                        style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  InteractivePortfolioChart(
                    series: perf.series,
                    baseCurrency: curr,
                    discreet: discreet,
                    showInvestedLine: true,
                    height: 205,
                  ),
                  const SizedBox(height: 14),
                  PeriodSelectorBar(
                    selected: pState.period,
                    onChanged: (p) => ref.read(portfolioProvider.notifier).setPeriod(p),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // 2x2 Key Financial Metrics Grid
            Row(
              children: [
                Expanded(
                  child: KpiMetricTile(
                    label: 'Plus-value latente',
                    value: AppFormatters.currency(
                      stmt.totalUnrealizedGainBase,
                      currencyCode: curr,
                      discreet: discreet,
                      signed: true,
                    ),
                    valueColor: stmt.totalUnrealizedGainBase >= 0 ? AppColors.gain : AppColors.loss,
                    subtitle: AppFormatters.percent(stmt.unrealizedGainRatio),
                    icon: Icons.auto_graph_rounded,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiMetricTile(
                    label: 'TTWROR / TRI',
                    value: AppFormatters.percent(perf.ttwror),
                    valueColor: perf.ttwror >= 0 ? AppColors.gain : AppColors.loss,
                    subtitle: 'Annualisé : ${AppFormatters.percent(perf.ttwrorAnnualized)}',
                    icon: Icons.speed_rounded,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: KpiMetricTile(
                    label: 'Dividendes (12M)',
                    value: AppFormatters.currency(
                      div?.trailing12Months ?? 0,
                      currencyCode: curr,
                      discreet: discreet,
                    ),
                    valueColor: AppColors.secondary,
                    subtitle: 'Total : ${AppFormatters.currency(div?.totalAllTime ?? 0, currencyCode: curr, discreet: discreet)}',
                    icon: Icons.payments_rounded,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiMetricTile(
                    label: 'Liquidités',
                    value: AppFormatters.currency(
                      stmt.totalCashBase,
                      currencyCode: curr,
                      discreet: discreet,
                    ),
                    subtitle: stmt.totalWealthBase > 0
                        ? '${(stmt.totalCashBase / stmt.totalWealthBase * 100).toStringAsFixed(1)} % du patrimoine'
                        : null,
                    icon: Icons.account_balance_wallet_rounded,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 18),

            // Quick Actions Shortcuts (Dividends, Taxonomies, Watchlists, Sync)
            Row(
              children: [
                _QuickPill(
                  icon: Icons.pie_chart_rounded,
                  label: 'Taxonomies',
                  onTap: () => context.push('/taxonomies'),
                ),
                const SizedBox(width: 8),
                _QuickPill(
                  icon: Icons.payments_outlined,
                  label: 'Dividendes',
                  onTap: () => context.push('/dividends'),
                ),
                const SizedBox(width: 8),
                _QuickPill(
                  icon: Icons.cloud_sync_rounded,
                  label: 'Drive Sync',
                  onTap: () => context.push('/settings'),
                ),
              ],
            ),

            const SizedBox(height: 20),

            // Top Positions Section
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Principales positions', style: theme.textTheme.titleLarge),
                TextButton(
                  onPressed: () => context.go('/holdings'),
                  child: const Text('Voir tout'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FintechCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  for (int i = 0; i < stmt.positions.take(5).length; i++) ...[
                    if (i > 0) const Divider(indent: 16, endIndent: 16),
                    _PositionRow(
                      position: stmt.positions[i],
                      baseCurrency: curr,
                      discreet: discreet,
                      onTap: () => context.push('/security/${stmt.positions[i].security.uuid}'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickPill({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(
            color: theme.cardTheme.color,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.colorScheme.outline),
          ),
          child: Column(
            children: [
              Icon(icon, size: 20, color: AppColors.primaryLight),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PositionRow extends StatelessWidget {
  final dynamic position;
  final String baseCurrency;
  final bool discreet;
  final VoidCallback onTap;

  const _PositionRow({
    required this.position,
    required this.baseCurrency,
    required this.discreet,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: CircleAvatar(
        backgroundColor: AppColors.primary.withValues(alpha: 0.14),
        child: Text(
          (position.security.tickerSymbol ?? position.security.name)
              .toString()
              .substring(0, 2)
              .toUpperCase(),
          style: const TextStyle(
            color: AppColors.primaryLight,
            fontWeight: FontWeight.w800,
            fontSize: 12,
          ),
        ),
      ),
      title: Text(
        position.security.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleMedium,
      ),
      subtitle: Text(
        '${AppFormatters.shares(position.shares)} parts • ${(position.weightInPortfolio * 100).toStringAsFixed(1)} %',
        style: theme.textTheme.bodySmall,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            AppFormatters.currency(
              position.marketValueBase,
              currencyCode: baseCurrency,
              discreet: discreet,
            ),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 3),
          GainPill(ratio: position.unrealizedGainRatio, compact: true),
        ],
      ),
    );
  }
}
