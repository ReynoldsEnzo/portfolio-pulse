import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_diff_engine.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';

PortfolioClient _makeBaseClient() {
  final secWorld = Security(
    uuid: 'sec-world',
    name: 'MSCI World ETF',
    currencyCode: 'EUR',
    tickerSymbol: 'IWDA.AS',
    isin: 'IE00B4L5Y983',
    feed: 'YAHOO',
    prices: [
      SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 100.0),
      SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 110.0),
    ],
    latest: LatestSecurityPrice(
      date: DateTime(2025, 6, 1),
      valueRaw: PpScale.doubleToPrice(110.0),
    ),
  );
  final secApple = Security(
    uuid: 'sec-aapl',
    name: 'Apple Inc.',
    currencyCode: 'USD',
    tickerSymbol: 'AAPL',
    isin: 'US0378331005',
    feed: 'YAHOO',
    prices: [
      SecurityPrice.fromDouble(date: DateTime(2025, 1, 10), price: 200.0),
      SecurityPrice.fromDouble(date: DateTime(2025, 6, 1), price: 220.0),
    ],
    latest: LatestSecurityPrice(
      date: DateTime(2025, 6, 1),
      valueRaw: PpScale.doubleToPrice(220.0),
    ),
  );

  final accEur = Account(
    uuid: 'acc-eur',
    name: 'EUR Cash',
    currencyCode: 'EUR',
    transactions: [
      AccountTransaction(
        uuid: 'tx-acc-1',
        date: DateTime(2025, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(5000.0),
        type: AccountTransactionType.deposit,
        note: 'Initial funding',
      ),
      AccountTransaction(
        uuid: 'tx-acc-2',
        date: DateTime(2025, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1005.0),
        type: AccountTransactionType.buy,
        securityUuid: 'sec-world',
      ),
    ],
  );

  final portMain = Portfolio(
    uuid: 'port-main',
    name: 'Main Depot',
    referenceAccountUuid: 'acc-eur',
    transactions: [
      PortfolioTransaction(
        uuid: 'tx-port-1',
        date: DateTime(2025, 1, 10),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(1005.0),
        sharesRaw: PpScale.doubleToShares(10.0),
        type: PortfolioTransactionType.buy,
        securityUuid: 'sec-world',
        units: [
          TransactionUnit(
            type: TransactionUnitType.fee,
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(5.0),
          ),
        ],
        note: 'First buy',
      ),
    ],
  );

  final plan = InvestmentPlan(
    name: 'Monthly World DCA',
    securityUuid: 'sec-world',
    portfolioUuid: 'port-main',
    accountUuid: 'acc-eur',
    autoGenerate: false,
    startDate: DateTime(2025, 2, 1),
    intervalMonths: 1,
    amountRaw: PpScale.doubleToAmount(500.0),
    feesRaw: PpScale.doubleToAmount(1.50),
  );

  final watchlist = Watchlist(
    name: 'Core ETFs',
    securityUuids: ['sec-world'],
  );

  return PortfolioClient(
    baseCurrency: 'EUR',
    securities: [secWorld, secApple],
    accounts: [accEur],
    portfolios: [portMain],
    plans: [plan],
    watchlists: [watchlist],
    exchangeRates: {
      'USD/EUR': {
        DateTime(2025, 1, 1): 0.90,
        DateTime(2025, 6, 1): 0.90,
      },
    },
  );
}

