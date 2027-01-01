import 'dart:async';
import 'dart:io';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/accounts/accounts_and_plans_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

PortfolioClient _buildRichClient() {
  final eurAcc = Account(
    uuid: 'acc-eur',
    name: 'EUR Cash',
    currencyCode: 'EUR',
    note: 'Primary cash',
  );
  final usdAcc = Account(
    uuid: 'acc-usd',
    name: 'USD Cash',
    currencyCode: 'USD',
    note: 'Broker USD',
  );
  final portWithRef = Portfolio(
    uuid: 'port-ref',
    name: 'Linked Depot',
    referenceAccountUuid: eurAcc.uuid,
    note: 'Main depot',
  );
  final portNullRef = Portfolio(
    uuid: 'port-null-ref',
    name: 'Unlinked Depot',
    referenceAccountUuid: null,
    note: 'Intentionally no reference account',
  );
  final secUsd = Security(
    uuid: 'sec-aapl',
    name: 'Apple Inc.',
    currencyCode: 'USD',
    tickerSymbol: 'AAPL',
    isin: 'US0378331005',
    wkn: '865985',
    feed: null, // Intentionally unset feed
    feedUrl: 'https://example.com/custom-feed',
    latestFeed: 'YAHOO',
    latestFeedUrl: 'https://example.com/latest',
    onlineId: 'online-aapl',
    note: 'Tech core',
    prices: [
      SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 200.0),
      SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 230.0),
    ],
  );

  // 1. Cross-currency BUY with GROSS_VALUE, FEE, TAX units
  final buyPtx = PortfolioTransaction(
    uuid: 'ptx-buy-1',
    date: DateTime(2025, 2, 10),
    currencyCode: 'EUR',
    amountRaw: PpScale.doubleToAmount(1855.0), // gross 1840 EUR (2000 USD) + 10 fee + 5 tax
    sharesRaw: PpScale.doubleToShares(10.0),
    type: PortfolioTransactionType.buy,
    securityUuid: secUsd.uuid,
    note: 'Cross-FX Buy',
    source: 'broker.pdf',
    units: [
      TransactionUnit(
        type: TransactionUnitType.grossValue,
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1840.0),
        forexCurrencyCode: 'USD',
        forexAmountRaw: PpScale.doubleToAmount(2000.0),
        exchangeRate: 0.92,
      ),
      TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(10.0),
      ),
      TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(5.0),
      ),
    ],
  );
  final buyAtx = AccountTransaction(
    uuid: 'atx-buy-1',
    date: DateTime(2025, 2, 10),
    currencyCode: 'EUR',
    amountRaw: PpScale.doubleToAmount(1855.0),
    type: AccountTransactionType.buy,
    securityUuid: secUsd.uuid,
    note: 'Cross-FX Buy',
    source: 'broker.pdf',
  );
  final buyCross = CrossEntryRef(
    type: CrossEntryType.buySell,
    portfolioUuid: portWithRef.uuid,
    portfolioTransactionUuid: buyPtx.uuid,
    accountUuid: eurAcc.uuid,
    accountTransactionUuid: buyAtx.uuid,
  );
  buyPtx.crossEntry = buyCross;
  buyAtx.crossEntry = buyCross;
  portWithRef.transactions.add(buyPtx);
  eurAcc.transactions.add(buyAtx);

  // 2. TAXES transaction linked to securityUuid (not rendered in TAXES UI mode!)
  eurAcc.transactions.add(
    AccountTransaction(
      uuid: 'atx-tax-sec',
      date: DateTime(2025, 4, 1),
      currencyCode: 'EUR',
      amountRaw: PpScale.doubleToAmount(25.0),
      type: AccountTransactionType.taxes,
      securityUuid: secUsd.uuid,
      note: 'Withholding adjustment',
      source: 'tax-statement',
    ),
  );

  // 3. FEES transaction linked to securityUuid (not rendered in FEES UI mode!)
  eurAcc.transactions.add(
    AccountTransaction(
      uuid: 'atx-fee-sec',
      date: DateTime(2025, 4, 2),
      currencyCode: 'EUR',
      amountRaw: PpScale.doubleToAmount(12.50),
      type: AccountTransactionType.fees,
      securityUuid: secUsd.uuid,
      note: 'ADR custody fee',
    ),
  );

  // 4. INTEREST transaction carrying TAX, FEE, and GROSS_VALUE units (none rendered in INTEREST UI mode!)
  eurAcc.transactions.add(
    AccountTransaction(
      uuid: 'atx-interest-units',
      date: DateTime(2025, 6, 30),
      currencyCode: 'EUR',
      amountRaw: PpScale.doubleToAmount(80.0),
      type: AccountTransactionType.interest,
      note: 'Broker cash interest',
      units: [
        TransactionUnit(
          type: TransactionUnitType.grossValue,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          forexCurrencyCode: 'USD',
          forexAmountRaw: PpScale.doubleToAmount(108.70),
          exchangeRate: 0.92,
        ),
        TransactionUnit(
          type: TransactionUnitType.tax,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(18.0),
        ),
        TransactionUnit(
          type: TransactionUnitType.fee,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(2.0),
        ),
      ],
    ),
  );

  // 5. DIVIDEND with shares + GROSS_VALUE + TAX + FEE units
  eurAcc.transactions.add(
    AccountTransaction(
      uuid: 'atx-div-1',
      date: DateTime(2025, 5, 15),
      currencyCode: 'EUR',
      amountRaw: PpScale.doubleToAmount(17.0),
      sharesRaw: PpScale.doubleToShares(10.0),
      type: AccountTransactionType.dividends,
      securityUuid: secUsd.uuid,
      note: 'Q2 Dividend',
      units: [
        TransactionUnit(
          type: TransactionUnitType.grossValue,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(20.0),
          forexCurrencyCode: 'USD',
          forexAmountRaw: PpScale.doubleToAmount(21.74),
          exchangeRate: 0.92,
        ),
        TransactionUnit(
          type: TransactionUnitType.tax,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(3.0),
        ),
      ],
    ),
  );

  // 6. Delivery-only InvestmentPlan with null accountUuid, custom taxes, intervalMonths=3, note
  final plan = InvestmentPlan(
    name: 'Quarterly Apple Plan',
    note: 'Preserve this note',
    securityUuid: secUsd.uuid,
    portfolioUuid: portNullRef.uuid,
    accountUuid: null, // Intentionally null!
    autoGenerate: true,
    startDate: DateTime(2025, 1, 15),
    intervalMonths: 3,
    amountRaw: PpScale.doubleToAmount(500.0),
    feesRaw: PpScale.doubleToAmount(2.50),
    taxesRaw: PpScale.doubleToAmount(7.50),
    transactionUuids: [buyPtx.uuid],
  );

  final wl = Watchlist(
    name: 'Core Watchlist',
    securityUuids: [secUsd.uuid],
  );

  return PortfolioClient(
    baseCurrency: 'EUR',
    accounts: [eurAcc, usdAcc],
    portfolios: [portWithRef, portNullRef],
    securities: [secUsd],
    plans: [plan],
    watchlists: [wl],
    exchangeRates: {
      'USD/EUR': {DateTime(2025, 1, 1): 0.92},
    },
  );
}

