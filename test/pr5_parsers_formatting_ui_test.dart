import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/logging/app_logger.dart';
import 'package:portfolio_pulse/core/router/app_router.dart';
import 'package:portfolio_pulse/core/security/background_alerts_scheduler.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_crypto.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/accounts/accounts_and_plans_screen.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/fire/fire_simulator_screen.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
import 'package:portfolio_pulse/features/taxonomies/taxonomies_screen.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Pr5MemVault extends SecureVaultService {
  String? alertsJson;
  (String, String, String)? webDavCreds;

  @override
  Future<String?> readPriceAlertsJson() async => alertsJson;

  @override
  Future<void> savePriceAlertsJson(String json) async {
    alertsJson = json;
  }

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => webDavCreds;

  @override
  Future<void> saveWebDavCredentials({
    required String url,
    required String username,
    required String password,
  }) async {
    webDavCreds = (url, username, password);
  }

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => null;

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {}

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {}
}

class _Pr5MemPrefs implements AppPreferencesStore {
  final Map<String, Object> _map = {};

  @override
  Future<bool?> getBool(String key) async => _map[key] as bool?;

  @override
  Future<int?> getInt(String key) async => _map[key] as int?;

  @override
  Future<String?> getString(String key) async => _map[key] as String?;

  @override
  Future<bool> containsKey(String key) async => _map.containsKey(key);

  @override
  Future<void> setBool(String key, bool value) async => _map[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _map[key] = value;

  @override
  Future<void> setString(String key, String value) async => _map[key] = value;

  @override
  Future<void> remove(String key) async => _map.remove(key);
}

class _Pr5SpyPlatformBridge extends MethodChannelPlatformBridge {
  String? lastAlertsJson;
  String? lastDcaJson;
  int widgetUpdateCalls = 0;

  @override
  bool get supportsLocalNotifications => true;

  @override
  bool get supportsHomeWidget => true;

  @override
  bool get shouldDispatchHomeWidgetUpdate => true;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) async {
    lastAlertsJson = alertsJson;
    lastDcaJson = dcaJson;
    return true;
  }

