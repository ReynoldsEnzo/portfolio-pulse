import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_gate.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/dividends/dividends_screen.dart';
import 'package:portfolio_pulse/features/holdings/holdings_screen.dart';
import 'package:portfolio_pulse/features/performance/performance_screen.dart';
import 'package:portfolio_pulse/features/taxonomies/taxonomies_screen.dart';
import 'package:portfolio_pulse/features/transactions/transactions_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('de_DE');
  });

  testWidgets('Core Fintech screens render demo portfolio cleanly without errors',
      (WidgetTester tester) async {
    final demoClient = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
    final fakeEntry = PortfolioFileEntry(
      id: 'demo-test',
      name: 'Test Demo',
      localPath: '/tmp/test.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );

    final initialState = PortfolioState(
      isLoading: false,
      client: demoClient,
      activeEntry: fakeEntry,
      entries: [fakeEntry],
      revision: 1,
    );

    Widget wrap(Widget child) {
      return ProviderScope(
        overrides: [
          useIsolateAnalyticsProvider.overrideWithValue(false),
          portfolioProvider.overrideWith((ref) {
            final ctrl = PortfolioController(
              ref.read(storageRepositoryProvider),
              ref.read(liveQuoteServiceProvider),
              ref.read(driveSyncServiceProvider),
              autoInit: false,
            );
            // ignore: invalid_use_of_protected_member
            ctrl.state = initialState;
            return ctrl;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: child,
        ),
      );
    }

    await tester.pumpWidget(wrap(const DashboardScreen()));
    await tester.pump();
    expect(find.text('Patrimoine total'), findsOneWidget);
    expect(find.textContaining('Depuis le '), findsOneWidget);
    expect(find.textContaining('Actifs à risque'), findsOneWidget);
    expect(find.text('TTWROR'), findsOneWidget);

    await tester.pumpWidget(wrap(const HoldingsScreen()));
    await tester.pump();
    expect(find.text('État du patrimoine'), findsOneWidget);

    await tester.pumpWidget(wrap(const PerformanceScreen()));
    await tester.pump();
    expect(find.text('Performance'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Heatmap des rendements mensuels (%)'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Heatmap des rendements mensuels (%)'), findsOneWidget);

    await tester.pumpWidget(wrap(const TransactionsScreen()));
    await tester.pump();
    expect(find.textContaining('Opérations'), findsOneWidget);

    await tester.pumpWidget(wrap(const DividendsScreen()));
    await tester.pump();
    expect(find.text('Dividendes & Revenus'), findsOneWidget);

    await tester.pumpWidget(wrap(const TaxonomiesScreen()));
    await tester.pump();
    expect(find.text('Taxonomies & Rééquilibrage'), findsOneWidget);
  });

  testWidgets('BiometricLockGate blocks UI when enabled and unlocks on success',
      (WidgetTester tester) async {
    bool shouldSucceed = false;
    final fakeBio = _MockBiometricService(
      onAuth: () async => shouldSucceed,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          biometricLockServiceProvider.overrideWithValue(fakeBio),
          appSettingsProvider.overrideWith((ref) {
            final notifier = AppSettingsNotifier();
            // ignore: invalid_use_of_protected_member
            notifier.state = const AppSettingsState(
              biometricLockEnabled: true,
              isLoaded: true,
            );
            return notifier;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const BiometricLockGate(
            child: Scaffold(body: Center(child: Text('SECRET_PORTFOLIO_DATA'))),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Locked initially when auth returns false
    expect(find.text('SECRET_PORTFOLIO_DATA'), findsNothing);
    expect(find.text('Déverrouiller'), findsOneWidget);

    // Retry with auth succeeding
    shouldSucceed = true;
    await tester.tap(find.text('Déverrouiller'));
    await tester.pumpAndSettle();

    expect(find.text('SECRET_PORTFOLIO_DATA'), findsOneWidget);
  });
}

class _MockBiometricService extends BiometricLockService {
  final Future<bool> Function() onAuth;

  _MockBiometricService({required this.onAuth});

  @override
  bool get isPlatformSupported => true;

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<bool> authenticate({String reason = '', bool biometricOnly = false}) => onAuth();
}
