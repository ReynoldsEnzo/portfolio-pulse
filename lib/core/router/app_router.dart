import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../features/accounts/accounts_and_plans_screen.dart';
import '../../features/alerts/alerts_screen.dart';
import '../../features/dashboard/dashboard_screen.dart';
import '../../features/dividends/dividends_screen.dart';
import '../../features/holdings/holdings_screen.dart';
import '../../features/more/more_hub_screen.dart';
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
              path: '/holdings',
              builder: (_, _) => const HoldingsScreen(),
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
      builder: (_, _) => const AccountsAndPlansScreen(),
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
  ],
);

class _MainShellScaffold extends StatelessWidget {
  final StatefulNavigationShell navigationShell;

  const _MainShellScaffold({required this.navigationShell});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: navigationShell,
      floatingActionButton: navigationShell.currentIndex <= 3
          ? FloatingActionButton(
              tooltip: 'Nouvelle opération',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const TransactionEditorScreen()),
              ),
              child: const Icon(Icons.add_rounded),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (idx) => navigationShell.goBranch(
          idx,
          initialLocation: idx == navigationShell.currentIndex,
        ),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.space_dashboard_outlined),
            selectedIcon: Icon(Icons.space_dashboard_rounded),
            label: 'Accueil',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: 'Patrimoine',
          ),
          NavigationDestination(
            icon: Icon(Icons.trending_up_rounded),
            selectedIcon: Icon(Icons.trending_up_rounded),
            label: 'Perf.',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'Opérations',
          ),
          NavigationDestination(
            icon: Icon(Icons.apps_rounded),
            selectedIcon: Icon(Icons.apps_rounded),
            label: 'Plus',
          ),
        ],
      ),
    );
  }
}