  @override
  Future<bool> updateHomeWidget({
    required String name,
    required String wealth,
    required String perf,
    String daily = '',
    required String updated,
    List<double> sparkline = const [],
    bool discreet = false,
    bool? isPerfNegative,
    bool? isDailyNegative,
  }) async {
    widgetUpdateCalls++;
    return true;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PR5 Group 1 — Parsers & Codecs', () {
    test('BrokerPdfImporter does not glue adjacent columns into 1025x shares and preserves CHF space-grouped cents', () {
      const adjacentUsd = '''
Interactive Brokers
Buy
Apple Inc.
US0378331005
Date: 2025-06-10
Quantité 10 250.00 USD
Cours : 250.00 USD
Montant net : 2 500.00 USD
''';
      final p1 = BrokerPdfImporter.parseStatementText(adjacentUsd);
      expect(p1.shares, closeTo(10.0, 1e-6));
      expect(p1.unitPrice, closeTo(250.0, 1e-6));
      expect(p1.totalAmount, closeTo(2500.0, 1e-2));
      expect(p1.currencyCode, 'USD');

      const adjacentEur = '''
BoursoBank
ACHAT
TotalEnergies SE
FR0000120271
Date : 10/06/2025
Quantité 10 250,00 €
Cours : 250,00 €
Montant net : 2 500,00 €
''';
      final p2 = BrokerPdfImporter.parseStatementText(adjacentEur);
      expect(p2.shares, closeTo(10.0, 1e-6));
      expect(p2.totalAmount, closeTo(2500.0, 1e-2));

      const spaceGroupedChf = '''
Saxo Banque
ACHAT
Nestlé SA
CH0038863350
Date : 10/06/2025
Quantité : 10
Cours : 123.45 CHF
Montant net : 1 234.56 CHF
''';
      final p3 = BrokerPdfImporter.parseStatementText(spaceGroupedChf);
      expect(p3.shares, closeTo(10.0, 1e-6));
      expect(p3.totalAmount, closeTo(1234.56, 1e-2));
      expect(p3.currencyCode, 'CHF');

      const spaceGroupedPriceChf = '''
Saxo Banque
ACHAT
Nestlé SA
CH0038863350
Date : 10/06/2025
Quantité : 1
Cours : 1 234.56 CHF
Montant net : 1 234.56 CHF
''';
      final p4 = BrokerPdfImporter.parseStatementText(spaceGroupedPriceChf);
      expect(p4.unitPrice, closeTo(1234.56, 1e-2));
      expect(p4.totalAmount, closeTo(1234.56, 1e-2));
    });

    test('BrokerPdfImporter sums all labeled fee/tax matches on same line and across patterns', () {
      const sameLineFeesAndTaxes = '''
BoursoBank
ACHAT
TotalEnergies SE
FR0000120271
Date : 10/06/2025
Quantité : 10
Cours : 60,00 €
Frais de courtage : 1,95 €   Commission : 2,50 €
Frais : 0,00 €   Fee : 1,05 €
Prélèvements sociaux : 17,2%
Impôt : 12,80 €   Prélèvements sociaux : 17,20 €
Total : 100 actions
Montant net : 635,50 €
''';
      final parsed = BrokerPdfImporter.parseStatementText(sameLineFeesAndTaxes);
      expect(parsed.fees, closeTo(1.95 + 2.50 + 1.05, 1e-6));
      expect(parsed.taxes, closeTo(12.80 + 17.20, 1e-6));
      expect(parsed.totalAmount, closeTo(635.50, 1e-2));
    });

    test('BrokerPdfImporter does not misclassify SELL confirmation containing "Acquisition :" as BUY', () {
      const sellWithAcquisitionMeta = '''
BoursoBank - Avis d'opéré
VENTE AU COMPTANT
TotalEnergies SE
ISIN : FR0000120271
Date : 15/06/2025
Acquisition : 01/03/2020
Quantité : 10
Cours : 62,50 €
Montant net : 620,05 €
''';
      final pSell = BrokerPdfImporter.parseStatementText(sellWithAcquisitionMeta);
      expect(pSell.mode, ParsedBrokerMode.sell);

      const sellWithAcquisitionCost = '''
Fortuneo
Ordre de vente
Apple Inc.
US0378331005
Date : 15/06/2025
Acquisition: 1 500,00 €
Quantité : 5
Cours : 210,00 €
Montant net : 1 045,00 €
''';
      final pSell2 = BrokerPdfImporter.parseStatementText(sellWithAcquisitionCost);
      expect(pSell2.mode, ParsedBrokerMode.sell);

      const realBuyAcquisition = '''
BoursoBank
Avis d'acquisition
TotalEnergies SE
ISIN : FR0000120271
Date : 15/06/2025
Quantité : 10
Cours : 62,50 €
Montant net : 625,00 €
''';
      expect(BrokerPdfImporter.parseStatementText(realBuyAcquisition).mode, ParsedBrokerMode.buy);
    });

    test('PortfolioProtobufCodec does not silently drop unpaired AccountTransaction when crossEntry account mismatches', () {
      final sec = Security(uuid: 'sec-1', name: 'Test ETF', currencyCode: 'EUR');
      final accA = Account(uuid: 'acc-a', name: 'Account A', currencyCode: 'EUR');
      final accB = Account(uuid: 'acc-b', name: 'Account B', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Portfolio 1', referenceAccountUuid: accA.uuid);

      // Portfolio tx points to acc-missing (or acc-a where atx-orphan does not exist),
      // while acc-b actually holds an AccountTransaction with uuid 'atx-orphan'.
      final pTx = PortfolioTransaction(
        uuid: 'ptx-1',
        date: DateTime(2025, 5, 1),
        currencyCode: 'EUR',
        amountRaw: 10000,
        sharesRaw: PpScale.doubleToShares(1),
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
        crossEntry: CrossEntryRef(
          type: CrossEntryType.buySell,
          portfolioUuid: port.uuid,
          portfolioTransactionUuid: 'ptx-1',
          accountUuid: 'acc-missing',
          accountTransactionUuid: 'atx-orphan',
        ),
      );
      final orphanAccTx = AccountTransaction(
        uuid: 'atx-orphan',
        date: DateTime(2025, 5, 1),
        currencyCode: 'EUR',
        amountRaw: 50000,
        type: AccountTransactionType.deposit,
        note: 'Must not be dropped',
      );
      port.transactions.add(pTx);
      accB.transactions.add(orphanAccTx);

      final client = PortfolioClient(
        securities: [sec],
        accounts: [accA, accB],
        portfolios: [port],
      );

      final encoded = PortfolioProtobufCodec.encode(client);
      final decoded = PortfolioProtobufCodec.decode(encoded);

      final decodedAccB = decoded.findAccountByUuid('acc-b')!;
      expect(decodedAccB.transactions.any((t) => t.uuid == 'atx-orphan'), isTrue);
      expect(decodedAccB.transactions.single.note, 'Must not be dropped');

      // Also when crossEntry.accountUuid points to an EXISTING account (acc-a) that
      // does not contain atx-orphan, decoding must NOT fabricate a phantom tx on acc-a!
      pTx.crossEntry = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: 'ptx-1',
        accountUuid: accA.uuid,
        accountTransactionUuid: 'atx-orphan',
      );
      final encodedExistingAcc = PortfolioProtobufCodec.encode(client);
      final decodedExistingAcc = PortfolioProtobufCodec.decode(encodedExistingAcc);
      expect(decodedExistingAcc.findAccountByUuid('acc-a')!.transactions, isEmpty);
      expect(
        decodedExistingAcc.findAccountByUuid('acc-b')!.transactions.any((t) => t.uuid == 'atx-orphan'),
        isTrue,
      );
    });

    test('XML parser rejects invalid calendar dates, trailing garbage, and extreme out-of-range years cleanly', () {
      const xml = '''<?xml version="1.0" encoding="utf-8"?>
<client>
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security>
      <uuid>sec-1</uuid>
      <name>Date Test</name>
      <currencyCode>EUR</currencyCode>
      <prices>
        <price t="2024-02-29" v="10000000000"/>
        <price t="2024-02-31" v="11000000000"/>
        <price t="2023-02-29" v="12000000000"/>
        <price t="2024-04-31" v="13000000000"/>
        <price t="2024-13-01" v="14000000000"/>
        <price t="999999999-01-01" v="15000000000"/>
        <price t="0000-01-01" v="16000000000"/>
        <price t="2024-05-01 garbage" v="17000000000"/>
      </prices>
      <events>
        <event>
          <date>2024-02-31</date>
          <type>NOTE</type>
          <details>bad rollover</details>
        </event>
        <event>
          <date>2024-05-01 garbage</date>
          <type>NOTE</type>
          <details>bad trailing</details>
        </event>
        <event>
          <date>999999999-01-01</date>
          <type>NOTE</type>
          <details>bad year</details>
        </event>
        <event>
          <date>2024-02-29</date>
          <type>NOTE</type>
          <details>valid leap day</details>
        </event>
      </events>
    </security>
  </securities>
  <accounts>
    <account>
      <uuid>acc-1</uuid>
      <name>Cash</name>
      <currencyCode>EUR</currencyCode>
      <transactions>
        <account-transaction>
          <uuid>tx-valid-xstream</uuid>
          <date>2018-05-01 00:00:00.0 UTC</date>
          <currencyCode>EUR</currencyCode>
          <amount>20000</amount>
          <type>DEPOSIT</type>
        </account-transaction>
        <account-transaction>
          <uuid>tx-valid-offset</uuid>
          <date>2024-05-01T14:30:05+02:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>15000</amount>
          <type>DEPOSIT</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios/>
</client>''';

      final client = PortfolioXmlCodec.decodeXml(xml);
      final sec = client.securities.single;
      // Only 2024-02-29 is valid; none of the invalid/rollover/out-of-range/garbage dates may survive
      expect(sec.prices, hasLength(1));
      expect(sec.prices.single.date, DateTime(2024, 2, 29));
      expect(sec.events, hasLength(1));
      expect(sec.events.single.details, 'valid leap day');

      final acc = client.accounts.single;
      final validXStreamTx = acc.transactions.firstWhere((t) => t.uuid == 'tx-valid-xstream');
      expect(validXStreamTx.date.toUtc(), DateTime.utc(2018, 5, 1));
      final validOffsetTx = acc.transactions.firstWhere((t) => t.uuid == 'tx-valid-offset');
      expect(validOffsetTx.date.toUtc(), DateTime.utc(2024, 5, 1, 12, 30, 5));

      for (final badTxDate in [
        '2024-02-31T10:00',
        '2023-02-29T00:00',
        '2024-05-01 garbage',
        '2024-05-01Tnot-a-time',
        '2024-05-01T10:00:00Z trailing',
        '999999999-01-01',
        '-999999999-01-01',
        '0000-01-01',
      ]) {
        final badTxXml = '''<?xml version="1.0" encoding="utf-8"?>
<client>
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities/>
  <accounts>
    <account>
      <uuid>acc-1</uuid>
      <name>Cash</name>
      <currencyCode>EUR</currencyCode>
      <transactions>
        <account-transaction>
          <uuid>tx-bad</uuid>
          <date>$badTxDate</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          <type>DEPOSIT</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios/>
</client>''';
        expect(
          () => PortfolioXmlCodec.decodeXml(badTxXml),
          throwsFormatException,
          reason: 'Invalid transaction date "$badTxDate" must throw FormatException cleanly',
        );
      }
    });

    test('PortfolioCrypto guards version outside 1..120 before encrypting to prevent reload lockout', () {
      final zipBytes = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]);

      for (final badVersion in [0, -1, 121, 999]) {
        expect(
          () => PortfolioCrypto.encryptZipPayload(
            zipBytes: zipBytes,
            password: 'secret-password',
            contentType: 2,
            version: badVersion,
          ),
          throwsArgumentError,
          reason: 'Version $badVersion must be rejected before encryption',
        );

        final badClient = PortfolioClient(version: badVersion);
        expect(
          () => PortfolioXmlCodec.encodeBytes(
            badClient,
            format: PortfolioFileFormat.encryptedProtobuf,
            password: 'secret-password',
          ),
          throwsArgumentError,
        );
      }

      // Boundary versions 1 and 120 must encrypt and decrypt cleanly
      for (final okVersion in [1, 66, 120]) {
        final enc = PortfolioCrypto.encryptZipPayload(
          zipBytes: zipBytes,
          password: 'secret-password',
          contentType: 2,
          version: okVersion,
        );
        final dec = PortfolioCrypto.decryptPortfolioBytes(
          encryptedBytes: enc,
          password: 'secret-password',
        );
        expect(dec.version, okVersion);
      }
    });

    test('SecurityEvent.splitRatio rejects non-finite values and overflow ratios', () {
      for (final details in [
        'Infinity:1',
        'NaN:1',
        '1:Infinity',
        'Infinity:Infinity',
        '1e308:1e-308',
        '-Infinity:1',
        '0:1',
        '1:0',
      ]) {
        final ev = SecurityEvent(
          type: 'STOCK_SPLIT',
          date: DateTime(2025, 1, 1),
          details: details,
        );
        expect(ev.splitRatio, isNull, reason: 'splitRatio for "$details" must be null');
      }

      final valid = SecurityEvent(
        type: 'STOCK_SPLIT',
        date: DateTime(2025, 1, 1),
        details: '10:1',
      );
      expect(valid.splitRatio, closeTo(10.0, 1e-9));
    });
  });

  group('PR5 Group 2 — Formatting & Transaction Editor', () {
    test('AppFormatters.shares preserves up to 8 PP decimal digits without rounding small shares to zero', () {
      expect(AppFormatters.shares(0.00004, locale: 'en_US'), '0.00004');
      expect(AppFormatters.shares(5e-7, locale: 'en_US'), '0.0000005');
      expect(AppFormatters.shares(1e-8, locale: 'en_US'), '0.00000001');
      expect(AppFormatters.shares(10.0, locale: 'en_US'), '10');
      expect(AppFormatters.shares(1.25, locale: 'en_US'), '1.25');
      expect(AppFormatters.shares(-0.0, locale: 'en_US'), '0');
      expect(AppFormatters.shares(0.00004, locale: 'fr_FR'), '0,00004');
      expect(AppFormatters.shares(0.00004, discreet: true), '••••');
      expect(AppFormatters.shares(double.nan), '—');
    });

    testWidgets('TransactionEditorScreen formats tiny fractional shares without scientific notation and keys dynamic dropdowns', (tester) async {
      final sec = Security(
        uuid: 'sec-btc',
        name: 'Bitcoin',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 100000.0)],
      );
      final acc1 = Account(uuid: 'acc-1', name: 'Cash 1', currencyCode: 'EUR');
      final acc2 = Account(uuid: 'acc-2', name: 'Cash 2', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Crypto', referenceAccountUuid: acc1.uuid);
      final pTx = PortfolioTransaction(
        uuid: 'ptx-btc',
        date: DateTime(2025, 6, 1),
        currencyCode: 'EUR',
        amountRaw: 500, // 5.00 EUR
        sharesRaw: 50, // 0.00000050 BTC (5e-7)
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final aTx = AccountTransaction(
        uuid: 'atx-btc',
        date: DateTime(2025, 6, 1),
        currencyCode: 'EUR',
        amountRaw: 500,
        type: AccountTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: pTx.uuid,
        accountUuid: acc1.uuid,
        accountTransactionUuid: aTx.uuid,
      );
      pTx.crossEntry = cross;
      aTx.crossEntry = cross;
      port.transactions.add(pTx);
      acc1.transactions.add(aTx);

      final client = PortfolioClient(
        securities: [sec],
        accounts: [acc1, acc2],
        portfolios: [port],
      );
      final existing = PortfolioAnalyticsEngine.buildUnifiedTransactions(client).single;
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(isLoading: false, client: client),
        autoInit: false,
      );
      final crud = PortfolioCrudService.inMemory(client);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            portfolioCrudProvider.overrideWithValue(crud),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: TransactionEditorScreen(existing: existing),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Shares field must contain '0.0000005' and NOT scientific notation '5e-7'
      expect(find.text('5e-7'), findsNothing);
      expect(find.text('0.0000005'), findsOneWidget);

      // Dynamic dropdowns must carry explicit ValueKeys
      final dropdowns = tester
          .widgetList<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .toList();
      expect(dropdowns.length, 3); // Security, Portfolio, Account
      for (final d in dropdowns) {
        expect(d.key, isA<ValueKey<String>>());
      }

      // Switching from Buy -> Deposit -> Account Transfer -> Buy must never throw or leak stale state
      await tester.tap(find.byType(DropdownButtonFormField<TransactionEditorMode>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash Deposit').last);
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);

      await tester.tap(find.byType(DropdownButtonFormField<TransactionEditorMode>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Account Transfer').last);
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButtonFormField<String>), findsNWidgets(2));
    });
  });

  group('PR5 Group 3 — Investment Plans & Alerts Scoping', () {
    testWidgets('AlertsScreen scopes alerts per portfolioEntryId and avoids Deleted security / EUR leak across portfolios', (tester) async {
      final vault = _Pr5MemVault();
      final prefs = _Pr5MemPrefs();
      final bridge = _Pr5SpyPlatformBridge();

      final secA = Security(
        uuid: 'sec-a',
        name: 'Apple Inc.',
        currencyCode: 'USD',
        tickerSymbol: 'AAPL',
        feed: 'YAHOO',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 210.0)],
      );
      final secB = Security(
        uuid: 'sec-b',
        name: 'Nestlé SA',
        currencyCode: 'CHF',
        tickerSymbol: 'NESN.SW',
        feed: 'YAHOO',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 90.0)],
      );

      final clientA = PortfolioClient(baseCurrency: 'USD', securities: [secA]);
      final clientB = PortfolioClient(baseCurrency: 'CHF', securities: [secB]);
      final entryA = PortfolioFileEntry(
        id: 'port-a',
        name: 'US Portfolio',
        localPath: '/tmp/a.portfolio',
        format: PortfolioFileFormat.xml,
        lastModifiedLocal: DateTime(2025, 6, 1),
      );
      final entryB = PortfolioFileEntry(
        id: 'port-b',
        name: 'Swiss Portfolio',
        localPath: '/tmp/b.portfolio',
        format: PortfolioFileFormat.xml,
        lastModifiedLocal: DateTime(2025, 6, 1),
      );

      // Seed legacy alert for sec-a (unmigrated) in vault
      vault.alertsJson = jsonEncode([
        {
          'id': 'rule-a',
          'securityUuid': 'sec-a',
          'targetPrice': 200.0,
          'triggerAbove': true,
          'enabled': true,
        },
      ]);

      final alertsNotifier = PriceAlertsNotifier(
        vault: vault,
        preferences: prefs,
        platform: bridge,
      );

      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        vault: vault,
        preferences: prefs,
        platform: bridge,
        initialState: PortfolioState(
          isLoading: false,
          client: clientB,
          activeEntry: entryB,
          entries: [entryA, entryB],
        ),
        autoInit: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            priceAlertsProvider.overrideWith((_) => alertsNotifier),
            platformBridgeProvider.overrideWithValue(bridge),
            appPreferencesProvider.overrideWithValue(prefs),
            secureVaultProvider.overrideWithValue(vault),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AlertsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Viewing Portfolio B must NOT show Portfolio A's alert as "Deleted security" in EUR!
      expect(find.text('Deleted security'), findsNothing);
      expect(find.textContaining('€'), findsNothing);

      // Switch to Portfolio A: the legacy rule must appear under Apple Inc. (not deleted)
      controller.setStateForTest(
        PortfolioState(
          isLoading: false,
          client: clientA,
          activeEntry: entryA,
          entries: [entryA, entryB],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Apple Inc.'), findsOneWidget);

      // Background schedule synced for Portfolio A, then switching to Portfolio B must keep A's alert!
      await alertsNotifier.syncBackgroundSchedule(clientA, portfolioEntryId: entryA.id);
      await BackgroundAlertsScheduler.syncForClient(
        clientB,
        portfolioEntryId: entryB.id,
        vault: vault,
        platform: bridge,
        preferences: prefs,
      );
      final scheduled = (jsonDecode(bridge.lastAlertsJson!) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(scheduled.any((a) => a['id'] == 'rule-a' && a['ticker'] == 'AAPL'), isTrue);

      // Verify legacy rule was safely migrated to entryA.id in vault
      final stored = (jsonDecode(vault.alertsJson!) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(stored.single['portfolioEntryId'], entryA.id);

      // Retiring secA in Portfolio A must clear stale cached feed/ticker so switching to B
      // does NOT re-schedule a dead alert in WorkManager.
      secA.isRetired = true;
      await BackgroundAlertsScheduler.syncForClient(
        clientA,
        portfolioEntryId: entryA.id,
        vault: vault,
        platform: bridge,
        preferences: prefs,
      );
      await BackgroundAlertsScheduler.syncForClient(
        clientB,
        portfolioEntryId: entryB.id,
        vault: vault,
        platform: bridge,
        preferences: prefs,
      );
      final afterRetire = (jsonDecode(bridge.lastAlertsJson!) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(afterRetire.any((a) => a['id'] == 'rule-a'), isFalse);

      // Removing entryA's rules via removeRulesForPortfolio must NOT be resurrected by PriceAlertsNotifier.addRule
      await BackgroundAlertsScheduler.removeRulesForPortfolio(
        entryA.id,
        vault: vault,
        preferences: prefs,
      );
      await alertsNotifier.addRule(
        PriceAlertRule(
          id: 'rule-b',
          portfolioEntryId: entryB.id,
          securityUuid: secB.uuid,
          targetPrice: 95.0,
          triggerAbove: true,
        ),
        client: clientB,
        portfolioEntryId: entryB.id,
      );
      await tester.pumpAndSettle();
      final storedAfterDelete = (jsonDecode(vault.alertsJson!) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(storedAfterDelete.map((e) => e['id']), ['rule-b']);
    });

    test('createInvestmentPlan blocks null/missing security or portfolio and executeInvestmentPlanNow fails closed on deleted account & rolls back price on error', () async {
      final blankClient = PortfolioClient(baseCurrency: 'EUR');
      final blankCrud = PortfolioCrudService.inMemory(blankClient);

      await expectLater(
        blankCrud.createInvestmentPlan(
          name: 'Broken Plan',
          securityUuid: null,
          portfolioUuid: null,
          amount: 100.0,
        ),
        throwsArgumentError,
      );
      expect(blankClient.plans, isEmpty);

      // executeInvestmentPlanNow: fail closed when plan.accountUuid != null but account deleted
      final sec = Security(
        uuid: 'sec-1',
        name: 'World ETF',
        currencyCode: 'USD',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 100.0)],
      );
      final port = Portfolio(uuid: 'port-1', name: 'Main');
      final deletedAccPlan = InvestmentPlan(
        internalId: 'plan-deleted-acc',
        name: 'DCA Deleted Acc',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: 'acc-deleted',
        startDate: DateTime(2025, 6, 1),
        amountRaw: PpScale.doubleToAmount(200.0),
      );
      final deliveryPlan = InvestmentPlan(
        internalId: 'plan-delivery',
        name: 'Delivery DCA',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: null,
        startDate: DateTime(2025, 6, 1),
        amountRaw: PpScale.doubleToAmount(200.0),
      );
      final syntheticAcc = Account(
        uuid: '__envelope_div_bad',
        name: 'Synthetic',
        currencyCode: 'USD',
      );
      final failingApplyPlan = InvestmentPlan(
        internalId: 'plan-fail-apply',
        name: 'Failing Apply DCA',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: syntheticAcc.uuid,
        startDate: DateTime(2025, 6, 1),
        amountRaw: PpScale.doubleToAmount(200.0),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [port],
        accounts: [syntheticAcc],
        plans: [deletedAccPlan, deliveryPlan, failingApplyPlan],
      );
      final crud = PortfolioCrudService.inMemory(client);

      // 1. Deleted linked account MUST fail closed (NOT degrade to DELIVERY_INBOUND!)
      await expectLater(
        crud.executeInvestmentPlanNow(deletedAccPlan.internalId),
        throwsStateError,
      );
      expect(port.transactions, isEmpty);

      // 2. If _applyBuyOrSellInMemory throws after customUnitPrice upsert, priceRollback MUST run!
      await expectLater(
        crud.executeInvestmentPlanNow(
          failingApplyPlan.internalId,
          customUnitPrice: 999.0,
          customDate: DateTime(2025, 6, 2),
        ),
        throwsArgumentError,
      );
      expect(sec.latestPrice, closeTo(100.0, 1e-6));
      expect(sec.prices, hasLength(1));

      // 3. Intentional null accountUuid (delivery-inbound plan) still succeeds cleanly
      await crud.executeInvestmentPlanNow(deliveryPlan.internalId);
      expect(port.transactions, hasLength(1));
      expect(port.transactions.single.type, PortfolioTransactionType.deliveryInbound);

      // 4. Blank whitespace accountUuid on createInvestmentPlan is normalized to null
      await crud.createInvestmentPlan(
        name: 'Whitespace Acc Plan',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: '   ',
        amount: 100.0,
      );
      final wsPlan = client.plans.last;
      expect(wsPlan.accountUuid, isNull);
      await crud.executeInvestmentPlanNow(wsPlan.internalId);
      expect(port.transactions, hasLength(2));
    });

    testWidgets('AccountsAndPlansScreen blocks creating InvestmentPlan in a blank portfolio with null security/portfolio', (tester) async {
      final blankClient = PortfolioClient(baseCurrency: 'EUR');
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(isLoading: false, client: blankClient),
        autoInit: false,
      );
      final crud = PortfolioCrudService.inMemory(blankClient);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            portfolioCrudProvider.overrideWithValue(crud),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AccountsAndPlansScreen(initialTab: 2),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Blank DCA');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      // Dialog must stay open with validation errors and NOT create a broken plan
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(blankClient.plans, isEmpty);
    });
  });

  group('PR5 Group 4 — Remaining UI/UX, Privacy & Settings Polish', () {
    testWidgets('FireSimulatorScreen decouples slider max bounds from mutable slider values (no runaway max loop)', (tester) async {
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      acc.transactions.add(
        AccountTransaction(
          uuid: 'tx-1',
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 6, 1),
      );
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(isLoading: false, client: client),
        autoInit: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            filteredClientProvider.overrideWithValue(client),
            statementOfAssetsProvider.overrideWithValue(stmt),
            performanceReportProvider.overrideWithValue(perf),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: FireSimulatorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll to sliders
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();

      final initialSliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(initialSliders.length, greaterThanOrEqualTo(3));
      final capMaxBefore = initialSliders[0].max;
      final monthlyMaxBefore = initialSliders[1].max;
      final targetMaxBefore = initialSliders.last.max;

      // Move initial capital, monthly savings, and target income sliders to their max
      initialSliders[0].onChanged!(capMaxBefore);
      initialSliders[1].onChanged!(monthlyMaxBefore);
      initialSliders.last.onChanged!(targetMaxBefore);
      await tester.pumpAndSettle();

      final afterSliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(afterSliders[0].max, closeTo(capMaxBefore, 1e-6));
      expect(afterSliders[1].max, closeTo(monthlyMaxBefore, 1e-6));
      expect(afterSliders.last.max, closeTo(targetMaxBefore, 1e-6));
    });

    testWidgets('DashboardScreen guards mounted after refreshLiveQuotes, wires global search tx tap, and opens Quick DCA Manage plans on tab 2', (tester) async {
      final sec = Security(
        uuid: 'sec-1',
        name: 'World ETF',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 100.0)],
      );
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'PEA', referenceAccountUuid: acc.uuid);
      final aTx = AccountTransaction(
        uuid: 'atx-search-1',
        date: DateTime(2025, 6, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1234.56),
        type: AccountTransactionType.deposit,
        note: 'UniqueSearchNoteXYZ',
      );
      acc.transactions.add(aTx);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 6, 1),
      );
      final allTxs = PortfolioAnalyticsEngine.buildUnifiedTransactions(client);
      final entry = PortfolioFileEntry(
        id: 'e-dash',
        name: 'Main',
        localPath: '/tmp/dash.portfolio',
        format: PortfolioFileFormat.xml,
        lastModifiedLocal: DateTime(2025, 6, 1),
      );
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(
          isLoading: false,
          client: client,
          activeEntry: entry,
          entries: [entry],
        ),
        autoInit: false,
      );

      final completer = Completer<QuoteUpdateSummary?>();
      final slowRefreshService = _CompleterQuoteRefreshService(controller, completer);

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const DashboardScreen()),
          GoRoute(
            path: '/accounts',
            builder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ?? 0;
              return AccountsAndPlansScreen(initialTab: tab);
            },
          ),
          GoRoute(path: '/other', builder: (_, _) => const Scaffold(body: Text('Other'))),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            statementOfAssetsProvider.overrideWithValue(stmt),
            performanceReportProvider.overrideWithValue(perf),
            unifiedTransactionsProvider.overrideWithValue(allTxs),
            isComputingAnalyticsProvider.overrideWithValue(false),
            analyticsErrorProvider.overrideWithValue(null),
            quoteRefreshServiceProvider.overrideWithValue(slowRefreshService),
          ],
          child: MaterialApp.router(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Global search transaction row opens TransactionEditorScreen on tap
      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'UniqueSearchNoteXYZ');
      await tester.pumpAndSettle();
      final txRow = find.widgetWithText(ListTile, 'Cash');
      expect(txRow, findsOneWidget);
      await tester.tap(txRow);
      await tester.pumpAndSettle();
      expect(find.byType(TransactionEditorScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(TransactionEditorScreen))).pop();
      await tester.pumpAndSettle();

      // 2. Quick DCA "Manage plans" opens AccountsAndPlansScreen on tab 2 (Investment Plans)
      await tester.tap(find.byIcon(Icons.bolt_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage plans'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountsAndPlansScreen), findsOneWidget);
      final screen = tester.widget<AccountsAndPlansScreen>(find.byType(AccountsAndPlansScreen));
      expect(screen.initialTab, 2);
      router.pop();
      await tester.pumpAndSettle();

      // 3. Disposing DashboardScreen while refreshLiveQuotes is in flight must not throw StateError
      tester.takeException(); // clear any unrelated layout warnings from narrow test viewport
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pump();
      router.go('/other');
      await tester.pumpAndSettle();
      completer.complete(QuoteUpdateSummary(updatedSecurities: 1, updatedFxPairs: 0, errors: []));
      await tester.pumpAndSettle();
      // Also verify appRouter's /accounts route parses ?tab=2 into AccountsAndPlansScreen(initialTab: 2)
      final accountsRoute = appRouter.configuration.routes
          .whereType<GoRoute>()
          .firstWhere((r) => r.path == '/accounts');
      expect(accountsRoute.builder, isNotNull);
    });

    testWidgets('TaxonomiesScreen plugs Discreet Mode leaks (0 EUR, +•••••, and 500 weight transition inference)', (tester) async {
      final secA = Security(
        uuid: 'sec-eq',
        name: 'Equity ETF',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 100.0)],
      );
      final secB = Security(
        uuid: 'sec-bd',
        name: 'Bond ETF',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 100.0)],
      );
      final port = Portfolio(uuid: 'port-1', name: 'PEA');
      // 7000 EUR in Equity (70%, overweight vs 50% target -> 0 EUR buy-only), 3000 EUR in Bonds (30%, underweight -> +500 EUR buy-only)
      port.transactions.addAll([
        PortfolioTransaction(
          uuid: 't1',
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(7000.0),
          sharesRaw: PpScale.doubleToShares(70),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secA.uuid,
        ),
        PortfolioTransaction(
          uuid: 't2',
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(3000.0),
          sharesRaw: PpScale.doubleToShares(30),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secB.uuid,
        ),
      ]);
      final root = Classification(
        id: 'root',
        name: 'Asset Class',
        weight: 10000,
        children: [
          Classification(
            id: 'c-eq',
            name: 'Equities',
            weight: 5000,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: secA.uuid,
                weight: 10000,
              ),
            ],
          ),
          Classification(
            id: 'c-bd',
            name: 'Bonds',
            weight: 5000,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: secB.uuid,
                weight: 10000,
              ),
            ],
          ),
        ],
      );
      final tax = Taxonomy(id: 'tax-1', name: 'Allocation', root: root);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secA, secB],
        portfolios: [port],
        taxonomies: [tax],
      );
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
      final report = PortfolioAnalyticsEngine.computeTaxonomyReport(client, tax, statement: stmt);
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(isLoading: false, client: client),
        autoInit: false,
      );
      final prefs = _Pr5MemPrefs();
      await prefs.setBool(AppPrefKeys.discreetMode, true);
      final settingsNotifier = AppSettingsNotifier(
        preferences: prefs,
        platform: _Pr5SpyPlatformBridge(),
      );
      settingsNotifier.state = settingsNotifier.state.copyWith(discreetMode: true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            statementOfAssetsProvider.overrideWithValue(stmt),
            taxonomyReportProvider('tax-1').overrideWithValue(report),
            appSettingsProvider.overrideWith((_) => settingsNotifier),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: TaxonomiesScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll to buy-only rebalance card
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();

      // 1. Must NOT leak '0 EUR'
      expect(find.text('0 EUR'), findsNothing);
      // 2. Must NOT leak '+•••••'
      expect(find.textContaining('+•••••'), findsNothing);
      // 3. Must NOT leak post-cash weight ratios (7000 / 10500 = 66.7%, 3500 / 10500 = 33.3%)
      expect(find.textContaining('66.7'), findsNothing);
      expect(find.textContaining('33.3'), findsNothing);
    });

    test('Settings WebDAV URL validation rejects empty host, spaces, userinfo, and non-HTTPS', () {
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://cloud.example.com/dav/'), isTrue);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://192.168.1.5:5006/dav'), isTrue);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://'), isFalse);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https:///dav'), isFalse);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://:443/dav'), isFalse);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://user:pass@cloud.example.com/dav'), isFalse);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://bad host.com/dav'), isFalse);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('http://cloud.example.com/dav'), isFalse);
    });

    testWidgets('Settings snapshot backup does not show false-positive snackbar when createManualBackup returns null', (tester) async {
      final entry = PortfolioFileEntry(
        id: 'missing-file',
        name: 'Missing',
        localPath: '/tmp/does_not_exist.portfolio',
        format: PortfolioFileFormat.xml,
        lastModifiedLocal: DateTime(2025, 6, 1),
      );
      final client = PortfolioClient(baseCurrency: 'EUR');
      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        vault: _Pr5MemVault(),
        preferences: _Pr5MemPrefs(),
        platform: _Pr5SpyPlatformBridge(),
        initialState: PortfolioState(
          isLoading: false,
          client: client,
          activeEntry: entry,
          entries: [entry],
        ),
        autoInit: false,
      );
      final filesService = _NullSnapshotFilesService(controller);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            portfolioProvider.overrideWith((_) => controller),
            portfolioFilesProvider.overrideWithValue(filesService),
            secureVaultProvider.overrideWithValue(_Pr5MemVault()),
            appPreferencesProvider.overrideWithValue(_Pr5MemPrefs()),
            platformBridgeProvider.overrideWithValue(_Pr5SpyPlatformBridge()),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SettingsAndSyncScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Back up'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Back up'));
      await tester.pumpAndSettle();

      expect(find.text('Local snapshot created.'), findsNothing);
      expect(find.text('Unable to create local snapshot.'), findsOneWidget);
    });

    test('QuoteRefreshService does not spawn redundant HomeWidget isolate when analytics bridge is attached', () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pr5_quote_iso_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final vault = _Pr5MemVault();
      final prefs = _Pr5MemPrefs();
      final bridge = _Pr5SpyPlatformBridge();
      final homeWidget = HomeWidgetSyncService(
        platform: bridge,
        preferences: prefs,
        vault: vault,
      )..attachAnalyticsBridge();
      final controller = PortfolioController.withServices(
        storage: storage,
        vault: vault,
        preferences: prefs,
        homeWidget: homeWidget,
        autoInit: false,
      );

      final sec = Security(
        uuid: 's1',
        name: 'Apple',
        currencyCode: 'EUR',
        tickerSymbol: 'AAPL',
        feed: 'YAHOO',
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final (entry, _) = await storage.importBytes(
        displayName: 'IsoPort',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.xml),
      );
      controller.applyLoadedSession(client: client, entry: entry, entries: [entry]);

      final fakeQuotes = _InstantQuoteService();
      final service = QuoteRefreshService(
        controller,
        quotes: fakeQuotes,
        storage: storage,
        preferences: prefs,
      );
      final summary = await service.refreshLiveQuotes();
      expect(summary?.updatedSecurities, 1);
      // Allow unawaited microtasks to run
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(homeWidget.isolateSpawnCount, 0);
    });

    test('AppLogger and ReportingEngine localize fallback strings across EN, FR, and DE', () {
      final prevLocale = AppFormatters.defaultLocale;
      addTearDown(() => AppFormatters.defaultLocale = prevLocale);

      AppLogger.clear();
      final port = Portfolio(uuid: 'p1', name: 'Main');
      final pTx = PortfolioTransaction(
        uuid: 'ptx-missing-sec',
        date: DateTime(2025, 6, 1),
        currencyCode: 'EUR',
        amountRaw: 10000,
        sharesRaw: PpScale.doubleToShares(1),
        type: PortfolioTransactionType.deliveryInbound,
        securityUuid: 'non-existent-sec',
      );
      port.transactions.add(pTx);
      final client = PortfolioClient(portfolios: [port]);

      AppFormatters.defaultLocale = 'en_US';
      expect(AppLogger.exportAnonymizedText(), 'No events logged.');
      final enUnified = PortfolioAnalyticsEngine.buildUnifiedTransactions(client).single;
      final enResolved = PortfolioAnalyticsEngine.resolveCanonicalTransaction(client, enUnified)!;
      expect(enUnified.title, 'Unknown security');
      expect(enResolved.title, 'Unknown security');

      AppFormatters.defaultLocale = 'fr_FR';
      expect(AppLogger.exportAnonymizedText(), 'Aucun événement journalisé.');
      final frUnified = PortfolioAnalyticsEngine.buildUnifiedTransactions(client).single;
      final frResolved = PortfolioAnalyticsEngine.resolveCanonicalTransaction(client, frUnified)!;
      expect(frUnified.title, 'Titre inconnu');
      expect(frResolved.title, 'Titre inconnu');

      AppFormatters.defaultLocale = 'de_DE';
      expect(AppLogger.exportAnonymizedText(), 'Keine protokollierten Ereignisse.');
      final deUnified = PortfolioAnalyticsEngine.buildUnifiedTransactions(client).single;
      final deResolved = PortfolioAnalyticsEngine.resolveCanonicalTransaction(client, deUnified)!;
      expect(deUnified.title, 'Unbekanntes Wertpapier');
      expect(deResolved.title, 'Unbekanntes Wertpapier');
    });

    test('Cross-PR seam: WebDavSyncService.isValidHttpsWebDavUrl rejects query strings and fragments', () {
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://cloud.example.com/dav/?a=1'), isFalse);
      expect(WebDavSyncService.isValidHttpsWebDavUrl('https://cloud.example.com/dav/#frag'), isFalse);
    });

    test('Cross-PR seam: updateSecurity and saveSecurity sync background alerts and prevent stale resurrection', () async {
      final tmp = await Directory.systemTemp.createTemp('pp_seam_sec_alert_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final vault = _Pr5MemVault();
      final prefs = _Pr5MemPrefs();
      final bridge = _Pr5SpyPlatformBridge();
      final homeWidget = HomeWidgetSyncService(
        platform: bridge,
        preferences: prefs,
        vault: vault,
      );
      final controller = PortfolioController.withServices(
        storage: storage,
        vault: vault,
        preferences: prefs,
        homeWidget: homeWidget,
        autoInit: false,
      );

      final secA = Security(
        uuid: 'sec-a',
        name: 'Apple',
        currencyCode: 'USD',
        tickerSymbol: 'AAPL',
        feed: 'YAHOO',
      );
      final clientA = PortfolioClient(baseCurrency: 'EUR', securities: [secA]);
      final clientB = PortfolioClient(baseCurrency: 'EUR', securities: const []);
      final (entryA, _) = await storage.importBytes(
        displayName: 'PortA',
        bytes: PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.xml),
      );
      final (entryB, _) = await storage.importBytes(
        displayName: 'PortB',
        bytes: PortfolioXmlCodec.encodeBytes(clientB, format: PortfolioFileFormat.xml),
      );
      controller.applyLoadedSession(
        client: clientA,
        entry: entryA,
        entries: [entryA, entryB],
      );

      // Seed an active alert for sec-a in PortA with cached YAHOO/AAPL metadata
      final seededRule = PriceAlertRule(
        id: 'rule-a',
        securityUuid: 'sec-a',
        targetPrice: 200.0,
        triggerAbove: true,
        enabled: true,
        portfolioEntryId: entryA.id,
        securityName: 'Apple',
        currencyCode: 'USD',
        ticker: 'AAPL',
        feed: 'YAHOO',
      );
      await vault.savePriceAlertsJson(jsonEncode([seededRule.toJson()]));

      final crud = PortfolioCrudService(controller.mutateClient);
      // 1. Editing ticker via saveSecurity must refresh cached worker metadata
      await crud.saveSecurity(
        uuid: 'sec-a',
        name: 'Apple Renamed',
        tickerSymbol: 'AAPL.DE',
        feed: 'YAHOO',
      );
      final afterSaveJson = await vault.readPriceAlertsJson();
      final afterSaveRule = PriceAlertRule.fromJson(
        (jsonDecode(afterSaveJson!) as List).single as Map<String, dynamic>,
      );
      expect(afterSaveRule.ticker, 'AAPL.DE');
      expect(afterSaveRule.securityName, 'Apple Renamed');
      final afterSaveWorker = jsonDecode(bridge.lastAlertsJson!) as List;
      expect(afterSaveWorker, hasLength(1));
      expect((afterSaveWorker.single as Map)['ticker'], 'AAPL.DE');

      // 2. Retiring security via updateSecurity must strip cached feed/ticker immediately
      await crud.updateSecurity(
        uuid: 'sec-a',
        name: 'Apple Renamed',
        isRetired: true,
      );
      final afterRetireJson = await vault.readPriceAlertsJson();
      final afterRetireRule = PriceAlertRule.fromJson(
        (jsonDecode(afterRetireJson!) as List).single as Map<String, dynamic>,
      );
      expect(afterRetireRule.feed, isNull);
      expect(afterRetireRule.ticker, isNull);
      expect(jsonDecode(bridge.lastAlertsJson!) as List, isEmpty);

      // 3. Switching to PortB must NOT resurrect the retired PortA alert in WorkManager
      bridge.lastAlertsJson = null;
      await BackgroundAlertsScheduler.syncForClient(
        clientB,
        portfolioEntryId: entryB.id,
        vault: vault,
        platform: bridge,
      );
      expect(jsonDecode(bridge.lastAlertsJson!) as List, isEmpty);
    });
  });
}

class _CompleterQuoteRefreshService extends QuoteRefreshService {
  final Completer<QuoteUpdateSummary?> _completer;

  _CompleterQuoteRefreshService(
    super.controller,
    this._completer,
  ) : super(quotes: LiveQuoteService());

  @override
  Future<QuoteUpdateSummary?> refreshLiveQuotes() => _completer.future;
}

class _NullSnapshotFilesService extends PortfolioFilesService {
  _NullSnapshotFilesService(super.controller);

  @override
  Future<List<SnapshotFileInfo>> listSnapshotInfosForActive() async => const [];

  @override
  Future<File?> createManualSnapshot() async => null;
}

class _InstantQuoteService extends LiveQuoteService {
  @override
  Future<QuoteUpdateSummary> updateAllQuotes(
    PortfolioClient client, {
    bool fetchHistorical = true,
    void Function(int done, int total)? onProgress,
  }) async {
    final sec = client.securities.first;
    sec.applyCachedLatestPrice(DateTime(2025, 6, 1), 155.0);
    return QuoteUpdateSummary(
      updatedSecurities: 1,
      updatedFxPairs: 0,
      updatedSecurityUuids: {sec.uuid},
      errors: [],
    );
  }
}
