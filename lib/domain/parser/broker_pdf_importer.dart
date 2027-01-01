import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

/// Domain-level operation mode parsed from a broker PDF notice (zero UI dependency).
enum ParsedBrokerMode {
  buy,
  sell,
  dividend,
}

class ParsedBrokerTransaction {
  final String brokerName;
  final ParsedBrokerMode mode;
  final DateTime date;
  final bool dateDetected;
  final String? isin;
  final String? securityNameHint;
  final double shares;
  final double unitPrice;
  final double totalAmount;
  final double fees;
  final double taxes;
  final String currencyCode;
  final String rawExcerpt;

  ParsedBrokerTransaction({
    required this.brokerName,
    required this.mode,
    required this.date,
    this.dateDetected = true,
    this.isin,
    this.securityNameHint,
    required this.shares,
    required this.unitPrice,
    required this.totalAmount,
    required this.fees,
    required this.taxes,
    required this.currencyCode,
    required this.rawExcerpt,
  });
}

/// 100% Open-Source (MIT / Apache-2.0) broker PDF parser for BoursoBank, Fortuneo,
/// Bourse Direct, Saxo Banque, Crédit Agricole, Trade Republic, Interactive Brokers,
/// Degiro, and Scalable Capital.
///
/// Supports multi-transaction statements via [parseAllTransactions], handles French
/// narrow no-break spaces (`\u202F`) and non-breaking spaces (`\u00A0`), and includes
/// a pure-Dart fallback PDF text extractor for non-Android platforms & unit tests.
class BrokerPdfImporter {
  /// Hard security caps against PDF decompression bombs & memory exhaustion.
  static const int maxPdfInputBytes = 25 * 1024 * 1024; // 25 MB raw input cap
  static const int maxTotalDecompressedBytes = 20 * 1024 * 1024; // 20 MB cumulative inflate cap
  static const int maxExtractedChars = 2 * 1024 * 1024; // 2M extracted text chars
  static const int maxPdfStreams = 2000; // Max stream objects processed per PDF

  /// Extracts text from PDF bytes using a pure-Dart open-source extractor (FlateDecode
  /// + single-pass in-order content stream tokenizer) as cross-platform fallback when
  /// native PDFBox is unavailable (e.g. iOS and unit tests).
  static String extractTextPureDart(Uint8List pdfBytes) {
    if (pdfBytes.length > maxPdfInputBytes) {
      throw const FormatException('PDF exceeds maximum size limit (25 MB).');
    }
    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
    final out = StringBuffer();

    // Cumulative decompression budget charged on EVERY inflated chunk across ALL streams
    // (including streams that fail midway or exceed the limit) so multi-stream PDF bombs
    // cannot reset or bypass the cap.
    int remainingDecompressBudget = maxTotalDecompressedBytes;
    int streamCount = 0;

    // Require word-boundary before `stream` so `endstream\n` is never matched as a stream start.
    final streamStartPattern = RegExp(r'(?<![A-Za-z0-9_])stream(?:\r\n|\n)');
    final endStreamPattern = RegExp(r'(?:\r\n|\r|\n)?endstream(?![A-Za-z0-9_])');
    int searchFrom = 0;
    bool foundAnyStream = false;

    while (searchFrom < rawLatin.length && out.length < maxExtractedChars) {
      final startMatch = streamStartPattern.allMatches(rawLatin, searchFrom).firstOrNull;
      if (startMatch == null) break;
      final dataStart = startMatch.end;
      final endMatch = endStreamPattern.allMatches(rawLatin, dataStart).firstOrNull;
      if (endMatch == null) break;
      final dataEnd = endMatch.start;
      searchFrom = endMatch.end;
      foundAnyStream = true;

      if (++streamCount > maxPdfStreams) break;
      if (dataEnd <= dataStart || dataEnd > pdfBytes.length) continue;
      if (remainingDecompressBudget <= 0) break;

      final slice = Uint8List.sublistView(pdfBytes, dataStart, dataEnd);
      String? streamContent;
      try {
        final inflated = _inflateBounded(
          slice,
          remainingDecompressBudget,
          onInflatedBytes: (count) {
            remainingDecompressBudget -= count;
          },
        );
        streamContent = latin1.decode(inflated, allowInvalid: true);
      } on _PdfDecompressionBudgetExceededException {
        remainingDecompressBudget = 0;
        break;
      } catch (_) {
        // Not a valid FlateDecode stream (could be an uncompressed text stream or image).
        if (remainingDecompressBudget > 0 && slice.length <= remainingDecompressBudget) {
          final candidate = latin1.decode(slice, allowInvalid: true);
          if (_looksLikePdfTextStream(candidate)) {
            remainingDecompressBudget -= slice.length;
            streamContent = candidate;
          }
        }
      }

      if (streamContent != null && _looksLikePdfTextStream(streamContent)) {
        _extractContentStreamText(streamContent, out, maxExtractedChars);
      }
    }

    // Fallback for raw/unframed content streams without stream..endstream wrappers.
    if (!foundAnyStream && _looksLikePdfTextStream(rawLatin)) {
      _extractContentStreamText(rawLatin, out, maxExtractedChars);
    }

    return out.toString();
  }

  static bool _looksLikePdfTextStream(String s) =>
      s.contains('Tj') || s.contains('TJ') || s.contains('BT');

