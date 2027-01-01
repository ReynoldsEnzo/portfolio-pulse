import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';

http.Response _fxChartResponse({
  required List<int> timestamps,
  required List<double> closes,
  int? regularStart,
  int? regularEnd,
  int gmtOffset = 0,
  String tzName = 'Europe/London',
}) {
  return http.Response(
    jsonEncode({
      'chart': {
        'result': [
          {
            'meta': {
              'gmtoffset': gmtOffset,
              'exchangeTimezoneName': tzName,
              if (regularStart != null && regularEnd != null)
                'currentTradingPeriod': {
                  'regular': {
                    'start': regularStart,
                    'end': regularEnd,
                    'gmtoffset': gmtOffset,
                  },
                },
            },
            'timestamp': timestamps,
            'indicators': {
              'quote': [
                {'close': closes},
              ],
            },
          },
        ],
      },
    }),
    200,
  );
}

void main() {
  group('PR2 Quotes: Stop Yahoo 429 amplification & deduplicate failed FX pairs', () {
    test('HTTP 429 on FX fetch stops immediately without retrying inverse or USD triangulation legs',
        () async {
      final requestedSymbols = <String>[];
      final mockHttp = MockClient((req) async {
        final sym = Uri.decodeComponent(req.url.pathSegments.last);
        requestedSymbols.add(sym);
        return http.Response('Too Many Requests', 429);
      });

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [
          Security(name: 'UK Co', currencyCode: 'GBP', feed: 'MANUAL'),
        ],
      );

      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 5, 18, 0),
      );
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      // Must NOT amplify 429 into GBPEUR=X -> EURGBP=X -> GBPUSD=X -> USDGBP=X (4x)!
      expect(requestedSymbols, ['GBPEUR=X']);
      expect(summary.updatedFxPairs, 0);
      expect(summary.errors, isNotEmpty);
    });

    test('deduplicates and caches failed/succeeded FX legs across multiple currencies in one refresh cycle',
        () async {
      final callCounts = <String, int>{};
      final ts = DateTime.utc(2026, 6, 4, 0, 0).millisecondsSinceEpoch ~/ 1000;

      final mockHttp = MockClient((req) async {
        final sym = Uri.decodeComponent(req.url.pathSegments.last);
        callCounts[sym] = (callCounts[sym] ?? 0) + 1;
        // Direct & inverse for KRW and THB fail (404), forcing USD triangulation.
        // USD/EUR itself fails (500) AND EUR/USD fails (500): must NOT be re-hit by every currency!
        if (sym == 'KRWUSD=X' || sym == 'THBUSD=X') {
          return _fxChartResponse(timestamps: [ts], closes: [0.00075]);
        }
        return http.Response('Not Found', 404);
      });

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [
          Security(name: 'KR Co', currencyCode: 'KRW', feed: 'MANUAL'),
          Security(name: 'TH Co', currencyCode: 'THB', feed: 'MANUAL'),
        ],
      );

      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 5, 18, 0),
      );
      await svc.updateAllQuotes(client);
      svc.close();

      expect(callCounts['USDEUR=X'], 1, reason: 'Failed USDEUR=X must be cached per refresh cycle');
      expect(callCounts['EURUSD=X'], 1, reason: 'Failed EURUSD=X must be cached per refresh cycle');
    });

    test('Yahoo 429 on security quote propagates and skips subsequent FX fetches', () async {
      final requestedSymbols = <String>[];
      final mockHttp = MockClient((req) async {
        final sym = Uri.decodeComponent(req.url.pathSegments.last);
        requestedSymbols.add(sym);
        return http.Response('Too Many Requests', 429);
      });

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [
          Security(name: 'US Stock', currencyCode: 'USD', tickerSymbol: 'AAPL'),
        ],
      );
      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 5, 18, 0),
      );
      await svc.updateAllQuotes(client);
      svc.close();

      expect(requestedSymbols, ['AAPL']);
    });

    test('shared USD triangulation leg upgrades range when a later currency needs older history',
        () async {
      final usdEurRanges = <String>[];
      final ts2018 = DateTime.utc(2018, 1, 2, 0, 0).millisecondsSinceEpoch ~/ 1000;
      final ts2026 = DateTime.utc(2026, 6, 4, 0, 0).millisecondsSinceEpoch ~/ 1000;

      final mockHttp = MockClient((req) async {
        final sym = Uri.decodeComponent(req.url.pathSegments.last);
        final range = req.url.queryParameters['range'] ?? '';
        if (sym == 'USDEUR=X') {
          usdEurRanges.add(range);
          return _fxChartResponse(
            timestamps: range == 'max' ? [ts2018, ts2026] : [ts2026],
            closes: range == 'max' ? [0.83, 0.92] : [0.92],
          );
        }
        if (sym == 'KRWUSD=X') {
          return _fxChartResponse(timestamps: [ts2018, ts2026], closes: [0.0009, 0.00075]);
        }
        return http.Response('Not Found', 404);
      });

      final usdSec = Security(uuid: 's-usd', name: 'US Recent', currencyCode: 'USD', feed: 'MANUAL');
      final krwSec = Security(uuid: 's-krw', name: 'KR Old', currencyCode: 'KRW', feed: 'MANUAL');
      final port = Portfolio(
        uuid: 'p1',
        name: 'Main',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2018, 1, 2),
            currencyCode: 'KRW',
            amountRaw: 100000,
            sharesRaw: 100000000,
            type: PortfolioTransactionType.buy,
            securityUuid: 's-krw',
          ),
        ],
      );
      // Pre-seed 300+ days of recent USD/EUR (2025-07 .. 2026-06) so USD alone asks for '1mo',
      // while KRW bought in 2018 requires 'max' on the shared USD/EUR leg.
      final recentUsdEur = <DateTime, double>{
        for (int i = 1; i <= 320; i++)
          DateTime(2026, 6, 5).subtract(Duration(days: i)): 0.92,
      };
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [usdSec, krwSec],
        portfolios: [port],
        exchangeRates: {'USD/EUR': recentUsdEur},
      );

      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 5, 18, 0),
      );
      await svc.updateAllQuotes(client);
      svc.close();

      expect(usdEurRanges, contains('max'));
      expect(client.exchangeRates['USD/EUR']![DateTime(2018, 1, 2)], closeTo(0.83, 1e-9));
    });
  });

  group('PR2 Quotes: CoinGecko partial/malformed points & UTC timestamp normalization', () {
    test('preserves all valid historical dates despite malformed/partial points and spot failures',
        () async {
      final tsJun2 = DateTime.utc(2026, 6, 2, 0, 0).millisecondsSinceEpoch;
      final tsJun3 = DateTime.utc(2026, 6, 3, 0, 0).millisecondsSinceEpoch;
      final tsJun4 = DateTime.utc(2026, 6, 4, 0, 0).millisecondsSinceEpoch;
      final tsJun5Intraday = DateTime.utc(2026, 6, 5, 14, 30).millisecondsSinceEpoch;

      final mockHttp = MockClient((req) async {
        if (req.url.path.contains('/simple/price')) {
          // Malformed non-map entry for one coin must NOT abort other coins or history!
          return http.Response(
            jsonEncode({
              'ethereum': 'unexpected-string',
              'bitcoin': {'eur': '91250.5'},
            }),
            200,
          );
        }
        if (req.url.path.contains('/coins/bitcoin/market_chart')) {
          return http.Response(
            jsonEncode({
              'prices': [
                [tsJun2, 88000.0],
                [null, 88500.0],
                ['bad-ts', 88600.0],
                [1e30, 88700.0], // finite out-of-range timestamp must be skipped, not abort loop
                [tsJun3, null],
                [tsJun3, '89100.25'], // valid string-encoded value on same day as null entry
                [tsJun4 ~/ 1000, 90000.0], // seconds timestamp instead of ms
                ['malformed-short'],
                [tsJun5Intraday, 91500.0], // today's intraday point (excluded from history)
              ],
            }),
            200,
          );
        }
        if (req.url.path.contains('/coins/ethereum/market_chart')) {
          return http.Response(
            jsonEncode({
              'prices': [
                [tsJun4, 3400.0],
              ],
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final btc = Security(name: 'Bitcoin', onlineId: 'bitcoin', currencyCode: 'EUR', feed: 'COINGECKO');
      final eth = Security(name: 'Ethereum', onlineId: 'ethereum', currencyCode: 'EUR', feed: 'COINGECKO');
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [btc, eth]);

      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 5, 15, 0),
      );
      await svc.updateAllQuotes(client);
      svc.close();

      expect(btc.latest!.value, closeTo(91250.5, 1e-6));
      expect(btc.latest!.date, DateTime(2026, 6, 5));
      expect(btc.prices.map((p) => p.date).toList(), [
        DateTime(2026, 6, 2),
        DateTime(2026, 6, 3),
        DateTime(2026, 6, 4),
      ]);
      expect(btc.prices.map((p) => p.value).toList(), [88000.0, 89100.25, 90000.0]);
      // Ethereum still got its historical close despite malformed spot entry!
      expect(eth.prices.single.date, DateTime(2026, 6, 4));
      expect(eth.prices.single.value, closeTo(3400.0, 1e-6));
    });

    test('normalizes CoinGecko spot date to UTC calendar day consistently with historical closes',
        () async {
      // Simulate a local DateTime whose local calendar day differs from UTC:
      // e.g. in UTC+1 (Europe/Berlin), 2026-06-06 00:30 local == 2026-06-05 23:30Z UTC!
      final localAfterMidnight = DateTime(2026, 6, 6, 0, 30);
      final expectedUtc = localAfterMidnight.toUtc();
      final expectedUtcDay = DateTime(expectedUtc.year, expectedUtc.month, expectedUtc.day);

      final mockHttp = MockClient((req) async {
        if (req.url.path.contains('/simple/price')) {
          return http.Response(jsonEncode({'bitcoin': {'eur': 95000.0}}), 200);
        }
        return http.Response(jsonEncode({'prices': <dynamic>[]}), 200);
      });

      final btc = Security(name: 'Bitcoin', onlineId: 'bitcoin', currencyCode: 'EUR', feed: 'COINGECKO');
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [btc]);

      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => localAfterMidnight,
      );
      await svc.updateAllQuotes(client);
      svc.close();

      expect(btc.latest!.date, expectedUtcDay);
    });
  });

  group('PR2 Quotes: Bounded HTTP response buffering', () {
    test('rejects oversized upstream quote responses exceeding maxResponseBytes without OOM',
        () async {
      final oversizedChunk = Uint8List(512);
      final mockHttp = MockClient.streaming((req, _) async {
        // Streams 4 KB with NO Content-Length header -> must abort once > 1024 bytes!
        return http.StreamedResponse(
          Stream.fromIterable(List.generate(8, (_) => oversizedChunk)),
          200,
        );
      });

      final sec = Security(name: 'Oversized', currencyCode: 'EUR', tickerSymbol: 'BIG.DE');
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);

      final svc = LiveQuoteService(
        httpClient: mockHttp,
        maxResponseBytes: 1024,
      );
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      expect(summary.updatedSecurities, 0);
      expect(summary.errors, isNotEmpty);
      expect(summary.errors.first.toLowerCase(), contains('too large'));
    });
  });

  group('PR2 Quotes: Filter intraday/incomplete FX bars', () {
    test('skips incomplete intraday FX bar during open trading session and writes settled closes only',
        () async {
      final tsJun3 = DateTime.utc(2026, 6, 3, 0, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun4 = DateTime.utc(2026, 6, 4, 0, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun5Start = DateTime.utc(2026, 6, 5, 0, 0).millisecondsSinceEpoch ~/ 1000;
      final tsJun5Intraday = DateTime.utc(2026, 6, 5, 13, 45).millisecondsSinceEpoch ~/ 1000;
      final tsJun5End = DateTime.utc(2026, 6, 5, 23, 59).millisecondsSinceEpoch ~/ 1000;

      final mockHttp = MockClient((req) async {
        return _fxChartResponse(
          timestamps: [tsJun3, tsJun4, tsJun5Intraday],
          closes: [0.91, 0.92, 0.99], // 0.99 is an incomplete intraday spike!
          regularStart: tsJun5Start,
          regularEnd: tsJun5End,
        );
      });

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [Security(name: 'US Stock', currencyCode: 'USD', feed: 'MANUAL')],
        exchangeRates: {
          'USD/EUR': {DateTime(2026, 6, 4): 0.90},
        },
      );

      // Refresh at 14:00Z while regular FX session (00:00Z..23:59Z) is still open
      final svcOpen = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 5, 14, 0),
      );
      await svcOpen.updateAllQuotes(client);
      svcOpen.close();

      expect(client.exchangeRates['USD/EUR']![DateTime(2026, 6, 3)], closeTo(0.91, 1e-9));
      expect(client.exchangeRates['USD/EUR']![DateTime(2026, 6, 4)], closeTo(0.92, 1e-9));
      expect(
        client.exchangeRates['USD/EUR']!.containsKey(DateTime(2026, 6, 5)),
        isFalse,
        reason: 'Incomplete intraday FX bar must NOT overwrite or enter historical closes',
      );

      // Refresh after regular session close (2026-06-06 00:10Z) -> settled Jun 5 bar IS written
      final svcClosed = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 6, 0, 10),
      );
      await svcClosed.updateAllQuotes(client);
      svcClosed.close();

      expect(client.exchangeRates['USD/EUR']![DateTime(2026, 6, 5)], closeTo(0.99, 1e-9));
    });
  });

  group('PR2 Quotes: Minor-unit currency semantics (GBp, USc, EUc, ZAc, ILA)', () {
    test('handles exact PP minor-unit scaling without case-folding ambiguity between USD/USc or GBP/GBp',
        () {
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'GBp', securityCurrency: 'GBP'),
        closeTo(0.01, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'GBP', securityCurrency: 'GBp'),
        closeTo(100.0, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'GBp', securityCurrency: 'GBX'),
        closeTo(1.0, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'USD', securityCurrency: 'USc'),
        closeTo(100.0, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'USc', securityCurrency: 'USD'),
        closeTo(0.01, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'USC', securityCurrency: 'USD'),
        closeTo(0.01, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'EUR', securityCurrency: 'EUc'),
        closeTo(100.0, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'EUc', securityCurrency: 'EUR'),
        closeTo(0.01, 1e-12),
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'EUC', securityCurrency: 'EUR'),
        closeTo(0.01, 1e-12),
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
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'USc', securityCurrency: 'EUR'),
        isNull,
      );
      expect(
        LiveQuoteService.resolveYahooCurrencyScale(yahooCurrency: 'GBp', securityCurrency: 'USD'),
        isNull,
      );
    });
  });
}
