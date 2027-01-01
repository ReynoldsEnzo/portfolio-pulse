import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('1. Cross-Currency Trade Editor & GROSS_VALUE Integrity', () {
    Widget wrapEditor({
      required PortfolioStorageRepository repo,
      required PortfolioController controller,
      UnifiedTransaction? existing,
      String? preselectedSecurityUuid,
    }) {
      AppFormatters.defaultLocale = 'en_US';
      return ProviderScope(
        overrides: [
          useIsolateAnalyticsProvider.overrideWithValue(false),
          storageRepositoryProvider.overrideWithValue(repo),
          portfolioProvider.overrideWith((_) => controller),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: TransactionEditorScreen(
            existing: existing,
            preselectedSecurityUuid: preselectedSecurityUuid,
          ),
        ),
      );
    }

    Future<({Directory tempDir, PortfolioStorageRepository repo, PortfolioController ctrl})>
        setupController(WidgetTester tester, PortfolioClient client) async {
      SharedPreferences.setMockInitialValues({});
      late Directory tempDir;
      late PortfolioStorageRepository repo;
      late PortfolioController ctrl;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('pp_tx_editor_fx_');
        repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
        await repo.importBytes(displayName: 'FX Trade Test', bytes: bytes);
        ctrl = PortfolioController(
          storage: repo,
          autoInit: false,
        );
        await ctrl.initialize();
        // Copy test exchange rates onto loaded client (XML codec doesn't persist exchangeRates)
        for (final entry in client.exchangeRates.entries) {
          for (final rateEntry in entry.value.entries) {
            ctrl.currentTestState.client!.setExchangeRate(entry.key, rateEntry.key, rateEntry.value);
          }
        }
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });
      return (tempDir: tempDir, repo: repo, ctrl: ctrl);
    }

    Future<void> tapAndAwaitRevision(
      WidgetTester tester,
      PortfolioController ctrl,
      Finder target,
    ) async {
      final startRevision = ctrl.currentTestState.revision;
      final completed = Completer<void>();
      final removeListener = ctrl.addListener(
        (s) {
          if (s.revision > startRevision && !completed.isCompleted) {
            completed.complete();
          }
        },
        fireImmediately: false,
      );
      try {
        await tester.tap(target);
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!completed.isCompleted) {
          if (DateTime.now().isAfter(deadline)) {
            throw TimeoutException('Timed out waiting for PortfolioController revision increment');
          }
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }
      } finally {
        removeListener();
      }
    }

    testWidgets(
      'Buying a USD stock from a EUR account converts USD price to EUR and saves GROSS_VALUE FX unit',
      (WidgetTester tester) async {
        final eurAcc = Account(uuid: 'acc-eur', name: 'EUR Cash', currencyCode: 'EUR');
        final port = Portfolio(uuid: 'port-1', name: 'Main', referenceAccountUuid: eurAcc.uuid);
        final usdSec = Security(
          uuid: 'sec-aapl',
          name: 'Apple Inc.',
          currencyCode: 'USD',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 110.0)],
        );
        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [eurAcc],
          portfolios: [port],
          securities: [usdSec],
          exchangeRates: {
            'EUR/USD': {DateTime(2026, 1, 1): 1.10},
          },
        );

        final env = await setupController(tester, client);

        await tester.pumpWidget(
          wrapEditor(
            repo: env.repo,
            controller: env.ctrl,
            preselectedSecurityUuid: usdSec.uuid,
          ),
        );
        await tester.pumpAndSettle();

        // Enter 10 shares and 5 EUR fees:
        // 10 * 110 USD = 1100 USD -> / 1.10 = 1000.00 EUR gross + 5.00 EUR fees = 1005.00 EUR
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), '10'); // shares
        await tester.enterText(fields.at(3), '5'); // fees
        await tester.pump();

        final amountField = tester.widget<TextFormField>(fields.at(2));
        expect(amountField.controller!.text, '1005.00');

        final saveBtn = find.text('Add to .portfolio');
        await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tapAndAwaitRevision(tester, env.ctrl, saveBtn);

        final livePort = env.ctrl.currentTestState.client!.findPortfolioByUuid('port-1')!;
        expect(livePort.transactions, hasLength(1));
        final savedTx = livePort.transactions.single;
        expect(savedTx.currencyCode, 'EUR');
        expect(savedTx.amount, closeTo(1005.0, 1e-6));
        expect(savedTx.fees, closeTo(5.0, 1e-6));
        expect(savedTx.shares, closeTo(10.0, 1e-6));

        final grossUnits =
            savedTx.units.where((u) => u.type == TransactionUnitType.grossValue).toList();
        expect(grossUnits, hasLength(1));
        expect(grossUnits.single.currencyCode, 'EUR');
        expect(grossUnits.single.amount, closeTo(1000.0, 1e-2));
        expect(grossUnits.single.forexCurrencyCode, 'USD');
        expect(grossUnits.single.forexAmount, closeTo(1100.0, 1e-2));
        expect(grossUnits.single.exchangeRate, closeTo(1000.0 / 1100.0, 1e-5));
      },
    );

    testWidgets(
      'Editing an existing foreign trade updates GROSS_VALUE instead of copying stale amounts verbatim',
      (WidgetTester tester) async {
        final eurAcc = Account(uuid: 'acc-eur', name: 'EUR Cash', currencyCode: 'EUR');
        final port = Portfolio(uuid: 'port-1', name: 'Main', referenceAccountUuid: eurAcc.uuid);
        final usdSec = Security(
          uuid: 'sec-aapl',
          name: 'Apple Inc.',
          currencyCode: 'USD',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 2, 10), price: 540.0)],
        );
        final origTx = PortfolioTransaction(
          uuid: 'tx-fx-edit',
          date: DateTime(2026, 2, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(2.0),
          type: PortfolioTransactionType.buy,
          securityUuid: usdSec.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(998.0),
              forexCurrencyCode: 'USD',
              forexAmountRaw: PpScale.doubleToAmount(1080.0),
              exchangeRate: 998.0 / 1080.0,
            ),
            TransactionUnit(
              type: TransactionUnitType.fee,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(2.0),
            ),
          ],
        );
        port.transactions.add(origTx);
        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [eurAcc],
          portfolios: [port],
          securities: [usdSec],
          exchangeRates: {
            'EUR/USD': {DateTime(2026, 2, 10): 1.08},
          },
        );

        final env = await setupController(tester, client);
        final liveClient = env.ctrl.currentTestState.client!;
        final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(liveClient);
        final existingUnified = unified.firstWhere((u) => u.portfolioTx?.uuid == 'tx-fx-edit');

        await tester.pumpWidget(
          wrapEditor(
            repo: env.repo,
            controller: env.ctrl,
            existing: existingUnified,
          ),
        );
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        // Unit price must be initialized in USD (1080 / 2 = 540.00), NOT EUR (499.00)
        final priceField = tester.widget<TextFormField>(fields.at(1));
        expect(priceField.controller!.text, '540.00');

        // Edit shares from 2 -> 4 (gross doubles: 998 -> 1996 EUR, 1080 -> 2160 USD; total = 1998 EUR)
        await tester.enterText(fields.at(0), '4');
        await tester.pump();
        final amountField = tester.widget<TextFormField>(fields.at(2));
        expect(amountField.controller!.text, '1998.00');

        final saveBtn = find.text('Save Changes');
        await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tapAndAwaitRevision(tester, env.ctrl, saveBtn);

        final updatedTx = env.ctrl.currentTestState.client!
            .findPortfolioByUuid('port-1')!
            .transactions
            .single;
        expect(updatedTx.amount, closeTo(1998.0, 1e-6));
        expect(updatedTx.shares, closeTo(4.0, 1e-6));
        final grossUnits =
            updatedTx.units.where((u) => u.type == TransactionUnitType.grossValue).toList();
        expect(grossUnits, hasLength(1));
        expect(grossUnits.single.amount, closeTo(1996.0, 1e-2));
        expect(grossUnits.single.forexAmount, closeTo(2160.0, 1e-2));
        expect(grossUnits.single.exchangeRate, closeTo(1996.0 / 2160.0, 1e-5));
      },
    );

    testWidgets(
      'Direct addBuyOrSell edit recomputes GROSS_VALUE on changed amount and drops it when same currency',
      (WidgetTester tester) async {
        final eurAcc = Account(uuid: 'acc-eur', name: 'EUR Cash', currencyCode: 'EUR');
        final usdAcc = Account(uuid: 'acc-usd', name: 'USD Cash', currencyCode: 'USD');
        final port = Portfolio(uuid: 'port-1', name: 'Main');
        final usdSec = Security(uuid: 'sec-usd', name: 'US Stock', currencyCode: 'USD');
        final origTx = PortfolioTransaction(
          uuid: 'tx-direct',
          date: DateTime(2026, 3, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.buy,
          securityUuid: usdSec.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(1000.0),
              forexCurrencyCode: 'USD',
              forexAmountRaw: PpScale.doubleToAmount(1100.0),
              exchangeRate: 1000.0 / 1100.0,
            ),
          ],
        );
        port.transactions.add(origTx);
        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [eurAcc, usdAcc],
          portfolios: [port],
          securities: [usdSec],
          exchangeRates: {
            'EUR/USD': {DateTime(2026, 3, 1): 1.10},
          },
        );

        final env = await setupController(tester, client);
        final liveClient = env.ctrl.currentTestState.client!;
        final livePort = liveClient.findPortfolioByUuid('port-1')!;
        final liveEurAcc = liveClient.findAccountByUuid('acc-eur')!;
        final liveUsdAcc = liveClient.findAccountByUuid('acc-usd')!;
        final liveSec = liveClient.findSecurityByUuid('sec-usd')!;

        final crud = PortfolioCrudService(env.ctrl.mutateClient);
        await tester.runAsync(() async {
          // 1. Edit amount from 1000 EUR to 2000 EUR without explicitForexGrossAmount
          await crud.addBuyOrSell(
            portfolioUuid: livePort.uuid,
            accountUuid: liveEurAcc.uuid,
            securityUuid: liveSec.uuid,
            date: DateTime(2026, 3, 1),
            type: PortfolioTransactionType.buy,
            shares: 20.0,
            totalAmount: 2000.0,
            currencyCode: 'EUR',
            existingTxUuid: livePort.transactions.single.uuid,
          );
        });

        var tx = livePort.transactions.single;
        var grossUnits = tx.units.where((u) => u.type == TransactionUnitType.grossValue).toList();
        expect(grossUnits, hasLength(1));
        expect(grossUnits.single.amount, closeTo(2000.0, 1e-2));
        expect(grossUnits.single.forexAmount, closeTo(2200.0, 1e-2));

        await tester.runAsync(() async {
          // 2. Switch to USD account (same currency as security) -> stale GROSS_VALUE dropped
          await crud.addBuyOrSell(
            portfolioUuid: livePort.uuid,
            accountUuid: liveUsdAcc.uuid,
            securityUuid: liveSec.uuid,
            date: DateTime(2026, 3, 1),
            type: PortfolioTransactionType.buy,
            shares: 20.0,
            totalAmount: 2200.0,
            currencyCode: 'USD',
            existingTxUuid: tx.uuid,
          );
        });

        tx = livePort.transactions.single;
        expect(tx.units.where((u) => u.type == TransactionUnitType.grossValue), isEmpty);

        // 3. Negative fees/taxes rejected defensively
        await expectLater(
          () => crud.addBuyOrSell(
            portfolioUuid: livePort.uuid,
            accountUuid: liveUsdAcc.uuid,
            securityUuid: liveSec.uuid,
            date: DateTime(2026, 3, 1),
            type: PortfolioTransactionType.buy,
            shares: 1.0,
            totalAmount: 100.0,
            currencyCode: 'USD',
            fees: -5.0,
          ),
          throwsArgumentError,
        );
      },
    );

    testWidgets(
      'Sub-cent prices (0.0042) are preserved, Buy->Sell recalculates total, Buy->Dividend drops hidden shares, pre-1990 date picker does not crash, and negative fees/taxes fail validation',
      (WidgetTester tester) async {
        final eurAcc = Account(uuid: 'acc-eur', name: 'EUR Cash', currencyCode: 'EUR');
        final port = Portfolio(uuid: 'port-1', name: 'Main');
        final pennySec = Security(
          uuid: 'sec-penny',
          name: 'Micro Token',
          currencyCode: 'EUR',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 0.0042)],
        );
        final oldTx = PortfolioTransaction(
          uuid: 'tx-1985',
          date: DateTime(1985, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(42.0),
          sharesRaw: PpScale.doubleToShares(10000.0),
          type: PortfolioTransactionType.buy,
          securityUuid: pennySec.uuid,
        );
        port.transactions.add(oldTx);
        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [eurAcc],
          portfolios: [port],
          securities: [pennySec],
        );

        final env = await setupController(tester, client);
        final liveClient = env.ctrl.currentTestState.client!;
        final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(liveClient);
        final oldUnified = unified.firstWhere((u) => u.portfolioTx?.uuid == 'tx-1985');

        await tester.pumpWidget(
          wrapEditor(
            repo: env.repo,
            controller: env.ctrl,
            existing: oldUnified,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Sub-cent price 0.0042 must NOT be truncated to "0.00"
        final fields = find.byType(TextFormField);
        expect(tester.widget<TextFormField>(fields.at(1)).controller!.text, '0.0042');

        // 2. Pre-1990 date picker opens without AssertionError
        await tester.tap(find.byIcon(Icons.calendar_today_rounded));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // 3. Switching Buy -> Sell recalculates total (gross - fees - taxes)
        await tester.enterText(fields.at(3), '5'); // fees = 5
        await tester.enterText(fields.at(4), '2'); // taxes = 2
        await tester.pump();
        expect(tester.widget<TextFormField>(fields.at(2)).controller!.text, '49.00'); // 42 + 5 + 2

        await tester.scrollUntilVisible(
          find.text('Buy'),
          -250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Buy'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buy'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sell').last);
        await tester.pumpAndSettle();
        expect(tester.widget<TextFormField>(fields.at(2)).controller!.text, '35.00'); // 42 - 5 - 2

        // 4. Negative fees fail validation and block save
        await tester.enterText(fields.at(3), '-5');
        await tester.pump();
        final saveBtn = find.text('Save Changes');
        await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(find.text('Invalid amount'), findsOneWidget);
        // Transaction must still be unchanged
        expect(liveClient.findPortfolioByUuid('port-1')!.transactions.single.amount, closeTo(42.0, 1e-6));

        // 5. Fix fees, switch Sell -> Dividend -> hidden _sharesCtrl (10000) must NOT attach!
        await tester.enterText(fields.at(3), '0');
        await tester.enterText(fields.at(4), '1.50');
        await tester.pump();
        await tester.scrollUntilVisible(
          find.text('Sell'),
          -250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Sell'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sell'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Dividend').last);
        await tester.pumpAndSettle();

        // In Dividend mode, fields are [amount, fees, taxes, note]
        final divFields = find.byType(TextFormField);
        await tester.enterText(divFields.at(0), '1 234,56'); // FR format test too!
        await tester.pump();

        await tester.scrollUntilVisible(saveBtn, 250, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tapAndAwaitRevision(tester, env.ctrl, saveBtn);

        final accTxs = env.ctrl.currentTestState.client!.findAccountByUuid('acc-eur')!.transactions;
        expect(accTxs, hasLength(1));
        expect(accTxs.single.type, AccountTransactionType.dividends);
        expect(accTxs.single.shares, 0.0); // Hidden 10000 shares NOT attached!
        expect(accTxs.single.amount, closeTo(1234.56, 1e-6));
        expect(accTxs.single.taxes, closeTo(1.50, 1e-6));
      },
    );
  });

  group('2. European/International Number Parsing & Dialog Validation', () {
    test('AppFormatters.parseNumber parses DE, EN, FR, CH, and sub-cent formats and rejects invalid input', () {
      AppFormatters.defaultLocale = 'de_DE';
      expect(AppFormatters.parseNumber('1.234,56'), closeTo(1234.56, 1e-9));
      expect(AppFormatters.parseNumber('1.500,00'), closeTo(1500.0, 1e-9));
      expect(AppFormatters.parseNumber('1.234.567,89'), closeTo(1234567.89, 1e-9));
      expect(AppFormatters.parseNumber('-1.234,56'), closeTo(-1234.56, 1e-9));
      expect(AppFormatters.parseNumber('1,234.56'), closeTo(1234.56, 1e-9));
      expect(AppFormatters.parseNumber('1,500.00'), closeTo(1500.0, 1e-9));
      expect(AppFormatters.parseNumber('1 234,56'), closeTo(1234.56, 1e-9));
      expect(AppFormatters.parseNumber('1\u00A0234,56'), closeTo(1234.56, 1e-9));
      expect(AppFormatters.parseNumber('1\u202F234,56'), closeTo(1234.56, 1e-9));
      expect(AppFormatters.parseNumber('1 500'), closeTo(1500.0, 1e-9));
      expect(AppFormatters.parseNumber("1'234.56"), closeTo(1234.56, 1e-9));
      expect(AppFormatters.parseNumber('1’234,56'), closeTo(1234.56, 1e-9));
      expect(AppFormatters.parseNumber('0.0042'), closeTo(0.0042, 1e-9));
      expect(AppFormatters.parseNumber('0,0042'), closeTo(0.0042, 1e-9));
      // Prefilled Dart doubles with single dot remain decimal even in de_DE
      expect(AppFormatters.parseNumber('1.234', locale: 'de_DE'), closeTo(1.234, 1e-9));
      // Single comma with 3 digits respects locale
      expect(AppFormatters.parseNumber('1,500', locale: 'en_US'), closeTo(1500.0, 1e-9));
      expect(AppFormatters.parseNumber('1,500', locale: 'de_DE'), closeTo(1.5, 1e-9));
      // Multi-group integer thousands
      expect(AppFormatters.parseNumber('1.234.567'), closeTo(1234567.0, 1e-9));
      expect(AppFormatters.parseNumber('1,234,567'), closeTo(1234567.0, 1e-9));

      // Malformed strings MUST return null
      expect(AppFormatters.parseNumber(''), isNull);
      expect(AppFormatters.parseNumber('abc'), isNull);
      expect(AppFormatters.parseNumber('1.2.3'), isNull);
      expect(AppFormatters.parseNumber('1.23,45'), isNull);
      expect(AppFormatters.parseNumber('1,23.45'), isNull);
      expect(AppFormatters.parseNumber('12 34'), isNull);
      expect(AppFormatters.parseNumber('0.123,45'), isNull);
      expect(AppFormatters.parseNumber('NaN'), isNull);
      expect(AppFormatters.parseNumber('Infinity'), isNull);
    });

    test('AppFormatters.editablePrice preserves sub-cent precision without ugly trailing zeros', () {
      expect(AppFormatters.editablePrice(0.0042), '0.0042');
      expect(AppFormatters.editablePrice(0.00000123), '0.00000123');
      expect(AppFormatters.editablePrice(150.0), '150.00');
      expect(AppFormatters.editablePrice(12.345), '12.345');
    });

    testWidgets(
      'QuickDcaConfirmDialog accepts European/international numbers and rejects invalid input instead of falling back to plan.amount',
      (WidgetTester tester) async {
        AppFormatters.defaultLocale = 'de_DE';
        final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
        final port = Portfolio(uuid: 'port-1', name: 'Depot');
        final sec = Security(
          uuid: 'sec-1',
          name: 'World ETF',
          currencyCode: 'EUR',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 15), price: 0.0042)],
        );
        final plan = InvestmentPlan(
          name: 'Monthly ETF',
          securityUuid: sec.uuid,
          portfolioUuid: port.uuid,
          accountUuid: acc.uuid,
          startDate: DateTime(2026, 1, 1),
          amountRaw: PpScale.doubleToAmount(200.0),
          feesRaw: PpScale.doubleToAmount(1.50),
        );
        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [acc],
          portfolios: [port],
          securities: [sec],
          plans: [plan],
        );

        ({double amount, double? price, double fees})? dialogResult;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    dialogResult = await showDialog<({double amount, double? price, double fees})>(
                      context: ctx,
                      builder: (_) => QuickDcaConfirmDialog(
                        client: client,
                        plan: plan,
                        security: sec,
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        // Sub-cent price initialized cleanly
        expect(tester.widget<TextFormField>(fields.at(1)).controller!.text, '0.0042');

        // 1. Invalid amount "1.50,00" MUST be rejected, NOT submitted as plan.amount (200.0)!
        await tester.enterText(fields.at(0), '1.50,00');
        await tester.pump();
        await tester.tap(find.text('Confirm purchase'));
        await tester.pumpAndSettle();
        expect(dialogResult, isNull);
        expect(find.text('Invalid amount'), findsOneWidget);

        // 2. Valid German amount "1.500,00", French price "1 234,56", comma fees "2,50" -> succeeds!
        await tester.enterText(fields.at(0), '1.500,00');
        await tester.enterText(fields.at(1), '1 234,56');
        await tester.enterText(fields.at(2), '2,50');
        await tester.pump();
        await tester.tap(find.text('Confirm purchase'));
        await tester.pumpAndSettle();

        expect(dialogResult, isNotNull);
        expect(dialogResult!.amount, closeTo(1500.0, 1e-6));
        expect(dialogResult!.price, closeTo(1234.56, 1e-6));
        expect(dialogResult!.fees, closeTo(2.50, 1e-6));
      },
    );
  });

  group('3. GitHubUpdateService SemVer Pre-Releases, ABI Matching & Redirect Security', () {
    test('compareVersions implements SemVer 2.0.0 pre-release precedence accurately', () {
      // Stable release is strictly newer than its pre-releases (unblocks beta users!)
      expect(GitHubUpdateService.compareVersions('1.11.0', '1.11.0-beta.1'), greaterThan(0));
      expect(GitHubUpdateService.compareVersions('v1.11.0', '1.11.0-rc.1'), greaterThan(0));
      expect(GitHubUpdateService.compareVersions('1.11.0-beta.1', '1.11.0'), lessThan(0));

      // Pre-release ordering: alpha < beta < rc, numeric segments compared numerically
      expect(GitHubUpdateService.compareVersions('1.11.0-beta.2', '1.11.0-beta.1'), greaterThan(0));
      expect(GitHubUpdateService.compareVersions('1.11.0-beta.10', '1.11.0-beta.2'), greaterThan(0));
      expect(GitHubUpdateService.compareVersions('1.11.0-rc.1', '1.11.0-beta.9'), greaterThan(0));
      expect(GitHubUpdateService.compareVersions('1.11.0-alpha.1', '1.11.0-alpha'), greaterThan(0));
      expect(GitHubUpdateService.compareVersions('1.11.0-1', '1.11.0-alpha'), lessThan(0));
      expect(GitHubUpdateService.compareVersions('1.11.0-beta.1', '1.11.0-beta.1'), 0);

      // Build metadata is ignored
      expect(GitHubUpdateService.compareVersions('1.11.0+27', '1.11.0+28'), 0);
      expect(GitHubUpdateService.compareVersions('1.11.0+27', '1.11.0-beta.1+26'), greaterThan(0));
    });

    test('selectBestApkAsset matches ABI on token boundaries and refuses incompatible fallback', () {
      final splitOnlyAssets = [
        {'name': 'portfolio-pulse-v1.11.0-x86_64.apk', 'browser_download_url': 'https://github.com/x/x86_64.apk'},
        {'name': 'portfolio-pulse-v1.11.0-arm64-v8a.apk', 'browser_download_url': 'https://github.com/x/arm64.apk'},
      ];

      // x86 must NOT match x86_64, and must NOT fall back to apks.first!
      expect(GitHubUpdateService.selectBestApkAsset(splitOnlyAssets, 'x86'), isNull);
      expect(GitHubUpdateService.selectBestApkAsset(splitOnlyAssets, 'armeabi-v7a'), isNull);
      expect(GitHubUpdateService.selectBestApkAsset(splitOnlyAssets, 'riscv64'), isNull);

      // Exact matches work cleanly
      expect(
        GitHubUpdateService.selectBestApkAsset(splitOnlyAssets, 'x86_64')?['name'],
        'portfolio-pulse-v1.11.0-x86_64.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(splitOnlyAssets, 'arm64-v8a')?['name'],
        'portfolio-pulse-v1.11.0-arm64-v8a.apk',
      );

      // When both x86_64 and x86 exist, x86 selects x86 (not x86_64!)
      final withX86 = [
        ...splitOnlyAssets,
        {'name': 'portfolio-pulse-v1.11.0-x86.apk', 'browser_download_url': 'https://github.com/x/x86.apk'},
      ];
      expect(
        GitHubUpdateService.selectBestApkAsset(withX86, 'x86')?['name'],
        'portfolio-pulse-v1.11.0-x86.apk',
      );

      // Universal fallback works when present
      final withUniversal = [
        ...splitOnlyAssets,
        {'name': 'portfolio-pulse-v1.11.0-universal.apk', 'browser_download_url': 'https://github.com/x/u.apk'},
      ];
      expect(
        GitHubUpdateService.selectBestApkAsset(withUniversal, 'x86')?['name'],
        'portfolio-pulse-v1.11.0-universal.apk',
      );

      // Single untagged APK (no ABI qualifier) is still accepted
      final singleGeneric = [
        {'name': 'portfolio-pulse-v1.11.0.apk', 'browser_download_url': 'https://github.com/x/app.apk'},
      ];
      expect(
        GitHubUpdateService.selectBestApkAsset(singleGeneric, 'arm64-v8a')?['name'],
        'portfolio-pulse-v1.11.0.apk',
      );
    });

    test('selectBestApkAsset handles underscore-delimited APKs and blocks single incompatible x86_64 fallback', () {
      final underscoreAssets = [
        {'name': 'app_x86_64.apk', 'browser_download_url': 'https://github.com/x/x86_64.apk'},
        {'name': 'app_arm64-v8a.apk', 'browser_download_url': 'https://github.com/x/arm64.apk'},
        {'name': 'app_armeabi-v7a_release.apk', 'browser_download_url': 'https://github.com/x/v7a.apk'},
        {'name': 'app_universal.apk', 'browser_download_url': 'https://github.com/x/u.apk'},
      ];

      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreAssets, 'arm64-v8a')?['name'],
        'app_arm64-v8a.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreAssets, 'x86_64')?['name'],
        'app_x86_64.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreAssets, 'armeabi-v7a')?['name'],
        'app_armeabi-v7a_release.apk',
      );
      // x86 must NOT match app_x86_64.apk -> falls back to app_universal.apk
      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreAssets, 'x86')?['name'],
        'app_universal.apk',
      );
      // armeabi must NOT match app_armeabi-v7a_release.apk -> falls back to app_universal.apk
      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreAssets, 'armeabi')?['name'],
        'app_universal.apk',
      );
      // Unknown ABI falls back to app_universal.apk
      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreAssets, 'riscv64')?['name'],
        'app_universal.apk',
      );

      // Underscore inside compound ABIs and hyphenated x86-64 also match cleanly
      final altCompoundAssets = [
        {'name': 'app_arm64_v8a.apk', 'browser_download_url': 'https://github.com/x/arm64.apk'},
        {'name': 'app-x86-64.apk', 'browser_download_url': 'https://github.com/x/x86_64.apk'},
      ];
      expect(
        GitHubUpdateService.selectBestApkAsset(altCompoundAssets, 'arm64-v8a')?['name'],
        'app_arm64_v8a.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(altCompoundAssets, 'x86_64')?['name'],
        'app-x86-64.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(altCompoundAssets, 'x86'),
        isNull,
      );

      // Underscore-delimited x86 is selected over x86_64 when present
      final underscoreWithX86 = [
        {'name': 'app_x86_64_release.apk', 'browser_download_url': 'https://github.com/x/x86_64.apk'},
        {'name': 'app_x86_release.apk', 'browser_download_url': 'https://github.com/x/x86.apk'},
      ];
      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreWithX86, 'x86')?['name'],
        'app_x86_release.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(underscoreWithX86, 'x86_64')?['name'],
        'app_x86_64_release.apk',
      );

      // Single-asset release with incompatible underscore ABI MUST return null (never fall back!)
      final singleX8664 = [
        {'name': 'app_x86_64.apk', 'browser_download_url': 'https://github.com/x/x86_64.apk'},
      ];
      expect(GitHubUpdateService.selectBestApkAsset(singleX8664, 'arm64-v8a'), isNull);
      expect(GitHubUpdateService.selectBestApkAsset(singleX8664, 'x86'), isNull);
      expect(
        GitHubUpdateService.selectBestApkAsset(singleX8664, 'x86_64')?['name'],
        'app_x86_64.apk',
      );

      final singleArm64Underscore = [
        {'name': 'app_arm64-v8a.apk', 'browser_download_url': 'https://github.com/x/arm64.apk'},
      ];
      expect(GitHubUpdateService.selectBestApkAsset(singleArm64Underscore, 'x86_64'), isNull);

      final singleArmeabiV7a = [
        {'name': 'app_armeabi-v7a.apk', 'browser_download_url': 'https://github.com/x/v7a.apk'},
      ];
      expect(GitHubUpdateService.selectBestApkAsset(singleArmeabiV7a, 'armeabi'), isNull);

      // Single untagged underscore-delimited APK is still accepted
      final singleGenericUnderscore = [
        {'name': 'portfolio_pulse_v1.11.0.apk', 'browser_download_url': 'https://github.com/x/app.apk'},
      ];
      expect(
        GitHubUpdateService.selectBestApkAsset(singleGenericUnderscore, 'arm64-v8a')?['name'],
        'portfolio_pulse_v1.11.0.apk',
      );

      // Non-boundary substrings must not match as ABI or universal tokens
      final substringTraps = [
        {'name': 'myx86.apk', 'browser_download_url': 'https://github.com/x/1.apk'},
        {'name': 'app_universal2.apk', 'browser_download_url': 'https://github.com/x/2.apk'},
        {'name': 'myarm64-v8a.apk', 'browser_download_url': 'https://github.com/x/3.apk'},
      ];
      expect(GitHubUpdateService.selectBestApkAsset(substringTraps, 'x86'), isNull);
      expect(GitHubUpdateService.selectBestApkAsset(substringTraps, 'arm64-v8a'), isNull);
    });

    test('Redirects are allowlisted to GitHub domains and strip headers cross-origin', () async {
      final visited = <Uri>[];
      final headersByHost = <String, Map<String, String>>{};

      // 1. Redirect to non-GitHub HTTPS domain must throw FormatException before connecting
      final evilRedirectClient = _MockClient((req) async {
        visited.add(req.url);
        return http.StreamedResponse(
          const Stream<List<int>>.empty(),
          302,
          headers: {'location': 'https://evil.example.com/release.json'},
        );
      });
      final svcEvil = GitHubUpdateService(httpClient: evilRedirectClient);
      await expectLater(
        svcEvil.checkForUpdate(overrideCurrentVersion: '1.10.0'),
        throwsA(isA<FormatException>()),
      );
      expect(visited.any((u) => u.host == 'evil.example.com'), isFalse);

      // 2. Suffix-spoofing domain (github.com.evil.com) must also be rejected
      expect(GitHubUpdateService.isAllowedUpdateHost('github.com.evil.com'), isFalse);
      expect(GitHubUpdateService.isAllowedUpdateHost('evilgithub.com'), isFalse);
      expect(GitHubUpdateService.isAllowedUpdateHost('objects.githubusercontent.com'), isTrue);
      expect(GitHubUpdateService.isAllowedUpdateHost('api.github.com'), isTrue);

      // 3. Cross-origin redirect to allowlisted GitHub CDN strips caller headers
      final crossOriginClient = _MockClient((req) async {
        headersByHost[req.url.host] = Map<String, String>.from(req.headers);
        if (req.url.host == 'api.github.com') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {
              'location': 'https://objects.githubusercontent.com/releases/latest.json',
            },
          );
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              '{"tag_name":"v1.11.0","name":"v1.11.0","body":"ok","html_url":"https://github.com/a/b","assets":[]}',
            ),
          ),
          200,
        );
      });

      final svcCross = GitHubUpdateService(httpClient: crossOriginClient);
      final info = await svcCross.checkForUpdate(overrideCurrentVersion: '1.11.0-beta.1');
      expect(info.version, '1.11.0');
      expect(info.isUpdateAvailable, isTrue);

      // Initial origin had Accept & User-Agent; cross-origin hop must NOT receive them!
      expect(headersByHost['api.github.com']?['Accept'], 'application/vnd.github+json');
      expect(headersByHost['api.github.com']?['User-Agent'], contains('PortfolioPulse/'));
      expect(headersByHost['objects.githubusercontent.com']?.containsKey('Accept'), isFalse);
      expect(headersByHost['objects.githubusercontent.com']?.containsKey('User-Agent'), isFalse);

      // 4. Direct non-GitHub APK URL in downloadVerifyAndInstall must be rejected immediately
      final tempDir = await Directory.systemTemp.createTemp('pp_upd_host_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final apkBytes = Uint8List.fromList([1, 2, 3, 4]);
      final apkSha = sha256.convert(apkBytes).toString();
      final badAssetRelease = GitHubReleaseInfo(
        tagName: 'v1.11.0',
        version: '1.11.0',
        title: 'v1.11.0',
        releaseNotes: '',
        htmlUrl: 'https://github.com/test/test',
        apkAssetName: 'app.apk',
        apkDownloadUrl: 'https://attacker.example.com/app.apk',
        sha256SumsUrl: 'https://github.com/test/SHA256SUMS.txt',
        isUpdateAvailable: true,
      );
      final noCallClient = _MockClient((req) async {
        fail('Should not connect to ${req.url} (sha=$apkSha)');
      });
      final svcBadAsset = GitHubUpdateService(
        httpClient: noCallClient,
        cacheDirOverride: tempDir,
      );
      await expectLater(
        svcBadAsset.downloadVerifyAndInstall(badAssetRelease, onProgress: (_, _) {}),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get currentTestState => state;
}

class _MockClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest req) handler;

  _MockClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => handler(request);
}
