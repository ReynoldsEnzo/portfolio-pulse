import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

class _InMemoryVaultService extends SecureVaultService {
  final Map<String, String> _passwords = {};

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    _passwords[portfolioId] = password;
  }

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async {
    return _passwords[portfolioId];
  }

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {
    _passwords.remove(portfolioId);
  }
}

class _FailingConvertStorageRepository extends PortfolioStorageRepository {
  Exception? failNextConvertWith;

  _FailingConvertStorageRepository({super.baseDirOverride});

  @override
  Future<PortfolioFileEntry> convertEntryFormat(
    PortfolioFileEntry entry,
    PortfolioClient client, {
    required PortfolioFileFormat targetFormat,
    String? password,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) async {
    final err = failNextConvertWith;
    if (err != null) {
      failNextConvertWith = null;
      throw err;
    }
    return super.convertEntryFormat(
      entry,
      client,
      targetFormat: targetFormat,
      password: password,
      forceOverwriteSaf: forceOverwriteSaf,
      includeCachedQuotes: includeCachedQuotes,
    );
  }
}

/// Strict XStream XPATH_RELATIVE_REFERENCES validator:
/// Verifies that EVERY `reference="..."` in [doc]:
/// 1. Is a valid relative XPath (no numeric ID_REFERENCES left behind).
/// 2. Resolves to an existing target element in [doc].
/// 3. Points strictly BACKWARD in document order (target precedes referencing element),
///    matching XStream's single-pass unmarshaller requirements on Desktop.
/// 4. No internal `_pp_xstream_*` attributes or numeric XStream `id="..."` leaked.
Map<XmlElement, XmlElement> validateAllXStreamRelativeReferences(XmlDocument doc) {
  final docOrder = <XmlElement, int>{};
  int orderIdx = 0;
  for (final el in doc.descendants.whereType<XmlElement>()) {
    docOrder[el] = orderIdx++;
    expect(
      el.getAttribute('_pp_xstream_ref'),
      isNull,
      reason: 'Internal _pp_xstream_ref leaked on <${el.name.qualified}>',
    );
    expect(
      el.getAttribute('_pp_xstream_anchor'),
      isNull,
      reason: 'Internal _pp_xstream_anchor leaked on <${el.name.qualified}>',
    );
    final rawId = el.getAttribute('id');
    if (rawId != null) {
      expect(
        RegExp(r'^\d+$').hasMatch(rawId),
        isFalse,
        reason: 'Stale XStream numeric id="$rawId" leaked on <${el.name.qualified}>',
      );
    }
  }

  final resolvedPairs = <XmlElement, XmlElement>{};
  for (final el in doc.descendants.whereType<XmlElement>()) {
    final ref = el.getAttribute('reference');
    if (ref == null) continue;
    expect(
      RegExp(r'^\d+$').hasMatch(ref),
      isFalse,
      reason: 'Dangling numeric ID reference="$ref" on <${el.name.qualified}>',
    );

    XmlElement? current = el;
    for (final segment in ref.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        current = current?.parentElement;
        expect(
          current,
          isNotNull,
          reason: 'XPath "$ref" climbed above document root from <${el.name.qualified}>',
        );
        continue;
      }
      final match = RegExp(r'^([^\[]+)(?:\[(\d+)\])?$').firstMatch(segment);
      expect(match, isNotNull, reason: 'Invalid XPath segment "$segment" in "$ref"');
      final tagName = match!.group(1)!;
      final targetIndex = match.group(2) != null ? int.parse(match.group(2)!) : 1;
      int count = 0;
      XmlElement? found;
      for (final child in current!.childElements) {
        if (child.name.local == tagName) {
          count++;
          if (count == targetIndex) {
            found = child;
            break;
          }
        }
      }
      expect(
        found,
        isNotNull,
        reason: 'Dangling XPath "$ref" failed at "$segment" from <${el.name.qualified}>',
      );
      current = found;
    }

    expect(current, isNotNull);
    final inCrossEntry = el.ancestors.any(
      (a) => a is XmlElement && a.name.local == 'crossEntry',
    );
    if (!inCrossEntry) {
      expect(
        docOrder[current!]!,
        lessThan(docOrder[el]!),
        reason:
            'Forward XStream reference "$ref" from <${el.name.qualified}> to <${current.name.qualified}>',
      );
    }
    resolvedPairs[el] = current!;
  }
  return resolvedPairs;
}

