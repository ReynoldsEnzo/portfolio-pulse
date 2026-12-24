import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:xml/xml.dart';

/// Resolves XStream ID_REFERENCES, relative XPaths, and absolute XPaths.
XmlElement _resolveRef(
  XmlElement el,
  Map<String, XmlElement> idMap, [
  int depth = 0,
]) {
  if (depth > 32) {
    throw StateError('Cyclic XStream reference on <${el.name.qualified}>');
  }
  final ref = el.getAttribute('reference');
  if (ref == null || ref.isEmpty) return el;

  if (idMap.containsKey(ref)) {
    final target = idMap[ref]!;
    return target.getAttribute('reference') != null
        ? _resolveRef(target, idMap, depth + 1)
        : target;
  }

  XmlElement? current = el;
  var segments = ref.split('/');
  if (ref.startsWith('/')) {
    current = el.document?.rootElement;
    segments = segments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty && current != null) {
      final rootMatch = RegExp(r'^([^\[]+)(?:\[(\d+)\])?$').firstMatch(segments.first);
      if (rootMatch != null &&
          rootMatch.group(1) == current.name.local &&
          (rootMatch.group(2) == null || int.parse(rootMatch.group(2)!) == 1)) {
        segments = segments.sublist(1);
      }
    }
  }

  for (final segment in segments) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      current = current?.parentElement;
      if (current == null) {
        throw StateError('Broken XPath "$ref" climbed above root from <${el.name.qualified}>');
      }
      continue;
    }
    final match = RegExp(r'^([^\[]+)(?:\[(\d+)\])?$').firstMatch(segment);
    if (match == null) {
      throw StateError('Invalid XPath segment "$segment" in "$ref"');
    }
    final tagName = match.group(1)!;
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
    if (found == null) {
      throw StateError('Dangling XPath "$ref" at "$segment" from <${el.name.qualified}>');
    }
    current = found;
  }

  if (current != null && current.getAttribute('reference') != null) {
    return _resolveRef(current, idMap, depth + 1);
  }
  return current!;
}

/// Validates every XStream relative reference in [doc]:
/// - No leaked `_pp_xstream_*` internal attributes or numeric XStream `id` attrs.
/// - Every `reference` resolves cleanly and points backward (except crossEntry).
void _validateAllXStreamRefs(XmlDocument doc) {
  final docOrder = <XmlElement, int>{};
  int orderIdx = 0;
  for (final el in doc.descendants.whereType<XmlElement>()) {
    docOrder[el] = orderIdx++;
    expect(el.getAttribute('_pp_xstream_ref'), isNull);
    expect(el.getAttribute('_pp_xstream_anchor'), isNull);
    final rawId = el.getAttribute('id');
    if (rawId != null) {
      expect(RegExp(r'^\d+$').hasMatch(rawId), isFalse);
    }
  }

  final emptyIdMap = <String, XmlElement>{};
  for (final el in doc.descendants.whereType<XmlElement>()) {
    final ref = el.getAttribute('reference');
    if (ref == null) continue;
    expect(RegExp(r'^\d+$').hasMatch(ref), isFalse);
    final target = _resolveRef(el, emptyIdMap);
    final inCrossEntry = el.ancestors.any(
      (a) => a is XmlElement && a.name.local == 'crossEntry',
    );
    if (!inCrossEntry) {
      expect(
        docOrder[target]!,
        lessThan(docOrder[el]!),
        reason:
            'Forward XStream reference "$ref" from <${el.name.qualified}> to <${target.name.qualified}>',
      );
    }
  }
}

/// Canonical representation of an XML element after resolving XStream references
/// so two semantically equivalent Portfolio Performance XML documents produce
/// identical canonical trees regardless of inline-vs-reference layout or
/// object-field ordering.
class _CanonicalNode {
  final String tag;
  final Map<String, String> attrs;
  final String text;
  final List<_CanonicalNode> children;

  const _CanonicalNode({
    required this.tag,
    required this.attrs,
    required this.text,
    required this.children,
  });

  String signature() {
    final attrStr = attrs.entries.map((e) => '${e.key}=${e.value}').join(',');
    final childStr = children.map((c) => c.signature()).join(';');
    return '$tag{$attrStr}[$text]($childStr)';
  }
}

