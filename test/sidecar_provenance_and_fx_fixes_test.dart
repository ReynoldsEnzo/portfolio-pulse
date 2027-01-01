import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('1. Clean separation of sidecar quote provenance from persisted file prices', () {
    test('Persisted prices, latest & updatedAt stay immutable under sidecar overlays and restore cleanly',
        () {
      final persistedUpdated = DateTime.utc(2026, 6, 1, 18, 0);
      final persistedLatest = LatestSecurityPrice(
        date: DateTime(2026, 6, 1),
        valueRaw: PpScale.doubleToPrice(100.0),
        highRaw: PpScale.doubleToPrice(102.0),
        lowRaw: PpScale.doubleToPrice(98.0),
        volume: 10000,
        preservedChildrenXml: ['<custom>keep</custom>'],
      );
      final sec = Security(
        uuid: 'sec-prov-1',
        name: 'ACME Corp',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 5, 29), price: 98.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0),
        ],
        latest: persistedLatest,
        updatedAt: persistedUpdated,
      );

      // Apply sidecar historical overlay + sidecar latest
      final histChanged = sec.applyCachedPricesBatch({
        DateTime(2026, 6, 1): 100.5, // overlays persisted 100.0
        DateTime(2026, 6, 2): 103.0, // new cached day
      });
      expect(histChanged, isTrue);

      final latestApplied = sec.applyCachedLatestPrice(
        DateTime(2026, 6, 3),
        104.25,
        fetchedAt: DateTime.utc(2026, 6, 3, 14, 0),
      );
      expect(latestApplied, isTrue);

      // Effective views reflect the sidecar overlay
      expect(sec.hasCachedQuotes, isTrue);
      expect(sec.prices.map((e) => e.value).toList(), [98.0, 100.5, 103.0]);
      expect(sec.cachedPrices.map((e) => e.value).toList(), [100.5, 103.0]);
      expect(sec.latest!.value, closeTo(104.25, 1e-6));
      expect(sec.cachedLatest!.value, closeTo(104.25, 1e-6));
      expect(sec.updatedAt!.isAfter(persistedUpdated), isTrue);

      // Persisted layer & encoding(includeCached: false) are 100% untouched
      expect(sec.persistedPrices.map((e) => e.value).toList(), [98.0, 100.0]);
      expect(sec.persistedLatest!.value, closeTo(100.0, 1e-6));
      expect(sec.persistedUpdatedAt, persistedUpdated);
      expect(
        sec.pricesForEncoding(includeCached: false).map((e) => e.value).toList(),
        [98.0, 100.0],
      );
      expect(sec.latestForEncoding(includeCached: false)!.value, closeTo(100.0, 1e-6));
      expect(sec.updatedAtForEncoding(includeCached: false), persistedUpdated);

      // Encoding(includeCached: true) includes the sidecar overlay
      expect(
        sec.pricesForEncoding(includeCached: true).map((e) => e.value).toList(),
        [98.0, 100.5, 103.0],
      );
      expect(sec.latestForEncoding(includeCached: true)!.value, closeTo(104.25, 1e-6));

      // copyWithMetadata preserves sidecar provenance and updates persistedUpdatedAt when passed
      final metaEditAt = DateTime.utc(2026, 6, 4, 9, 0);
      final copied = sec.copyWithMetadata(name: 'ACME Renamed', updatedAt: metaEditAt);
      expect(copied.hasCachedQuotes, isTrue);
      expect(copied.persistedUpdatedAt, metaEditAt);
      expect(copied.updatedAtForEncoding(includeCached: false), metaEditAt);
      expect(copied.persistedPrices.map((e) => e.value).toList(), [98.0, 100.0]);
      expect(copied.prices.map((e) => e.value).toList(), [98.0, 100.5, 103.0]);

      // capturePriceSnapshot rolls back BOTH persisted and sidecar changes cleanly
      final rollback = sec.capturePriceSnapshot();
      sec.upsertPrice(DateTime(2026, 6, 2), 110.0);
      expect(sec.persistedPrices.map((e) => e.value).toList(), [98.0, 100.0, 110.0]);
      expect(sec.persistedLatest!.value, closeTo(110.0, 1e-6));
      // Newer sidecar latest on 2026-06-03 still takes precedence over 2026-06-02 persisted latest
      expect(sec.latest!.value, closeTo(104.25, 1e-6));
      rollback();
      expect(sec.persistedPrices.map((e) => e.value).toList(), [98.0, 100.0]);
      expect(sec.persistedLatest!.value, closeTo(100.0, 1e-6));
      expect(sec.prices.map((e) => e.value).toList(), [98.0, 100.5, 103.0]);
      expect(sec.latest!.value, closeTo(104.25, 1e-6));

      // clearCachedQuotes reverts cleanly to persisted state
      sec.clearCachedQuotes();
      expect(sec.hasCachedQuotes, isFalse);
      expect(sec.prices.map((e) => e.value).toList(), [98.0, 100.0]);
      expect(sec.latest!.value, closeTo(100.0, 1e-6));
      expect(sec.updatedAt, persistedUpdated);
    });

    test('markAllPricesPersisted promotes sidecar overlay into persisted state and clears provenance',
        () {
      final sec = Security(
        uuid: 'sec-prom',
        name: 'Promote Corp',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0)],
      );
      sec.applyCachedPricesBatch(
        {
          DateTime(2026, 6, 1): 10.0,
          DateTime(2026, 6, 2): 10.5,
        },
        isSplitAdjusted: true,
      );
      sec.applyCachedLatestPrice(DateTime(2026, 6, 3), 11.0);
      expect(sec.hasCachedQuotes, isTrue);
      expect(sec.hasSplitAdjustedCachedPrices, isTrue);

      sec.markAllPricesPersisted();
      expect(sec.hasCachedQuotes, isFalse);
      expect(sec.hasSplitAdjustedCachedPrices, isFalse);
      expect(sec.exportCachedQuotesJson(), isNull);
      expect(sec.persistedPrices.map((e) => e.value).toList(), [10.0, 10.5]);
      expect(sec.persistedLatest!.value, closeTo(11.0, 1e-6));
      expect(
        sec.pricesForEncoding(includeCached: false).map((e) => e.value).toList(),
        [10.0, 10.5],
      );
    });
  });

  group('2. applyCachedPricesBatch regression fixes', () {
    test(
        'applyCachedPricesBatch with isSplitAdjusted: true and identical persisted price never drops persisted price on save',
        () {
      // Previously, when `existing.valueRaw == sp.valueRaw` and `isSplitAdjusted: true`,
      // `_cachedPriceDayKeys.add(k)` ran without backing up `existing`, causing
      // `pricesForEncoding(includeCached: false)` to silently DELETE the persisted price!
      final sec = Security(
        uuid: 'sec-same-val',
        name: 'NVDA',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 1200.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 10), price: 121.0), // already post-split
        ],
      );

      sec.applyCachedPricesBatch(
        {
          DateTime(2024, 6, 7): 120.0,
          DateTime(2024, 6, 10): 121.0, // identical to persisted 121.0!
          DateTime(2024, 6, 11): 122.0,
        },
        isSplitAdjusted: true,
      );

      // Effective prices have all 3 post-split points
      expect(sec.prices.map((e) => e.value).toList(), [120.0, 121.0, 122.0]);
      // Exported sidecar cache has the complete self-consistent split-adjusted series
      final exported = sec.exportCachedQuotesJson()!;
      expect((exported['prices'] as Map<String, dynamic>).keys, containsAll(['2024-06-07', '2024-06-10', '2024-06-11']));
      expect(exported['splitAdjusted'], isTrue);

      // CRITICAL: persisted prices for `.portfolio` encoding MUST still include 2024-06-10: 121.0!
      final persistedForSave = sec.pricesForEncoding(includeCached: false);
      expect(persistedForSave, hasLength(2));
      expect(persistedForSave[0].date, DateTime(2024, 6, 7));
      expect(persistedForSave[0].value, closeTo(1200.0, 1e-6));
      expect(persistedForSave[1].date, DateTime(2024, 6, 10));
      expect(persistedForSave[1].value, closeTo(121.0, 1e-6));
    });

    test('Reverting a cached price back to its persisted value cleans up redundant sidecar entry',
        () {
      final sec = Security(
        uuid: 'sec-revert',
        name: 'Revert Corp',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0)],
      );

      expect(sec.applyCachedPricesBatch({DateTime(2026, 6, 1): 105.0}), isTrue);
      expect(sec.hasCachedQuotes, isTrue);
      expect(sec.prices.single.value, closeTo(105.0, 1e-6));

      // Live feed corrects back to 100.0 (matching persisted)
      expect(sec.applyCachedPricesBatch({DateTime(2026, 6, 1): 100.0}), isTrue);
      expect(sec.prices.single.value, closeTo(100.0, 1e-6));
      expect(sec.hasCachedQuotes, isFalse);
      expect(sec.exportCachedQuotesJson(), isNull);
    });

    test('upsertPrice clearing the last split-adjusted cached date resets hasSplitAdjustedCachedPrices',
        () {
      final sec = Security(
        uuid: 'sec-upsert-clear',
        name: 'Clear Split Flag',
        currencyCode: 'EUR',
      );
      sec.applyCachedPricesBatch({DateTime(2026, 6, 1): 50.0}, isSplitAdjusted: true);
      expect(sec.hasSplitAdjustedCachedPrices, isTrue);

      sec.upsertPrice(DateTime(2026, 6, 1), 51.0);
      expect(sec.hasSplitAdjustedCachedPrices, isFalse);
      expect(sec.hasCachedQuotes, isFalse);

      // Subsequent normal cached price must NOT inherit stale splitAdjusted=true
      sec.applyCachedPricesBatch({DateTime(2026, 6, 2): 52.0}, isSplitAdjusted: false);
      expect(sec.hasSplitAdjustedCachedPrices, isFalse);
      expect(sec.exportCachedQuotesJson()!.containsKey('splitAdjusted'), isFalse);
    });

    test('hydrateQuotesCache applies fresher same-day cached <latest> even after hydrating historical bars',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_same_day_latest_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final persistedAt = DateTime.utc(2026, 6, 5, 10, 0);
      final cachedFetchedAt = DateTime.utc(2026, 6, 5, 16, 30);

      // Populate quotes_cache.json with a historical bar (2026-06-04) + fresher same-day latest (2026-06-05)
      final writerSec = Security(
        uuid: 'sec-sameday',
        name: 'SameDay Corp',
        currencyCode: 'EUR',
        feed: 'YAHOO',
        tickerSymbol: 'SMD.DE',
      );
      writerSec.applyCachedPricesBatch({DateTime(2026, 6, 4): 99.0});
      writerSec.applyCachedLatestPrice(
        DateTime(2026, 6, 5),
        104.5,
        fetchedAt: cachedFetchedAt,
      );
      await repo.saveQuotesCache(PortfolioClient(baseCurrency: 'EUR', securities: [writerSec]));

      // Hydrate into a freshly loaded security whose persisted latest is older on the SAME calendar day
      final readerSec = Security(
        uuid: 'sec-sameday',
        name: 'SameDay Corp',
        currencyCode: 'EUR',
        feed: 'YAHOO',
        tickerSymbol: 'SMD.DE',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 3), price: 98.0)],
        latest: LatestSecurityPrice(
          date: DateTime(2026, 6, 5),
          valueRaw: PpScale.doubleToPrice(101.0),
        ),
        updatedAt: persistedAt,
      );
      await repo.hydrateQuotesCache(PortfolioClient(baseCurrency: 'EUR', securities: [readerSec]));

      // Previously, applyCachedPricesBatch overwrote sec.updatedAt with DateTime.now()
      // right before the same-day check, causing cachedFetchedAt.isAfter(sec.updatedAt!) to fail!
      expect(readerSec.prices.map((e) => e.value).toList(), [98.0, 99.0]);
      expect(readerSec.latest!.value, closeTo(104.5, 1e-6));
      expect(readerSec.persistedLatest!.value, closeTo(101.0, 1e-6));
      expect(readerSec.persistedUpdatedAt, persistedAt);
    });
  });

  group('3. Sticky splitAdjusted bug fixes across QuoteService and PortfolioStorage', () {
    test('Yahoo historical split event on already-adjusted or new security does NOT mark splitAdjusted',
        () async {
      final tsMay1 = DateTime.utc(2024, 5, 1, 20, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun7 = DateTime.utc(2024, 6, 7, 20, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun10 = DateTime.utc(2024, 6, 10, 20, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun11 = DateTime.utc(2024, 6, 11, 20, 0).millisecondsSinceEpoch ~/ 1000;
      final requestedRanges = <String>[];

      final mockHttp = MockClient((req) async {
        requestedRanges.add(req.url.queryParameters['range'] ?? '');
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'meta': {
                    'currency': 'USD',
                    'gmtoffset': -14400,
                    'exchangeTimezoneName': 'America/New_York',
                    'regularMarketPrice': 122.0,
                    'regularMarketTime': tsJun11,
                  },
                  'events': {
                    'splits': {
                      '$tsJun10': {'date': tsJun10, 'numerator': 10, 'denominator': 1},
                    },
                  },
                  'timestamp': [tsJun7, tsJun10, tsJun11],
                  'indicators': {
                    'quote': [
                      {'close': [120.0, 121.0, 122.0]},
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      // Security whose persisted prices are ALREADY post-split (100, 120, 121)
      final alreadyAdjusted = Security(
        uuid: 'sec-adj',
        name: 'NVDA Adjusted',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'NVDA',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 5, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 120.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 10), price: 121.0),
        ],
      );
      // Brand new security with no persisted prices at all
      final brandNew = Security(
        uuid: 'sec-new',
        name: 'NVDA New',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'NVDA',
      );

      final client = PortfolioClient(
        baseCurrency: 'USD',
        securities: [alreadyAdjusted, brandNew],
      );
      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2024, 6, 12, 12, 0),
      );
      await svc.updateAllQuotes(client);
      svc.close();

      expect(alreadyAdjusted.hasSplitAdjustedCachedPrices, isFalse);
      expect(alreadyAdjusted.exportCachedQuotesJson()!.containsKey('splitAdjusted'), isFalse);
      expect(brandNew.hasSplitAdjustedCachedPrices, isFalse);
      expect(brandNew.exportCachedQuotesJson()!.containsKey('splitAdjusted'), isFalse);
      // Already-adjusted security had pre-split overlap (Jun 7 ratio 1.0) so it didn't even waste a 'max' call
      expect(requestedRanges.where((r) => r == 'max'), isEmpty);
      expect(tsMay1, isPositive);
    });

    test(
        'saveQuotesCache clears sticky splitAdjusted flag once desktop catches up, and stale splitAdjusted cache never overwrites newer desktop split',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_sticky_split_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final cacheFile = File(p.join(tempDir.path, 'portfolio_pulse', 'quotes_cache.json'));

      // Step 1: 2024 10:1 split cached with splitAdjusted: true (prices up to 2024-06-10)
      final sec2024 = Security(
        uuid: 'sec-nvda-sticky',
        name: 'NVDA',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'NVDA',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 5, 1), price: 1000.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 1200.0),
        ],
      );
      sec2024.applyCachedPricesBatch(
        {
          DateTime(2024, 5, 1): 100.0,
          DateTime(2024, 6, 7): 120.0,
          DateTime(2024, 6, 10): 121.0,
        },
        isSplitAdjusted: true,
      );
      await repo.saveQuotesCache(PortfolioClient(baseCurrency: 'USD', securities: [sec2024]));

      final jsonAfterSplit = jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      expect((jsonAfterSplit['sec-nvda-sticky'] as Map<String, dynamic>)['splitAdjusted'], isTrue);

      // Step 2: Desktop ALREADY updated `.portfolio` for a SECOND 2:1 split in 2026!
      // The 2024 quotes_cache.json (with sticky splitAdjusted: true, ending 2024-06-10)
      // is strictly OLDER than `.portfolio` (ending 2026-06-10) and MUST be skipped!
      final desktopSecondSplit = Security(
        uuid: 'sec-nvda-sticky',
        name: 'NVDA',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'NVDA',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 5, 1), price: 50.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 60.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 10), price: 60.5),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 10), price: 70.0),
        ],
      );
      await repo.hydrateQuotesCache(
        PortfolioClient(baseCurrency: 'USD', securities: [desktopSecondSplit]),
      );
      expect(desktopSecondSplit.prices.map((e) => e.value).toList(), [50.0, 60.0, 60.5, 70.0]);
      expect(desktopSecondSplit.hasCachedQuotes, isFalse);
      // Stale pre-2026-split cache entry was also atomically purged from disk!
      final jsonAfterPrune = jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      expect(jsonAfterPrune.containsKey('sec-nvda-sticky'), isFalse);

      // Step 3: Re-seed the 2024 split cache, then load a desktop file that matched the 2024
      // post-split prices -> hydrate must NOT keep splitAdjusted sticky, and saving a normal
      // non-split refresh must replace the entry without splitAdjusted!
      await repo.saveQuotesCache(PortfolioClient(baseCurrency: 'USD', securities: [sec2024]));
      final desktopCaughtUp = Security(
        uuid: 'sec-nvda-sticky',
        name: 'NVDA',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'NVDA',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 5, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 120.0),
        ],
      );
      await repo.hydrateQuotesCache(
        PortfolioClient(baseCurrency: 'USD', securities: [desktopCaughtUp]),
      );
      // 2024-06-10: 121.0 was hydrated, but NO split overwrite occurred -> flag is false!
      expect(desktopCaughtUp.prices.map((e) => e.value).toList(), [100.0, 120.0, 121.0]);
      expect(desktopCaughtUp.hasSplitAdjustedCachedPrices, isFalse);

      // Save a normal non-split refresh -> quotes_cache.json clears the old splitAdjusted flag
      desktopCaughtUp.applyCachedPricesBatch({DateTime(2024, 6, 11): 122.0}, isSplitAdjusted: false);
      await repo.saveQuotesCache(PortfolioClient(baseCurrency: 'USD', securities: [desktopCaughtUp]));

      final jsonAfterCatchUp = jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      final entryAfterCatchUp = jsonAfterCatchUp['sec-nvda-sticky'] as Map<String, dynamic>;
      expect(entryAfterCatchUp.containsKey('splitAdjusted'), isFalse);
      expect((entryAfterCatchUp['prices'] as Map<String, dynamic>)['2024-06-11'], closeTo(122.0, 1e-6));
    });
  });

  group('4. Inverse FX key bug fixes across PortfolioClient, QuoteService & PortfolioStorage', () {
    test('PortfolioClient picks fresher inverse FX rate over stale direct rate (and closer backfilled inverse)',
        () {
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          // Stale direct key (Jan 2026) vs fresh inverse key (Jun 2026)
          'USD/EUR': {DateTime(2026, 1, 1): 0.90},
          'EUR/USD': {DateTime(2026, 6, 5): 1.25}, // => USD/EUR = 0.80
          // Backfill comparison: direct starts 2025, inverse starts 2021 (much closer to 2020)
          'GBP/EUR': {DateTime(2025, 1, 1): 1.20},
          'EUR/GBP': {DateTime(2021, 1, 1): 0.80}, // => GBP/EUR = 1.25
        },
      );

      // Must pick fresh EUR/USD on 2026-06-05 (0.80), NOT 5-month-stale USD/EUR (0.90)!
      final usdEur = client.getExchangeRateInfo('USD', 'EUR', DateTime(2026, 6, 5));
      expect(usdEur.isFallback, isFalse);
      expect(usdEur.rate, closeTo(0.80, 1e-9));

      // On 2026-02-01, only USD/EUR has an entry <= date -> uses direct 0.90
      final usdEurFeb = client.getExchangeRateInfo('USD', 'EUR', DateTime(2026, 2, 1));
      expect(usdEurFeb.isFallback, isFalse);
      expect(usdEurFeb.rate, closeTo(0.90, 1e-9));

      // Future-backfill on 2020-06-01: picks closer 2021 EUR/GBP (1.25) over distant 2025 GBP/EUR (1.20)
      final gbpEur2020 = client.getExchangeRateInfo('GBP', 'EUR', DateTime(2020, 6, 1));
      expect(gbpEur2020.isFallback, isTrue);
      expect(gbpEur2020.rate, closeTo(1.25, 1e-9));
    });

    test('Updating an inverse FX key synchronizes same-day direct key and normalizes pair key casing',
        () {
      final d = DateTime(2026, 6, 5);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          ' usd / eur ': {d: 0.90}, // lowercase + whitespace normalized to 'USD/EUR'
        },
      );
      expect(client.exchangeRates.containsKey('USD/EUR'), isTrue);
      expect(client.getExchangeRate('USD', 'EUR', d), closeTo(0.90, 1e-9));

      // Update via inverse key on the SAME day -> must synchronize 'USD/EUR' so stale 0.90 never wins!
      client.setExchangeRate('eur/usd', d, 1.25);
      expect(client.getExchangeRate('USD', 'EUR', d), closeTo(0.80, 1e-9));
      expect(client.getExchangeRate('EUR', 'USD', d), closeTo(1.25, 1e-9));
      expect(client.exchangeRates['USD/EUR']![d], closeTo(0.80, 1e-9));

      // Multi-hop BFS triangulation also picks freshest edge when both direct & inverse exist
      final bfsClient = PortfolioClient(
        baseCurrency: 'JPY',
        exchangeRates: {
          'CHF/CAD': {DateTime(2025, 1, 1): 1.50}, // stale direct
          'CAD/CHF': {DateTime(2026, 6, 5): 0.50}, // fresh inverse => CHF/CAD = 2.00
          'CAD/JPY': {DateTime(2026, 6, 5): 110.0},
        },
      );
      final chfJpy = bfsClient.getExchangeRateInfo('CHF', 'JPY', DateTime(2026, 6, 5));
      expect(chfJpy.isFallback, isFalse);
      expect(chfJpy.rate, closeTo(220.0, 1e-6));
    });

    test(
        'LiveQuoteService reuses inverse FX key coverage for adaptive range and syncs same-day stale direct rate on inverse fallback',
        () async {
      final now = DateTime.utc(2026, 6, 5, 18, 0);
      final requestedFxUrls = <Uri>[];
      final tsToday = DateTime.utc(2026, 6, 5, 12, 0).millisecondsSinceEpoch ~/ 1000;

      final mockHttp = MockClient((req) async {
        requestedFxUrls.add(req.url);
        final seg = Uri.decodeComponent(req.url.pathSegments.last);
        if (seg == 'USDEUR=X') {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'gmtoffset': 0, 'exchangeTimezoneName': 'Europe/London'},
                    'timestamp': [tsToday],
                    'indicators': {
                      'quote': [
                        {'close': [0.85]},
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        // KRWEUR=X returns 404 -> falls back to EURKRW=X
        if (seg == 'KRWEUR=X') return http.Response('Not Found', 404);
        if (seg == 'EURKRW=X') {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'gmtoffset': 0, 'exchangeTimezoneName': 'Europe/London'},
                    'timestamp': [tsToday],
                    'indicators': {
                      'quote': [
                        {'close': [1600.0]}, // => KRW/EUR = 1/1600
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      // Pre-populate 400 days of inverse 'EUR/USD' up to yesterday (no 'USD/EUR' yet!)
      // and a stale same-day 'KRW/EUR' entry on 2026-06-05.
      final eurUsdHistory = <DateTime, double>{
        for (int i = 1; i <= 400; i++)
          DateTime(2026, 6, 5).subtract(Duration(days: i)): 1.10,
      };
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [
          Security(name: 'US Stock', currencyCode: 'USD', feed: 'MANUAL'),
          Security(name: 'KR Stock', currencyCode: 'KRW', feed: 'MANUAL'),
        ],
        exchangeRates: {
          'EUR/USD': eurUsdHistory,
          'KRW/EUR': {DateTime(2026, 6, 5): 1.0 / 1400.0}, // stale same-day direct rate
        },
      );

      final svc = LiveQuoteService(httpClient: mockHttp, nowProvider: () => now);
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      expect(summary.errors, isEmpty);
      // Because inverse EUR/USD already covered 400 days up to yesterday, USDEUR=X requested '1mo' (NOT '5y'!)
      final usdEurReq = requestedFxUrls.firstWhere(
        (u) => Uri.decodeComponent(u.pathSegments.last) == 'USDEUR=X',
      );
      expect(usdEurReq.queryParameters['range'], '1mo');

      // KRWEUR=X fell back to EURKRW=X (1600.0) and synchronized the stale same-day KRW/EUR entry!
      expect(
        client.getExchangeRate('KRW', 'EUR', DateTime(2026, 6, 5)),
        closeTo(1.0 / 1600.0, 1e-12),
      );
      expect(
        client.exchangeRates['KRW/EUR']![DateTime(2026, 6, 5)],
        closeTo(1.0 / 1600.0, 1e-12),
      );
    });

    test('saveFxRatesCache synchronizes stale same-day inverse entries already on disk', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_fx_inv_cache_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final d = DateTime(2026, 6, 5);

      // Portfolio A (USD base) saved stale EUR/USD = 1.00 on 2026-06-05
      final clientA = PortfolioClient(
        baseCurrency: 'USD',
        exchangeRates: {
          'EUR/USD': {d: 1.00},
        },
      );
      await repo.saveFxRatesCache(clientA);

      // Portfolio B (EUR base) later saves fresh USD/EUR = 0.80 on 2026-06-05
      final clientB = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          'USD/EUR': {d: 0.80},
        },
      );
      await repo.saveFxRatesCache(clientB);

      // Reload fresh client from disk -> BOTH directions agree on 0.80 / 1.25!
      final reloaded = PortfolioClient(baseCurrency: 'USD');
      await repo.hydrateFxRatesCache(reloaded);
      expect(reloaded.getExchangeRate('EUR', 'USD', d), closeTo(1.25, 1e-9));
      expect(reloaded.getExchangeRate('USD', 'EUR', d), closeTo(0.80, 1e-9));
    });
  });

  group('5. Step 0 split-hydration boundary, timestamp guard & latest override regressions', () {
    test('hydrateQuotesCache detects split on earliest boundary date even when upper median is 1.0',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_boundary_split_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);

      // Save post-split cache where 1 of 2 overlapping dates matches persisted (ratios = [0.10, 1.0])
      final writerSec = Security(
        uuid: 'sec-boundary',
        name: 'NVDA',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'NVDA',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 1200.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 10), price: 121.0),
        ],
      );
      writerSec.applyCachedPricesBatch(
        {
          DateTime(2024, 6, 7): 120.0,
          DateTime(2024, 6, 10): 121.0,
          DateTime(2024, 6, 11): 122.0,
        },
        isSplitAdjusted: true,
      );
      await repo.saveQuotesCache(PortfolioClient(baseCurrency: 'USD', securities: [writerSec]));

      // Reload into fresh security with pre-split Fri + post-split Mon + pre-split persisted <latest>
      final readerSec = Security(
        uuid: 'sec-boundary',
        name: 'NVDA',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'NVDA',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 7), price: 1200.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 10), price: 121.0),
        ],
        latest: LatestSecurityPrice(
          date: DateTime(2024, 6, 12), // newer calendar day (e.g. UTC+2 Desktop) with stale 10x price
          valueRaw: PpScale.doubleToPrice(1220.0),
        ),
      );
      await repo.hydrateQuotesCache(PortfolioClient(baseCurrency: 'USD', securities: [readerSec]));

      // Boundary ratio 0.10 MUST trigger overwriteForSplit -> NO 10x cliff on 2024-06-07!
      expect(readerSec.prices.map((e) => e.value).toList(), [120.0, 121.0, 122.0]);
      // Stale 10x persisted <latest> MUST also be overridden by post-split price!
      expect(readerSec.latestPrice, closeTo(122.0, 1e-6));
    });

    test('hydrateQuotesCache respects persistedUpdatedAt > cacheLatestFetchedAt even when cacheHasNewerDates is true',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_ts_guard_split_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);

      // Mobile cached pre-split quotes through Fri 2026-06-12 at 16:00Z
      final staleMobile = Security(
        uuid: 'sec-ts-guard',
        name: 'Split Corp',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'SPLT',
      );
      staleMobile.applyCachedPricesBatch(
        {
          DateTime(2026, 6, 10): 200.0,
          DateTime(2026, 6, 11): 204.0,
          DateTime(2026, 6, 12): 206.0,
        },
        isSplitAdjusted: true,
      );
      staleMobile.applyCachedLatestPrice(
        DateTime(2026, 6, 12),
        206.0,
        fetchedAt: DateTime.utc(2026, 6, 12, 16, 0),
      );
      await repo.saveQuotesCache(PortfolioClient(baseCurrency: 'USD', securities: [staleMobile]));

      // Mon 2026-06-15: Desktop synced post-split history through Thu 2026-06-11 with newer updatedAt
      final desktopPostSplit = Security(
        uuid: 'sec-ts-guard',
        name: 'Split Corp',
        currencyCode: 'USD',
        feed: 'YAHOO',
        tickerSymbol: 'SPLT',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 10), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 11), price: 102.0),
        ],
        updatedAt: DateTime.utc(2026, 6, 15, 10, 0),
      );
      await repo.hydrateQuotesCache(
        PortfolioClient(baseCurrency: 'USD', securities: [desktopPostSplit]),
      );

      // Stale pre-split cache MUST be skipped & pruned rather than overwriting Desktop's post-split prices
      expect(desktopPostSplit.prices.map((e) => e.value).toList(), [100.0, 102.0]);
      expect(desktopPostSplit.hasCachedQuotes, isFalse);
    });
  });
}
