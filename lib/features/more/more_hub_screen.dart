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

    return Scaffold(
      appBar: AppBar(title: Text(l10n.toolsAndAnalytics)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          _HubTile(
            icon: Icons.account_balance_wallet_rounded,
            color: AppColors.primary,
            title: l10n.holdingsDetailedTitle,
            subtitle: l10n.holdingsDetailedSubtitle,
            onTap: () => context.push('/holdings'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.payments_rounded,
            color: AppColors.gain,
            title: l10n.dividendsIncomeTitle,
            subtitle: l10n.dividendsIncomeSubtitle,
            onTap: () => context.push('/dividends'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.pie_chart_rounded,
            color: AppColors.primaryLight,
            title: '${l10n.taxonomies} & ${l10n.rebalancing}',
            subtitle: '${client?.taxonomies.length ?? 0} • ${l10n.taxonomiesSubtitle}',
            onTap: () => context.push('/taxonomies'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.candlestick_chart_rounded,
            color: AppColors.secondary,
            title: l10n.allSecuritiesTitle,
            subtitle: '${client?.securities.length ?? 0} • ${l10n.allSecuritiesSubtitle}',
            onTap: () => context.push('/securities'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.account_balance_rounded,
            color: AppColors.warning,
            title: l10n.accountsAndPlansTitle,
            subtitle:
                '${client?.accounts.length ?? 0} ${l10n.accounts} • ${client?.portfolios.length ?? 0} ${l10n.portfolios} • ${client?.plans.length ?? 0} ${l10n.investmentPlans}',
            onTap: () => context.push('/accounts'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.picture_as_pdf_rounded,
            color: AppColors.loss,
            title: l10n.pdfImportTitle,
            subtitle: l10n.pdfImportSubtitle,
            onTap: () => context.push('/pdf-import'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.local_fire_department_rounded,
            color: const Color(0xFFF97316),
            title: l10n.fireSimulatorTitle,
            subtitle: l10n.fireSimulatorSubtitle,
            onTap: () => context.push('/fire-simulator'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.analytics_rounded,
            color: Colors.purpleAccent,
            title: l10n.riskMetricsTitle,
            subtitle: l10n.riskMetricsSubtitle,
            onTap: () => context.push('/risk'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.notifications_active_rounded,
            color: AppColors.warning,
            title: l10n.alertsTitle,
            subtitle: l10n.alertsSubtitle,
            onTap: () => context.push('/alerts'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.cloud_sync_rounded,
            color: Colors.lightBlueAccent,
            title: l10n.settingsSecurityTitle,
            subtitle: l10n.settingsSecuritySubtitle,
            onTap: () => context.push('/settings'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.favorite_rounded,
            color: const Color(0xFFEC4899),
            title: l10n.supportProjectTitle,
            subtitle: l10n.supportProjectSubtitle,
            onTap: () => context.push('/support'),
          ),
        ],
      ),
    );
  }
}

class _HubTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _HubTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FintechCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
    );
  }
}
