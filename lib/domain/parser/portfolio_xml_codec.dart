import 'dart:convert';
import 'dart:io' as io show ZLibDecoder;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import '../models/portfolio_models.dart';
import 'portfolio_crypto.dart';
import 'portfolio_protobuf_codec.dart';

part 'xml/xml_decoder.dart';
part 'xml/xml_encoder.dart';
part 'xml/xml_helpers.dart';

class DecodedPortfolio {
  final PortfolioClient client;
  final PortfolioFileFormat format;
  final String? zipEntryName;

  DecodedPortfolio({
    required this.client,
    required this.format,
    this.zipEntryName,
  });
}

/// Lossless, XStream-compatible encoder/decoder for Portfolio Performance `.portfolio`
/// files (both plain XML and standard ZIP archives containing `data.xml`).
class PortfolioXmlCodec {
  static const String defaultZipEntryName = 'data.xml';
  static const String defaultProtobufEntryName = 'data.portfolio';

  /// Anti-Zip-Bomb security limits
  static const int maxZipEntries = 50;
  static const int maxDecompressedBytes = 100 * 1024 * 1024; // 100 MB

  static bool isEncrypted(Uint8List bytes) => PortfolioCrypto.isEncryptedBytes(bytes);

  /// Detects format (Encrypted AES-256/128, Protobuf ZIP, XML ZIP, or plain XML)
  /// with anti-Zip-Bomb enforcement and decodes into a [PortfolioClient].
  static DecodedPortfolio decodeBytes(Uint8List bytes, {String? password}) {
    if (PortfolioCrypto.isEncryptedBytes(bytes)) {
      if (bytes.length > maxDecompressedBytes) {
        throw const FormatException('Encrypted portfolio file exceeds 100 MB security limit.');
      }
      if (password == null || password.isEmpty) {
        throw const IncorrectPortfolioPasswordException(
          'Ce fichier .portfolio est chiffré. Mot de passe requis.',
        );
      }
      final decrypted = PortfolioCrypto.decryptPortfolioBytes(
        encryptedBytes: bytes,
        password: password,
      );
      final inner = _decodeZipChecked(decrypted.zipBytes);
      return DecodedPortfolio(
        client: inner.client,
        format: inner.format == PortfolioFileFormat.protobuf
            ? PortfolioFileFormat.encryptedProtobuf
            : PortfolioFileFormat.encryptedXml,
        zipEntryName: inner.zipEntryName,
      );
    }

    if (_isZip(bytes)) {
      return _decodeZipChecked(bytes);
    }

    if (PortfolioProtobufCodec.isProtobufPayload(bytes)) {
      if (bytes.length > maxDecompressedBytes) {
        throw const FormatException('Protobuf file exceeds 100 MB security limit.');
      }
      return DecodedPortfolio(
        client: PortfolioProtobufCodec.decode(bytes),
        format: PortfolioFileFormat.protobuf,
      );
    }

    if (bytes.length > maxDecompressedBytes) {
      throw const FormatException('XML file exceeds 100 MB security limit.');
    }
    final xmlContent = utf8.decode(bytes);
    return DecodedPortfolio(
      client: decodeXml(xmlContent),
      format: PortfolioFileFormat.xml,
    );
  }

