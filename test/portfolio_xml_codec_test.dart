import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';

void main() {
  group('PortfolioXmlCodec XStream round-trip', () {
    test('encodes and decodes ZIP .portfolio losslessly', () {
      final original = DemoPortfolioGenerator.generate(
        referenceDate: DateTime(2026, 6, 15),
      );
      original.properties['custom.desktop.flag'] = 'enabled';
      original.preservedSections['dashboards'] =
          '<dashboards><dashboard><name>PC Overview</name></dashboard></dashboards>';

      final zipBytes = PortfolioXmlCodec.encodeBytes(
        original,
        format: PortfolioFileFormat.zip,
      );
      // Verify ZIP magic bytes PK
      expect(zipBytes[0], 0x50);
      expect(zipBytes[1], 0x4B);

      final decoded = PortfolioXmlCodec.decodeBytes(zipBytes);
      expect(decoded.format, PortfolioFileFormat.zip);
      final c = decoded.client;

      expect(c.version, original.version);
      expect(c.baseCurrency, 'EUR');
      expect(c.securities.length, original.securities.length);
      expect(c.accounts.length, original.accounts.length);
      expect(c.portfolios.length, original.portfolios.length);
      expect(c.watchlists.length, original.watchlists.length);
      expect(c.plans.length, original.plans.length);
      expect(c.taxonomies.length, original.taxonomies.length);
      expect(c.properties['custom.desktop.flag'], 'enabled');
      expect(c.preservedSections['dashboards'], contains('PC Overview'));

      // Check cross-entry integrity on buy/sell pair
      final firstPortfolioTx = c.portfolios.first.transactions.first;
      expect(firstPortfolioTx.crossEntry, isNotNull);
      expect(firstPortfolioTx.crossEntry!.type, CrossEntryType.buySell);
      expect(firstPortfolioTx.crossEntry!.accountUuid, isNotNull);
      expect(firstPortfolioTx.crossEntry!.portfolioTransactionUuid, firstPortfolioTx.uuid);

      // Check taxonomy assignments resolved back to valid UUIDs
      final equities = c.taxonomies.first.root.children.first;
      expect(equities.assignments.length, 5);
      for (final a in equities.assignments) {
        expect(c.findSecurityByUuid(a.vehicleUuid), isNotNull);
      }

      // Check watchlists resolved
      expect(c.watchlists.first.securityUuids.length, 2);
      expect(c.findSecurityByUuid(c.watchlists.first.securityUuids.first), isNotNull);

      // Check investment plan resolved
      expect(c.plans.first.securityUuid, isNotNull);
      expect(c.plans.first.transactionUuids.isNotEmpty, isTrue);
    });

    test('parses real desktop XStream relative XPath XML accurately', () {
      const desktopXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client>
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security>
      <uuid>sec-1</uuid>
      <name>MSCI World</name>
      <currencyCode>EUR</currencyCode>
      <isin>IE00B4L5Y983</isin>
      <prices>
        <price t="2025-01-02" v="9500000000"/>
        <price t="2025-06-01" v="10250000000"/>
      </prices>
      <latest t="2025-06-01" v="10250000000">
        <high>-1</high>
        <low>-1</low>
        <volume>-1</volume>
      </latest>
      <isRetired>false</isRetired>
    </security>
    <security>
      <uuid>sec-2</uuid>
      <name>Apple</name>
      <currencyCode>USD</currencyCode>
      <tickerSymbol>AAPL</tickerSymbol>
      <prices>
        <price t="2025-01-02" v="20000000000"/>
      </prices>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists>
    <watchlist>
      <name>Favorites</name>
      <securities>
        <security reference="../../../../securities/security[2]"/>
      </securities>
    </watchlist>
  </watchlists>
  <accounts>
    <account>
      <uuid>acc-1</uuid>
      <name>Main Cash</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions>
        <account-transaction>
          <uuid>atx-1</uuid>
          <date>2025-01-02T10:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>100000</amount>
          <shares>0</shares>
          <type>DEPOSIT</type>
        </account-transaction>
        <account-transaction>
          <uuid>atx-2</uuid>
          <date>2025-01-02T10:05</date>
          <currencyCode>EUR</currencyCode>
          <amount>95200</amount>
          <security reference="../../../../../securities/security"/>
          <crossEntry class="buysell">
            <portfolio reference="../../../../../../portfolios/portfolio"/>
            <portfolioTransaction reference="../../../../../../portfolios/portfolio/transactions/portfolio-transaction"/>
            <account reference="../../../.."/>
            <accountTransaction reference="../.."/>
          </crossEntry>
          <shares>1000000000</shares>
          <type>BUY</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios>
    <portfolio>
      <uuid>port-1</uuid>
      <name>Main Depot</name>
      <isRetired>false</isRetired>
      <referenceAccount reference="../../../accounts/account"/>
      <transactions>
        <portfolio-transaction>
          <uuid>ptx-1</uuid>
          <date>2025-01-02T10:05</date>
          <currencyCode>EUR</currencyCode>
          <amount>95200</amount>
          <security reference="../../../../../securities/security"/>
          <crossEntry class="buysell" reference="../../../../../accounts/account/transactions/account-transaction[2]/crossEntry"/>
          <shares>1000000000</shares>
          <units>
            <unit type="FEE">
              <amount currency="EUR" amount="200"/>
            </unit>
          </units>
          <type>BUY</type>
        </portfolio-transaction>
      </transactions>
    </portfolio>
  </portfolios>
  <plans/>
  <taxonomies/>
  <dashboards>
    <dashboard><name>Kept Intact</name></dashboard>
  </dashboards>
  <properties/>
</client>''';

      final client = PortfolioXmlCodec.decodeXml(desktopXml);
      expect(client.securities.length, 2);
      expect(client.securities[0].prices.last.value, closeTo(102.5, 1e-6));
      expect(client.watchlists.first.securityUuids, ['sec-2']);
      expect(client.portfolios.first.referenceAccountUuid, 'acc-1');
      final ptx = client.portfolios.first.transactions.first;
      expect(ptx.securityUuid, 'sec-1');
      expect(ptx.shares, closeTo(10.0, 1e-6));
      expect(ptx.amount, closeTo(952.0, 1e-6));
      expect(ptx.fees, closeTo(2.0, 1e-6));
      expect(ptx.crossEntry?.accountTransactionUuid, 'atx-2');
      expect(client.preservedSections['dashboards'], contains('Kept Intact'));

      // Re-encode to XML and parse again
      final reEncoded = PortfolioXmlCodec.encodeXml(client);
      final reparsed = PortfolioXmlCodec.decodeXml(reEncoded);
      expect(reparsed.portfolios.first.transactions.first.securityUuid, 'sec-1');
      expect(reparsed.portfolios.first.transactions.first.crossEntry?.accountTransactionUuid, 'atx-2');
      expect(reparsed.watchlists.first.securityUuids, ['sec-2']);
      expect(reparsed.preservedSections['dashboards'], contains('Kept Intact'));
    });
  });
}