void main() {
  final asOf = DateTime(2025, 6, 15);

  group('PortfolioDiffEngine', () {
    test('identical portfolios produce an empty diff with zero wealth delta', () {
      final local = _makeBaseClient();
      final remote = _makeBaseClient();

      final summary = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      expect(summary.isEmpty, isTrue);
      expect(summary.hasChanges, isFalse);
      expect(summary.totalChanges, 0);
      expect(summary.accounts, isEmpty);
      expect(summary.portfolios, isEmpty);
      expect(summary.securities, isEmpty);
      expect(summary.transactions, isEmpty);
      expect(summary.plans, isEmpty);
      expect(summary.watchlists, isEmpty);
      expect(summary.baseCurrencyChanged, isFalse);
      expect(summary.netWealthDeltaBase, 0.0);
      expect(summary.localTotalWealthBase, closeTo(summary.remoteTotalWealthBase, 1e-6));
    });

    test('ignores pure sidecar live-quote noise in securities and net wealth delta', () {
      final local = _makeBaseClient();
      final remote = _makeBaseClient();

      // Apply transient sidecar live quotes ONLY on local (as happens on mobile quote refresh
      // when persistQuotesToFile is false).
      local.securities.first.applyCachedPricesBatch(
        {
          DateTime(2025, 6, 2): 125.0,
          DateTime(2025, 6, 10): 140.0,
        },
        updateLatestFromNewest: true,
      );
      local.securities.first.applyCachedLatestPrice(DateTime(2025, 6, 12), 145.5);

      expect(local.securities.first.hasCachedQuotes, isTrue);
      expect(local.securities.first.latestPrice, closeTo(145.5, 1e-6));
      expect(remote.securities.first.latestPrice, closeTo(110.0, 1e-6));

      final summary = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      expect(summary.isEmpty, isTrue);
      expect(summary.securities, isEmpty);
      expect(summary.netWealthDeltaBase, 0.0);
    });

    test('detects material persisted price changes on securities', () {
      final local = _makeBaseClient();
      final remote = _makeBaseClient();

      local.securities.first.upsertPrice(DateTime(2025, 6, 10), 130.0);

      final summary = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      expect(summary.securities, hasLength(1));
      final secDiff = summary.securities.single;
      expect(secDiff.kind, DiffChangeKind.modified);
      expect(secDiff.changedFields, contains(SecurityDiffField.persistedPrices));
      expect(secDiff.localPersistedLatestPrice, closeTo(130.0, 1e-6));
      expect(secDiff.remotePersistedLatestPrice, closeTo(110.0, 1e-6));
      // 10 shares * (130 - 110) = +200 EUR wealth delta
      expect(summary.netWealthDeltaBase, closeTo(200.0, 1e-6));
    });

    test('detects added, removed, renamed accounts and cash balance deltas', () {
      final local = _makeBaseClient();
      final remote = _makeBaseClient();

      // Rename existing account on local & add a deposit
      local.accounts.first.name = 'EUR Checking (Renamed)';
      local.accounts.first.transactions.add(
        AccountTransaction(
          uuid: 'tx-acc-local-bonus',
          date: DateTime(2025, 5, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(750.0),
          type: AccountTransactionType.deposit,
        ),
      );
      // Add local-only account
      local.accounts.add(
        Account(
          uuid: 'acc-local-only',
          name: 'Savings Local',
          currencyCode: 'EUR',
          transactions: [
            AccountTransaction(
              uuid: 'tx-acc-loc-only',
              date: DateTime(2025, 4, 1),
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(250.0),
              type: AccountTransactionType.deposit,
            ),
          ],
        ),
      );
      // Add remote-only account
      remote.accounts.add(
        Account(
          uuid: 'acc-remote-only',
          name: 'PC Broker Cash',
          currencyCode: 'EUR',
          transactions: [
            AccountTransaction(
              uuid: 'tx-acc-rem-only',
              date: DateTime(2025, 4, 2),
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(400.0),
              type: AccountTransactionType.deposit,
            ),
          ],
        ),
      );

      final summary = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      expect(summary.accounts, hasLength(3));
      final modifiedAcc = summary.accounts.firstWhere((a) => a.uuid == 'acc-eur');
      expect(modifiedAcc.kind, DiffChangeKind.modified);
      expect(modifiedAcc.localName, 'EUR Checking (Renamed)');
      expect(modifiedAcc.remoteName, 'EUR Cash');
      expect(
        modifiedAcc.changedFields,
        containsAll([AccountDiffField.name, AccountDiffField.cashBalance]),
      );
      expect(modifiedAcc.balanceDeltaNative, closeTo(750.0, 1e-6));
      expect(modifiedAcc.balanceDeltaBase, closeTo(750.0, 1e-6));

      final localAcc = summary.accounts.firstWhere((a) => a.uuid == 'acc-local-only');
      expect(localAcc.kind, DiffChangeKind.localOnly);
      expect(localAcc.balanceDeltaBase, closeTo(250.0, 1e-6));

      final remoteAcc = summary.accounts.firstWhere((a) => a.uuid == 'acc-remote-only');
      expect(remoteAcc.kind, DiffChangeKind.remoteOnly);
      expect(remoteAcc.balanceDeltaBase, closeTo(-400.0, 1e-6));

      // Net wealth delta: +750 + 250 - 400 = +600 EUR
      expect(summary.netWealthDeltaBase, closeTo(600.0, 1e-6));
    });

    test('detects added, removed, renamed portfolios and metadata changes on securities', () {
      final local = _makeBaseClient();
      final remote = _makeBaseClient();

      // Portfolios: rename main, add local-only, add remote-only
      local.portfolios.first.name = 'PEA Principal';
      local.portfolios.add(Portfolio(uuid: 'port-local', name: 'Crypto Wallet'));
      remote.portfolios.add(Portfolio(uuid: 'port-remote', name: 'PC CTO'));

      // Securities: modify metadata on Apple, add local-only, add remote-only
      final localApple = local.findSecurityByUuid('sec-aapl')!;
      localApple.tickerSymbol = 'APC.DE';
      localApple.feed = 'MANUAL';
      localApple.isin = 'US0378331009';
      localApple.isRetired = true;
      localApple.feedUrl = 'https://secret-user:secret-pass@quotes.example.com/?apiKey=TOPSECRET';

      local.securities.add(
        Security(uuid: 'sec-local', name: 'Local Bond ETF', tickerSymbol: 'AGGH.AS'),
      );
      remote.securities.add(
        Security(uuid: 'sec-remote', name: 'Remote Gold ETC', tickerSymbol: 'SGLD.L'),
      );

      final summary = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      expect(summary.portfolios, hasLength(3));
      final modPort = summary.portfolios.firstWhere((p) => p.uuid == 'port-main');
      expect(modPort.kind, DiffChangeKind.modified);
      expect(modPort.changedFields, contains(PortfolioDiffField.name));
      expect(modPort.localName, 'PEA Principal');
      expect(modPort.remoteName, 'Main Depot');

      expect(summary.securities, hasLength(3));
      final modSec = summary.securities.firstWhere((s) => s.uuid == 'sec-aapl');
      expect(modSec.kind, DiffChangeKind.modified);
      expect(
        modSec.changedFields,
        containsAll([
          SecurityDiffField.ticker,
          SecurityDiffField.feed,
          SecurityDiffField.isin,
          SecurityDiffField.retired,
        ]),
      );
      expect(modSec.localTicker, 'APC.DE');
      expect(modSec.remoteTicker, 'AAPL');
      expect(modSec.localFeed, 'MANUAL');
      expect(modSec.remoteFeed, 'YAHOO');
      expect(modSec.localRetired, isTrue);
      expect(modSec.remoteRetired, isFalse);
    });

    test('matches transactions by UUID across portfolios & accounts, detects all field edits, sorts newest-first', () {
      final local = _makeBaseClient();
      final remote = _makeBaseClient();

      // Modify existing portfolio tx (tx-port-1) on local: date, shares, amount, fees, taxes, note
      final lPortTx = local.portfolios.first.transactions.first;
      lPortTx.date = DateTime(2025, 1, 12);
      lPortTx.sharesRaw = PpScale.doubleToShares(12.0);
      lPortTx.amountRaw = PpScale.doubleToAmount(1215.0);
      lPortTx.units.clear();
      lPortTx.units.addAll([
        TransactionUnit(
          type: TransactionUnitType.fee,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(10.0),
        ),
        TransactionUnit(
          type: TransactionUnitType.tax,
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(5.0),
        ),
      ]);
      lPortTx.note = 'Updated buy note';

      // Modify existing account tx (tx-acc-1) on remote: type & note
      final rAccTx = remote.accounts.first.transactions.first;
      rAccTx.note = 'PC edited funding note';

      // Add a newer local-only portfolio tx (2025-05-20)
      local.portfolios.first.transactions.add(
        PortfolioTransaction(
          uuid: 'tx-port-local-new',
          date: DateTime(2025, 5, 20),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(550.0),
          sharesRaw: PpScale.doubleToShares(5.0),
          type: PortfolioTransactionType.buy,
          securityUuid: 'sec-world',
          source: '/home/secret/broker_statement.pdf',
        ),
      );

      // Add an even newer remote-only account dividend (2025-06-05)
      remote.accounts.first.transactions.add(
        AccountTransaction(
          uuid: 'tx-acc-remote-div',
          date: DateTime(2025, 6, 5),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(42.50),
          type: AccountTransactionType.dividends,
          securityUuid: 'sec-world',
          note: 'Q2 Dividend',
        ),
      );

      final summary = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      expect(summary.transactions, hasLength(4));
      expect(summary.localOnlyTransactionCount, 1);
      expect(summary.remoteOnlyTransactionCount, 1);
      expect(summary.modifiedTransactionCount, 2);

      // Strictly sorted newest-first!
      expect(
        summary.transactions.map((t) => t.uuid).toList(),
        ['tx-acc-remote-div', 'tx-port-local-new', 'tx-port-1', 'tx-acc-1'],
      );

      final modPortTx = summary.transactions.firstWhere((t) => t.uuid == 'tx-port-1');
      expect(modPortTx.scope, TransactionDiffScope.portfolio);
      expect(modPortTx.kind, DiffChangeKind.modified);
      expect(
        modPortTx.changedFields,
        containsAll([
          TransactionDiffField.date,
          TransactionDiffField.shares,
          TransactionDiffField.amount,
          TransactionDiffField.fees,
          TransactionDiffField.taxes,
          TransactionDiffField.note,
        ]),
      );
      expect(modPortTx.local!.shares, closeTo(12.0, 1e-6));
      expect(modPortTx.remote!.shares, closeTo(10.0, 1e-6));
      expect(modPortTx.local!.fees, closeTo(10.0, 1e-6));
      expect(modPortTx.remote!.fees, closeTo(5.0, 1e-6));
      expect(modPortTx.local!.taxes, closeTo(5.0, 1e-6));
      expect(modPortTx.remote!.taxes, closeTo(0.0, 1e-6));
    });

    test('matches investment plans and watchlists across independent XML decodes (rotated internalIds)', () {
      final base = _makeBaseClient();
      final bytes = PortfolioXmlCodec.encodeBytes(base, format: PortfolioFileFormat.zip);

      final local = PortfolioXmlCodec.decodeBytes(bytes).client;
      final remote = PortfolioXmlCodec.decodeBytes(bytes).client;

      // Fresh decodes have brand-new internalIds for plans and watchlists
      expect(local.plans.first.internalId, isNot(remote.plans.first.internalId));
      expect(local.watchlists.first.internalId, isNot(remote.watchlists.first.internalId));

      // Identical content must yield ZERO diffs despite rotated internalIds!
      final identicalDiff = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );
      expect(identicalDiff.isEmpty, isTrue);

      // Now modify existing plan, add local plan, remove remote plan
      local.plans.first.amountRaw = PpScale.doubleToAmount(750.0);
      local.plans.first.intervalMonths = 2;
      local.plans.add(
        InvestmentPlan(
          name: 'Local Tech DCA',
          securityUuid: 'sec-aapl',
          portfolioUuid: 'port-main',
          accountUuid: 'acc-eur',
          startDate: DateTime(2025, 3, 1),
          amountRaw: PpScale.doubleToAmount(200.0),
        ),
      );
      remote.plans.add(
        InvestmentPlan(
          name: 'Remote Bond DCA',
          securityUuid: 'sec-world',
          portfolioUuid: 'port-main',
          accountUuid: 'acc-eur',
          startDate: DateTime(2025, 3, 1),
          amountRaw: PpScale.doubleToAmount(300.0),
        ),
      );

      // Modify watchlist securities + add local & remote watchlists
      local.watchlists.first.securityUuids.add('sec-aapl');
      local.watchlists.add(Watchlist(name: 'Mobile Ideas', securityUuids: ['sec-aapl']));
      remote.watchlists.add(Watchlist(name: 'Desktop Ideas', securityUuids: ['sec-world']));

      final diff = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      expect(diff.plans, hasLength(3));
      final modPlan = diff.plans.firstWhere((p) => p.kind == DiffChangeKind.modified);
      expect(modPlan.localName, 'Monthly World DCA');
      expect(
        modPlan.changedFields,
        containsAll([InvestmentPlanDiffField.amount, InvestmentPlanDiffField.intervalMonths]),
      );
      expect(modPlan.localAmount, closeTo(750.0, 1e-6));
      expect(modPlan.remoteAmount, closeTo(500.0, 1e-6));

      expect(diff.watchlists, hasLength(3));
      final modWl = diff.watchlists.firstWhere((w) => w.kind == DiffChangeKind.modified);
      expect(modWl.displayName, 'Core ETFs');
      expect(modWl.changedFields, contains(WatchlistDiffField.securities));
      expect(modWl.localOnlySecurityNames, ['Apple Inc.']);
      expect(modWl.remoteOnlySecurityNames, isEmpty);
    });

    test('computes cross-currency account & net wealth deltas accurately in base currency', () {
      final local = _makeBaseClient();
      final remote = _makeBaseClient();

      // Add a USD account in both with different balances ($1,000 local vs $1,500 remote)
      // Stored FX rate USD/EUR = 0.90 -> local = 900 EUR, remote = 1350 EUR -> delta = -450 EUR
      local.accounts.add(
        Account(
          uuid: 'acc-usd',
          name: 'USD Brokerage',
          currencyCode: 'USD',
          transactions: [
            AccountTransaction(
              uuid: 'tx-usd-1',
              date: DateTime(2025, 2, 1),
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(1000.0),
              type: AccountTransactionType.deposit,
            ),
          ],
        ),
      );
      remote.accounts.add(
        Account(
          uuid: 'acc-usd',
          name: 'USD Brokerage',
          currencyCode: 'USD',
          transactions: [
            AccountTransaction(
              uuid: 'tx-usd-1',
              date: DateTime(2025, 2, 1),
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(1000.0),
              type: AccountTransactionType.deposit,
            ),
            AccountTransaction(
              uuid: 'tx-usd-2',
              date: DateTime(2025, 3, 1),
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(500.0),
              type: AccountTransactionType.deposit,
            ),
          ],
        ),
      );
      // Also clear remote FX rates to verify shared FX fallback prevents phantom FX mismatch
      remote.clearExchangeRates();

      final summary = PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOf,
      );

      final usdAccDiff = summary.accounts.singleWhere((a) => a.uuid == 'acc-usd');
      expect(usdAccDiff.balanceDeltaNative, closeTo(-500.0, 1e-6));
      expect(usdAccDiff.balanceDeltaBase, closeTo(-450.0, 1e-6));
      expect(summary.netWealthDeltaBase, closeTo(-450.0, 1e-6));
    });

    test('handles 2,000 transactions smoothly in O(N) and runs safely inside Isolate.run', () async {
      PortfolioClient buildLarge(int seedOffset) {
        final sec = Security(
          uuid: 'sec-big',
          name: 'Global Index',
          currencyCode: 'EUR',
          prices: [SecurityPrice.fromDouble(date: DateTime(2020, 1, 1), price: 100.0)],
        );
        final acc = Account(uuid: 'acc-big', name: 'Main Cash', currencyCode: 'EUR');
        final port = Portfolio(
          uuid: 'port-big',
          name: 'Main Depot',
          referenceAccountUuid: 'acc-big',
        );
        final start = DateTime(2020, 1, 1);
        for (int i = 0; i < 1000; i++) {
          final dt = start.add(Duration(days: i));
          acc.transactions.add(
            AccountTransaction(
              uuid: 'acc-tx-$i',
              date: dt,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(100.0),
              type: AccountTransactionType.deposit,
            ),
          );
          port.transactions.add(
            PortfolioTransaction(
              uuid: 'port-tx-$i',
              date: dt,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(100.0),
              sharesRaw: PpScale.doubleToShares(1.0),
              type: PortfolioTransactionType.buy,
              securityUuid: 'sec-big',
            ),
          );
        }
        // Inject 5 unique transactions and 3 edits per side
        for (int k = 0; k < 5; k++) {
          port.transactions.add(
            PortfolioTransaction(
              uuid: 'port-extra-$seedOffset-$k',
              date: DateTime(2025, 1, 1 + k),
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(250.0),
              sharesRaw: PpScale.doubleToShares(2.5),
              type: PortfolioTransactionType.buy,
              securityUuid: 'sec-big',
            ),
          );
        }
        if (seedOffset == 1) {
          port.transactions[10].note = 'Local edit 1';
          port.transactions[500].amountRaw = PpScale.doubleToAmount(105.0);
          acc.transactions[999].note = 'Local edit 3';
        }
        return PortfolioClient(
          baseCurrency: 'EUR',
          securities: [sec],
          accounts: [acc],
          portfolios: [port],
        );
      }

      final local = buildLarge(1);
      final remote = buildLarge(2);

      final sw = Stopwatch()..start();
      final summary = await computePortfolioDiffInIsolate(
        local,
        remote,
        asOfDate: DateTime(2025, 6, 15),
      );
      sw.stop();

      expect(summary.localOnlyTransactionCount, 5);
      expect(summary.remoteOnlyTransactionCount, 5);
      expect(summary.modifiedTransactionCount, 3);
      // Verify newest-first ordering
      for (int i = 1; i < summary.transactions.length; i++) {
        expect(
          summary.transactions[i - 1].sortDate.isBefore(summary.transactions[i].sortDate),
          isFalse,
        );
      }
      // Generous upper bound for CI/sandboxed runners while ensuring O(N) performance
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });
  });
}