  /// Single-pass, strictly in-order PDF content stream parser supporting:
  /// - Literal strings `(...)` with balanced nested parentheses, octal escapes (`\351`),
  ///   line continuations, and single-pass unescaping (no `\\n` double-unescaping)
  /// - Hex/CID strings `<0041>` and UTF-16BE / WinAnsi decoding
  /// - `Tj`, `TJ` (with kerning space detection), `'`, `"`, `Td`, `TD`, `Tm`, `T*`, `BT`, `ET`
  static void _extractContentStreamText(
    String content,
    StringBuffer out,
    int maxChars,
  ) {
    final len = content.length;
    int i = 0;
    final operands = <Object>[];
    double? lastTmY;
    bool pendingLineBreak = false;
    bool wroteSinceLastBreak = false;
    int lastWrittenCodeUnit = 0;

    void writeNewline() {
      if (out.length >= maxChars) return;
      if (wroteSinceLastBreak) {
        out.write('\n');
        lastWrittenCodeUnit = 0x0A;
        wroteSinceLastBreak = false;
      }
      pendingLineBreak = false;
    }

    void writeSpace() {
      if (out.length >= maxChars || !wroteSinceLastBreak) return;
      if (lastWrittenCodeUnit != 0x20 &&
          lastWrittenCodeUnit != 0x0A &&
          lastWrittenCodeUnit != 0x09) {
        out.write(' ');
        lastWrittenCodeUnit = 0x20;
      }
    }

    void appendText(String text) {
      if (text.isEmpty || out.length >= maxChars) return;
      if (pendingLineBreak) {
        writeNewline();
      }
      final remaining = maxChars - out.length;
      final chunk = text.length > remaining ? text.substring(0, remaining) : text;
      if (chunk.isEmpty) return;
      out.write(chunk);
      lastWrittenCodeUnit = chunk.codeUnitAt(chunk.length - 1);
      wroteSinceLastBreak = true;
    }

    bool isWhitespace(int c) =>
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0x00;

    bool isDelimiter(int c) =>
        c == 0x28 || // (
        c == 0x29 || // )
        c == 0x3C || // <
        c == 0x3E || // >
        c == 0x5B || // [
        c == 0x5D || // ]
        c == 0x7B || // {
        c == 0x7D || // }
        c == 0x2F || // /
        c == 0x25; // %

    String readLiteralString() {
      // Assumes content[i] == '('
      i++;
      final buf = StringBuffer();
      int depth = 1;
      while (i < len && depth > 0) {
        final c = content.codeUnitAt(i);
        if (c == 0x5C) {
          // Backslash escape
          i++;
          if (i >= len) break;
          final next = content.codeUnitAt(i);
          if (next == 0x0D) {
            // Line continuation \<CR> or \<CR><LF>
            i++;
            if (i < len && content.codeUnitAt(i) == 0x0A) i++;
            continue;
          }
          if (next == 0x0A) {
            // Line continuation \<LF>
            i++;
            continue;
          }
          if (next >= 0x30 && next <= 0x37) {
            // Octal escape \ddd (1 to 3 octal digits)
            int val = next - 0x30;
            i++;
            for (int k = 0; k < 2 && i < len; k++) {
              final d = content.codeUnitAt(i);
              if (d >= 0x30 && d <= 0x37) {
                val = (val << 3) | (d - 0x30);
                i++;
              } else {
                break;
              }
            }
            buf.writeCharCode(_winAnsiToUnicode(val & 0xFF));
            continue;
          }
          switch (next) {
            case 0x6E: // n
              buf.write('\n');
            case 0x72: // r
              buf.write('\r');
            case 0x74: // t
              buf.write('\t');
            case 0x62: // b
              buf.write('\b');
            case 0x66: // f
              buf.write('\f');
            case 0x28: // (
              buf.write('(');
            case 0x29: // )
              buf.write(')');
            case 0x5C: // \
              buf.write(r'\');
            default:
              buf.writeCharCode(_winAnsiToUnicode(next & 0xFF));
          }
          i++;
        } else if (c == 0x28) {
          depth++;
          buf.write('(');
          i++;
        } else if (c == 0x29) {
          depth--;
          if (depth > 0) buf.write(')');
          i++;
        } else {
          buf.writeCharCode(_winAnsiToUnicode(c & 0xFF));
          i++;
        }
      }
      return buf.toString();
    }

    String readHexString() {
      // Assumes content[i] == '<' and not '<<'
      i++;
      final hexBuf = StringBuffer();
      while (i < len) {
        final c = content.codeUnitAt(i);
        i++;
        if (c == 0x3E) break; // '>'
        if ((c >= 0x30 && c <= 0x39) ||
            (c >= 0x41 && c <= 0x46) ||
            (c >= 0x61 && c <= 0x66)) {
          hexBuf.writeCharCode(c);
        }
      }
      return _decodePdfHexString(hexBuf.toString());
    }

    const int maxArrayDepth = 32;

    List<Object> readArray({int depth = 0}) {
      // Assumes content[i] == '['
      i++;
      if (depth >= maxArrayDepth) {
        // Iteratively drain overly nested brackets to prevent StackOverflowError.
        int nested = 1;
        while (i < len && nested > 0) {
          final c = content.codeUnitAt(i);
          if (c == 0x25) {
            while (i < len && content.codeUnitAt(i) != 0x0A && content.codeUnitAt(i) != 0x0D) {
              i++;
            }
          } else if (c == 0x28) {
            readLiteralString();
          } else if (c == 0x3C) {
            if (i + 1 < len && content.codeUnitAt(i + 1) == 0x3C) {
              i += 2;
            } else {
              readHexString();
            }
          } else if (c == 0x5B) {
            nested++;
            i++;
          } else if (c == 0x5D) {
            nested--;
            i++;
          } else {
            i++;
          }
        }
        return const [];
      }
      final items = <Object>[];
      while (i < len) {
        final c = content.codeUnitAt(i);
        if (isWhitespace(c)) {
          i++;
          continue;
        }
        if (c == 0x25) {
          while (i < len && content.codeUnitAt(i) != 0x0A && content.codeUnitAt(i) != 0x0D) {
            i++;
          }
          continue;
        }
        if (c == 0x5D) {
          // ']'
          i++;
          break;
        }
        if (c == 0x28) {
          items.add(readLiteralString());
        } else if (c == 0x3C) {
          if (i + 1 < len && content.codeUnitAt(i + 1) == 0x3C) {
            i += 2;
          } else {
            items.add(readHexString());
          }
        } else if (c == 0x5B) {
          // Nested array (rare)
          items.add(readArray(depth: depth + 1));
        } else {
          final start = i;
          while (i < len && !isWhitespace(content.codeUnitAt(i)) && !isDelimiter(content.codeUnitAt(i))) {
            i++;
          }
          if (i == start) {
            i++;
          } else {
            final tok = content.substring(start, i);
            final numVal = double.tryParse(tok);
            if (numVal != null) items.add(numVal);
          }
        }
      }
      return items;
    }

    String joinTjArray(List<Object> items) {
      final buf = StringBuffer();
      int lastCodeUnit = 0;
      for (final item in items) {
        if (item is String && item.isNotEmpty) {
          buf.write(item);
          lastCodeUnit = item.codeUnitAt(item.length - 1);
        } else if (item is double) {
          // In PDF TJ arrays, negative displacements advance right (word spacing when large).
          if (item <= -180.0 &&
              buf.isNotEmpty &&
              lastCodeUnit != 0x20 &&
              lastCodeUnit != 0x09) {
            buf.write(' ');
            lastCodeUnit = 0x20;
          }
        }
      }
      return buf.toString();
    }

    while (i < len && out.length < maxChars) {
      final c = content.codeUnitAt(i);
      if (isWhitespace(c)) {
        i++;
        continue;
      }
      if (c == 0x25) {
        // '%' comment to end of line
        while (i < len && content.codeUnitAt(i) != 0x0A && content.codeUnitAt(i) != 0x0D) {
          i++;
        }
        continue;
      }
      if (c == 0x28) {
        operands.add(readLiteralString());
        if (operands.length > 32) operands.removeAt(0);
        continue;
      }
      if (c == 0x3C) {
        if (i + 1 < len && content.codeUnitAt(i + 1) == 0x3C) {
          i += 2; // '<<'
          operands.clear();
        } else {
          operands.add(readHexString());
          if (operands.length > 32) operands.removeAt(0);
        }
        continue;
      }
      if (c == 0x3E) {
        if (i + 1 < len && content.codeUnitAt(i + 1) == 0x3E) {
          i += 2; // '>>'
        } else {
          i++;
        }
        operands.clear();
        continue;
      }
      if (c == 0x5B) {
        operands.add(readArray());
        if (operands.length > 32) operands.removeAt(0);
        continue;
      }
      if (c == 0x2F) {
        // Name token /F1
        i++;
        while (i < len && !isWhitespace(content.codeUnitAt(i)) && !isDelimiter(content.codeUnitAt(i))) {
          i++;
        }
        continue;
      }
      if (c == 0x27 || c == 0x22) {
        // Single-char text operators `'` and `"`
        final op = String.fromCharCode(c);
        i++;
        writeNewline();
        if (operands.isNotEmpty && operands.last is String) {
          appendText(operands.last as String);
        }
        operands.clear();
        if (op == '"' || op == "'") continue;
      }

      final start = i;
      while (i < len && !isWhitespace(content.codeUnitAt(i)) && !isDelimiter(content.codeUnitAt(i))) {
        i++;
      }
      if (i == start) {
        i++;
        continue;
      }
      final token = content.substring(start, i);
      final numeric = double.tryParse(token);
      if (numeric != null) {
        operands.add(numeric);
        if (operands.length > 32) operands.removeAt(0);
        continue;
      }

      switch (token) {
        case 'BT':
          operands.clear();
        case 'ET':
          pendingLineBreak = true;
          operands.clear();
        case 'T*':
          writeNewline();
          operands.clear();
        case 'Td':
        case 'TD':
          if (operands.length >= 2 &&
              operands[operands.length - 1] is double &&
              operands[operands.length - 2] is double) {
            final ty = operands[operands.length - 1] as double;
            final tx = operands[operands.length - 2] as double;
            if (ty.abs() > 0.5) {
              writeNewline();
            } else if (tx.abs() > 0.5) {
              if (pendingLineBreak) {
                writeNewline();
              } else {
                writeSpace();
              }
            }
          }
          operands.clear();
        case 'Tm':
          if (operands.length >= 6 && operands.last is double) {
            final ty = operands.last as double;
            if (lastTmY != null) {
              if ((ty - lastTmY).abs() <= 1.5) {
                // Same visual row (e.g. separate BT..Tm..Tj..ET blocks for label and value)
                pendingLineBreak = false;
                writeSpace();
              } else {
                writeNewline();
              }
            }
            lastTmY = ty;
          }
          operands.clear();
        case 'Tj':
          if (operands.isNotEmpty && operands.last is String) {
            appendText(operands.last as String);
          }
          operands.clear();
        case 'TJ':
          if (operands.isNotEmpty && operands.last is List<Object>) {
            appendText(joinTjArray(operands.last as List<Object>));
          }
          operands.clear();
        default:
          operands.clear();
      }
    }

    if (wroteSinceLastBreak && out.length < maxChars) {
      out.write('\n');
    }
  }

  static String _decodePdfHexString(String hex) {
    if (hex.isEmpty) return '';
    final padded = hex.length.isOdd ? '${hex}0' : hex;
    final byteCount = padded.length ~/ 2;
    final bytes = Uint8List(byteCount);
    for (int i = 0; i < byteCount; i++) {
      bytes[i] = int.parse(padded.substring(i * 2, i * 2 + 2), radix: 16);
    }

    // UTF-16BE BOM
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      final buf = StringBuffer();
      for (int i = 2; i + 1 < bytes.length; i += 2) {
        buf.writeCharCode((bytes[i] << 8) | bytes[i + 1]);
      }
      return buf.toString();
    }

    // Detect 2-byte big-endian UTF-16BE / Identity-H CID strings (e.g. <00410042>, <00310030>, <20AC>)
    if (bytes.length >= 2 && bytes.length.isEven) {
      int zeroOrSymHighBytes = 0;
      final pairs = bytes.length ~/ 2;
      for (int i = 0; i < bytes.length; i += 2) {
        final hi = bytes[i];
        final lo = bytes[i + 1];
        if ((hi == 0x00 && lo >= 0x20) || (hi == 0x20 && (lo == 0xAC || lo == 0x2F || lo == 0x19 || lo == 0x13))) {
          zeroOrSymHighBytes++;
        }
      }
      if (zeroOrSymHighBytes * 2 >= pairs && zeroOrSymHighBytes > 0) {
        final buf = StringBuffer();
        for (int i = 0; i + 1 < bytes.length; i += 2) {
          final codeUnit = (bytes[i] << 8) | bytes[i + 1];
          if (codeUnit > 0) buf.writeCharCode(codeUnit);
        }
        return buf.toString();
      }
    }

    final buf = StringBuffer();
    for (final b in bytes) {
      buf.writeCharCode(_winAnsiToUnicode(b));
    }
    return buf.toString();
  }

