import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import 'brokers/boursobank_profile.dart';
import 'brokers/broker_pdf_parsing_utils.dart';
import 'brokers/broker_pdf_profile.dart';
import 'brokers/comdirect_profile.dart';
import 'brokers/degiro_profile.dart';
import 'brokers/ing_de_profile.dart';
import 'brokers/interactive_brokers_profile.dart';
import 'brokers/scalable_capital_profile.dart';
import 'brokers/swissquote_profile.dart';
import 'brokers/trade_republic_profile.dart';

export 'brokers/broker_pdf_profile.dart';

/// Domain-level operation mode parsed from a broker PDF notice (zero UI dependency).
enum ParsedBrokerMode {
  buy,
  sell,
  dividend,
}

class ParsedBrokerTransaction {
  final String brokerName;
  final String? brokerProfileId;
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
  final double? grossAmount;
  final double? fxRate;
  final String? forexCurrencyCode;
  final double? forexGrossAmount;
  final String rawExcerpt;

  ParsedBrokerTransaction({
    required this.brokerName,
    this.brokerProfileId,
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
    this.grossAmount,
    this.fxRate,
    this.forexCurrencyCode,
    this.forexGrossAmount,
    required this.rawExcerpt,
  });
}

/// 100% Open-Source (MIT / Apache-2.0) modular broker PDF parser with dedicated
/// profiles for Trade Republic, Interactive Brokers (IBKR), DEGIRO, BoursoBank /
/// Boursorama, Scalable Capital, ING (DE), Comdirect, and Swissquote, plus a
/// generic heuristic fallback for Fortuneo, Bourse Direct, Saxo Banque,
/// Crédit Agricole, and arbitrary broker notices.
///
/// Supports multi-transaction statements via [parseAllTransactions], handles French
/// narrow no-break spaces (`\u202F`), non-breaking spaces (`\u00A0`), Swiss
/// apostrophe grouping (`1'234.56`), and includes a pure-Dart fallback PDF text
/// extractor for non-Android platforms & unit tests.
class BrokerPdfImporter {
  /// Hard security caps against PDF decompression bombs & memory exhaustion.
  static const int maxPdfInputBytes = 25 * 1024 * 1024; // 25 MB raw input cap
  static const int maxTotalDecompressedBytes = 20 * 1024 * 1024; // 20 MB cumulative inflate cap
  static const int maxExtractedChars = 2 * 1024 * 1024; // 2M extracted text chars
  static const int maxPdfStreams = 2000; // Max stream objects processed per PDF

  /// Ordered registry of dedicated broker profiles evaluated in priority order
  /// before falling back to the generic heuristic parser.
  static const List<BrokerPdfProfile> profiles = [
    TradeRepublicProfile(),
    InteractiveBrokersProfile(),
    DegiroProfile(),
    BoursoBankProfile(),
    ScalableCapitalProfile(),
    ComdirectProfile(),
    SwissquoteProfile(),
    IngDeProfile(),
  ];

  /// Returns the first registered [BrokerPdfProfile] matching [rawText], or `null`
  /// when the statement should be handled by the generic fallback parser.
  static BrokerPdfProfile? matchProfile(String rawText) {
    final normalized = BrokerPdfParsingUtils.normalizeSpaces(rawText);
    for (final profile in profiles) {
      if (profile.matches(normalized)) return profile;
    }
    return null;
  }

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

  /// Validates an ISO 6166 ISIN using the official Luhn mod-10 check-digit algorithm.
  /// Rejects false positives such as account/order references (`PEA000123456`, `ORD202501011`).
  static bool isValidIsin(String candidate) => BrokerPdfParsingUtils.isValidIsin(candidate);

