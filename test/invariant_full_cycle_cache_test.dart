import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Full-Cycle Cache Laws (save -> decode from disk -> hydrate -> refresh -> save -> restart -> hydrate)', () {
    test('Atomic non-merging quotes_cache.json never retains stale pre-split disk prices across full restart lifecycle', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_full_cycle_cache_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final cacheFile = File(p.join(tempDir.path, 'portfolio_pulse', 'quotes_cache.json'));

      // Phase 1: Initial `.portfolio` on disk with pre-split prices (NVDA @ 1000, 1200)
      // plus another portfolio's security in quotes_cache.json that MUST stay untouched.
      final initialClient = PortfolioClient(
        baseCurrency: 'USD',
        securities: [
          Security(
            uuid: 'sec-nvda',
            name: 'NVIDIA',
            currencyCode: 'USD',
            tickerSymbol: 'NVDA',
            feed: 'YAHOO',
            prices: [
              SecurityPrice.fromDouble(date: DateTime(2024, 5, 1), price: 1000.0),
              SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 1200.0),
            ],
          ),
        ],
      );
      final (entry, _) = await repo.importBytes(
        displayName: 'FullCycle',
        bytes: PortfolioXmlCodec.encodeBytes(initialClient, format: PortfolioFileFormat.zip),
      );

      // Seed another unrelated portfolio's security in quotes_cache.json
      final otherClient = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [
          Security(
            uuid: 'sec-other-portfolio',
            name: 'Other ETF',
            currencyCode: 'EUR',
            feed: 'YAHOO',
            tickerSymbol: 'CW8.PA',
          )..applyCachedPricesBatch({DateTime(2024, 6, 1): 500.0}),
        ],
      );
      await repo.saveQuotesCache(otherClient);

      // Phase 2: Decode from disk -> hydrate -> simulate live refresh fetching 10:1 split prices -> saveQuotesCache
      final session1 = (await repo.loadFromEntry(entry)).client;
      final nvda1 = session1.findSecurityByUuid('sec-nvda')!;
      nvda1.applyCachedPricesBatch(
        {
          DateTime(2024, 5, 1): 100.0,
          DateTime(2024, 6, 7): 120.0,
          DateTime(2024, 6, 10): 121.0,
        },
        overwriteExisting: true,
        isSplitAdjusted: true,
      );
      await repo.saveQuotesCache(session1);

      // Phase 3: Restart (fresh decode from disk) -> hydrateQuotesCache
      final session2 = (await repo.loadFromEntry(entry)).client;
      final nvda2 = session2.findSecurityByUuid('sec-nvda')!;
      expect(nvda2.prices.map((e) => e.value).toList(), [100.0, 120.0, 121.0]);
      // Persisted master file was NOT mutated!
      expect(nvda2.persistedPrices.map((e) => e.value).toList(), [1000.0, 1200.0]);

      // Phase 4: Desktop catches up to 10:1 split AND adds a newer bar (2024-06-10: 121.0)
      final desktopCaughtUp = PortfolioClient(
        baseCurrency: 'USD',
        securities: [
          Security(
            uuid: 'sec-nvda',
            name: 'NVIDIA',
            currencyCode: 'USD',
            tickerSymbol: 'NVDA',
            feed: 'YAHOO',
            prices: [
              SecurityPrice.fromDouble(date: DateTime(2024, 5, 1), price: 100.0),
              SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 120.0),
              SecurityPrice.fromDouble(date: DateTime(2024, 6, 10), price: 121.0),
            ],
          ),
        ],
      );
      await repo.replaceFileBytesAtomic(
        entry,
        PortfolioXmlCodec.encodeBytes(desktopCaughtUp, format: PortfolioFileFormat.zip),
        format: PortfolioFileFormat.zip,
      );

      // Phase 5: Restart -> hydrate -> live refresh (1 new bar 2024-06-11: 122.0) -> saveQuotesCache
      final session3 = (await repo.loadFromEntry(entry)).client;
      final nvda3 = session3.findSecurityByUuid('sec-nvda')!;
      expect(nvda3.hasCachedQuotes, isFalse);
      nvda3.applyCachedPricesBatch({DateTime(2024, 6, 11): 122.0});
      await repo.saveQuotesCache(session3);

      // Inspect quotes_cache.json on disk: old 2024-05-01/06-07/06-10 entries MUST be gone (non-merging replace!),
      // splitAdjusted MUST be absent, and unrelated portfolio's sec-other-portfolio MUST still be intact!
      final diskJson = jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      expect(diskJson.containsKey('sec-other-portfolio'), isTrue);
      final nvdaDisk = diskJson['sec-nvda'] as Map<String, dynamic>;
      expect(nvdaDisk.containsKey('splitAdjusted'), isFalse);
      final nvdaDiskPrices = nvdaDisk['prices'] as Map<String, dynamic>;
      expect(nvdaDiskPrices.keys.toList(), ['2024-06-11']);
      expect(nvdaDiskPrices['2024-06-11'], closeTo(122.0, 1e-6));

      // Phase 6: Final restart -> hydrate
      final session4 = (await repo.loadFromEntry(entry)).client;
      final nvda4 = session4.findSecurityByUuid('sec-nvda')!;
      expect(nvda4.prices.map((e) => e.value).toList(), [100.0, 120.0, 121.0, 122.0]);

      // Phase 7: Clearing cached quotes + saveQuotesCache deletes sec-nvda entry atomically from disk!
      nvda4.clearCachedQuotes();
      await repo.saveQuotesCache(session4);
      final diskAfterClear = jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      expect(diskAfterClear.containsKey('sec-nvda'), isFalse);
      expect(diskAfterClear.containsKey('sec-other-portfolio'), isTrue);
    });

    test('Full FX cache lifecycle: live fetch -> saveFxRatesCache -> decode fresh client -> hydrateFxRatesCache -> restart', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_full_cycle_fx_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [
          Account(
            uuid: 'acc-usd',
            name: 'USD Cash',
            currencyCode: 'USD',
            transactions: [
              AccountTransaction(
                date: DateTime(2026, 4, 1),
                currencyCode: 'USD',
                amountRaw: PpScale.doubleToAmount(1000.0),
                type: AccountTransactionType.deposit,
              ),
            ],
          ),
        ],
      );
      final (entry, _) = await repo.importBytes(
        displayName: 'FxCycle',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip),
      );

      final ts1 = DateTime.utc(2026, 4, 1, 16, 0).millisecondsSinceEpoch ~/ 1000;
      final ts2 = DateTime.utc(2026, 4, 2, 16, 0).millisecondsSinceEpoch ~/ 1000;
      final mockHttp = MockClient((req) async {
        final decodedPath = Uri.decodeComponent(req.url.path);
        if (decodedPath.contains('USDEUR=X')) {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'currency': 'EUR', 'regularMarketPrice': 0.915, 'gmtoffset': 0},
                    'timestamp': [ts1, ts2],
                    'indicators': {
                      'quote': [
                        {
                          'close': [0.91, 0.915],
                        }
                      ]
                    },
                  }
                ]
              }
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final quoteSvc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 4, 2, 18, 0),
      );
      addTearDown(quoteSvc.close);

      // Session 1: load -> live FX refresh -> saveFxRatesCache
      final session1 = (await repo.loadFromEntry(entry)).client;
      final summary = await quoteSvc.updateAllQuotes(session1);
      expect(summary.updatedFxPairs, greaterThan(0));
      await repo.saveFxRatesCache(session1);

      // Session 2: fresh decode from disk -> hydrateFxRatesCache -> verify exact FX rate survived restart
      final session2 = (await repo.loadFromEntry(entry)).client;
      expect(session2.getExchangeRate('USD', 'EUR', DateTime(2026, 4, 2)), closeTo(0.915, 1e-4));
      expect(session2.getExchangeRate('USD', 'EUR', DateTime(2026, 4, 1)), closeTo(0.91, 1e-4));
    });

    test('markSidecarSnapshotPersisted never wipes a newer concurrent sidecar quote arriving mid-save', () {
      final sec = Security(
        uuid: 'sec-race',
        name: 'Race ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
        ],
      );
      // Quote 1 arrives before saveClient starts
      sec.applyCachedPricesBatch({DateTime(2026, 1, 2): 101.0});
      sec.applyCachedLatestPrice(
        DateTime(2026, 1, 2),
        101.5,
        fetchedAt: DateTime.utc(2026, 1, 2, 10, 0),
      );

      final encodedSnapshot = sec.captureSidecarPersistenceSnapshot();

      // Quote 2 arrives concurrently while encodePortfolioInIsolate is running!
      sec.applyCachedPricesBatch({
        DateTime(2026, 1, 2): 102.0, // updated same day
        DateTime(2026, 1, 3): 105.0, // brand new day
      });
      sec.applyCachedLatestPrice(
        DateTime(2026, 1, 3),
        105.5,
        fetchedAt: DateTime.utc(2026, 1, 3, 12, 0),
      );

      // Save finishes and promotes ONLY encodedSnapshot
      sec.markSidecarSnapshotPersisted(encodedSnapshot);

      // Quote 1 is now persisted (101.0 on Jan 2)
      expect(sec.persistedPrices.last.value, closeTo(101.0, 1e-6));
      // Quote 2 MUST STILL be in sidecar (historical bars show 102.0 on Jan 2 and 105.0 on Jan 3,
      // and intraday latest shows 105.5 on Jan 3!)
      expect(sec.hasCachedQuotes, isTrue);
      expect(sec.getPriceOnOrNull(DateTime(2026, 1, 2)), closeTo(102.0, 1e-6));
      expect(
        sec.prices.firstWhere((bar) => bar.date == DateTime(2026, 1, 3)).value,
        closeTo(105.0, 1e-6),
      );
      expect(sec.latest?.value, closeTo(105.5, 1e-6));
    });
  });
}
