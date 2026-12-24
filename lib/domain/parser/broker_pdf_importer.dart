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

  /// Matches a single formatted number strictly on ONE line (never crosses `\n`):
  /// - Space/apostrophe thousands: `1 234 567,89`, `1'234.56`
  /// - Dot thousands: `1.234.567,89`, `1.234.567`
  /// - Comma thousands: `1,234,567.89`, `1,234,567`
  /// - Plain / decimal numbers: `1234,56`, `1234.56`, `1234`
  static const String _numberPattern =
      r"(\d{1,3}(?:[ \t'’]\d{3})+(?!\d)(?:[.,]\d+)?|\d{1,3}(?:\.\d{3})+(?!\d)(?:,\d+)?|\d{1,3}(?:,\d{3})+(?!\d)(?:\.\d+)?|\d+(?:[.,]\d+)?)";

  static final RegExp _quantFieldLinePattern = RegExp(
    r'\b(?:quantit[ée]|nombre[ \t]+de[ \t]+(?:titres|parts|actions)|nb[ \t]*titres|shares?|st[üu]ck|qty|cours|prix|ausf[üu]hrungskurs|kurs|price|frais|courtages?|commissions?|fees?|taxe|imp[ôo]ts?|ttf|steuer|withholding|montant|net[ \t]+[àa]|total|gesamt(?:betrag)?|net[ \t]+amount)\b',
    caseSensitive: false,
  );

  /// Parses one or multiple transactions from an extracted broker statement text.
  /// Automatically splits multi-order statements into non-overlapping blocks across
  /// distinct orders (including repeated orders for the SAME ISIN).
  static List<ParsedBrokerTransaction> parseAllTransactions(String rawText) {
    final normalized = _normalizeSpaces(rawText);
    final isinMatches = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}[0-9])\b').allMatches(normalized).toList();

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
    final dateDetected = extractedDate != null || fallbackDate != null;
    final date = extractedDate ?? fallbackDate ?? DateTime.now();

    // 5. Extract Currency
    String currency = 'EUR';
    if (RegExp(r'\bUSD\b|\$').hasMatch(normalized) && !RegExp(r'\bEUR\b|€').hasMatch(normalized)) {
      currency = 'USD';
    } else if (RegExp(r'\bCHF\b').hasMatch(normalized) && !RegExp(r'\bEUR\b|€').hasMatch(normalized)) {
      currency = 'CHF';
    } else if (RegExp(r'\bGBP\b|£').hasMatch(normalized) && !RegExp(r'\bEUR\b|€').hasMatch(normalized)) {
      currency = 'GBP';
    }

    // Detect document-wide decimal convention (EU comma vs US dot) so single-separator
    // thousands like "1.000 EUR" vs "1,000 USD" are disambiguated from 3-decimal shares.
    final numberStyle = _detectNumberStyle(normalized);

    // 6. Extract quantitative fields (horizontal whitespace only — never bleeds across \n)
    final shares = _extractLabeledNumber(
          normalized,
          [
            r'quantit[ée][ \t]*(?:ex[ée]cut[ée]e|n[ée]goci[ée]e)?[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'nombre[ \t]+de[ \t]+(?:titres|parts|actions)[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'nb[ \t]*titres[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'shares?[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'st[üu]ck[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'qty[ \t]*[:\-]?[ \t]*' + _numberPattern,
          ],
          style: numberStyle,
          preferTripleDigitThousands: false,
        ) ??
        0.0;

    final unitPrice = _extractLabeledNumber(
          normalized,
          [
            r'cours[ \t]*(?:d.ex[ée]cution|ex[ée]cut[ée]|unitaire|moyen)?[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'prix[ \t]*(?:unitaire|d.ex[ée]cution|ex[ée]cut[ée])?[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'ausf[üu]hrungskurs[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'kurs[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'price[ \t]*[:\-]?[ \t]*' + _numberPattern,
          ],
          style: numberStyle,
          preferTripleDigitThousands: true,
        ) ??
        0.0;

    final fees = _extractLabeledNumber(
          normalized,
          [
            r'(?:frais[ \t]+de[ \t]+courtage|frais[ \t]+totaux|frais|courtages?|commissions?|fremdkostenzuschlag|ordergeb[üu]hr)[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'fees?[ \t]*[:\-]?[ \t]*' + _numberPattern,
          ],
          style: numberStyle,
          preferTripleDigitThousands: true,
        ) ??
        0.0;

    final taxes = _extractLabeledNumber(
          normalized,
          [
            r'(?:taxe[ \t]+sur[ \t]+les[ \t]+transactions[ \t]+financi[èe]res|droit[ \t]+de[ \t]+timbre|imp[ôo]ts?|taxes?|retenue[ \t]+[àa][ \t]+la[ \t]+source|pr[ée]l[èe]vements?[ \t]+sociaux|ttf|steuer|withholding[ \t]+tax)[ \t]*[:\-]?[ \t]*' + _numberPattern,
          ],
          style: numberStyle,
          preferTripleDigitThousands: true,
        ) ??
        0.0;

    double total = _extractLabeledNumber(
          normalized,
          [
            r'montant[ \t]+(?:total[ \t]+)?net[ \t]*(?:[àa][ \t]*(?:votre[ \t]*)?(?:d[ée]bit|cr[ée]dit)|r[ée]gl[ée]|pay[ée])?[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'net[ \t]+[àa][ \t]+(?:payer|cr[ée]diter|d[ée]biter)[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'total[ \t]*(?:net|g[ée]n[ée]ral|amount)?[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'gesamt(?:betrag)?[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'net[ \t]+amount[ \t]*[:\-]?[ \t]*' + _numberPattern,
            r'montant[ \t]+brut[ \t]*[:\-]?[ \t]*' + _numberPattern,
          ],
          style: numberStyle,
          preferTripleDigitThousands: true,
        ) ??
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

  static _NumberStyle _detectNumberStyle(String text) {
    final hasEuDecimal = RegExp(r'\d,\d{2}(?!\d)').hasMatch(text);
    final hasUsDecimal = RegExp(r'\d\.\d{2}(?!\d)').hasMatch(text);
    if (hasEuDecimal && !hasUsDecimal) return _NumberStyle.euCommaDecimal;
    if (hasUsDecimal && !hasEuDecimal) return _NumberStyle.usDotDecimal;
    return _NumberStyle.unknown;
  }

  static double? _extractLabeledNumber(
    String text,
    List<String> patterns, {
    _NumberStyle style = _NumberStyle.unknown,
    bool preferTripleDigitThousands = false,
  }) {
    for (final p in patterns) {
      final m = RegExp(p, caseSensitive: false).firstMatch(text);
      if (m != null && m.group(1) != null) {
        final v = _parseEuropeanNumber(
          m.group(1)!,
          style: style,
          preferTripleDigitThousands: preferTripleDigitThousands,
        );
        if (v != null && v > 0) return v;
      }
    }
    return null;
  }

  static double? _parseEuropeanNumber(
    String raw, {
    _NumberStyle style = _NumberStyle.unknown,
    bool preferTripleDigitThousands = false,
  }) {
    var s = raw.trim().replaceAll(RegExp(r"[ \t'’]+"), '');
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

class _PdfBoundedSink implements Sink<List<int>> {
  final int maxBytes;
  final void Function(List<int>) onChunk;

  _PdfBoundedSink(this.maxBytes, this.onChunk);

  @override
  void add(List<int> data) => onChunk(data);

  @override
  void close() {}
}
