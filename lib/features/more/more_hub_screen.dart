import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/l10n/generated/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../state/portfolio_providers.dart';

class MoreHubScreen extends ConsumerWidget {
  const MoreHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pState = ref.watch(portfolioProvider);
    final client = pState.client;
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n?.toolsAndAnalytics ?? 'Outils & Analyses')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          _HubTile(
            icon: Icons.account_balance_wallet_rounded,
            color: AppColors.primary,
            title: l10n?.holdingsDetailedTitle ?? 'État du patrimoine détaillé (FIFO)',
            subtitle: l10n?.holdingsDetailedSubtitle ?? 'Répartition graphique, PRU FIFO, recherche & comptes espèces',
            onTap: () => context.push('/holdings'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.payments_rounded,
            color: AppColors.gain,
            title: l10n?.dividendsIncomeTitle ?? 'Dividendes & Revenus',
            subtitle: l10n?.dividendsIncomeSubtitle ?? 'Historique mensuel, annuel, rendement sur coût',
            onTap: () => context.push('/dividends'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.pie_chart_rounded,
            color: AppColors.primaryLight,
            title: '${l10n?.taxonomies ?? 'Taxonomies'} & ${l10n?.rebalancing ?? 'Rééquilibrage'}',
            subtitle: '${client?.taxonomies.length ?? 0} • ${l10n?.taxonomiesSubtitle ?? 'Allocation cible vs réel'}',
            onTap: () => context.push('/taxonomies'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.candlestick_chart_rounded,
            color: AppColors.secondary,
            title: l10n?.allSecuritiesTitle ?? 'Tous les titres',
            subtitle: '${client?.securities.length ?? 0} • ${l10n?.allSecuritiesSubtitle ?? 'Cours, fiches, création & notes'}',
            onTap: () => context.push('/securities'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.account_balance_rounded,
            color: AppColors.warning,
            title: l10n?.accountsAndPlansTitle ?? 'Comptes, Portefeuilles, Plans & Watchlists',
            subtitle:
                '${client?.accounts.length ?? 0} ${l10n?.accounts ?? 'comptes'} • ${client?.portfolios.length ?? 0} ${l10n?.portfolios ?? 'portefeuilles'} • ${client?.plans.length ?? 0} ${l10n?.investmentPlans ?? 'plans DCA'}',
            onTap: () => context.push('/accounts'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.picture_as_pdf_rounded,
            color: AppColors.loss,
            title: l10n?.pdfImportTitle ?? 'Importer un relevé PDF courtier',
            subtitle: l10n?.pdfImportSubtitle ?? 'BoursoBank, Fortuneo, Bourse Direct, Trade Republic, Saxo, IBKR, Degiro',
            onTap: () => context.push('/pdf-import'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.local_fire_department_rounded,
            color: const Color(0xFFF97316),
            title: l10n?.fireSimulatorTitle ?? 'Simulateur FIRE & Intérêts composés',
            subtitle: l10n?.fireSimulatorSubtitle ?? 'Projection 3 scénarios basée sur ton patrimoine et ton épargne réelle',
            onTap: () => context.push('/fire-simulator'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.analytics_rounded,
            color: Colors.purpleAccent,
            title: l10n?.riskMetricsTitle ?? 'Risques, Devises & Frais cumulés',
            subtitle: l10n?.riskMetricsSubtitle ?? 'Sharpe, Sortino, corrélation d\'actifs, exposition FX & impôts',
            onTap: () => context.push('/risk'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.notifications_active_rounded,
            color: AppColors.warning,
            title: l10n?.alertsTitle ?? 'Alertes de cours & Rappels DCA',
            subtitle: l10n?.alertsSubtitle ?? 'Notifications locales 100 % privées sans serveur',
            onTap: () => context.push('/alerts'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.cloud_sync_rounded,
            color: Colors.lightBlueAccent,
            title: l10n?.settingsSecurityTitle ?? 'Sécurité AES-256, Cloud Sync & Paramètres',
            subtitle: l10n?.settingsSecuritySubtitle ?? 'Chiffrement .portfolio, Google Drive, WebDAV/Nextcloud, biométrie',
            onTap: () => context.push('/settings'),
          ),
          const SizedBox(height: 10),
          _HubTile(
            icon: Icons.favorite_rounded,
            color: const Color(0xFFEC4899),
            title: l10n?.supportProjectTitle ?? 'Soutenir le projet (Faire un don)',
            subtitle: l10n?.supportProjectSubtitle ?? 'Bitcoin (BTC), Ethereum (ETH) & Monero (XMR)',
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
