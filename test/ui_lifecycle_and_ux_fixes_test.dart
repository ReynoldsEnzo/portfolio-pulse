import 'dart:convert';
import 'dart:io';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/features/accounts/accounts_and_plans_screen.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/performance/performance_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeStorageRepository extends PortfolioStorageRepository {
  int saveCalls = 0;
  bool failNextSave = false;
  Duration saveDelay = Duration.zero;

  _FakeStorageRepository() : super();

  @override
  Future<PortfolioFileEntry> saveClient(
    PortfolioFileEntry entry,
    PortfolioClient client, {
    String? password,
    bool markUnsynced = true,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) async {
    saveCalls++;
    if (saveDelay > Duration.zero) {
      await Future<void>.delayed(saveDelay);
    }
    if (failNextSave) {
      failNextSave = false;
      throw const FileSystemException('Simulated SAF write error');
    }
    return entry.copyWith(lastModifiedLocal: DateTime.now());
  }
}

class _TestPortfolioController extends PortfolioController {
  _TestPortfolioController(
    super.storage,
    super.quotes,
    super.drive,
    PortfolioState initial,
  ) : super(autoInit: false) {
    // ignore: invalid_use_of_protected_member
    state = initial;
  }

  void setTestState(PortfolioState next) {
    // ignore: invalid_use_of_protected_member
    state = next;
  }
}

Widget _wrapWithProviders(
  Widget child, {
  required _TestPortfolioController controller,
  required _FakeStorageRepository storage,
}) {
  AppFormatters.defaultLocale = 'fr_FR';
  return ProviderScope(
    overrides: [
      useIsolateAnalyticsProvider.overrideWithValue(false),
      storageRepositoryProvider.overrideWithValue(storage),
      portfolioProvider.overrideWith((_) => controller),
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

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('en_US');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'PerformanceScreen does not crash when selected benchmark disappears on portfolio switch',
      (WidgetTester tester) async {
    final clientA = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
    final entryA = PortfolioFileEntry(
      id: 'port-a',
      name: 'Portfolio A',
      localPath: '/tmp/a.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final clientB = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [Account(name: 'Cash B')],
      portfolios: [Portfolio(name: 'Depot B')],
      securities: [Security(name: 'Other Sec B', currencyCode: 'EUR')],
    );
    final entryB = PortfolioFileEntry(
      id: 'port-b',
      name: 'Portfolio B',
      localPath: '/tmp/b.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );

    final storage = _FakeStorageRepository();
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: clientA,
        activeEntry: entryA,
        entries: [entryA, entryB],
        revision: 1,
      ),
    );

    await tester.pumpWidget(
      _wrapWithProviders(const PerformanceScreen(), controller: ctrl, storage: storage),
    );
    await tester.pumpAndSettle();

    // Select the first security of Portfolio A as benchmark.
    final firstSecName = clientA.securities.first.name;
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(firstSecName).last);
    await tester.pumpAndSettle();

    // Switch to Portfolio B where that security UUID does not exist.
    ctrl.setTestState(
      PortfolioState(
        isLoading: false,
        client: clientB,
        activeEntry: entryB,
        entries: [entryA, entryB],
        revision: 2,
      ),
    );
    await tester.pumpAndSettle();

    // Must not throw AssertionError and must render cleanly.
    expect(tester.takeException(), isNull);
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
  });

  testWidgets(
      'showSecurityEditorDialog disposes TextEditingControllers safely after pop animation',
      (WidgetTester tester) async {
    final client = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
    final entry = PortfolioFileEntry(
      id: 'sec-test',
      name: 'Sec Test',
      localPath: '/tmp/sec.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final storage = _FakeStorageRepository();
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: [entry],
        revision: 1,
      ),
    );

    await tester.pumpWidget(
      _wrapWithProviders(
        Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showSecurityEditorDialog(context, ref),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
        controller: ctrl,
        storage: storage,
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'New Test ETF');
    await tester.tap(find.byType(FilledButton));
    // Pump mid-animation frames (50ms, 100ms) where premature dispose would crash!
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(client.securities.any((s) => s.name == 'New Test ETF'), isTrue);
    expect(storage.saveCalls, 1);
  });

  testWidgets(
      'TransactionEditorScreen prevents double-tap duplicate, catches SAF errors, and avoids orphan PDF security',
      (WidgetTester tester) async {
    final existingSec = Security(name: 'Existing ETF', currencyCode: 'EUR');
    existingSec.upsertPrice(DateTime(2026, 6, 15), 100.0);
    final acc = Account(name: 'Cash');
    final port = Portfolio(name: 'PEA');
    final client = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [acc],
      portfolios: [port],
      securities: [existingSec],
    );
    final entry = PortfolioFileEntry(
      id: 'tx-test',
      name: 'Tx Test',
      localPath: '/tmp/tx.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final storage = _FakeStorageRepository();
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: [entry],
        revision: 1,
      ),
    );

    final pendingSec = Security(
      name: 'PDF Pending ETF',
      isin: 'IE00B4L5Y983',
      currencyCode: 'EUR',
    );
    final parsed = ParsedBrokerTransaction(
      brokerName: 'Trade Republic',
      mode: ParsedBrokerMode.buy,
      date: DateTime(2026, 6, 15),
      isin: 'IE00B4L5Y983',
      securityNameHint: 'PDF Pending ETF',
      shares: 2.0,
      unitPrice: 50.0,
      totalAmount: 101.0,
      fees: 1.0,
      taxes: 0.0,
      currencyCode: 'EUR',
      rawExcerpt: 'Trade Republic Buy IE00B4L5Y983',
    );

    // 1. Open editor with pendingNewSecurity -> must NOT persist or add before save!
    await tester.pumpWidget(
      _wrapWithProviders(
        TransactionEditorScreen(
          preselectedSecurityUuid: pendingSec.uuid,
          prefilledFromPdf: parsed,
          pendingNewSecurity: pendingSec,
        ),
        controller: ctrl,
        storage: storage,
      ),
    );
    await tester.pumpAndSettle();
    expect(client.securities.any((s) => s.uuid == pendingSec.uuid), isFalse);
    expect(storage.saveCalls, 0);

    // 2. Simulate SAF write failure -> must catch exception, show SnackBar, and rollback
    //    pendingSec AND both portfolio/account transactions (no dangling tx in memory)!
    storage.failNextSave = true;
    final saveBtn = find.text('Ajouter dans .portfolio');
    await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(client.securities.any((s) => s.uuid == pendingSec.uuid), isFalse);
    expect(port.transactions, isEmpty);
    expect(acc.transactions, isEmpty);

    // Wait for SnackBar to dismiss so it doesn't obscure the save button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 3. Retry with double-tap while slow write is in progress -> must save only ONCE
    //    and leave exactly 1 portfolio tx + 1 linked account tx (no duplicate)!
    storage.saveCalls = 0;
    storage.saveDelay = const Duration(milliseconds: 150);
    await tester.tap(saveBtn);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tap(saveBtn, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(storage.saveCalls, 1);
    expect(port.transactions.length, 1);
    expect(acc.transactions.length, 1);
    expect(port.transactions.single.securityUuid, pendingSec.uuid);
    expect(client.securities.any((s) => s.uuid == pendingSec.uuid), isTrue);
  });

  testWidgets(
      'TransactionEditorScreen rolls back dividend account transaction and pending PDF security on save error',
      (WidgetTester tester) async {
    final acc = Account(name: 'Cash');
    final port = Portfolio(name: 'PEA');
    final client = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [acc],
      portfolios: [port],
      securities: [],
    );
    final entry = PortfolioFileEntry(
      id: 'tx-div-test',
      name: 'Tx Div Test',
      localPath: '/tmp/tx_div.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final storage = _FakeStorageRepository();
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: [entry],
        revision: 1,
      ),
    );

    final pendingSec = Security(
      name: 'PDF Dividend Stock',
      isin: 'US0378331005',
      currencyCode: 'EUR',
    );
    final parsed = ParsedBrokerTransaction(
      brokerName: 'Trade Republic',
      mode: ParsedBrokerMode.dividend,
      date: DateTime(2026, 6, 15),
      isin: 'US0378331005',
      securityNameHint: 'PDF Dividend Stock',
      shares: 0.0,
      unitPrice: 0.0,
      totalAmount: 25.0,
      fees: 0.0,
      taxes: 3.75,
      currencyCode: 'EUR',
      rawExcerpt: 'Trade Republic Dividend US0378331005',
    );

    await tester.pumpWidget(
      _wrapWithProviders(
        TransactionEditorScreen(
          preselectedSecurityUuid: pendingSec.uuid,
          prefilledFromPdf: parsed,
          pendingNewSecurity: pendingSec,
        ),
        controller: ctrl,
        storage: storage,
      ),
    );
    await tester.pumpAndSettle();

    // Failed save must roll back both pendingSec and the uncommitted dividend transaction.
    storage.failNextSave = true;
    final saveBtn = find.text('Ajouter dans .portfolio');
    await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(saveBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(client.securities, isEmpty);
    expect(acc.transactions, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Retrying succeeds with exactly one dividend transaction and one security.
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(client.securities.length, 1);
    expect(client.securities.single.uuid, pendingSec.uuid);
    expect(acc.transactions.length, 1);
    expect(acc.transactions.single.securityUuid, pendingSec.uuid);
  });

  testWidgets('AlertsScreen requires confirmation before executing a DCA plan',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final sec = Security(name: 'World ETF', currencyCode: 'EUR');
    sec.upsertPrice(DateTime(2026, 6, 15), 100.0);
    final acc = Account(name: 'Cash');
    final port = Portfolio(name: 'PEA');
    final plan = InvestmentPlan(
      name: 'Monthly MSCI',
      securityUuid: sec.uuid,
      portfolioUuid: port.uuid,
      accountUuid: acc.uuid,
      startDate: DateTime(2026, 1, 1),
      intervalMonths: 1,
      amountRaw: PpScale.doubleToAmount(200),
    );
    final client = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [acc],
      portfolios: [port],
      securities: [sec],
      plans: [plan],
    );
    final entry = PortfolioFileEntry(
      id: 'alerts-test',
      name: 'Alerts Test',
      localPath: '/tmp/alerts.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final storage = _FakeStorageRepository();
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: [entry],
        revision: 1,
      ),
    );

    await tester.pumpWidget(
      _wrapWithProviders(const AlertsScreen(), controller: ctrl, storage: storage),
    );
    await tester.pumpAndSettle();

    // Tapping Execute opens confirmation dialog instead of executing immediately.
    await tester.tap(find.byType(FilledButton).first);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(port.transactions.length, 0);

    // Cancelling does not execute.
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    expect(port.transactions.length, 0);

    // Confirming executes exactly once.
    await tester.tap(find.byType(FilledButton).first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)),
    );
    await tester.pumpAndSettle();
    expect(port.transactions.length, 1);
    expect(storage.saveCalls, 1);
  });

  testWidgets('AlertsScreen formats DCA confirmation amount with account currency instead of baseCurrency',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final sec = Security(name: 'US Tech ETF', currencyCode: 'USD');
    sec.upsertPrice(DateTime(2026, 6, 15), 100.0);
    final usdAcc = Account(name: 'USD Cash', currencyCode: 'USD');
    final port = Portfolio(name: 'US Depot', referenceAccountUuid: usdAcc.uuid);
    final plan = InvestmentPlan(
      name: 'Monthly US Tech',
      securityUuid: sec.uuid,
      portfolioUuid: port.uuid,
      accountUuid: usdAcc.uuid,
      startDate: DateTime(2026, 1, 1),
      intervalMonths: 1,
      amountRaw: PpScale.doubleToAmount(250),
    );
    final client = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [usdAcc],
      portfolios: [port],
      securities: [sec],
      plans: [plan],
    );
    final entry = PortfolioFileEntry(
      id: 'alerts-curr-test',
      name: 'Alerts Curr Test',
      localPath: '/tmp/alerts_curr.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final storage = _FakeStorageRepository();
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: [entry],
        revision: 1,
      ),
    );

    await tester.pumpWidget(
      _wrapWithProviders(const AlertsScreen(), controller: ctrl, storage: storage),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FilledButton).first);
    await tester.pumpAndSettle();

    final expectedUsd = AppFormatters.currency(250, currencyCode: 'USD');
    final unexpectedEur = AppFormatters.currency(250, currencyCode: 'EUR');
    expect(find.textContaining(expectedUsd), findsOneWidget);
    expect(find.textContaining(unexpectedEur), findsNothing);
  });

  testWidgets(
      'AccountsAndPlansScreen _PlansTab requires confirmation, locks against double-tap, catches errors, and uses account currency',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final sec = Security(name: 'S&P 500 ETF', currencyCode: 'USD');
    sec.upsertPrice(DateTime(2026, 6, 15), 100.0);
    final usdAcc = Account(name: 'USD Cash', currencyCode: 'USD');
    final port = Portfolio(name: 'US Depot', referenceAccountUuid: usdAcc.uuid);
    final plan = InvestmentPlan(
      name: 'Monthly S&P',
      securityUuid: sec.uuid,
      portfolioUuid: port.uuid,
      accountUuid: usdAcc.uuid,
      startDate: DateTime(2026, 1, 1),
      intervalMonths: 1,
      amountRaw: PpScale.doubleToAmount(300),
    );
    final client = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [usdAcc],
      portfolios: [port],
      securities: [sec],
      plans: [plan],
    );
    final entry = PortfolioFileEntry(
      id: 'plans-tab-test',
      name: 'Plans Tab Test',
      localPath: '/tmp/plans_tab.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final storage = _FakeStorageRepository();
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: [entry],
        revision: 1,
      ),
    );

    await tester.pumpWidget(
      _wrapWithProviders(
        const AccountsAndPlansScreen(initialTab: 2),
        controller: ctrl,
        storage: storage,
      ),
    );
    await tester.pumpAndSettle();

    // Formats plan amount with account currency (USD), not baseCurrency (EUR)
    final expectedUsd = AppFormatters.currency(300, currencyCode: 'USD');
    final unexpectedEur = AppFormatters.currency(300, currencyCode: 'EUR');
    expect(find.textContaining(expectedUsd), findsOneWidget);
    expect(find.textContaining(unexpectedEur), findsNothing);

    // 1. Tapping Execute opens confirmation dialog instead of executing immediately
    await tester.tap(find.text('Exécuter'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(port.transactions, isEmpty);

    // 2. Cancelling does not execute
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton)));
    await tester.pumpAndSettle();
    expect(port.transactions, isEmpty);
    expect(storage.saveCalls, 0);

    // 3. Simulated SAF write failure is caught cleanly and shown in a SnackBar
    storage.failNextSave = true;
    await tester.tap(find.text('Exécuter'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsOneWidget);

    // Dismiss snackbar and reset transactions for slow double-tap lock test
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    port.transactions.clear();
    storage.saveCalls = 0;

    // 4. Slow save disables button & prevents concurrent re-execution
    storage.saveDelay = const Duration(milliseconds: 150);
    await tester.tap(find.text('Exécuter'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.text('Exécuter'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(port.transactions, hasLength(1));
    expect(storage.saveCalls, 1);
  });

  testWidgets('DashboardScreen quick DCA catches executeInvestmentPlanNow errors cleanly',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final sec = Security(name: 'World ETF', currencyCode: 'EUR');
    sec.upsertPrice(DateTime(2026, 6, 15), 100.0);
    final acc = Account(name: 'Cash', currencyCode: 'EUR');
    final port = Portfolio(name: 'PEA', referenceAccountUuid: acc.uuid);
    final plan = InvestmentPlan(
      name: 'Quick DCA Plan',
      securityUuid: sec.uuid,
      portfolioUuid: port.uuid,
      accountUuid: acc.uuid,
      startDate: DateTime(2026, 1, 1),
      intervalMonths: 1,
      amountRaw: PpScale.doubleToAmount(150),
    );
    final client = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [acc],
      portfolios: [port],
      securities: [sec],
      plans: [plan],
    );
    final entry = PortfolioFileEntry(
      id: 'dash-dca-err',
      name: 'Dash DCA Test',
      localPath: '/tmp/dash_dca.portfolio',
      format: PortfolioFileFormat.zip,
      lastModifiedLocal: DateTime(2026, 6, 15),
    );
    final storage = _FakeStorageRepository()..failNextSave = true;
    final ctrl = _TestPortfolioController(
      storage,
      LiveQuoteService(),
      GoogleDriveSyncService(),
      PortfolioState(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: [entry],
        revision: 1,
      ),
    );

    await tester.pumpWidget(
      _wrapWithProviders(const DashboardScreen(), controller: ctrl, storage: storage),
    );
    await tester.pumpAndSettle();

    // Open Quick DCA sheet via bolt icon
    await tester.tap(find.byIcon(Icons.bolt_rounded));
    await tester.pumpAndSettle();

    // Tap the plan tile to open confirmation dialog
    await tester.tap(find.text('Quick DCA Plan'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    // Confirm buy -> simulated SAF error must be caught cleanly and shown in SnackBar
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  test('PriceAlertsNotifier does not clobber pre-existing alerts when addRule races with _load',
      () async {
    final existingRule = PriceAlertRule(
      id: 'rule-existing',
      securityUuid: 'sec-1',
      targetPrice: 150.0,
      triggerAbove: true,
    );
    SharedPreferences.setMockInitialValues({
      'pp_price_alerts_v1': jsonEncode([existingRule.toJson()]),
    });

    final notifier = PriceAlertsNotifier();
    final newRule = PriceAlertRule(
      id: 'rule-new',
      securityUuid: 'sec-2',
      targetPrice: 90.0,
      triggerAbove: false,
    );

    // Immediately call addRule without waiting for constructor's _load().
    await notifier.addRule(newRule);

    expect(notifier.state.map((r) => r.id).toList(), ['rule-existing', 'rule-new']);
    notifier.dispose();
  });
}
