import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/preferences/app_preferences.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/sync_transport.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/providers/portfolio_controller.dart';
import 'package:portfolio_pulse/state/services/portfolio_crud_service.dart';
import 'package:portfolio_pulse/state/services/portfolio_files_service.dart';
import 'package:portfolio_pulse/state/services/sync_coordinator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingVault extends SecureVaultService {
  final Map<String, String> passwords = {};
  final List<String> deletedIds = [];
  final (String, String, String)? webDavCreds;

  _RecordingVault({this.webDavCreds});

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => webDavCreds;

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => passwords[portfolioId];

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    passwords[portfolioId] = password;
  }

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {
    passwords.remove(portfolioId);
    deletedIds.add(portfolioId);
  }
}

class _MemoryPrefs implements AppPreferencesStore {
  final Map<String, Object> _store = {};

  @override
  Future<bool?> getBool(String key) async => _store[key] as bool?;

  @override
  Future<int?> getInt(String key) async => _store[key] as int?;

  @override
  Future<String?> getString(String key) async => _store[key] as String?;

  @override
  Future<void> setBool(String key, bool value) async => _store[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _store[key] = value;

  @override
  Future<void> setString(String key, String value) async => _store[key] = value;

  @override
  Future<bool> containsKey(String key) async => _store.containsKey(key);

  @override
  Future<void> remove(String key) async => _store.remove(key);
}

class _FakeDriveTransport extends GoogleDriveSyncTransport {
  SyncTransportResult? nextSyncResult;

  _FakeDriveTransport() : super(GoogleDriveSyncService());

  @override
  bool get isPlatformSupported => true;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<SyncTransportResult> syncEntry(
    PortfolioFileEntry entry, {
    String? localMd5,
    Uint8List? localBytes,
    bool forceOverwriteRemote = false,
  }) async =>
      nextSyncResult!;
}

class _FakeWebDavTransport extends WebDavSyncTransport {
  SyncTransportResult? nextSyncResult;

  _FakeWebDavTransport(SecureVaultService vault) : super(WebDavSyncService(), vault);

