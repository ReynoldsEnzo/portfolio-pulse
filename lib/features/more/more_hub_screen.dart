import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../state/portfolio_providers.dart';

class MoreHubScreen extends ConsumerWidget {
  const MoreHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pState = ref.watch(portfolioProvider);
    final client = pState.client;
    final l10n = context.l10n;
    final accent = AppColors.accentFor(context);

    final analyticsItems = [
      (
        icon: Icons.account_balance_wallet_outlined,
        title: l10n.holdingsDetailedTitle,
        subtitle: l10n.holdingsDetailedSubtitle,
        route: '/holdings',
      ),
      (
        icon: Icons.payments_outlined,
        title: l10n.dividendsIncomeTitle,
        subtitle: l10n.dividendsIncomeSubtitle,
        route: '/dividends',
      ),
      (
        icon: Icons.pie_chart_outline_rounded,
        title: '${l10n.taxonomies} & ${l10n.rebalancing}',
        subtitle: '${client?.taxonomies.length ?? 0} · ${l10n.taxonomiesSubtitle}',
        route: '/taxonomies',
      ),
      (
        icon: Icons.analytics_outlined,
        title: l10n.riskMetricsTitle,
        subtitle: l10n.riskMetricsSubtitle,
        route: '/risk',
      ),
      (
        icon: Icons.local_fire_department_outlined,
        title: l10n.fireSimulatorTitle,
        subtitle: l10n.fireSimulatorSubtitle,
        route: '/fire-simulator',
      ),
    ];

    final managementItems = [
      (
        icon: Icons.candlestick_chart_outlined,
        title: l10n.allSecuritiesTitle,
        subtitle: '${client?.securities.length ?? 0} · ${l10n.allSecuritiesSubtitle}',
        route: '/securities',
      ),
      (
        icon: Icons.account_balance_outlined,
        title: l10n.accountsAndPlansTitle,
        subtitle:
            '${client?.accounts.length ?? 0} ${l10n.accounts} · ${client?.portfolios.length ?? 0} ${l10n.portfolios} · ${client?.plans.length ?? 0} ${l10n.investmentPlans}',
        route: '/accounts',
      ),
      (
        icon: Icons.picture_as_pdf_outlined,
        title: l10n.pdfImportTitle,
        subtitle: l10n.pdfImportSubtitle,
        route: '/pdf-import',
      ),
      (
        icon: Icons.notifications_none_rounded,
        title: l10n.alertsTitle,
        subtitle: l10n.alertsSubtitle,
        route: '/alerts',
      ),
    ];

    final appItems = [
      (
        icon: Icons.cloud_outlined,
        title: l10n.settingsSecurityTitle,
        subtitle: l10n.settingsSecuritySubtitle,
        route: '/settings',
      ),
      (
        icon: Icons.favorite_outline_rounded,
        title: l10n.supportProjectTitle,
        subtitle: l10n.supportProjectSubtitle,
        route: '/support',
      ),
    ];

    Widget buildSection(List<({IconData icon, String title, String subtitle, String route})> items) {
      return Column(
        children: [
          for (int i = 0; i < items.length; i++)
            FintechGroupedCardRow(
              index: i,
              count: items.length,
              child: _HubRow(
                icon: items[i].icon,
                accent: accent,
                title: items[i].title,
                subtitle: items[i].subtitle,
                onTap: () => context.push(items[i].route),
              ),
            ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.toolsAndAnalytics)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          buildSection(analyticsItems),
          const SizedBox(height: 16),
          buildSection(managementItems),
          const SizedBox(height: 16),
          buildSection(appItems),
        ],
      ),
    );
  }
}

class _HubRow extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _HubRow({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: theme.colorScheme.outline, width: 0.8),
              ),
              child: Icon(icon, color: accent, size: 19),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(subtitle, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: theme.textTheme.bodySmall?.color,
            ),
          ],
        ),
      ),
    );
  }
}
