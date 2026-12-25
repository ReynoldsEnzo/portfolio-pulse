import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';

http.Response _yahooChartResponse({
  required double close,
  String? currency,
  int? epochSec,
}) {
  final ts = epochSec ?? (DateTime.utc(2026, 6, 5, 14, 0).millisecondsSinceEpoch ~/ 1000);
  return http.Response(
    jsonEncode({
      'chart': {
        'result': [
          {
            'meta': {
              'currency': ?currency,
              'gmtoffset': 0,
              'regularMarketPrice': close,
              'regularMarketTime': ts,
            },
            'timestamp': [ts],
            'indicators': {
              'quote': [
                {
                  'close': [close],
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

void main() {
  group('1. Minor-Unit Currencies & Cross-Pair FX Triangulation', () {
    test('GBp / GBX / ZAc / ILA / USc convert accurately without 100x or 85x explosion', () {
      final date = DateTime(2026, 6, 5);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          'GBP/EUR': {date: 1.18},
          'ZAR/EUR': {date: 0.05},
          'ILS/EUR': {date: 0.25},
          'USD/EUR': {date: 0.92},
        },
      );

      // GBp -> EUR: 7250 pence = £72.50 = €85.55 (NOT €8,555!)
      final gbpInfo = client.getExchangeRateInfo('GBp', 'EUR', date);
      expect(gbpInfo.isFallback, isFalse);
      expect(gbpInfo.rate, closeTo(0.0118, 1e-9));
      expect(client.convertCurrency(7250.0, 'GBp', 'EUR', date), closeTo(85.55, 1e-6));

      // GBX -> EUR: identical to GBp
      final gbxInfo = client.getExchangeRateInfo('GBX', 'EUR', date);
      expect(gbxInfo.isFallback, isFalse);
      expect(gbxInfo.rate, closeTo(0.0118, 1e-9));
      expect(client.convertCurrency(7250.0, 'GBX', 'EUR', date), closeTo(85.55, 1e-6));

      // GBp -> GBP: MUST divide by 100 (NOT short-circuit via toUpperCase()!)
      final gbpToMajor = client.getExchangeRateInfo('GBp', 'GBP', date);
      expect(gbpToMajor.isFallback, isFalse);
      expect(gbpToMajor.rate, closeTo(0.01, 1e-12));
      expect(client.convertCurrency(7250.0, 'GBp', 'GBP', date), closeTo(72.50, 1e-6));
      expect(client.convertCurrency(72.50, 'GBP', 'GBp', date), closeTo(7250.0, 1e-6));

      // ZAc, ILA, USc -> EUR
      expect(client.convertCurrency(10000.0, 'ZAc', 'EUR', date), closeTo(5.0, 1e-6));
      expect(client.convertCurrency(400.0, 'ILA', 'EUR', date), closeTo(1.0, 1e-6));
      expect(client.convertCurrency(1000.0, 'USc', 'EUR', date), closeTo(9.2, 1e-6));

      // Statement of Assets & Currency Exposure for a GBp LSE security
      final sec = Security(
        name: 'Vodafone LSE',
        currencyCode: 'GBp',
        prices: [SecurityPrice.fromDouble(date: date, price: 7250.0)],
      );
      final port = Portfolio(
        name: 'LSE Depot',
        transactions: [
          PortfolioTransaction(
            date: date,
            currencyCode: 'GBp',
            amountRaw: PpScale.doubleToAmount(72500.0), // 10 shares @ 7250 GBp = £725
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      client.securities.add(sec);
      client.portfolios.add(port);

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: date);
      expect(stmt.totalSecuritiesBase, closeTo(855.50, 1e-2));
      expect(stmt.totalCostBasisBase, closeTo(855.50, 1e-2));
      expect(stmt.fallbackFxCurrencies, isEmpty);

      final exposure = PortfolioAnalyticsEngine.computeCurrencyExposure(client, statement: stmt);
      expect(exposure['GBP'], closeTo(855.50, 1e-2));
      expect(exposure.containsKey('GBX'), isFalse);

      // Base currency GBP with GBp security must also divide by 100 in StatementEngine
      final gbpClient = PortfolioClient(
        baseCurrency: 'GBP',
        securities: [sec],
        portfolios: [port],
      );
      final gbpStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(gbpClient, asOfDate: date);
      expect(gbpStmt.totalSecuritiesBase, closeTo(725.0, 1e-2));
      expect(gbpStmt.totalCostBasisBase, closeTo(725.0, 1e-2));
    });

    test('LiveQuoteService maps GBp/GBX/ZAc/ILA/USc to major FX pairs and falls back to inverse/USD triangulation', () async {
      final requestedSymbols = <String>[];
      final mockHttp = MockClient((req) async {
        final seg = Uri.decodeComponent(req.url.pathSegments.last);
        requestedSymbols.add(seg);

        if (seg == 'VOD.L') return _yahooChartResponse(close: 7250.0, currency: 'GBp');
        if (seg == 'AZN.L') return _yahooChartResponse(close: 12000.0, currency: 'GBp');
        if (seg == 'GBPEUR=X') return _yahooChartResponse(close: 1.18);

        // KRWEUR=X returns 404 -> must fall back to inverse EURKRW=X
        if (seg == 'KRWEUR=X') return http.Response('Not Found', 404);
        if (seg == 'EURKRW=X') return _yahooChartResponse(close: 1500.0);

        // PLNNZD=X and NZDPLN=X return 404 -> must triangulate via USD legs
        if (seg == 'PLNEUR=X' || seg == 'EURPLN=X') return http.Response('Not Found', 404);
        if (seg == 'PLNUSD=X') return http.Response('Not Found', 404);
        if (seg == 'USDPLN=X') return _yahooChartResponse(close: 4.0);
        if (seg == 'USDEUR=X') return _yahooChartResponse(close: 0.92);

        return http.Response('Not Found', 404);
      });

      final vodGbp = Security(name: 'Vodafone', currencyCode: 'GBp', tickerSymbol: 'VOD.L');
      final aznGbx = Security(name: 'AstraZeneca', currencyCode: 'GBX', tickerSymbol: 'AZN.L');
      final samsung = Security(name: 'Samsung', currencyCode: 'KRW', feed: 'MANUAL');
      final cdProjekt = Security(name: 'CD Projekt', currencyCode: 'PLN', feed: 'MANUAL');

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [vodGbp, aznGbx, samsung, cdProjekt],
      );

      final svc = LiveQuoteService(httpClient: mockHttp);
      final summary = await svc.updateAllQuotes(client);
      svc.close();

      expect(summary.errors, isEmpty);
      expect(requestedSymbols.contains('GBXEUR=X'), isFalse);
      expect(requestedSymbols.contains('GBpEUR=X'), isFalse);
      expect(requestedSymbols.contains('GBPEUR=X'), isTrue);

      final d = DateTime(2026, 6, 5);
      // GBX valued via fetched GBP/EUR divided by 100
      final gbxRate = client.getExchangeRateInfo('GBX', 'EUR', d);
      expect(gbxRate.isFallback, isFalse);
      expect(gbxRate.rate, closeTo(0.0118, 1e-9));

      // KRW valued via inverse EUR/KRW (1 / 1500)
      final krwRate = client.getExchangeRateInfo('KRW', 'EUR', d);
      expect(krwRate.isFallback, isFalse);
      expect(krwRate.rate, closeTo(1.0 / 1500.0, 1e-9));

      // PLN valued via USD triangulation: (1 / 4.0) * 0.92 = 0.23
      final plnRate = client.getExchangeRateInfo('PLN', 'EUR', d);
      expect(plnRate.isFallback, isFalse);
      expect(plnRate.rate, closeTo(0.23, 1e-9));
    });

    test('Cross-pair triangulation resolves 2-hop and 3-hop paths and offline fallbacks cover EM currencies', () {
      final d = DateTime(2026, 6, 5);
      final client = PortfolioClient(
        baseCurrency: 'USD',
        exchangeRates: {
          // ECB-style EUR-based pairs
          'EUR/USD': {d: 1.10},
          'EUR/HKD': {d: 8.58},
          // 3-hop chain: INR -> SGD -> CAD -> PLN
          'INR/SGD': {d: 0.016},
          'SGD/CAD': {d: 1.02},
          'PLN/CAD': {d: 0.34},
        },
      );

      // 2-hop via EUR: HKD -> EUR -> USD = (1 / 8.58) * 1.10
      final hkdUsd = client.getExchangeRateInfo('HKD', 'USD', d);
      expect(hkdUsd.isFallback, isFalse);
      expect(hkdUsd.rate, closeTo(1.10 / 8.58, 1e-9));

      // 3-hop BFS: INR -> SGD -> CAD -> PLN = 0.016 * 1.02 / 0.34 = 0.048
      final inrPln = client.getExchangeRateInfo('INR', 'PLN', d);
      expect(inrPln.isFallback, isFalse);
      expect(inrPln.rate, closeTo(0.016 * 1.02 / 0.34, 1e-9));

      // Offline static fallbacks for HKD, KRW, INR, CNY, PLN must NEVER silently return 1.0
      final offline = PortfolioClient(baseCurrency: 'EUR');
      for (final curr in ['HKD', 'KRW', 'INR', 'CNY', 'PLN', 'ZAR', 'ILS']) {
        final info = offline.getExchangeRateInfo(curr, 'EUR', d);
        expect(info.isFallback, isTrue);
        expect(info.rate, lessThan(0.5), reason: '$curr/EUR fallback must not collapse to 1.0');
        expect(info.rate, greaterThan(0.0));
      }
    });
  });

  group('2. Broker PDF Importer — Date/Decimal Disambiguation, Classification & Currency', () {
    test('DD.MM.YYYY dates do not break _detectNumberStyle or multiply 3-decimal prices by 1000x', () {
      const euWithDateAnd3Dec = '''
Trade Republic Bank GmbH
Kauf
Amundi Core MSCI World
IE000BI8OT95
Datum : 15.03.2024
Stück : 10
Kurs : 12,345 EUR
Frais : 1,00 EUR
Gesamtbetrag : 124,45 EUR
''';
      final p1 = BrokerPdfImporter.parseStatementText(euWithDateAnd3Dec);
      expect(p1.mode, ParsedBrokerMode.buy);
      expect(p1.date, DateTime(2024, 3, 15));
      expect(p1.shares, closeTo(10.0, 1e-6));
      expect(p1.unitPrice, closeTo(12.345, 1e-6));
      expect(p1.fees, closeTo(1.0, 1e-6));
      expect(p1.totalAmount, closeTo(124.45, 1e-2));
      expect(p1.currencyCode, 'EUR');

      // Even when NO 2-decimal numbers exist anywhere (only 3-decimal numbers + DD.MM.YYYY date)
      const allThreeDecimals = '''
Trade Republic Bank GmbH
Kauf
Some Mutual Fund
LU1234567890
Datum : 15.03.2024
Stück : 10
Kurs : 12,345 EUR
Frais : 1,250 EUR
Gesamtbetrag : 124,700 EUR
''';
      final p2 = BrokerPdfImporter.parseStatementText(allThreeDecimals);
      expect(p2.unitPrice, closeTo(12.345, 1e-6));
      expect(p2.fees, closeTo(1.25, 1e-6));
      expect(p2.totalAmount, closeTo(124.70, 1e-2));

      // US decimal PDF containing a DD.MM.YYYY date + 3-decimal price
      const usWithDotDate = '''
Interactive Brokers
Buy
Some US Fund
US0378331005
Date: 15.03.2024
Shares: 10
Price: 12.345 USD
Fees: 1.50 USD
Net Amount: 124.95 USD
''';
      final p3 = BrokerPdfImporter.parseStatementText(usWithDotDate);
      expect(p3.unitPrice, closeTo(12.345, 1e-6));
      expect(p3.fees, closeTo(1.50, 1e-6));
      expect(p3.totalAmount, closeTo(124.95, 1e-2));
      expect(p3.currencyCode, 'USD');
    });

    test('Security name with "Dividend" and French boilerplate ("conditions générales de vente", "Capital social ... EUR") do not misclassify mode or currency', () {
      const vanguardBuyWithBoilerplate = '''
BoursoBank - Avis d'opéré
ACHAT AU COMPTANT
Vanguard FTSE All-World High Dividend Yield UCITS ETF
ISIN : IE00B8GKDB10
Date d'exécution : 15.03.2024
Quantité : 10
Cours d'exécution : 58,455 USD
Frais : 2,00 USD
Montant net à votre débit : 586,55 USD
Conditions générales de vente disponibles sur www.boursobank.com.
BoursoBank SA - Capital social 50 000 000 EUR - RCS Nanterre 351 058 151.
''';
      final p = BrokerPdfImporter.parseStatementText(vanguardBuyWithBoilerplate);
      expect(p.brokerName, 'BoursoBank');
      expect(p.mode, ParsedBrokerMode.buy);
      expect(p.currencyCode, 'USD');
      expect(p.unitPrice, closeTo(58.455, 1e-6));
      expect(p.fees, closeTo(2.0, 1e-6));
      expect(p.totalAmount, closeTo(586.55, 1e-2));

      // Even without explicit ACHAT header (e.g. Fortuneo buy notice)
      const implicitBuyWithBoilerplate = '''
FORTUNEO BANQUE - AVIS D'OPÉRÉ
Date : 14.03.2024
Vanguard High Dividend Yield ETF
ISIN : IE00B8GKDB10
Quantité exécutée : 5
Cours exécuté : 60,00 USD
Frais de courtage : 3,90 USD
Montant total net à votre débit : 303,90 USD
Voir nos conditions générales de vente. Capital social 50 000 000 EUR.
''';
      final pImplicit = BrokerPdfImporter.parseStatementText(implicitBuyWithBoilerplate);
      expect(pImplicit.mode, ParsedBrokerMode.buy);
      expect(pImplicit.currencyCode, 'USD');

      // Selling Vanguard High Dividend Yield ETF must still be classified as sell
      const vanguardSell = '''
BOURSE DIRECT - AVIS D'EXÉCUTION
VENTE
Date : 20.05.2024
Vanguard High Dividend Yield ETF
ISIN : IE00B8GKDB10
Nombre de titres : 10
Cours unitaire : 62,00 USD
Courtage : 1,90 USD
Net à créditer : 618,10 USD
Capital social 50 000 000 EUR.
''';
      final pSell = BrokerPdfImporter.parseStatementText(vanguardSell);
      expect(pSell.mode, ParsedBrokerMode.sell);
      expect(pSell.currencyCode, 'USD');

      // Real dividend on Vanguard High Dividend Yield ETF must still be classified as dividend
      const vanguardDiv = '''
BoursoBank - Avis d'opération
Paiement de dividende
Vanguard High Dividend Yield ETF
ISIN : IE00B8GKDB10
Date : 25.06.2024
Quantité : 10
Dividende brut : 5,00 USD
Retenue à la source : 0,75 USD
Montant net : 4,25 USD
Conditions générales de vente - Capital social 50 000 000 EUR.
''';
      final pDiv = BrokerPdfImporter.parseStatementText(vanguardDiv);
      expect(pDiv.mode, ParsedBrokerMode.dividend);
      expect(pDiv.currencyCode, 'USD');
      expect(pDiv.totalAmount, closeTo(4.25, 1e-2));
    });
  });

  group('3. XIRR Solver — Extreme Short-Period Moves & Total Wipeouts', () {
    PortfolioClient singleAssetClient({
      required double startPrice,
      required double endPrice,
      required DateTime startDate,
      required DateTime endDate,
    }) {
      final sec = Security(
        name: 'Test Asset',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: startDate, price: startPrice),
          SecurityPrice.fromDouble(date: endDate, price: endPrice),
        ],
      );
      final port = Portfolio(
        name: 'Main',
        transactions: [
          PortfolioTransaction(
            date: startDate,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10.0 * startPrice),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: sec.uuid,
          ),
        ],
      );
      return PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);
    }

    test('Solves +20% and -20% 1-day moves (|x| > 50) without collapsing to 0.0%', () {
      final d0 = DateTime(2026, 3, 1);
      final d1 = DateTime(2026, 3, 2);

      // +20% in 1 day -> x = ln(1.2) * 365.25 = 66.59 (> old xLimit 50.0!)
      final perfUp20 = PortfolioAnalyticsEngine.computePerformance(
        singleAssetClient(startPrice: 100.0, endPrice: 120.0, startDate: d0, endDate: d1),
        startDate: d0,
        endDate: d1,
      );
      final expectedUp20 = pow(1.20, 365.25).toDouble() - 1.0;
      expect(perfUp20.irr.isFinite, isTrue);
      expect(perfUp20.irr, closeTo(expectedUp20, expectedUp20 * 1e-6));

      // -20% in 1 day -> x = ln(0.8) * 365.25 = -81.50 (< -50.0!)
      final perfDown20 = PortfolioAnalyticsEngine.computePerformance(
        singleAssetClient(startPrice: 100.0, endPrice: 80.0, startDate: d0, endDate: d1),
        startDate: d0,
        endDate: d1,
      );
      expect(perfDown20.irr, closeTo(-1.0, 1e-6));

      // -15% in 1 day -> x = -59.36 (< -50.0!)
      final perfDown15 = PortfolioAnalyticsEngine.computePerformance(
        singleAssetClient(startPrice: 100.0, endPrice: 85.0, startDate: d0, endDate: d1),
        startDate: d0,
        endDate: d1,
      );
      expect(perfDown15.irr, closeTo(-1.0, 1e-6));

      // +1000% in 1 day (exp(x) overflows double) -> finite huge positive, never 0.0%
      final perfMoon = PortfolioAnalyticsEngine.computePerformance(
        singleAssetClient(startPrice: 100.0, endPrice: 1100.0, startDate: d0, endDate: d1),
        startDate: d0,
        endDate: d1,
      );
      expect(perfMoon.irr.isFinite, isTrue);
      expect(perfMoon.irr, greaterThan(1e100));
    });

    test('Total wipeout (endWealth == 0.0) returns -100% IRR while full liquidation solves exact IRR', () {
      final d0 = DateTime(2026, 1, 1);
      final d1 = DateTime(2026, 6, 1);

      // Total wipeout: invested €1,000, price falls to €0.00 -> endWealth == 0.0
      final perfWipeout = PortfolioAnalyticsEngine.computePerformance(
        singleAssetClient(startPrice: 100.0, endPrice: 0.0, startDate: d0, endDate: d1),
        startDate: d0,
        endDate: d1,
      );
      expect(perfWipeout.endWealth, closeTo(0.0, 1e-9));
      expect(perfWipeout.irr, closeTo(-1.0, 1e-9));
      expect(perfWipeout.series.last.cumulativeIrr, closeTo(-1.0, 1e-9));

      // Full liquidation at +20% over 1 year followed by 2 idle zero-wealth years
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2023, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2024, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(200.0),
            type: AccountTransactionType.interest,
          ),
          AccountTransaction(
            date: DateTime(2024, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1200.0),
            type: AccountTransactionType.removal,
          ),
        ],
      );
      final perfLiquidated = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', accounts: [acc]),
        startDate: DateTime(2023, 1, 1),
        endDate: DateTime(2026, 1, 1),
      );
      expect(perfLiquidated.endWealth, closeTo(0.0, 1e-6));
      expect(perfLiquidated.irr, closeTo(0.20, 1e-3));

      // Empty portfolio returns 0.0%
      final perfEmpty = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR'),
        startDate: d0,
        endDate: d1,
      );
      expect(perfEmpty.irr, closeTo(0.0, 1e-9));
    });
  });
}
