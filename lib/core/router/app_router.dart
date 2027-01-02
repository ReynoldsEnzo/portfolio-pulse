import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../state/portfolio_providers.dart';
import '../l10n/l10n_ext.dart';
import '../../features/accounts/accounts_and_plans_screen.dart';
import '../../features/alerts/alerts_screen.dart';
import '../../features/dashboard/dashboard_screen.dart';
import '../../features/dividends/dividends_screen.dart';
import '../../features/fire/fire_simulator_screen.dart';
import '../../features/holdings/holdings_screen.dart';
import '../../features/more/more_hub_screen.dart';
import '../../features/more/support_screen.dart';
import '../../features/performance/performance_screen.dart';
import '../../features/risk/risk_and_fees_screen.dart';
import '../../features/securities/securities_list_screen.dart';
import '../../features/securities/security_detail_screen.dart';
import '../../features/settings/settings_and_sync_screen.dart';
import '../../features/taxonomies/taxonomies_screen.dart';
import '../../features/transactions/pdf_import_screen.dart';
import '../../features/transactions/transaction_editor_screen.dart';
import '../../features/transactions/transactions_screen.dart';

final appRouter = GoRouter(
  initialLocation: '/',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) {
        return _MainShellScaffold(navigationShell: navigationShell);
      },
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const DashboardScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/performance',
              builder: (_, _) => const PerformanceScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/transactions',
              builder: (_, _) => const TransactionsScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/more',
              builder: (_, _) => const MoreHubScreen(),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/holdings',
      builder: (_, _) => const HoldingsScreen(),
    ),
    GoRoute(
      path: '/security/:uuid',
      builder: (_, state) => SecurityDetailScreen(
        securityUuid: state.pathParameters['uuid']!,
      ),
    ),
    GoRoute(
      path: '/securities',
      builder: (_, _) => const SecuritiesListScreen(),
    ),
    GoRoute(
      path: '/dividends',
      builder: (_, _) => const DividendsScreen(),
    ),
    GoRoute(
      path: '/taxonomies',
      builder: (_, _) => const TaxonomiesScreen(),
    ),
    GoRoute(
      path: '/accounts',
      builder: (_, state) {
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ?? 0;
        return AccountsAndPlansScreen(initialTab: tab);
      },
    ),
    GoRoute(
      path: '/settings',
      builder: (_, _) => const SettingsAndSyncScreen(),
    ),
    GoRoute(
      path: '/pdf-import',
      builder: (_, _) => const PdfImportScreen(),
    ),
    GoRoute(
      path: '/risk',
      builder: (_, _) => const RiskAndFeesScreen(),
    ),
    GoRoute(
      path: '/alerts',
      builder: (_, _) => const AlertsScreen(),
    ),
    GoRoute(
      path: '/support',
      builder: (_, _) => const SupportScreen(),
    ),
    GoRoute(
      path: '/fire-simulator',
      builder: (_, _) => const FireSimulatorScreen(),
    ),
  ],
);

class _MainShellScaffold extends ConsumerWidget {
  final StatefulNavigationShell navigationShell;

  const _MainShellScaffold({required this.navigationShell});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hasLoadedClient = ref.watch(portfolioProvider.select((s) => s.client != null));
    // When no portfolio is unlocked/loaded (e.g. locked encrypted file), prevent bottom
    // tabs from landing on analytics/transaction infinite spinners — redirect back to
    // Dashboard (index 0 recovery view) while still keeping More/Settings (index 3) reachable.
    if (!hasLoadedClient &&
        (navigationShell.currentIndex == 1 || navigationShell.currentIndex == 2)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigationShell.currentIndex == 1 || navigationShell.currentIndex == 2) {
          navigationShell.goBranch(0, initialLocation: true);
        }
      });
    }
    return Scaffold(
      body: navigationShell,
      floatingActionButton: (navigationShell.currentIndex <= 2 && hasLoadedClient)
          ? FloatingActionButton(
              tooltip: l10n.addTransaction,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const TransactionEditorScreen()),
              ),
              child: const Icon(Icons.add_rounded),
            )
          : null,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.7),
              width: 0.7,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: navigationShell.currentIndex,
          onDestinationSelected: (idx) {
            final targetIdx = (!hasLoadedClient && (idx == 1 || idx == 2)) ? 0 : idx;
            navigationShell.goBranch(
              targetIdx,
              initialLocation: targetIdx == navigationShell.currentIndex,
            );
          },
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.space_dashboard_outlined),
              selectedIcon: const Icon(Icons.space_dashboard_rounded),
              label: l10n.navDashboard,
            ),
            NavigationDestination(
              icon: const Icon(Icons.trending_up_rounded),
              selectedIcon: const Icon(Icons.trending_up_rounded),
              label: l10n.navPerformance,
            ),
            NavigationDestination(
              icon: const Icon(Icons.receipt_long_outlined),
              selectedIcon: const Icon(Icons.receipt_long_rounded),
              label: l10n.navTransactions,
            ),
            NavigationDestination(
              icon: const Icon(Icons.apps_rounded),
              selectedIcon: const Icon(Icons.apps_rounded),
              label: l10n.navMore,
            ),
          ],
        ),
      ),
    );
  }
}
