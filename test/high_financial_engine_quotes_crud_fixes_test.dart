import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingVault extends SecureVaultService {
  bool failSave;
  String? storedAlerts;

  _FailingVault({this.failSave = true});

  @override
  Future<String?> readPriceAlertsJson() async => storedAlerts;

  @override
  Future<void> savePriceAlertsJson(String json) async {
    if (failSave) throw StateError('Keystore write failure');
    storedAlerts = json;
  }
}

class _InMemoryPrefs implements AppPreferencesStore {
  final Map<String, Object> _store = {};

  @override
  Future<bool> containsKey(String key) async => _store.containsKey(key);

  @override
  Future<bool?> getBool(String key) async => _store[key] as bool?;

  @override
  Future<int?> getInt(String key) async => _store[key] as int?;

  @override
  Future<String?> getString(String key) async => _store[key] as String?;

  @override
  Future<void> remove(String key) async => _store.remove(key);

  @override
  Future<void> setBool(String key, bool value) async => _store[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _store[key] = value;

  @override
  Future<void> setString(String key, String value) async => _store[key] = value;
}

class _NoOpPlatformBridge extends MethodChannelPlatformBridge {
  @override
  bool get supportsLocalNotifications => false;
  @override
  bool get supportsBackgroundAlerts => false;
  @override
  bool get supportsHomeWidget => false;
  @override
  bool get supportsShakeToDiscreet => false;
  @override
  bool get supportsScreenshotProtection => false;
}

void main() {
  group('4.1 FX backfill for security/unit currencies & future-rate fallback flag', () {
    test('updateAllQuotes fetches max FX history for USD ETF bought from EUR account in 2016 and unit currencies', () async {
      final requestedFxUrls = <Uri>[];
      final mockHttp = MockClient((req) async {
        final decodedPath = Uri.decodeComponent(req.url.path);
        if (decodedPath.contains('=X')) {
          requestedFxUrls.add(req.url);
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'gmtoffset': 0, 'exchangeTimezoneName': 'Europe/London'},
                    'timestamp': [
                      DateTime.utc(2016, 1, 15, 0, 0).millisecondsSinceEpoch ~/ 1000,
                    ],
                    'indicators': {
                      'quote': [
                        {
                          'close': [0.91],
                        },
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
                    'currency': 'USD',
                    'gmtoffset': -18000,
                    'exchangeTimezoneName': 'America/New_York',
                    'regularMarketPrice': 100.0,
                    'regularMarketTime':
                        DateTime.utc(2026, 6, 5, 20, 0).millisecondsSinceEpoch ~/ 1000,
                  },
                  'timestamp': [
                    DateTime.utc(2026, 6, 5, 13, 30).millisecondsSinceEpoch ~/ 1000,
                  ],
                  'indicators': {
                    'quote': [
                      {
                        'close': [100.0],
                      },
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final usdEtf = Security(
        name: 'US ETF',
        currencyCode: 'USD',
        tickerSymbol: 'VOO',
        feed: 'YAHOO',
      );
      final eurAcc = Account(
        name: 'EUR Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2016, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.dividends,
            securityUuid: usdEtf.uuid,
            units: [
              // Foreign tax unit in CHF on an EUR account transaction
              TransactionUnit(
                type: TransactionUnitType.tax,
                currencyCode: 'CHF',
                amountRaw: PpScale.doubleToAmount(10.0),
              ),
            ],
          ),
        ],
      );
      final port = Portfolio(
        name: 'Main',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2016, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.buy,
            securityUuid: usdEtf.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [usdEtf],
        accounts: [eurAcc],
        portfolios: [port],
      );

      final svc = LiveQuoteService(
        httpClient: mockHttp,
        nowProvider: () => DateTime.utc(2026, 6, 7),
      );
      await svc.updateAllQuotes(client);
      svc.close();

      final usdFx = requestedFxUrls.where((u) => u.path.contains('USDEUR')).toList();
      final chfFx = requestedFxUrls.where((u) => u.path.contains('CHFEUR')).toList();
      expect(usdFx, isNotEmpty);
      expect(usdFx.first.queryParameters['range'], 'max');
      expect(chfFx, isNotEmpty);
      expect(chfFx.first.queryParameters['range'], 'max');
    });

    test('getExchangeRateInfo flags isFallback when date predates stored FX series', () {
      final sec = Security(
        name: 'USD ETF',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2016, 6, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2024, 6, 1), price: 200.0),
        ],
      );
      final port = Portfolio(
        name: 'CTO',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2016, 6, 1),
            currencyCode: 'USD',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [port],
        exchangeRates: {
          'USD/EUR': {
            DateTime(2021, 1, 4): 0.82,
            DateTime(2024, 6, 1): 0.92,
          },
        },
      );

      // 2016 predates 2021 -> must flag isFallback = true!
      final oldInfo = client.getExchangeRateInfo('USD', 'EUR', DateTime(2016, 6, 1));
      expect(oldInfo.isFallback, isTrue);
      expect(oldInfo.rate, closeTo(0.82, 1e-9));

      // 2024 is covered by stored series -> isFallback = false!
      final recentInfo = client.getExchangeRateInfo('USD', 'EUR', DateTime(2024, 6, 1));
      expect(recentInfo.isFallback, isFalse);
      expect(recentInfo.rate, closeTo(0.92, 1e-9));

      // StatementOfAssets surfaces usedStaticFxFallback for the 2016 USD buy
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2024, 6, 1),
      );
      expect(stmt.usedStaticFxFallback, isTrue);
      expect(stmt.fallbackFxCurrencies, contains('USD'));
    });
  });

  group('4.2 XIRR solver non-monotonic roots & IRR series final-point clamping', () {
    test('XIRR finds exact real root when dNpv(0) == 0 and both tails share sign', () {
      // Cash flows: (-100 on 2024-01-01, +220 on 2024-07-02, -110 on 2025-01-01)
      // Built as deposit 100 -> removal 220 -> deposit 110 -> endWealth 0 on 2025-01-01.
      // Exact roots: -41.06% and +104.96% (neither is 0.0%!).
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2024, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2024, 7, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(220.0),
            type: AccountTransactionType.removal,
          ),
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(110.0),
            type: AccountTransactionType.deposit,
          ),
          // Account ends at -10 cash? Add a +10 interest so endWealth == 0!
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10.0),
            type: AccountTransactionType.interest,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2024, 1, 1),
        endDate: DateTime(2025, 1, 1),
      );

      // Must NOT silently collapse to 0.0%!
      expect(perf.irr.abs(), greaterThan(0.3));
      // Verify exact NPV(irr) == 0 for the cash flows (-100, +220, -110)
      final t1 = DateTime.utc(2024, 7, 2).difference(DateTime.utc(2024, 1, 1)).inDays / 365.25;
      final t2 = DateTime.utc(2025, 1, 1).difference(DateTime.utc(2024, 1, 1)).inDays / 365.25;
      final npv = -100.0 + 220.0 / pow(1.0 + perf.irr, t1) - 110.0 / pow(1.0 + perf.irr, t2);
      expect(npv.abs(), lessThan(1e-5));
    });

    test('_populateIrrSeries clamps series.last.cumulativeIrr to [-1.0, 10.0]', () {
      // +50% in 2 days -> annualized IRR is astronomical (> 1e20), but chart series must stay clamped
      final sec = Security(
        name: 'Rocket',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 3), price: 150.0),
        ],
      );
      final port = Portfolio(
        name: 'CTO',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 3),
      );

      expect(perf.irr, greaterThan(10.0));
      for (final pt in perf.series) {
        expect(pt.cumulativeIrr, inInclusiveRange(-1.0, 10.0));
      }
      expect(perf.series.last.cumulativeIrr, closeTo(10.0, 1e-9));
    });
  });

  group('4.3 Yahoo historical quotes & FX DST transitions', () {
    test('Europe/London summer FX bar fetched in winter (gmtoffset=0) stays on exact local date', () {
      // 2024-07-15 00:00 BST == 2024-07-14 23:00 UTC
      final summerBarUtc = DateTime.utc(2024, 7, 14, 23, 0).millisecondsSinceEpoch ~/ 1000;
      // 2024-01-15 00:00 GMT == 2024-01-15 00:00 UTC
      final winterBarUtc = DateTime.utc(2024, 1, 15, 0, 0).millisecondsSinceEpoch ~/ 1000;

      // Fetched in winter (gmtoffset = 0)
      expect(
        LiveQuoteService.exchangeLocalDate(
          summerBarUtc,
          gmtOffsetSeconds: 0,
          exchangeTimezoneName: 'Europe/London',
        ),
        DateTime(2024, 7, 15),
      );
      // Fetched in summer (gmtoffset = 3600)
      expect(
        LiveQuoteService.exchangeLocalDate(
          winterBarUtc,
          gmtOffsetSeconds: 3600,
          exchangeTimezoneName: 'Europe/London',
        ),
        DateTime(2024, 1, 15),
      );
      // Australia/Sydney summer (Jan, AEDT +11) fetched during southern winter (gmtoffset = 36000)
      final sydneySummerUtc = DateTime.utc(2026, 1, 19, 13, 30).millisecondsSinceEpoch ~/ 1000;
      expect(
        LiveQuoteService.exchangeLocalDate(
          sydneySummerUtc,
          gmtOffsetSeconds: 36000,
          exchangeTimezoneName: 'Australia/Sydney',
        ),
        DateTime(2026, 1, 20),
      );
    });
  });

  group('4.4 CoinGecko historical daily closes populate sec.prices', () {
    test('CoinGecko fetches daily history enabling daily change, weekend detection & correlation', () async {
      final nowUtc = DateTime.utc(2026, 6, 15, 14, 0);
      final mockHttp = MockClient((req) async {
        if (req.url.path.contains('/simple/price')) {
          return http.Response(
            jsonEncode({
              'bitcoin': {'eur': 65000.0},
              'ethereum': {'eur': 3500.0},
            }),
            200,
          );
        }
        if (req.url.path.contains('/market_chart')) {
          final isBtc = req.url.path.contains('/bitcoin/');
          final base = isBtc ? 60000.0 : 3000.0;
          final points = <List<num>>[];
          // 15 daily closes including weekends + today's intraday point (should be skipped in prices)
          for (int i = 15; i >= 0; i--) {
            final d = DateTime.utc(2026, 6, 15 - i, 0, 0);
            points.add([d.millisecondsSinceEpoch, base + (15 - i) * (isBtc ? 300.0 : 30.0)]);
          }
          return http.Response(jsonEncode({'prices': points}), 200);
        }
        return http.Response('{}', 404);
      });

      final btc = Security(name: 'Bitcoin', onlineId: 'bitcoin', currencyCode: 'EUR', feed: 'COINGECKO');
      final eth = Security(name: 'Ethereum', onlineId: 'ethereum', currencyCode: 'EUR', feed: 'COINGECKO');
      final port = Portfolio(
        name: 'Crypto',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(60000.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: btc.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(3000.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: eth.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [btc, eth],
        portfolios: [port],
      );

      final svc = LiveQuoteService(httpClient: mockHttp, nowProvider: () => nowUtc);
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      expect(summary.errors, isEmpty);
      expect(btc.prices.length, 15); // 15 completed past days (today excluded from historical)
      expect(btc.latest!.value, closeTo(65000.0, 1e-6));

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: DateTime(2026, 6, 15));
      final btcPos = stmt.positions.firstWhere((p) => p.security.uuid == btc.uuid);
      // Yesterday's close was 60000 + 14*300 = 64200 -> daily change = +800 EUR!
      expect(btcPos.dailyChangeBase, closeTo(800.0, 1e-2));
      expect(btcPos.dailyChangeRatio, greaterThan(0.01));

      final corr = PortfolioAnalyticsEngine.computeCorrelationMatrix(
        client,
        statement: stmt,
        asOfDate: DateTime(2026, 6, 15),
      );
      expect(corr.securities.length, 2);
    });
  });

  group('4.5 Quote service crashes, stale intraday lock-in, YAHOO-ADJUSTEDCLOSE cliffs & latestFeed', () {
    test('handles empty quote array and null timestamps without throwing', () async {
      final mockHttp = MockClient((req) async {
        if (req.url.path.contains('=X')) {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'gmtoffset': 0, 'exchangeTimezoneName': 'Europe/London'},
                    'timestamp': [null, DateTime.utc(2026, 6, 5).millisecondsSinceEpoch ~/ 1000],
                    'indicators': {'quote': <dynamic>[]},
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
                  'meta': {'currency': 'USD', 'gmtoffset': -14400, 'exchangeTimezoneName': 'America/New_York'},
                  'timestamp': [null, DateTime.utc(2026, 6, 5, 13, 30).millisecondsSinceEpoch ~/ 1000],
                  'indicators': {
                    'quote': [
                      {'close': [null, 150.0]},
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final sec = Security(name: 'Apple', currencyCode: 'USD', tickerSymbol: 'AAPL', feed: 'YAHOO');
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final svc = LiveQuoteService(httpClient: mockHttp, nowProvider: () => DateTime.utc(2026, 6, 6));
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      expect(summary.errors, isEmpty);
      expect(sec.prices.single.value, closeTo(150.0, 1e-6));
    });

    test('overwrites same-day stale intraday latest with official close when regularMarketPrice missing', () async {
      final mockHttp = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'meta': {'currency': 'EUR', 'gmtoffset': 7200, 'exchangeTimezoneName': 'Europe/Berlin'},
                  'timestamp': [DateTime.utc(2026, 6, 5, 15, 30).millisecondsSinceEpoch ~/ 1000],
                  'indicators': {
                    'quote': [
                      {'close': [105.5]},
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final sec = Security(
        name: 'SAP',
        currencyCode: 'EUR',
        tickerSymbol: 'SAP.DE',
        feed: 'YAHOO',
        latest: LatestSecurityPrice(
          date: DateTime(2026, 6, 5),
          valueRaw: PpScale.doubleToPrice(101.0), // stale morning intraday quote
        ),
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final svc = LiveQuoteService(httpClient: mockHttp, nowProvider: () => DateTime.utc(2026, 6, 5, 20, 0));
      await svc.updateAllQuotes(client);
      svc.close();

      expect(sec.latest!.value, closeTo(105.5, 1e-6));
    });

    test('YAHOO-ADJUSTEDCLOSE detects <15% dividend adjustment and refetches max to prevent 30-day cliff', () async {
      final requestedRanges = <String>[];
      final mockHttp = MockClient((req) async {
        final range = req.url.queryParameters['range'] ?? '';
        requestedRanges.add(range);
        if (range == 'max') {
          return http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': {'currency': 'EUR', 'gmtoffset': 7200, 'exchangeTimezoneName': 'Europe/Berlin'},
                    'timestamp': [
                      for (int d = 0; d < 400; d++)
                        DateTime.utc(2025, 5, 1 + d, 12, 0).millisecondsSinceEpoch ~/ 1000,
                    ],
                    'indicators': {
                      'adjclose': [
                        {
                          'adjclose': [for (int d = 0; d < 400; d++) 98.0],
                        },
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        // '1mo' returns 2% dividend-adjusted prices (98.0 vs old stored 100.0)
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'meta': {'currency': 'EUR', 'gmtoffset': 7200, 'exchangeTimezoneName': 'Europe/Berlin'},
                  'timestamp': [
                    for (int d = 0; d < 20; d++)
                      DateTime.utc(2026, 5, 17 + d, 12, 0).millisecondsSinceEpoch ~/ 1000,
                  ],
                  'indicators': {
                    'adjclose': [
                      {
                        'adjclose': [for (int d = 0; d < 20; d++) 98.0],
                      },
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final sec = Security(
        name: 'Div ETF',
        currencyCode: 'EUR',
        tickerSymbol: 'DIV.DE',
        feed: 'YAHOO-ADJUSTEDCLOSE',
        prices: [
          for (int d = 0; d < 395; d++)
            SecurityPrice.fromDouble(date: DateTime(2025, 5, 1 + d), price: 100.0),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final svc = LiveQuoteService(httpClient: mockHttp, nowProvider: () => DateTime.utc(2026, 6, 6));
      await svc.updateAllQuotes(client);
      svc.close();

      expect(requestedRanges, contains('1mo'));
      expect(requestedRanges, contains('max'));
      // Old 2025 price must be adjusted to 98.0 (zero cliff!)
      expect(sec.getPriceOn(DateTime(2025, 6, 1)), closeTo(98.0, 1e-6));
    });

    test('feed=MANUAL with latestFeed=YAHOO updates latest without touching historical prices', () async {
      final mockHttp = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'meta': {
                    'currency': 'EUR',
                    'gmtoffset': 7200,
                    'exchangeTimezoneName': 'Europe/Berlin',
                    'regularMarketPrice': 112.5,
                    'regularMarketTime':
                        DateTime.utc(2026, 6, 5, 15, 0).millisecondsSinceEpoch ~/ 1000,
                  },
                  'timestamp': [DateTime.utc(2026, 6, 5, 15, 0).millisecondsSinceEpoch ~/ 1000],
                  'indicators': {
                    'quote': [
                      {'close': [112.0]},
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final sec = Security(
        name: 'Manual Hist + Live Yahoo',
        currencyCode: 'EUR',
        tickerSymbol: 'MAN.DE',
        feed: 'MANUAL',
        latestFeed: 'YAHOO',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 5, 1), price: 100.0)],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final svc = LiveQuoteService(httpClient: mockHttp, nowProvider: () => DateTime.utc(2026, 6, 5, 16, 0));
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      expect(summary.updatedSecurities, 1);
      expect(sec.prices, hasLength(1)); // Historical prices untouched!
      expect(sec.latest!.value, closeTo(112.5, 1e-6));
    });
  });

  group('4.6 StatementOfAssets, PerformanceReport & RiskMetrics consistency + UTC/local balanceOn', () {
    test('Fee/tax per-unit currency, interestCharge units, and standalone security charges agree across engines', () {
      final sec = Security(
        name: 'ADR Stock',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 110.0)],
      );
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(2000.0),
            type: AccountTransactionType.deposit,
          ),
          // interestCharge with a USD fee unit (10 USD -> 9 EUR at 0.90)
          AccountTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(20.0),
            type: AccountTransactionType.interestCharge,
            units: [
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'USD',
                amountRaw: PpScale.doubleToAmount(10.0),
              ),
            ],
          ),
          // Standalone Vorabpauschale tax linked to security (15 EUR) + ADR fee (5 EUR)
          AccountTransaction(
            date: DateTime(2026, 4, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(15.0),
            type: AccountTransactionType.taxes,
            securityUuid: sec.uuid,
          ),
          AccountTransaction(
            date: DateTime(2026, 4, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(5.0),
            type: AccountTransactionType.fees,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final port = Portfolio(
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 1, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1009.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.buy,
            securityUuid: sec.uuid,
            units: [
              // Buy fee specified in USD (10 USD = 9 EUR)
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'USD',
                amountRaw: PpScale.doubleToAmount(10.0),
                forexCurrencyCode: 'EUR',
                forexAmountRaw: PpScale.doubleToAmount(9.0),
              ),
            ],
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
        exchangeRates: {
          'USD/EUR': {DateTime(2026, 1, 1): 0.90},
        },
      );

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: DateTime(2026, 6, 1));
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 6, 1),
      );
      final feesAndTaxes = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(client);

      // Total fees = 9 (buy USD fee) + 9 (interestCharge USD fee) + 5 (ADR fee) = 23 EUR
      expect(stmt.totalFeesBase, closeTo(23.0, 1e-2));
      expect(perf.feesInPeriod, closeTo(23.0, 1e-2));
      expect(feesAndTaxes.totalFees, closeTo(23.0, 1e-2));
      expect(stmt.totalTaxesBase, closeTo(15.0, 1e-2));
      expect(perf.taxesInPeriod, closeTo(15.0, 1e-2));
      expect(feesAndTaxes.totalTaxes, closeTo(15.0, 1e-2));

      // SecurityPosition.totalGainBase = (1100 - 1009) - (15 + 5) = 91 - 20 = 71 EUR
      final pos = stmt.positions.single;
      expect(pos.totalGainBase, closeTo(71.0, 1e-2));
    });

    test('StatementOfAssets matches PerformanceReport.endWealth for in-transit cash and unquoted securities', () {
      final unquoted = Security(name: 'Private Fund', currencyCode: 'EUR');
      final accA = Account(name: 'Bank A', currencyCode: 'EUR');
      final accB = Account(name: 'Bank B', currencyCode: 'EUR');
      final outTx = AccountTransaction(
        date: DateTime(2026, 6, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(400.0),
        type: AccountTransactionType.transferOut,
      );
      final inTx = AccountTransaction(
        date: DateTime(2026, 6, 12),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(400.0),
        type: AccountTransactionType.transferIn,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: accA.uuid,
        accountFromTxUuid: outTx.uuid,
        accountToUuid: accB.uuid,
        accountToTxUuid: inTx.uuid,
      );
      outTx.crossEntry = cross;
      inTx.crossEntry = cross;
      accA.transactions.addAll([
        AccountTransaction(
          date: DateTime(2026, 6, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1510.0),
          type: AccountTransactionType.deposit,
        ),
        outTx,
      ]);
      accB.transactions.add(inTx);

      final port = Portfolio(
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1010.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: unquoted.uuid,
            units: [
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(10.0),
              ),
            ],
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [unquoted],
        accounts: [accA, accB],
        portfolios: [port],
      );

      // Mid-transit date 2026-06-11: cash = 1510 (1110 in A + 400 in transit), unquoted = 1000 (excl 10 fee)
      final asOf = DateTime(2026, 6, 11);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: asOf);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 6, 1),
        endDate: asOf,
      );

      expect(stmt.totalCashBase, closeTo(1510.0, 1e-2));
      expect(stmt.totalSecuritiesBase, closeTo(1000.0, 1e-2));
      expect(stmt.totalWealthBase, closeTo(perf.endWealth, 1e-2));
    });

    test('Account.balanceOn and StatementOfAssets compare calendar days safely for UTC and .500ms timestamps', () {
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 6, 14, 23, 59, 59, 500), // .500ms on June 14
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime.utc(2026, 6, 15, 0, 0, 0), // UTC midnight on June 15
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            type: AccountTransactionType.deposit,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);

      expect(acc.balanceOn(DateTime(2026, 6, 14)), closeTo(100.0, 1e-6));
      expect(acc.balanceOn(DateTime(2026, 6, 15)), closeTo(600.0, 1e-6));
      final stmt14 = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: DateTime(2026, 6, 14));
      expect(stmt14.totalCashBase, closeTo(100.0, 1e-6));
    });
  });

  group('4.7 FIRE inflation/tax/negative savings & dividend ex-date scaling & phantom margin', () {
    test('computeFireProjection accounts for inflation, withdrawal taxes & clamps negative drawdowns at 0', () {
      final nominal = PortfolioAnalyticsEngine.computeFireProjection(
        currentWealth: 100000,
        monthlyContribution: 0,
        expectedAnnualReturn: 0.07,
        horizonYears: 30,
        targetMonthlyPassiveIncome: 2000,
      );
      final realTaxed = PortfolioAnalyticsEngine.computeFireProjection(
        currentWealth: 100000,
        monthlyContribution: 0,
        expectedAnnualReturn: 0.07,
        horizonYears: 30,
        targetMonthlyPassiveIncome: 2000,
        annualInflationRate: 0.025,
        withdrawalTaxRate: 0.20,
      );

      expect(nominal.fireYearMedian, isNotNull); // Uninflated falsely reaches FIRE
      expect(realTaxed.fireYearMedian, isNull); // Real + 20% tax properly shows shortfall
      expect(realTaxed.fireTargetCapital, closeTo(600000 / 0.80, 1.0));
      expect(realTaxed.points.last.medianWealth, lessThan(nominal.points.last.medianWealth * 0.5));

      // Negative monthly contribution must clamp at 0 instead of compounding negative wealth
      final drawdown = PortfolioAnalyticsEngine.computeFireProjection(
        currentWealth: 10000,
        monthlyContribution: -2000,
        expectedAnnualReturn: 0.07,
        horizonYears: 5,
        targetMonthlyPassiveIncome: 1000,
      );
      for (final pt in drawdown.points) {
        expect(pt.pessimisticWealth, greaterThanOrEqualTo(0.0));
        expect(pt.medianWealth, greaterThanOrEqualTo(0.0));
        expect(pt.optimisticWealth, greaterThanOrEqualTo(0.0));
        expect(pt.investedCapital, greaterThanOrEqualTo(0.0));
      }
    });

    test('Ex-date sale + pay-date dividend + smaller rebuy does not cause 10x YoC blow-up', () {
      final sec = Security(
        name: 'DivCo',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 7, 1), price: 100.0)],
      );
      final port = Portfolio(
        name: 'Depot',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            sharesRaw: PpScale.doubleToShares(100.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
          // Sell all 100 shares between ex-date and pay-date
          PortfolioTransaction(
            date: DateTime(2026, 6, 5),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            sharesRaw: PpScale.doubleToShares(100.0),
            type: PortfolioTransactionType.deliveryOutbound,
            securityUuid: sec.uuid,
          ),
          // Rebuy 10 shares after pay-date
          PortfolioTransaction(
            date: DateTime(2026, 6, 20),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          // €400 dividend paid on June 10 (tx.shares == 0, sharesOnDate == 0)
          AccountTransaction(
            date: DateTime(2026, 6, 10),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(400.0),
            type: AccountTransactionType.dividends,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );

      final asOf = DateTime(2026, 7, 1);
      final div = PortfolioAnalyticsEngine.computeDividends(client, asOfDate: asOf);
      final forecast = PortfolioAnalyticsEngine.computeDividendForecast(client, asOfDate: asOf);

      // Must scale 400 * (10 / 100) = 40 EUR -> 4.0% YoC (NOT 400 EUR / 40% YoC!)
      expect(forecast.totalNext12Months, closeTo(40.0, 1e-2));
      expect(forecast.yieldOnCostBySecurityUuid[sec.uuid], closeTo(0.04, 1e-4));
      expect(div.yieldOnCost, closeTo(0.04, 1e-4));
    });

    test('Historical margin interestCharge is NOT projected on debt-free positive cash account, IS projected on negative margin account', () {
      final paidOffAcc = Account(
        name: 'Paid Off',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 2, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(50.0),
            type: AccountTransactionType.interestCharge,
          ),
          AccountTransaction(
            date: DateTime(2026, 5, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(5000.0),
            type: AccountTransactionType.deposit,
          ),
        ],
      );
      final stillMarginAcc = Account(
        name: 'Margin',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            type: AccountTransactionType.removal,
          ),
          AccountTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(40.0),
            type: AccountTransactionType.interestCharge,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [paidOffAcc, stillMarginAcc]);
      final forecast = PortfolioAnalyticsEngine.computeDividendForecast(
        client,
        asOfDate: DateTime(2026, 6, 15),
      );
      // Only stillMarginAcc's -40 is projected; paidOffAcc's -50 is dropped!
      expect(forecast.totalNext12Months, closeTo(-40.0, 1e-2));
    });
  });

  group('4.8 Atomic rollback without in-place mutation & PriceAlertsNotifier vault rollback', () {
    test('copyWithMetadata, addClassification, and PriceAlertsNotifier roll back cleanly on failure', () async {
      final sec = Security(
        name: 'Original Name',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0)],
      );
      sec.applyCachedLatestPrice(DateTime(2026, 6, 1), 105.0);
      final tax = Taxonomy(
        name: 'Asset Classes',
        root: Classification(name: 'Root', weight: 10000),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        taxonomies: [tax],
      );
      final failingCrud = PortfolioCrudService.inMemory(client, failPersist: true);

      // 1. Editing Security via ID resolves live entity, preserves cache provenance & rolls back cleanly
      final editedSec = sec.copyWithMetadata(name: 'Edited Name');
      expect(editedSec.hasCachedQuotes, isTrue);
      await expectLater(
        failingCrud.saveSecurity(uuid: sec.uuid, name: 'Edited Name'),
        throwsStateError,
      );
      expect(client.securities.single.name, 'Original Name');

      // 2. addClassification rolls back tax.root.children on save failure
      await expectLater(
        failingCrud.addClassification(
          taxonomyId: tax.id,
          parentClassificationId: tax.root.id,
          name: 'Equities',
          weight: 6000,
        ),
        throwsStateError,
      );
      expect(tax.root.children, isEmpty);

      // 3. PriceAlertsNotifier does not mutate state when Keystore save fails
      final vault = _FailingVault(failSave: true);
      final notifier = PriceAlertsNotifier(
        vault: vault,
        preferences: _InMemoryPrefs(),
        platform: _NoOpPlatformBridge(),
      );
      final rule = PriceAlertRule(securityUuid: sec.uuid, targetPrice: 120.0, triggerAbove: true);
      await expectLater(notifier.addRule(rule), throwsStateError);
      expect(notifier.state, isEmpty);

      // Once vault works, add succeeds, then failing remove preserves existing rule!
      vault.failSave = false;
      await notifier.addRule(rule);
      expect(notifier.state, hasLength(1));
      vault.failSave = true;
      await expectLater(notifier.removeRule(rule.id), throwsStateError);
      expect(notifier.state, hasLength(1));
      notifier.dispose();
    });
  });

  group('4.9 PDF currency & dividend shares + CRUD integrity (paired tx, plans, currency lock, taxonomy cap)', () {
    testWidgets('TransactionEditorScreen selects matching USD account for USD PDF and preserves dividend shares',
        (tester) async {
      final eurAcc = Account(uuid: 'acc-eur', name: 'EUR Cash', currencyCode: 'EUR');
      final usdAcc = Account(uuid: 'acc-usd', name: 'USD Cash', currencyCode: 'USD');
      final port = Portfolio(uuid: 'port-1', name: 'Depot', referenceAccountUuid: usdAcc.uuid);
      final sec = Security(uuid: 'sec-aapl', name: 'Apple', currencyCode: 'USD', isin: 'US0378331005');
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [eurAcc, usdAcc],
        portfolios: [port],
      );
      final pdfDiv = ParsedBrokerTransaction(
        brokerName: 'IBKR',
        mode: ParsedBrokerMode.dividend,
        date: DateTime(2026, 6, 10),
        isin: sec.isin,
        shares: 25.0,
        unitPrice: 1.0,
        totalAmount: 25.0,
        fees: 0.0,
        taxes: 3.75,
        currencyCode: 'USD',
        rawExcerpt: 'Dividend 25 shares',
      );
      SharedPreferences.setMockInitialValues({});
      late Directory tempDir;
      late PortfolioStorageRepository repo;
      late PortfolioController ctrl;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('pp_pdf_currency_');
        repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
        await repo.importBytes(displayName: 'PDF Currency Test', bytes: bytes);
        ctrl = PortfolioController(storage: repo, autoInit: false);
        await ctrl.initialize();
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            useIsolateAnalyticsProvider.overrideWithValue(false),
            storageRepositoryProvider.overrideWithValue(repo),
            portfolioProvider.overrideWith((_) => ctrl),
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
              preselectedSecurityUuid: sec.uuid,
              prefilledFromPdf: pdfDiv,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll to save button and tap
      final saveBtn = find.byType(FilledButton);
      await tester.dragUntilVisible(saveBtn, find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      final beforeRev = ctrl.currentState.revision;
      await tester.tap(saveBtn);
      for (int i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (ctrl.currentState.revision > beforeRev) break;
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      }

      // Saved into USD account (NOT first EUR account!), with 25 dividend shares preserved!
      final liveClient = ctrl.currentState.client!;
      final liveEur = liveClient.findAccountByUuid('acc-eur')!;
      final liveUsd = liveClient.findAccountByUuid('acc-usd')!;
      expect(liveEur.transactions, isEmpty);
      expect(liveUsd.transactions, hasLength(1));
      expect(liveUsd.transactions.single.currencyCode, 'USD');
      expect(liveUsd.transactions.single.amount, closeTo(25.0, 1e-6));
      expect(liveUsd.transactions.single.shares, closeTo(25.0, 1e-6));
    });

    test('Editing BUY/SELL preserves paired AccountTransaction UUID/preserved*, and editing FX transfer preserves credited amount', () async {
      final sec = Security(name: 'ETF', currencyCode: 'EUR');
      final eurAcc = Account(name: 'EUR Bank', currencyCode: 'EUR');
      final usdAcc = Account(name: 'USD Bank', currencyCode: 'USD');
      final port = Portfolio(name: 'Depot');
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [eurAcc, usdAcc],
        portfolios: [port],
        exchangeRates: {
          'EUR/USD': {DateTime(2026, 6, 1): 1.10},
        },
      );
      final crud = PortfolioCrudService.inMemory(client);

      // 1. Create BUY with paired AccountTransaction carrying custom desktop metadata
      await crud.addBuyOrSell(
        portfolioUuid: port.uuid,
        accountUuid: eurAcc.uuid,
        securityUuid: sec.uuid,
        date: DateTime(2026, 6, 1),
        type: PortfolioTransactionType.buy,
        shares: 10.0,
        totalAmount: 1000.0,
        currencyCode: 'EUR',
      );
      final origPTx = port.transactions.single;
      final origATx = eurAcc.transactions.single;
      origATx.preservedChildrenXml.add('<customDesktopTag>keep</customDesktopTag>');
      origATx.preservedProtobufFields.add(Uint8List.fromList([1, 2, 3]));

      // Edit note on BUY -> paired AccountTransaction UUID & preserved metadata MUST survive
      await crud.addBuyOrSell(
        portfolioUuid: port.uuid,
        accountUuid: eurAcc.uuid,
        securityUuid: sec.uuid,
        date: DateTime(2026, 6, 1),
        type: PortfolioTransactionType.buy,
        shares: 10.0,
        totalAmount: 1000.0,
        currencyCode: 'EUR',
        note: 'Updated note',
        existingTxUuid: origPTx.uuid,
        originalPortfolioUuid: port.uuid,
        originalAccountUuid: eurAcc.uuid,
      );
      expect(eurAcc.transactions.single.uuid, origATx.uuid);
      expect(eurAcc.transactions.single.preservedChildrenXml, contains('<customDesktopTag>keep</customDesktopTag>'));
      expect(eurAcc.transactions.single.preservedProtobufFields, hasLength(1));

      // 2. Cross-currency bank transfer with real credited amount 1082.50 USD (NOT 1100.00 market rate)
      await crud.addAccountTransaction(
        accountUuid: eurAcc.uuid,
        date: DateTime(2026, 6, 2),
        type: AccountTransactionType.transferOut,
        amount: 1000.0,
        transferTargetAccountUuid: usdAcc.uuid,
        transferTargetAmount: 1082.50,
        note: 'Wire 1',
      );
      final origOut = eurAcc.transactions.last;
      final origIn = usdAcc.transactions.single;
      expect(origIn.amount, closeTo(1082.50, 1e-2));

      // Edit only the note -> real credited 1082.50 USD and inTx UUID MUST be preserved!
      await crud.addAccountTransaction(
        accountUuid: eurAcc.uuid,
        date: DateTime(2026, 6, 2),
        type: AccountTransactionType.transferOut,
        amount: 1000.0,
        transferTargetAccountUuid: usdAcc.uuid,
        note: 'Wire 1 edited',
        existingTxUuid: origOut.uuid,
        originalAccountUuid: eurAcc.uuid,
      );
      expect(usdAcc.transactions.single.uuid, origIn.uuid);
      expect(usdAcc.transactions.single.amount, closeTo(1082.50, 1e-2));
    });

    test('Deleting tx prunes plan.transactionUuids; executeInvestmentPlanNow rejects 0-price & cash plans; saveAccount locks currency; toggleVehicleAssignment caps at 100%', () async {
      final secPriced = Security(
        name: 'Priced',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 50.0)],
      );
      final secZero = Security(name: 'ZeroPrice', currencyCode: 'EUR');
      final acc = Account(name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(name: 'Depot');
      final plan = InvestmentPlan(
        name: 'Monthly DCA',
        securityUuid: secPriced.uuid,
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        startDate: DateTime(2026, 1, 1),
        amountRaw: PpScale.doubleToAmount(200.0),
      );
      final zeroPlan = InvestmentPlan(
        name: 'Zero Price DCA',
        securityUuid: secZero.uuid,
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        startDate: DateTime(2026, 1, 1),
        amountRaw: PpScale.doubleToAmount(200.0),
      );
      final cashPlan = InvestmentPlan(
        name: 'Cash Deposit Plan',
        accountUuid: acc.uuid,
        startDate: DateTime(2026, 1, 1),
        amountRaw: PpScale.doubleToAmount(100.0),
      );
      final catA = Classification(name: 'US', weight: 5000);
      final catB = Classification(name: 'EU', weight: 5000);
      final tax = Taxonomy(
        name: 'Regions',
        root: Classification(name: 'Root', weight: 10000, children: [catA, catB]),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secPriced, secZero],
        accounts: [acc],
        portfolios: [port],
        plans: [plan, zeroPlan, cashPlan],
        taxonomies: [tax],
      );
      final crud = PortfolioCrudService.inMemory(client);

      // 1. Execute valid plan -> delete tx -> plan.transactionUuids MUST be pruned!
      await crud.executeInvestmentPlanNow(plan.internalId);
      expect(plan.transactionUuids, hasLength(1));
      final bookedTx = port.transactions.single;
      await crud.deletePortfolioTransaction(port.uuid, bookedTx.uuid);
      expect(plan.transactionUuids, isEmpty);

      // 2. Zero-price plan and cash-only plan MUST throw (never silent no-op or 0-share BUY)
      await expectLater(crud.executeInvestmentPlanNow(zeroPlan.internalId), throwsStateError);
      expect(port.transactions, isEmpty);
      await expectLater(crud.executeInvestmentPlanNow(cashPlan.internalId), throwsStateError);

      // 3. Account with existing transaction refuses currency change
      await crud.addAccountTransaction(
        accountUuid: acc.uuid,
        date: DateTime(2026, 6, 1),
        type: AccountTransactionType.deposit,
        amount: 500.0,
      );
      await expectLater(
        crud.saveAccount(
          uuid: acc.uuid,
          name: acc.name,
          currencyCode: 'USD',
        ),
        throwsStateError,
      );

      // 4. toggleVehicleAssignment caps sibling classifications in same taxonomy at 100%
      await crud.toggleVehicleAssignment(
        catA.id,
        InvestmentVehicleType.security,
        secPriced.uuid,
        taxonomyId: tax.id,
      );
      expect(catA.assignments.single.weight, PpScale.weightFactor);
      // Assigning to sibling catB moves it instead of creating 200% double-count!
      await crud.toggleVehicleAssignment(
        catB.id,
        InvestmentVehicleType.security,
        secPriced.uuid,
        taxonomyId: tax.id,
      );
      final totalWeight = catA.assignments.fold(0, (s, a) => s + a.weight) +
          catB.assignments.fold(0, (s, a) => s + a.weight);
      expect(totalWeight, PpScale.weightFactor);
      expect(catA.assignments, isEmpty);
      expect(catB.assignments.single.weight, PpScale.weightFactor);

      // Partial split: 60% in catB -> toggling catA gives 40% remainder (total == 100%)
      catB.assignments.single.weight = 6000;
      await crud.toggleVehicleAssignment(
        catA.id,
        InvestmentVehicleType.security,
        secPriced.uuid,
        taxonomyId: tax.id,
      );
      expect(catA.assignments.single.weight, 4000);
      expect(catB.assignments.single.weight, 6000);
    });
  });

  group('4.10 Security duplicate-date price corruption & unguarded upsertPrice', () {
    test('XML & Protobuf decoders deduplicate same-day prices; upsertPrice validates, deduplicates & preserves OHLCV', () {
      const xmlWithDupPrices = '''<?xml version="1.0" encoding="utf-8"?>
<client>
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security>
      <uuid>sec-dup-1</uuid>
      <name>Dup Sec</name>
      <currencyCode>EUR</currencyCode>
      <prices>
        <price t="2026-06-01" v="10000000000"/>
        <price t="2026-06-01" v="10500000000"/>
      </prices>
      <latest t="2026-06-01" v="10500000000">
        <high>10800000000</high>
        <low>9900000000</low>
        <volume>42000</volume>
        <customLatestTag>keep-me</customLatestTag>
      </latest>
    </security>
  </securities>
  <accounts/>
  <portfolios/>
</client>''';

      final decodedXml = PortfolioXmlCodec.decodeXml(xmlWithDupPrices);
      final sec = decodedXml.securities.single;
      expect(sec.prices, hasLength(1));
      expect(sec.prices.single.value, closeTo(105.0, 1e-6));

      // Protobuf round-trip preserves deduplicated prices too
      final protoBytes = PortfolioProtobufCodec.encode(decodedXml);
      final decodedProto = PortfolioProtobufCodec.decode(protoBytes);
      expect(decodedProto.securities.single.prices, hasLength(1));

      // Guard against <= 0, NaN, Infinity
      expect(() => sec.upsertPrice(DateTime(2026, 6, 1), 0.0), throwsArgumentError);
      expect(() => sec.upsertPrice(DateTime(2026, 6, 1), -5.0), throwsArgumentError);
      expect(() => sec.upsertPrice(DateTime(2026, 6, 1), double.nan), throwsArgumentError);
      expect(() => sec.upsertPrice(DateTime(2026, 6, 1), double.infinity), throwsArgumentError);

      // Effective and persisted price views are unmodifiable so external callers
      // can never inject duplicate dates or corrupt sidecar provenance.
      expect(
        () => sec.prices.add(SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 99.0)),
        throwsUnsupportedError,
      );
      expect(
        () => sec.persistedPrices
            .add(SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 99.0)),
        throwsUnsupportedError,
      );
      final origLatestPreserved = sec.latest!.preservedChildrenXml;
      sec.upsertPrice(DateTime(2026, 6, 1), 107.0);
      expect(sec.prices, hasLength(1));
      expect(sec.getPriceOnOrNull(DateTime(2026, 6, 1)), closeTo(107.0, 1e-6));
      // Same-day update preserves highRaw, lowRaw, volume AND clones preserved lists!
      expect(sec.latest!.highRaw, PpScale.doubleToPrice(108.0));
      expect(sec.latest!.lowRaw, PpScale.doubleToPrice(99.0));
      expect(sec.latest!.volume, 42000);
      expect(identical(sec.latest!.preservedChildrenXml, origLatestPreserved), isFalse);
      expect(sec.latest!.preservedChildrenXml, origLatestPreserved);
    });
  });
}
