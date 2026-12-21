import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';

void main() {
  group('Real Portfolio Performance Desktop Files Compatibility', () {
    test('parses real official kommer.xml with nested crossEntry <portfolio reference=.../>', () {
      final xml = File('test/fixtures/kommer.xml').readAsStringSync();
      final client = PortfolioXmlCodec.decodeXml(xml);

      expect(client.securities.length, greaterThan(5));
      expect(client.accounts.length, greaterThanOrEqualTo(1));
      expect(client.portfolios.length, 2);

      // The FIRST portfolio in kommer.xml is serialized inline inside <accounts> -> <crossEntry>
      // and referenced via `<portfolio reference="../../accounts/account/transactions/account-transaction[2]/crossEntry/portfolio"/>`!
      final mainPortfolio = client.portfolios.first;
      expect(mainPortfolio.name, isNot('Portfolio'));
      expect(mainPortfolio.transactions.length, 9);
      expect(client.portfolios[1].transactions.length, 7);

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
      expect(stmt.positions.length, greaterThan(5));
      expect(stmt.totalSecuritiesBase, greaterThan(10000));

      // Verify round-trip re-encoding preserves every portfolio transaction & position!
      final reEncoded = PortfolioXmlCodec.encodeXml(client);
      final reparsed = PortfolioXmlCodec.decodeXml(reEncoded);
      expect(reparsed.portfolios.length, client.portfolios.length);
      expect(
        reparsed.portfolios.first.transactions.length,
        client.portfolios.first.transactions.length,
      );
      final stmt2 = PortfolioAnalyticsEngine.computeStatementOfAssets(reparsed);
      expect(stmt2.totalSecuritiesBase, closeTo(stmt.totalSecuritiesBase, 1e-2));
    });

    test('parses official client_with_id_references.xml (XStream ID_REFERENCES mode)', () {
      final xml = File('test/fixtures/client_with_id_references.xml').readAsStringSync();
      final client = PortfolioXmlCodec.decodeXml(xml);

      expect(client.securities.length, 2);
      // Second security uses `<latest reference="3"/>` pointing to first security's `<latest id="3"/>`
      expect(client.securities[0].latest, isNotNull);
      expect(client.securities[1].latest, isNotNull);
      expect(client.securities[1].latest!.valueRaw, client.securities[0].latest!.valueRaw);
    });

    test('parses official client_with_relative_references.xml and client69.xml', () {
      final relXml = File('test/fixtures/client_with_relative_references.xml').readAsStringSync();
      final relClient = PortfolioXmlCodec.decodeXml(relXml);
      expect(relClient.securities.length, 2);
      expect(relClient.securities[1].latest, isNotNull);

      final c69Xml = File('test/fixtures/client69.xml').readAsStringSync();
      final c69 = PortfolioXmlCodec.decodeXml(c69Xml);
      expect(c69.version, 69);
      expect(c69.securities.length, 1);
      expect(c69.accounts.length, 1);
      expect(c69.portfolios.length, 1);
      expect(c69.accounts.first.transactions.length, 1);
      expect(c69.accounts.first.transactions.first.securityUuid, c69.securities.first.uuid);
    });

    test('parses full ID_REFERENCES portfolio with PEA buys/sells and securities', () {
      const idRefPeaXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client id="1">
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities id="2">
    <security id="3">
      <uuid>sec-cw8</uuid>
      <name>Amundi MSCI World PEA</name>
      <currencyCode>EUR</currencyCode>
      <isin>LU1681043599</isin>
      <prices id="4">
        <price t="2025-01-10" v="50000000000"/>
      </prices>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists id="5"/>
  <accounts id="6">
    <account id="7">
      <uuid>acc-pea</uuid>
      <name>PEA Espèces</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions id="8">
        <account-transaction id="9">
          <uuid>atx-dep</uuid>
          <date>2025-01-10T09:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>500000</amount>
          <shares>0</shares>
          <type>DEPOSIT</type>
        </account-transaction>
        <account-transaction id="10">
          <uuid>atx-buy</uuid>
          <date>2025-01-10T10:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>500000</amount>
          <security reference="3"/>
          <crossEntry class="buysell" id="11">
            <portfolio id="12">
              <uuid>port-pea</uuid>
              <name>Mon PEA Boursorama</name>
              <isRetired>false</isRetired>
              <referenceAccount reference="7"/>
              <transactions id="13">
                <portfolio-transaction id="14">
                  <uuid>ptx-buy</uuid>
                  <date>2025-01-10T10:00</date>
                  <currencyCode>EUR</currencyCode>
                  <amount>500000</amount>
                  <security reference="3"/>
                  <crossEntry class="buysell" reference="11"/>
                  <shares>1000000000</shares>
                  <type>BUY</type>
                </portfolio-transaction>
              </transactions>
            </portfolio>
            <portfolioTransaction reference="14"/>
            <account reference="7"/>
            <accountTransaction reference="10"/>
          </crossEntry>
          <shares>1000000000</shares>
          <type>BUY</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios id="15">
    <portfolio reference="12"/>
  </portfolios>
  <plans id="16"/>
  <taxonomies id="17"/>
  <properties id="18"/>
</client>''';

      final client = PortfolioXmlCodec.decodeXml(idRefPeaXml);
      expect(client.portfolios.length, 1);
      expect(client.portfolios.first.name, 'Mon PEA Boursorama');
      expect(client.portfolios.first.transactions.length, 1);

      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
      expect(stmt.positions.length, 1);
      expect(stmt.positions.first.shares, closeTo(10.0, 1e-6));
      expect(stmt.totalSecuritiesBase, closeTo(5000.0, 1e-2));
    });
  });
}
