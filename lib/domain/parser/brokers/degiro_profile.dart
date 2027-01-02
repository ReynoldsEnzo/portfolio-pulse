import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for DEGIRO / flatexDEGIRO Bank statements
/// (Transactions / Transaktionsübersicht / Aperçu des transactions & Dividend notices).
class DegiroProfile implements BrokerPdfProfile {
  const DegiroProfile();

  @override
  String get id => 'degiro';

  @override
  String get displayName => 'DEGIRO';

  // Strong broker entity matches
  static final RegExp _strongMatchRegex = RegExp(
    r'\bflatexdegiro[ \t]+bank\b|\bdegiro[ \t]+b\.?v\.?\b|\bdegiro\.[a-z]{2,4}\b',
    caseSensitive: false,
  );

  // Header-only DEGIRO brand match excluding trades of "flatexDEGIRO AG" / "flatex DEGIRO Inh.-Aktien"
  static final RegExp _headerDegiroRegex = RegExp(
    r'\bdegiro\b(?![ \t]+(?:ag|se|inh\.?|aktie|holding)\b)',
    caseSensitive: false,
  );
  static final RegExp _degiroStockRegex = RegExp(
    r'\bflatex[ \t]*degiro[ \t]+(?:ag|se|inh\.?|aktie)\b|\bDE000FTG1111\b',
    caseSensitive: false,
  );
  static final RegExp _otherBrokerHeaderRegex = RegExp(
    r'\b(?:boursobank|boursorama|fortuneo|bourse[ \t]+direct|saxo[ \t]+ban(?:que|k)|trade[ \t]+republic|interactive[ \t]+brokers|scalable[ \t]+capital|comdirect|ing-diba|swissquote)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(r'\b(?:datum|date|execution[ \t]+date|valutadatum)\b', caseSensitive: false),
  ];

  // Bounded linear-time row start regex
  static final RegExp _degiroRowStartRegex = RegExp(
    r'^(\d{2}-\d{2}-\d{4})(?:[ \t]+\d{2}:\d{2})?[ \t]+([^\n]{1,120}?)[ \t]+([A-Z]{2}[A-Z0-9]{9}[0-9])[ \t]+([^\n]+)$',
  );