void main() {
  group('XML Round-Trip Preserved Sections & XStream References', () {
    test(
      'Rewrites ID_REFERENCES inside <dashboards>, <settings>, and <security> children into valid backward XPaths and preserves root element order',
      () {
        const idRefDesktopXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client id="1">
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities id="2">
    <security id="3">
      <uuid>sec-cw8</uuid>
      <name>Amundi MSCI World</name>
      <currencyCode>EUR</currencyCode>
      <prices id="4">
        <price t="2025-01-10" v="50000000000"/>
      </prices>
      <attributes id="5">
        <map id="6">
          <entry>
            <attribute-type reference="36"/>
            <string>EU</string>
          </entry>
        </map>
      </attributes>
      <events id="40">
        <event id="41">
          <date>2024-06-10</date>
          <type>STOCK_SPLIT</type>
          <details>10:1</details>
        </event>
      </events>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists id="7"/>
  <accounts id="8">
    <account id="9">
      <uuid>acc-cash</uuid>
      <name>PEA Cash</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions id="10"/>
    </account>
  </accounts>
  <portfolios id="11">
    <portfolio id="12">
      <uuid>port-pea</uuid>
      <name>PEA Depot</name>
      <isRetired>false</isRetired>
      <referenceAccount reference="9"/>
      <transactions id="13"/>
    </portfolio>
  </portfolios>
  <plans id="14"/>
  <taxonomies id="15">
    <taxonomy id="16">
      <id>tax-assets</id>
      <name>Asset Classes</name>
      <dimensions id="17"/>
      <root id="18">
        <id>cls-root</id>
        <name>Root</name>
        <children id="19">
          <classification id="20">
            <id>cls-equity</id>
            <name>Equity</name>
            <parent reference="18"/>
            <children id="21"/>
            <assignments id="22"/>
            <weight>10000</weight>
            <rank>0</rank>
          </classification>
        </children>
        <assignments id="23"/>
        <weight>10000</weight>
        <rank>0</rank>
      </root>
    </taxonomy>
  </taxonomies>
  <dashboards id="24">
    <dashboard id="25" name="PC Overview">
      <configuration id="26">
        <entry>
          <string>REPORTING_PERIOD</string>
          <string>L1Y0</string>
        </entry>
      </configuration>
      <columns id="27">
        <column id="28">
          <weight>1</weight>
          <widgets id="29">
            <widget id="30" type="TTWROR">
              <label>Return</label>
              <configuration reference="26"/>
              <security reference="3"/>
              <account reference="9"/>
              <portfolio reference="12"/>
              <taxonomy reference="16"/>
              <classification reference="20"/>
            </widget>
            <widget id="31" type="HEADING">
              <label>Heading</label>
              <configuration reference="26"/>
            </widget>
          </widgets>
        </column>
      </columns>
    </dashboard>
  </dashboards>
  <properties id="32">
    <entry>
      <string>desktop.key</string>
      <string>desktop.val</string>
    </entry>
  </properties>
  <settings id="33">
    <bookmarks id="34">
      <bookmark id="35">
        <label>Yahoo</label>
        <pattern>https://finance.yahoo.com/quote/{tickerSymbol}</pattern>
      </bookmark>
    </bookmarks>
    <attributeTypes id="38">
      <attribute-type id="36">
        <id>region</id>
        <name>Region</name>
      </attribute-type>
    </attributeTypes>
    <configurationSets id="37">
      <entry>
        <string>primary-dashboard</string>
        <dashboard reference="25"/>
      </entry>
      <entry>
        <string>default-bookmark</string>
        <bookmark reference="35"/>
      </entry>
    </configurationSets>
  </settings>
</client>''';

        final client = PortfolioXmlCodec.decodeXml(idRefDesktopXml);
        expect(client.securities.single.events, hasLength(1));
        expect(client.securities.single.events.single.splitRatio, closeTo(10.0, 1e-6));

        final reEncoded = PortfolioXmlCodec.encodeXml(client);
        final doc = XmlDocument.parse(reEncoded);

        // 1. Root section order must keep <dashboards> -> <properties> -> <settings>.
        final rootTags = doc.rootElement.childElements.map((e) => e.name.local).toList();
        expect(
          rootTags,
          [
            'version',
            'baseCurrency',
            'securities',
            'watchlists',
            'accounts',
            'portfolios',
            'plans',
            'taxonomies',
            'dashboards',
            'properties',
            'settings',
          ],
        );

        // 2. Every single XStream reference in the entire XML must resolve backward cleanly.
        final resolved = validateAllXStreamRelativeReferences(doc);

        // Verify specific widget references point to the real emitted domain targets.
        final widget = doc.rootElement
            .getElement('dashboards')!
            .getElement('dashboard')!
            .getElement('columns')!
            .getElement('column')!
            .getElement('widgets')!
            .childElements
            .first;

        final secRefTarget = resolved[widget.getElement('security')!]!;
        expect(secRefTarget.getElement('uuid')?.innerText, 'sec-cw8');

        final accRefTarget = resolved[widget.getElement('account')!]!;
        expect(accRefTarget.getElement('uuid')?.innerText, 'acc-cash');

        final portRefTarget = resolved[widget.getElement('portfolio')!]!;
        expect(portRefTarget.getElement('uuid')?.innerText, 'port-pea');

        final taxRefTarget = resolved[widget.getElement('taxonomy')!]!;
        expect(taxRefTarget.getElement('id')?.innerText, 'tax-assets');

        final clsRefTarget = resolved[widget.getElement('classification')!]!;
        expect(clsRefTarget.getElement('id')?.innerText, 'cls-equity');

        final cfgRefTarget = resolved[widget.getElement('configuration')!]!;
        expect(cfgRefTarget.name.local, 'configuration');
        expect(cfgRefTarget.innerText, contains('REPORTING_PERIOD'));

        // Forward reference from <security><attributes> to <settings><attribute-type>
        // must have been materialized on first use in <security> and referenced backward in <settings>!
        final settingsAttrType = doc.rootElement
            .getElement('settings')!
            .getElement('attributeTypes')!
            .getElement('attribute-type')!;
        expect(settingsAttrType.getAttribute('reference'), isNotNull);
        final resolvedAttrType = resolved[settingsAttrType]!;
        expect(resolvedAttrType.getElement('id')?.innerText, 'region');

        // 3. Second round-trip stays 100% valid and preserves all references & events.
        final client2 = PortfolioXmlCodec.decodeXml(reEncoded);
        expect(client2.securities.single.events, hasLength(1));
        final reEncoded2 = PortfolioXmlCodec.encodeXml(client2);
        validateAllXStreamRelativeReferences(XmlDocument.parse(reEncoded2));
      },
    );

    test(
      'Rewrites relative XPaths in <dashboards> when inline crossEntry <portfolio> moves to canonical <portfolios> and drops dangling refs when entities are deleted',
      () {
        const inlinePortfolioXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client>
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security>
      <uuid>sec-1</uuid>
      <name>ETF 1</name>
      <currencyCode>EUR</currencyCode>
      <prices/>
      <isRetired>false</isRetired>
    </security>
    <security>
      <uuid>sec-2</uuid>
      <name>ETF 2</name>
      <currencyCode>EUR</currencyCode>
      <prices/>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists/>
  <accounts>
    <account>
      <uuid>acc-1</uuid>
      <name>Cash</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions>
        <account-transaction>
          <uuid>atx-1</uuid>
          <date>2025-01-10T10:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          <security reference="../../../../../securities/security"/>
          <crossEntry class="buysell">
            <portfolio>
              <uuid>port-inline</uuid>
              <name>Inline Depot</name>
              <isRetired>false</isRetired>
              <referenceAccount reference="../../../../.."/>
              <transactions>
                <portfolio-transaction>
                  <uuid>ptx-1</uuid>
                  <date>2025-01-10T10:00</date>
                  <currencyCode>EUR</currencyCode>
                  <amount>10000</amount>
                  <security reference="../../../../../../../../../securities/security"/>
                  <crossEntry class="buysell" reference="../../../.."/>
                  <shares>100000000</shares>
                  <type>BUY</type>
                </portfolio-transaction>
              </transactions>
            </portfolio>
            <portfolioTransaction reference="../portfolio/transactions/portfolio-transaction"/>
            <account reference="../../../.."/>
            <accountTransaction reference="../.."/>
          </crossEntry>
          <shares>100000000</shares>
          <type>BUY</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios>
    <portfolio reference="../../accounts/account/transactions/account-transaction/crossEntry/portfolio"/>
  </portfolios>
  <plans/>
  <taxonomies/>
  <dashboards>
    <dashboard name="Main">
      <columns>
        <column>
          <widgets>
            <widget type="HOLDINGS">
              <portfolio reference="../../../../../../../accounts/account/transactions/account-transaction/crossEntry/portfolio"/>
              <security reference="../../../../../../../securities/security[2]"/>
            </widget>
          </widgets>
        </column>
      </columns>
    </dashboard>
  </dashboards>
  <properties/>
</client>''';

        final client = PortfolioXmlCodec.decodeXml(inlinePortfolioXml);
        // Delete sec-2 on mobile to verify dangling reference cleanup too!
        client.securities.removeWhere((s) => s.uuid == 'sec-2');

        final reEncoded = PortfolioXmlCodec.encodeXml(client);
        final doc = XmlDocument.parse(reEncoded);
        final resolved = validateAllXStreamRelativeReferences(doc);

        final widget = doc.rootElement
            .getElement('dashboards')!
            .getElement('dashboard')!
            .getElement('columns')!
            .getElement('column')!
            .getElement('widgets')!
            .getElement('widget')!;

        // Portfolio ref now cleanly points to canonical /client/portfolios/portfolio!
        final portEl = widget.getElement('portfolio')!;
        expect(portEl.getAttribute('reference'), '../../../../../../../portfolios/portfolio');
        expect(resolved[portEl]!.getElement('uuid')?.innerText, 'port-inline');

        // Deleted sec-2 reference was omitted cleanly instead of leaving a broken XPath.
        expect(widget.getElement('security'), isNull);
      },
    );

    test('Official kommer.xml round-trips preserving section order, valid XPaths, and Security.events', () {
      final xml = File('test/fixtures/kommer.xml').readAsStringSync();
      final client = PortfolioXmlCodec.decodeXml(xml);

      // Stock split event in kommer.xml is now parsed into Security.events!
      final splitEvents = client.securities.expand((s) => s.events).where((e) => e.splitRatio != null).toList();
      expect(splitEvents, isNotEmpty);
      expect(splitEvents.first.splitRatio, closeTo(20.0, 1e-6));

      final reEncoded = PortfolioXmlCodec.encodeXml(client);
      final doc = XmlDocument.parse(reEncoded);
      final rootTags = doc.rootElement.childElements.map((e) => e.name.local).toList();
      expect(rootTags.indexOf('dashboards'), lessThan(rootTags.indexOf('properties')));
      expect(rootTags.indexOf('properties'), lessThan(rootTags.indexOf('settings')));

      validateAllXStreamRelativeReferences(doc);

      // Events survive XML -> Protobuf -> XML round-trip!
      final protoBytes = PortfolioProtobufCodec.encode(client);
      final fromProto = PortfolioProtobufCodec.decode(protoBytes);
      final protoSplits =
          fromProto.securities.expand((s) => s.events).where((e) => e.splitRatio != null).toList();
      expect(protoSplits.length, splitEvents.length);
      expect(protoSplits.first.splitRatio, closeTo(20.0, 1e-6));

      final backToXml = PortfolioXmlCodec.encodeXml(fromProto);
      final reparsedXml = PortfolioXmlCodec.decodeXml(backToXml);
      final xmlSplits =
          reparsedXml.securities.expand((s) => s.events).where((e) => e.splitRatio != null).toList();
      expect(xmlSplits.length, splitEvents.length);
    });
  });

  group('Atomic Format Conversion, Keystore Integrity & Cross-Format Guard', () {
    test(
      'Failed format conversion (I/O error or SafConflictException) leaves Keystore password and file untouched',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_atomic_convert_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final repo = _FailingConvertStorageRepository(baseDirOverride: tempDir);
        final vault = _InMemoryVaultService();

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(name: 'Cash', currencyCode: 'EUR')],
          portfolios: [Portfolio(name: 'Main')],
        );
        final encBytes = PortfolioXmlCodec.encodeBytes(
          client,
          format: PortfolioFileFormat.encryptedXml,
          password: 'original-password',
        );
        final (entry, _) = await repo.importBytes(
          displayName: 'Encrypted Test',
          bytes: encBytes,
          password: 'original-password',
        );
        await vault.savePortfolioPassword(entry.id, 'original-password');

        final ctrl = PortfolioController(
          repo,
          LiveQuoteService(),
          GoogleDriveSyncService(),
          vault: vault,
          autoInit: false,
        );
        addTearDown(ctrl.dispose);
        await ctrl.initialize();

        // 1. Fail decrypting to ZIP with an I/O error -> Keystore MUST NOT delete 'original-password'!
        repo.failNextConvertWith = const FileSystemException('Disk full');
        await expectLater(
          ctrl.convertActivePortfolioFormat(targetFormat: PortfolioFileFormat.zip),
          throwsA(isA<FileSystemException>()),
        );
        expect(await vault.readPortfolioPassword(entry.id), 'original-password');
        expect(ctrl.currentTestState.activeEntry!.format, PortfolioFileFormat.encryptedXml);

        // 2. Fail re-encrypting with a new password due to SAF conflict -> Keystore MUST NOT overwrite 'original-password'!
        repo.failNextConvertWith = SafConflictException(
          entry: entry,
          message: 'External SAF file modified',
        );
        await expectLater(
          ctrl.convertActivePortfolioFormat(
            targetFormat: PortfolioFileFormat.encryptedXml,
            password: 'new-unsaved-password',
          ),
          throwsA(isA<SafConflictException>()),
        );
        expect(await vault.readPortfolioPassword(entry.id), 'original-password');
        expect(ctrl.currentTestState.pendingSafConflict, 'External SAF file modified');
        expect(ctrl.currentTestState.activeEntry!.format, PortfolioFileFormat.encryptedXml);

        // 3. Verify disk file still decrypts with the untouched vault password!
        final storedPwd = await vault.readPortfolioPassword(entry.id);
        final reloaded = await repo.loadFromEntry(entry, password: storedPwd);
        expect(reloaded.format, PortfolioFileFormat.encryptedXml);
      },
    );

    test(
      'Converting .xml to encryptedProtobuf guards lossy desktop metadata, renames .xml to .portfolio, creates .bak, and syncs Keystore after save',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_xml_to_proto_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final vault = _InMemoryVaultService();

        final rawXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client>
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security>
      <uuid>sec-1</uuid>
      <name>Test ETF</name>
      <currencyCode>EUR</currencyCode>
      <prices/>
      <events>
        <event>
          <date>2024-05-01</date>
          <type>STOCK_SPLIT</type>
          <details>5:1</details>
        </event>
      </events>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists/>
  <accounts/>
  <portfolios/>
  <plans/>
  <taxonomies/>
  <dashboards>
    <dashboard name="Desktop Only"/>
  </dashboards>
  <properties/>
</client>''';

        final (entry, _) = await repo.importBytes(
          displayName: 'Plain XML Portfolio',
          bytes: Uint8List.fromList(utf8.encode(rawXml)),
        );
        expect(p.extension(entry.localPath), '.xml');
        final originalXmlPath = entry.localPath;

        final ctrl = PortfolioController(
          repo,
          LiveQuoteService(),
          GoogleDriveSyncService(),
          vault: vault,
          autoInit: false,
        );
        addTearDown(ctrl.dispose);
        await ctrl.initialize();

        // 1. Without explicit confirmation, cross-format XML -> Protobuf must throw LossyFormatConversionException!
        await expectLater(
          ctrl.convertActivePortfolioFormat(
            targetFormat: PortfolioFileFormat.encryptedProtobuf,
            password: 'proto-password',
          ),
          throwsA(
            isA<LossyFormatConversionException>().having(
              (e) => e.lostFields,
              'lostFields',
              contains('<dashboards>'),
            ),
          ),
        );
        // Keystore & file untouched on rejected lossy conversion.
        expect(await vault.readPortfolioPassword(entry.id), isNull);
        expect(await File(originalXmlPath).exists(), isTrue);

        // 2. With allowLossyCrossFormatConversion: true, conversion succeeds atomically:
        //    - .xml renamed to .portfolio (no binary bytes in a .xml filename!)
        //    - old .xml removed and backed up in .bak
        //    - Keystore holds 'proto-password'
        //    - Security.events (STOCK_SPLIT 5:1) preserved in Protobuf!
        await ctrl.convertActivePortfolioFormat(
          targetFormat: PortfolioFileFormat.encryptedProtobuf,
          password: 'proto-password',
          allowLossyCrossFormatConversion: true,
        );

        final updated = ctrl.currentTestState.activeEntry!;
        expect(updated.format, PortfolioFileFormat.encryptedProtobuf);
        expect(p.extension(updated.localPath), '.portfolio');
        expect(await File(updated.localPath).exists(), isTrue);
        expect(await File(originalXmlPath).exists(), isFalse);
        expect(await vault.readPortfolioPassword(updated.id), 'proto-password');

        final backups = await repo.listBackupsFor(updated.id);
        expect(backups, isNotEmpty);

        final decoded = await repo.loadFromEntry(updated, password: 'proto-password');
        expect(decoded.format, PortfolioFileFormat.encryptedProtobuf);
        expect(decoded.client.securities.single.events, hasLength(1));
        expect(decoded.client.securities.single.events.single.splitRatio, closeTo(5.0, 1e-6));
      },
    );
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get currentTestState => state;
}
