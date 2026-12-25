import 'dart:math';
import '../models/portfolio_models.dart';

/// Generates a realistic multi-asset, multi-currency Portfolio Performance client
/// spanning ~3 years of DCA purchases, sales, dividends, interest, taxonomies,
/// watchlists, and investment plans — ideal for demos and round-trip testing.
class DemoPortfolioGenerator {
  static PortfolioClient generate({DateTime? referenceDate}) {
    final now = referenceDate ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = DateTime(today.year - 3, today.month, 1);

    final client = PortfolioClient(
      version: 66,
      baseCurrency: 'EUR',
    );

    // 1. Exchange rates USD/EUR
    final usdEur = <DateTime, double>{};
    var d = start;
    int dayIdx = 0;
    while (!d.isAfter(today)) {
      usdEur[d] = 0.915 + 0.035 * sin(dayIdx / 65.0);
      d = d.add(const Duration(days: 7));
      dayIdx += 7;
    }
    usdEur[today] = 0.92;
    client.setExchangeRateSeries('USD/EUR', usdEur);

    // 2. Securities with realistic 3-year price history
    final msciWorld = _buildSecurity(
      name: 'Amundi MSCI World UCITS ETF (CW8)',
      currency: 'EUR',
      isin: 'LU1681043599',
      ticker: 'CW8.PA',
      feed: 'YAHOO',
      start: start,
      end: today,
      startPrice: 385.0,
      annualDrift: 0.135,
      volatility: 0.14,
      seed: 101,
      note: 'Core PEA ETF — Exposition mondiale développée',
    );

    final sp500 = _buildSecurity(
      name: 'BNP Paribas Easy S&P 500 UCITS ETF',
      currency: 'EUR',
      isin: 'FR0011550185',
      ticker: 'ESE.PA',
      feed: 'YAHOO',
      start: start,
      end: today,
      startPrice: 17.5,
      annualDrift: 0.16,
      volatility: 0.16,
      seed: 202,
      note: 'ETF S&P 500 éligible PEA',
    );

    final lvmh = _buildSecurity(
      name: 'LVMH Moët Hennessy Louis Vuitton',
      currency: 'EUR',
      isin: 'FR0000121014',
      ticker: 'MC.PA',
      feed: 'YAHOO',
      start: start,
      end: today,
      startPrice: 710.0,
      annualDrift: 0.045,
      volatility: 0.24,
      seed: 303,
      note: 'Leader mondial du luxe — dividendes semestriels',
    );

    final airLiquide = _buildSecurity(
      name: 'Air Liquide S.A.',
      currency: 'EUR',
      isin: 'FR0000120073',
      ticker: 'AI.PA',
      feed: 'YAHOO',
      start: start,
      end: today,
      startPrice: 142.0,
      annualDrift: 0.105,
      volatility: 0.15,
      seed: 404,
      note: 'Actions nominatives administrées — prime fidélité +10%',
    );

    final apple = _buildSecurity(
      name: 'Apple Inc.',
      currency: 'USD',
      isin: 'US0378331005',
      ticker: 'AAPL',
      feed: 'YAHOO',
      start: start,
      end: today,
      startPrice: 155.0,
      annualDrift: 0.175,
      volatility: 0.22,
      seed: 505,
      note: 'Position US CTO — Dividendes trimestriels',
    );

    final euroBond = _buildSecurity(
      name: 'iShares Core Euro Govt Bond UCITS ETF',
      currency: 'EUR',
      isin: 'IE00B4WXJJ64',
      ticker: 'SEGA.AS',
      feed: 'YAHOO',
      start: start,
      end: today,
      startPrice: 108.0,
      annualDrift: 0.032,
      volatility: 0.055,
      seed: 606,
      note: 'Poche défensive obligations souveraines Zone Euro',
    );

    final bitcoin = _buildSecurity(
      name: 'Bitcoin',
      currency: 'EUR',
      isin: null,
      ticker: 'bitcoin',
      feed: 'COINGECKO',
      start: start,
      end: today,
      startPrice: 28500.0,
      annualDrift: 0.42,
      volatility: 0.48,
      seed: 707,
      note: 'Stockage à froid (Ledger)',
    );

    final nvidia = _buildSecurity(
      name: 'NVIDIA Corporation',
      currency: 'USD',
      isin: 'US67066G1040',
      ticker: 'NVDA',
      feed: 'YAHOO',
      start: start,
      end: today,
      startPrice: 45.0,
      annualDrift: 0.48,
      volatility: 0.40,
      seed: 808,
      note: 'Watchlist IA & Semi-conducteurs',
    );

    client.securities.addAll([
      msciWorld,
      sp500,
      lvmh,
      airLiquide,
      apple,
      euroBond,
      bitcoin,
      nvidia,
    ]);

    // 3. Watchlists
    client.watchlists.addAll([
      Watchlist(
        name: 'Tech & IA',
        securityUuids: [apple.uuid, nvidia.uuid],
      ),
      Watchlist(
        name: 'PEA Core',
        securityUuids: [msciWorld.uuid, sp500.uuid, airLiquide.uuid, lvmh.uuid],
      ),
    ]);

    // 4. Accounts & Portfolios
    final peaCash = Account(
      name: 'PEA Espèces (BoursoBank)',
      currencyCode: 'EUR',
      note: 'Compte espèces lié au PEA',
    );
    final ctoCashEur = Account(
      name: 'CTO Espèces EUR',
      currencyCode: 'EUR',
    );
    final ctoCashUsd = Account(
      name: 'CTO Espèces USD',
      currencyCode: 'USD',
    );
    final livretA = Account(
      name: 'Livret A (Épargne de précaution)',
      currencyCode: 'EUR',
      note: 'Taux réglementé',
    );
    client.accounts.addAll([peaCash, ctoCashEur, ctoCashUsd, livretA]);

    final peaPortfolio = Portfolio(
      name: 'PEA BoursoBank',
      referenceAccountUuid: peaCash.uuid,
      note: 'Enveloppe fiscale principale',
    );
    final ctoPortfolio = Portfolio(
      name: 'CTO Interactive Brokers',
      referenceAccountUuid: ctoCashEur.uuid,
    );
    final cryptoPortfolio = Portfolio(
      name: 'Crypto Ledger',
      referenceAccountUuid: ctoCashEur.uuid,
    );
    client.portfolios.addAll([peaPortfolio, ctoPortfolio, cryptoPortfolio]);

    // 5. Initial deposits
    _addAccountTx(
      peaCash,
      date: start,
      type: AccountTransactionType.deposit,
      amount: 18000.0,
      note: 'Apport initial PEA',
    );
    _addAccountTx(
      ctoCashEur,
      date: start,
      type: AccountTransactionType.deposit,
      amount: 10000.0,
      note: 'Apport initial CTO & Crypto',
    );
    _addAccountTx(
      ctoCashUsd,
      date: start,
      type: AccountTransactionType.deposit,
      amount: 5500.0,
      note: 'Apport initial USD',
    );
    _addAccountTx(
      livretA,
      date: start,
      type: AccountTransactionType.deposit,
      amount: 6000.0,
      note: 'Matelas de sécurité',
    );

    // 6. Initial lump-sum purchases
    _addBuySell(
      portfolio: peaPortfolio,
      account: peaCash,
      security: msciWorld,
      date: start.add(const Duration(days: 3)),
      shares: 24.0,
      fees: 4.50,
      isBuy: true,
      note: 'Achat initial MSCI World',
    );
    _addBuySell(
      portfolio: peaPortfolio,
      account: peaCash,
      security: sp500,
      date: start.add(const Duration(days: 5)),
      shares: 220.0,
      fees: 3.90,
      isBuy: true,
      note: 'Achat initial S&P 500',
    );
    _addBuySell(
      portfolio: peaPortfolio,
      account: peaCash,
      security: lvmh,
      date: start.add(const Duration(days: 10)),
      shares: 4.0,
      fees: 5.00,
      isBuy: true,
      note: 'Achat initial LVMH',
    );
    _addBuySell(
      portfolio: peaPortfolio,
      account: peaCash,
      security: airLiquide,
      date: start.add(const Duration(days: 12)),
      shares: 12.0,
      fees: 3.50,
      isBuy: true,
      note: 'Achat initial Air Liquide',
    );
    _addBuySell(
      portfolio: ctoPortfolio,
      account: ctoCashUsd,
      security: apple,
      date: start.add(const Duration(days: 14)),
      shares: 28.0,
      fees: 2.00,
      isBuy: true,
      note: 'Achat initial Apple',
    );
    _addBuySell(
      portfolio: ctoPortfolio,
      account: ctoCashEur,
      security: euroBond,
      date: start.add(const Duration(days: 16)),
      shares: 45.0,
      fees: 3.00,
      isBuy: true,
      note: 'Poche obligations',
    );
    _addBuySell(
      portfolio: cryptoPortfolio,
      account: ctoCashEur,
      security: bitcoin,
      date: start.add(const Duration(days: 18)),
      shares: 0.12,
      fees: 18.0,
      isBuy: true,
      note: 'Achat BTC initial',
    );

    // 7. Monthly DCA over 36 months + dividends + interest + 1 partial profit-taking sale
    final planTxUuids = <String>[];
    for (int m = 1; m <= 35; m++) {
      final txDate = DateTime(start.year, start.month + m, 5);
      if (txDate.isAfter(today)) break;

      // Monthly deposit & DCA on MSCI World
      _addAccountTx(
        peaCash,
        date: txDate,
        type: AccountTransactionType.deposit,
        amount: 600.0,
        note: 'Virement mensuel DCA',
      );
      final price = msciWorld.getPriceOn(txDate);
      if (price > 0) {
        final shares = (550.0 / price);
        final tx = _addBuySell(
          portfolio: peaPortfolio,
          account: peaCash,
          security: msciWorld,
          date: txDate.add(const Duration(days: 1)),
          shares: double.parse(shares.toStringAsFixed(4)),
          fees: 1.99,
          isBuy: true,
          note: 'Plan d\'épargne mensuel CW8',
        );
        planTxUuids.add(tx.uuid);
      }

      // Every 3 months: buy some Air Liquide or BTC
      if (m % 3 == 0) {
        _addAccountTx(
          ctoCashEur,
          date: txDate,
          type: AccountTransactionType.deposit,
          amount: 250.0,
          note: 'Virement trimestriel Crypto',
        );
        final btcPrice = bitcoin.getPriceOn(txDate);
        if (btcPrice > 0) {
          _addBuySell(
            portfolio: cryptoPortfolio,
            account: ctoCashEur,
            security: bitcoin,
            date: txDate.add(const Duration(days: 2)),
            shares: double.parse((200.0 / btcPrice).toStringAsFixed(6)),
            fees: 2.50,
            isBuy: true,
            note: 'DCA Bitcoin',
          );
        }
      }

      // Dividends: LVMH (May & Dec), Air Liquide (May), Apple (Feb, May, Aug, Nov)
      if (txDate.month == 5 || txDate.month == 12) {
        _addDividend(
          account: peaCash,
          security: lvmh,
          date: DateTime(txDate.year, txDate.month, 18),
          shares: 4.0,
          netAmount: txDate.month == 5 ? 30.0 : 22.0,
          tax: 0.0,
          note: 'Dividende LVMH',
        );
      }
      if (txDate.month == 5) {
        _addDividend(
          account: peaCash,
          security: airLiquide,
          date: DateTime(txDate.year, 5, 22),
          shares: 12.0,
          netAmount: 38.40,
          tax: 0.0,
          note: 'Dividende Air Liquide',
        );
      }
      if (txDate.month == 2 || txDate.month == 5 || txDate.month == 8 || txDate.month == 11) {
        _addDividend(
          account: ctoCashUsd,
          security: apple,
          date: DateTime(txDate.year, txDate.month, 15),
          shares: 28.0,
          netAmount: 21.84,
          tax: 3.85,
          note: 'Apple Quarterly Dividend',
        );
      }

      // Annual Livret A interest in December
      if (txDate.month == 12) {
        _addAccountTx(
          livretA,
          date: DateTime(txDate.year, 12, 31),
          type: AccountTransactionType.interest,
          amount: 180.0,
          note: 'Intérêts annuels Livret A',
        );
      }

      // One partial sale of Apple at month 22 to showcase realized FIFO gain
      if (m == 22) {
        _addBuySell(
          portfolio: ctoPortfolio,
          account: ctoCashUsd,
          security: apple,
          date: txDate.add(const Duration(days: 6)),
          shares: 6.0,
          fees: 1.50,
          taxes: 18.0,
          isBuy: false,
          note: 'Prise de bénéfices partielle AAPL',
        );
      }
    }

    // 8. Investment Plan
    client.plans.add(
      InvestmentPlan(
        name: 'DCA Mensuel MSCI World',
        note: 'Achat automatique le 6 de chaque mois sur PEA',
        securityUuid: msciWorld.uuid,
        portfolioUuid: peaPortfolio.uuid,
        accountUuid: peaCash.uuid,
        autoGenerate: false,
        startDate: start,
        intervalMonths: 1,
        amountRaw: PpScale.doubleToAmount(550.0),
        feesRaw: PpScale.doubleToAmount(1.99),
        transactionUuids: planTxUuids,
      ),
    );

    // 9. Taxonomies (Asset Allocation + Geography)
    final assetAllocation = Taxonomy(
      name: 'Classes d\'actifs',
      dimensions: ['Classe d\'actif'],
      root: Classification(
        name: 'Classes d\'actifs',
        weight: 10000,
        children: [
          Classification(
            name: 'Actions & ETF',
            colorHex: '#6366F1',
            weight: 7200, // 72%
            rank: 0,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: msciWorld.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: sp500.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: lvmh.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: airLiquide.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: apple.uuid,
              ),
            ],
          ),
          Classification(
            name: 'Obligations',
            colorHex: '#06B6D4',
            weight: 1000, // 10%
            rank: 1,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: euroBond.uuid,
              ),
            ],
          ),
          Classification(
            name: 'Cryptomonnaies',
            colorHex: '#F59E0B',
            weight: 800, // 8%
            rank: 2,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: bitcoin.uuid,
              ),
            ],
          ),
          Classification(
            name: 'Liquidités',
            colorHex: '#10B981',
            weight: 1000, // 10%
            rank: 3,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.account,
                vehicleUuid: peaCash.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.account,
                vehicleUuid: ctoCashEur.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.account,
                vehicleUuid: ctoCashUsd.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.account,
                vehicleUuid: livretA.uuid,
              ),
            ],
          ),
        ],
      ),
    );

    final geography = Taxonomy(
      name: 'Géographie',
      dimensions: ['Région'],
      root: Classification(
        name: 'Géographie',
        weight: 10000,
        children: [
          Classification(
            name: 'Monde (Développé)',
            colorHex: '#8B5CF6',
            weight: 5000,
            rank: 0,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: msciWorld.uuid,
              ),
            ],
          ),
          Classification(
            name: 'États-Unis',
            colorHex: '#3B82F6',
            weight: 2500,
            rank: 1,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: sp500.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: apple.uuid,
              ),
            ],
          ),
          Classification(
            name: 'Europe / France',
            colorHex: '#10B981',
            weight: 1700,
            rank: 2,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: lvmh.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: airLiquide.uuid,
              ),
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: euroBond.uuid,
              ),
            ],
          ),
          Classification(
            name: 'Décentralisé (Crypto)',
            colorHex: '#F97316',
            weight: 800,
            rank: 3,
            assignments: [
              ClassificationAssignment(
                vehicleType: InvestmentVehicleType.security,
                vehicleUuid: bitcoin.uuid,
              ),
            ],
          ),
        ],
      ),
    );

    client.taxonomies.addAll([assetAllocation, geography]);
    return client;
  }

  static Security _buildSecurity({
    required String name,
    required String currency,
    String? isin,
    String? ticker,
    String? feed,
    required DateTime start,
    required DateTime end,
    required double startPrice,
    required double annualDrift,
    required double volatility,
    required int seed,
    String? note,
  }) {
    final rng = Random(seed);
    final prices = <SecurityPrice>[];
    double price = startPrice;
    const dt = 3.0 / 365.0; // every 3 days for smooth charts & fast startup

    var d = start;
    while (!d.isAfter(end)) {
      prices.add(SecurityPrice.fromDouble(date: d, price: price));
      // Box-Muller normal
      final u1 = max(1e-6, rng.nextDouble());
      final u2 = rng.nextDouble();
      final z = sqrt(-2.0 * log(u1)) * cos(2.0 * pi * u2);
      final stepReturn = (annualDrift - 0.5 * volatility * volatility) * dt +
          volatility * sqrt(dt) * z;
      price = max(startPrice * 0.25, price * exp(stepReturn));
      d = d.add(const Duration(days: 3));
    }
    if (prices.isEmpty || prices.last.date.isBefore(end)) {
      prices.add(SecurityPrice.fromDouble(date: end, price: price));
    }

    final latest = LatestSecurityPrice(
      date: prices.last.date,
      valueRaw: prices.last.valueRaw,
    );

    return Security(
      name: name,
      currencyCode: currency,
      isin: isin,
      tickerSymbol: ticker,
      feed: feed,
      note: note,
      prices: prices,
      latest: latest,
      updatedAt: end,
    );
  }

  static AccountTransaction _addAccountTx(
    Account account, {
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? note,
  }) {
    final tx = AccountTransaction(
      date: date,
      currencyCode: account.currencyCode,
      amountRaw: PpScale.doubleToAmount(amount),
      type: type,
      note: note,
    );
    account.transactions.add(tx);
    return tx;
  }

  static PortfolioTransaction _addBuySell({
    required Portfolio portfolio,
    required Account account,
    required Security security,
    required DateTime date,
    required double shares,
    required bool isBuy,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
  }) {
    final unitPrice = security.getPriceOn(date);
    final gross = unitPrice * shares;
    final total = isBuy ? gross + fees + taxes : max(0.0, gross - fees - taxes);

    final units = <TransactionUnit>[];
    if (fees > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(fees),
      ));
    }
    if (taxes > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(taxes),
      ));
    }

    final pTx = PortfolioTransaction(
      date: date,
      currencyCode: account.currencyCode,
      amountRaw: PpScale.doubleToAmount(total),
      sharesRaw: PpScale.doubleToShares(shares),
      type: isBuy ? PortfolioTransactionType.buy : PortfolioTransactionType.sell,
      securityUuid: security.uuid,
      note: note,
      units: List.of(units),
    );
    final aTx = AccountTransaction(
      date: date,
      currencyCode: account.currencyCode,
      amountRaw: PpScale.doubleToAmount(total),
      sharesRaw: PpScale.doubleToShares(shares),
      type: isBuy ? AccountTransactionType.buy : AccountTransactionType.sell,
      securityUuid: security.uuid,
      note: note,
    );

    final cross = CrossEntryRef(
      type: CrossEntryType.buySell,
      portfolioUuid: portfolio.uuid,
      portfolioTransactionUuid: pTx.uuid,
      accountUuid: account.uuid,
      accountTransactionUuid: aTx.uuid,
    );
    pTx.crossEntry = cross;
    aTx.crossEntry = cross;

    portfolio.transactions.add(pTx);
    account.transactions.add(aTx);
    return pTx;
  }

  static void _addDividend({
    required Account account,
    required Security security,
    required DateTime date,
    required double shares,
    required double netAmount,
    double tax = 0.0,
    String? note,
  }) {
    final units = <TransactionUnit>[];
    if (tax > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(tax),
      ));
    }
    account.transactions.add(
      AccountTransaction(
        date: date,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(netAmount),
        sharesRaw: PpScale.doubleToShares(shares),
        type: AccountTransactionType.dividends,
        securityUuid: security.uuid,
        note: note,
        units: units,
      ),
    );
  }
}