  static int _winAnsiToUnicode(int byte) {
    // Map common WinAnsi (CP1252) 0x80..0x9F symbols used in European broker PDFs
    return switch (byte) {
      0x80 => 0x20AC, // €
      0x82 => 0x201A,
      0x84 => 0x201E,
      0x85 => 0x2026,
      0x88 => 0x02C6,
      0x89 => 0x2030,
      0x8B => 0x2039,
      0x8C => 0x0152, // Œ
      0x91 => 0x2018,
      0x92 => 0x2019, // ’
      0x93 => 0x201C,
      0x94 => 0x201D,
      0x95 => 0x2022,
      0x96 => 0x2013, // –
      0x97 => 0x2014, // —
      0x99 => 0x2122,
      0x9B => 0x203A,
      0x9C => 0x0153, // œ
      0x9F => 0x0178,
      _ => byte,
    };
  }

  static Uint8List _inflateBounded(
    Uint8List compressed,
    int maxBytes, {
    void Function(int bytes)? onInflatedBytes,
  }) {
    final builder = BytesBuilder(copy: false);
    int total = 0;
    final sink = _PdfBoundedSink(maxBytes, (chunk) {
      total += chunk.length;
      onInflatedBytes?.call(chunk.length);
      if (total > maxBytes) {
        throw const _PdfDecompressionBudgetExceededException();
      }
      builder.add(chunk);
    });
    final conv = ZLibDecoder().startChunkedConversion(sink);
    const chunkSize = 4 * 1024;
    for (int off = 0; off < compressed.length; off += chunkSize) {
      final end = (off + chunkSize < compressed.length) ? off + chunkSize : compressed.length;
      conv.add(Uint8List.sublistView(compressed, off, end));
    }
    conv.close();
    return builder.toBytes();
  }

  /// Parses raw PDF bytes using an optional platform text extractor (e.g. Apache PDFBox
  /// on Android), falling back to [extractTextPureDart].
  static Future<List<ParsedBrokerTransaction>> parsePdfBytes(
    Uint8List pdfBytes, {
    Future<String?> Function(Uint8List bytes)? nativeTextExtractor,
  }) async {
    String? extracted;
    if (nativeTextExtractor != null) {
      extracted = await nativeTextExtractor(pdfBytes);
    }
    if (extracted == null || extracted.trim().isEmpty) {
      extracted = extractTextPureDart(pdfBytes);
    }
    if (extracted.trim().isEmpty) {
      throw const FormatException(
        'Aucun texte lisible extrait de ce PDF (PDF scanné ou protégé par mot de passe).',
      );
    }
    return parseAllTransactions(extracted);
  }

  static const String _currencyTokenCore =
      r'(?:(?<![A-Za-z])(?:US\$|CA\$|C\$|AU\$|A\$|HK\$|SG\$|S\$|NZ\$|MX\$|R\$|\$)|(?<![A-Za-z])(?:EUR|USD|CHF|GBP|GBX|GBp|CAD|JPY|AUD|SEK|NOK|DKK|PLN|HKD|SGD|NZD|ZAR|ZAc|ILS|ILA|USc|MXN|BRL)(?![A-Za-z])|[€£¥])';

  /// Matches a single formatted monetary number strictly on ONE line (never crosses `\n` or `\t`):
  /// - Apostrophe thousands (Swiss): `1'234.56`, `1’234,56`
  /// - Single-space thousands (French/EU/Swiss/SI): `1 234 567,89`, `1 234.56`, `1 234`
  /// - Dot thousands: `1.234.567,89`, `1.234.567`
  /// - Comma thousands: `1,234,567.89`, `1,234,567`
  /// - Plain / decimal numbers: `1234,56`, `1234.56`, `1234`
  static const String _moneyNumberPattern =
      r"(\d{1,3}(?:['’]\d{3})+(?:[.,]\d+)?(?!(?:\d|[.,]\d))|\d{1,3}(?: \d{3})+(?:[.,]\d+)?(?!(?:\d|[.,]\d))|\d{1,3}(?:\.\d{3})+(?:,\d+)?(?!(?:\d|,\d))|\d{1,3}(?:,\d{3})+(?:\.\d+)?(?!(?:\d|\.\d))|\d+(?:[.,]\d+)?(?!(?:\d|[.,]\d)))";