  /// Parses one or multiple transactions from an extracted broker statement text.
  /// Dispatches to the first matching [BrokerPdfProfile] in [profiles] before
  /// falling back to the generic multi-order heuristic parser.
  static List<ParsedBrokerTransaction> parseAllTransactions(String rawText) {
    final normalized = BrokerPdfParsingUtils.normalizeSpaces(rawText);

    // 1. Dispatch through dedicated broker profiles in priority order
    for (final profile in profiles) {
      if (profile.matches(normalized)) {
        final parsed = profile.parse(normalized);
        if (parsed.isNotEmpty) return parsed;
      }
    }

    // 2. Generic heuristic fallback (supports multi-order statements & other brokers)
    return _parseAllGeneric(normalized);
  }

  /// Parses a single statement (or statement chunk), dispatching through the
  /// matching [BrokerPdfProfile] before falling back to the generic heuristic parser.
  static ParsedBrokerTransaction parseStatementText(
    String rawText, {
    String? fallbackBroker,
    DateTime? fallbackDate,
  }) {
    final normalized = BrokerPdfParsingUtils.normalizeSpaces(rawText);

    for (final profile in profiles) {
      if (profile.matches(normalized)) {
        final parsed = profile.parse(normalized);
        if (parsed.isNotEmpty) {
          final first = parsed.first;
          if (!first.dateDetected && fallbackDate != null) {
            return ParsedBrokerTransaction(
              brokerName: first.brokerName,
              brokerProfileId: first.brokerProfileId,
              mode: first.mode,
              date: fallbackDate,
              dateDetected: true,
              isin: first.isin,
              securityNameHint: first.securityNameHint,
              shares: first.shares,
              unitPrice: first.unitPrice,
              totalAmount: first.totalAmount,
              fees: first.fees,
              taxes: first.taxes,
              currencyCode: first.currencyCode,
              grossAmount: first.grossAmount,
              fxRate: first.fxRate,
              forexCurrencyCode: first.forexCurrencyCode,
              forexGrossAmount: first.forexGrossAmount,
              rawExcerpt: first.rawExcerpt,
            );
          }
          return first;
        }
      }
    }

    return _parseGenericSingle(
      normalized,
      fallbackBroker: fallbackBroker,
      fallbackDate: fallbackDate,
    );
  }

  static List<ParsedBrokerTransaction> _parseAllGeneric(String normalized) {
    final blocks = BrokerPdfParsingUtils.splitMultiOrderBlocks(normalized);
    if (blocks.length > 1) {
      final headerBroker = _detectGenericBroker(normalized.toLowerCase());
      final firstIsin = BrokerPdfParsingUtils.findValidIsinMatches(normalized).firstOrNull;
      final headerDate = firstIsin != null
          ? BrokerPdfParsingUtils.extractDate(normalized.substring(0, firstIsin.start))
          : null;

      final results = <ParsedBrokerTransaction>[];
      for (final chunk in blocks) {
        final parsed = _parseGenericSingle(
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
    return [_parseGenericSingle(normalized)];
  }

  static ParsedBrokerTransaction _parseGenericSingle(
    String normalized, {
    String? fallbackBroker,
    DateTime? fallbackDate,
  }) {
    var broker = _detectGenericBroker(normalized.toLowerCase());
    if (broker == 'Relevé générique' && fallbackBroker != null) {
      broker = fallbackBroker;
    }
    return BrokerPdfParsingUtils.parseSingleChunk(
      normalized,
      brokerName: broker,
      brokerProfileId: 'generic',
      fallbackDate: fallbackDate,
    );
  }

  static String _detectGenericBroker(String lower) {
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
      return 'DEGIRO';
    } else if (lower.contains('scalable capital') || lower.contains('baader bank')) {
      return 'Scalable Capital';
    } else if (lower.contains('crédit agricole') || lower.contains('invest store')) {
      return 'Crédit Agricole';
    } else if (lower.contains('comdirect')) {
      return 'Comdirect';
    } else if (lower.contains('swissquote')) {
      return 'Swissquote';
    } else if (lower.contains('ing-diba') || lower.contains('ing diba')) {
      return 'ING (DE)';
    }
    return 'Relevé générique';
  }
}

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
