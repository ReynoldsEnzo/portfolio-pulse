import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_gate.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/dividends/dividends_screen.dart';
import 'package:portfolio_pulse/features/holdings/holdings_screen.dart';
import 'package:portfolio_pulse/features/more/more_hub_screen.dart';
import 'package:portfolio_pulse/features/performance/performance_screen.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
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
      AppFormatters.defaultLocale = 'fr_FR';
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
          locale: const Locale('fr'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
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
    expect(find.text('TRI %'), findsOneWidget);
    // Switch dashboard chart to IRR/TRI mode
    await tester.tap(find.text('TRI %'));
    await tester.pump();
    expect(find.text('TRI'), findsOneWidget);

    await tester.pumpWidget(wrap(const HoldingsScreen()));
    await tester.pump();
    expect(find.text('État du patrimoine'), findsOneWidget);

    await tester.pumpWidget(wrap(const PerformanceScreen()));
    await tester.pump();
    expect(find.text('Performance'), findsOneWidget);
    expect(find.text('TRI %'), findsOneWidget);
    await tester.tap(find.text('TRI %'));
    await tester.pump();
    expect(find.text('Évolution du TRI / IRR (%)'), findsOneWidget);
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
          locale: const Locale('fr'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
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

  testWidgets('Full English & German localization renders all core screens with zero French leaks',
      (WidgetTester tester) async {
    final demoClient = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
    final fakeEntry = PortfolioFileEntry(
      id: 'l10n-test',
      name: 'My Portfolio',
      localPath: '/tmp/l10n.portfolio',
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

    Widget wrapLocale(Locale locale, Widget child) {
      AppFormatters.defaultLocale = locale.languageCode == 'en' ? 'en_US' : 'de_DE';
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
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: child,
        ),
      );
    }

    // --- ENGLISH ---
    await tester.pumpWidget(wrapLocale(const Locale('en'), const DashboardScreen()));
    await tester.pump();
    expect(find.text('Total Wealth'), findsOneWidget);
    expect(find.textContaining('Risk Assets'), findsOneWidget);
    expect(find.text('1Y'), findsOneWidget);
    expect(find.text('Patrimoine total'), findsNothing);
    expect(find.text('1A'), findsNothing);

    await tester.pumpWidget(wrapLocale(const Locale('en'), const MoreHubScreen()));
    await tester.pump();
    expect(find.text('Tools & Analytics'), findsOneWidget);
    expect(find.text('Outils & Analyses'), findsNothing);

    await tester.pumpWidget(wrapLocale(const Locale('en'), const SettingsAndSyncScreen()));
    await tester.pump();
    expect(find.text('Settings'), findsOneWidget);
    expect(
      find.text('Check for Updates'),
      SettingsAndSyncScreen.isFossBuild ? findsNothing : findsOneWidget,
    );
    if (SettingsAndSyncScreen.isFossBuild) {
      expect(find.text('Google Drive Sync'), findsNothing);
    }
    expect(find.text('Encrypt AES-256 + Protobuf'), findsOneWidget);
    expect(find.text('Paramètres'), findsNothing);
    expect(find.text('Chiffrer AES-256 + Protobuf'), findsNothing);

    // --- GERMAN ---
    await tester.pumpWidget(wrapLocale(const Locale('de'), const DashboardScreen()));
    await tester.pump();
    expect(find.text('Gesamtvermögen'), findsOneWidget);
    expect(find.textContaining('Wertpapiere'), findsWidgets);
    expect(find.text('1J'), findsOneWidget);
    expect(find.text('Patrimoine total'), findsNothing);

    await tester.pumpWidget(wrapLocale(const Locale('de'), const SettingsAndSyncScreen()));
    await tester.pump();
    expect(find.text('Einstellungen'), findsOneWidget);
    expect(
      find.text('Nach Updates suchen'),
      SettingsAndSyncScreen.isFossBuild ? findsNothing : findsOneWidget,
    );
    if (SettingsAndSyncScreen.isFossBuild) {
      expect(find.text('Google Drive Sync'), findsNothing);
    }
    expect(find.text('AES-256 + Protobuf verschlüsseln'), findsOneWidget);

    // Restore default international English fallback
    AppFormatters.defaultLocale = 'en_US';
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
