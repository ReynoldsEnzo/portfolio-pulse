import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:xml/xml.dart';

Uint8List _encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  while (true) {
    if ((v & ~0x7F) == 0) {
      out.add(v & 0x7F);
      break;
    }
    out.add((v & 0x7F) | 0x80);
    v = v >>> 7;
  }
  return Uint8List.fromList(out);
}

List<int> _varintField(int fieldNumber, int value) => [
      ..._encodeVarint((fieldNumber << 3) | 0),
      ..._encodeVarint(value),
    ];

List<int> _bytesField(int fieldNumber, List<int> data) => [
      ..._encodeVarint((fieldNumber << 3) | 2),
      ..._encodeVarint(data.length),
      ...data,
    ];

List<int> _stringField(int fieldNumber, String value) =>
    _bytesField(fieldNumber, utf8.encode(value));

Uint8List _wrapProto(List<int> body) =>
    Uint8List.fromList([...utf8.encode('PPPBV1'), ...body]);

List<int> _buildClassificationNode({
  required String id,
  String? parentId,
  required String name,
}) {
  return [
    ..._stringField(1, id),
    if (parentId != null) ..._stringField(2, parentId),
    ..._stringField(3, name),
  ];
}

Uint8List _buildTaxonomyChainProtobuf({
  required int depth,
  required bool reverseOrder,
  bool closeCycle = false,
}) {
  final nodes = <List<int>>[];
  for (int i = 0; i < depth; i++) {
    final parentId = i == 0
        ? (closeCycle ? 'cls-${depth - 1}' : null)
        : 'cls-${i - 1}';
    nodes.add(
      _buildClassificationNode(
        id: 'cls-$i',
        parentId: parentId,
        name: 'Level $i',
      ),
    );
  }
  final orderedNodes = reverseOrder ? nodes.reversed.toList() : nodes;
  final taxBody = <int>[
    ..._stringField(1, 'tax-deep'),
    ..._stringField(2, 'Deep Taxonomy'),
    for (final n in orderedNodes) ..._bytesField(5, n),
  ];
  return _wrapProto([
    ..._varintField(1, 66),
    ..._bytesField(8, taxBody),
  ]);
}

Uint8List _buildPdfFromStreams(List<List<int>> streams, {bool raw = false}) {
  final buf = BytesBuilder(copy: false);
  buf.add(latin1.encode('%PDF-1.4\n'));
  for (int i = 0; i < streams.length; i++) {
    final data = streams[i];
    buf.add(
      latin1.encode(
        '${i + 1} 0 obj\n<< ${raw ? '' : '/Filter /FlateDecode '}/Length ${data.length} >>\nstream\n',
      ),
    );
    buf.add(data);
    buf.add(latin1.encode('\nendstream\nendobj\n'));
  }
  buf.add(latin1.encode('%%EOF\n'));
  return buf.toBytes();
}

