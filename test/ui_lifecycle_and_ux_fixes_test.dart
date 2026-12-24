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
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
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
    final port = Portfolio(name: 'PEA');
    final client = PortfolioClient(
      baseCurrency: 'EUR',
      accounts: [Account(name: 'Cash')],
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

    // 2. Simulate SAF write failure -> must catch exception, show SnackBar, and rollback pendingSec!
    storage.failNextSave = true;
    final saveBtn = find.text('Ajouter dans .portfolio');
    await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(client.securities.any((s) => s.uuid == pendingSec.uuid), isFalse);

    // Wait for SnackBar to dismiss so it doesn't obscure the save button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 3. Double-tap on save while slow write is in progress -> must save only ONCE!
    storage.saveCalls = 0;
    port.transactions.clear();
    storage.saveDelay = const Duration(milliseconds: 150);
    await tester.tap(saveBtn);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tap(saveBtn, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(storage.saveCalls, 1);
    expect(port.transactions.length, 1);
    expect(client.securities.any((s) => s.uuid == pendingSec.uuid), isTrue);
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
