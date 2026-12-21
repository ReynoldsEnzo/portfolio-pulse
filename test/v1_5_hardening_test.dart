import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';

void main() {
  group('v1.5.0 Hardening — Lossless Protobuf, Exact TTWROR/FX & Fail-Closed Biometrics', () {
    test('Protobuf PPPBV1 round-trips portfolioTransfer without duplication and preserves target portfolio', () {
      final sec = Security(name: 'CW8', currencyCode: 'EUR');
      final p1 = Portfolio(name: 'Broker A');
      final p2 = Portfolio(name: 'Broker B');
      final outTx = PortfolioTransaction(
        date: DateTime(2026, 3, 15),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(2000.0),
        sharesRaw: PpScale.doubleToShares(4.0),
        type: PortfolioTransactionType.transferOut,
        securityUuid: sec.uuid,
      );
      final inTx = PortfolioTransaction(
        date: DateTime(2026, 3, 15),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(2000.0),
        sharesRaw: PpScale.doubleToShares(4.0),
        type: PortfolioTransactionType.transferIn,
        securityUuid: sec.uuid,
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.portfolioTransfer,
        portfolioFromUuid: p1.uuid,
        portfolioFromTxUuid: outTx.uuid,
        portfolioToUuid: p2.uuid,
        portfolioToTxUuid: inTx.uuid,
      );
      outTx.crossEntry = cross;
      inTx.crossEntry = cross;
      p1.transactions.add(outTx);
      p2.transactions.add(inTx);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [p1, p2],
      );

      final encoded = PortfolioProtobufCodec.encode(client);
      final decoded = PortfolioProtobufCodec.decode(encoded);

      final dp1 = decoded.findPortfolioByUuid(p1.uuid)!;
      final dp2 = decoded.findPortfolioByUuid(p2.uuid)!;
      expect(dp1.transactions.length, 1);
      expect(dp2.transactions.length, 1);
      expect(dp1.transactions.first.type, PortfolioTransactionType.transferOut);
      expect(dp2.transactions.first.type, PortfolioTransactionType.transferIn);
      expect(dp1.transactions.first.crossEntry?.portfolioToUuid, p2.uuid);
      expect(dp2.transactions.first.shares, closeTo(4.0, 1e-6));
    });

    test('Protobuf PPPBV1 encodes & decodes TransactionUnit.exchangeRate (PDecimalValue) accurately', () {
      final sec = Security(name: 'AAPL', currencyCode: 'USD');
      final port = Portfolio(name: 'CTO', transactions: [
        PortfolioTransaction(
          date: DateTime(2026, 4, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(920.0),
          sharesRaw: PpScale.doubleToShares(5.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(920.0),
              forexCurrencyCode: 'USD',
              forexAmountRaw: PpScale.doubleToAmount(1000.0),
              exchangeRate: 0.92345678,
            ),
          ],
        ),
      ]);
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [sec], portfolios: [port]);

      final decoded = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));
      final unit = decoded.portfolios.first.transactions.first.units.first;
      expect(unit.forexCurrencyCode, 'USD');
      expect(unit.forexAmount, closeTo(1000.0, 0.01));
      expect(unit.exchangeRate, closeTo(0.92345678, 1e-7));
    });

    test('Protobuf PPPBV1 preserves unknown desktop fields on Account, Portfolio, Plan & Taxonomy', () {
      final unknownField = Uint8List.fromList([
        (14 << 3) | 2, // field 14 (< 16 -> single-byte varint 0x72), wire type 2 (bytes)
        4,
        ...utf8.encode('META'),
      ]);
      final acc = Account(name: 'Cash', preservedProtobufFields: [unknownField]);
      final port = Portfolio(name: 'PEA', preservedProtobufFields: [unknownField]);
      final plan = InvestmentPlan(
        name: 'DCA',
        startDate: DateTime(2026, 1, 1),
        amountRaw: 50000,
        preservedProtobufFields: [unknownField],
      );
      final tax = Taxonomy(
        name: 'Classes',
        root: Classification(name: 'Root', weight: 10000, preservedProtobufFields: [unknownField]),
        preservedProtobufFields: [unknownField],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        plans: [plan],
        taxonomies: [tax],
      );

      final decoded = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));
      expect(decoded.accounts.first.preservedProtobufFields.first, equals(unknownField));
      expect(decoded.portfolios.first.preservedProtobufFields.first, equals(unknownField));
      expect(decoded.plans.first.preservedProtobufFields.first, equals(unknownField));
      expect(decoded.taxonomies.first.preservedProtobufFields.first, equals(unknownField));
      expect(decoded.taxonomies.first.root.preservedProtobufFields.first, equals(unknownField));
    });

    test('Protobuf decoder throws FormatException (never RangeError) on truncated skipField', () {
      // PPPBV1 header + unknown field #15 (single-byte varint 0x7A) wire type 2 claiming length 9999 with only 2 trailing bytes
      final malformed = Uint8List.fromList([
        ...utf8.encode('PPPBV1'),
        (15 << 3) | 2,
        0x8F, 0x4E, // varint 9999
        0x01, 0x02,
      ]);
      expect(
        () => PortfolioProtobufCodec.decode(malformed),
        throwsA(isA<FormatException>()),
      );
    });

    test('TTWROR handles simultaneous deposit AND withdrawal on the exact same day accurately', () {
      final acc = Account(name: 'Cash', currencyCode: 'EUR');
      final sec = Security(name: 'ETF', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2026, 5, 4), 100.0)
        ..upsertPrice(DateTime(2026, 5, 5), 110.0); // +10% on May 5

      // Day 1 (May 4): 1000€ invested (10 shares @ 100€)
      // Day 2 (May 5): +500€ deposit at start of day -> 1500€ at risk -> grows +10% to 1650€
      //                -200€ withdrawn at end of day -> EOD total wealth = 1450€
      // Exact TTWROR = (1450 + 200) / (1000 + 500) - 1 = 1650 / 1500 - 1 = +10.00%
      final port = Portfolio(name: 'PEA', transactions: [
        PortfolioTransaction(
          date: DateTime(2026, 5, 4),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2026, 5, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          sharesRaw: PpScale.doubleToShares(5.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: sec.uuid,
        ),
      ]);
      acc.transactions.add(
        AccountTransaction(
          date: DateTime(2026, 5, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(200.0),
          type: AccountTransactionType.removal,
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
        startDate: DateTime(2026, 5, 4),
        endDate: DateTime(2026, 5, 5),
      );
      expect(perf.endWealth, closeTo(1450.0, 0.01));
      expect(perf.ttwror, closeTo(0.10, 0.0005));
    });

    test('StatementOfAssets honors embedded broker FX unit and flags static FX fallback', () {
      final secUsd = Security(name: 'US Stock', currencyCode: 'USD')
        ..upsertPrice(DateTime(2026, 5, 1), 100.0);
      final port = Portfolio(name: 'CTO', transactions: [
        PortfolioTransaction(
          date: DateTime(2026, 5, 1),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: secUsd.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(1000.0),
              forexCurrencyCode: 'EUR',
              forexAmountRaw: PpScale.doubleToAmount(950.0), // exact broker rate = 0.95
              exchangeRate: 0.95,
            ),
          ],
        ),
      ]);
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [secUsd], portfolios: [port]);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: DateTime(2026, 5, 1));

      // Cost basis uses exact embedded broker rate (950€), NOT static 0.92 (920€)!
      expect(stmt.positions.first.fifoCostBasisBase, closeTo(950.0, 0.01));
      // Market valuation had no stored USD/EUR FX series -> flags static fallback cleanly!
      expect(stmt.usedStaticFxFallback, isTrue);
      expect(stmt.fallbackFxCurrencies, contains('USD'));
    });

    test('BiometricLockService fails closed on unsupported desktop platform', () async {
      final bio = BiometricLockService();
      // On Linux test runner, isPlatformSupported == false -> MUST fail closed (return false)
      final ok = await bio.authenticate();
      expect(ok, isFalse);
    });
  });
}