  static DecodedPortfolio _decodeZipChecked(Uint8List zipBytes) {
    final zipDir = ZipDirectory()..read(InputMemoryStream(zipBytes));
    if (zipDir.fileHeaders.length > maxZipEntries) {
      throw const FormatException(
        'Security error: archive contains too many entries (possible Zip Bomb).',
      );
    }

    int totalDeclaredSize = 0;
    ZipFileHeader? xmlHeader;
    ZipFileHeader? protoHeader;

    for (final hdr in zipDir.fileHeaders) {
      final isDir = hdr.filename.endsWith('/');
      _validateZipEntryName(hdr.filename, allowDirectory: isDir);
      if (isDir) continue;
      if (hdr.uncompressedSize > maxDecompressedBytes) {
        throw const FormatException(
          'Security error: archive entry exceeds 100 MB limit (possible Zip Bomb).',
        );
      }
      totalDeclaredSize += hdr.uncompressedSize;
      if (totalDeclaredSize > maxDecompressedBytes) {
        throw const FormatException(
          'Security error: total decompressed size exceeds 100 MB limit.',
        );
      }
      final lower = hdr.filename.toLowerCase();
      if (lower == 'data.portfolio') {
        protoHeader = hdr;
      } else if (lower == 'data.xml' || lower == 'portfolio.xml') {
        xmlHeader = hdr;
      } else if (lower.endsWith('.xml') && xmlHeader == null) {
        xmlHeader = hdr;
      }
    }

    if (protoHeader != null) {
      final raw = _decompressZipHeaderBounded(zipBytes, protoHeader, maxDecompressedBytes);
      return DecodedPortfolio(
        client: PortfolioProtobufCodec.decode(raw),
        format: PortfolioFileFormat.protobuf,
        zipEntryName: protoHeader.filename,
      );
    }

    if (xmlHeader != null) {
      final raw = _decompressZipHeaderBounded(zipBytes, xmlHeader, maxDecompressedBytes);
      final xmlContent = utf8.decode(raw);
      return DecodedPortfolio(
        client: decodeXml(xmlContent),
        format: PortfolioFileFormat.zip,
        zipEntryName: xmlHeader.filename,
      );
    }

    throw const FormatException(
      'ZIP archive does not contain a Portfolio Performance entry (data.xml or data.portfolio).',
    );
  }

  /// Decompresses a ZIP entry directly from [zipBytes] with a strict hard output cap
  /// so a Zip Bomb with a spoofed header size is aborted mid-stream before exhausting RAM.
  static Uint8List _decompressZipHeaderBounded(
    Uint8List zipBytes,
    ZipFileHeader hdr,
    int maxBytes,
  ) {
    final lfh = hdr.localHeaderOffset;
    if (lfh < 0 || lfh + 30 > zipBytes.length) {
      throw const FormatException('Corrupted ZIP entry: invalid local file header offset.');
    }
    final bd = ByteData.sublistView(zipBytes);
    if (bd.getUint32(lfh, Endian.little) != 0x04034b50) {
      throw const FormatException('Corrupted ZIP entry: invalid local file header signature.');
    }
    final fnLen = bd.getUint16(lfh + 26, Endian.little);
    final extraLen = bd.getUint16(lfh + 28, Endian.little);
    final dataStart = lfh + 30 + fnLen + extraLen;
    final dataEnd = dataStart + hdr.compressedSize;
    if (dataStart < 0 || dataEnd > zipBytes.length || dataEnd < dataStart) {
      throw const FormatException('Corrupted ZIP entry: compressed range out of bounds.');
    }
    final compressed = Uint8List.sublistView(zipBytes, dataStart, dataEnd);

    final Uint8List decompressed;
    if (hdr.compressionMethod == 0) {
      // Stored (uncompressed)
      if (compressed.length > maxBytes) {
        throw const FormatException('Security error: payload exceeds 100 MB limit.');
      }
      decompressed = Uint8List.fromList(compressed);
    } else if (hdr.compressionMethod == 8) {
      // Raw DEFLATE streamed through bounded sink (aborts immediately at maxBytes + 1)
      final sink = _BoundedByteSink(maxBytes);
      final conv = io.ZLibDecoder(raw: true).startChunkedConversion(sink);
      const chunkSize = 64 * 1024;
      for (int off = 0; off < compressed.length; off += chunkSize) {
        final end = (off + chunkSize < compressed.length) ? off + chunkSize : compressed.length;
        conv.add(Uint8List.sublistView(compressed, off, end));
      }
      conv.close();
      decompressed = sink.toBytes();
    } else {
      throw FormatException('Unsupported ZIP compression method: ${hdr.compressionMethod}');
    }

    final expectedCrc = hdr.crc32 & 0xFFFFFFFF;
    final actualCrc = getCrc32(decompressed) & 0xFFFFFFFF;
    if (actualCrc != expectedCrc) {
      throw FormatException(
        'Corrupted ZIP entry "${hdr.filename}": CRC-32 mismatch '
        '(expected 0x${expectedCrc.toRadixString(16)}, got 0x${actualCrc.toRadixString(16)}).',
      );
    }
    if (hdr.uncompressedSize != 0xFFFFFFFF && decompressed.length != hdr.uncompressedSize) {
      throw FormatException(
        'Corrupted ZIP entry "${hdr.filename}": size mismatch '
        '(expected ${hdr.uncompressedSize}, got ${decompressed.length}).',
      );
    }
    return decompressed;
  }

