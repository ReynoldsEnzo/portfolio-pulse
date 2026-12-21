import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_crypto.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';

void main() {
  group('Portfolio AES-256 Encryption & Binary Protobuf (PPPBV1)', () {
    test('encrypts and decrypts AES-256 XML .portfolio compatible with PP Desktop', () {
      final original = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      const secret = 'SuperSecretPassword!2026';

      final encrypted = PortfolioXmlCodec.encodeBytes(
        original,
        format: PortfolioFileFormat.encryptedXml,
        password: secret,
      );

      expect(PortfolioXmlCodec.isEncrypted(encrypted), isTrue);
      // Verify 9-byte ASCII "PORTFOLIO" + method byte 1 (AES-256)
      expect(String.fromCharCodes(encrypted.sublist(0, 9)), 'PORTFOLIO');
      expect(encrypted[9], 1);

      // Wrong password must throw IncorrectPortfolioPasswordException
      expect(
        () => PortfolioXmlCodec.decodeBytes(encrypted, password: 'WrongPassword'),
        throwsA(isA<IncorrectPortfolioPasswordException>()),
      );

      // Missing password must throw IncorrectPortfolioPasswordException
      expect(
        () => PortfolioXmlCodec.decodeBytes(encrypted),
        throwsA(isA<IncorrectPortfolioPasswordException>()),
      );

      // Correct password decrypts losslessly
      final decoded = PortfolioXmlCodec.decodeBytes(encrypted, password: secret);
      expect(decoded.format, PortfolioFileFormat.encryptedXml);
      expect(decoded.client.securities.length, original.securities.length);
      expect(decoded.client.accounts.length, original.accounts.length);
      expect(decoded.client.portfolios.length, original.portfolios.length);
      expect(decoded.client.taxonomies.length, original.taxonomies.length);
    });

    test('encodes and decodes binary Protobuf PPPBV1 (plain ZIP and AES-256 encrypted)', () {
      final original = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));

      // 1. Plain Protobuf ZIP
      final protoZip = PortfolioXmlCodec.encodeBytes(
        original,
        format: PortfolioFileFormat.protobuf,
      );
      final decodedProto = PortfolioXmlCodec.decodeBytes(protoZip);
      expect(decodedProto.format, PortfolioFileFormat.protobuf);
      expect(decodedProto.client.baseCurrency, 'EUR');
      expect(decodedProto.client.securities.length, original.securities.length);
      expect(decodedProto.client.accounts.length, original.accounts.length);
      expect(decodedProto.client.portfolios.length, original.portfolios.length);
      expect(decodedProto.client.watchlists.length, original.watchlists.length);
      expect(decodedProto.client.plans.length, original.plans.length);
      expect(decodedProto.client.taxonomies.length, original.taxonomies.length);
      expect(
        decodedProto.client.portfolios.first.transactions.length,
        original.portfolios.first.transactions.length,
      );

      // 2. AES-256 Encrypted Protobuf
      final encProto = PortfolioXmlCodec.encodeBytes(
        original,
        format: PortfolioFileFormat.encryptedProtobuf,
        password: 'MyProtoPassword99',
      );
      final decodedEncProto = PortfolioXmlCodec.decodeBytes(
        encProto,
        password: 'MyProtoPassword99',
      );
      expect(decodedEncProto.format, PortfolioFileFormat.encryptedProtobuf);
      expect(decodedEncProto.client.securities.length, original.securities.length);
    });

    test('rejects archive with excessive entries (Anti-Zip-Bomb)', () {
      final archive = Archive();
      for (int i = 0; i < 60; i++) {
        archive.addFile(ArchiveFile('f$i.txt', 1, [65]));
      }
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));
      expect(
        () => PortfolioXmlCodec.decodeBytes(zipBytes),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
