import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

class _TestVault extends SecureVaultService {
  final (String, String, String)? webDavCreds;

  _TestVault({this.webDavCreds});

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => webDavCreds;

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => null;

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {}

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {}
}

class _ControlledSaveStorage extends PortfolioStorageRepository {
  int saveCalls = 0;
  Completer<void>? firstSaveEntered;
  Completer<void>? releaseFirstSave;
  bool failFirstSave = false;
  final List<int> accountCountsAtSaveStart = [];

  _ControlledSaveStorage({super.baseDirOverride});

  @override
  Future<PortfolioFileEntry> saveClient(
    PortfolioFileEntry entry,
    PortfolioClient client, {
    String? password,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) async {
    final callIdx = ++saveCalls;
    accountCountsAtSaveStart.add(client.accounts.length);
    if (callIdx == 1) {
      if (firstSaveEntered != null && !firstSaveEntered!.isCompleted) {
        firstSaveEntered!.complete();
      }
      if (releaseFirstSave != null) {
        await releaseFirstSave!.future;
      }
      if (failFirstSave) {
        throw const FileSystemException('Simulated disk full on M1');
      }
    }
    return super.saveClient(
      entry,
      client,
      password: password,
      forceOverwriteSaf: forceOverwriteSaf,
      includeCachedQuotes: includeCachedQuotes,
    );
  }
}

void main() {
  group('1.1 Scope Filter Transaction Integrity', () {
    test('unifiedTransactionsProvider returns canonical live transactions under Portfolio & Account scope filters and never leaks detached/synthetic objects', () async {
      final sharedAcc = Account(uuid: 'acc-shared', name: 'Shared Cash', currencyCode: 'EUR');
      final otherAcc = Account(uuid: 'acc-other', name: 'Other Cash', currencyCode: 'EUR');
      final portP = Portfolio(uuid: 'port-p', name: 'Portfolio P', referenceAccountUuid: sharedAcc.uuid);
      final portQ = Portfolio(uuid: 'port-q', name: 'Portfolio Q', referenceAccountUuid: sharedAcc.uuid);
      final sec = Security(uuid: 'sec-1', name: 'World ETF', currencyCode: 'EUR');

      final buyP = PortfolioTransaction(
        uuid: 'tx-buy-p',
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final buyAccP = AccountTransaction(
        uuid: 'tx-buy-acc-p',
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: AccountTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final buyCross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portP.uuid,
        portfolioTransactionUuid: buyP.uuid,
        accountUuid: sharedAcc.uuid,
        accountTransactionUuid: buyAccP.uuid,
      );
      buyP.crossEntry = buyCross;
      buyAccP.crossEntry = buyCross;
      portP.transactions.add(buyP);
      sharedAcc.transactions.add(buyAccP);

      portQ.transactions.add(
        PortfolioTransaction(
          uuid: 'tx-buy-q',
          date: DateTime(2026, 1, 11),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      );

      final divTx = AccountTransaction(
        uuid: 'tx-div-shared',
        date: DateTime(2026, 3, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(100.0),
        type: AccountTransactionType.dividends,
        securityUuid: sec.uuid,
      );
      sharedAcc.transactions.add(divTx);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [sharedAcc, otherAcc],
        portfolios: [portP, portQ],
      );

      final ctrl = PortfolioController(
        storage: PortfolioStorageRepository(),
        autoInit: false,
      );
      ctrl.setStateForTest(PortfolioState(client: client, revision: 1));

      final container = ProviderContainer(
        overrides: [
          portfolioProvider.overrideWith((_) => ctrl),
          useIsolateAnalyticsProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      // Filter by Portfolio P (shared ref account -> envelope_filter clones portP, rewrites BUY -> DELIVERY_INBOUND,
      // and creates synthetic __envelope_div_* account with 50% scaled dividend).
      ctrl.setScopeFilter(portfolioUuid: portP.uuid);
      final scopedTxs = container.read(unifiedTransactionsProvider);

      final buyUnified = scopedTxs.firstWhere((t) => t.id == 'tx-buy-p');
      expect(identical(buyUnified.portfolio, portP), isTrue);
      expect(identical(buyUnified.portfolioTx, buyP), isTrue);
      expect(identical(buyUnified.account, sharedAcc), isTrue);
      expect(identical(buyUnified.accountTx, buyAccP), isTrue);
      expect(buyUnified.typeLabelKey, 'BUY');

      final divUnified = scopedTxs.firstWhere((t) => t.id == 'tx-div-shared');
      expect(identical(divUnified.account, sharedAcc), isTrue);
      expect(identical(divUnified.accountTx, divTx), isTrue);
      expect(divUnified.amountNative, closeTo(100.0, 1e-6)); // Unscaled real dividend!
      expect(
        PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(divUnified.account!.uuid),
        isFalse,
      );

      // Filter by Shared Cash Account -> BUY must remain canonical BUY (not rewritten REMOVAL!)
      ctrl.setScopeFilter(accountUuid: sharedAcc.uuid);
      final accScopedTxs = container.read(unifiedTransactionsProvider);
      final accBuyUnified = accScopedTxs.firstWhere((t) => t.id == 'tx-buy-p');
      expect(accBuyUnified.typeLabelKey, 'BUY');
      expect(identical(accBuyUnified.portfolio, portP), isTrue);
      expect(identical(accBuyUnified.account, sharedAcc), isTrue);
    });

    test('Defense-in-depth: PortfolioCrudService & resolveCanonicalTransaction handle detached scoped clones and reject synthetic envelope accounts without corruption', () async {
      final sharedAcc = Account(uuid: 'acc-shared', name: 'Shared Cash', currencyCode: 'EUR');
      final portP = Portfolio(uuid: 'port-p', name: 'Portfolio P', referenceAccountUuid: sharedAcc.uuid);
      final portQ = Portfolio(uuid: 'port-q', name: 'Portfolio Q', referenceAccountUuid: sharedAcc.uuid);
      final sec = Security(uuid: 'sec-1', name: 'ETF', currencyCode: 'EUR');

      final buyP = PortfolioTransaction(
        uuid: 'tx-buy-p',
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final buyAccP = AccountTransaction(
        uuid: 'tx-buy-acc-p',
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1000.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: AccountTransactionType.buy,
        securityUuid: sec.uuid,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portP.uuid,
        portfolioTransactionUuid: buyP.uuid,
        accountUuid: sharedAcc.uuid,
        accountTransactionUuid: buyAccP.uuid,
      );
      buyP.crossEntry = cross;
      buyAccP.crossEntry = cross;
      portP.transactions.add(buyP);
      sharedAcc.transactions.add(buyAccP);
      portQ.transactions.add(
        PortfolioTransaction(
          uuid: 'tx-buy-q',
          date: DateTime(2026, 1, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      );
      sharedAcc.transactions.add(
        AccountTransaction(
          uuid: 'tx-div-1',
          date: DateTime(2026, 3, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.dividends,
          securityUuid: sec.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [sharedAcc],
        portfolios: [portP, portQ],
      );

      // Build detached filtered client (which clones portP, rewrites buyP, and creates __envelope_div_*)
      final filtered = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: portP.uuid);
      final detachedTxs = PortfolioAnalyticsEngine.buildUnifiedTransactions(filtered);
      final detachedBuy = detachedTxs.firstWhere((t) => t.id == 'tx-buy-p');
      final syntheticDiv = detachedTxs.firstWhere((t) => t.id == 'tx-div-1');
      expect(PortfolioAnalyticsEngine.isSyntheticEnvelopeAccountUuid(syntheticDiv.account!.uuid), isTrue);

      // resolveCanonicalTransaction maps synthetic scaled dividend back to real unscaled dividend
      final resolvedDiv = PortfolioAnalyticsEngine.resolveCanonicalTransaction(client, syntheticDiv)!;
      expect(identical(resolvedDiv.account, sharedAcc), isTrue);
      expect(resolvedDiv.amountNative, closeTo(100.0, 1e-6));

      final crud = PortfolioCrudService.inMemory(client);

      // Refuses mutating synthetic account directly
      await expectLater(
        () => crud.addAccountTransaction(
          accountUuid: syntheticDiv.account!.uuid,
          date: DateTime(2026, 3, 1),
          type: AccountTransactionType.dividends,
          amount: 50.0,
          securityUuid: sec.uuid,
        ),
        throwsArgumentError,
      );

      // Editing via UUIDs resolved from detached clone MUST NOT duplicate UUIDs
      await crud.addBuyOrSell(
        portfolioUuid: detachedBuy.portfolio!.uuid,
        accountUuid: sharedAcc.uuid,
        securityUuid: sec.uuid,
        date: DateTime(2026, 1, 10),
        type: PortfolioTransactionType.buy,
        shares: 12.0,
        totalAmount: 1200.0,
        currencyCode: 'EUR',
        existingTxUuid: detachedBuy.portfolioTx!.uuid,
        originalPortfolioUuid: detachedBuy.portfolio!.uuid,
      );
      expect(portP.transactions, hasLength(1));
      expect(portP.transactions.single.uuid, 'tx-buy-p');
      expect(portP.transactions.single.shares, closeTo(12.0, 1e-6));
      expect(sharedAcc.transactions.where((t) => t.type == AccountTransactionType.buy), hasLength(1));

      // Deleting via UUIDs deletes BOTH portfolio leg AND paired account leg
      await crud.deletePortfolioTransaction(
        detachedBuy.portfolio!.uuid,
        detachedBuy.portfolioTx!.uuid,
      );
      expect(portP.transactions, isEmpty);
      expect(sharedAcc.transactions.where((t) => t.type == AccountTransactionType.buy), isEmpty);
    });
  });

  group('1.2 PortfolioController Serialized Mutations', () {
    test('Concurrent M1 (failing) and M2 serialize strictly so M1 never encodes M2 and M1 rollback never wipes M2', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_serial_mut_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = _ControlledSaveStorage(baseDirOverride: tempDir);
      final initialClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-0', name: 'Initial', currencyCode: 'EUR')],
      );
      await repo.importBytes(
        displayName: 'SerialTest',
        bytes: PortfolioXmlCodec.encodeBytes(initialClient, format: PortfolioFileFormat.zip),
      );

      final ctrl = PortfolioController(storage: repo, autoInit: false);
      addTearDown(ctrl.dispose);
      final crud = PortfolioCrudService(ctrl.mutateClient);
      await ctrl.initialize();

      repo.firstSaveEntered = Completer<void>();
      repo.releaseFirstSave = Completer<void>();
      repo.failFirstSave = true;

      // Launch M1 (will pause inside saveClient, then fail and roll back)
      final m1Future = crud.saveAccount(
        uuid: 'acc-m1',
        name: 'Mutation 1',
        currencyCode: 'EUR',
      );
      await repo.firstSaveEntered!.future;

      // Launch M2 concurrently while M1 is still paused inside saveClient
      final m2Future = crud.saveAccount(
        uuid: 'acc-m2',
        name: 'Mutation 2',
        currencyCode: 'EUR',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // M2 must NOT have mutated client yet while M1 holds the lock!
      expect(ctrl.currentState.client!.accounts.any((a) => a.uuid == 'acc-m2'), isFalse);
      expect(repo.saveCalls, 1);

      // Release M1 -> M1 fails & rolls back acc-m1; THEN M2 runs cleanly on pre-M1 state!
      repo.releaseFirstSave!.complete();
      await expectLater(m1Future, throwsA(isA<FileSystemException>()));
      await m2Future;

      expect(repo.saveCalls, 2);
      // M1 saw [acc-0, acc-m1] (2 accounts), M2 saw [acc-0, acc-m2] (2 accounts, NOT 3!)
      expect(repo.accountCountsAtSaveStart, [2, 2]);

      final liveUuids = ctrl.currentState.client!.accounts.map((a) => a.uuid).toList();
      expect(liveUuids, ['acc-0', 'acc-m2']);

      // Persisted disk file also contains acc-0 + acc-m2 and NOT acc-m1
      final persisted = (await repo.listEntries()).single;
      final decoded = PortfolioXmlCodec.decodeBytes(await File(persisted.localPath).readAsBytes());
      expect(decoded.client.accounts.map((a) => a.uuid).toList(), ['acc-0', 'acc-m2']);
    });
  });

  group('1.3 iOS Sandbox Container Relocation & Registry Preservation', () {
    test('Relocating container directory rebases legacy & relative paths without erasing entries or cloud sync bindings', () async {
      SharedPreferences.setMockInitialValues({});
      final oldContainer = await Directory.systemTemp.createTemp('pp_ios_old_');
      final newContainer = await Directory.systemTemp.createTemp('pp_ios_new_');
      addTearDown(() async {
        if (await oldContainer.exists()) await oldContainer.delete(recursive: true);
        if (await newContainer.exists()) await newContainer.delete(recursive: true);
      });

      final oldRepo = PortfolioStorageRepository(baseDirOverride: oldContainer);
      final userClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-user', name: 'My Real Bank', currencyCode: 'EUR')],
      );
      final (imported, _) = await oldRepo.importBytes(
        displayName: 'My Real Portfolio',
        bytes: PortfolioXmlCodec.encodeBytes(userClient, format: PortfolioFileFormat.zip),
        driveFileId: 'drive-id-999',
        webdavHref: '/dav/real.portfolio',
        webdavEtag: '"etag-real"',
      );

      // Also simulate a legacy pre-fix SharedPreferences entry with NO `relativePath` key!
      final prefs = await SharedPreferences.getInstance();
      final rawList = (jsonDecode(prefs.getString('pp_portfolio_entries_v1')!) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      rawList.single.remove('relativePath');
      await prefs.setString('pp_portfolio_entries_v1', jsonEncode(rawList));

      // Move `portfolio_pulse/` from oldContainer -> newContainer (iOS container UUID rotation!)
      final oldStorageDir = Directory(p.join(oldContainer.path, 'portfolio_pulse'));
      final newStorageDir = Directory(p.join(newContainer.path, 'portfolio_pulse'));
      await oldStorageDir.rename(newStorageDir.path);
      expect(await File(imported.localPath).exists(), isFalse);

      // Launch app in newContainer
      final newRepo = PortfolioStorageRepository(baseDirOverride: newContainer);
      final ctrl = PortfolioController(storage: newRepo, autoInit: false);
      addTearDown(ctrl.dispose);
      await ctrl.initialize();

      // Must recover the user's real portfolio & bindings, NOT create a demo portfolio!
      final entries = await newRepo.listEntries();
      expect(entries, hasLength(1));
      expect(entries.single.id, imported.id);
      expect(entries.single.name, 'My Real Portfolio');
      expect(entries.single.driveFileId, 'drive-id-999');
      expect(entries.single.webdavHref, '/dav/real.portfolio');
      expect(entries.single.webdavEtag, '"etag-real"');
      expect(p.isWithin(newContainer.path, entries.single.localPath), isTrue);
      expect(await File(entries.single.localPath).exists(), isTrue);
      expect(ctrl.currentState.client!.findAccountByUuid('acc-user')!.name, 'My Real Bank');
    });

    test('Temporarily missing local file is never silently erased from registry by listEntries or _mutateRegistry', () async {
      SharedPreferences.setMockInitialValues({});
      final container = await Directory.systemTemp.createTemp('pp_ios_missing_');
      addTearDown(() async {
        if (await container.exists()) await container.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: container);
      final c = PortfolioClient(baseCurrency: 'EUR');
      final (entry, _) = await repo.importBytes(
        displayName: 'Cloud Bound',
        bytes: PortfolioXmlCodec.encodeBytes(c, format: PortfolioFileFormat.zip),
        driveFileId: 'drive-bound-1',
      );

      // Remove local file externally; registry MUST preserve entry & Drive binding!
      await File(entry.localPath).delete();
      final listed = await repo.listEntries();
      expect(listed, hasLength(1));
      expect(listed.single.driveFileId, 'drive-bound-1');
    });
  });

  group('1.4 Stock-Split Sidecar Cache Hydration Cliff Fix', () {
    test('Split-adjusted quotes_cache.json hydrates cleanly over pre-split .portfolio on restart without re-creating -90% cliff', () async {
      SharedPreferences.setMockInitialValues({'app_persist_quotes_to_file': false});
      final tempDir = await Directory.systemTemp.createTemp('pp_split_restart_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      // Desktop .portfolio holds pre-split 10x prices up to 2024-06-07
      final sec = Security(
        uuid: 'sec-nvda',
        name: 'NVDA',
        currencyCode: 'USD',
        tickerSymbol: 'NVDA',
        feed: 'YAHOO',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 5, 1), price: 1000.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 1200.0),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'USD', securities: [sec]);
      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final (entry, _) = await repo.importBytes(
        displayName: 'SplitTest',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip),
      );

      // Yahoo returns 10:1 split-adjusted prices across full history + post-split date
      final tsMay1 = DateTime.utc(2024, 5, 1, 20, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun7 = DateTime.utc(2024, 6, 7, 20, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun10 = DateTime.utc(2024, 6, 10, 20, 0).millisecondsSinceEpoch ~/ 1000;
      final mockHttp = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'meta': {
                    'currency': 'USD',
                    'gmtoffset': -14400,
                    'regularMarketPrice': 121.0,
                    'regularMarketTime': tsJun10,
                  },
                  'events': {
                    'splits': {
                      '$tsJun10': {'date': tsJun10, 'numerator': 10, 'denominator': 1},
                    },
                  },
                  'timestamp': [tsMay1, tsJun7, tsJun10],
                  'indicators': {
                    'quote': [
                      {'close': [100.0, 120.0, 121.0]},
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final ctrl1 = PortfolioController(storage: repo, autoInit: false);
      addTearDown(ctrl1.dispose);
      final quoteSvc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2024, 6, 11, 12, 0),
      );
      addTearDown(quoteSvc.close);
      final refreshSvc = QuoteRefreshService(ctrl1, quotes: quoteSvc);
      await ctrl1.initialize();
      await refreshSvc.refreshLiveQuotes();

      // Verify in-memory prices are smooth split-adjusted, while .portfolio on disk is untouched
      final diskAfterRefresh = PortfolioXmlCodec.decodeBytes(await File(entry.localPath).readAsBytes());
      expect(diskAfterRefresh.client.findSecurityByUuid('sec-nvda')!.prices.last.value, closeTo(1200.0, 1e-6));

      // Simulate app restart!
      final ctrl2 = PortfolioController(storage: repo, autoInit: false);
      addTearDown(ctrl2.dispose);
      await ctrl2.initialize();

      final restartedSec = ctrl2.currentState.client!.findSecurityByUuid('sec-nvda')!;
      expect(restartedSec.prices, hasLength(3));
      // NO -90% cliff (1200 -> 121): pre-split dates are hydrated at split-adjusted 100 & 120!
      expect(restartedSec.prices[0].value, closeTo(100.0, 1e-6));
      expect(restartedSec.prices[1].value, closeTo(120.0, 1e-6));
      expect(restartedSec.prices[2].value, closeTo(121.0, 1e-6));
      expect(restartedSec.latestPrice, closeTo(121.0, 1e-6));
    });
  });

  group('1.5 XML <dividendEvent> Lossless Round-Trip', () {
    test('Decodes and preserves <dividendEvent> with paymentDate & amount alongside <event> elements', () {
      const xml = '''<?xml version="1.0" encoding="utf-8"?>
<client>
  <version>68</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security>
      <uuid>sec-div-1</uuid>
      <name>Dividend Corp</name>
      <currencyCode>USD</currencyCode>
      <prices/>
      <events>
        <event>
          <date>2024-06-10</date>
          <type>STOCK_SPLIT</type>
          <details>4:1</details>
        </event>
        <dividendEvent>
          <date>2024-05-10</date>
          <type>DIVIDEND_PAYMENT</type>
          <details>Q1 2024</details>
          <source>divvydiary.com</source>
          <paymentDate>2024-05-16</paymentDate>
          <amount currency="USD" amount="25"/>
        </dividendEvent>
        <dividendEvent>
          <date>2024-08-10</date>
          <type>DIVIDEND_PAYMENT</type>
          <paymentDate>2024-08-16</paymentDate>
          <amount currency="USD" amount="26"/>
        </dividendEvent>
      </events>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists/>
  <accounts/>
  <portfolios/>
  <plans/>
  <taxonomies/>
</client>''';

      final client = PortfolioXmlCodec.decodeXml(xml);
      final sec = client.securities.single;
      expect(sec.events, hasLength(3));
      expect(sec.events[0].xmlTagName, 'event');
      expect(sec.events[0].type, 'STOCK_SPLIT');
      expect(sec.events[1].xmlTagName, 'dividendEvent');
      expect(sec.events[1].type, 'DIVIDEND_PAYMENT');
      expect(sec.events[1].source, 'divvydiary.com');
      expect(sec.events[2].xmlTagName, 'dividendEvent');

      // Re-encode and verify XML elements and preserved children survive round-trip
      final encodedXml = PortfolioXmlCodec.encodeXml(client);
      final doc = XmlDocument.parse(encodedXml);
      final eventsEl = doc.findAllElements('events').single;
      final divEvents = eventsEl.findElements('dividendEvent').toList();
      final plainEvents = eventsEl.findElements('event').toList();

      expect(plainEvents, hasLength(1));
      expect(divEvents, hasLength(2));
      expect(divEvents[0].getElement('paymentDate')?.innerText, '2024-05-16');
      expect(divEvents[0].getElement('amount')?.getAttribute('currency'), 'USD');
      expect(divEvents[0].getElement('amount')?.getAttribute('amount'), '25');
      expect(divEvents[1].getElement('paymentDate')?.innerText, '2024-08-16');

      // Second decode stays identical
      final reparsed = PortfolioXmlCodec.decodeXml(encodedXml);
      expect(reparsed.securities.single.events, hasLength(3));
      expect(reparsed.securities.single.events[1].xmlTagName, 'dividendEvent');
    });
  });

  group('1.6 Protobuf transferIn Preservation (Unpaired & Orphaned)', () {
    test('Unpaired and orphaned portfolio & account transferIn transactions round-trip as transferIn without reversal or deletion', () {
      final sec = Security(uuid: 'sec-1', name: 'ETF', currencyCode: 'EUR');
      final portA = Portfolio(uuid: 'port-a', name: 'Port A');
      final portB = Portfolio(uuid: 'port-b', name: 'Port B');
      final accA = Account(uuid: 'acc-a', name: 'Acc A', currencyCode: 'EUR');
      final accB = Account(uuid: 'acc-b', name: 'Acc B', currencyCode: 'EUR');

      // 1. Unpaired portfolio transferIn (no crossEntry)
      portB.transactions.add(
        PortfolioTransaction(
          uuid: 'ptx-unpaired-in',
          date: DateTime(2026, 2, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          sharesRaw: PpScale.doubleToShares(5.0),
          type: PortfolioTransactionType.transferIn,
          securityUuid: sec.uuid,
          note: 'Unpaired Sec In',
        ),
      );
      // 2. Orphaned portfolio transferIn (crossEntry points to missing transferOut)
      portB.transactions.add(
        PortfolioTransaction(
          uuid: 'ptx-orphaned-in',
          date: DateTime(2026, 2, 2),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(700.0),
          sharesRaw: PpScale.doubleToShares(7.0),
          type: PortfolioTransactionType.transferIn,
          securityUuid: sec.uuid,
          note: 'Orphaned Sec In',
          crossEntry: CrossEntryRef(
            type: CrossEntryType.portfolioTransfer,
            portfolioFromUuid: 'missing-port',
            portfolioFromTxUuid: 'missing-tx-out',
            portfolioToUuid: portB.uuid,
            portfolioToTxUuid: 'ptx-orphaned-in',
          ),
        ),
      );
      // 3. Unpaired account transferIn (no crossEntry)
      accB.transactions.add(
        AccountTransaction(
          uuid: 'atx-unpaired-in',
          date: DateTime(2026, 2, 3),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(300.0),
          type: AccountTransactionType.transferIn,
          note: 'Unpaired Cash In',
        ),
      );
      // 4. Orphaned account transferIn (crossEntry points to deleted transferOut in accA)
      accB.transactions.add(
        AccountTransaction(
          uuid: 'atx-orphaned-in',
          date: DateTime(2026, 2, 4),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(400.0),
          type: AccountTransactionType.transferIn,
          note: 'Orphaned Cash In',
          crossEntry: CrossEntryRef(
            type: CrossEntryType.accountTransfer,
            accountFromUuid: accA.uuid,
            accountFromTxUuid: 'deleted-cash-out',
            accountToUuid: accB.uuid,
            accountToTxUuid: 'atx-orphaned-in',
          ),
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [portA, portB],
        accounts: [accA, accB],
      );

      final bytes = PortfolioProtobufCodec.encode(client);
      final decoded = PortfolioProtobufCodec.decode(bytes);

      final decPortB = decoded.findPortfolioByUuid('port-b')!;
      expect(decPortB.transactions, hasLength(2));
      for (final tx in decPortB.transactions) {
        expect(tx.type, PortfolioTransactionType.transferIn);
      }
      expect(decPortB.transactions.map((t) => t.uuid).toSet(), {'ptx-unpaired-in', 'ptx-orphaned-in'});

      final decAccB = decoded.findAccountByUuid('acc-b')!;
      expect(decAccB.transactions, hasLength(2));
      for (final tx in decAccB.transactions) {
        expect(tx.type, AccountTransactionType.transferIn);
      }
      expect(decAccB.transactions.map((t) => t.uuid).toSet(), {'atx-unpaired-in', 'atx-orphaned-in'});
    });
  });

  group('1.7 WebDAV ETag-Absent Protection, Bidirectional Download & Conflict ETag Clearing', () {
    test('Missing ETag never forces unconditional PUT, remote-newer downloads when !hasUnsyncedChanges, and conflict reload without ETag clears stale ETag', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_webdav_17_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final v1Client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'V1 Local', currencyCode: 'EUR')],
      );
      final v1Bytes = PortfolioXmlCodec.encodeBytes(v1Client, format: PortfolioFileFormat.zip);

      final v2RemoteClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'V2 Desktop Remote', currencyCode: 'EUR')],
      );
      final v2RemoteBytes =
          PortfolioXmlCodec.encodeBytes(v2RemoteClient, format: PortfolioFileFormat.zip);

      // 1. Linked entry with null ETag & unsynced local changes -> MUST NOT force PUT!
      final (noEtagEntry, _) = await repo.importBytes(
        displayName: 'SynologyNoEtag',
        bytes: v1Bytes,
        webdavHref: '/dav/SynologyNoEtag.portfolio',
        webdavEtag: null,
      );
      await repo.updateEntryMetadata(
        noEtagEntry.id,
        (e) => e.copyWith(webdavLastSyncedMd5: 'stale-webdav-md5'),
      );

      int putCount = 0;
      String? serverEtag; // Server omits ETag
      Uint8List serverBytes = v2RemoteBytes;

      final mockHttp = MockClient.streaming((req, bodyStream) async {
        final etagHeader = serverEtag;
        if (req.method == 'HEAD') {
          return http.StreamedResponse(
            const Stream.empty(),
            200,
            headers: {'etag': ?etagHeader},
          );
        }
        if (req.method == 'GET') {
          return http.StreamedResponse(
            Stream.value(serverBytes),
            200,
            headers: {'etag': ?etagHeader},
          );
        }
        if (req.method == 'PUT') {
          putCount++;
          serverBytes = await bodyStream.toBytes();
          return http.StreamedResponse(
            const Stream.empty(),
            204,
            headers: {'etag': ?etagHeader},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final webDav = WebDavSyncService(httpClient: mockHttp);
      addTearDown(webDav.close);
      final vault = _TestVault(webDavCreds: ('https://nas.example.com/dav/', 'alice', 'pw'));

      final ctrl = PortfolioController(storage: repo, vault: vault, autoInit: false);
      addTearDown(ctrl.dispose);
      final sync = SyncCoordinator(controller: ctrl, webDav: webDav);
      await ctrl.initialize();

      // Must fail closed as conflict with 0 PUTs when webdavEtag is null!
      final conflictRes = await sync.syncWithWebDav();
      expect(conflictRes.status, SyncStatus.conflict);
      expect(putCount, 0);

      // 2. When WebDAV is clean (webdavLastSyncedMd5 matches local) and remote is newer -> downloads remote (0 PUTs)!
      await repo.updateEntryMetadata(
        noEtagEntry.id,
        (e) => e.copyWith(
          webdavEtag: '"etag-v1"',
          webdavLastSyncedMd5: md5.convert(v1Bytes).toString(),
        ),
      );
      await ctrl.initialize();
      serverEtag = '"etag-v2"';
      final dlRes = await sync.syncWithWebDav();
      expect(dlRes.status, SyncStatus.downloaded);
      expect(putCount, 0);
      expect(ctrl.currentState.client!.findAccountByUuid('acc-1')!.name, 'V2 Desktop Remote');
      expect(ctrl.currentState.activeEntry!.webdavEtag, '"etag-v2"');

      // 3. Conflict reload when GET & HEAD omit ETag clears stale webdavEtag (never retains '"etag-v2"')
      serverEtag = null;
      final reloadRes = await sync.resolveWebDavConflictKeepRemote('/dav/SynologyNoEtag.portfolio');
      expect(reloadRes.status, SyncStatus.downloaded);
      expect(ctrl.currentState.activeEntry!.webdavEtag, isNull);
    });
  });

  group('1.8 SAF Conflict Checks, Write Ordering & Dual-Sync Unsynced Flag', () {
    test('replaceFileBytesAtomic & restoreBackup check external SAF conflict before writing SAF', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_saf_18_conflict_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final c1 = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'a1', name: 'Initial', currencyCode: 'EUR')],
      );
      final c2 = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'a1', name: 'PC External Edit', currencyCode: 'EUR')],
      );
      final c3 = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'a1', name: 'Mobile Cloud Download', currencyCode: 'EUR')],
      );
      final bytes1 = PortfolioXmlCodec.encodeBytes(c1, format: PortfolioFileFormat.zip);
      final bytes2 = PortfolioXmlCodec.encodeBytes(c2, format: PortfolioFileFormat.zip);
      final bytes3 = PortfolioXmlCodec.encodeBytes(c3, format: PortfolioFileFormat.zip);

      Uint8List externalSafBytes = bytes1;
      int safWrites = 0;

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => externalSafBytes,
        safWriterOverride: (_, bytes) async {
          safWrites++;
          externalSafBytes = bytes;
          return true;
        },
      );

      final (entry, _) = await repo.importBytes(
        displayName: 'SafGuard',
        bytes: bytes1,
        safUri: 'content://org.syncthing/guard.portfolio',
      );
      final backupFile = (await repo.createManualBackup(entry))!;

      // PC modifies external SAF concurrently
      externalSafBytes = bytes2;

      // replaceFileBytesAtomic MUST throw SafConflictException and NOT clobber SAF!
      await expectLater(
        repo.replaceFileBytesAtomic(entry, bytes3, format: PortfolioFileFormat.zip),
        throwsA(isA<SafConflictException>()),
      );
      expect(safWrites, 0);
      expect(externalSafBytes, bytes2);

      // restoreBackup MUST throw SafConflictException and NOT clobber SAF!
      await expectLater(
        repo.restoreBackup(entry, backupFile),
        throwsA(isA<SafConflictException>()),
      );
      expect(safWrites, 0);
      expect(externalSafBytes, bytes2);
    });

    test('Dual-linked SAF + Drive/WebDAV keeps hasUnsyncedChanges == true after SAF write', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_saf_18_dual_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final c1 = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'a1', name: 'Dual', currencyCode: 'EUR')],
      );
      Uint8List externalSafBytes = PortfolioXmlCodec.encodeBytes(c1, format: PortfolioFileFormat.zip);

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => externalSafBytes,
        safWriterOverride: (_, bytes) async {
          externalSafBytes = bytes;
          return true;
        },
      );

      final (entry, client) = await repo.importBytes(
        displayName: 'DualSync',
        bytes: externalSafBytes,
        safUri: 'content://org.syncthing/dual.portfolio',
        driveFileId: 'drive-dual-1',
      );

      client.accounts.single.name = 'Edited Locally';
      final saved = await repo.saveClient(entry, client);
      // SAF hash updated & safDirty is false, while Drive hasn't been uploaded -> hasDriveUnsyncedChanges MUST stay true!
      expect(saved.lastKnownSafSha256, sha256.convert(externalSafBytes).toString());
      expect(saved.safDirty, isFalse);
      expect(saved.hasDriveUnsyncedChanges, isTrue);
      expect(saved.hasUnsyncedChanges, isTrue);

      final converted = await repo.convertEntryFormat(
        saved,
        client,
        targetFormat: PortfolioFileFormat.xml,
      );
      expect(converted.safDirty, isFalse);
      expect(converted.hasDriveUnsyncedChanges, isTrue);
      expect(converted.hasUnsyncedChanges, isTrue);
    });

    test('saveClient does not touch external SAF when local I/O fails before rename', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_saf_18_order_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final c1 = PortfolioClient(baseCurrency: 'EUR');
      final bytes1 = PortfolioXmlCodec.encodeBytes(c1, format: PortfolioFileFormat.zip);
      Uint8List externalSafBytes = bytes1;
      int safWrites = 0;

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => externalSafBytes,
        safWriterOverride: (_, bytes) async {
          safWrites++;
          externalSafBytes = bytes;
          return true;
        },
      );

      final (entry, client) = await repo.importBytes(
        displayName: 'OrderTest',
        bytes: bytes1,
        safUri: 'content://org.syncthing/order.portfolio',
      );

      // Replace localPath with a non-empty directory so tmpFile.rename(localPath) fails!
      await File(entry.localPath).delete();
      final blockerDir = await Directory(entry.localPath).create();
      await File(p.join(blockerDir.path, 'blocker')).writeAsString('x');

      await expectLater(
        repo.saveClient(entry, client),
        throwsA(isA<FileSystemException>()),
      );
      // External SAF MUST NOT have been written when local rename failed!
      expect(safWrites, 0);
      expect(externalSafBytes, bytes1);
    });

    test('loadFromEntry does not update lastKnownSafSha256 or clear hasUnsyncedChanges when local cache write fails', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_saf_18_cache_fail_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final c1 = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'a1', name: 'Old', currencyCode: 'EUR')],
      );
      final c2 = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'a1', name: 'New From SAF', currencyCode: 'EUR')],
      );
      final bytes1 = PortfolioXmlCodec.encodeBytes(c1, format: PortfolioFileFormat.zip);
      final bytes2 = PortfolioXmlCodec.encodeBytes(c2, format: PortfolioFileFormat.zip);
      final hash1 = sha256.convert(bytes1).toString();

      Uint8List externalSafBytes = bytes1;
      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => externalSafBytes,
      );

      final (entry, _) = await repo.importBytes(
        displayName: 'CacheFail',
        bytes: bytes1,
        safUri: 'content://org.syncthing/cachefail.portfolio',
      );
      expect(entry.lastKnownSafSha256, hash1);

      // External SAF updates to bytes2, but localPath is blocked by a non-empty directory so rename fails!
      externalSafBytes = bytes2;
      await File(entry.localPath).delete();
      final blockerDir = await Directory(entry.localPath).create();
      await File(p.join(blockerDir.path, 'blocker')).writeAsString('x');

      // Normal loadFromEntry decodes bytes2 in memory, but MUST NOT advance lastKnownSafSha256!
      final decoded = await repo.loadFromEntry(entry);
      expect(decoded.client.findAccountByUuid('a1')!.name, 'New From SAF');
      final refreshed = (await repo.listEntries()).single;
      expect(refreshed.lastKnownSafSha256, hash1);
    });
  });
}