  static final RegExp _signedQtyFieldRegex = RegExp(
    r'\b(?:anzahl|quantit[ée]|quantity|aantal)[ \t]*[:\-][ \t]*([-−])' +
        BrokerPdfParsingUtils.shareNumberPattern,
    caseSensitive: false,
  );

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:autofx[ \t]+(?:geb[üu]hr(?:en)?|fee|kosten|frais)|transaktionsgeb[üu]hr(?:en)?|transaction[ \t]+(?:and\/or[ \t]+third[ \t]+party[ \t]+)?fees?|frais[ \t]+de[ \t]+transaction|frais[ \t]+de[ \t]+courtage|transactiekosten)\b' +
          BrokerPdfParsingUtils.optionalRateQualifier +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultFeeRegexes,
  ];

  static final List<RegExp> _taxRegexes = [
    RegExp(
      r'\b(?:dividend[ \t]+tax|imp[ôo]t[ \t]+sur[ \t]+les[ \t]+dividendes|quellensteuer|dividendbelasting|finanztransaktionssteuer|ttf|withholding[ \t]+tax)\b' +
          BrokerPdfParsingUtils.optionalRateQualifier +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTaxRegexes,
  ];

  static final List<RegExp> _totalRegexes = [
    RegExp(
      r'\b(?:gesamt|total(?:[ \t]+(?:eur|usd|chf|gbp))?|totaal|montant[ \t]+total|net[ \t]+amount)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|shares?|qty|st[üu]ck|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTotalRegexes,
  ];

  static final List<RegExp> _grossRegexes = [
    RegExp(
      r'\b(?:local[ \t]+value|valeur[ \t]+locale|kurswert|lokale[ \t]+waarde|value[ \t]+(?:eur|chf|gbp)|wert[ \t]+(?:eur|chf|gbp)|montant[ \t]+(?:eur|chf|gbp)|gross[ \t]+dividend|dividende[ \t]+brut|bruttodividende)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|shares?|qty|st[üu]ck|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultGrossTotalRegexes,
  ];

  // Tabular tokens strictly use tabularNumberPattern (no space-thousands).
  // Keep optional whitespace strictly inside the optional sign group and prevent
  // mid-number restarts so hostile digit/whitespace runs stay strictly O(N).
  static final RegExp _currencyAmountTokenRegex = RegExp(
    r"(?<![0-9.,'’])(?:([-−+])[ \t]*)?" +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'[ \t]*(' +
        BrokerPdfParsingUtils.currencyTokenCore +
        r')',
  );

  static final RegExp _leadingQtyRegex = RegExp(
    r'^(?:[A-Z]{2,5}[ \t]+)?([-−+])?' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'(?=[ \t])',
  );

  @override
  bool matches(String text) {
    final headerFooter = BrokerPdfParsingUtils.extractHeaderFooterText(text);
    if (_strongMatchRegex.hasMatch(headerFooter)) return true;

    final topHeader = BrokerPdfParsingUtils.extractHeaderText(text, count: 4);
    if (_otherBrokerHeaderRegex.hasMatch(topHeader)) return false;
    if (_degiroStockRegex.hasMatch(text)) return false;
    return _headerDegiroRegex.hasMatch(topHeader);
  }

  @override
  List<ParsedBrokerTransaction> parse(String text) {
    final normalized = BrokerPdfParsingUtils.normalizeSpaces(text);

    // 1. Try tabular DEGIRO Transactions Overview rows first
    final tabular = _tryParseTabularRows(normalized);
    if (tabular.isNotEmpty) {
      return tabular;
    }

    // 2. Otherwise split multi-order statements by valid ISIN blocks
    final blocks = BrokerPdfParsingUtils.splitMultiOrderBlocks(normalized);
    final headerDate = blocks.length > 1
        ? BrokerPdfParsingUtils.extractHeaderDate(
            normalized,
            priorityLabelRegexes: _priorityDateLabels,
          )
        : null;

    final results = <ParsedBrokerTransaction>[];
    for (final block in blocks) {
      final parsed = _parseLabeledBlock(block, fallbackDate: headerDate);
      if (parsed.totalAmount > 0 || parsed.shares > 0 || blocks.length == 1) {
        results.add(parsed);
      }
    }
    return results;
  }

  List<ParsedBrokerTransaction> _tryParseTabularRows(String normalized) {
    final style = BrokerPdfParsingUtils.detectNumberStyle(
      normalized,
      defaultBias: BrokerNumberStyle.euCommaDecimal,
    );
    final results = <ParsedBrokerTransaction>[];

    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || BrokerPdfParsingUtils.isBoilerplateLine(line)) continue;
      final m = _degiroRowStartRegex.firstMatch(line);
      if (m == null) continue;

      final isin = m.group(3)!;
      if (!BrokerPdfParsingUtils.isValidIsin(isin)) continue;

      final date = BrokerPdfParsingUtils.extractDate(m.group(1)!);
      final productName = m.group(2)!.trim();
      final tail = m.group(4)!.trim();

      final qtyMatch = _leadingQtyRegex.firstMatch(tail);
      if (qtyMatch == null) continue;
      final qtySign = qtyMatch.group(1);
      final shares = BrokerPdfParsingUtils.parseLocalizedNumber(qtyMatch.group(2)!, style: style);
      if (shares == null || shares <= 0) continue;

      final afterQty = tail.substring(qtyMatch.end).trim();
      final amtMatches = _currencyAmountTokenRegex.allMatches(afterQty).toList();
      if (amtMatches.length < 3) continue;

      final parsedAmts = <(double val, String curr, int start, int end)>[];
      for (final am in amtMatches) {
        final v = BrokerPdfParsingUtils.parseLocalizedNumber(am.group(2)!, style: style);
        final c = BrokerPdfParsingUtils.normalizeCurrencyToken(am.group(3)!);
        if (v != null) {
          parsedAmts.add((v, c, am.start, am.end));
        }
      }
      if (parsedAmts.length < 3) continue;

      final isSell = qtySign == '-' || qtySign == '−';
      final mode = isSell ? ParsedBrokerMode.sell : ParsedBrokerMode.buy;

      final settlementCurrency = parsedAmts.last.$2;
      final total = parsedAmts.last.$1;
      final priceRaw = parsedAmts.first.$1;
      final priceCurr = parsedAmts.first.$2;
      final localGross = parsedAmts[1].$1;
      final localCurr = parsedAmts[1].$2;

      double fees = 0.0;
      double? settlementGross;
      double? forexGross;
      String? forexCurrency;
      double? fxRate;
      double unitPrice = priceRaw;

      if (localCurr != settlementCurrency) {
        forexCurrency = localCurr;
        forexGross = localGross;
        if (parsedAmts.length >= 4) {
          final between = afterQty.substring(parsedAmts[1].$4, parsedAmts[2].$3).trim();
          final rateCandidate = BrokerPdfParsingUtils.parseLocalizedNumber(
            between,
            style: BrokerNumberStyle.unknown,
            preferTripleDigitThousands: false,
          );
          if (rateCandidate != null && rateCandidate > 0) {
            fxRate = rateCandidate;
          }
          settlementGross = parsedAmts[2].$1;
          if (parsedAmts.length >= 5) {
            for (int k = 3; k < parsedAmts.length - 1; k++) {
              fees += parsedAmts[k].$1;
            }
          }
          if (shares > 0 && settlementGross > 0) {
            unitPrice = settlementGross / shares;
          }
          fxRate ??= (settlementGross > 0 ? forexGross / settlementGross : null);
        }
      } else {
        settlementGross = localGross;
        if (parsedAmts.length >= 4) {
          for (int k = 2; k < parsedAmts.length - 1; k++) {
            fees += parsedAmts[k].$1;
          }
        }
        if (priceCurr != settlementCurrency && shares > 0) {
          unitPrice = settlementGross / shares;
        }
      }

      results.add(
        ParsedBrokerTransaction(
          brokerName: displayName,
          brokerProfileId: id,
          mode: mode,
          date: date ?? DateTime.now(),
          dateDetected: date != null,
          isin: isin,
          securityNameHint: productName.isNotEmpty ? productName : null,
          shares: shares,
          unitPrice: unitPrice,
          totalAmount: total,
          fees: fees,
          taxes: 0.0,
          currencyCode: settlementCurrency,
          grossAmount: settlementGross,
          fxRate: fxRate,
          forexCurrencyCode: forexCurrency,
          forexGrossAmount: forexGross,
          rawExcerpt: line,
        ),
      );
    }

    return results;
  }

  ParsedBrokerTransaction _parseLabeledBlock(String block, {DateTime? fallbackDate}) {
    ParsedBrokerMode? modeOverride;
    final detectedMode = BrokerPdfParsingUtils.detectMode(block);
    if (detectedMode == ParsedBrokerMode.buy && _signedQtyFieldRegex.hasMatch(block)) {
      final hasExplicitBuy = RegExp(r'\b(?:buy|achat|kauf|koop)\b', caseSensitive: false).hasMatch(block);
      if (!hasExplicitBuy) {
        modeOverride = ParsedBrokerMode.sell;
      }
    }

    return BrokerPdfParsingUtils.parseSingleChunk(
      block,
      brokerName: displayName,
      brokerProfileId: id,
      fallbackDate: fallbackDate,
      defaultNumberStyleBias: BrokerNumberStyle.euCommaDecimal,
      fallbackCurrency: 'EUR',
      priorityDateLabelRegexes: _priorityDateLabels,
      feeRegexes: _feeRegexes,
      taxRegexes: _taxRegexes,
      totalRegexes: _totalRegexes,
      grossRegexes: _grossRegexes,
      modeOverride: modeOverride,
    );
  }
}
