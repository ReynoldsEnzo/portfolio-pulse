import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/core/logging/app_logger.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';

void main() {
  group('v1.7.0 Protobuf Zero-Corruption & Bounds', () {
    test('LocalDateTime wall-clock timestamp round-trips without timezone shift', () {
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final exactMidnight = DateTime(2025, 6, 15, 0, 0, 0);
      acc.transactions.add(
        AccountTransaction(
          uuid: 'tx-mid',
          date: exactMidnight,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          type: AccountTransactionType.deposit,
        ),
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final encoded = PortfolioProtobufCodec.encode(client);
      final decoded = PortfolioProtobufCodec.decode(encoded);

      final rtDate = decoded.accounts.single.transactions.single.date;
      expect(rtDate.year, 2025);
      expect(rtDate.month, 6);
      expect(rtDate.day, 15);
      expect(rtDate.hour, 0);
      expect(rtDate.minute, 0);
      expect(rtDate.second, 0);
    });

    test('Multi-currency cash transfer (1000 EUR -> 1080 USD) round-trips losslessly', () {
      final eurAcc = Account(uuid: 'acc-eur', name: 'EUR', currencyCode: 'EUR');
      final usdAcc = Account(uuid: 'acc-usd', name: 'USD', currencyCode: 'USD');
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: eurAcc.uuid,
        accountFromTxUuid: 'tx-out',
        accountToUuid: usdAcc.uuid,
        accountToTxUuid: 'tx-in',
      );
      eurAcc.transactions.add(
        AccountTransaction(
          uuid: 'tx-out',
          date: DateTime(2025, 4, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.transferOut,
          crossEntry: cross,
        ),
      );
      usdAcc.transactions.add(
        AccountTransaction(
          uuid: 'tx-in',
          date: DateTime(2025, 4, 10),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(1080.0),
          type: AccountTransactionType.transferIn,
          crossEntry: cross,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [eurAcc, usdAcc],
      );
      final bytes = PortfolioProtobufCodec.encode(client);
      final decoded = PortfolioProtobufCodec.decode(bytes);

      final decEur = decoded.findAccountByUuid('acc-eur')!;
      final decUsd = decoded.findAccountByUuid('acc-usd')!;
      expect(decEur.transactions.length, 1);
      expect(decUsd.transactions.length, 1);
      expect(decEur.transactions.single.amount, closeTo(1000.0, 0.01));
      expect(decUsd.transactions.single.amount, closeTo(1080.0, 0.01));
    });

    test('Corrupted varint exceeding 10 bytes throws FormatException', () {
      final bad = Uint8List.fromList([
        ...PortfolioProtobufCodec.magicHeader,
        // 11 continuation bytes (0x80) -> invalid > 10-byte varint
        0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01,
      ]);
      expect(
        () => PortfolioProtobufCodec.decode(bad),
        throwsA(isA<FormatException>()),
      );
    });

    test('Preserves unknown fields on TransactionUnit, SecurityEvent, LatestPrice & Assignment', () {
      // Synthetic valid protobuf unknown field: field #15, wire type 0 (varint), value 42
      final unknownField = Uint8List.fromList([(15 << 3) | 0, 42]);

      final sec = Security(
        uuid: 'sec-1',
        name: 'Test ETF',
        currencyCode: 'EUR',
        latest: LatestSecurityPrice(
          date: DateTime(2025, 5, 1),
          valueRaw: PpScale.doubleToPrice(100.0),
          preservedProtobufFields: [unknownField],
        ),
        events: [
          SecurityEvent(
            type: 'STOCK_SPLIT',
            date: DateTime(2025, 5, 1),
            details: '2:1',
            preservedProtobufFields: [unknownField],
          ),
        ],
      );
      final acc = Account(uuid: 'acc-1', name: 'Bank', currencyCode: 'EUR');
      acc.transactions.add(
        AccountTransaction(
          uuid: 'tx-1',
          date: DateTime(2025, 5, 2),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.dividends,
          units: [
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(15.0),
              preservedProtobufFields: [unknownField],
            ),
          ],
        ),
      );
      final tax = Taxonomy(
        id: 'tax-1',
        name: 'Asset Class',
        root: Classification(
          id: 'root',
          name: 'Root',
          weight: 10000,
          assignments: [
            ClassificationAssignment(
              vehicleType: InvestmentVehicleType.security,
              vehicleUuid: sec.uuid,
              weight: 10000,
              preservedProtobufFields: [unknownField],
            ),
          ],
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        taxonomies: [tax],
      );
      final decoded = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));

      expect(decoded.securities.single.latest!.preservedProtobufFields, hasLength(1));
      expect(decoded.securities.single.events.single.preservedProtobufFields, hasLength(1));
      expect(
        decoded.accounts.single.transactions.single.units.single.preservedProtobufFields,
        hasLength(1),
      );
      expect(
        decoded.taxonomies.single.root.assignments.single.preservedProtobufFields,
        hasLength(1),
      );
    });
  });

  group('v1.7.0 Envelope Filter & WebDAV Hardening', () {
    test('Standalone cash account filter converts buy/sell into removal/deposit (zero fake TTWROR crash)', () {
      final sec = Security(
        uuid: 'sec-etf',
        name: 'MSCI World',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 100.0),
        ],
      );
      final acc = Account(uuid: 'acc-cash', name: 'PEA Espèces', currencyCode: 'EUR');
      final port = Portfolio(
        uuid: 'port-pea',
        name: 'PEA Titres',
        referenceAccountUuid: acc.uuid,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: 'ptx-1',
        accountUuid: acc.uuid,
        accountTransactionUuid: 'atx-buy',
      );
      acc.transactions.addAll([
        AccountTransaction(
          uuid: 'atx-dep',
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          type: AccountTransactionType.deposit,
        ),
        AccountTransaction(
          uuid: 'atx-buy',
          date: DateTime(2025, 1, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      ]);
      port.transactions.add(
        PortfolioTransaction(
          uuid: 'ptx-1',
          date: DateTime(2025, 1, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          sharesRaw: PpScale.doubleToShares(5.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );

      final full = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );

      final cashOnly = PortfolioAnalyticsEngine.createFilteredClient(
        full,
        accountUuid: acc.uuid,
      );
      expect(cashOnly.portfolios, isEmpty);
      expect(
        cashOnly.accounts.single.transactions
            .firstWhere((t) => t.uuid == 'atx-buy')
            .type,
        AccountTransactionType.removal,
      );

      final perf = PortfolioAnalyticsEngine.computePerformance(
        cashOnly,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 1, 10),
      );
      // Buying shares from the cash account is an external cash outflow for the cash-only view,
      // NOT a -50% investment loss!
      expect(perf.ttwror, closeTo(0.0, 1e-6));
    });

    test('WebDavSyncService throws WebDavConflictException on HTTP 412 and sends If-Match', () async {
      String? capturedIfMatch;
      final mockClient = MockClient.streaming((req, _) async {
        capturedIfMatch = req.headers['If-Match'];
        return http.StreamedResponse(const Stream.empty(), 412);
      });
      final svc = WebDavSyncService(httpClient: mockClient);
      addTearDown(svc.close);

      await expectLater(
        svc.uploadFile(
          baseUrl: 'https://cloud.example.com/dav/',
          fileName: 'test.portfolio',
          bytes: Uint8List.fromList([1, 2, 3]),
          username: 'u',
          password: 'p',
          expectedEtag: '"etag-123"',
        ),
        throwsA(isA<WebDavConflictException>()),
      );
      expect(capturedIfMatch, '"etag-123"');
    });

    test('AppLogger ring buffer caps entries and formats anonymized logs', () {
      AppLogger.clear();
      for (int i = 0; i < 210; i++) {
        AppLogger.info('Test', 'Event $i');
      }
      expect(AppLogger.entries.length, 200);
      expect(AppLogger.exportAnonymizedText(), contains('[Test] Event 209'));
      AppLogger.clear();
    });
  });
}