  /// Share count pattern: same as [_moneyNumberPattern] except space-thousands cannot glue
  /// a share quantity with a following dot-decimal or currency-tagged price column
  /// (e.g. `Quantité 10 250.00 USD`, `Quantité 10 250,00 €`, `Quantité 10 250 EUR`).
  static const String _shareNumberPattern =
      r"(\d{1,3}(?:['’]\d{3})+(?:[.,]\d+)?(?!(?:\d|[.,]\d))|\d{1,3}(?: \d{3})+(?:,\d+)?(?!(?:\d|[.,]\d|[ \t]*" +
      _currencyTokenCore +
      r"))|\d{1,3}(?:\.\d{3})+(?:,\d+)?(?!(?:\d|,\d))|\d{1,3}(?:,\d{3})+(?:\.\d+)?(?!(?:\d|\.\d))|\d+(?:[.,]\d+)?(?!(?:\d|[.,]\d)))";

  /// Optional leading sign and/or currency prefix before a labeled monetary amount
  /// (handles `Frais : -1,99 €`, `Frais : -$1.99`, `Frais : EUR -1,99`, `CA$100.00`, etc.).
  static const String _optionalSignAndCurrency =
      r'(?:[-−+][ \t]*)?(?:' + _currencyTokenCore + r'[ \t]*)?(?:[-−+][ \t]*)?';

  /// Optional percentage/rate qualifier between a tax/fee label and its amount
  /// (e.g. `TTF 0,3% : 1,50 €`, `Prélèvements sociaux (17,2%) : 17,20 €`).
  static const String _optionalRateQualifier =
      r'(?:[ \t]*\(?[ \t]*\d+(?:[.,]\d+)?[ \t]*%[ \t]*\)?)?';

  static final RegExp _currencyTokenRegex = RegExp(_currencyTokenCore);

  static final RegExp _boilerplateLinePattern = RegExp(
    r'\b(?:conditions\s+g[ée]n[ée]rales|capital\s+social|r\.?c\.?s\.?\b|siren|siret|orias|acpr|si[èe]ge\s+social|soci[ée]t[ée]\s+anonyme|mentions\s+l[ée]gales|plus-?values?\s+de\s+cession|en\s+cas\s+de\s+cession|fiscalit[ée]\s+des\s+dividendes)\b',
    caseSensitive: false,
  );

  /// Only suppresses dividend mode on lines that literally start with an English ETF/index
  /// name like `Dividend Aristocrats UCITS ETF` or `Dividend Yield ETF` — never suppresses
  /// real dividend headers such as `Dividende TotalEnergies SE` or `Dividend Payment - Apple Inc.`.
  static final RegExp _dividendSecurityNameLinePattern = RegExp(
    r'^dividend[ \t]+(?:yield|aristocrats|growth|select|quality|income|focus|equity|index|etf|ucits|fund|leaders|achievers)\b',
    caseSensitive: false,
  );

  static const List<String> _sharePatterns = [
    r'\bquantit[ée][ \t]*(?:ex[ée]cut[ée]e|n[ée]goci[ée]e)?[ \t]*[:\-]?[ \t]*' + _shareNumberPattern,
    r'\bnombre[ \t]+de[ \t]+(?:titres|parts|actions)[ \t]*[:\-]?[ \t]*' + _shareNumberPattern,
    r'\bnb[ \t]*titres[ \t]*[:\-]?[ \t]*' + _shareNumberPattern,
    r'\bshares?[ \t]*[:\-]?[ \t]*' + _shareNumberPattern,
    r'\bst[üu]ck[ \t]*[:\-]?[ \t]*' + _shareNumberPattern,
    r'\bqty[ \t]*[:\-]?[ \t]*' + _shareNumberPattern,
  ];

  static const List<String> _pricePatterns = [
    r'\bcours(?![ \t]+de[ \t]+change\b)[ \t]*(?:d.ex[ée]cution|ex[ée]cut[ée]|unitaire|moyen)?[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
    r'\bprix[ \t]*(?:unitaire|d.ex[ée]cution|ex[ée]cut[ée])?[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
    r'\bausf[üu]hrungskurs[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
    r'\bkurs\b[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
    r'\bprice\b[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
  ];

  static const List<String> _feeSummaryPatterns = [
    r'\b(?:frais[ \t]+totaux|total[ \t]+(?:des[ \t]+)?frais|total[ \t]+fees?)\b' +
        _optionalRateQualifier +
        r'[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
  ];

  static const List<String> _feePatterns = [
    r'\b(?:frais[ \t]+de[ \t]+courtage|frais|courtages?|commissions?|fremdkostenzuschlag|ordergeb[üu]hr)\b' +
        _optionalRateQualifier +
        r'[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
    r'\bfees?\b' +
        _optionalRateQualifier +
        r'[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
  ];

  static const List<String> _taxSummaryPatterns = [
    r'\b(?:total[ \t]+(?:des[ \t]+)?(?:imp[ôo]ts?|taxes?)|total[ \t]+withholding[ \t]+tax)\b' +
        _optionalRateQualifier +
        r'[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
  ];

  static const List<String> _taxPatterns = [
    r'\b(?:taxe[ \t]+sur[ \t]+les[ \t]+transactions[ \t]+financi[èe]res|droit[ \t]+de[ \t]+timbre|imp[ôo]ts?(?:[ \t]+sur[ \t]+le[ \t]+revenu)?|taxes?|retenue[ \t]+[àa][ \t]+la[ \t]+source|pr[ée]l[èe]vements?[ \t]+sociaux|ttf|steuer|withholding[ \t]+tax)\b' +
        _optionalRateQualifier +
        r'[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*%)',
  ];

  static const List<String> _totalPatterns = [
    r'\bmontant[ \t]+(?:total[ \t]+)?net[ \t]*(?:[àa][ \t]*(?:votre[ \t]*)?(?:d[ée]bit|cr[ée]dit)|r[ée]gl[ée]|pay[ée])?[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
    r'\bnet[ \t]+[àa][ \t]+(?:payer|cr[ée]diter|d[ée]biter)[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
    r'\btotal\b(?![ \t]+(?:de[ \t]+|des[ \t]+)?(?:titres|parts|actions|shares?|st[üu]ck|quantit[ée]|qty|frais|fees?|imp[ôo]ts?|taxes?)\b)[ \t]*(?:net|g[ée]n[ée]ral|amount)?[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
    r'\bgesamt(?:betrag)?\b[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
    r'\bnet[ \t]+amount\b[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
  ];

  static const List<String> _grossTotalPatterns = [
    r'\bmontant[ \t]+brut\b[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
    r'\b(?:gross[ \t]+amount|brutto(?:betrag)?)\b[ \t]*[:\-]?[ \t]*' +
        _optionalSignAndCurrency +
        _moneyNumberPattern +
        r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
  ];

  static final RegExp _quantFieldLinePattern = RegExp(
    r'\b(?:quantit[ée]|nombre[ \t]+de[ \t]+(?:titres|parts|actions)|nb[ \t]*titres|shares?|st[üu]ck|qty|cours|prix|ausf[üu]hrungskurs|kurs|price|frais|courtages?|commissions?|fees?|taxe|imp[ôo]ts?|pr[ée]l[èe]vements?[ \t]+sociaux|retenue|ttf|steuer|withholding|montant|net[ \t]+[àa]|total|gesamt(?:betrag)?|net[ \t]+amount)\b',
    caseSensitive: false,
  );

