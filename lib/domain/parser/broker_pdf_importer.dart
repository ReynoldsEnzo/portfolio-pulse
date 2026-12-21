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
  /// Extracts text from PDF bytes using a pure-Dart open-source extractor (FlateDecode
  /// + BT/ET text operators) as cross-platform fallback when native PDFBox is unavailable.
  static String extractTextPureDart(Uint8List pdfBytes) {
    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
    final out = StringBuffer();

    void extractOperators(String content) {
      // Extract literal strings (...) inside Tj / TJ / ' / "
      final tjMatches = RegExp(r'''\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*(?:Tj|'|" )''')
          .allMatches(content);
      for (final m in tjMatches) {
        final s = _unescapePdfString(m.group(1) ?? '');
        if (s.trim().isNotEmpty) out.writeln(s);
      }
      final arrMatches = RegExp(r'\[(.*?)\]\s*TJ', dotAll: true).allMatches(content);
      for (final m in arrMatches) {
        final inner = m.group(1) ?? '';
        final lineBuf = StringBuffer();
        for (final part in RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)').allMatches(inner)) {
          lineBuf.write(_unescapePdfString(part.group(1) ?? ''));
        }
        final line = lineBuf.toString().trim();
        if (line.isNotEmpty) out.writeln(line);
      }
    }

    // 1. Scan raw uncompressed content streams
    extractOperators(rawLatin);

    // 2. Scan FlateDecode streams in O(N) using start offset (zero substring copies)
    //    with a strict 20 MB decompression cap per stream to block PDF bombs.
    const maxPdfStreamBytes = 20 * 1024 * 1024;
    final streamStartPattern = RegExp(r'stream\r?\n');
    final endStreamPattern = RegExp(r'\r?\n?endstream');
    int searchFrom = 0;
    while (searchFrom < rawLatin.length) {
      final startMatch = streamStartPattern.matchAsPrefix(rawLatin, searchFrom) ??
          streamStartPattern.allMatches(rawLatin, searchFrom).firstOrNull;
      if (startMatch == null) break;
      final dataStart = startMatch.end;
      final endMatch = endStreamPattern.allMatches(rawLatin, dataStart).firstOrNull;
      if (endMatch == null) break;
      final dataEnd = endMatch.start;
      searchFrom = endMatch.end;

      if (dataEnd <= dataStart || dataEnd > pdfBytes.length) continue;
      final slice = Uint8List.sublistView(pdfBytes, dataStart, dataEnd);
      try {
        final inflated = _inflateBounded(slice, maxPdfStreamBytes);
        final decoded = latin1.decode(inflated, allowInvalid: true);
        if (decoded.contains('Tj') || decoded.contains('TJ')) {
          extractOperators(decoded);
        }
      } catch (_) {
        // Not a FlateDecode text stream (image, font, etc.) or exceeded safety cap
      }
    }

    return out.toString();
  }

  static Uint8List _inflateBounded(Uint8List compressed, int maxBytes) {
    final builder = BytesBuilder(copy: false);
    int total = 0;
    final sink = _PdfBoundedSink(maxBytes, (chunk) {
      total += chunk.length;
      if (total > maxBytes) {
        throw const FormatException('PDF stream exceeded decompression limit.');
      }
      builder.add(chunk);
    });
    final conv = ZLibDecoder().startChunkedConversion(sink);
    const chunkSize = 32 * 1024;
    for (int off = 0; off < compressed.length; off += chunkSize) {
      final end = (off + chunkSize < compressed.length) ? off + chunkSize : compressed.length;
      conv.add(Uint8List.sublistView(compressed, off, end));
    }
    conv.close();
    return builder.toBytes();
  }

  static String _unescapePdfString(String s) {
    return s
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', '')
        .replaceAll(r'\t', ' ')
        .replaceAll(r'\(', '(')
        .replaceAll(r'\)', ')')
        .replaceAll(r'\\', r'\');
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

  /// Parses one or multiple transactions from an extracted broker statement text.
  /// Automatically splits multi-order statements whenever multiple distinct ISIN
  /// transaction blocks appear.
  static List<ParsedBrokerTransaction> parseAllTransactions(String rawText) {
    final normalized = _normalizeSpaces(rawText);
    final isinMatches = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}[0-9])\b').allMatches(normalized).toList();
    final uniqueIsins = isinMatches.map((m) => m.group(1)!).toSet();

    // Multi-transaction statement: split into non-overlapping blocks around each ISIN occurrence
    if (uniqueIsins.length > 1) {
      final headerBroker = _detectBroker(normalized.toLowerCase());
      final results = <ParsedBrokerTransaction>[];
      for (int i = 0; i < isinMatches.length; i++) {
        final minStart = i == 0 ? 0 : isinMatches[i - 1].end;
        // Start at the line break or blank line between the previous ISIN and this one
        int start = i == 0 ? 0 : (isinMatches[i].start - 80).clamp(minStart, isinMatches[i].start);
        if (i > 0) {
          final blankLine = normalized.lastIndexOf('\n\n', isinMatches[i].start);
          if (blankLine >= minStart) {
            start = blankLine + 2;
          }
        }
        int end = normalized.length;
        if (i + 1 < isinMatches.length) {
          final nextBlank = normalized.indexOf('\n\n', isinMatches[i].end);
          if (nextBlank > isinMatches[i].end && nextBlank < isinMatches[i + 1].start) {
            end = nextBlank;
          } else {
            end = isinMatches[i + 1].start;
          }
        }
        final chunk = normalized.substring(start, end);
        final parsed = parseStatementText(chunk, fallbackBroker: headerBroker);
        if (parsed.totalAmount > 0 || parsed.shares > 0) {
          results.add(parsed);
        }
      }
      if (results.isNotEmpty) return results;
    }

    return [parseStatementText(normalized)];
  }

  static ParsedBrokerTransaction parseStatementText(
    String rawText, {
    String? fallbackBroker,
  }) {
    final normalized = _normalizeSpaces(rawText);
    final lower = normalized.toLowerCase();

    // 1. Detect broker (French + European brokers)
    var broker = _detectBroker(lower);
    if (broker == 'Relevé générique' && fallbackBroker != null) {
      broker = fallbackBroker;
    }

    // 2. Detect operation type
    ParsedBrokerMode mode = ParsedBrokerMode.buy;
    if (lower.contains('dividende') ||
        lower.contains('dividend') ||
        lower.contains('ausschüttung') ||
        lower.contains('détachement') ||
        lower.contains('coupon')) {
      mode = ParsedBrokerMode.dividend;
    } else if (lower.contains('vente') ||
        lower.contains('cession') ||
        lower.contains('verkauf') ||
        lower.contains('sell order') ||
        RegExp(r'\bsell\b').hasMatch(lower)) {
      mode = ParsedBrokerMode.sell;
    }

    // 3. Extract ISIN
    final isinMatch = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}[0-9])\b').firstMatch(normalized);
    final isin = isinMatch?.group(1);

    // 4. Extract Date (DD/MM/YYYY, DD.MM.YYYY, or YYYY-MM-DD)
    final extractedDate = _extractDate(normalized);
    final dateDetected = extractedDate != null;
    final date = extractedDate ?? DateTime.now();

    // 5. Extract Currency
    String currency = 'EUR';
    if (RegExp(r'\bUSD\b|\$').hasMatch(normalized) && !RegExp(r'\bEUR\b|€').hasMatch(normalized)) {
      currency = 'USD';
    } else if (RegExp(r'\bCHF\b').hasMatch(normalized) && !RegExp(r'\bEUR\b|€').hasMatch(normalized)) {
      currency = 'CHF';
    } else if (RegExp(r'\bGBP\b|£').hasMatch(normalized) && !RegExp(r'\bEUR\b|€').hasMatch(normalized)) {
      currency = 'GBP';
    }

    // 6. Extract quantitative fields (supports FR/DE/EN labels across BoursoBank, Fortuneo, Bourse Direct, Saxo, TR, Degiro, IBKR)
    final shares = _extractLabeledNumber(normalized, [
          r'quantit[ée]\s*(?:ex[ée]cut[ée]e|n[ée]goci[ée]e)?\s*[:\-]?\s*([\d\s.,]+)',
          r'nombre\s+de\s+(?:titres|parts|actions)\s*[:\-]?\s*([\d\s.,]+)',
          r'nb\s*titres\s*[:\-]?\s*([\d\s.,]+)',
          r'shares?\s*[:\-]?\s*([\d\s.,]+)',
          r'st[üu]ck\s*[:\-]?\s*([\d\s.,]+)',
          r'qty\s*[:\-]?\s*([\d\s.,]+)',
        ]) ??
        0.0;

    final unitPrice = _extractLabeledNumber(normalized, [
          r'cours\s*(?:d.ex[ée]cution|ex[ée]cut[ée]|unitaire|moyen)?\s*[:\-]?\s*([\d\s.,]+)',
          r'prix\s*(?:unitaire|d.ex[ée]cution|ex[ée]cut[ée])?\s*[:\-]?\s*([\d\s.,]+)',
          r'ausf[üu]hrungskurs\s*[:\-]?\s*([\d\s.,]+)',
          r'kurs\s*[:\-]?\s*([\d\s.,]+)',
          r'price\s*[:\-]?\s*([\d\s.,]+)',
        ]) ??
        0.0;

    final fees = _extractLabeledNumber(normalized, [
          r'(?:frais\s+de\s+courtage|frais\s+totaux|frais|courtages?|commissions?|fremdkostenzuschlag|ordergeb[üu]hr)\s*[:\-]?\s*([\d\s.,]+)',
          r'fees?\s*[:\-]?\s*([\d\s.,]+)',
        ]) ??
        0.0;

    final taxes = _extractLabeledNumber(normalized, [
          r'(?:taxe\s+sur\s+les\s+transactions\s+financi[èe]res|droit\s+de\s+timbre|imp[ôo]ts?|taxes?|retenue\s+[àa]\s+la\s+source|pr[ée]l[èe]vements?\s+sociaux|ttf|steuer|withholding\s+tax)\s*[:\-]?\s*([\d\s.,]+)',
        ]) ??
        0.0;

    double total = _extractLabeledNumber(normalized, [
          r'montant\s+(?:total\s+)?net\s*(?:[àa]\s*(?:votre\s*)?(?:d[ée]bit|cr[ée]dit)|r[ée]gl[ée]|pay[ée])?\s*[:\-]?\s*([\d\s.,]+)',
          r'net\s+[àa]\s+(?:payer|cr[ée]diter|d[ée]biter)\s*[:\-]?\s*([\d\s.,]+)',
          r'total\s*(?:net|g[ée]n[ée]ral|amount)?\s*[:\-]?\s*([\d\s.,]+)',
          r'gesamt(?:betrag)?\s*[:\-]?\s*([\d\s.,]+)',
          r'net\s+amount\s*[:\-]?\s*([\d\s.,]+)',
          r'montant\s+brut\s*[:\-]?\s*([\d\s.,]+)',
        ]) ??
        0.0;

    if (total <= 0 && shares > 0 && unitPrice > 0) {
      final gross = shares * unitPrice;
      total = mode == ParsedBrokerMode.buy ? gross + fees + taxes : gross - fees - taxes;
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
    final dmy = RegExp(r'\b(\d{2})[/\.](\d{2})[/\.](\d{4})\b').firstMatch(text);
    if (dmy != null) {
      final d = int.tryParse(dmy.group(1)!);
      final m = int.tryParse(dmy.group(2)!);
      final y = int.tryParse(dmy.group(3)!);
      if (d != null && m != null && y != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }
    final ymd = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b').firstMatch(text);
    if (ymd != null) {
      final y = int.tryParse(ymd.group(1)!);
      final m = int.tryParse(ymd.group(2)!);
      final d = int.tryParse(ymd.group(3)!);
      if (d != null && m != null && y != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }
    return null;
  }

  static double? _extractLabeledNumber(String text, List<String> patterns) {
    for (final p in patterns) {
      final m = RegExp(p, caseSensitive: false).firstMatch(text);
      if (m != null && m.group(1) != null) {
        final v = _parseEuropeanNumber(m.group(1)!);
        if (v != null && v > 0) return v;
      }
    }
    return null;
  }

  static double? _parseEuropeanNumber(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'\s+'), '');
    if (s.isEmpty) return null;
    if (s.contains(',') && s.contains('.')) {
      if (s.lastIndexOf(',') > s.lastIndexOf('.')) {
        s = s.replaceAll('.', '').replaceAll(',', '.');
      } else {
        s = s.replaceAll(',', '');
      }
    } else if (s.contains(',')) {
      s = s.replaceAll(',', '.');
    }
    return double.tryParse(s);
  }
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
