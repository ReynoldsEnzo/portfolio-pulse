import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';

void main() {
  group('BrokerPdfProfile Registry & False-Positive Protection', () {
    test('registers all 8 dedicated broker profiles in priority order with unique IDs', () {
      final ids = BrokerPdfImporter.profiles.map((p) => p.id).toList();
      expect(ids, [
        'trade_republic',
        'interactive_brokers',
        'degiro',
        'boursobank',
        'scalable_capital',
        'comdirect',
        'swissquote',
        'ing_de',
      ]);
      expect(ids.toSet().length, ids.length);
    });

    test('does not false-match ING (DE), DEGIRO, or Swissquote on security names or common words', () {
      const ingGroepOnFortuneo = '''
FORTUNEO BANQUE - AVIS D'OPÉRÉ
ACHAT AU COMPTANT
ING Groep N.V.
ISIN : NL0011821202
Date : 14/05/2025
Quantité : 100
Cours : 16,50 EUR
Frais de courtage : 3,90 EUR
Montant net à votre débit : 1 653,90 EUR
''';
      expect(BrokerPdfImporter.matchProfile(ingGroepOnFortuneo), isNull);
      final parsedIngStock = BrokerPdfImporter.parseStatementText(ingGroepOnFortuneo);
      expect(parsedIngStock.brokerName, 'Fortuneo');
      expect(parsedIngStock.brokerProfileId, 'generic');
      expect(parsedIngStock.isin, 'NL0011821202');

      const genericWordsEndingInIng = '''
Generic Bank Statement
Trading Clearing Holding Withholding Tax Summary
BUY
Apple Inc.
ISIN: US0378331005
Date: 2025-05-15
Shares: 5
Price: 200.00 USD
Net Amount: 1,000.00 USD
''';
      expect(BrokerPdfImporter.matchProfile(genericWordsEndingInIng), isNull);

      const flatexDegiroStockOnGeneric = '''
Bourse Direct - Avis d'exécution
ACHAT
flatexDEGIRO AG
ISIN : DE000FTG1111
Date : 15/05/2025
Quantité : 20
Cours : 14,50 EUR
Montant net : 291,90 EUR
''';
      expect(BrokerPdfImporter.matchProfile(flatexDegiroStockOnGeneric), isNull);

      const swissquoteStockOnGeneric = '''
Saxo Banque - Avis d'opéré
ACHAT
Swissquote Group Holding SA
ISIN : CH0010675863
Date : 15/05/2025
Quantité : 2
Cours : 320.00 CHF
Montant net : 645.00 CHF
''';
      expect(BrokerPdfImporter.matchProfile(swissquoteStockOnGeneric), isNull);
    });
  });

  group('1. Trade Republic Golden Fixtures', () {
    test('BUY tabular Wertpapierabrechnung (Stk. / Kurs / Betrag / Fremdkostenzuschlag)', () {
      const fixture = '''
Trade Republic Bank GmbH
Brunnenstraße 19-21, 10119 Berlin
WERTPAPIERABRECHNUNG
Market-Order Kauf
Ausführung am 15.05.2025 um 14:22:10 Uhr
POSITION                ANZAHL          KURS            BETRAG
Apple Inc.              2,5000 Stk.     180,00 EUR      450,00 EUR
ISIN: US0378331005
ABRECHNUNG
Fremdkostenzuschlag                                      -1,00 EUR
GESAMT                                                  -451,00 EUR
Handelsregister: Amtsgericht Charlottenburg HRB 244347 B
''';
      final txs = BrokerPdfImporter.parseAllTransactions(fixture);
      expect(txs, hasLength(1));
      final p = txs.single;
      expect(p.brokerProfileId, 'trade_republic');
      expect(p.brokerName, 'Trade Republic');
      expect(p.mode, ParsedBrokerMode.buy);
      expect(p.date, DateTime(2025, 5, 15));
      expect(p.isin, 'US0378331005');
      expect(p.shares, closeTo(2.5, 1e-6));
      expect(p.unitPrice, closeTo(180.0, 1e-4));
      expect(p.fees, closeTo(1.0, 1e-4));
      expect(p.taxes, closeTo(0.0, 1e-4));
      expect(p.totalAmount, closeTo(451.0, 1e-2));
      expect(p.grossAmount, closeTo(450.0, 1e-2));
      expect(p.currencyCode, 'EUR');
    });

    test('SELL with Kapitalertragsteuer, Solidaritätszuschlag, Kirchensteuer & fees', () {
      const fixture = '''
Trade Republic Bank GmbH
Wertpapierabrechnung
Limit-Order Verkauf
Ausführungstag: 20.06.2025
SAP SE
ISIN: DE0007164600
Stück: 10
Kurs: 210,50 EUR
Kurswert: 2.105,00 EUR
Fremdkostenzuschlag: -1,00 EUR
Kapitalertragsteuer: -125,00 EUR
Solidaritätszuschlag: -6,88 EUR
Kirchensteuer: -10,00 EUR
Gesamtbetrag: 1.962,12 EUR
''';
      final p = BrokerPdfImporter.parseStatementText(fixture);
      expect(p.brokerProfileId, 'trade_republic');
      expect(p.mode, ParsedBrokerMode.sell);
      expect(p.date, DateTime(2025, 6, 20));
      expect(p.isin, 'DE0007164600');
      expect(p.shares, closeTo(10.0, 1e-6));
      expect(p.unitPrice, closeTo(210.50, 1e-4));
      expect(p.fees, closeTo(1.0, 1e-4));
      expect(p.taxes, closeTo(141.88, 1e-2));
      expect(p.totalAmount, closeTo(1962.12, 1e-2));
      expect(p.currencyCode, 'EUR');
    });

    test('DIVIDEND multi-currency USD -> EUR with FX conversion and German named month date', () {
      const fixture = '''
Trade Republic Bank GmbH
Dividende - Ausschüttung
Apple Inc.
ISIN: US0378331005
Zahltag: 15. Mai 2025
Stück: 100
Bruttobetrag: 25,00 USD
Wechselkurs: 1,0850 EUR/USD
Quellensteuer: -3,75 USD
Gesamtbetrag: 19,59 EUR
''';
      final p = BrokerPdfImporter.parseStatementText(fixture);
      expect(p.brokerProfileId, 'trade_republic');
      expect(p.mode, ParsedBrokerMode.dividend);
      expect(p.date, DateTime(2025, 5, 15));
      expect(p.isin, 'US0378331005');
      expect(p.shares, closeTo(100.0, 1e-6));
      expect(p.currencyCode, 'EUR');
      expect(p.forexCurrencyCode, 'USD');
      expect(p.forexGrossAmount, closeTo(25.0, 1e-2));
      expect(p.fxRate, closeTo(1.085, 1e-4));
      expect(p.grossAmount, closeTo(25.0 / 1.085, 1e-2));
      expect(p.taxes, closeTo(3.75 / 1.085, 1e-2));
      expect(p.totalAmount, closeTo(19.59, 1e-2));
    });
  });

  group('2. Interactive Brokers (IBKR) Golden Fixtures', () {
    test('Multi-row tabular Activity Statement parses BUY and negative-qty SELL rows', () {
      const fixture = '''
Interactive Brokers Ireland Limited
Activity Statement - Trades
Symbol  ISIN          Date/Time            Qty   T. Price  Curr  Proceeds    Comm/Fee  Net Cash
AAPL    US0378331005  2025-05-15, 14:30:00  10   210.50    USD   -2,105.00   -1.00     -2,106.00 USD
MSFT    US5949181045  2025-05-16, 15:45:00  -5   420.00    USD    2,100.00   -1.25      2,098.75 USD
''';
      final txs = BrokerPdfImporter.parseAllTransactions(fixture);
      expect(txs, hasLength(2));

      expect(txs[0].brokerProfileId, 'interactive_brokers');
      expect(txs[0].mode, ParsedBrokerMode.buy);
      expect(txs[0].isin, 'US0378331005');
      expect(txs[0].date, DateTime(2025, 5, 15));
      expect(txs[0].shares, closeTo(10.0, 1e-6));
      expect(txs[0].unitPrice, closeTo(210.50, 1e-4));
      expect(txs[0].fees, closeTo(1.0, 1e-4));
      expect(txs[0].totalAmount, closeTo(2106.0, 1e-2));
      expect(txs[0].currencyCode, 'USD');

      expect(txs[1].brokerProfileId, 'interactive_brokers');
      expect(txs[1].mode, ParsedBrokerMode.sell);
      expect(txs[1].isin, 'US5949181045');
      expect(txs[1].date, DateTime(2025, 5, 16));
      expect(txs[1].shares, closeTo(5.0, 1e-6));
      expect(txs[1].unitPrice, closeTo(420.0, 1e-4));
      expect(txs[1].fees, closeTo(1.25, 1e-4));
      expect(txs[1].totalAmount, closeTo(2098.75, 1e-2));
      expect(txs[1].currencyCode, 'USD');
    });

    test('Labeled SELL inferred from negative Quantity and multi-currency DIVIDEND with FX', () {
      const negSell = '''
IBKR Trade Confirmation
NVIDIA Corporation
ISIN: US67066G1040
Trade Date: May 18, 2025
Quantity: -15
T. Price: 120.00 USD
Proceeds: 1,800.00 USD
Comm/Fee: -1.05 USD
Net Cash: 1,798.95 USD
''';
      final s = BrokerPdfImporter.parseStatementText(negSell);
      expect(s.brokerProfileId, 'interactive_brokers');
      expect(s.mode, ParsedBrokerMode.sell);
      expect(s.date, DateTime(2025, 5, 18));
      expect(s.shares, closeTo(15.0, 1e-6));
      expect(s.unitPrice, closeTo(120.0, 1e-4));
      expect(s.fees, closeTo(1.05, 1e-4));
      expect(s.totalAmount, closeTo(1798.95, 1e-2));
      expect(s.grossAmount, closeTo(1800.0, 1e-2));

      const fxDiv = '''
Interactive Brokers LLC
Cash Dividend
Apple Inc.
ISIN: US0378331005
Pay Date: 2025-05-20
Shares: 400
Gross Dividend: 120.00 USD
FX Rate: 1.1000 EUR/USD
Withholding Tax: -18.00 USD
Net Dividend: 92.73 EUR
''';
      final d = BrokerPdfImporter.parseStatementText(fxDiv);
      expect(d.brokerProfileId, 'interactive_brokers');
      expect(d.mode, ParsedBrokerMode.dividend);
      expect(d.currencyCode, 'EUR');
      expect(d.forexCurrencyCode, 'USD');
      expect(d.forexGrossAmount, closeTo(120.0, 1e-2));
      expect(d.fxRate, closeTo(1.10, 1e-4));
      expect(d.taxes, closeTo(18.0 / 1.10, 1e-2));
      expect(d.totalAmount, closeTo(92.73, 1e-2));
    });
  });

  group('3. DEGIRO Golden Fixtures', () {
    test('Multi-row tabular Transactions Overview with DD-MM-YYYY, FX BUY and EUR SELL', () {
      const fixture = '''
flatexDEGIRO Bank Dutch Branch
DEGIRO - Transactions Overview
Date        Product         ISIN          Exch  Qty  Price        Local Value     FX      Value EUR    Fees       Total
15-05-2025 14:32  Apple Inc.      US0378331005  NSY   5    200.00 USD   -1,000.00 USD   1.0850  -921.66 EUR  -1.00 EUR  -922.66 EUR
16-05-2025 10:15  ASML Holding    NL0010273215  EAM   -2   850.00 EUR    1,700.00 EUR           -3.00 EUR     1,697.00 EUR
''';
      final txs = BrokerPdfImporter.parseAllTransactions(fixture);
      expect(txs, hasLength(2));

      final buy = txs[0];
      expect(buy.brokerProfileId, 'degiro');
      expect(buy.brokerName, 'DEGIRO');
      expect(buy.mode, ParsedBrokerMode.buy);
      expect(buy.date, DateTime(2025, 5, 15));
      expect(buy.isin, 'US0378331005');
      expect(buy.shares, closeTo(5.0, 1e-6));
      expect(buy.currencyCode, 'EUR');
      expect(buy.forexCurrencyCode, 'USD');
      expect(buy.forexGrossAmount, closeTo(1000.0, 1e-2));
      expect(buy.grossAmount, closeTo(921.66, 1e-2));
      expect(buy.fxRate, closeTo(1.085, 1e-4));
      expect(buy.unitPrice, closeTo(921.66 / 5.0, 1e-3));
      expect(buy.fees, closeTo(1.0, 1e-4));
      expect(buy.totalAmount, closeTo(922.66, 1e-2));

      final sell = txs[1];
      expect(sell.brokerProfileId, 'degiro');
      expect(sell.mode, ParsedBrokerMode.sell);
      expect(sell.date, DateTime(2025, 5, 16));
      expect(sell.isin, 'NL0010273215');
      expect(sell.shares, closeTo(2.0, 1e-6));
      expect(sell.unitPrice, closeTo(850.0, 1e-4));
      expect(sell.fees, closeTo(3.0, 1e-4));
      expect(sell.totalAmount, closeTo(1697.0, 1e-2));
      expect(sell.currencyCode, 'EUR');
    });

    test('Labeled EU DEGIRO BUY with AutoFX fee and DIVIDEND with Dividend Tax', () {
      const buyFx = '''
DEGIRO B.V.
Transaktionsübersicht - Kauf
Microsoft Corp.
ISIN: US5949181045
Datum: 22-05-2025
Anzahl: 3
Kurs: 400,00 USD
Kurswert: 1.200,00 USD
Wechselkurs: 1,0800 EUR/USD
Wert EUR: 1.111,11 EUR
Transaktionsgebühren: -1,00 EUR
AutoFX Gebühr: -2,78 EUR
Gesamt: 1.114,89 EUR
''';
      final b = BrokerPdfImporter.parseStatementText(buyFx);
      expect(b.brokerProfileId, 'degiro');
      expect(b.mode, ParsedBrokerMode.buy);
      expect(b.date, DateTime(2025, 5, 22));
      expect(b.shares, closeTo(3.0, 1e-6));
      expect(b.fees, closeTo(3.78, 1e-2));
      expect(b.fxRate, closeTo(1.08, 1e-4));
      expect(b.forexCurrencyCode, 'USD');
      expect(b.forexGrossAmount, closeTo(1200.0, 1e-2));
      expect(b.grossAmount, closeTo(1111.11, 1e-2));
      expect(b.totalAmount, closeTo(1114.89, 1e-2));

      const div = '''
DEGIRO B.V.
Dividend
LVMH Moet Hennessy
ISIN: FR0000121014
Date: 28-04-2025
Quantity: 10
Gross Dividend: 75,00 EUR
Dividend Tax: -22,50 EUR
Total: 52,50 EUR
''';
      final d = BrokerPdfImporter.parseStatementText(div);
      expect(d.brokerProfileId, 'degiro');
      expect(d.mode, ParsedBrokerMode.dividend);
      expect(d.taxes, closeTo(22.50, 1e-2));
      expect(d.totalAmount, closeTo(52.50, 1e-2));
      expect(d.currencyCode, 'EUR');
    });
  });

  group('4. BoursoBank / Boursorama Golden Fixtures', () {
    test('BUY with French narrow NBSP \\u202F, TTF 0,3% and boilerplate immunity', () {
      const fixture = '''
BoursoBank - Avis d'opéré
Compte PEA : PEA000123456 - Réf : ORD202501011
ACHAT AU COMPTANT
AIR LIQUIDE
ISIN : FR0000120073
Date d'exécution : 12/05/2025
Quantité exécutée : 10
Cours d'exécution : 172,50 €
Montant brut : 1\u202F725,00 €
Frais de courtage : 5,95 €
Taxe sur les transactions financières (0,3%) : 5,18 €
Montant net à votre débit : 1\u202F736,13 €
Conditions générales de vente - BoursoBank SA - Capital social 50 000 000 EUR - RCS Nanterre.
''';
      final txs = BrokerPdfImporter.parseAllTransactions(fixture);
      expect(txs, hasLength(1));
      final p = txs.single;
      expect(p.brokerProfileId, 'boursobank');
      expect(p.brokerName, 'BoursoBank');
      expect(p.mode, ParsedBrokerMode.buy);
      expect(p.date, DateTime(2025, 5, 12));
      expect(p.isin, 'FR0000120073');
      expect(p.shares, closeTo(10.0, 1e-6));
      expect(p.unitPrice, closeTo(172.50, 1e-4));
      expect(p.fees, closeTo(5.95, 1e-2));
      expect(p.taxes, closeTo(5.18, 1e-2));
      expect(p.grossAmount, closeTo(1725.0, 1e-2));
      expect(p.totalAmount, closeTo(1736.13, 1e-2));
      expect(p.currencyCode, 'EUR');
    });

    test('SELL Boursorama with Acquisition metadata and multi-currency USD DIVIDEND', () {
      const sell = '''
Boursorama Banque - Avis d'opéré
VENTE AU COMPTANT
TotalEnergies SE
ISIN : FR0000120271
Date d'exécution : 19/05/2025
Acquisition : 10/01/2021
Quantité : 25
Cours : 64,00 EUR
Montant brut : 1\u202F600,00 EUR
Commission de courtage : 4,95 EUR
Net à créditer : 1\u202F595,05 EUR
''';
      final s = BrokerPdfImporter.parseStatementText(sell);
      expect(s.brokerProfileId, 'boursobank');
      expect(s.mode, ParsedBrokerMode.sell);
      expect(s.fees, closeTo(4.95, 1e-2));
      expect(s.totalAmount, closeTo(1595.05, 1e-2));

      const divFx = '''
BoursoBank - Avis d'opération sur titres
Paiement de dividende
Apple Inc.
ISIN : US0378331005
Date de paiement : 16/05/2025
Quantité : 160
Dividende brut : 40,00 USD
Taux de change : EUR/USD 1,0850
Contre-valeur EUR : 36,87 €
Retenue à la source (15%) : 6,00 USD
Impôt sur le revenu (12,8%) : 4,72 €
Prélèvements sociaux (17,2%) : 6,34 €
Montant net à votre crédit : 20,28 €
''';
      final d = BrokerPdfImporter.parseStatementText(divFx);
      expect(d.brokerProfileId, 'boursobank');
      expect(d.mode, ParsedBrokerMode.dividend);
      expect(d.currencyCode, 'EUR');
      expect(d.forexCurrencyCode, 'USD');
      expect(d.forexGrossAmount, closeTo(40.0, 1e-2));
      expect(d.grossAmount, closeTo(36.87, 1e-2));
      expect(d.fxRate, closeTo(1.085, 1e-4));
      expect(d.taxes, closeTo(6.0 * (36.87 / 40.0) + 4.72 + 6.34, 1e-2));
      expect(d.totalAmount, closeTo(20.28, 1e-2));
    });
  });

  group('5. Scalable Capital Golden Fixtures', () {
    test('BUY Baader Bank Sparplan, SELL with taxes, and multi-currency USD Ausschüttung', () {
      const buy = '''
Scalable Capital GmbH / Baader Bank AG
Wertpapierabrechnung: Kauf
Handelsdatum: 03. Mai 2025
iShares Core MSCI World UCITS ETF
ISIN: IE00B4L5Y983
Nominale: STK 12,500
Kurs: 96,40 EUR
Kurswert: 1.205,00 EUR
Ordergebühren: 0,99 EUR
Zu Ihren Lasten: 1.205,99 EUR
''';
      final b = BrokerPdfImporter.parseStatementText(buy);
      expect(b.brokerProfileId, 'scalable_capital');
      expect(b.brokerName, 'Scalable Capital');
      expect(b.mode, ParsedBrokerMode.buy);
      expect(b.date, DateTime(2025, 5, 3));
      expect(b.isin, 'IE00B4L5Y983');
      expect(b.shares, closeTo(12.5, 1e-6));
      expect(b.unitPrice, closeTo(96.40, 1e-4));
      expect(b.fees, closeTo(0.99, 1e-2));
      expect(b.totalAmount, closeTo(1205.99, 1e-2));

      const sell = '''
Scalable Capital Broker
Wertpapierabrechnung Verkauf
Handelsdatum: 22.05.2025
Siemens AG
ISIN: DE0007236101
STK 5,000
Kurs: 185,00 EUR
Kurswert: 925,00 EUR
Ordergebühren: 0,99 EUR
Kapitalertragsteuer: 42,50 EUR
Solidaritätszuschlag: 2,34 EUR
Zu Ihren Gunsten: 879,17 EUR
''';
      final s = BrokerPdfImporter.parseStatementText(sell);
      expect(s.brokerProfileId, 'scalable_capital');
      expect(s.mode, ParsedBrokerMode.sell);
      expect(s.shares, closeTo(5.0, 1e-6));
      expect(s.fees, closeTo(0.99, 1e-2));
      expect(s.taxes, closeTo(44.84, 1e-2));
      expect(s.totalAmount, closeTo(879.17, 1e-2));

      const div = '''
Baader Bank AG - Scalable Capital
Ausschüttung
Vanguard FTSE All-World UCITS ETF
ISIN: IE00B3RBWM25
Zahlbarkeitstag: 25.06.2025
STK 50
Bruttobetrag: 45,00 USD
Umrechnungskurs: 1,0900 EUR/USD
Ausländische Quellensteuer: 6,75 USD
Auszahlungsbetrag: 35,09 EUR
''';
      final d = BrokerPdfImporter.parseStatementText(div);
      expect(d.brokerProfileId, 'scalable_capital');
      expect(d.mode, ParsedBrokerMode.dividend);
      expect(d.currencyCode, 'EUR');
      expect(d.forexCurrencyCode, 'USD');
      expect(d.forexGrossAmount, closeTo(45.0, 1e-2));
      expect(d.fxRate, closeTo(1.09, 1e-4));
      expect(d.taxes, closeTo(6.75 / 1.09, 1e-2));
      expect(d.totalAmount, closeTo(35.09, 1e-2));
    });
  });

  group('6. ING (DE) Golden Fixtures', () {
    test('BUY Direkt-Depot, SELL with full German taxes, and USD->EUR Dividendengutschrift', () {
      const buy = '''
ING-DiBa AG • 60628 Frankfurt am Main
Direkt-Depot
Wertpapierabrechnung Kauf
ISIN: IE00BK5BQT80
Vanguard FTSE All-World UCITS ETF
Ausführungstag: 10.05.2025
Nominale: 15,00 Stück
Kurs: 120,00 EUR
Kurswert: 1.800,00 EUR
Provision: 4,90 EUR
Handelsplatzgebühr: 1,90 EUR
Endbetrag zu Ihren Lasten: 1.806,80 EUR
''';
      final b = BrokerPdfImporter.parseStatementText(buy);
      expect(b.brokerProfileId, 'ing_de');
      expect(b.brokerName, 'ING (DE)');
      expect(b.mode, ParsedBrokerMode.buy);
      expect(b.date, DateTime(2025, 5, 10));
      expect(b.isin, 'IE00BK5BQT80');
      expect(b.shares, closeTo(15.0, 1e-6));
      expect(b.unitPrice, closeTo(120.0, 1e-4));
      expect(b.fees, closeTo(6.80, 1e-2));
      expect(b.totalAmount, closeTo(1806.80, 1e-2));

      const sell = '''
ING-DiBa AG
Wertpapierabrechnung Verkauf
Allianz SE
ISIN: DE0008404005
Ausführungstag: 18.06.2025
Nominale: 4,00 Stück
Kurs: 275,00 EUR
Kurswert: 1.100,00 EUR
Provision: 7,65 EUR
Kapitalertragsteuer: 50,00 EUR
Solidaritätszuschlag: 2,75 EUR
Kirchensteuer: 4,00 EUR
Endbetrag zu Ihren Gunsten: 1.035,60 EUR
''';
      final s = BrokerPdfImporter.parseStatementText(sell);
      expect(s.brokerProfileId, 'ing_de');
      expect(s.mode, ParsedBrokerMode.sell);
      expect(s.fees, closeTo(7.65, 1e-2));
      expect(s.taxes, closeTo(56.75, 1e-2));
      expect(s.totalAmount, closeTo(1035.60, 1e-2));

      const divFx = '''
ING-DiBa AG
Dividendengutschrift
Microsoft Corp.
ISIN: US5949181045
Zahltag: 12.06.2025
Nominale: 60,00 Stück
Brutto: 50,00 USD
Umgerechnet zum Devisenkurs (EUR/USD): 1,0850
Quellensteuer: 7,50 USD
Endbetrag zu Ihren Gunsten: 39,17 EUR
''';
      final d = BrokerPdfImporter.parseStatementText(divFx);
      expect(d.brokerProfileId, 'ing_de');
      expect(d.mode, ParsedBrokerMode.dividend);
      expect(d.currencyCode, 'EUR');
      expect(d.forexCurrencyCode, 'USD');
      expect(d.forexGrossAmount, closeTo(50.0, 1e-2));
      expect(d.fxRate, closeTo(1.085, 1e-4));
      expect(d.taxes, closeTo(7.50 / 1.085, 1e-2));
      expect(d.totalAmount, closeTo(39.17, 1e-2));
    });
  });

  group('7. Comdirect Golden Fixtures', () {
    test('BUY Wertpapierkauf, SELL Wertpapierverkauf, and multi-currency Ertragsgutschrift', () {
      const buy = '''
comdirect – eine Marke der Commerzbank AG
Wertpapierabrechnung - Wertpapierkauf
Geschäftstag: 08.05.2025
Deutsche Telekom AG
ISIN: DE0005557508
Nennwert: St. 20
Ausführungskurs: 24,50 EUR
Kurswert: 490,00 EUR
Provision: 9,90 EUR
Börsenplatzabhängiges Entgelt: 2,50 EUR
Zu Ihren Lasten: 502,40 EUR
''';
      final b = BrokerPdfImporter.parseStatementText(buy);
      expect(b.brokerProfileId, 'comdirect');
      expect(b.brokerName, 'Comdirect');
      expect(b.mode, ParsedBrokerMode.buy);
      expect(b.date, DateTime(2025, 5, 8));
      expect(b.isin, 'DE0005557508');
      expect(b.shares, closeTo(20.0, 1e-6));
      expect(b.unitPrice, closeTo(24.50, 1e-4));
      expect(b.fees, closeTo(12.40, 1e-2));
      expect(b.totalAmount, closeTo(502.40, 1e-2));

      const sell = '''
comdirect bank AG
Wertpapierverkauf
Geschäftstag: 21.05.2025
Infineon Technologies AG
ISIN: DE0006231004
St. 30,000
Kurs: 35,00 EUR
Kurswert: 1.050,00 EUR
Provision: 9,90 EUR
Kapitalertragsteuer: 35,00 EUR
Solidaritätszuschlag: 1,93 EUR
Zu Ihren Gunsten: 1.003,17 EUR
''';
      final s = BrokerPdfImporter.parseStatementText(sell);
      expect(s.brokerProfileId, 'comdirect');
      expect(s.mode, ParsedBrokerMode.sell);
      expect(s.shares, closeTo(30.0, 1e-6));
      expect(s.fees, closeTo(9.90, 1e-2));
      expect(s.taxes, closeTo(36.93, 1e-2));
      expect(s.totalAmount, closeTo(1003.17, 1e-2));

      const divFx = '''
comdirect – eine Marke der Commerzbank AG
Ertragsgutschrift
Johnson & Johnson
ISIN: US4781601046
Zahlbarkeitstag: 10.06.2025
Bestand: St. 25
Bruttobetrag: 30,00 USD
Devisenkurs: 1,0800 EUR/USD
Ausl. Quellensteuer: 4,50 USD
Zu Ihren Gunsten: 23,61 EUR
''';
      final d = BrokerPdfImporter.parseStatementText(divFx);
      expect(d.brokerProfileId, 'comdirect');
      expect(d.mode, ParsedBrokerMode.dividend);
      expect(d.currencyCode, 'EUR');
      expect(d.forexCurrencyCode, 'USD');
      expect(d.forexGrossAmount, closeTo(30.0, 1e-2));
      expect(d.fxRate, closeTo(1.08, 1e-4));
      expect(d.taxes, closeTo(4.50 / 1.08, 1e-2));
      expect(d.totalAmount, closeTo(23.61, 1e-2));
    });
  });

  group('8. Swissquote Golden Fixtures', () {
    test('BUY German with Swiss apostrophes, SELL French, and USD->CHF DIVIDEND', () {
      const buyDe = '''
Swissquote Bank Ltd
Börsenabrechnung - Kauf
Nestlé SA
ISIN: CH0038863350
Abschlussdatum: 15.05.2025
Anzahl: 15
Kurs: 92.40 CHF
Betrag: 1'386.00 CHF
Kommission: 9.00 CHF
Eidg. Umsatzabgabe: 1.04 CHF
Zu Ihren Lasten: 1'396.04 CHF
''';
      final b = BrokerPdfImporter.parseStatementText(buyDe);
      expect(b.brokerProfileId, 'swissquote');
      expect(b.brokerName, 'Swissquote');
      expect(b.mode, ParsedBrokerMode.buy);
      expect(b.date, DateTime(2025, 5, 15));
      expect(b.isin, 'CH0038863350');
      expect(b.shares, closeTo(15.0, 1e-6));
      expect(b.unitPrice, closeTo(92.40, 1e-4));
      expect(b.fees, closeTo(9.0, 1e-2));
      expect(b.taxes, closeTo(1.04, 1e-2));
      expect(b.grossAmount, closeTo(1386.0, 1e-2));
      expect(b.totalAmount, closeTo(1396.04, 1e-2));
      expect(b.currencyCode, 'CHF');

      const sellFr = '''
Swissquote Bank SA
Avis de bourse - Vente
Novartis AG
ISIN: CH0012005267
Date d'exécution : 20.05.2025
Quantité : 125
Cours : 100.00 CHF
Montant brut : 12’500.00 CHF
Commission : 15.00 CHF
Frais de bourse : 2.50 CHF
Droit de timbre : 9.38 CHF
Montant net : 12’473.12 CHF
''';
      final s = BrokerPdfImporter.parseStatementText(sellFr);
      expect(s.brokerProfileId, 'swissquote');
      expect(s.mode, ParsedBrokerMode.sell);
      expect(s.shares, closeTo(125.0, 1e-6));
      expect(s.fees, closeTo(17.50, 1e-2));
      expect(s.taxes, closeTo(9.38, 1e-2));
      expect(s.totalAmount, closeTo(12473.12, 1e-2));
      expect(s.currencyCode, 'CHF');

      const divFx = '''
Swissquote Bank Ltd (www.swissquote.ch)
Dividend Payment
Apple Inc.
ISIN: US0378331005
Value Date: 16.05.2025
Quantity: 400
Gross Amount: 100.00 USD
Exchange Rate: USD/CHF 0.8950
Withholding Tax (15%): 15.00 USD
Net Amount: 76.08 CHF
''';
      final d = BrokerPdfImporter.parseStatementText(divFx);
      expect(d.brokerProfileId, 'swissquote');
      expect(d.mode, ParsedBrokerMode.dividend);
      expect(d.currencyCode, 'CHF');
      expect(d.forexCurrencyCode, 'USD');
      expect(d.forexGrossAmount, closeTo(100.0, 1e-2));
      expect(d.fxRate, closeTo(0.895, 1e-4));
      expect(d.grossAmount, closeTo(89.50, 1e-2));
      expect(d.taxes, closeTo(15.0 * 0.895, 1e-2));
      expect(d.totalAmount, closeTo(76.08, 1e-2));
    });
  });

  group('ReDoS & Adversarial Edge-Case Regressions', () {
    test('pathological non-matching repetitive inputs complete in linear time across all profiles', () {
      // Every line intentionally FAILS to match at the trailing 'X' to force full backtracking
      final pathologicalBody = [
        'Wechselkurs${' ' * 2000}X',
        'Quantité${' ' * 2000}X',
        'Montant net${' ' * 2000}X',
        'Frais${' ' * 2000}X',
        'Zu Ihren Lasten${' ' * 2000}X',
        ' 1${' 234' * 500} X',
        '15-05-2025 ${'A' * 500} ${'1,234.' * 50} X',
      ].join('\n');

      final headers = [
        'Trade Republic Bank GmbH',
        'Interactive Brokers LLC',
        'DEGIRO B.V.',
        'BoursoBank',
        'Scalable Capital GmbH',
        'ING-DiBa AG',
        'comdirect bank AG',
        'Swissquote Bank Ltd',
        'Unknown Generic Broker',
      ];

      final sw = Stopwatch()..start();
      for (final h in headers) {
        final txs = BrokerPdfImporter.parseAllTransactions('$h\n$pathologicalBody');
        expect(txs, isNotEmpty);
      }
      sw.stop();
      expect(
        sw.elapsedMilliseconds,
        lessThan(500),
        reason: 'All 9 parser paths took ${sw.elapsedMilliseconds}ms on hostile non-matching input',
      );
    });

    test('prevents cross-broker hijacking on IBKR stock, Baader OTC venue, ING Bank issuer, and Referenzkonto', () {
      const boursoBuyingIbkr = '''
BoursoBank - Avis d'opéré
ACHAT AU COMPTANT
Interactive Brokers Group, Inc. (IBKR)
ISIN : US45841N1072
Date d'exécution : 15/05/2025
Quantité : 5
Cours : 140,00 EUR
Montant net : 701,95 EUR
''';
      final pIbkrStock = BrokerPdfImporter.parseStatementText(boursoBuyingIbkr);
      expect(pIbkrStock.brokerProfileId, 'boursobank');
      expect(pIbkrStock.currencyCode, 'EUR');

      const comdirectViaBaaderOtc = '''
comdirect – eine Marke der Commerzbank AG
Wertpapierabrechnung - Wertpapierkauf
Geschäftstag: 15.05.2025
Handelsplatz: Baader Bank AG
SAP SE
ISIN: DE0007164600
St. 4
Kurs: 200,00 EUR
Provision: 9,90 EUR
Zu Ihren Lasten: 809,90 EUR
''';
      final pComdirect = BrokerPdfImporter.parseStatementText(comdirectViaBaaderOtc);
      expect(pComdirect.brokerProfileId, 'comdirect');

      const ingBuyingBaader = '''
ING-DiBa AG
Wertpapierabrechnung Kauf
Baader Bank AG
ISIN: DE0005088108
Ausführungstag: 15.05.2025
Nominale: 50,00 Stück
Kurs: 4,20 EUR
Endbetrag zu Ihren Lasten: 214,90 EUR
''';
      final pIngBaader = BrokerPdfImporter.parseStatementText(ingBuyingBaader);
      expect(pIngBaader.brokerProfileId, 'ing_de');

      const dkbIngCertificate = '''
DKB Deutsche Kreditbank AG
Wertpapierabrechnung Kauf
ING Bank Turbo Zertifikat
ISIN: DE0007164600
Datum: 15.05.2025
Stück: 10
Kurs: 15,00 EUR
Endbetrag: 151,50 EUR
''';
      expect(BrokerPdfImporter.matchProfile(dkbIngCertificate), isNull);

      const genericFlatexDegiroStock = '''
DKB Deutsche Kreditbank AG
Wertpapierabrechnung Kauf
flatex DEGIRO Inh.-Aktien
ISIN: DE000FTG1111
Datum: 15.05.2025
Stück: 10
Kurs: 14,50 EUR
Endbetrag: 146,50 EUR
''';
      expect(BrokerPdfImporter.matchProfile(genericFlatexDegiroStock), isNull);

      const genericSwissquoteHldg = '''
DKB Deutsche Kreditbank AG
Wertpapierabrechnung Kauf
Swissquote Group Hldg SA
ISIN: CH0010675863
Datum: 15.05.2025
Stück: 2
Kurs: 320,00 CHF
Endbetrag: 645,00 CHF
''';
      expect(BrokerPdfImporter.matchProfile(genericSwissquoteHldg), isNull);

      const ingWithTrRefAccount = '''
ING-DiBa AG
Wertpapierabrechnung Kauf
Referenzkonto: Trade Republic Bank GmbH
SAP SE
ISIN: DE0007164600
Ausführungstag: 15.05.2025
Nominale: 5,00 Stück
Kurs: 200,00 EUR
Endbetrag zu Ihren Lasten: 1.004,90 EUR
''';
      expect(BrokerPdfImporter.parseStatementText(ingWithTrRefAccount).brokerProfileId, 'ing_de');
    });

    test('fixes ING EUR/USD FX pair false gross, IBKR integer-price gluing, 3-dec dot FX rate, unlabeled CHF FX direction & date order', () {
      // 1. ING FX pair "1,0850 EUR/USD" must NOT be captured as 1.085 EUR settlement gross
      const ingFxPair = '''
ING-DiBa AG
Dividendengutschrift
Microsoft Corp.
ISIN: US5949181045
Zahltag: 12.06.2025
Nominale: 60,00 Stück
Brutto: 50,00 USD
Umgerechnet zum Devisenkurs: 1,0850 EUR/USD
Quellensteuer: 7,50 USD
Endbetrag zu Ihren Gunsten: 39,17 EUR
''';
      final pIng = BrokerPdfImporter.parseStatementText(ingFxPair);
      expect(pIng.currencyCode, 'EUR');
      expect(pIng.fxRate, closeTo(1.085, 1e-4));
      expect(pIng.grossAmount, closeTo(50.0 / 1.085, 1e-2));
      expect(pIng.taxes, closeTo(7.50 / 1.085, 1e-2));
      expect(pIng.totalAmount, closeTo(39.17, 1e-2));

      // 2. IBKR tabular row with integer price "-10 210" must NOT glue into 10,210 shares
      const ibkrIntPrice = '''
Interactive Brokers LLC
Activity Statement - Trades
SELL AAPL US0378331005 2025-05-15 -10 210 2,100.00 -1.00 2,099.00 USD
''';
      final pIbkr = BrokerPdfImporter.parseAllTransactions(ibkrIntPrice).single;
      expect(pIbkr.mode, ParsedBrokerMode.sell);
      expect(pIbkr.shares, closeTo(10.0, 1e-6));
      expect(pIbkr.unitPrice, closeTo(210.0, 1e-4));
      expect(pIbkr.fees, closeTo(1.0, 1e-4));
      expect(pIbkr.totalAmount, closeTo(2099.0, 1e-2));

      // 3. 3-decimal dot FX rate on EU comma statement must parse as 1.085 (NOT 1085.0!)
      const euDot3Fx = '''
BoursoBank - Avis d'opération sur titres
Paiement de dividende
Apple Inc.
ISIN : US0378331005
Date : 16/05/2025
Dividende brut : 40,00 USD
Taux de change : 1.085 EUR/USD
Retenue à la source : 6,00 USD
Montant net : 31,34 EUR
''';
      final pEuFx = BrokerPdfImporter.parseStatementText(euDot3Fx);
      expect(pEuFx.fxRate, closeTo(1.085, 1e-4));
      expect(pEuFx.taxes, closeTo(6.0 / 1.085, 1e-2));

      // 4. Unlabeled FX rate on Swissquote CHF settlement disambiguates multiply vs divide
      const chfUnlabeledFx = '''
Swissquote Bank Ltd
Dividend Payment
Apple Inc.
ISIN: US0378331005
Value Date: 16.05.2025
Gross Amount: 100.00 USD
Exchange Rate: 0.8950
Withholding Tax: 15.00 USD
Net Amount: 76.08 CHF
''';
      final pChf = BrokerPdfImporter.parseStatementText(chfUnlabeledFx);
      expect(pChf.currencyCode, 'CHF');
      expect(pChf.grossAmount, closeTo(89.50, 1e-2));
      expect(pChf.taxes, closeTo(15.0 * 0.895, 1e-2));

      // 5. Earliest-offset date selection + US MM/DD/YYYY on IBKR
      const ibkrDateOrder = '''
Interactive Brokers LLC
Buy
Apple Inc.
ISIN: US0378331005
Trade Date: 2025-05-15 / Value: 19.05.2025
Shares: 2
Price: 200.00 USD
Net Amount: 400.00 USD
''';
      expect(BrokerPdfImporter.parseStatementText(ibkrDateOrder).date, DateTime(2025, 5, 15));

      const ibkrUsSlashDate = '''
Interactive Brokers LLC
Buy
Apple Inc.
ISIN: US0378331005
Trade Date: 05/15/2025
Shares: 2
Price: 200.00 USD
Net Amount: 400.00 USD
''';
      expect(BrokerPdfImporter.parseStatementText(ibkrUsSlashDate).date, DateTime(2025, 5, 15));
    });

    test('Cross-branch seam regressions: DEGIRO linear-time ReDoS guard, ING FX quote-leg exclusion, Comdirect nach/vor Steuern', () {
      // 1. DEGIRO hostile 10KB digit & alternating whitespace rows stay strictly linear (< 250ms)
      final hostileDigits = 'DEGIRO B.V.\n15-05-2025 Apple US0378331005 10 ${'9' * 10000}';
      final hostileSpaces = 'DEGIRO B.V.\n15-05-2025 Apple US0378331005 10 ${' \t' * 5000}';
      final sw = Stopwatch()..start();
      BrokerPdfImporter.parseAllTransactions(hostileDigits);
      BrokerPdfImporter.parseAllTransactions(hostileSpaces);
      sw.stop();
      expect(
        sw.elapsedMilliseconds,
        lessThan(500),
        reason: 'DEGIRO token regex must stay O(N) on hostile inputs (took ${sw.elapsedMilliseconds}ms)',
      );

      // 2. ING-DiBa FX line "(EUR/USD: 1,0850) 46,08 EUR" must NOT misread USD from EUR/USD
      const ingFxDiv = '''
ING-DiBa AG
Dividendengutschrift
Apple Inc.
ISIN: US0378331005
Stück: 50
Ex-Tag: 15.05.2025
Umgerechnet zum Devisenkurs (EUR/USD: 1,0850) 46,08 EUR
Quellensteuer 6,91 EUR
Gesamtbetrag zu Ihren Gunsten 39,17 EUR
''';
      final ingParsed = BrokerPdfImporter.parseStatementText(ingFxDiv);
      expect(ingParsed.currencyCode, 'EUR');
      expect(ingParsed.grossAmount, closeTo(46.08, 1e-2));
      expect(ingParsed.totalAmount, closeTo(39.17, 1e-2));

      // 3. Comdirect "vor Steuern" vs "nach Steuern" selects post-tax net totalAmount
      const comdirectBoth = '''
comdirect – eine Marke der Commerzbank AG
Ertragsgutschrift
Apple Inc.
ISIN: US0378331005
Stück: 10
Valuta: 16.05.2025
Zu Ihren Gunsten vor Steuern: 100,00 EUR
Kapitalertragsteuer: 25,00 EUR
Solidaritätszuschlag: 1,38 EUR
Zu Ihren Gunsten nach Steuern: 73,62 EUR
''';
      final cdParsed = BrokerPdfImporter.parseStatementText(comdirectBoth);
      expect(cdParsed.totalAmount, closeTo(73.62, 1e-2));
      expect(cdParsed.taxes, closeTo(26.38, 1e-2));

      const comdirectOnlyNach = '''
comdirect – eine Marke der Commerzbank AG
Ertragsgutschrift
Apple Inc.
ISIN: US0378331005
Stück: 10
Valuta: 16.05.2025
Zu Ihren Gunsten nach Steuern: 73,62 EUR
''';
      expect(BrokerPdfImporter.parseStatementText(comdirectOnlyNach).totalAmount, closeTo(73.62, 1e-2));
    });
  });
}