  static final RegExp _isinCandidateRegex = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}[0-9])\b');

  /// Validates an ISO 6166 ISIN using the official Luhn mod-10 check-digit algorithm.
  /// Rejects false positives such as account/order references (`PEA000123456`, `ORD202501011`).
  static bool isValidIsin(String candidate) {
    if (candidate.length != 12) return false;
    final c0 = candidate.codeUnitAt(0);
    final c1 = candidate.codeUnitAt(1);
    if (c0 < 0x41 || c0 > 0x5A || c1 < 0x41 || c1 > 0x5A) return false;
    final last = candidate.codeUnitAt(11);
    if (last < 0x30 || last > 0x39) return false;

    final digits = <int>[];
    for (int i = 0; i < 12; i++) {
      final code = candidate.codeUnitAt(i);
      if (code >= 0x30 && code <= 0x39) {
        digits.add(code - 0x30);
      } else if (code >= 0x41 && code <= 0x5A) {
        final v = code - 55; // A=10..Z=35
        digits.add(v ~/ 10);
        digits.add(v % 10);
      } else {
        return false;
      }
    }

    int sum = 0;
    bool doubleDigit = false;
    for (int i = digits.length - 1; i >= 0; i--) {
      var d = digits[i];
      if (doubleDigit) {
        d *= 2;
        if (d > 9) d -= 9;
      }
      sum += d;
      doubleDigit = !doubleDigit;
    }
    return sum % 10 == 0;
  }

  static List<RegExpMatch> _findValidIsinMatches(String text) {
    return [
      for (final m in _isinCandidateRegex.allMatches(text))
        if (isValidIsin(m.group(1)!)) m,
    ];
  }

  /// Parses one or multiple transactions from an extracted broker statement text.
  /// Automatically splits multi-order statements into non-overlapping blocks across
  /// distinct orders (including repeated orders for the SAME ISIN).
  static List<ParsedBrokerTransaction> parseAllTransactions(String rawText) {
    final normalized = _normalizeSpaces(rawText);
    final isinMatches = _findValidIsinMatches(normalized);

    // Collapse repeated ISIN mentions belonging to the exact same order (e.g. header + body
    // mentioning the same ISIN with no blank line and no quantitative fields between them).
    final anchors = <RegExpMatch>[];
    for (final m in isinMatches) {
      if (anchors.isEmpty) {
        anchors.add(m);
        continue;
      }
      final prev = anchors.last;
      final between = normalized.substring(prev.end, m.start);
      final sameIsin = m.group(1) == prev.group(1);
      final hasSeparation =
          between.contains('\n\n') || _quantFieldLinePattern.hasMatch(between);
      if (sameIsin && !hasSeparation) {
        continue;
      }
      anchors.add(m);
    }

    // Multi-transaction statement: compute strictly non-overlapping boundaries between anchors
    if (anchors.length > 1) {
      final headerBroker = _detectBroker(normalized.toLowerCase());
      final headerDate = _extractDate(normalized.substring(0, anchors.first.start));
      final boundaries = <int>[0];
      for (int i = 0; i + 1 < anchors.length; i++) {
        boundaries.add(_findOrderSplitOffset(normalized, anchors[i].end, anchors[i + 1].start));
      }
      boundaries.add(normalized.length);

      final results = <ParsedBrokerTransaction>[];
      for (int i = 0; i < anchors.length; i++) {
        final chunk = normalized.substring(boundaries[i], boundaries[i + 1]);
        final parsed = parseStatementText(
          chunk,
          fallbackBroker: headerBroker,
          fallbackDate: headerDate,
        );
        if (parsed.totalAmount > 0 || parsed.shares > 0) {
          results.add(parsed);
        }
      }
      if (results.isNotEmpty) return results;
    }

    return [parseStatementText(normalized)];
  }

  /// Finds a clean, non-overlapping split index strictly inside `[prevEnd, nextStart]`
  /// so Order `i` keeps all of its quantitative lines and Order `i+1` keeps its own
  /// header/date/mode/security-name lines.
  static int _findOrderSplitOffset(String text, int prevEnd, int nextStart) {
    if (nextStart <= prevEnd) return nextStart;

    // 1. Prefer the last blank line separating the two orders
    final blankLine = text.lastIndexOf('\n\n', nextStart);
    if (blankLine >= prevEnd) {
      return blankLine + 2;
    }

    // 2. Without blank lines, scan line-by-line from the end of Order i's ISIN line
    //    up to the start of Order i+1's ISIN line; split right after Order i's last
    //    quantitative field line (e.g. Montant net / Total / Cours / Frais).
    final prevLineEnd = text.indexOf('\n', prevEnd);
    final nextLineStart = text.lastIndexOf('\n', nextStart);
    if (prevLineEnd < 0 || nextLineStart <= prevLineEnd) {
      return nextLineStart >= prevEnd ? nextLineStart + 1 : nextStart;
    }

    int splitPos = prevLineEnd + 1;
    int cursor = prevLineEnd + 1;
    while (cursor <= nextLineStart) {
      final nl = text.indexOf('\n', cursor);
      final lineEnd = (nl < 0 || nl > nextLineStart) ? nextLineStart : nl;
      final line = text.substring(cursor, lineEnd);
      if (_quantFieldLinePattern.hasMatch(line)) {
        splitPos = lineEnd < text.length ? lineEnd + 1 : lineEnd;
      }
      if (nl < 0 || nl >= nextLineStart) break;
      cursor = nl + 1;
    }
    return splitPos;
  }

  static ParsedBrokerTransaction parseStatementText(
    String rawText, {
    String? fallbackBroker,
    DateTime? fallbackDate,
  }) {
    final normalized = _normalizeSpaces(rawText);
    final lower = normalized.toLowerCase();

    // 1. Detect broker (French + European brokers)
    var broker = _detectBroker(lower);
    if (broker == 'Relevé générique' && fallbackBroker != null) {
      broker = fallbackBroker;
    }

    // 2. Detect operation type using anchored operation lines/fields so security names
    //    (e.g. "Vanguard High Dividend Yield ETF") and legal boilerplate (e.g.
    //    "conditions générales de vente") never misclassify the transaction.
    final mode = _detectMode(normalized);

    // 3. Extract ISIN (validated with ISO 6166 check digit)
    final isin = _findValidIsinMatches(normalized).firstOrNull?.group(1);

    // 4. Extract Date (DD/MM/YYYY, DD.MM.YYYY, or YYYY-MM-DD)
    final extractedDate = _extractDate(normalized);
    final dateDetected = extractedDate != null || fallbackDate != null;
    final date = extractedDate ?? fallbackDate ?? DateTime.now();

    // 5. Extract Currency prioritizing transaction amount/price lines over legal footers
    final currency = _extractCurrency(normalized);

    // Detect document-wide decimal convention (EU comma vs US dot) while ignoring
    // dotted dates (DD.MM.YYYY) and legal boilerplate.
    final numberStyle = _detectNumberStyle(normalized);

    // 6. Extract quantitative fields (horizontal whitespace only — never bleeds across \n)
    final shares = _extractLabeledNumber(
          normalized,
          _sharePatterns,
          style: numberStyle,
          preferTripleDigitThousands: false,
        ) ??
        0.0;

    final unitPrice = _extractLabeledNumber(
          normalized,
          _pricePatterns,
          style: numberStyle,
          preferTripleDigitThousands: false,
        ) ??
        0.0;

    final fees = _extractSummedLabeledNumbers(
      normalized,
      itemPatterns: _feePatterns,
      summaryPatterns: _feeSummaryPatterns,
      style: numberStyle,
    );

    final taxes = _extractSummedLabeledNumbers(
      normalized,
      itemPatterns: _taxPatterns,
      summaryPatterns: _taxSummaryPatterns,
      style: numberStyle,
    );

    double total = _extractTotalAmount(
      normalized,
      style: numberStyle,
      mode: mode,
      shares: shares,
      unitPrice: unitPrice,
      fees: fees,
      taxes: taxes,
    );

    if (total <= 0 && shares > 0 && unitPrice > 0) {
      final gross = shares * unitPrice;
      total = mode == ParsedBrokerMode.buy
          ? gross + fees + taxes
          : (gross - fees - taxes).clamp(0.0, double.infinity);
    }

    // Security name heuristic (line near ISIN)
    String? nameHint;
    if (isin != null) {
      final lines = normalized.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
      final idx = lines.indexWhere((l) => l.contains(isin));
      if (idx > 0 && lines[idx - 1].length > 3 && lines[idx - 1].length < 80) {
        nameHint = lines[idx - 1];
      }
    }

    return ParsedBrokerTransaction(
      brokerName: broker,
      mode: mode,
      date: date,
      dateDetected: dateDetected,
      isin: isin,
      securityNameHint: nameHint,
      shares: shares,
      unitPrice: unitPrice,
      totalAmount: total,
      fees: fees,
      taxes: taxes,
      currencyCode: currency,
      rawExcerpt: normalized.length > 400 ? '${normalized.substring(0, 400)}...' : normalized,
    );
  }

  static String _normalizeSpaces(String raw) {
    return raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\u00A0', ' ') // NBSP
        .replaceAll('\u202F', ' ') // Narrow NBSP (common in French PDFs: 1 234,56 €)
        .replaceAll('\u2009', ' '); // Thin space
  }

  static String _detectBroker(String lower) {
    if (lower.contains('boursobank') || lower.contains('boursorama')) {
      return 'BoursoBank';
    } else if (lower.contains('fortuneo')) {
      return 'Fortuneo';
    } else if (lower.contains('bourse direct')) {
      return 'Bourse Direct';
    } else if (lower.contains('saxo banque') || lower.contains('saxo bank')) {
      return 'Saxo Banque';
    } else if (lower.contains('trade republic')) {
      return 'Trade Republic';
    } else if (lower.contains('interactive brokers')) {
      return 'Interactive Brokers';
    } else if (lower.contains('degiro')) {
      return 'Degiro';
    } else if (lower.contains('scalable capital') || lower.contains('baader bank')) {
      return 'Scalable Capital';
    } else if (lower.contains('crédit agricole') || lower.contains('invest store')) {
      return 'Crédit Agricole';
    }
    return 'Relevé générique';
  }

  static DateTime? _extractDate(String text) {
    DateTime? validDate(int? y, int? m, int? d) {
      if (y == null || m == null || d == null) return null;
      if (y < 1900 || y > 2100 || m < 1 || m > 12 || d < 1 || d > 31) return null;
      final dt = DateTime(y, m, d);
      if (dt.year != y || dt.month != m || dt.day != d) return null;
      return dt;
    }

    for (final dmy in RegExp(r'\b(\d{2})[/\.](\d{2})[/\.](\d{4})\b').allMatches(text)) {
      final dt = validDate(
        int.tryParse(dmy.group(3)!),
        int.tryParse(dmy.group(2)!),
        int.tryParse(dmy.group(1)!),
      );
      if (dt != null) return dt;
    }
    for (final ymd in RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b').allMatches(text)) {
      final dt = validDate(
        int.tryParse(ymd.group(1)!),
        int.tryParse(ymd.group(2)!),
        int.tryParse(ymd.group(3)!),
      );
      if (dt != null) return dt;
    }
    return null;
  }

  static bool _isBoilerplateLine(String line) => _boilerplateLinePattern.hasMatch(line);

  static ParsedBrokerMode _detectMode(String normalized) {
    final buyLine = RegExp(
      r"^(?:(?:(?:ordre|avis|confirmation|bordereau)\s+d['’]|ex[ée]cution\s+d['’]un\s+ordre\s+d['’])(?:achat(?:\s+(?:au\s+comptant|srd|titres?|en\s+bourse))?|acquisition|souscription)\b|(?:achat(?:\s+(?:au\s+comptant|srd|titres?|en\s+bourse))?|souscription|kauf(?:\s+order)?|wertpapierkauf|buy(?:\s+order)?|purchase)\b|acquisition\b(?![ \t]*:))",
      caseSensitive: false,
    );
    final buyField = RegExp(
      r"\b(?:sens|type(?:\s+d['’](?:ordre|op[ée]ration))?|op[ée]ration|nature(?:\s+de\s+l['’]op[ée]ration)?|order\s*type|side|action|transaktion|gesch[äa]ftsart)[ \t]*[:\-][ \t]*(?:achat|acquisition|souscription|kauf|buy|purchase)\b",
      caseSensitive: false,
    );
    final buyHeaderSuffix = RegExp(
      r"[-–—:][ \t]*(?:achat(?:\s+au\s+comptant)?|kauf|buy(?:\s+order)?)\s*$",
      caseSensitive: false,
    );
    final buyPhrase = RegExp(
      r"\b(?:ordre|avis|confirmation|bordereau|ex[ée]cution\s+d['’]un\s+ordre)\s+d['’](?:achat|acquisition|souscription)\b|\bbuy\s+order\b",
      caseSensitive: false,
    );

    final sellLine = RegExp(
      r"^(?:(?:ordre|avis|confirmation|bordereau)\s+de\s+|ex[ée]cution\s+d['’]un\s+ordre\s+de\s+)?(?:vente(?:\s+(?:au\s+comptant|srd|titres?|en\s+bourse))?|cession(?:\s+de\s+titres)?|verkauf(?:\s+order)?|wertpapierverkauf|sell(?:\s+order)?)\b",
      caseSensitive: false,
    );
    final sellField = RegExp(
      r"\b(?:sens|type(?:\s+d['’](?:ordre|op[ée]ration))?|op[ée]ration|nature(?:\s+de\s+l['’]op[ée]ration)?|order\s*type|side|action|transaktion|gesch[äa]ftsart)[ \t]*[:\-][ \t]*(?:vente|cession|verkauf|sell)\b",
      caseSensitive: false,
    );
    final sellHeaderSuffix = RegExp(
      r"[-–—:][ \t]*(?:vente(?:\s+au\s+comptant)?|cession|verkauf|sell(?:\s+order)?)\s*$",
      caseSensitive: false,
    );
    final sellPhrase = RegExp(
      r"\b(?:ordre|avis|confirmation|bordereau|ex[ée]cution\s+d['’]un\s+ordre)\s+de\s+(?:vente|cession)\b|\bsell\s+order\b",
      caseSensitive: false,
    );

    final divLine = RegExp(
      r"^(?:(?:avis\s+de\s+)?(?:paiement|versement|distribution|d[ée]tachement|mise\s+en\s+paiement)\s+(?:de\s+|du\s+|des\s+|d['’])?)?(?:dividendes?|aussch[üu]ttung|ertragsgutschrift|d[ée]tachement(?:\s+de\s+coupon)?|coupon(?:\s+d['’]int[ée]r[êe]t)?|dividend(?:\s+(?:payment|distribution|credit|notice))?)\b",
      caseSensitive: false,
    );
    final divField = RegExp(
      r"\b(?:type(?:\s+d['’]op[ée]ration)?|op[ée]ration|nature(?:\s+de\s+l['’]op[ée]ration)?|event|transaktion|gesch[äa]ftsart)[ \t]*[:\-][ \t]*(?:dividendes?|aussch[üu]ttung|ertragsgutschrift|d[ée]tachement|coupon|dividend)\b",
      caseSensitive: false,
    );
    final divHeaderSuffix = RegExp(
      r"[-–—:][ \t]*(?:dividendes?|aussch[üu]ttung|ertragsgutschrift|d[ée]tachement|coupon|dividend(?:\s+payment)?)\s*$",
      caseSensitive: false,
    );
    final divPhrase = RegExp(
      r"\b(?:dividende\s+(?:brut|net|unitaire|par\s+(?:action|part|titre))|dividend\s+(?:per\s+share|amount|paid)|d[ée]tachement\s+de\s+coupon|paiement\s+de\s+dividende)\b",
      caseSensitive: false,
    );

    bool hasBuy = false;
    bool hasSell = false;
    bool hasDividend = false;

    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || _isBoilerplateLine(line)) continue;

      if (buyLine.hasMatch(line) ||
          buyField.hasMatch(line) ||
          buyHeaderSuffix.hasMatch(line) ||
          buyPhrase.hasMatch(line)) {
        hasBuy = true;
      }
      if (sellLine.hasMatch(line) ||
          sellField.hasMatch(line) ||
          sellHeaderSuffix.hasMatch(line) ||
          sellPhrase.hasMatch(line)) {
        hasSell = true;
      }
      // Only block lines that start with an ETF/index security name like "Dividend Yield ETF"
      // (allow real dividend headers such as "Dividende TotalEnergies SE" or "Dividend Payment - Apple Inc.").
      if (!_dividendSecurityNameLinePattern.hasMatch(line)) {
        if (divLine.hasMatch(line) ||
            divField.hasMatch(line) ||
            divHeaderSuffix.hasMatch(line) ||
            divPhrase.hasMatch(line)) {
          hasDividend = true;
        }
      }
    }

    if (hasBuy && !hasSell) return ParsedBrokerMode.buy;
    if (hasSell && !hasBuy) return ParsedBrokerMode.sell;
    if (hasDividend) return ParsedBrokerMode.dividend;
    return ParsedBrokerMode.buy;
  }

  static String _normalizeCurrencyToken(String raw) {
    switch (raw) {
      case '€':
        return 'EUR';
      case r'$':
      case r'US$':
        return 'USD';
      case r'CA$':
      case r'C$':
        return 'CAD';
      case r'A$':
      case r'AU$':
        return 'AUD';
      case r'HK$':
        return 'HKD';
      case r'S$':
      case r'SG$':
        return 'SGD';
      case r'NZ$':
        return 'NZD';
      case r'MX$':
        return 'MXN';
      case r'R$':
        return 'BRL';
      case '£':
        return 'GBP';
      case '¥':
        return 'JPY';
      case 'GBp':
        return 'GBp';
      case 'ZAc':
        return 'ZAc';
      case 'USc':
        return 'USc';
      case 'ILA':
        return 'ILA';
      default:
        return raw.toUpperCase();
    }
  }

  static String? _currencyNearMatch(String text, RegExpMatch match) {
    final lineStart = text.lastIndexOf('\n', match.start) + 1;
    final nl = text.indexOf('\n', match.end);
    final lineEnd = nl < 0 ? text.length : nl;

    // 1. Prefer currency immediately following the matched number on the same line
    final after = text.substring(match.end, lineEnd);
    final afterMatch = RegExp(
      r'^[ \t]*(' + _currencyTokenRegex.pattern + r')',
    ).firstMatch(after);
    if (afterMatch != null) return _normalizeCurrencyToken(afterMatch.group(1)!);

    // 2. Check currency prefix captured inside the label->number span (e.g. "Price: $400.00")
    final inside = text.substring(match.start, match.end);
    final insideMatch = _currencyTokenRegex.firstMatch(inside);
    if (insideMatch != null) return _normalizeCurrencyToken(insideMatch.group(0)!);

    // 3. Check anywhere else on that same transaction line
    final line = text.substring(lineStart, lineEnd);
    final lineMatch = _currencyTokenRegex.firstMatch(line);
    if (lineMatch != null) return _normalizeCurrencyToken(lineMatch.group(0)!);

    return null;
  }

  static String _extractCurrency(String normalized) {
    // 1. Currency directly attached to Total / Net Amount lines (settlement currency)
    for (final p in _totalPatterns) {
      final m = RegExp(p, caseSensitive: false).firstMatch(normalized);
      if (m != null) {
        final c = _currencyNearMatch(normalized, m);
        if (c != null) return c;
      }
    }

    // 2. Currency directly attached to Price / Fees / Taxes lines
    for (final patterns in [_pricePatterns, _feeSummaryPatterns, _feePatterns, _taxSummaryPatterns, _taxPatterns]) {
      for (final p in patterns) {
        final m = RegExp(p, caseSensitive: false).firstMatch(normalized);
        if (m != null) {
          final c = _currencyNearMatch(normalized, m);
          if (c != null) return c;
        }
      }
    }

    // 3. Explicit Currency / Devise / Währung field
    final explicitField = RegExp(
      r'\b(?:devise(?:\s+de\s+r[èe]glement)?|currency|w[äa]hrung|monnaie)[ \t]*[:\-][ \t]*(' +
          _currencyTokenRegex.pattern +
          r')',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (explicitField != null && explicitField.group(1) != null) {
      return _normalizeCurrencyToken(explicitField.group(1)!);
    }

    // 4. Fallback: count currency tokens adjacent to numbers on non-boilerplate lines
    final counts = <String, int>{};
    final numCurrRegex = RegExp(
      r'(?:\d[ \t]*(' +
          _currencyTokenRegex.pattern +
          r')|(' +
          _currencyTokenRegex.pattern +
          r')[ \t]*\d)',
    );
    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || _isBoilerplateLine(line)) continue;
      for (final m in numCurrRegex.allMatches(line)) {
        final tok = m.group(1) ?? m.group(2);
        if (tok != null) {
          final norm = _normalizeCurrencyToken(tok);
          counts[norm] = (counts[norm] ?? 0) + 1;
        }
      }
    }
    if (counts.isNotEmpty) {
      String best = counts.keys.first;
      int bestCount = counts[best]!;
      counts.forEach((k, v) {
        if (v > bestCount) {
          best = k;
          bestCount = v;
        }
      });
      return best;
    }

    return 'EUR';
  }

  static _NumberStyle _detectNumberStyle(String text) {
    // Strip European & ISO dotted dates (e.g. 15.03.2024, 15.03.24, 2024.03.15)
    // so DD.MM.YYYY dates never falsely match as US dot-decimal numbers.
    final sanitized = text
        .replaceAll(RegExp(r'\b\d{1,2}\.\d{1,2}\.\d{2,4}\b'), ' ')
        .replaceAll(RegExp(r'\b\d{4}\.\d{1,2}\.\d{1,2}\b'), ' ');

    // First inspect non-boilerplate quantitative/currency lines so stray numbers
    // in legal footers cannot degrade style detection to unknown.
    final quantLines = sanitized
        .split('\n')
        .where(
          (l) =>
              !_isBoilerplateLine(l) &&
              (_quantFieldLinePattern.hasMatch(l) || _currencyTokenRegex.hasMatch(l)),
        )
        .join('\n');

    final fromQuant = _detectNumberStyleInChunk(quantLines);
    if (fromQuant != _NumberStyle.unknown) return fromQuant;
    return _detectNumberStyleInChunk(sanitized);
  }

  static _NumberStyle _detectNumberStyleInChunk(String chunk) {
    if (chunk.isEmpty) return _NumberStyle.unknown;

    final euMatches = RegExp(
      r'(?<![.,\d])(?:\d{1,3}(?:\.\d{3})+,\d+|[1-9]\d{0,2}(?:\.\d{3}){2,}|0,\d+|\d+,(?:\d{1,2}|\d{4,}))(?![.,\d])',
    ).allMatches(chunk).length;

    final usMatches = RegExp(
      r'(?<![.,\d])(?:\d{1,3}(?:,\d{3})+\.\d+|[1-9]\d{0,2}(?:,\d{3}){2,}|0\.\d+|\d+\.(?:\d{1,2}|\d{4,}))(?![.,\d])',
    ).allMatches(chunk).length;

    if (euMatches > 0 && usMatches == 0) return _NumberStyle.euCommaDecimal;
    if (usMatches > 0 && euMatches == 0) return _NumberStyle.usDotDecimal;
    if (euMatches >= usMatches * 2 && euMatches > 0) return _NumberStyle.euCommaDecimal;
    if (usMatches >= euMatches * 2 && usMatches > 0) return _NumberStyle.usDotDecimal;
    return _NumberStyle.unknown;
  }

  static double _extractTotalAmount(
    String normalized, {
    required _NumberStyle style,
    required ParsedBrokerMode mode,
    required double shares,
    required double unitPrice,
    required double fees,
    required double taxes,
  }) {
    final lines = normalized.split('\n');
    double? matchPatterns(List<String> patterns, {required bool isGross}) {
      for (final p in patterns) {
        final rx = RegExp(p, caseSensitive: false);
        for (final rawLine in lines) {
          if (_isBoilerplateLine(rawLine)) continue;
          for (final m in rx.allMatches(rawLine)) {
            if (m.group(1) == null) continue;
            final raw = m.group(1)!;
            if (style != _NumberStyle.unknown) {
              final v = _parseEuropeanNumber(raw, style: style, preferTripleDigitThousands: false);
              if (v != null && v > 0) return v;
            } else {
              final asDecimal = _parseEuropeanNumber(
                raw,
                style: style,
                preferTripleDigitThousands: false,
              );
              final asThousands = _parseEuropeanNumber(
                raw,
                style: style,
                preferTripleDigitThousands: true,
              );
              if (asDecimal != null &&
                  asThousands != null &&
                  (asDecimal - asThousands).abs() > 1e-9 &&
                  shares > 0 &&
                  unitPrice > 0) {
                final gross = shares * unitPrice;
                final expected = isGross
                    ? gross
                    : (mode == ParsedBrokerMode.buy
                        ? gross + fees + taxes
                        : (gross - fees - taxes > 0 ? gross - fees - taxes : gross));
                final errDec = (asDecimal - expected).abs();
                final errThou = (asThousands - expected).abs();
                final chosen = errThou < errDec ? asThousands : asDecimal;
                if (chosen > 0) return chosen;
              }
              if (asDecimal != null && asDecimal > 0) return asDecimal;
            }
          }
        }
      }
      return null;
    }

    final netTotal = matchPatterns(_totalPatterns, isGross: false);
    if (netTotal != null) return netTotal;

    final grossTotal = matchPatterns(_grossTotalPatterns, isGross: true);
    if (grossTotal != null) {
      return mode == ParsedBrokerMode.buy
          ? grossTotal + fees + taxes
          : (grossTotal - fees - taxes).clamp(0.0, double.infinity);
    }
    return 0.0;
  }

  /// Sums all distinct non-zero labeled fee/tax lines (e.g. Impôt + Prélèvements sociaux,
  /// or Frais 0,00 € followed by Commission 4,95 €), avoiding double-counting summary rows.
  static double _extractSummedLabeledNumbers(
    String text, {
    required List<String> itemPatterns,
    required List<String> summaryPatterns,
    _NumberStyle style = _NumberStyle.unknown,
  }) {
    final summaryRegexes = [for (final p in summaryPatterns) RegExp(p, caseSensitive: false)];
    final itemRegexes = [for (final p in itemPatterns) RegExp(p, caseSensitive: false)];
    double? summaryMax;
    double individualSum = 0.0;

    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || _isBoilerplateLine(line)) continue;

      final summarySpans = <(int, int)>[];
      for (final rx in summaryRegexes) {
        for (final m in rx.allMatches(line)) {
          if (m.group(1) == null) continue;
          summarySpans.add((m.start, m.end));
          final v = _parseEuropeanNumber(
            m.group(1)!,
            style: style,
            preferTripleDigitThousands: false,
          );
          if (v != null && v > 0) {
            summaryMax = summaryMax == null ? v : (v > summaryMax ? v : summaryMax);
          }
        }
      }

      final matchedItemSpans = <(int, int)>[];
      for (final rx in itemRegexes) {
        for (final m in rx.allMatches(line)) {
          if (m.group(1) == null) continue;
          final overlapsSummary =
              summarySpans.any((s) => m.start < s.$2 && m.end > s.$1);
          if (overlapsSummary) continue;
          final overlapsItem =
              matchedItemSpans.any((s) => m.start < s.$2 && m.end > s.$1);
          if (overlapsItem) continue;
          matchedItemSpans.add((m.start, m.end));
          final v = _parseEuropeanNumber(
            m.group(1)!,
            style: style,
            preferTripleDigitThousands: false,
          );
          if (v != null && v > 0) {
            individualSum += v;
          }
        }
      }
    }

    if (summaryMax != null && summaryMax >= individualSum) {
      return summaryMax;
    }
    return individualSum;
  }

  static double? _extractLabeledNumber(
    String text,
    List<String> patterns, {
    _NumberStyle style = _NumberStyle.unknown,
    bool preferTripleDigitThousands = false,
  }) {
    final lines = text.split('\n');
    for (final p in patterns) {
      final rx = RegExp(p, caseSensitive: false);
      for (final rawLine in lines) {
        if (_isBoilerplateLine(rawLine)) continue;
        for (final m in rx.allMatches(rawLine)) {
          if (m.group(1) != null) {
            final v = _parseEuropeanNumber(
              m.group(1)!,
              style: style,
              preferTripleDigitThousands: preferTripleDigitThousands,
            );
            if (v != null && v > 0) return v;
          }
        }
      }
    }
    return null;
  }

  static double? _parseEuropeanNumber(
    String raw, {
    _NumberStyle style = _NumberStyle.unknown,
    bool preferTripleDigitThousands = false,
  }) {
    var s = raw.trim().replaceAll(RegExp(r"[ '’]+"), '');
    s = s.replaceAll(RegExp(r'^[.,]+|[.,]+$'), '');
    if (s.isEmpty) return null;

    final hasComma = s.contains(',');
    final hasDot = s.contains('.');
    if (hasComma && hasDot) {
      if (s.lastIndexOf(',') > s.lastIndexOf('.')) {
        s = s.replaceAll('.', '').replaceAll(',', '.');
      } else {
        s = s.replaceAll(',', '');
      }
    } else if (hasComma) {
      final commaCount = ','.allMatches(s).length;
      if (commaCount > 1 && RegExp(r'^[1-9]\d{0,2}(?:,\d{3})+$').hasMatch(s)) {
        s = s.replaceAll(',', '');
      } else if (commaCount == 1 &&
          RegExp(r'^[1-9]\d{0,2},\d{3}$').hasMatch(s) &&
          (style == _NumberStyle.usDotDecimal ||
              (style == _NumberStyle.unknown && preferTripleDigitThousands))) {
        s = s.replaceAll(',', '');
      } else {
        s = s.replaceAll(',', '.');
      }
    } else if (hasDot) {
      final dotCount = '.'.allMatches(s).length;
      if (dotCount > 1 && RegExp(r'^[1-9]\d{0,2}(?:\.\d{3})+$').hasMatch(s)) {
        s = s.replaceAll('.', '');
      } else if (dotCount == 1 &&
          RegExp(r'^[1-9]\d{0,2}\.\d{3}$').hasMatch(s) &&
          (style == _NumberStyle.euCommaDecimal ||
              (style == _NumberStyle.unknown && preferTripleDigitThousands))) {
        s = s.replaceAll('.', '');
      }
    }
    return double.tryParse(s);
  }
}

enum _NumberStyle { euCommaDecimal, usDotDecimal, unknown }

class _PdfDecompressionBudgetExceededException implements Exception {
  const _PdfDecompressionBudgetExceededException();
}

class _PdfBoundedSink implements Sink<List<int>> {
  final int maxBytes;
  final void Function(List<int>) onChunk;

  _PdfBoundedSink(this.maxBytes, this.onChunk);

  @override
  void add(List<int> data) => onChunk(data);

  @override
  void close() {}
}