const Set<String> _orderedListTags = {
  'client',
  'securities',
  'watchlists',
  'accounts',
  'portfolios',
  'plans',
  'taxonomies',
  'prices',
  'events',
  'transactions',
  'units',
  'dimensions',
  'children',
  'assignments',
  'dashboards',
  'columns',
  'widgets',
  'bookmarks',
  'attributeTypes',
  'configurationSets',
  'configurations',
  'properties',
  'map',
  'data',
  'entry',
};

const Set<String> _refPointerParents = {
  'crossEntry',
  'assignment',
  'widget',
  'plan',
};

String? _childTextOf(XmlElement el, String tag) => el.getElement(tag)?.innerText.trim();

_CanonicalNode _canonicalize(
  XmlElement rawEl,
  Map<String, XmlElement> idMap, {
  required String? parentTag,
  required Set<XmlElement> activeStack,
  bool ignoreDefaultUnnamedSecurity = false,
}) {
  final tag = rawEl.name.local;
  final hasRef = rawEl.getAttribute('reference') != null;

  // Represent domain-entity pointer fields by target UUID/ID rather than
  // re-expanding whole subtrees (which would duplicate entities or cycle).
  final isDomainRefField = tag == 'referenceAccount' ||
      tag == 'parent' ||
      tag == 'investmentVehicle' ||
      (tag == 'security' &&
          (parentTag == 'account-transaction' ||
              parentTag == 'portfolio-transaction' ||
              parentTag == 'plan' ||
              parentTag == 'widget' ||
              (parentTag == 'securities' &&
                  rawEl.parentElement?.parentElement?.name.local == 'watchlist'))) ||
      (_refPointerParents.contains(parentTag) &&
          (tag == 'account' ||
              tag == 'portfolio' ||
              tag == 'accountTransaction' ||
              tag == 'portfolioTransaction' ||
              tag == 'accountFrom' ||
              tag == 'accountTo' ||
              tag == 'portfolioFrom' ||
              tag == 'portfolioTo' ||
              tag == 'transactionFrom' ||
              tag == 'transactionTo' ||
              tag == 'taxonomy' ||
              tag == 'classification')) ||
      (parentTag == 'transactions' &&
          rawEl.parentElement?.parentElement?.name.local == 'plan' &&
          (tag == 'account-transaction' || tag == 'portfolio-transaction'));

  final resolved = hasRef ? _resolveRef(rawEl, idMap) : rawEl;

  if (isDomainRefField) {
    final targetKey = _childTextOf(resolved, 'uuid') ??
        _childTextOf(resolved, 'id') ??
        resolved.name.local;
    final attrs = <String, String>{};
    for (final a in rawEl.attributes) {
      final k = a.name.qualified;
      if (k == 'reference' || (k == 'id' && RegExp(r'^\d+$').hasMatch(a.value))) continue;
      attrs[k] = a.value;
    }
    return _CanonicalNode(
      tag: tag,
      attrs: Map<String, String>.fromEntries(
        attrs.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
      ),
      text: 'ref:$targetKey',
      children: const [],
    );
  }

  if (activeStack.contains(resolved)) {
    return _CanonicalNode(tag: tag, attrs: const {}, text: 'cycle:$tag', children: const []);
  }
  final nextStack = <XmlElement>{...activeStack, resolved};

  final attrs = <String, String>{};
  for (final a in resolved.attributes) {
    final k = a.name.qualified;
    if (k == 'reference' || (k == 'id' && RegExp(r'^\d+$').hasMatch(a.value))) continue;
    attrs[k] = a.value;
  }
  for (final a in rawEl.attributes) {
    final k = a.name.qualified;
    if (k == 'reference' || (k == 'id' && RegExp(r'^\d+$').hasMatch(a.value))) continue;
    attrs.putIfAbsent(k, () => a.value);
  }
  final sortedAttrs = Map<String, String>.fromEntries(
    attrs.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );

  final directText = resolved.children
      .whereType<XmlText>()
      .map((t) => t.value.trim())
      .where((t) => t.isNotEmpty)
      .join(' ');

  String normalizedText = directText;
  if (tag == 'updatedAt' && directText.isNotEmpty) {
    final parsed = DateTime.tryParse(directText);
    if (parsed != null) {
      normalizedText = parsed.toUtc().microsecondsSinceEpoch.toString();
    }
  } else if (tag == 'date' &&
      (parentTag == 'account-transaction' || parentTag == 'portfolio-transaction') &&
      directText.length >= 16) {
    normalizedText = directText.substring(0, 16);
  }

  final childNodes = <_CanonicalNode>[];
  for (final child in resolved.childElements) {
    final cTag = child.name.local;
    // Empty <events/> or empty optional <isin/> on <security> are semantically equivalent to absent.
    if (tag == 'security' &&
        (cTag == 'events' || cTag == 'isin') &&
        child.childElements.isEmpty &&
        child.innerText.trim().isEmpty &&
        child.getAttribute('reference') == null) {
      continue;
    }
    if (ignoreDefaultUnnamedSecurity &&
        tag == 'security' &&
        cTag == 'name' &&
        child.innerText.trim() == 'Unnamed Security') {
      continue;
    }
    childNodes.add(
      _canonicalize(
        child,
        idMap,
        parentTag: tag,
        activeStack: nextStack,
        ignoreDefaultUnnamedSecurity: ignoreDefaultUnnamedSecurity,
      ),
    );
  }

  if (!_orderedListTags.contains(tag)) {
    childNodes.sort((a, b) {
      final byTag = a.tag.compareTo(b.tag);
      return byTag != 0 ? byTag : a.signature().compareTo(b.signature());
    });
  }

  return _CanonicalNode(
    tag: tag,
    attrs: sortedAttrs,
    text: normalizedText,
    children: childNodes,
  );
}

