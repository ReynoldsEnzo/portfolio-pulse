import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';

void main() {
  group('v1.4.0 Audit Fixes — Math, Accounting, Lossless Protobuf, Security & Perf', () {
    test('TTWROR is exact on large inflow day (100€ + 10,000€ deposit + 2% gain = +2.00%, not +202%)', () {
      final acc = Account(name: 'PEA Cash', currencyCode: 'EUR');
      final port = Portfolio(name: 'PEA', referenceAccountUuid: acc.uuid);
      final sec = Security(name: 'ETF World', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 1, 5), 100.0)
        ..upsertPrice(DateTime(2026, 1, 6), 102.0); // +2.00% on Jan 6

      // Day 1 (Jan 5): 100€ invested (1 share @ 100€)
      port.transactions.add(
        PortfolioTransaction(
          date: DateTime(2026, 1, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          sharesRaw: PpScale.doubleToShares(1.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      );

      // Day 2 (Jan 6): 10,000€ inflow bought at start-of-day price 100€ -> 100 shares worth 10,200€ EOD
      // Total EOD wealth = 101 * 102 = 10,302€
      port.transactions.add(
        PortfolioTransaction(
          date: DateTime(2026, 1, 6),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          sharesRaw: PpScale.doubleToShares(100.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );

      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 1, 5),
        endDate: DateTime(2026, 1, 6),
      );

      expect(perf.endWealth, closeTo(10302.0, 0.01));
      // Exact TTWROR = (10302 - 10100) / 10100 = +2.00%
      expect(perf.ttwror, closeTo(0.02, 0.0005));
    });

    test('Same-day FIFO orders buys before sells on identical timestamps', () {
      final sec = Security(name: 'Stock A', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 3, 10), 110.0);
      final port = Portfolio(name: 'CTO', transactions: [
        // Deliberately placed SELL before BUY with the exact same DateTime!
        PortfolioTransaction(
          date: DateTime(2026, 3, 10, 10, 0),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(550.0),
          sharesRaw: PpScale.doubleToShares(5.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: sec.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2026, 3, 10, 10, 0),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      ]);
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: DateTime(2026, 3, 10));

      expect(stmt.positions.first.shares, closeTo(5.0, 1e-6));
      expect(stmt.positions.first.fifoCostBasisBase, closeTo(500.0, 0.01));
      expect(stmt.totalRealizedGainBase, closeTo(50.0, 0.01));
    });

    test('createFilteredClient handles transferIn/transferOut consistently between holdings & perf', () {
      final sec = Security(name: 'ETF', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 1, 1), 100.0)
        ..upsertPrice(DateTime(2026, 2, 1), 110.0);
      final p1 = Portfolio(name: 'Old Broker', transactions: [
        PortfolioTransaction(
          date: DateTime(2026, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2026, 1, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.transferOut,
          securityUuid: sec.uuid,
        ),
      ]);
      final p2 = Portfolio(name: 'New PEA', transactions: [
        PortfolioTransaction(
          date: DateTime(2026, 1, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.transferIn,
          securityUuid: sec.uuid,
        ),
      ]);
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [p1, p2]);

      final p2Scoped = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p2.uuid);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(p2Scoped, asOfDate: DateTime(2026, 2, 1));
      final perf = PortfolioAnalyticsEngine.computePerformance(
        p2Scoped,
        startDate: DateTime(2026, 1, 15),
        endDate: DateTime(2026, 2, 1),
      );

      expect(stmt.positions.length, 1);
      expect(stmt.positions.first.shares, closeTo(10.0, 1e-6));
      expect(stmt.totalWealthBase, closeTo(1100.0, 0.01));
      expect(perf.endWealth, closeTo(1100.0, 0.01));
    });

    test('computeFeesAndTaxesByYear subtracts feesRefund and taxRefund', () {
      final acc = Account(name: 'Cash', currencyCode: 'EUR', transactions: [
        AccountTransaction(
          date: DateTime(2026, 2, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(20.0),
          type: AccountTransactionType.fees,
        ),
        AccountTransaction(
          date: DateTime(2026, 2, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5.0),
          type: AccountTransactionType.feesRefund,
        ),
        AccountTransaction(
          date: DateTime(2026, 3, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(30.0),
          type: AccountTransactionType.taxes,
        ),
        AccountTransaction(
          date: DateTime(2026, 3, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10.0),
          type: AccountTransactionType.taxRefund,
        ),
      ]);
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final res = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(client);
      expect(res.totalFees, closeTo(15.0, 0.01));
      expect(res.totalTaxes, closeTo(20.0, 0.01));
    });

    test('Protobuf PPPBV1 round-trip preserves unknown desktop fields (dashboards/settings) losslessly', () {
      final sec = Security(
        name: 'NVDA',
        currencyCode: 'USD',
        events: [
          SecurityEvent(type: 'STOCK_SPLIT', date: DateTime(2024, 6, 10), details: '10:1'),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec]);
      final baseBytes = PortfolioProtobufCodec.encode(client);

      // Append a synthetic unknown desktop field #9 (dashboards, wire type 2 = length-delimited)
      // tag = (9 << 3) | 2 = 0x4A, payload = "DESKTOP_DASHBOARD_DATA"
      final payload = utf8.encode('DESKTOP_DASHBOARD_DATA');
      final extraField = Uint8List.fromList([0x4A, payload.length, ...payload]);
      final combined = Uint8List.fromList([...baseBytes, ...extraField]);

      // Decode -> mutate client -> re-encode -> verify unknown field #9 & Stock Split survive!
      final decoded = PortfolioProtobufCodec.decode(combined);
      expect(decoded.preservedProtobufFields.length, 1);
      expect(decoded.securities.first.events.length, 1);
      expect(decoded.securities.first.events.first.splitRatio, closeTo(10.0, 1e-6));

      decoded.accounts.add(Account(name: 'New Account', currencyCode: 'EUR'));
      final reEncoded = PortfolioProtobufCodec.encode(decoded);
      final decodedAgain = PortfolioProtobufCodec.decode(reEncoded);

      expect(decodedAgain.preservedProtobufFields.length, 1);
      expect(decodedAgain.preservedProtobufFields.first, equals(extraField));
      expect(decodedAgain.accounts.length, 1);
    });

    test('PortfolioXmlCodec does NOT emit non-standard <exchangeRates> in XML', () {
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          'USD/EUR': {DateTime(2026, 5, 1): 0.92},
        },
      );
      final xml = PortfolioXmlCodec.encodeXml(client);
      expect(xml.contains('<exchangeRates>'), isFalse);
    });

    test('WebDavSyncService blocks HTTP downgrade and external-host SSRF redirects', () async {
      final svc = WebDavSyncService();
      await expectLater(
        () => svc.downloadFile(
          baseUrl: 'https://cloud.example.com/dav/',
          fileHrefOrName: 'http://cloud.example.com/dav/file.portfolio',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        () => svc.downloadFile(
          baseUrl: 'https://cloud.example.com/dav/',
          fileHrefOrName: 'https://evil.attacker.com/steal.portfolio',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('GitHubUpdateService enforces fail-closed SHA256SUMS check', () async {
      final svc = GitHubUpdateService();
      final releaseWithoutSums = GitHubReleaseInfo(
        tagName: 'v9.9.9',
        version: '9.9.9',
        title: 'Test',
        releaseNotes: '',
        htmlUrl: 'https://github.com/test/test',
        apkAssetName: 'test.apk',
        apkDownloadUrl: 'https://github.com/test/test/releases/download/v9.9.9/test.apk',
        sha256SumsUrl: null,
        isUpdateAvailable: true,
      );
      await expectLater(
        () => svc.downloadVerifyAndInstall(releaseWithoutSums, onProgress: (_, _) {}),
        throwsA(isA<Exception>()),
      );
    });

    test('BrokerPdfImporter handles narrow NBSP (\\u202F), multi-order PDFs & missing dates', () {
      // Narrow no-break space \u202F inside amounts (very common on BoursoBank/Fortuneo PDFs)
      const narrowNbspNotice = '''
BoursoBank
ACHAT
ISIN : LU1681043599
Quantité : 3
Cours : 510,50 EUR
Montant net : 1\u202F531,50 EUR
''';
      final p = BrokerPdfImporter.parseStatementText(narrowNbspNotice);
      expect(p.totalAmount, closeTo(1531.50, 0.01));
      expect(p.dateDetected, isFalse);

      // Multi-transaction statement
      const multiOrder = '''
FORTUNEO - RELEVÉ D'OPÉRATIONS
Ordre 1 - 10/04/2026
AMUNDI MSCI WORLD
ISIN : LU1681043599
Quantité : 2
Cours : 500,00 EUR
Montant net : 1 000,00 EUR

Ordre 2 - 12/04/2026
AIR LIQUIDE
ISIN : FR0000120073
Quantité : 5
Cours : 170,00 EUR
Montant net : 850,00 EUR
''';
      final list = BrokerPdfImporter.parseAllTransactions(multiOrder);
      expect(list.length, 2);
      expect(list[0].isin, 'LU1681043599');
      expect(list[1].isin, 'FR0000120073');
    });

    test('Binary search O(log P) getPriceOn & CoinGecko onlineId & adaptive Yahoo range work accurately', () {
      final sec = Security(
        name: 'Bitcoin',
        onlineId: 'bitcoin',
        tickerSymbol: 'BTC-EUR',
        feed: 'COINGECKO',
      );
      for (int i = 0; i < 500; i++) {
        sec.upsertPrice(DateTime(2024, 1, 1 + i), 100.0 + i);
      }
      expect(sec.getPriceOn(DateTime(2024, 1, 1)), closeTo(100.0, 0.01));
      expect(sec.getPriceOn(DateTime(2024, 1, 1 + 250)), closeTo(350.0, 0.01));
      // Dates predating all quotes must NOT backfill future prices
      expect(sec.getPriceOn(DateTime(2023, 1, 1)), closeTo(0.0, 1e-9));
      expect(sec.getPriceOnOrNull(DateTime(2023, 1, 1)), isNull);

      expect(LiveQuoteService.resolveCoinGeckoId(sec), 'bitcoin');
      expect(LiveQuoteService.chooseAdaptiveRange(DateTime(2026, 6, 1), now: DateTime(2026, 6, 15)), '1mo');
      expect(LiveQuoteService.chooseAdaptiveRange(DateTime(2026, 4, 1), now: DateTime(2026, 6, 15)), '3mo');
      expect(LiveQuoteService.chooseAdaptiveRange(DateTime(2025, 10, 1), now: DateTime(2026, 6, 15)), '1y');
      expect(LiveQuoteService.chooseAdaptiveRange(DateTime(2024, 1, 1), now: DateTime(2026, 6, 15)), '5y');
    });
  });
}