  /// Encodes a [PortfolioClient] back into bytes in the requested format
  /// (XML, ZIP, Protobuf, AES-256 Encrypted XML, or AES-256 Encrypted Protobuf).
  static Uint8List encodeBytes(
    PortfolioClient client, {
    PortfolioFileFormat format = PortfolioFileFormat.zip,
    String? password,
    String? zipEntryName,
    bool includeCachedQuotes = true,
  }) {
    if (format == PortfolioFileFormat.xml) {
      return Uint8List.fromList(
        utf8.encode(encodeXml(client, includeCachedQuotes: includeCachedQuotes)),
      );
    }

    final isProto = format.isProtobuf;
    final entryName = zipEntryName ??
        (isProto ? defaultProtobufEntryName : defaultZipEntryName);
    _validateZipEntryName(entryName);
    final payloadBytes = isProto
        ? PortfolioProtobufCodec.encode(client, includeCachedQuotes: includeCachedQuotes)
        : Uint8List.fromList(
            utf8.encode(encodeXml(client, includeCachedQuotes: includeCachedQuotes)),
          );

    final archive = Archive();
    archive.addFile(ArchiveFile(entryName, payloadBytes.length, payloadBytes));
    final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

    if (format.isEncrypted) {
      if (password == null || password.isEmpty) {
        throw const IncorrectPortfolioPasswordException(
          'Un mot de passe est requis pour chiffrer ce portefeuille en AES-256.',
        );
      }
      return PortfolioCrypto.encryptZipPayload(
        zipBytes: zipBytes,
        password: password,
        contentType: isProto ? 2 : 1,
        version: client.version,
      );
    }

    return zipBytes;
  }

  static final RegExp _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:');

  /// Validates a ZIP entry path to prevent Zip-Slip / path traversal attacks
  /// (rejects `../`, `.`, leading `/` or `\`, backslashes, drive prefixes, and NUL bytes).
  static void _validateZipEntryName(String rawName, {bool allowDirectory = false}) {
    if (rawName.isEmpty) {
      throw const FormatException('Security error: empty ZIP entry name.');
    }
    if (rawName.contains('\x00') ||
        rawName.contains('\\') ||
        rawName.startsWith('/') ||
        _windowsDrivePrefix.hasMatch(rawName)) {
      throw FormatException('Security error: unsafe ZIP entry name "$rawName".');
    }
    final normalized = allowDirectory && rawName.endsWith('/')
        ? rawName.substring(0, rawName.length - 1)
        : rawName;
    if (normalized.isEmpty) {
      throw FormatException('Security error: unsafe ZIP entry name "$rawName".');
    }
    for (final seg in normalized.split('/')) {
      if (seg.isEmpty || seg == '.' || seg == '..') {
        throw FormatException('Security error: path traversal in ZIP entry name "$rawName".');
      }
    }
  }

  static bool _isZip(Uint8List bytes) {
    return bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  }

  /// Decodes a Portfolio Performance XML string into a [PortfolioClient].
  static PortfolioClient decodeXml(String xmlString) =>
      _XmlDecoder.decodeXml(xmlString);

  static String encodeXml(PortfolioClient client, {bool includeCachedQuotes = true}) =>
      _XmlEncoder.encodeXml(client, includeCachedQuotes: includeCachedQuotes);
}

class _BoundedByteSink implements Sink<List<int>> {
  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int _total = 0;

  _BoundedByteSink(this.maxBytes);

  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > maxBytes) {
      throw const FormatException(
        'Security error: decompressed ZIP payload exceeded 100 MB limit (Zip Bomb blocked).',
      );
    }
    _builder.add(data);
  }

  @override
  void close() {}

  Uint8List toBytes() => _builder.toBytes();
}