List<String> _diffCanonical(_CanonicalNode expected, _CanonicalNode actual, String path) {
  final diffs = <String>[];
  if (expected.tag != actual.tag) {
    diffs.add('$path: tag mismatch <${expected.tag}> != <${actual.tag}>');
    return diffs;
  }
  if (expected.attrs.length != actual.attrs.length ||
      expected.attrs.entries.any((e) => actual.attrs[e.key] != e.value)) {
    diffs.add('$path: attrs mismatch ${expected.attrs} != ${actual.attrs}');
  }
  if (expected.text != actual.text) {
    diffs.add('$path: text mismatch "${expected.text}" != "${actual.text}"');
  }
  if (expected.children.length != actual.children.length) {
    final expTags = expected.children.map((c) => c.tag).toList();
    final actTags = actual.children.map((c) => c.tag).toList();
    diffs.add('$path: child count mismatch (${expected.children.length} vs ${actual.children.length}): '
        'expected=$expTags actual=$actTags');
    return diffs;
  }
  for (int i = 0; i < expected.children.length; i++) {
    final childTag = expected.children[i].tag;
    diffs.addAll(_diffCanonical(expected.children[i], actual.children[i], '$path/$childTag[$i]'));
  }
  return diffs;
}

Map<String, XmlElement> _buildIdMap(XmlDocument doc) {
  final idMap = <String, XmlElement>{};
  for (final el in doc.descendants.whereType<XmlElement>()) {
    final id = el.getAttribute('id');
    if (id != null && id.isNotEmpty) {
      idMap[id] = el;
    }
  }
  return idMap;
}