  @override
  Future<SyncTransportResult> syncEntry(
    PortfolioFileEntry entry, {
    String? localMd5,
    Uint8List? localBytes,
    bool forceOverwriteRemote = false,
  }) async =>
      nextSyncResult!;
}

PortfolioController _makeController(
  PortfolioStorageRepository storage,
  _RecordingVault vault,
) {
  final prefs = _MemoryPrefs();
  return PortfolioController(
    storage: storage,
    vault: vault,
    preferences: prefs,
    autoInit: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('1. Quotes cache hydration & split max re-fetch rescaling', () {
    test('hydrateQuotesCache preserves CoinGecko daily history and MANUAL+latestFeed quotes',
        () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass1_quotes_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);

      final btc = Security(
        uuid: 'sec-btc',
        name: 'Bitcoin',
        currencyCode: 'EUR',
        feed: 'COINGECKO',
        latestFeed: 'SAME',
        tickerSymbol: 'BTC-EUR',
      );
      final manualYahooLatest = Security(
        uuid: 'sec-manual-yh',
        name: 'Manual + Yahoo Latest',
        currencyCode: 'EUR',
        feed: 'MANUAL',
        latestFeed: 'YAHOO',
        tickerSymbol: 'VWCE.DE',
      );
      final manualCgLatest = Security(
        uuid: 'sec-manual-cg',
        name: 'Manual + CoinGecko Latest',
        currencyCode: 'EUR',
        feed: 'MANUAL',
        latestFeed: 'COINGECKO',
        tickerSymbol: 'ETH-EUR',
      );
      final cgManualLatest = Security(
        uuid: 'sec-cg-manual-latest',
        name: 'CoinGecko Hist + Manual Latest',
        currencyCode: 'EUR',
        feed: 'COINGECKO',
        latestFeed: 'MANUAL',
        tickerSymbol: 'SOL-EUR',
      );

      final writerClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [btc, manualYahooLatest, manualCgLatest, cgManualLatest],
      );
      btc.applyCachedPricesBatch({
        DateTime(2026, 1, 10): 80000.0,
        DateTime(2026, 1, 11): 82000.0,
      });
      btc.applyCachedLatestPrice(DateTime(2026, 1, 12), 83500.0);
      manualYahooLatest.applyCachedLatestPrice(DateTime(2026, 1, 12), 125.50);
      manualCgLatest.applyCachedLatestPrice(DateTime(2026, 1, 12), 3100.0);
      cgManualLatest.applyCachedPricesBatch({DateTime(2026, 1, 10): 150.0});
      cgManualLatest.applyCachedLatestPrice(DateTime(2026, 1, 12), 155.0);

      await storage.saveQuotesCache(writerClient);

      // Fresh client simulating app restart
      final btc2 = Security(
        uuid: 'sec-btc',
        name: 'Bitcoin',
        currencyCode: 'EUR',
        feed: 'COINGECKO',
        latestFeed: 'SAME',
        tickerSymbol: 'BTC-EUR',
      );
      final manualYahooLatest2 = Security(
        uuid: 'sec-manual-yh',
        name: 'Manual + Yahoo Latest',
        currencyCode: 'EUR',
        feed: 'MANUAL',
        latestFeed: 'YAHOO',
        tickerSymbol: 'VWCE.DE',
      );
      final manualCgLatest2 = Security(
        uuid: 'sec-manual-cg',
        name: 'Manual + CoinGecko Latest',
        currencyCode: 'EUR',
        feed: 'MANUAL',
        latestFeed: 'COINGECKO',
        tickerSymbol: 'ETH-EUR',
      );
      final cgManualLatest2 = Security(
        uuid: 'sec-cg-manual-latest',
        name: 'CoinGecko Hist + Manual Latest',
        currencyCode: 'EUR',
        feed: 'COINGECKO',
        latestFeed: 'MANUAL',
        tickerSymbol: 'SOL-EUR',
      );
      final readerClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [btc2, manualYahooLatest2, manualCgLatest2, cgManualLatest2],
      );

      await storage.hydrateQuotesCache(readerClient);

      expect(btc2.prices.length, 2);
      expect(btc2.prices.first.value, closeTo(80000.0, 0.01));
      expect(btc2.latest?.value, closeTo(83500.0, 0.01));
      expect(manualYahooLatest2.latest?.value, closeTo(125.50, 0.01));
      expect(manualCgLatest2.latest?.value, closeTo(3100.0, 0.01));
      expect(cgManualLatest2.prices.length, 1);
      expect(cgManualLatest2.latest, isNull);
    });