void main() {
  group('Adversarial DAG XML DoS & Fuzzing', () {
    test('30-level binary XStream DAG in <taxonomies> classifications decodes in linear time', () {
      // Without per-taxonomy visited deduplication, 30 levels of dual references
      // expands to 2^30 (~1 billion) Classification objects and OOMs/hangs.
      final buf = StringBuffer()
        ..writeln('<client id="1">')
        ..writeln('  <version>66</version>')
        ..writeln('  <baseCurrency>EUR</baseCurrency>')
        ..writeln('  <taxonomies>')
        ..writeln('    <taxonomy>')
        ..writeln('      <id>tax-dag</id>')
        ..writeln('      <name>DAG Taxonomy</name>')
        ..writeln('      <root id="100">')
        ..writeln('        <id>c-0</id>')
        ..writeln('        <name>L0</name>')
        ..writeln('        <children>');
      for (int i = 1; i <= 30; i++) {
        buf.writeln('          <classification id="${100 + i}">');
        buf.writeln('            <id>c-$i</id>');
        buf.writeln('            <name>L$i</name>');
        buf.writeln('            <children>');
      }
      buf.writeln('              <classification id="131"><id>leaf</id><name>Leaf</name><children/></classification>');
      for (int i = 30; i >= 1; i--) {
        // Duplicate sibling reference to the next level creates a 2^30 DAG!
        buf.writeln('              <classification reference="${100 + i + 1}"/>');
        buf.writeln('            </children>');
        buf.writeln('          </classification>');
      }
      buf
        ..writeln('          <classification reference="101"/>')
        ..writeln('        </children>')
        ..writeln('      </root>')
        ..writeln('    </taxonomy>')
        ..writeln('  </taxonomies>')
        ..writeln('</client>');

      final sw = Stopwatch()..start();
      final client = PortfolioXmlCodec.decodeXml(buf.toString());
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(client.taxonomies, hasLength(1));
      // Count total Classification nodes in decoded tree (must be <= 32, never 2^30).
      int count = 0;
      final stack = <Classification>[client.taxonomies.single.root];
      while (stack.isNotEmpty) {
        final cur = stack.removeLast();
        count++;
        stack.addAll(cur.children);
      }
      expect(count, lessThanOrEqualTo(32));

      // Re-encoding must also succeed linearly without exponential expansion.
      final encoded = PortfolioXmlCodec.encodeXml(client);
      expect(encoded, contains('DAG Taxonomy'));
    });

    test('30-level binary DAG via shared <children reference="..."/> in taxonomy stays linear', () {
      final buf = StringBuffer()
        ..writeln('<client id="1">')
        ..writeln('  <version>66</version>')
        ..writeln('  <baseCurrency>EUR</baseCurrency>')
        ..writeln('  <taxonomies>')
        ..writeln('    <taxonomy>')
        ..writeln('      <name>Shared Children DAG</name>')
        ..writeln('      <root id="200">')
        ..writeln('        <id>r</id>')
        ..writeln('        <name>Root</name>')
        ..writeln('        <children id="300">');
      for (int i = 1; i <= 30; i++) {
        buf.writeln('          <classification id="${200 + i}">');
        buf.writeln('            <id>n-$i</id>');
        buf.writeln('            <name>N$i</name>');
        buf.writeln('            <children id="${300 + i}">');
      }
      buf.writeln('              <classification id="231"><id>leaf</id><name>Leaf</name><children/></classification>');
      for (int i = 30; i >= 1; i--) {
        buf.writeln('            </children>');
        buf.writeln('          </classification>');
        buf.writeln('          <classification id="${400 + i}">');
        buf.writeln('            <id>dup-$i</id>');
        buf.writeln('            <name>Dup$i</name>');
        buf.writeln('            <children reference="${300 + i}"/>');
        buf.writeln('          </classification>');
      }
      buf
        ..writeln('        </children>')
        ..writeln('      </root>')
        ..writeln('    </taxonomy>')
        ..writeln('  </taxonomies>')
        ..writeln('</client>');

      final sw = Stopwatch()..start();
      final client = PortfolioXmlCodec.decodeXml(buf.toString());
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(client.taxonomies, hasLength(1));
    });

    test('30-level ternary DAG via relative XPath references in preserved XML stays linear', () {
      final buf = StringBuffer()
        ..writeln('<client>')
        ..writeln('  <version>66</version>')
        ..writeln('  <baseCurrency>EUR</baseCurrency>')
        ..writeln('  <properties>');
      for (int i = 0; i < 30; i++) {
        buf.writeln('    <entry>');
        buf.writeln('      <a reference="../../entry[${i + 2}]"/>');
        buf.writeln('      <b reference="../../entry[${i + 2}]"/>');
        buf.writeln('      <c reference="../../entry[${i + 2}]"/>');
        buf.writeln('    </entry>');
      }
      buf
        ..writeln('    <entry><string>k</string><string>v</string></entry>')
        ..writeln('  </properties>')
        ..writeln('  <settings><boom reference="../../properties/entry"/></settings>')
        ..writeln('</client>');

      final sw = Stopwatch()..start();
      final client = PortfolioXmlCodec.decodeXml(buf.toString());
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(client.preservedSections['settings'], isNotNull);
      expect(client.preservedSections['settings']!.length, lessThan(25000));
    });

    test('overflowing XPath predicate index and overly deep taxonomy XML throw FormatException', () {
      const hugePredicateXml = '''
<client>
  <version>66</version>
  <baseCurrency>EUR</baseCurrency>
  <settings>
    <ref reference="/client/securities/security[99999999999999999999999999999]"/>
  </settings>
</client>''';
      expect(
        () => PortfolioXmlCodec.decodeXml(hugePredicateXml),
        throwsA(isA<FormatException>()),
      );

      final deepBuf = StringBuffer()
        ..write('<client><version>66</version><baseCurrency>EUR</baseCurrency>')
        ..write('<taxonomies><taxonomy><id>t</id><name>Deep</name><root><id>c0</id><name>0</name>');
      for (int i = 1; i <= 150; i++) {
        deepBuf.write('<children><classification><id>c$i</id><name>$i</name>');
      }
      for (int i = 150; i >= 1; i--) {
        deepBuf.write('</classification></children>');
      }
      deepBuf.write('</root></taxonomy></taxonomies></client>');

      expect(
        () => PortfolioXmlCodec.decodeXml(deepBuf.toString()),
        throwsA(isA<FormatException>()),
      );
    });

    test('deterministic XML fuzzing never triggers StackOverflowError or RangeError', () {
      final rng = Random(0x5EED_0001);
      final tags = [
        'security',
        'account',
        'portfolio',
        'classification',
        'children',
        'entry',
        'settings',
        'unit',
      ];
      for (int iter = 0; iter < 80; iter++) {
        final buf = StringBuffer()
          ..write('<client id="1"><version>66</version><baseCurrency>EUR</baseCurrency>')
          ..write('<properties>');
        final nodeCount = 5 + rng.nextInt(15);
        for (int n = 0; n < nodeCount; n++) {
          final tag = tags[rng.nextInt(tags.length)];
          final targetId = 10 + rng.nextInt(nodeCount + 2);
          buf.write('<$tag id="${10 + n}">');
          if (rng.nextBool()) {
            buf.write('<r1 reference="$targetId"/>');
          }
          if (rng.nextBool()) {
            buf.write('<r2 reference="../${tags[rng.nextInt(tags.length)]}[${rng.nextInt(5)}]"/>');
          }
          buf.write('</$tag>');
        }
        buf.write('</properties><settings><entry reference="${10 + rng.nextInt(nodeCount)}"/></settings></client>');

        try {
          PortfolioXmlCodec.decodeXml(buf.toString());
        } on FormatException {
          // Expected on unresolved/invalid references
        } on XmlException {
          // Expected on malformed XML
        }
      }
    });
  });

  group('Adversarial Deep Protobuf Trees & Fuzzing', () {
    test('forward-order 5,000-node deep protobuf taxonomy rejects quickly with FormatException', () {
      final payload = _buildTaxonomyChainProtobuf(depth: 5000, reverseOrder: false);
      final sw = Stopwatch()..start();
      expect(
        () => PortfolioProtobufCodec.decode(payload),
        throwsA(isA<FormatException>()),
      );
      sw.stop();
      // Union-Find + iterative depth check must reject in O(N), not O(N^2) or StackOverflow.
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    test('reverse-order 5,000-node deep protobuf taxonomy rejects quickly without StackOverflowError', () {
      final payload = _buildTaxonomyChainProtobuf(depth: 5000, reverseOrder: true);
      final sw = Stopwatch()..start();
      expect(
        () => PortfolioProtobufCodec.decode(payload),
        throwsA(isA<FormatException>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    test('5,000-node cyclic protobuf taxonomy breaks cycle in O(N) and rejects excessive depth', () {
      final payload = _buildTaxonomyChainProtobuf(
        depth: 5000,
        reverseOrder: false,
        closeCycle: true,
      );
      final sw = Stopwatch()..start();
      expect(
        () => PortfolioProtobufCodec.decode(payload),
        throwsA(isA<FormatException>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    test('valid depth-100 protobuf taxonomy decodes and round-trips safely', () {
      final payload = _buildTaxonomyChainProtobuf(depth: 100, reverseOrder: true);
      final decoded = PortfolioProtobufCodec.decode(payload);
      expect(decoded.taxonomies, hasLength(1));
      final reencoded = PortfolioProtobufCodec.encode(decoded);
      final roundTripped = PortfolioProtobufCodec.decode(reencoded);
      expect(roundTripped.taxonomies, hasLength(1));
    });

    test('deterministic Protobuf fuzzing never crashes with RangeError or StackOverflowError', () {
      final rng = Random(0x5EED_0002);
      for (int iter = 0; iter < 200; iter++) {
        final len = rng.nextInt(512);
        final body = Uint8List(len);
        for (int i = 0; i < len; i++) {
          body[i] = rng.nextInt(256);
        }
        final payload = _wrapProto(body);
        try {
          PortfolioProtobufCodec.decode(payload);
        } on FormatException {
          // Expected on malformed protobuf bytes
        }
      }
    });
  });

  group('Adversarial Huge PDecimalValue DoS', () {
    test('64 KB PDecimalValue unscaled payload rejects immediately with FormatException', () {
      final hugeBytes = Uint8List(65536)..fillRange(0, 65536, 0x7F);
      final wire = Uint8List.fromList([
        ..._varintField(1, 8),
        ..._bytesField(3, hugeBytes),
      ]);

      final sw = Stopwatch()..start();
      expect(
        () => PortfolioProtobufCodec.decodeDecimalValue(wire),
        throwsA(isA<FormatException>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(200));
    });

    test('64 KB sign-extended PDecimalValue and decodeSignedBigInt reject immediately', () {
      final paddedZero = Uint8List(65536);
      paddedZero[65535] = 0x01;
      final paddedNeg = Uint8List(65536)..fillRange(0, 65536, 0xFF);
      paddedNeg[65535] = 0xFE;

      final sw = Stopwatch()..start();
      expect(
        () => PortfolioProtobufCodec.decodeSignedBigInt(paddedZero),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => PortfolioProtobufCodec.decodeSignedBigInt(paddedNeg),
        throwsA(isA<FormatException>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(200));
    });

    test('huge PDecimalValue inside full PClient transaction (even when shadowed by later small field 3) rejects', () {
      final hugeBytes = Uint8List(32768)..fillRange(0, 32768, 0x42);
      final poisonedDecimal = [
        ..._varintField(1, 4),
        ..._bytesField(3, hugeBytes),
        ..._bytesField(3, [1]), // Attempt to shadow huge field 3
      ];
      final unit = [
        ..._varintField(1, 0),
        ..._varintField(2, 10000),
        ..._stringField(3, 'EUR'),
        ..._bytesField(6, poisonedDecimal),
      ];
      final tx = [
        ..._stringField(1, 'tx-1'),
        ..._varintField(2, 6), // DEPOSIT
        ..._stringField(3, 'acc-1'),
        ..._stringField(10, 'EUR'),
        ..._varintField(11, 10000),
        ..._bytesField(15, unit),
      ];
      final acc = [
        ..._stringField(1, 'acc-1'),
        ..._stringField(2, 'Cash'),
        ..._stringField(3, 'EUR'),
      ];
      final payload = _wrapProto([
        ..._varintField(1, 66),
        ..._bytesField(3, acc),
        ..._bytesField(5, tx),
      ]);

      final sw = Stopwatch()..start();
      expect(
        () => PortfolioProtobufCodec.decode(payload),
        throwsA(isA<FormatException>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(200));
    });

    test('extreme PDecimalValue scales handle min/max int32/int64 cleanly in O(1)', () {
      // +2147483647 and +1_000_000 underflow cleanly to 0.0
      for (final scale in [0x7FFFFFFF, 1000000]) {
        final wire = Uint8List.fromList([
          ..._varintField(1, scale),
          ..._bytesField(3, [1]),
        ]);
        expect(PortfolioProtobufCodec.decodeDecimalValue(wire), 0.0);
      }
      // -2147483648 and -1_000_000 (signed 32-bit) overflow finite double -> null
      for (final scale in [0x80000000, (-1000000) & 0xFFFFFFFF]) {
        final wire = Uint8List.fromList([
          ..._varintField(1, scale),
          ..._bytesField(3, [1]),
        ]);
        expect(PortfolioProtobufCodec.decodeDecimalValue(wire), isNull);
      }
      // 0xFFFFFFFF / 0x7FFFFFFFFFFFFFFF have signed 32-bit value -1 -> 1 * 10^1 = 10.0
      for (final scale in [0xFFFFFFFF, 0x7FFFFFFFFFFFFFFF]) {
        final wire = Uint8List.fromList([
          ..._varintField(1, scale),
          ..._bytesField(3, [1]),
        ]);
        expect(PortfolioProtobufCodec.decodeDecimalValue(wire), 10.0);
      }
    });
  });

  group('Adversarial Multi-Stream PDF Bombs & Fuzzing', () {
    test('multi-stream repeated 25 MB zlib bomb (50 streams = 1.25 GB) aborts immediately under budget', () {
      // One 25 MB zero-filled buffer compresses to ~25 KB. Repeating it 50 times creates
      // a ~1.25 MB PDF whose uncompressed total is 1.25 GB.
      final singleBombRaw = Uint8List(25 * 1024 * 1024);
      final singleBombCompressed = zlib.encode(singleBombRaw);
      final pdfBytes = _buildPdfFromStreams(
        List<List<int>>.filled(50, singleBombCompressed),
      );

      final sw = Stopwatch()..start();
      final extracted = BrokerPdfImporter.extractTextPureDart(pdfBytes);
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(3000));
      expect(extracted.length, lessThanOrEqualTo(BrokerPdfImporter.maxExtractedChars));
    });

    test('multi-stream cumulative 30 MB valid text streams cap decompression and output size', () {
      // 30 valid compressed PDF text streams, each inflating to 1 MB (30 MB total > 20 MB cap).
      final oneMbStream = 'BT (${'A' * (1024 * 1024 - 16)}) Tj ET';
      final compressedChunk = zlib.encode(latin1.encode(oneMbStream));
      final pdfBytes = _buildPdfFromStreams(
        List<List<int>>.filled(30, compressedChunk),
      );

      final sw = Stopwatch()..start();
      final extracted = BrokerPdfImporter.extractTextPureDart(pdfBytes);
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(3000));
      expect(extracted.length, lessThanOrEqualTo(BrokerPdfImporter.maxExtractedChars));
      expect(extracted, isNotEmpty);
    });

    test('stream-count flood (5,000 tiny streams) is bounded by maxPdfStreams', () {
      final tinyStream = latin1.encode('BT (X) Tj ET');
      final pdfBytes = _buildPdfFromStreams(
        List<List<int>>.filled(5000, tinyStream),
        raw: true,
      );

      final sw = Stopwatch()..start();
      final extracted = BrokerPdfImporter.extractTextPureDart(pdfBytes);
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2000));
      // At most maxPdfStreams occurrences of 'X'
      expect('X'.allMatches(extracted).length, lessThanOrEqualTo(BrokerPdfImporter.maxPdfStreams));
    });

    test('oversized raw PDF (> 25 MB) rejects immediately with FormatException', () {
      final oversized = Uint8List(BrokerPdfImporter.maxPdfInputBytes + 1);
      final sw = Stopwatch()..start();
      expect(
        () => BrokerPdfImporter.extractTextPureDart(oversized),
        throwsA(isA<FormatException>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(200));
    });

    test('deterministic PDF stream fuzzing never throws StackOverflowError or RangeError', () {
      final rng = Random(0x5EED_0003);
      final tokens = ['BT', 'ET', 'Tj', 'TJ', '(', ')', '[', ']', '<', '>', r'\', '0041', 'stream\n', '\nendstream'];
      for (int iter = 0; iter < 100; iter++) {
        final sb = StringBuffer('%PDF-1.4\nstream\n');
        final count = 20 + rng.nextInt(150);
        for (int i = 0; i < count; i++) {
          sb.write(tokens[rng.nextInt(tokens.length)]);
          sb.write(' ');
        }
        sb.write('\nendstream\n');
        final bytes = Uint8List.fromList(latin1.encode(sb.toString()));
        final extracted = BrokerPdfImporter.extractTextPureDart(bytes);
        expect(extracted.length, lessThanOrEqualTo(BrokerPdfImporter.maxExtractedChars));
      }
    });
  });

  group('XML Repeated Entity Reference Amplification Protection', () {
    test('thousands of repeated <security>/<account>/<portfolio> references deduplicate linearly with zero duplicate UUIDs', () {
      final buf = StringBuffer()
        ..writeln('<client id="1">')
        ..writeln('  <version>66</version>')
        ..writeln('  <baseCurrency>EUR</baseCurrency>')
        ..writeln('  <securities>')
        ..writeln('    <security id="10">')
        ..writeln('      <uuid>sec-dup-1</uuid>')
        ..writeln('      <name>Heavy Security</name>')
        ..writeln('      <currencyCode>EUR</currencyCode>')
        ..writeln('      <prices>');
      for (int i = 0; i < 200; i++) {
        final d = DateTime.utc(2024, 1, 1).add(Duration(days: i));
        final iso = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
        buf.writeln('        <price t="$iso" v="10000000000"/>');
      }
      buf.writeln('      </prices>');
      buf.writeln('    </security>');
      for (int i = 0; i < 2000; i++) {
        buf.writeln('    <security reference="10"/>');
      }
      buf
        ..writeln('  </securities>')
        ..writeln('  <accounts>')
        ..writeln('    <account id="20"><uuid>acc-dup-1</uuid><name>Cash</name><currencyCode>EUR</currencyCode><transactions/></account>');
      for (int i = 0; i < 2000; i++) {
        buf.writeln('    <account reference="20"/>');
      }
      buf
        ..writeln('  </accounts>')
        ..writeln('  <portfolios>')
        ..writeln('    <portfolio id="30"><uuid>port-dup-1</uuid><name>Depot</name><transactions/></portfolio>');
      for (int i = 0; i < 2000; i++) {
        buf.writeln('    <portfolio reference="30"/>');
      }
      buf
        ..writeln('  </portfolios>')
        ..writeln('</client>');

      final sw = Stopwatch()..start();
      final client = PortfolioXmlCodec.decodeXml(buf.toString());
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(client.securities, hasLength(1));
      expect(client.accounts, hasLength(1));
      expect(client.portfolios, hasLength(1));
    });
  });
}