void main() {
  group('Golden Full-Document Lossless XML Round-Trip (All Fixtures)', () {
    final fixtureFiles = [
      ('test/fixtures/client69.xml', false),
      ('test/fixtures/kommer.xml', false),
      ('test/fixtures/client_with_id_references.xml', true),
      ('test/fixtures/client_with_relative_references.xml', true),
    ];

    for (final (fixturePath, hasOmittedSecurityName) in fixtureFiles) {
      test('decode($fixturePath) -> encode produces empty canonical diff and valid XPaths', () {
        final rawXml = File(fixturePath).readAsStringSync();
        final originalDoc = XmlDocument.parse(rawXml);

        final client = PortfolioXmlCodec.decodeXml(rawXml);
        final reEncoded = PortfolioXmlCodec.encodeXml(client);
        final reEncodedDoc = XmlDocument.parse(reEncoded);

        // 1. Every XStream reference in the re-encoded document must be valid and backward.
        _validateAllXStreamRefs(reEncodedDoc);

        // 2. Full-document canonical diff must be empty (zero desktop data dropped).
        final expectedTree = _canonicalize(
          originalDoc.rootElement,
          _buildIdMap(originalDoc),
          parentTag: null,
          activeStack: <XmlElement>{},
          ignoreDefaultUnnamedSecurity: hasOmittedSecurityName,
        );
        final actualTree = _canonicalize(
          reEncodedDoc.rootElement,
          _buildIdMap(reEncodedDoc),
          parentTag: null,
          activeStack: <XmlElement>{},
          ignoreDefaultUnnamedSecurity: hasOmittedSecurityName,
        );
        final diffs = _diffCanonical(expectedTree, actualTree, '/client');
        expect(diffs, isEmpty, reason: 'Canonical diff for $fixturePath:\n${diffs.take(20).join('\n')}');

        // 3. Second round-trip must be strictly byte-for-byte idempotent.
        final reEncodedTwice = PortfolioXmlCodec.encodeXml(PortfolioXmlCodec.decodeXml(reEncoded));
        expect(reEncodedTwice, equals(reEncoded));
      });
    }

    test('client69.xml preserves account/attributes, portfolio/attributes, and dividend exDate', () {
      final rawXml = File('test/fixtures/client69.xml').readAsStringSync();
      final client = PortfolioXmlCodec.decodeXml(rawXml);

      expect(client.accounts.single.preservedChildrenXml, isNotEmpty);
      expect(client.portfolios.single.preservedChildrenXml, isNotEmpty);
      expect(
        client.accounts.single.transactions.single.preservedChildrenXml.join('\n'),
        contains('<exDate>2019-05-23T00:00</exDate>'),
      );

      final reEncoded = PortfolioXmlCodec.encodeXml(client);
      final doc = XmlDocument.parse(reEncoded);
      final accEl = doc.rootElement.getElement('accounts')!.getElement('account')!;
      expect(accEl.getElement('attributes')?.getElement('map'), isNotNull);

      final accTxEl = accEl.getElement('transactions')!.getElement('account-transaction')!;
      expect(accTxEl.getElement('exDate')?.innerText, '2019-05-23T00:00');

      final portEl = doc.rootElement.getElement('portfolios')!.getElement('portfolio')!;
      expect(portEl.getElement('attributes')?.getElement('map'), isNotNull);

      // Cross-format guard must flag entity-level preserved XML metadata when converting to Protobuf.
      final lossy = client.getCrossFormatLossyFields(
        fromFormat: PortfolioFileFormat.xml,
        targetFormat: PortfolioFileFormat.protobuf,
      );
      expect(lossy, contains('XML entity metadata'));
    });

    test('kommer.xml preserves account/portfolio attributes and all classification/root data maps', () {
      final rawXml = File('test/fixtures/kommer.xml').readAsStringSync();
      final client = PortfolioXmlCodec.decodeXml(rawXml);

      final reEncoded = PortfolioXmlCodec.encodeXml(client);
      final doc = XmlDocument.parse(reEncoded);

      final accounts = doc.rootElement.getElement('accounts')!.findElements('account').toList();
      expect(accounts, hasLength(4));
      for (final acc in accounts) {
        expect(acc.getElement('attributes')?.getElement('map'), isNotNull);
      }

      final portfolios = doc.rootElement.getElement('portfolios')!.findElements('portfolio').toList();
      expect(portfolios, hasLength(2));
      for (final port in portfolios) {
        expect(port.getElement('attributes')?.getElement('map'), isNotNull);
      }

      final rootDataCount = doc.rootElement
          .getElement('taxonomies')!
          .findAllElements('root')
          .where((r) => r.getElement('data') != null)
          .length;
      final clsDataCount = doc.rootElement
          .getElement('taxonomies')!
          .findAllElements('classification')
          .where((c) => c.getElement('data') != null)
          .length;
      expect(rootDataCount, 5);
      expect(clsDataCount, 370);
    });

    test('Preserves unknown XML children and cross-section XStream refs on EVERY entity type', () {
      const comprehensiveIdRefXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client id="1">
  <version>69</version>
  <baseCurrency>EUR</baseCurrency>
  <securities id="2">
    <security id="3">
      <uuid>sec-1</uuid>
      <name>World ETF</name>
      <currencyCode>EUR</currencyCode>
      <prices id="4">
        <price t="2025-01-10" v="10000000000"/>
      </prices>
      <latest id="5" t="2025-01-10" v="10000000000">
        <high>10100000000</high>
        <low>9900000000</low>
        <volume>500</volume>
        <latestExtra>kept-latest</latestExtra>
      </latest>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists id="6">
    <watchlist id="7">
      <name>Core</name>
      <securities id="8">
        <security reference="3"/>
      </securities>
      <watchlistExtra>kept-watchlist</watchlistExtra>
    </watchlist>
  </watchlists>
  <accounts id="9">
    <account id="10">
      <uuid>acc-1</uuid>
      <name>Cash</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions id="11">
        <account-transaction id="12">
          <uuid>atx-1</uuid>
          <date>2025-01-10T10:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          <security reference="3"/>
          <crossEntry class="buysell" id="13">
            <portfolio reference="15"/>
            <portfolioTransaction reference="17"/>
            <account reference="10"/>
            <accountTransaction reference="12"/>
            <crossExtra>kept-cross</crossExtra>
          </crossEntry>
          <shares>100000000</shares>
          <units id="14">
            <unit type="FEE">
              <amount currency="EUR" amount="100"/>
              <unitExtra>kept-unit</unitExtra>
            </unit>
          </units>
          <type>BUY</type>
          <exDate>2025-01-08T00:00</exDate>
        </account-transaction>
      </transactions>
      <attributes id="30">
        <map id="31">
          <entry>
            <attribute-type reference="41"/>
            <string>MainBank</string>
          </entry>
        </map>
      </attributes>
    </account>
  </accounts>
  <portfolios id="140">
    <portfolio id="15">
      <uuid>port-1</uuid>
      <name>Broker</name>
      <isRetired>false</isRetired>
      <referenceAccount reference="10"/>
      <transactions id="16">
        <portfolio-transaction id="17">
          <uuid>ptx-1</uuid>
          <date>2025-01-10T10:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          <security reference="3"/>
          <crossEntry class="buysell" reference="13"/>
          <shares>100000000</shares>
          <type>BUY</type>
          <ptxExtra>kept-ptx</ptxExtra>
        </portfolio-transaction>
      </transactions>
      <attributes id="32">
        <map id="33">
          <entry>
            <attribute-type reference="41"/>
            <string>MainDepot</string>
          </entry>
        </map>
      </attributes>
    </portfolio>
  </portfolios>
  <plans id="18">
    <plan id="19">
      <name>Monthly DCA</name>
      <security reference="3"/>
      <portfolio reference="15"/>
      <account reference="10"/>
      <type>PURCHASE_OR_DELIVERY</type>
      <attributes id="34">
        <map id="35">
          <entry>
            <attribute-type reference="41"/>
            <string>AutoPlan</string>
          </entry>
        </map>
      </attributes>
      <autoGenerate>true</autoGenerate>
      <date>2025-02-01</date>
      <interval>1</interval>
      <amount>50000</amount>
      <fees>0</fees>
      <taxes>0</taxes>
      <transactions id="20">
        <portfolio-transaction reference="17"/>
      </transactions>
    </plan>
  </plans>
  <taxonomies id="21">
    <taxonomy id="22">
      <id>tax-1</id>
      <name>Allocation</name>
      <dimensions id="23"/>
      <root id="24">
        <id>cls-root</id>
        <name>Root</name>
        <children id="25">
          <classification id="26">
            <id>cls-eq</id>
            <name>Equities</name>
            <parent reference="24"/>
            <children id="27"/>
            <assignments id="28">
              <assignment id="29">
                <investmentVehicle class="security" reference="3"/>
                <weight>10000</weight>
                <rank>0</rank>
                <data>
                  <entry>
                    <string>assignKey</string>
                    <string>assignVal</string>
                  </entry>
                </data>
              </assignment>
            </assignments>
            <weight>10000</weight>
            <rank>0</rank>
            <data>
              <entry>
                <string>portfolioClassificationKey</string>
                <string>EQUITY</string>
              </entry>
            </data>
          </classification>
        </children>
        <assignments id="290"/>
        <weight>10000</weight>
        <rank>0</rank>
      </root>
      <taxonomyExtra>kept-taxonomy</taxonomyExtra>
    </taxonomy>
  </taxonomies>
  <properties id="39"/>
  <settings id="40">
    <attributeTypes id="42">
      <attribute-type id="41">
        <id>broker-label</id>
        <name>Broker Label</name>
      </attribute-type>
    </attributeTypes>
  </settings>
</client>''';

      final client = PortfolioXmlCodec.decodeXml(comprehensiveIdRefXml);
      final reEncoded = PortfolioXmlCodec.encodeXml(client);
      final doc = XmlDocument.parse(reEncoded);

      _validateAllXStreamRefs(doc);

      expect(reEncoded, contains('<latestExtra>kept-latest</latestExtra>'));
      expect(reEncoded, contains('<watchlistExtra>kept-watchlist</watchlistExtra>'));
      expect(reEncoded, contains('<crossExtra>kept-cross</crossExtra>'));
      expect(reEncoded, contains('<unitExtra>kept-unit</unitExtra>'));
      expect(reEncoded, contains('<exDate>2025-01-08T00:00</exDate>'));
      expect(reEncoded, contains('<ptxExtra>kept-ptx</ptxExtra>'));
      expect(reEncoded, contains('<type>PURCHASE_OR_DELIVERY</type>'));
      expect(reEncoded, contains('<taxonomyExtra>kept-taxonomy</taxonomyExtra>'));
      expect(reEncoded, contains('<string>assignKey</string>'));
      expect(reEncoded, contains('<string>EQUITY</string>'));
      expect(reEncoded, contains('<string>MainBank</string>'));
      expect(reEncoded, contains('<string>MainDepot</string>'));
      expect(reEncoded, contains('<string>AutoPlan</string>'));

      // Shared <attribute-type> referenced by account, portfolio, plan, and settings
      // must materialize once in <account> and be referenced backward everywhere else.
      final settingsAttrType = doc.rootElement
          .getElement('settings')!
          .getElement('attributeTypes')!
          .getElement('attribute-type')!;
      expect(settingsAttrType.getAttribute('reference'), isNotNull);
      final resolvedTarget = _resolveRef(settingsAttrType, <String, XmlElement>{});
      expect(resolvedTarget.getElement('id')?.innerText, 'broker-label');

      // Second round-trip remains strictly identical.
      expect(
        PortfolioXmlCodec.encodeXml(PortfolioXmlCodec.decodeXml(reEncoded)),
        equals(reEncoded),
      );
    });
  });

  group('Strict XStream Reference Resolution (No Silent Transaction Deletion)', () {
    String buildPortfolioTxXml(String securityElementXml) => '''<?xml version="1.0" encoding="UTF-8"?>
<client>
  <version>69</version>
  <baseCurrency>EUR</baseCurrency>
  <securities>
    <security>
      <uuid>sec-1</uuid>
      <name>MSCI World</name>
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
            <portfolio reference="../../../../../../portfolios/portfolio"/>
            <portfolioTransaction reference="../../../../../../portfolios/portfolio/transactions/portfolio-transaction"/>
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
    <portfolio>
      <uuid>port-1</uuid>
      <name>Depot</name>
      <isRetired>false</isRetired>
      <referenceAccount reference="../../../accounts/account"/>
      <transactions>
        <portfolio-transaction>
          <uuid>ptx-1</uuid>
          <date>2025-01-10T10:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          $securityElementXml
          <crossEntry class="buysell" reference="../../../../../accounts/account/transactions/account-transaction/crossEntry"/>
          <shares>100000000</shares>
          <type>BUY</type>
        </portfolio-transaction>
      </transactions>
    </portfolio>
  </portfolios>
  <plans/>
  <taxonomies/>
  <properties/>
</client>''';

    test('Throws FormatException when portfolio-transaction security relative XPath is out of bounds', () {
      final xml = buildPortfolioTxXml('<security reference="../../../../../securities/security[99]"/>');
      expect(
        () => PortfolioXmlCodec.decodeXml(xml),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('ptx-1'), contains('unresolvable <security>')),
          ),
        ),
      );
    });

    test('Throws FormatException when portfolio-transaction security uses unsupported XPath predicate', () {
      final xml = buildPortfolioTxXml(
        '<security reference="../../../../../securities/security[@uuid=\'sec-1\']"/>',
      );
      expect(() => PortfolioXmlCodec.decodeXml(xml), throwsA(isA<FormatException>()));
    });

    test('Throws FormatException when portfolio-transaction security element is missing', () {
      final xml = buildPortfolioTxXml('');
      expect(
        () => PortfolioXmlCodec.decodeXml(xml),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('ptx-1'), contains('missing required <security>')),
          ),
        ),
      );
    });

    test('Throws FormatException when portfolio-transaction security points to a non-security element', () {
      final xml = buildPortfolioTxXml('<security reference="../../../../../accounts/account"/>');
      expect(() => PortfolioXmlCodec.decodeXml(xml), throwsA(isA<FormatException>()));
    });

    test('Throws FormatException when portfolio-transaction security ID_REFERENCES target is missing', () {
      const brokenIdRefXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client id="1">
  <version>69</version>
  <baseCurrency>EUR</baseCurrency>
  <securities id="2">
    <security id="3">
      <uuid>sec-1</uuid>
      <name>MSCI World</name>
      <currencyCode>EUR</currencyCode>
      <prices id="4"/>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists id="5"/>
  <accounts id="6"/>
  <portfolios id="7">
    <portfolio id="8">
      <uuid>port-1</uuid>
      <name>Depot</name>
      <isRetired>false</isRetired>
      <transactions id="9">
        <portfolio-transaction id="10">
          <uuid>ptx-broken-id</uuid>
          <date>2025-01-10T10:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          <security reference="999"/>
          <shares>100000000</shares>
          <type>DELIVERY_INBOUND</type>
        </portfolio-transaction>
      </transactions>
    </portfolio>
  </portfolios>
  <plans id="11"/>
  <taxonomies id="12"/>
  <properties id="13"/>
</client>''';
      expect(() => PortfolioXmlCodec.decodeXml(brokenIdRefXml), throwsA(isA<FormatException>()));
    });

    test('Throws FormatException when account-transaction security reference cannot be resolved', () {
      const brokenDividendXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client>
  <version>69</version>
  <baseCurrency>EUR</baseCurrency>
  <securities/>
  <watchlists/>
  <accounts>
    <account>
      <uuid>acc-1</uuid>
      <name>Cash</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions>
        <account-transaction>
          <uuid>atx-div-broken</uuid>
          <date>2025-05-27T00:00</date>
          <currencyCode>EUR</currencyCode>
          <amount>1000</amount>
          <security reference="../../../../../securities/security"/>
          <shares>100000000</shares>
          <type>DIVIDENDS</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios/>
  <plans/>
  <taxonomies/>
  <properties/>
</client>''';
      expect(
        () => PortfolioXmlCodec.decodeXml(brokenDividendXml),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('atx-div-broken'), contains('unresolvable <security>')),
          ),
        ),
      );
    });

    test('Throws FormatException when a portfolio-transaction reference itself cannot be resolved', () {
      const brokenTxRefXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client>
  <version>69</version>
  <baseCurrency>EUR</baseCurrency>
  <securities/>
  <watchlists/>
  <accounts/>
  <portfolios>
    <portfolio>
      <uuid>port-1</uuid>
      <name>Depot</name>
      <isRetired>false</isRetired>
      <transactions>
        <portfolio-transaction reference="../../nonexistent/tx"/>
      </transactions>
    </portfolio>
  </portfolios>
  <plans/>
  <taxonomies/>
  <properties/>
</client>''';
      expect(() => PortfolioXmlCodec.decodeXml(brokenTxRefXml), throwsA(isA<FormatException>()));
    });

    test('Resolves valid absolute XPath with explicit root index predicate (/client[1]/...)', () {
      final xml = buildPortfolioTxXml('<security reference="/client[1]/securities/security[1]"/>');
      final client = PortfolioXmlCodec.decodeXml(xml);
      expect(client.portfolios.single.transactions, hasLength(1));
      expect(client.portfolios.single.transactions.single.securityUuid, 'sec-1');
    });
  });
}