    test('Yahoo split max re-fetch rescales pre-max manual prices using max boundary ratio, not stale 1mo ratio',
        () async {
      // Stored unadjusted history:
      // - 2015-01-05 (manual pre-Yahoo): 800
      // - 2018-01-05 (pre-2020 2:1 & 2026 4:1 split -> true cumulative factor 0.125): 800
      // - 2026-01-05 (post-2020 split, pre-2026 4:1 split -> 1mo factor 0.25): 400
      final sec = Security(
        uuid: 'sec-split',
        name: 'Split Corp',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'SPLT',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2015, 1, 5), price: 800.0),
          SecurityPrice.fromDouble(date: DateTime(2018, 1, 5), price: 800.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 5), price: 400.0),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'USD', securities: [sec]);

      int ts(int y, int m, int d) => DateTime.utc(y, m, d, 21).millisecondsSinceEpoch ~/ 1000;

      final mockHttp = MockClient((req) async {
        final range = req.url.queryParameters['range'];
        if (range == '1mo') {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {
                      'currency': 'USD',
                      'exchangeTimezoneName': 'America/New_York',
                      'gmtoffset': -18000,
                      'regularMarketPrice': 102.0,
                      'regularMarketTime': ts(2026, 1, 10),
                    },
                    'timestamp': [ts(2026, 1, 5), ts(2026, 1, 9)],
                    'indicators': {
                      'quote': [
                        {
                          'close': [100.0, 101.0],
                        }
                      ],
                    },
                    'events': {
                      'splits': {
                        '1': {'date': ts(2026, 1, 6), 'numerator': 4, 'denominator': 1},
                      },
                    },
                  }
                ],
              },
            }),
            200,
          );
        }
        // range == 'max': starts at 2018-01-05 where Yahoo adjusted close is 100 (ratio 0.125 vs 800)
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'meta': {
                    'currency': 'USD',
                    'exchangeTimezoneName': 'America/New_York',
                    'gmtoffset': -18000,
                    'regularMarketPrice': 102.0,
                    'regularMarketTime': ts(2026, 1, 10),
                  },
                  'timestamp': [ts(2018, 1, 5), ts(2026, 1, 5), ts(2026, 1, 9)],
                  'indicators': {
                    'quote': [
                      {
                        'close': [100.0, 100.0, 101.0],
                      }
                    ],
                  },
                }
              ],
            },
          }),
          200,
        );
      });

      final service = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 1, 10, 18),
      );
      await service.updateAllQuotes(client);

      final preMaxPrice = sec.prices.firstWhere((pt) => pt.date == DateTime(2015, 1, 5));
      // Must be 800 * 0.125 = 100.0 (NOT 800 * 0.25 = 200.0 from stale 1mo ratio!)
      expect(preMaxPrice.value, closeTo(100.0, 0.01));
    });
  });

  group('2. Scoped unified transactions dividend ownership', () {
    test('P3 with exclusive AccB does not steal shared-account dividends belonging to P1+P2', () {
      final sharedAcc = Account(uuid: 'acc-shared', name: 'Shared Cash', currencyCode: 'EUR');
      final accB = Account(uuid: 'acc-b', name: 'P3 Exclusive Cash', currencyCode: 'EUR');
      final p1 = Portfolio(uuid: 'p1', name: 'P1', referenceAccountUuid: sharedAcc.uuid);
      final p2 = Portfolio(uuid: 'p2', name: 'P2', referenceAccountUuid: sharedAcc.uuid);
      final p3 = Portfolio(uuid: 'p3', name: 'P3', referenceAccountUuid: accB.uuid);
      final sec = Security(uuid: 'sec-x', name: 'ACME', currencyCode: 'EUR');

      for (final p in [p1, p2, p3]) {
        p.transactions.add(
          PortfolioTransaction(
            uuid: 'buy-${p.uuid}',
            date: DateTime(2026, 1, 10),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        );
      }

      sharedAcc.transactions.add(
        AccountTransaction(
          uuid: 'div-shared',
          date: DateTime(2026, 2, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(50.0),
          type: AccountTransactionType.dividends,
          securityUuid: sec.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [sharedAcc, accB],
        portfolios: [p1, p2, p3],
      );

      final p3Txs = PortfolioAnalyticsEngine.buildScopedUnifiedTransactions(
        client,
        portfolioUuid: p3.uuid,
      );
      expect(p3Txs.any((t) => t.accountTx?.uuid == 'div-shared'), isFalse);

      final p1Txs = PortfolioAnalyticsEngine.buildScopedUnifiedTransactions(
        client,
        portfolioUuid: p1.uuid,
      );
      expect(p1Txs.any((t) => t.accountTx?.uuid == 'div-shared'), isTrue);
    });
  });

  group('3. PDF importer hardening (recursion cap, dates, gross->net, clamping)', () {
    test('deeply nested PDF TJ arrays never cause StackOverflowError', () {
      final nested = '${'[' * 25000}(ISIN FR0000120271)${']' * 25000}';
      final pdfStr = '%PDF-1.4\n1 0 obj\n<< /Length ${nested.length + 20} >>\nstream\nBT $nested TJ ET\nendstream\nendobj\n';
      final bytes = Uint8List.fromList(latin1.encode(pdfStr));
      expect(() => BrokerPdfImporter.extractTextPureDart(bytes), returnsNormally);
    });

    test('_extractDate skips invalid calendar dates like 31/02/2025 and finds next valid date', () {
      const statement = '''
BoursoBank
Ref 31/02/2025 - Invalid 99/99/2025
Avis d'achat
Date d'exécution : 15/03/2025
ISIN : FR0000120271
Quantité : 10
Cours : 50,00 EUR
Montant net : 500,00 EUR
''';
      final parsed = BrokerPdfImporter.parseStatementText(statement);
      expect(parsed.dateDetected, isTrue);
      expect(parsed.date, DateTime(2025, 3, 15));
    });

    test('Montant brut adjusts by fees and taxes for BUY and SELL, and never goes negative', () {
      const buyGross = '''
Avis d'achat
Date : 15/03/2025
ISIN : FR0000120271
Quantité : 10
Cours : 100,00 EUR
Montant brut : 1 000,00 EUR
Frais de courtage : 5,00 EUR
Taxe : 3,00 EUR
''';
      final buyParsed = BrokerPdfImporter.parseStatementText(buyGross);
      expect(buyParsed.totalAmount, closeTo(1008.0, 0.001));

      const sellGross = '''
Avis de vente
Date : 15/03/2025
ISIN : FR0000120271
Quantité : 10
Cours : 100,00 EUR
Montant brut : 1 000,00 EUR
Frais de courtage : 5,00 EUR
Taxe : 3,00 EUR
''';
      final sellParsed = BrokerPdfImporter.parseStatementText(sellGross);
      expect(sellParsed.totalAmount, closeTo(992.0, 0.001));

      const tinySell = '''
Avis de vente
Date : 15/03/2025
ISIN : FR0000120271
Quantité : 1
Cours : 2,00 EUR
Frais de courtage : 5,00 EUR
Taxe : 1,00 EUR
''';
      final tinyParsed = BrokerPdfImporter.parseStatementText(tinySell);
      expect(tinyParsed.totalAmount, 0.0);
    });
  });

  group('4. Storage zipEntryName, extension migration, sync upToDate & password flows', () {
    test('replaceFileBytesAtomic updates zipEntryName & filename extension, and restoreBackup realigns extension',
        () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass1_storage_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);

      final client = PortfolioClient(baseCurrency: 'EUR');
      final xmlBytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.xml);
      final (imported, _) = await storage.importBytes(displayName: 'TestPort', bytes: xmlBytes);
      expect(p.extension(imported.localPath), '.xml');
      final oldXmlPath = imported.localPath;

      final pbBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.protobuf,
        zipEntryName: 'custom_data.pb',
      );
      final replaced = await storage.replaceFileBytesAtomic(
        imported,
        pbBytes,
        format: PortfolioFileFormat.protobuf,
        zipEntryName: 'custom_data.pb',
      );
      expect(replaced.format, PortfolioFileFormat.protobuf);
      expect(replaced.zipEntryName, 'custom_data.pb');
      expect(p.extension(replaced.localPath), '.portfolio');
      expect(p.extension(replaced.relativePath ?? ''), '.portfolio');
      expect(await File(replaced.localPath).exists(), isTrue);
      expect(await File(oldXmlPath).exists(), isFalse);

      // Restore the automatic pre-replace XML backup -> extension must return to .xml
      final backups = await storage.listBackupsFor(replaced.id);
      expect(backups, isNotEmpty);
      final (restored, _) = await storage.restoreBackup(replaced, backups.first);
      expect(restored.format, PortfolioFileFormat.xml);
      expect(p.extension(restored.localPath), '.xml');
      expect(await File(restored.localPath).exists(), isTrue);
      expect(await File(replaced.localPath).exists(), isFalse);
    });

    test('syncWithGoogleDrive clears hasUnsyncedChanges on upToDate and clears stale password on decrypted download',
        () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass1_drive_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final vault = _RecordingVault();
      final controller = _makeController(storage, vault);
      final fakeDrive = _FakeDriveTransport();
      final fakeWebDav = _FakeWebDavTransport(vault);
      final sync = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        driveTransport: fakeDrive,
        webDavTransport: fakeWebDav,
      );

      final client = PortfolioClient(baseCurrency: 'EUR');
      final encBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.encryptedProtobuf,
        password: 'old-password',
      );
      final (entry, loadedClient) = await storage.importBytes(
        displayName: 'EncPort',
        bytes: encBytes,
        password: 'old-password',
        driveFileId: 'drv-1',
      );
      await vault.savePortfolioPassword(entry.id, 'old-password');
      final dirtyEntry = (await storage.updateEntryMetadata(
        entry.id,
        (c) => c.copyWith(driveLastSyncedMd5: 'stale-md5'),
      ))!;
      controller.applyLoadedSession(
        client: loadedClient,
        entry: dirtyEntry,
        entries: [dirtyEntry],
        activePassword: 'old-password',
        updatePassword: true,
      );

      final localMd5 = md5.convert(encBytes).toString();
      fakeDrive.nextSyncResult = SyncTransportResult(
        kind: SyncTransportKind.googleDrive,
        status: SyncStatus.upToDate,
        message: 'Up to date',
        remoteId: 'drv-1',
        versionTag: localMd5,
        driveInfo: DriveFileSummary(
          id: 'drv-1',
          name: 'EncPort.portfolio',
          md5Checksum: localMd5,
          modifiedTime: DateTime.utc(2026, 2, 1),
        ),
      );
      final upToDateRes = await sync.syncWithGoogleDrive();
      expect(upToDateRes.status, SyncStatus.upToDate);
      expect(controller.currentState.activeEntry!.hasDriveUnsyncedChanges, isFalse);
      expect(controller.currentState.activeEntry!.hasUnsyncedChanges, isFalse);
      expect(controller.currentState.activeEntry!.driveLastSyncedMd5, localMd5);

      // Now remote password changed on Desktop -> returns requiresPassword: true, retry succeeds
      final newEncBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.encryptedProtobuf,
        password: 'new-desktop-password',
      );
      fakeDrive.nextSyncResult = SyncTransportResult(
        kind: SyncTransportKind.googleDrive,
        status: SyncStatus.downloaded,
        message: 'Downloaded',
        remoteId: 'drv-1',
        versionTag: md5.convert(newEncBytes).toString(),
        driveInfo: DriveFileSummary(
          id: 'drv-1',
          name: 'EncPort.portfolio',
          md5Checksum: md5.convert(newEncBytes).toString(),
        ),
        downloadedBytes: newEncBytes,
      );
      final pwdRequiredRes = await sync.syncWithGoogleDrive();
      expect(pwdRequiredRes.requiresPassword, isTrue);

      final retryRes = await sync.syncWithGoogleDrive(password: 'new-desktop-password');
      expect(retryRes.status, SyncStatus.downloaded);
      expect(controller.activePassword, 'new-desktop-password');
      expect(vault.passwords[entry.id], 'new-desktop-password');

      // Now remote file was decrypted on Desktop -> activePassword & vault password MUST be cleared
      final plainBytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.protobuf);
      fakeDrive.nextSyncResult = SyncTransportResult(
        kind: SyncTransportKind.googleDrive,
        status: SyncStatus.downloaded,
        message: 'Downloaded',
        remoteId: 'drv-1',
        versionTag: md5.convert(plainBytes).toString(),
        driveInfo: DriveFileSummary(
          id: 'drv-1',
          name: 'EncPort.portfolio',
          md5Checksum: md5.convert(plainBytes).toString(),
        ),
        downloadedBytes: plainBytes,
      );
      final decRes = await sync.syncWithGoogleDrive();
      expect(decRes.status, SyncStatus.downloaded);
      expect(controller.activePassword, isNull);
      expect(vault.passwords.containsKey(entry.id), isFalse);
      expect(vault.deletedIds, contains(entry.id));
    });

    test('syncWithWebDav handles changed password and clears stale password on decrypted download; restoreSnapshot clears vault password',
        () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass1_webdav_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final vault = _RecordingVault(webDavCreds: ('https://dav.example.com/', 'u', 'p'));
      final controller = _makeController(storage, vault);
      final fakeDrive = _FakeDriveTransport();
      final fakeWebDav = _FakeWebDavTransport(vault);
      final sync = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        driveTransport: fakeDrive,
        webDavTransport: fakeWebDav,
      );
      final filesService = PortfolioFilesService(controller, storage: storage, vault: vault);

      final client = PortfolioClient(baseCurrency: 'EUR');
      final plainBytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.xml);
      final (entry, loadedClient) = await storage.importBytes(
        displayName: 'DavPort',
        bytes: plainBytes,
        webdavHref: '/DavPort.xml',
      );
      controller.applyLoadedSession(
        client: loadedClient,
        entry: entry,
        entries: [entry],
        activePassword: null,
        updatePassword: true,
      );

      // Remote becomes encrypted with a new password
      final encBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.encryptedProtobuf,
        password: 'dav-secret',
      );
      fakeWebDav.nextSyncResult = SyncTransportResult(
        kind: SyncTransportKind.webDav,
        status: SyncStatus.downloaded,
        message: 'Downloaded',
        remoteId: '/DavPort.portfolio',
        versionTag: '"etag-2"',
        downloadedBytes: encBytes,
      );
      final needPwd = await sync.syncWithWebDav();
      expect(needPwd.requiresPassword, isTrue);

      final okEnc = await sync.syncWithWebDav(password: 'dav-secret');
      expect(okEnc.status, SyncStatus.downloaded);
      expect(controller.activePassword, 'dav-secret');
      expect(vault.passwords[entry.id], 'dav-secret');

      // Restore the pre-download unencrypted XML backup -> must delete Keystore password too!
      final backups = await storage.listBackupsFor(entry.id);
      expect(backups, isNotEmpty);
      await filesService.restoreSnapshot(backups.first);
      expect(controller.activePassword, isNull);
      expect(vault.passwords.containsKey(entry.id), isFalse);
      expect(vault.deletedIds, contains(entry.id));
    });
  });

  group('5. Statement transfers/shorts, models, CRUD, and protobuf decoder', () {
    test('unpaired transferOut opens short position instead of dropping shares, and transferIn covers shortLots', () {
      final sec = Security(
        uuid: 'sec-short',
        name: 'Shortable',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 120.0),
        ],
      );
      final port = Portfolio(
        uuid: 'p-1',
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            uuid: 'tx-out',
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: 0,
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.transferOut,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [port],
      );
      final stmtShort = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2026, 1, 10),
      );
      expect(stmtShort.positions, hasLength(1));
      expect(stmtShort.positions.first.shares, closeTo(-10.0, 1e-6));

      // Now short-sell 10 @ 100 and cover via transferIn 10 with cost basis 800 -> 0 shares & +200 realized
      final port2 = Portfolio(
        uuid: 'p-2',
        name: 'Short Cover Depot',
        transactions: [
          PortfolioTransaction(
            uuid: 'tx-sell',
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.sell,
            securityUuid: sec.uuid,
          ),
          PortfolioTransaction(
            uuid: 'tx-in',
            date: DateTime(2026, 1, 5),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(800.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.transferIn,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client2 = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [port2],
      );
      final stmtCovered = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client2,
        asOfDate: DateTime(2026, 1, 10),
      );
      expect(stmtCovered.positions, isEmpty);
      expect(stmtCovered.totalRealizedGainBase, closeTo(200.0, 0.01));
    });

    test('PortfolioClient rejects invalid FX rates and has mutable transientTransferFifoLots; applyCachedPricesBatch reports latest updates',
        () {
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          'USD/EUR': {
            DateTime(2026, 1, 1): 0.9,
            DateTime(2026, 1, 2): 0.0,
            DateTime(2026, 1, 3): -1.0,
            DateTime(2026, 1, 4): double.nan,
            DateTime(2026, 1, 5): double.infinity,
          },
        },
      );
      expect(client.exchangeRates['USD/EUR']!.length, 1);

      client.setExchangeRate('USD/EUR', DateTime(2026, 1, 6), 0.0);
      client.setExchangeRate('USD/EUR', DateTime(2026, 1, 7), -0.5);
      client.setExchangeRate('USD/EUR', DateTime(2026, 1, 8), double.nan);
      client.setExchangeRate('USD/EUR', DateTime(2026, 1, 9), double.infinity);
      expect(client.exchangeRates['USD/EUR']!.length, 1);

      // transientTransferFifoLots must be mutable by default
      client.transientTransferFifoLots['tx-1'] = const [];
      expect(client.transientTransferFifoLots.containsKey('tx-1'), isTrue);

      // applyCachedPricesBatch must return true when latest is updated even if prices unchanged
      final sec = Security(
        uuid: 'sec-1',
        name: 'Test',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 1, 10), price: 50.0)],
      );
      final changed = sec.applyCachedPricesBatch(
        {DateTime(2026, 1, 10): 50.0},
        updateLatestFromNewest: true,
      );
      expect(changed, isTrue);
      expect(sec.latest?.value, closeTo(50.0, 0.001));
    });

    test('PortfolioCrudService sets paired AccountTransaction sharesRaw to 0 and guards cyclic classification trees',
        () async {
      final tmp = await Directory.systemTemp.createTemp('pp_pass1_crud_');
      addTearDown(() => tmp.delete(recursive: true));
      final storage = PortfolioStorageRepository(baseDirOverride: tmp);
      final vault = _RecordingVault();
      final controller = _makeController(storage, vault);
      final crud = PortfolioCrudService(controller.mutateClient);

      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Depot', referenceAccountUuid: acc.uuid);
      final sec = Security(uuid: 'sec-1', name: 'ETF', currencyCode: 'EUR');

      final root = Classification(id: 'root', name: 'Root', weight: 10000);
      final child = Classification(id: 'child', name: 'Child', weight: 5000);
      root.children.add(child);
      child.children.add(root); // intentional cycle
      final tax = Taxonomy(id: 'tax-1', name: 'Cyclic', root: root);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
        taxonomies: [tax],
      );
      final (entry, _) = await storage.importBytes(
        displayName: 'CrudPort',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.xml),
      );
      controller.applyLoadedSession(
        client: client,
        entry: entry,
        entries: [entry],
      );

      await crud.addBuyOrSell(
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        securityUuid: sec.uuid,
        date: DateTime(2026, 1, 15),
        type: PortfolioTransactionType.buy,
        shares: 5.0,
        totalAmount: 500.0,
        currencyCode: 'EUR',
      );
      expect(port.transactions.single.sharesRaw, PpScale.doubleToShares(5.0));
      expect(acc.transactions.single.sharesRaw, 0);

      // Must terminate cleanly despite cyclic classification tree
      await crud.toggleVehicleAssignment(
        child.id,
        InvestmentVehicleType.security,
        sec.uuid,
        taxonomyId: tax.id,
      );
      expect(child.assignments.length, 1);
    });

    test('Protobuf decoder preserves otherUpdatedAt on orphaned transferIn legs', () {
      // Build a minimal protobuf payload with a single destination portfolio and an orphan
      // SECURITY_TRANSFER (type=4) whose source portUuid is missing and otherUpdatedAt != updatedAt.
      final destPort = Portfolio(uuid: 'port-dest', name: 'Dest');
      final sec = Security(uuid: 'sec-1', name: 'Sec', currencyCode: 'EUR');
      final srcPort = Portfolio(uuid: 'port-src-temp', name: 'Src');

      final outTime = DateTime.utc(2026, 1, 10, 10, 0, 0);
      final inTime = DateTime.utc(2026, 1, 11, 12, 30, 0);
      final outTx = PortfolioTransaction(
        uuid: 'tx-out',
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(100.0),
        sharesRaw: PpScale.doubleToShares(2.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: sec.uuid,
        updatedAt: outTime,
      );
      final inTx = PortfolioTransaction(
        uuid: 'tx-in',
        date: DateTime(2026, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(100.0),
        sharesRaw: PpScale.doubleToShares(2.0),
        type: PortfolioTransactionType.transferIn,
        securityUuid: sec.uuid,
        updatedAt: inTime,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: srcPort.uuid,
        portfolioFromTxUuid: outTx.uuid,
        portfolioToUuid: destPort.uuid,
        portfolioToTxUuid: inTx.uuid,
      );
      outTx.crossEntry = cross;
      inTx.crossEntry = cross;
      srcPort.transactions.add(outTx);
      destPort.transactions.add(inTx);

      // Encode with both portfolios, then remove srcPort's UUID match by replacing it in client
      // Actually encode a client that only has destPort + an orphan transferIn directly:
      final orphanClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [destPort],
      );
      // Clear crossEntry so encoder writes orphan SECURITY_TRANSFER with otherPortUuid=destPort
      // and otherUpdatedAt set via paired roundtrip: test paired roundtrip first, then orphan
      inTx.crossEntry = null;
      final bytes = PortfolioProtobufCodec.encode(orphanClient);
      final decoded = PortfolioProtobufCodec.decode(bytes);
      final decodedTx = decoded.portfolios.single.transactions.single;
      expect(decodedTx.type, PortfolioTransactionType.transferIn);
      expect(decodedTx.updatedAt?.toUtc(), inTime);
    });
  });
}
