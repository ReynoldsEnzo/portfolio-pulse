import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/features/accounts/accounts_and_plans_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';

/// Builds a raw protobuf `PDecimalValue` message (field 1: scale, field 2: precision, field 3: value)
/// matching Java's `BigDecimal` wire layout in Portfolio Performance Desktop.
Uint8List _buildRawPDecimalValue({required int scale, required BigInt unscaled}) {
  final out = BytesBuilder(copy: false);
  void writeVarint(int v) {
    var x = v;
    while (true) {
      if ((x & ~0x7F) == 0) {
        out.addByte(x & 0x7F);
        return;
      }
      out.addByte((x & 0x7F) | 0x80);
      x = x >>> 7;
    }
  }

  final rawBytes = PortfolioProtobufCodec.encodeSignedBigInt(unscaled);
  final precision = unscaled.abs().toString().length;
  if (scale != 0) {
    writeVarint((1 << 3) | 0);
    writeVarint(scale);
  }
  if (precision != 0) {
    writeVarint((2 << 3) | 0);
    writeVarint(precision);
  }
  writeVarint((3 << 3) | 2);
  writeVarint(rawBytes.length);
  out.add(rawBytes);
  return out.toBytes();
}

void main() {
  group('2.1 TTWROR on Unfunded Buys / Negative Cash / Margin', () {
    PortfolioClient buildUnfundedBuyClient(List<(DateTime, double)> prices) {
      final sec = Security(
        name: 'Unfunded Stock',
        currencyCode: 'EUR',
        prices: [
          for (final (d, p) in prices) SecurityPrice.fromDouble(date: d, price: p),
        ],
      );
      final acc = Account(name: 'Margin / Unfunded Cash', currencyCode: 'EUR');
      final port = Portfolio(name: 'Depot', referenceAccountUuid: acc.uuid);
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: port.uuid,
        portfolioTransactionUuid: 'pbuy-1',
        accountUuid: acc.uuid,
        accountTransactionUuid: 'abuy-1',
      );
      acc.transactions.add(
        AccountTransaction(
          uuid: 'abuy-1',
          date: prices.first.$1,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );
      port.transactions.add(
        PortfolioTransaction(
          uuid: 'pbuy-1',
          date: prices.first.$1,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          sharesRaw: PpScale.doubleToShares(100.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: cross,
        ),
      );
      return PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );
    }

    test('Does not explode to +10,001% when unfunded buy equity is tiny and positive (+1 EUR)', () {
      // Day 1: unfunded BUY 100 sh @ 100 (cash = -10,000, wealth = 0)
      // Day 2: price 100.01 (+0.01%, wealth = +1.00)
      // Day 3: price 101.01 (+1.00%, dayGain = +100.00) -> TTWROR must be +1.01%, NOT +10,001%!
      final client = buildUnfundedBuyClient([
        (DateTime(2025, 5, 1), 100.00),
        (DateTime(2025, 5, 2), 100.01),
        (DateTime(2025, 5, 3), 101.01),
      ]);
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 5, 1),
        endDate: DateTime(2025, 5, 3),
      );
      expect(perf.ttwror, closeTo(0.0101, 1e-6));
      expect(perf.maxDrawdown, closeTo(0.0, 1e-6));
    });

    test('Does not brick at -99.99% on a -0.5% drop from +1 EUR equity, and recovers cleanly on Day 4', () {
      // Day 1: 100.00, Day 2: 100.01 (+0.01%), Day 3: 99.51 (-0.49% cum), Day 4: 199.02 (+99.02% cum)
      final client = buildUnfundedBuyClient([
        (DateTime(2025, 5, 1), 100.00),
        (DateTime(2025, 5, 2), 100.01),
        (DateTime(2025, 5, 3), 99.51),
        (DateTime(2025, 5, 4), 199.02),
      ]);
      final perfDay3 = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 5, 1),
        endDate: DateTime(2025, 5, 3),
      );
      expect(perfDay3.ttwror, closeTo(-0.0049, 1e-6));

      final perfDay4 = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 5, 1),
        endDate: DateTime(2025, 5, 4),
      );
      expect(perfDay4.ttwror, closeTo(0.9902, 1e-6));
      expect(perfDay4.maxDrawdown, closeTo(-0.005, 1e-4));
    });

    test('Same-day unfunded buy on top of tiny 1 EUR cash balance does not explode', () {
      final sec = Security(
        name: 'Stock',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 5, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 5, 2), price: 101.0),
        ],
      );
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 5, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2025, 5, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            type: AccountTransactionType.buy,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final port = Portfolio(
        name: 'Depot',
        referenceAccountUuid: acc.uuid,
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 5, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(10000.0),
            sharesRaw: PpScale.doubleToShares(100.0),
            type: PortfolioTransactionType.buy,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final perf = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [sec], accounts: [acc], portfolios: [port]),
        startDate: DateTime(2025, 5, 1),
        endDate: DateTime(2025, 5, 2),
      );
      // Deployed capital on day 2 = 10,000 EUR, gain = +100 EUR -> +1.00% (NOT +10,000%!)
      expect(perf.ttwror, closeTo(0.01, 1e-4));
    });
  });

  group('2.2 Envelope Filter Dividend Attribution, Ex-Dividend Lag & Short Positions', () {
    test('Shared account (P1 & P2) vs exclusive account (P3) prevents starvation and cross-portfolio theft', () {
      final aapl = Security(
        name: 'Apple',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 100.0),
        ],
      );
      final accShared = Account(name: 'AccShared', currencyCode: 'EUR');
      final accB = Account(name: 'AccB', currencyCode: 'EUR');

      final p1 = Portfolio(name: 'P1', referenceAccountUuid: accShared.uuid);
      final p2 = Portfolio(name: 'P2', referenceAccountUuid: accShared.uuid);
      final p3 = Portfolio(name: 'P3', referenceAccountUuid: accB.uuid);

      p1.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5000.0),
          sharesRaw: PpScale.doubleToShares(50.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: aapl.uuid,
        ),
      );
      p2.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5000.0),
          sharesRaw: PpScale.doubleToShares(50.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: aapl.uuid,
        ),
      );
      p3.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          sharesRaw: PpScale.doubleToShares(100.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: aapl.uuid,
        ),
      );

      accShared.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.dividends,
          securityUuid: aapl.uuid,
        ),
      );
      accB.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.dividends,
          securityUuid: aapl.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [aapl],
        accounts: [accShared, accB],
        portfolios: [p1, p2, p3],
      );

      double dividendsFor(Portfolio p) {
        final scoped = PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p.uuid);
        return PortfolioAnalyticsEngine.computeStatementOfAssets(
          scoped,
          asOfDate: DateTime(2025, 12, 31),
        ).totalDividendsBase;
      }

      expect(dividendsFor(p1), closeTo(50.0, 1e-2));
      expect(dividendsFor(p2), closeTo(50.0, 1e-2));
      expect(dividendsFor(p3), closeTo(100.0, 1e-2));
    });

    test('Ex-dividend payout after selling position does not vanish when another portfolio held the stock years ago', () {
      final aapl = Security(
        name: 'Apple',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2020, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 100.0),
        ],
      );
      final accShared = Account(name: 'AccShared', currencyCode: 'EUR');
      final p1 = Portfolio(name: 'P1', referenceAccountUuid: accShared.uuid);
      final p2 = Portfolio(name: 'P2', referenceAccountUuid: accShared.uuid);

      // P2 held AAPL 5 years ago and sold it in 2020
      p2.transactions.addAll([
        PortfolioTransaction(
          date: DateTime(2020, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: aapl.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2020, 6, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: aapl.uuid,
        ),
      ]);

      // P1 bought AAPL in 2025 and sold between ex-date (Jun 5) and pay-date (Jun 15) on Jun 10
      p1.transactions.addAll([
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: aapl.uuid,
        ),
        PortfolioTransaction(
          date: DateTime(2025, 6, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(1000.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: aapl.uuid,
        ),
      ]);

      accShared.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(80.0),
          type: AccountTransactionType.dividends,
          securityUuid: aapl.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [aapl],
        accounts: [accShared],
        portfolios: [p1, p2],
      );

      final stmt1 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p1.uuid),
        asOfDate: DateTime(2025, 12, 31),
      );
      final stmt2 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p2.uuid),
        asOfDate: DateTime(2025, 12, 31),
      );

      expect(stmt1.totalDividendsBase, closeTo(80.0, 1e-2));
      expect(stmt2.totalDividendsBase, closeTo(0.0, 1e-2));
    });

    test('Short position in P3 does not cause P1 and P2 to each book 100% (200% total)', () {
      final aapl = Security(
        name: 'Apple',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 100.0),
        ],
      );
      final accShared = Account(name: 'AccShared', currencyCode: 'EUR');
      final p1 = Portfolio(name: 'P1', referenceAccountUuid: accShared.uuid);
      final p2 = Portfolio(name: 'P2', referenceAccountUuid: accShared.uuid);
      final p3 = Portfolio(name: 'P3 Short', referenceAccountUuid: accShared.uuid);

      p1.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          sharesRaw: PpScale.doubleToShares(100.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: aapl.uuid,
        ),
      );
      p2.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          sharesRaw: PpScale.doubleToShares(100.0),
          type: PortfolioTransactionType.deliveryInbound,
          securityUuid: aapl.uuid,
        ),
      );
      p3.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10000.0),
          sharesRaw: PpScale.doubleToShares(100.0),
          type: PortfolioTransactionType.deliveryOutbound,
          securityUuid: aapl.uuid,
        ),
      );

      accShared.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          type: AccountTransactionType.dividends,
          securityUuid: aapl.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [aapl],
        accounts: [accShared],
        portfolios: [p1, p2, p3],
      );

      double divFor(Portfolio p) => PortfolioAnalyticsEngine.computeStatementOfAssets(
            PortfolioAnalyticsEngine.createFilteredClient(client, portfolioUuid: p.uuid),
            asOfDate: DateTime(2025, 12, 31),
          ).totalDividendsBase;

      expect(divFor(p1), closeTo(50.0, 1e-2));
      expect(divFor(p2), closeTo(50.0, 1e-2));
      expect(divFor(p3), closeTo(0.0, 1e-2));
    });
  });

  group('2.3 Systemic Minor-Unit Currency Preservation (GBp, USc, EUc)', () {
    test('Delayed in-transit cash transfer in GBp/USc/EUc never spikes 100x and never pairs GBp with GBP', () {
      for (final curr in ['GBp', 'USc', 'EUc']) {
        final accA = Account(uuid: 'acc-a-$curr', name: 'A', currencyCode: curr);
        final accB = Account(uuid: 'acc-b-$curr', name: 'B', currencyCode: curr);
        final cross = CrossEntryRef(
          type: CrossEntryType.accountTransfer,
          accountFromUuid: accA.uuid,
          accountFromTxUuid: 'out-$curr',
          accountToUuid: accB.uuid,
          accountToTxUuid: 'in-$curr',
        );
        accA.transactions.addAll([
          AccountTransaction(
            date: DateTime(2025, 3, 1),
            currencyCode: curr,
            amountRaw: PpScale.doubleToAmount(10000.0), // 100 major units
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            uuid: 'out-$curr',
            date: DateTime(2025, 3, 10),
            currencyCode: curr,
            amountRaw: PpScale.doubleToAmount(10000.0),
            type: AccountTransactionType.transferOut,
            crossEntry: cross,
          ),
        ]);
        accB.transactions.add(
          AccountTransaction(
            uuid: 'in-$curr',
            date: DateTime(2025, 3, 12),
            currencyCode: curr,
            amountRaw: PpScale.doubleToAmount(10000.0),
            type: AccountTransactionType.transferIn,
            crossEntry: cross,
          ),
        );

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [accA, accB],
          exchangeRates: {
            'GBP/EUR': {DateTime(2025, 3, 1): 1.20},
            'USD/EUR': {DateTime(2025, 3, 1): 0.90},
          },
        );
        final perf = PortfolioAnalyticsEngine.computePerformance(
          client,
          startDate: DateTime(2025, 3, 1),
          endDate: DateTime(2025, 3, 15),
        );

        expect(perf.ttwror, closeTo(0.0, 1e-6), reason: '$curr in-transit transfer spiked TTWROR');
        expect(perf.maxDrawdown, closeTo(0.0, 1e-6), reason: '$curr in-transit transfer caused drawdown');
        final expectedEur = switch (curr) {
          'GBp' => 120.0,
          'USc' => 90.0,
          _ => 100.0,
        };
        for (final pt in perf.series) {
          expect(pt.totalWealth, closeTo(expectedEur, 1e-2), reason: '$curr wealth spiked on ${pt.date}');
        }
      }

      // Unmatched GBp transferOut (10,000 pence = £100) must NOT pair with GBP transferIn (£10,000)
      final accGbpMinor = Account(uuid: 'acc-minor', name: 'Pence', currencyCode: 'GBp');
      final accGbpMajor = Account(uuid: 'acc-major', name: 'Pounds', currencyCode: 'GBP');
      accGbpMinor.transactions.addAll([
        AccountTransaction(
          date: DateTime(2025, 3, 1),
          currencyCode: 'GBp',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.deposit,
        ),
        AccountTransaction(
          uuid: 'unmatched-gbp-minor-out',
          date: DateTime(2025, 3, 10),
          currencyCode: 'GBp',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.transferOut,
        ),
      ]);
      accGbpMajor.transactions.add(
        AccountTransaction(
          uuid: 'unmatched-gbp-major-in',
          date: DateTime(2025, 3, 11),
          currencyCode: 'GBP',
          amountRaw: PpScale.doubleToAmount(10000.0),
          type: AccountTransactionType.transferIn,
        ),
      );
      final mismatchClient = PortfolioClient(
        baseCurrency: 'GBP',
        accounts: [accGbpMinor, accGbpMajor],
      );
      final mismatchPerf = PortfolioAnalyticsEngine.computePerformance(
        mismatchClient,
        startDate: DateTime(2025, 3, 1),
        endDate: DateTime(2025, 3, 12),
      );
      // Treated as external outflow (£100) + external inflow (£10,000), NEVER paired as +9,900% gain!
      expect(mismatchPerf.ttwror, closeTo(0.0, 1e-6));
      expect(mismatchPerf.endWealth, closeTo(10000.0, 1e-2));
    });

    test('FX triangulation scales stored minor-unit pairs (GBp/EUR, EUR/GBp) without 100x corruption', () {
      final d = DateTime(2026, 6, 5);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          // 1 GBp = 0.0118 EUR  <=>  1 GBP = 1.18 EUR
          'GBp/EUR': {d: 0.0118},
          'EUR/USD': {d: 1.10},
        },
      );
      // GBP -> EUR via stored GBp/EUR must be 1.18 (NOT 0.0118!)
      final gbpEur = client.getExchangeRateInfo('GBP', 'EUR', d);
      expect(gbpEur.isFallback, isFalse);
      expect(gbpEur.rate, closeTo(1.18, 1e-9));

      // GBp -> EUR must be 0.0118
      final gbpMinorEur = client.getExchangeRateInfo('GBp', 'EUR', d);
      expect(gbpMinorEur.isFallback, isFalse);
      expect(gbpMinorEur.rate, closeTo(0.0118, 1e-9));

      // 2-hop triangulation GBP -> EUR -> USD via GBp/EUR and EUR/USD = 1.18 * 1.10 = 1.298
      final gbpUsd = client.getExchangeRateInfo('GBP', 'USD', d);
      expect(gbpUsd.isFallback, isFalse);
      expect(gbpUsd.rate, closeTo(1.298, 1e-9));

      // Inverse stored pair EUR/GBp = 84.7457627119 => 1 GBP = 1.18 EUR
      final invClient = PortfolioClient(
        baseCurrency: 'USD',
        exchangeRates: {
          'EUR/GBp': {d: 100.0 / 1.18},
          'EUR/USD': {d: 1.10},
        },
      );
      expect(invClient.getExchangeRateInfo('GBP', 'EUR', d).rate, closeTo(1.18, 1e-6));
      expect(invClient.getExchangeRateInfo('GBP', 'USD', d).rate, closeTo(1.298, 1e-6));
    });

    test('AppFormatters.currencySymbol & currency never format GBp pence with £ symbol', () {
      expect(AppFormatters.currencySymbol('GBp'), 'GBp');
      expect(AppFormatters.currencySymbol('GBX'), 'GBX');
      expect(AppFormatters.currencySymbol('USc'), 'USc');
      expect(AppFormatters.currencySymbol('EUc'), 'EUc');
      expect(AppFormatters.currencySymbol('ZAc'), 'ZAc');
      expect(AppFormatters.currencySymbol('GBP'), '£');
      expect(AppFormatters.currencySymbol('gbp'), '£');

      final formatted = AppFormatters.currency(1500.0, currencyCode: 'GBp', locale: 'en_US');
      expect(formatted, isNot(contains('£')));
      expect(formatted, contains('GBp'));
    });

    test('PortfolioClient.normalizeCurrencyCode preserves minor-unit casing and uppercases major ISO codes', () {
      expect(PortfolioClient.normalizeCurrencyCode('GBp'), 'GBp');
      expect(PortfolioClient.normalizeCurrencyCode(' GBp '), 'GBp');
      expect(PortfolioClient.normalizeCurrencyCode('USc'), 'USc');
      expect(PortfolioClient.normalizeCurrencyCode('EUc'), 'EUc');
      expect(PortfolioClient.normalizeCurrencyCode('ZAc'), 'ZAc');
      expect(PortfolioClient.normalizeCurrencyCode('gbp'), 'GBP');
      expect(PortfolioClient.normalizeCurrencyCode('eur'), 'EUR');
      expect(PortfolioClient.normalizeCurrencyCode('gbx'), 'GBX');
      expect(PortfolioClient.normalizeCurrencyCode('  ', fallback: 'EUR'), 'EUR');
    });

    test('Security chart trade marker scales GBP trades onto GBp price curve (150.0, not 1.50)', () {
      final secGbpMinor = Security(name: 'LSE Stock', currencyCode: 'GBp');
      final ptxMajor = PortfolioTransaction(
        date: DateTime(2026, 6, 1),
        currencyCode: 'GBP',
        amountRaw: PpScale.doubleToAmount(15.0), // 10 shares @ £1.50 = £15.00
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.buy,
        securityUuid: secGbpMinor.uuid,
      );
      final utxMajor = UnifiedTransaction(
        id: ptxMajor.uuid,
        date: ptxMajor.date,
        title: secGbpMinor.name,
        typeLabelKey: 'BUY',
        amountNative: 15.0,
        currencyCode: 'GBP',
        amountBase: 15.0,
        shares: 10.0,
        fees: 0.0,
        taxes: 0.0,
        isPositiveCashflow: false,
        security: secGbpMinor,
        portfolioTx: ptxMajor,
      );

      // £1.50 trade on a GBp curve MUST plot at 150.0 GBp (NOT 1.50!)
      final yOnGbpMinor = SecurityDetailScreen.resolveMarkerUnitPriceForTest(
        utxMajor,
        'GBp',
        152.0,
      );
      expect(yOnGbpMinor, closeTo(150.0, 1e-6));

      // 150 GBp trade on a GBP curve MUST plot at 1.50 GBP (NOT 150.0!)
      final ptxMinor = PortfolioTransaction(
        date: DateTime(2026, 6, 1),
        currencyCode: 'GBp',
        amountRaw: PpScale.doubleToAmount(1500.0), // 10 shares @ 150 GBp
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.buy,
        securityUuid: secGbpMinor.uuid,
      );
      final utxMinor = UnifiedTransaction(
        id: ptxMinor.uuid,
        date: ptxMinor.date,
        title: secGbpMinor.name,
        typeLabelKey: 'BUY',
        amountNative: 1500.0,
        currencyCode: 'GBp',
        amountBase: 15.0,
        shares: 10.0,
        fees: 0.0,
        taxes: 0.0,
        isPositiveCashflow: false,
        security: secGbpMinor,
        portfolioTx: ptxMinor,
      );
      expect(
        SecurityDetailScreen.resolveMarkerUnitPriceForTest(utxMinor, 'GBP', 1.52),
        closeTo(1.50, 1e-6),
      );
      expect(
        SecurityDetailScreen.resolveMarkerUnitPriceForTest(utxMinor, 'GBp', 152.0),
        closeTo(150.0, 1e-6),
      );

      // GROSS_VALUE forex unit in GBP on a EUR transaction plots at 150.0 GBp
      final ptxFx = PortfolioTransaction(
        date: DateTime(2026, 6, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(18.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.buy,
        securityUuid: secGbpMinor.uuid,
        units: [
          TransactionUnit(
            type: TransactionUnitType.grossValue,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(18.0),
            forexCurrencyCode: 'GBP',
            forexAmountRaw: PpScale.doubleToAmount(15.0),
          ),
        ],
      );
      final utxFx = UnifiedTransaction(
        id: ptxFx.uuid,
        date: ptxFx.date,
        title: secGbpMinor.name,
        typeLabelKey: 'BUY',
        amountNative: 18.0,
        currencyCode: 'EUR',
        amountBase: 18.0,
        shares: 10.0,
        fees: 0.0,
        taxes: 0.0,
        isPositiveCashflow: false,
        security: secGbpMinor,
        portfolioTx: ptxFx,
      );
      expect(
        SecurityDetailScreen.resolveMarkerUnitPriceForTest(utxFx, 'GBp', 152.0),
        closeTo(150.0, 1e-6),
      );
    });

    testWidgets('Security editor and Account editor preserve GBp/USc/EUc on Save', (tester) async {
      final sec = Security(name: 'Vodafone', currencyCode: 'GBp', feed: 'YAHOO');
      final acc = Account(name: 'LSE Pence Cash', currencyCode: 'GBp');
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
      );

      final controller = PortfolioController(
        storage: PortfolioStorageRepository(),
        initialState: PortfolioState(client: client),
        autoInit: false,
      );

      final container = ProviderContainer(
        overrides: [
          portfolioProvider.overrideWith((_) => controller),
          portfolioCrudProvider.overrideWithValue(
            PortfolioCrudService((
              mutator, {
              bool persist = true,
              bool syncBackgroundAlerts = false,
              bool requestNotificationPermission = false,
            }) async {
              mutator(client);
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      // 1. Open Security Editor for GBp security, tap Save without changing currency
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => ElevatedButton(
                    onPressed: () =>
                        showSecurityEditorDialog(context, ref, securityUuid: sec.uuid),
                    child: const Text('EditSec'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('EditSec'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(client.findSecurityByUuid(sec.uuid)!.currencyCode, 'GBp');

      // 2. Open Account Editor for GBp account, tap Save without changing currency
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const AccountsAndPlansScreen(initialTab: 0),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('LSE Pence Cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(client.findAccountByUuid(acc.uuid)!.currencyCode, 'GBp');
    });
  });

  group('2.4 Protobuf PDecimalValue Overflow, High-Scale, Tiny-Rate & Non-Finite Guards', () {
    test('Decodes Java BigDecimal scale=19, scale=34 (DECIMAL128), scale=64, and scale=400 without int64 wrap', () {
      // scale = 19 (used to wrap math.pow(10, 19) to -8446744073709551616!)
      final wire19 = _buildRawPDecimalValue(
        scale: 19,
        unscaled: BigInt.parse('11850000000000000000'),
      );
      expect(PortfolioProtobufCodec.decodeDecimalValue(wire19), closeTo(1.185, 1e-12));

      // scale = 34 (Java MathContext.DECIMAL128)
      final wire34 = _buildRawPDecimalValue(
        scale: 34,
        unscaled: BigInt.parse('10875432100000000000000000000000000'),
      );
      expect(PortfolioProtobufCodec.decodeDecimalValue(wire34), closeTo(1.08754321, 1e-12));

      // scale = 64 (used to wrap math.pow(10, 64) to 0 -> Infinity/NaN!)
      final wire64 = _buildRawPDecimalValue(
        scale: 64,
        unscaled: BigInt.from(10).pow(64),
      );
      expect(PortfolioProtobufCodec.decodeDecimalValue(wire64), closeTo(1.0, 1e-12));

      // scale = 400 with unscaled = 10^400 (double division would be Infinity/Infinity = NaN!)
      final wire400 = _buildRawPDecimalValue(
        scale: 400,
        unscaled: BigInt.from(10).pow(400),
      );
      expect(PortfolioProtobufCodec.decodeDecimalValue(wire400), closeTo(1.0, 1e-12));

      // Extreme positive scale underflowing below subnormal double -> clean 0.0
      final wireUnderflow = _buildRawPDecimalValue(
        scale: 1000,
        unscaled: BigInt.one,
      );
      expect(PortfolioProtobufCodec.decodeDecimalValue(wireUnderflow), 0.0);

      // Extreme value overflowing finite double -> null (never Infinity)
      final wireOverflow = _buildRawPDecimalValue(
        scale: 0,
        unscaled: BigInt.from(10).pow(400),
      );
      expect(PortfolioProtobufCodec.decodeDecimalValue(wireOverflow), isNull);
    });

    test('Encodes non-finite values safely without UnsupportedError, huge values > 9.22e10, and tiny rates < 5e-9', () {
      // Non-finite must not throw UnsupportedError and decodes to null
      for (final bad in [double.nan, double.infinity, double.negativeInfinity]) {
        final wire = PortfolioProtobufCodec.encodeDecimalValue(bad);
        expect(PortfolioProtobufCodec.decodeDecimalValue(wire), isNull);
      }

      // Huge values (> int64 / 1e8 ≈ 9.22e10) and tiny rates (< 5e-9) round-trip accurately
      const extremes = [
        1e-15,
        3.5e-12,
        1e-10,
        4.9e-9,
        1.08754321,
        1e11,
        9.87654321e15,
        -1.23456789e20,
        1e100,
      ];
      for (final v in extremes) {
        final wire = PortfolioProtobufCodec.encodeDecimalValue(v);
        final decoded = PortfolioProtobufCodec.decodeDecimalValue(wire);
        expect(decoded, isNotNull, reason: 'Failed to decode $v');
        expect(decoded!, closeTo(v, v.abs() * 1e-12), reason: 'Round-trip mismatch for $v');
      }

      // Full PClient encode/decode preserves tiny exchangeRate and skips NaN/Infinity without throwing
      final acc = Account(
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.deposit,
            units: [
              TransactionUnit(
                type: TransactionUnitType.grossValue,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(100.0),
                forexCurrencyCode: 'BTC',
                forexAmountRaw: PpScale.doubleToAmount(1.0),
                exchangeRate: 1e-10,
              ),
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(1.0),
                exchangeRate: double.nan,
              ),
            ],
          ),
        ],
      );
      final encoded = PortfolioProtobufCodec.encode(
        PortfolioClient(baseCurrency: 'EUR', accounts: [acc]),
      );
      final decoded = PortfolioProtobufCodec.decode(encoded);
      final units = decoded.accounts.single.transactions.single.units;
      expect(units[0].exchangeRate, closeTo(1e-10, 1e-22));
      expect(units[1].exchangeRate, isNull);
    });
  });
}