void main() {
  group('Codec Round-Trip Preservation Law across XML, ZIP, Protobuf, and AES-256', () {
    for (final format in [
      PortfolioFileFormat.xml,
      PortfolioFileFormat.zip,
      PortfolioFileFormat.protobuf,
      PortfolioFileFormat.encryptedXml,
      PortfolioFileFormat.encryptedProtobuf,
    ]) {
      test('decode(encode(client)) preserves all entities, transactions, units, and links in ${format.name}', () {
        final original = _buildRichClient();
        final pwd = format.isEncrypted ? 'RoundTrip#Secret42' : null;
        final bytes = PortfolioXmlCodec.encodeBytes(
          original,
          format: format,
          password: pwd,
        );
        final decoded = PortfolioXmlCodec.decodeBytes(bytes, password: pwd).client;

        expect(decoded.accounts.length, original.accounts.length);
        expect(decoded.portfolios.length, original.portfolios.length);
        expect(decoded.securities.length, original.securities.length);
        expect(decoded.plans.length, original.plans.length);
        expect(decoded.watchlists.length, original.watchlists.length);

        // Verify null referenceAccountUuid preserved
        expect(decoded.findPortfolioByUuid('port-null-ref')!.referenceAccountUuid, isNull);
        expect(decoded.findPortfolioByUuid('port-ref')!.referenceAccountUuid, 'acc-eur');

        // Verify TAXES & FEES securityUuid preserved
        final decodedEur = decoded.findAccountByUuid('acc-eur')!;
        expect(
          decodedEur.transactions.firstWhere((t) => t.uuid == 'atx-tax-sec').securityUuid,
          'sec-aapl',
        );
        expect(
          decodedEur.transactions.firstWhere((t) => t.uuid == 'atx-fee-sec').securityUuid,
          'sec-aapl',
        );

        // Verify INTEREST TAX/FEE/GROSS_VALUE units preserved
        final decodedInt = decodedEur.transactions.firstWhere((t) => t.uuid == 'atx-interest-units');
        expect(decodedInt.units.length, 3);
        expect(decodedInt.taxes, closeTo(18.0, 1e-6));
        expect(decodedInt.fees, closeTo(2.0, 1e-6));
        expect(
          decodedInt.units.where((u) => u.type == TransactionUnitType.grossValue).single.forexCurrencyCode,
          'USD',
        );

        // Verify BUY units & cross-entry preserved
        final decodedBuy = decoded.findPortfolioByUuid('port-ref')!.transactions.single;
        expect(decodedBuy.units.length, 3);
        expect(decodedBuy.crossEntry?.accountTransactionUuid, 'atx-buy-1');

        // Verify plan null accountUuid, taxes, intervalMonths preserved
        final decodedPlan = decoded.plans.single;
        expect(decodedPlan.accountUuid, isNull);
        expect(decodedPlan.taxes, closeTo(7.50, 1e-6));
        expect(decodedPlan.intervalMonths, 3);
        expect(decodedPlan.note, 'Preserve this note');
      });
    }
  });

  group('Reloaded XML/Protobuf Fail-Closed CRUD Law (no silent duplication after reload)', () {
    test('Editing a plan or watchlist with a pre-reload internalId fails closed after XML/Protobuf reload', () async {
      final original = _buildRichClient();
      final preReloadPlanId = original.plans.single.internalId;
      final preReloadWatchlistId = original.watchlists.single.internalId;

      for (final format in [PortfolioFileFormat.xml, PortfolioFileFormat.protobuf]) {
        final bytes = PortfolioXmlCodec.encodeBytes(original, format: format);
        final reloaded = PortfolioXmlCodec.decodeBytes(bytes).client;
        // internalId is ephemeral and regenerated on decode
        expect(reloaded.plans.single.internalId, isNot(preReloadPlanId));
        expect(reloaded.watchlists.single.internalId, isNot(preReloadWatchlistId));

        final crud = PortfolioCrudService.inMemory(reloaded);

        await expectLater(
          crud.updateInvestmentPlan(
            internalId: preReloadPlanId,
            name: 'Should Not Duplicate',
            amount: 500.0,
          ),
          throwsStateError,
        );
        expect(reloaded.plans, hasLength(1),
            reason: '${format.name}: stale internalId must NEVER duplicate InvestmentPlan');

        await expectLater(
          crud.updateWatchlist(
            internalId: preReloadWatchlistId,
            name: 'Should Not Duplicate',
          ),
          throwsStateError,
        );
        expect(reloaded.watchlists, hasLength(1),
            reason: '${format.name}: stale internalId must NEVER duplicate Watchlist');

        // saveInvestmentPlan / saveWatchlist with non-null stale internalId must ALSO fail closed!
        await expectLater(
          crud.saveInvestmentPlan(
            internalId: preReloadPlanId,
            name: 'Should Not Duplicate',
            amount: 500.0,
          ),
          throwsStateError,
        );
        expect(reloaded.plans, hasLength(1));

        await expectLater(
          crud.saveWatchlist(
            internalId: preReloadWatchlistId,
            name: 'Should Not Duplicate',
          ),
          throwsStateError,
        );
        expect(reloaded.watchlists, hasLength(1));
      }
    });

    test('Updating a deleted transaction, account, portfolio, or security fails closed without resurrection', () async {
      final client = _buildRichClient();
      final crud = PortfolioCrudService.inMemory(client);

      await expectLater(
        crud.updateAccount(uuid: 'deleted-acc', name: 'Ghost'),
        throwsStateError,
      );
      await expectLater(
        crud.updatePortfolio(uuid: 'deleted-port', name: 'Ghost'),
        throwsStateError,
      );
      await expectLater(
        crud.updateSecurity(uuid: 'deleted-sec', name: 'Ghost'),
        throwsStateError,
      );
      await expectLater(
        crud.updateBuyOrSell(
          existingTxUuid: 'deleted-ptx',
          portfolioUuid: 'port-ref',
          securityUuid: 'sec-aapl',
          date: DateTime(2025, 3, 1),
          type: PortfolioTransactionType.buy,
          shares: 1,
          totalAmount: 100,
          currencyCode: 'EUR',
        ),
        throwsStateError,
      );
      await expectLater(
        crud.updateAccountTransaction(
          existingTxUuid: 'deleted-atx',
          accountUuid: 'acc-eur',
          date: DateTime(2025, 3, 1),
          type: AccountTransactionType.deposit,
          amount: 100,
        ),
        throwsStateError,
      );
      expect(client.accounts.any((a) => a.uuid == 'deleted-acc'), isFalse);
      expect(client.portfolios.any((p) => p.uuid == 'deleted-port'), isFalse);
      expect(client.securities.any((s) => s.uuid == 'deleted-sec'), isFalse);
    });
  });

  group('Lossless Editor No-Op Law (open in real Flutter editor and save without modifying fields)', () {
    Future<(PortfolioController, Directory, GlobalKey<NavigatorState>)> mountHarness(
      WidgetTester tester,
      Widget home,
    ) async {
      SharedPreferences.setMockInitialValues({});
      late Directory tempDir;
      late PortfolioController ctrl;
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('pp_lossless_editor_');
        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final client = _buildRichClient();
        final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
        await repo.importBytes(displayName: 'Lossless', bytes: bytes);
        ctrl = PortfolioController(storage: repo, autoInit: false);
        await ctrl.initialize();
        for (final entry in client.exchangeRates.entries) {
          for (final rateEntry in entry.value.entries) {
            ctrl.currentState.client!.setExchangeRate(entry.key, rateEntry.key, rateEntry.value);
          }
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => ctrl),
            useIsolateAnalyticsProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            navigatorKey: navigatorKey,
            theme: AppTheme.darkTheme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: home,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (ctrl, tempDir, navigatorKey);
    }

    Future<void> tapAndAwaitRevision(
      WidgetTester tester,
      PortfolioController ctrl,
      Finder target,
    ) async {
      final startRevision = ctrl.currentState.revision;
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
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (!completed.isCompleted) {
          if (DateTime.now().isAfter(deadline)) {
            throw TimeoutException('Timed out waiting for PortfolioController revision increment');
          }
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
      } finally {
        removeListener();
      }
    }

    testWidgets(
      'TransactionEditorScreen save-without-modify preserves TAXES/FEES securityUuid and INTEREST TAX/FEE/GROSS_VALUE units',
      (WidgetTester tester) async {
        final (ctrl, tempDir, navigatorKey) = await mountHarness(tester, const Scaffold(body: SizedBox()));
        addTearDown(() async {
          await tester.runAsync(() async {
            await ctrl.drainInFlightMutations();
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        for (final txUuid in ['atx-tax-sec', 'atx-fee-sec', 'atx-interest-units', 'atx-div-1', 'ptx-buy-1']) {
          final liveClient = ctrl.currentState.client!;
          final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(liveClient)
              .firstWhere((t) => t.id == txUuid);

          navigatorKey.currentState!.push(
            MaterialPageRoute<bool>(
              builder: (_) => TransactionEditorScreen(
                key: ValueKey(txUuid),
                existing: unified,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final saveBtn = find.widgetWithIcon(FilledButton, Icons.check_rounded);
          await tester.scrollUntilVisible(
            saveBtn,
            300,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(saveBtn);
          await tester.pumpAndSettle();
          await tapAndAwaitRevision(tester, ctrl, saveBtn);
        }

        final afterClient = ctrl.currentState.client!;
        final eurAcc = afterClient.findAccountByUuid('acc-eur')!;

        // 1. TAXES securityUuid preserved
        final taxTx = eurAcc.transactions.firstWhere((t) => t.uuid == 'atx-tax-sec');
        expect(taxTx.securityUuid, 'sec-aapl');
        expect(taxTx.source, 'tax-statement');

        // 2. FEES securityUuid preserved
        final feeTx = eurAcc.transactions.firstWhere((t) => t.uuid == 'atx-fee-sec');
        expect(feeTx.securityUuid, 'sec-aapl');

        // 3. INTEREST TAX, FEE, GROSS_VALUE units preserved verbatim
        final intTx = eurAcc.transactions.firstWhere((t) => t.uuid == 'atx-interest-units');
        expect(intTx.units.length, 3);
        expect(intTx.taxes, closeTo(18.0, 1e-6));
        expect(intTx.fees, closeTo(2.0, 1e-6));
        expect(
          intTx.units.where((u) => u.type == TransactionUnitType.grossValue).single.forexCurrencyCode,
          'USD',
        );

        // 4. DIVIDEND shares + GROSS_VALUE + TAX preserved
        final divTx = eurAcc.transactions.firstWhere((t) => t.uuid == 'atx-div-1');
        expect(divTx.shares, closeTo(10.0, 1e-6));
        expect(divTx.taxes, closeTo(3.0, 1e-6));
        expect(divTx.units.where((u) => u.type == TransactionUnitType.grossValue), hasLength(1));

        // 5. Cross-currency BUY GROSS_VALUE + FEE + TAX + source preserved
        final buyTx = afterClient.findPortfolioByUuid('port-ref')!.transactions.single;
        expect(buyTx.units.length, 3);
        expect(buyTx.fees, closeTo(10.0, 1e-6));
        expect(buyTx.taxes, closeTo(5.0, 1e-6));
        expect(buyTx.source, 'broker.pdf');
        final buyGross = buyTx.units.where((u) => u.type == TransactionUnitType.grossValue).single;
        expect(buyGross.forexCurrencyCode, 'USD');
        expect(buyGross.forexAmount, closeTo(2000.0, 0.05));
      },
    );

    testWidgets(
      'AccountsAndPlansScreen editors preserve null portfolio referenceAccountUuid and null plan accountUuid + unrendered plan fields',
      (WidgetTester tester) async {
        final (ctrl, tempDir, _) = await mountHarness(
          tester,
          const AccountsAndPlansScreen(initialTab: 1),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            await ctrl.drainInFlightMutations();
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        // Open Portfolio with referenceAccountUuid == null and tap Save without modifying
        await tester.tap(find.text('Unlinked Depot'));
        await tester.pumpAndSettle();
        await tapAndAwaitRevision(tester, ctrl, find.widgetWithText(FilledButton, 'Save'));

        final portAfter = ctrl.currentState.client!.findPortfolioByUuid('port-null-ref')!;
        expect(portAfter.referenceAccountUuid, isNull,
            reason: 'Portfolio editor must NEVER silently rebind null referenceAccountUuid to accounts.first');
        expect(portAfter.note, 'Intentionally no reference account');

        // Switch to Plans tab (index 2), open plan with accountUuid == null, tap Save
        await tester.tap(find.text('Savings Plans'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithIcon(OutlinedButton, Icons.edit_rounded));
        await tester.pumpAndSettle();
        await tapAndAwaitRevision(tester, ctrl, find.widgetWithText(FilledButton, 'Save'));

        final planAfter = ctrl.currentState.client!.plans.single;
        expect(planAfter.accountUuid, isNull,
            reason: 'Plan editor must NEVER silently rebind null accountUuid to accounts.first');
        expect(planAfter.portfolioUuid, 'port-null-ref');
        expect(planAfter.securityUuid, 'sec-aapl');
        expect(planAfter.taxes, closeTo(7.50, 1e-6));
        expect(planAfter.intervalMonths, 3);
        expect(planAfter.autoGenerate, isTrue);
        expect(planAfter.note, 'Preserve this note');
        expect(planAfter.transactionUuids, ['ptx-buy-1']);
      },
    );

    testWidgets(
      'Security editor save-without-modify preserves unset feed (null), wkn, feedUrl, latestFeed, onlineId',
      (WidgetTester tester) async {
        final (ctrl, tempDir, _) = await mountHarness(
          tester,
          Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showSecurityEditorDialog(
                    context,
                    ref,
                    securityUuid: 'sec-aapl',
                  ),
                  child: const Text('OPEN_SEC_EDITOR'),
                ),
              ),
            ),
          ),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            await ctrl.drainInFlightMutations();
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        await tester.tap(find.text('OPEN_SEC_EDITOR'));
        await tester.pumpAndSettle();
        await tapAndAwaitRevision(tester, ctrl, find.widgetWithText(FilledButton, 'Save'));

        final secAfter = ctrl.currentState.client!.findSecurityByUuid('sec-aapl')!;
        expect(secAfter.feed, isNull, reason: 'Unset feed must not silently become YAHOO');
        expect(secAfter.wkn, '865985');
        expect(secAfter.feedUrl, 'https://example.com/custom-feed');
        expect(secAfter.latestFeed, 'YAHOO');
        expect(secAfter.latestFeedUrl, 'https://example.com/latest');
        expect(secAfter.onlineId, 'online-aapl');
        expect(secAfter.currencyCode, 'USD');
        expect(secAfter.prices.length, 2);
      },
    );
  });
}
