import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Problem 4: Queued SAF writes re-read fresh registry entries', () {
    test(
      'Back-to-back saveClient calls sharing the initial stale entry do not raise false SafConflictException',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_saf_queue_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        Uint8List externalSafBytes = PortfolioXmlCodec.encodeBytes(
          client,
          format: PortfolioFileFormat.zip,
        );
        int safWriteCount = 0;

        final repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          safReaderOverride: (_) async => Uint8List.fromList(externalSafBytes),
          safWriterOverride: (_, bytes) async {
            await Future<void>.delayed(const Duration(milliseconds: 15));
            externalSafBytes = Uint8List.fromList(bytes);
            safWriteCount++;
            return true;
          },
        );

        final (staleEntry, _) = await repo.importBytes(
          displayName: 'SAF Rapid Edits',
          bytes: externalSafBytes,
          safUri: 'content://org.syncthing/rapid.portfolio',
        );

        // Queue 3 edits back-to-back using the SAME initial `staleEntry` (with H0)
        final clientA = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [
            Account(
              uuid: 'acc-1',
              name: 'Cash',
              currencyCode: 'EUR',
              transactions: [
                AccountTransaction(
                  date: DateTime(2026, 6, 1),
                  currencyCode: 'EUR',
                  amountRaw: PpScale.doubleToAmount(100),
                  type: AccountTransactionType.deposit,
                  note: 'Edit A',
                ),
              ],
            ),
          ],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        final clientB = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [
            Account(
              uuid: 'acc-1',
              name: 'Cash',
              currencyCode: 'EUR',
              transactions: [
                AccountTransaction(
                  date: DateTime(2026, 6, 1),
                  currencyCode: 'EUR',
                  amountRaw: PpScale.doubleToAmount(100),
                  type: AccountTransactionType.deposit,
                  note: 'Edit A',
                ),
                AccountTransaction(
                  date: DateTime(2026, 6, 2),
                  currencyCode: 'EUR',
                  amountRaw: PpScale.doubleToAmount(200),
                  type: AccountTransactionType.deposit,
                  note: 'Edit B',
                ),
              ],
            ),
          ],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        final clientC = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [
            Account(
              uuid: 'acc-1',
              name: 'Cash',
              currencyCode: 'EUR',
              transactions: [
                AccountTransaction(
                  date: DateTime(2026, 6, 3),
                  currencyCode: 'EUR',
                  amountRaw: PpScale.doubleToAmount(300),
                  type: AccountTransactionType.deposit,
                  note: 'Edit C',
                ),
              ],
            ),
          ],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );

        final results = await Future.wait([
          repo.saveClient(staleEntry, clientA),
          repo.saveClient(staleEntry, clientB),
          repo.saveClient(staleEntry, clientC),
        ]);

        expect(safWriteCount, 3);
        final finalEntry = results.last;
        expect(finalEntry.hasUnsyncedChanges, isFalse);
        expect(
          finalEntry.lastKnownSafSha256,
          sha256.convert(externalSafBytes).toString(),
        );
        final decodedSaf = PortfolioXmlCodec.decodeBytes(externalSafBytes);
        expect(
          decodedSaf.client.findAccountByUuid('acc-1')!.transactions.single.note,
          'Edit C',
        );
      },
    );

    test(
      'Queued saveClient -> convertEntryFormat -> saveClient with stale entry uses fresh SAF hash, format, and localPath',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_saf_convert_queue_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final baseClient = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        Uint8List externalSafBytes = PortfolioXmlCodec.encodeBytes(
          baseClient,
          format: PortfolioFileFormat.xml,
        );

        final repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          safReaderOverride: (_) async => Uint8List.fromList(externalSafBytes),
          safWriterOverride: (_, bytes) async {
            externalSafBytes = Uint8List.fromList(bytes);
            return true;
          },
        );

        final (staleEntry, _) = await repo.importBytes(
          displayName: 'SAF Convert Queue',
          bytes: externalSafBytes,
          safUri: 'content://org.syncthing/convert.xml',
        );
        expect(staleEntry.format, PortfolioFileFormat.xml);
        expect(staleEntry.localPath.endsWith('.xml'), isTrue);

        // Queue save -> convert (.xml -> .portfolio zip) -> save, all with staleEntry!
        final clientFinal = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [
            Account(
              uuid: 'acc-1',
              name: 'Cash',
              currencyCode: 'EUR',
              transactions: [
                AccountTransaction(
                  date: DateTime(2026, 6, 10),
                  currencyCode: 'EUR',
                  amountRaw: PpScale.doubleToAmount(777),
                  type: AccountTransactionType.deposit,
                  note: 'After Convert',
                ),
              ],
            ),
          ],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );

        final f1 = repo.saveClient(staleEntry, baseClient);
        final f2 = repo.convertEntryFormat(
          staleEntry,
          baseClient,
          targetFormat: PortfolioFileFormat.zip,
        );
        final f3 = repo.saveClient(staleEntry, clientFinal);

        final results = await Future.wait([f1, f2, f3]);
        final finalEntry = results.last;

        expect(finalEntry.format, PortfolioFileFormat.zip);
        expect(finalEntry.localPath.endsWith('.portfolio'), isTrue);
        expect(await File(finalEntry.localPath).exists(), isTrue);
        expect(await File(staleEntry.localPath).exists(), isFalse);
        expect(
          finalEntry.lastKnownSafSha256,
          sha256.convert(externalSafBytes).toString(),
        );

        final decodedSaf = PortfolioXmlCodec.decodeBytes(externalSafBytes);
        expect(decodedSaf.format, PortfolioFileFormat.zip);
        expect(
          decodedSaf.client.findAccountByUuid('acc-1')!.transactions.single.note,
          'After Convert',
        );
      },
    );

    test(
      'Concurrent WebDAV ETag / Drive metadata updates are preserved across in-flight saveClient and restoreBackup',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_saf_meta_race_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        Uint8List externalSafBytes = PortfolioXmlCodec.encodeBytes(
          client,
          format: PortfolioFileFormat.zip,
        );

        final safWriteStarted = Completer<void>();
        final allowSafWriteToFinish = Completer<void>();

        final repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          safReaderOverride: (_) async => Uint8List.fromList(externalSafBytes),
          safWriterOverride: (_, bytes) async {
            if (!safWriteStarted.isCompleted) safWriteStarted.complete();
            await allowSafWriteToFinish.future;
            externalSafBytes = Uint8List.fromList(bytes);
            return true;
          },
        );

        final (staleEntry, _) = await repo.importBytes(
          displayName: 'Concurrent Meta',
          bytes: externalSafBytes,
          safUri: 'content://org.syncthing/meta.portfolio',
        );

        final saveFuture = repo.saveClient(staleEntry, client);
        await safWriteStarted.future;

        // While saveClient is mid-flight, simulate concurrent WebDAV + Drive metadata update
        await repo.updateEntryMetadata(
          staleEntry.id,
          (curr) => curr.copyWith(
            webdavHref: 'https://cloud.example/dav/meta.portfolio',
            webdavEtag: '"etag-v2"',
            driveFileId: 'drive-id-123',
            driveLastSyncedMd5: 'abc123md5',
            webdavLastSyncedMd5: 'def456md5',
          ),
        );

        allowSafWriteToFinish.complete();
        final saved = await saveFuture;

        expect(saved.webdavHref, 'https://cloud.example/dav/meta.portfolio');
        expect(saved.webdavEtag, '"etag-v2"');
        expect(saved.driveFileId, 'drive-id-123');
        expect(saved.driveLastSyncedMd5, 'abc123md5');
        expect(saved.webdavLastSyncedMd5, 'def456md5');
        expect(saved.lastKnownSafSha256, sha256.convert(externalSafBytes).toString());

        // Also verify restoreBackup with the original staleEntry preserves the metadata!
        final backups = await repo.listBackupsFor(staleEntry.id);
        expect(backups, isNotEmpty);
        final (restored, _) = await repo.restoreBackup(staleEntry, backups.first);
        expect(restored.webdavHref, 'https://cloud.example/dav/meta.portfolio');
        expect(restored.webdavEtag, '"etag-v2"');
        expect(restored.driveFileId, 'drive-id-123');
      },
    );
  });

  group('Problem 5: Quote service feed hygiene, <latest>, exchange TZ, GBp & sidecar cache', () {
    test(
      'Only fetches YAHOO / YAHOO-ADJUSTEDCLOSE / null feeds (and COINGECKO); desktop feeds are untouched',
      () async {
        final requestedUris = <Uri>[];
        final mockHttp = MockClient((req) async {
          requestedUris.add(req.url);
          if (req.url.host.contains('coingecko')) {
            return http.Response(
              jsonEncode({'bitcoin': {'eur': 88000.0}}),
              200,
            );
          }
          if (req.url.path.contains('SPY')) {
            return http.Response(
              jsonEncode({
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'currency': 'USD',
                        'gmtoffset': -14400,
                        'exchangeTimezoneName': 'America/New_York',
                        'regularMarketPrice': 555.0,
                        'regularMarketTime':
                            DateTime.utc(2026, 6, 5, 20, 0).millisecondsSinceEpoch ~/ 1000,
                      },
                      'timestamp': [
                        DateTime.utc(2026, 6, 5, 13, 30).millisecondsSinceEpoch ~/ 1000,
                      ],
                      'indicators': {
                        'quote': [
                          {'close': [560.0]},
                        ],
                        'adjclose': [
                          {'adjclose': [550.0]},
                        ],
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path.contains('SAP.DE')) {
            return http.Response(
              jsonEncode({
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'currency': 'EUR',
                        'gmtoffset': 7200,
                        'exchangeTimezoneName': 'Europe/Berlin',
                        'regularMarketPrice': 210.5,
                        'regularMarketTime':
                            DateTime.utc(2026, 6, 5, 15, 30).millisecondsSinceEpoch ~/ 1000,
                      },
                      'timestamp': [
                        DateTime.utc(2026, 6, 5, 7, 0).millisecondsSinceEpoch ~/ 1000,
                      ],
                      'indicators': {
                        'quote': [
                          {'close': [209.0]},
                        ],
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path.contains('AAPL')) {
            return http.Response(
              jsonEncode({
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'currency': 'USD',
                        'gmtoffset': -14400,
                        'regularMarketPrice': 225.0,
                        'regularMarketTime':
                            DateTime.utc(2026, 6, 5, 20, 0).millisecondsSinceEpoch ~/ 1000,
                      },
                      'timestamp': [
                        DateTime.utc(2026, 6, 5, 13, 30).millisecondsSinceEpoch ~/ 1000,
                      ],
                      'indicators': {
                        'quote': [
                          {'close': [224.0]},
                        ],
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          // FX USD/EUR
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'gmtoffset': 3600, 'exchangeTimezoneName': 'Europe/London'},
                    'timestamp': [
                      DateTime.utc(2026, 6, 5, 12, 0).millisecondsSinceEpoch ~/ 1000,
                    ],
                    'indicators': {
                      'quote': [
                        {'close': [0.91]},
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        });

        final ppReport = Security(
          name: 'SAP (PP-Report)',
          currencyCode: 'EUR',
          tickerSymbol: 'SAP',
          feed: 'PORTFOLIO-REPORT',
        )..upsertPrice(DateTime(2026, 6, 4), 205.0);
        final ppShort = Security(
          name: 'SAP (PP)',
          currencyCode: 'EUR',
          tickerSymbol: 'SAP',
          feed: 'PP',
        )..upsertPrice(DateTime(2026, 6, 4), 205.0);
        final htmlTable = Security(
          name: 'Allianz HTML',
          currencyCode: 'EUR',
          tickerSymbol: 'ALV',
          feed: 'GENERIC_HTML_TABLE',
        );
        final alphaVantage = Security(
          name: 'MSFT AV',
          currencyCode: 'USD',
          tickerSymbol: 'MSFT',
          feed: 'ALPHAVANTAGE',
        );
        final leeks = Security(
          name: 'Siemens Leeks',
          currencyCode: 'EUR',
          tickerSymbol: 'SIE',
          feed: 'LEEKS',
        );
        final manual = Security(
          name: 'Manual Stock',
          currencyCode: 'EUR',
          tickerSymbol: 'MAN',
          feed: 'MANUAL',
        );
        final yahooSap = Security(
          name: 'SAP Yahoo',
          currencyCode: 'EUR',
          tickerSymbol: 'SAP.DE',
          feed: 'YAHOO',
        );
        final nullFeedAapl = Security(
          name: 'Apple Null Feed',
          currencyCode: 'USD',
          tickerSymbol: 'AAPL',
          feed: null,
        );
        final yahooAdjSpy = Security(
          name: 'SPY AdjClose',
          currencyCode: 'USD',
          tickerSymbol: 'SPY',
          feed: 'YAHOO-ADJUSTEDCLOSE',
        );
        final btc = Security(
          name: 'Bitcoin',
          currencyCode: 'EUR',
          onlineId: 'bitcoin',
          feed: 'COINGECKO',
        );

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          securities: [
            ppReport,
            ppShort,
            htmlTable,
            alphaVantage,
            leeks,
            manual,
            yahooSap,
            nullFeedAapl,
            yahooAdjSpy,
            btc,
          ],
        );

        final svc = LiveQuoteService(
          httpClient: mockHttp,
          nowProvider: () => DateTime.utc(2026, 6, 7, 12, 0),
        );
        final summary = await svc.updateAllQuotes(client);
        svc.close();

        expect(summary.errors, isEmpty);
        expect(summary.updatedSecurities, 4); // SAP.DE, AAPL, SPY, BTC

        final paths = requestedUris.map((u) => u.path).toList();
        expect(paths.any((path) => path.endsWith('/SAP')), isFalse);
        expect(paths.any((path) => path.endsWith('/ALV')), isFalse);
        expect(paths.any((path) => path.endsWith('/MSFT')), isFalse);
        expect(paths.any((path) => path.endsWith('/SIE')), isFalse);
        expect(paths.any((path) => path.endsWith('/MAN')), isFalse);

        // Desktop-configured securities remain untouched
        expect(ppReport.prices, hasLength(1));
        expect(ppReport.latestPrice, closeTo(205.0, 1e-6));
        expect(ppShort.prices, hasLength(1));
        expect(htmlTable.prices, isEmpty);
        expect(alphaVantage.prices, isEmpty);
        expect(leeks.prices, isEmpty);
        expect(manual.prices, isEmpty);

        // Supported feeds updated accurately
        expect(yahooSap.prices.single.value, closeTo(209.0, 1e-6));
        expect(yahooSap.latest!.value, closeTo(210.5, 1e-6));
        expect(nullFeedAapl.prices.single.value, closeTo(224.0, 1e-6));
        expect(nullFeedAapl.latest!.value, closeTo(225.0, 1e-6));
        // YAHOO-ADJUSTEDCLOSE uses adjclose (550.0) instead of unadjusted close (560.0)
        expect(yahooAdjSpy.prices.single.value, closeTo(550.0, 1e-6));
        expect(yahooAdjSpy.latest!.value, closeTo(555.0, 1e-6));
        // CoinGecko writes spot price to <latest>, not historical prices
        expect(btc.prices, isEmpty);
        expect(btc.latest!.value, closeTo(88000.0, 1e-6));
      },
    );

    test(
      'regularMarketPrice is written only to <latest> (never historical prices) on weekends and during open sessions',
      () async {
        // 1. Sunday refresh: Friday close + Friday regularMarketTime -> NO Sunday historical close!
        final sundayNow = DateTime.utc(2026, 6, 7, 15, 0);
        final fridayOpen = DateTime.utc(2026, 6, 5, 13, 30).millisecondsSinceEpoch ~/ 1000;
        final fridayRegTime = DateTime.utc(2026, 6, 5, 20, 0).millisecondsSinceEpoch ~/ 1000;

        final weekendHttp = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {
                      'currency': 'EUR',
                      'gmtoffset': 7200,
                      'exchangeTimezoneName': 'Europe/Berlin',
                      'regularMarketPrice': 101.25,
                      'regularMarketTime': fridayRegTime,
                      'regularMarketDayHigh': 102.5,
                      'regularMarketDayLow': 99.75,
                      'regularMarketVolume': 420000,
                    },
                    'timestamp': [fridayOpen],
                    'indicators': {
                      'quote': [
                        {'close': [100.0]},
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        });

        final sec1 = Security(name: 'Weekend Stock', currencyCode: 'EUR', tickerSymbol: 'WKND.DE');
        final svc1 = LiveQuoteService(httpClient: weekendHttp, nowProvider: () => sundayNow);
        await svc1.updateAllQuotes(PortfolioClient(baseCurrency: 'EUR', securities: [sec1]));
        svc1.close();

        expect(sec1.prices, hasLength(1));
        expect(sec1.prices.single.date, DateTime(2026, 6, 5));
        expect(sec1.prices.single.value, closeTo(100.0, 1e-6));
        expect(sec1.latest, isNotNull);
        expect(sec1.latest!.date, DateTime(2026, 6, 5));
        expect(sec1.latest!.value, closeTo(101.25, 1e-6));
        expect(PpScale.priceToDouble(sec1.latest!.highRaw), closeTo(102.5, 1e-6));
        expect(PpScale.priceToDouble(sec1.latest!.lowRaw), closeTo(99.75, 1e-6));
        expect(sec1.latest!.volume, 420000);

        // 2. Open trading session: today's incomplete bar is skipped from historical prices
        //    while regularMarketPrice updates <latest>.
        final mondayMidday = DateTime.utc(2026, 6, 8, 12, 0);
        final monStart = DateTime.utc(2026, 6, 8, 7, 0).millisecondsSinceEpoch ~/ 1000;
        final monEnd = DateTime.utc(2026, 6, 8, 15, 30).millisecondsSinceEpoch ~/ 1000;
        final monNowSec = mondayMidday.millisecondsSinceEpoch ~/ 1000;

        final intradayHttp = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {
                      'currency': 'EUR',
                      'gmtoffset': 7200,
                      'exchangeTimezoneName': 'Europe/Berlin',
                      'regularMarketPrice': 103.40,
                      'regularMarketTime': monNowSec,
                      'currentTradingPeriod': {
                        'regular': {'start': monStart, 'end': monEnd, 'gmtoffset': 7200},
                      },
                    },
                    'timestamp': [fridayOpen, monStart],
                    'indicators': {
                      'quote': [
                        {'close': [100.0, 103.40]},
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        });

        final sec2 = Security(name: 'Intraday Stock', currencyCode: 'EUR', tickerSymbol: 'INTRA.DE');
        final svc2 = LiveQuoteService(httpClient: intradayHttp, nowProvider: () => mondayMidday);
        await svc2.updateAllQuotes(PortfolioClient(baseCurrency: 'EUR', securities: [sec2]));
        svc2.close();

        expect(sec2.prices, hasLength(1));
        expect(sec2.prices.single.date, DateTime(2026, 6, 5)); // Monday incomplete bar excluded!
        expect(sec2.latest!.date, DateTime(2026, 6, 8));
        expect(sec2.latest!.value, closeTo(103.40, 1e-6));
      },
    );

    test(
      'Daily bars use exchange gmtoffset / exchangeTimezoneName (ASX & NZX do not shift by a day)',
      () async {
        // ASX (AEDT UTC+11 = 39600s): 2026-01-20 10:00 AEDT = 2026-01-19 23:00 UTC
        final asxBarUtc = DateTime.utc(2026, 1, 19, 23, 0).millisecondsSinceEpoch ~/ 1000;
        // NZX (NZST UTC+12 = 43200s): 2026-06-02 10:00 NZST = 2026-06-01 22:00 UTC
        final nzxBarUtc = DateTime.utc(2026, 6, 1, 22, 0).millisecondsSinceEpoch ~/ 1000;
        // FX London BST (UTC+1 = 3600s): 2026-06-02 00:00 BST = 2026-06-01 23:00 UTC
        final fxBarUtc = DateTime.utc(2026, 6, 1, 23, 0).millisecondsSinceEpoch ~/ 1000;

        final mockHttp = MockClient((req) async {
          if (req.url.path.contains('BHP.AX')) {
            return http.Response(
              jsonEncode({
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'currency': 'AUD',
                        'gmtoffset': 39600,
                        'exchangeTimezoneName': 'Australia/Sydney',
                        'regularMarketPrice': 45.2,
                        'regularMarketTime': asxBarUtc,
                      },
                      'timestamp': [asxBarUtc],
                      'indicators': {
                        'quote': [
                          {'close': [45.0]},
                        ],
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path.contains('FPH.NZ')) {
            return http.Response(
              jsonEncode({
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'currency': 'NZD',
                        // Intentionally omit gmtoffset to verify exchangeTimezoneName fallback
                        'exchangeTimezoneName': 'Pacific/Auckland',
                        'regularMarketPrice': 30.5,
                        'regularMarketTime': nzxBarUtc,
                      },
                      'timestamp': [nzxBarUtc],
                      'indicators': {
                        'quote': [
                          {'close': [30.0]},
                        ],
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {
                      'gmtoffset': 3600,
                      'exchangeTimezoneName': 'Europe/London',
                    },
                    'timestamp': [fxBarUtc],
                    'indicators': {
                      'quote': [
                        {'close': [0.60]},
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        });

        final bhp = Security(name: 'BHP', currencyCode: 'AUD', tickerSymbol: 'BHP.AX');
        final fph = Security(name: 'Fisher & Paykel', currencyCode: 'NZD', tickerSymbol: 'FPH.NZ');
        final client = PortfolioClient(baseCurrency: 'EUR', securities: [bhp, fph]);

        final svc = LiveQuoteService(httpClient: mockHttp);
        final summary = await svc.updateAllQuotes(client);
        svc.close();

        expect(summary.errors, isEmpty);
        expect(bhp.prices.single.date, DateTime(2026, 1, 20));
        expect(bhp.latest!.date, DateTime(2026, 1, 20));
        expect(fph.prices.single.date, DateTime(2026, 6, 2));
        expect(fph.latest!.date, DateTime(2026, 6, 2));
        expect(client.exchangeRates['AUD/EUR']!.containsKey(DateTime(2026, 6, 2)), isTrue);
      },
    );

    test(
      'Normalizes GBp/GBX pence (and ZAc/ILA) to major currency and rejects cross-currency mismatches',
      () async {
        expect(
          LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'GBp', securityCurrency: 'GBP'),
          closeTo(0.01, 1e-12),
        );
        expect(
          LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'GBX', securityCurrency: 'GBP'),
          closeTo(0.01, 1e-12),
        );
        expect(
          LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'GBP', securityCurrency: 'GBP'),
          closeTo(1.0, 1e-12),
        );
        expect(
          LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'ZAc', securityCurrency: 'ZAR'),
          closeTo(0.01, 1e-12),
        );
        expect(
          LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'ILA', securityCurrency: 'ILS'),
          closeTo(0.01, 1e-12),
        );
        expect(
          LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'USD', securityCurrency: 'EUR'),
          isNull,
        );

        final ts = DateTime.utc(2026, 6, 5, 10, 0).millisecondsSinceEpoch ~/ 1000;
        final mockHttp = MockClient((req) async {
          if (req.url.path.contains('VOD.L')) {
            return http.Response(
              jsonEncode({
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'currency': 'GBp',
                        'gmtoffset': 3600,
                        'regularMarketPrice': 7250.0,
                        'regularMarketTime': ts,
                        'regularMarketDayHigh': 7300.0,
                        'regularMarketDayLow': 7100.0,
                      },
                      'timestamp': [ts],
                      'indicators': {
                        'quote': [
                          {'close': [7200.0]},
                        ],
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path.contains('/SAP')) {
            // NYSE ADR in USD for an EUR security -> must be rejected!
            return http.Response(
              jsonEncode({
                'chart': {
                  'result': [
                    {
                      'meta': {
                        'currency': 'USD',
                        'gmtoffset': -14400,
                        'regularMarketPrice': 250.0,
                        'regularMarketTime': ts,
                      },
                      'timestamp': [ts],
                      'indicators': {
                        'quote': [
                          {'close': [248.0]},
                        ],
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'gmtoffset': 0},
                    'timestamp': [ts],
                    'indicators': {
                      'quote': [
                        {'close': [1.18]},
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        });

        final vod = Security(name: 'Vodafone', currencyCode: 'GBP', tickerSymbol: 'VOD.L');
        final wrongSap = Security(
          name: 'SAP Wrong Ticker',
          currencyCode: 'EUR',
          tickerSymbol: 'SAP',
          feed: null,
        )..upsertPrice(DateTime(2026, 6, 4), 210.0);

        final client = PortfolioClient(baseCurrency: 'EUR', securities: [vod, wrongSap]);
        final svc = LiveQuoteService(httpClient: mockHttp);
        final summary = await svc.updateAllQuotes(client);
        svc.close();

        expect(summary.updatedSecurities, 1);
        expect(summary.errors.any((e) => e.contains('Currency mismatch')), isTrue);

        // GBp -> GBP divided by 100 (72.00 GBP, not 7200 GBP!)
        expect(vod.prices.single.value, closeTo(72.0, 1e-6));
        expect(vod.latest!.value, closeTo(72.5, 1e-6));
        expect(PpScale.priceToDouble(vod.latest!.highRaw), closeTo(73.0, 1e-6));
        expect(PpScale.priceToDouble(vod.latest!.lowRaw), closeTo(71.0, 1e-6));

        // EUR security rejected USD ADR response completely
        expect(wrongSap.prices, hasLength(1));
        expect(wrongSap.latestPrice, closeTo(210.0, 1e-6));
      },
    );

    test(
      'Sidecar quote cache avoids rewriting master file & SAF by default, hydrates across restarts, and respects opt-in setting',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_quotes_sidecar_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final sec = Security(
          uuid: 'sec-yahoo-1',
          name: 'SAP SE',
          currencyCode: 'EUR',
          tickerSymbol: 'SAP.DE',
          feed: 'YAHOO',
        )..upsertPrice(DateTime(2026, 6, 1), 200.0);
        final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
        final initialClient = PortfolioClient(
          baseCurrency: 'EUR',
          securities: [sec],
          accounts: [acc],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        Uint8List externalSafBytes = PortfolioXmlCodec.encodeBytes(
          initialClient,
          format: PortfolioFileFormat.zip,
        );
        int safWriteCount = 0;

        final repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          safReaderOverride: (_) async => Uint8List.fromList(externalSafBytes),
          safWriterOverride: (_, bytes) async {
            externalSafBytes = Uint8List.fromList(bytes);
            safWriteCount++;
            return true;
          },
        );

        final (entry, _) = await repo.importBytes(
          displayName: 'Sidecar Quotes Test',
          bytes: externalSafBytes,
          safUri: 'content://org.syncthing/sidecar.portfolio',
        );
        final masterBytesBefore = await File(entry.localPath).readAsBytes();

        final ts = DateTime.utc(2026, 6, 5, 10, 0).millisecondsSinceEpoch ~/ 1000;
        LiveQuoteService buildQuoteSvc() => LiveQuoteService(
              httpClient: MockClient((_) async {
                return http.Response(
                  jsonEncode({
                    'chart': {
                      'result': [
                        {
                          'meta': {
                            'currency': 'EUR',
                            'gmtoffset': 7200,
                            'regularMarketPrice': 215.75,
                            'regularMarketTime': ts,
                          },
                          'timestamp': [ts],
                          'indicators': {
                            'quote': [
                              {'close': [214.0]},
                            ],
                          },
                        },
                      ],
                    },
                  }),
                  200,
                );
              }),
              nowProvider: () => DateTime.utc(2026, 6, 6, 12, 0),
            );

        final ctrl1 = PortfolioController(
          storage: repo,
          autoInit: false,
        );
        addTearDown(ctrl1.dispose);
        final quotes1 = QuoteRefreshService(ctrl1, quotes: buildQuoteSvc());
        final crud1 = PortfolioCrudService(ctrl1.mutateClient);
        await ctrl1.initialize();

        // 1. Default behavior: refreshLiveQuotes stores in sidecar cache ONLY
        final summary = await quotes1.refreshLiveQuotes();
        expect(summary, isNotNull);
        expect(summary!.updatedSecurities, 1);

        // Master file & SAF MUST NOT have been rewritten or marked unsynced!
        expect(safWriteCount, 0);
        expect(await File(entry.localPath).readAsBytes(), masterBytesBefore);
        expect(ctrl1.currentTestState.activeEntry!.hasUnsyncedChanges, isFalse);

        // In-memory state immediately reflects fetched quotes
        final inMemSec = ctrl1.currentTestState.client!.findSecurityByUuid('sec-yahoo-1')!;
        expect(inMemSec.prices.map((p) => p.value), containsAll([200.0, 214.0]));
        expect(inMemSec.latest!.value, closeTo(215.75, 1e-6));

        // Sidecar cache file exists
        final cacheFile = File(p.join(tempDir.path, 'portfolio_pulse', 'quotes_cache.json'));
        expect(await cacheFile.exists(), isTrue);

        // 2. Subsequent transaction save while opt-in is OFF still keeps master file clean of cached quotes
        await crud1.addAccountTransaction(
          accountUuid: 'acc-1',
          date: DateTime(2026, 6, 6),
          type: AccountTransactionType.deposit,
          amount: 500.0,
          note: 'Cash Deposit',
        );
        expect(safWriteCount, 1);
        final decodedAfterTx = PortfolioXmlCodec.decodeBytes(externalSafBytes);
        final persistedSecAfterTx = decodedAfterTx.client.findSecurityByUuid('sec-yahoo-1')!;
        expect(persistedSecAfterTx.prices, hasLength(1));
        expect(persistedSecAfterTx.prices.single.value, closeTo(200.0, 1e-6));
        expect(persistedSecAfterTx.latest!.value, closeTo(200.0, 1e-6));

        // 3. Simulated restart: new controller hydrates cached quotes from quotes_cache.json
        final ctrl2 = PortfolioController(
          storage: repo,
          autoInit: false,
        );
        addTearDown(ctrl2.dispose);
        final quotes2 = QuoteRefreshService(ctrl2, quotes: buildQuoteSvc());
        await ctrl2.initialize();

        final hydratedSec = ctrl2.currentTestState.client!.findSecurityByUuid('sec-yahoo-1')!;
        expect(hydratedSec.prices.map((p) => p.value), containsAll([200.0, 214.0]));
        expect(hydratedSec.latest!.value, closeTo(215.75, 1e-6));
        expect(safWriteCount, 1); // Still untouched on restart!

        // 4. Opt-in enabled: refreshLiveQuotes writes fetched quotes into master file + SAF
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('app_persist_quotes_to_file', true);

        await quotes2.refreshLiveQuotes();
        expect(safWriteCount, 2);
        final decodedOptIn = PortfolioXmlCodec.decodeBytes(externalSafBytes);
        final persistedSecOptIn = decodedOptIn.client.findSecurityByUuid('sec-yahoo-1')!;
        expect(persistedSecOptIn.prices.map((p) => p.value), containsAll([200.0, 214.0]));
        expect(persistedSecOptIn.latest!.value, closeTo(215.75, 1e-6));
      },
    );
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get currentTestState => state;
}
