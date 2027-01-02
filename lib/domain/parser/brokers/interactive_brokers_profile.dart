import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for Interactive Brokers (IBKR) Activity Statements,
/// Trade Confirmations, and Dividend / Withholding Tax notices.
class InteractiveBrokersProfile implements BrokerPdfProfile {
  const InteractiveBrokersProfile();

  @override
  String get id => 'interactive_brokers';

  @override
  String get displayName => 'Interactive Brokers';

  static final RegExp _strongMatchRegex = RegExp(
    r'\binteractive[ \t]+brokers[ \t]+(?:llc|ireland|u\.?k\.?|uk|central[ \t]+europe|australia|canada|securities|bank|japan|hong[ \t]+kong|singapore|india)\b|\binteractivebrokers\.[a-z]{2,4}\b',
    caseSensitive: false,
  );

  // Header-only match excluding the publicly traded stock "Interactive Brokers Group, Inc." (US45841N1072)
  static final RegExp _headerBrandRegex = RegExp(
    r'\binteractive[ \t]+brokers\b(?![ \t]+group\b)|\bibkr\b',
    caseSensitive: false,
  );
  static final RegExp _ibkrStockRegex = RegExp(
    r'\binteractive[ \t]+brokers[ \t]+group\b|\bUS45841N1072\b',
    caseSensitive: false,
  );
  static final RegExp _otherBrokerHeaderRegex = RegExp(
    r'\b(?:boursobank|boursorama|fortuneo|bourse[ \t]+direct|saxo[ \t]+ban(?:que|k)|trade[ \t]+republic|degiro|scalable[ \t]+capital|comdirect|ing-diba|swissquote)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(r'\b(?:trade[ \t]+date|date\/time|settle[ \t]+date|pay[ \t]+date|date)\b', caseSensitive: false),
  ];

  // IBKR tabular trade row (strictly uses tabularNumberPattern without space-thousands
  // so adjacent Qty and integer Price columns like `-10 210` NEVER glue into 10,210,
  // and supports both ASCII `-` and Unicode minus `−`):
  static final RegExp _tabularTradeRowRegex = RegExp(
    r'^(?:(BUY|SELL)[ \t]+)?([A-Z0-9.\-]{1,12})[ \t]+([A-Z]{2}[A-Z0-9]{9}[0-9])[ \t]+(\d{4}-\d{2}-\d{2})(?:[ ,T]+\d{2}:\d{2}(?::\d{2})?)?[ \t]+([-−+]?' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r')[ \t]+' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'(?:[ \t]+(' +
        BrokerPdfParsingUtils.currencyTokenCore +
        r'))?[ \t]+([-−+]?' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r')[ \t]+([-−+]?' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r')(?:[ \t]+([-−+]?' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'))?(?:[ \t]+(' +
        BrokerPdfParsingUtils.currencyTokenCore +
        r'))?',
    caseSensitive: false,
  );

  // IBKR signed quantity field: "Quantity: -25"
  static final RegExp _signedQtyFieldRegex = RegExp(
    r'\b(?:quantity|qty|shares?)[ \t]*[:\-][ \t]*([-−])' +
        BrokerPdfParsingUtils.shareNumberPattern,
    caseSensitive: false,
  );

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:comm\/fee|ib[ \t]+commission|commission(?:s)?|transaction[ \t]+fees?|regulatory[ \t]+fees?|exchange[ \t]+fees?)\b' +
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
      r'\b(?:withholding[ \t]+tax|us[ \t]+withholding[ \t]+tax|foreign[ \t]+tax|stamp[ \t]+duty|transaction[ \t]+tax)\b' +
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
      r'\b(?:net[ \t]+cash|net[ \t]+amount|net[ \t]+proceeds|total[ \t]+net|net[ \t]+dividend)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|shares?|qty|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTotalRegexes,
  ];

  static final List<RegExp> _grossRegexes = [
    RegExp(
      r'\b(?:(?<!net[ \t])proceeds|gross[ \t]+amount|gross[ \t]+dividend|trade[ \t]+money|basis)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|shares?|qty|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultGrossTotalRegexes,
  ];

  @override
  bool matches(String text) {
    final headerFooter = BrokerPdfParsingUtils.extractHeaderFooterText(text);
    if (_strongMatchRegex.hasMatch(headerFooter)) return true;

    final topHeader = BrokerPdfParsingUtils.extractHeaderText(text, count: 4);
    if (_otherBrokerHeaderRegex.hasMatch(topHeader)) return false;
    if (_ibkrStockRegex.hasMatch(text)) return false;
    return _headerBrandRegex.hasMatch(topHeader);
  }

  @override
  List<ParsedBrokerTransaction> parse(String text) {
    final normalized = BrokerPdfParsingUtils.normalizeSpaces(text);

    // 1. Check for tabular multi-row IBKR Activity Statement trades first
    final tabularResults = _tryParseTabularRows(normalized);
    if (tabularResults.isNotEmpty) {
      return tabularResults;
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
      defaultBias: BrokerNumberStyle.usDotDecimal,
    );
    final docCurrency = BrokerPdfParsingUtils.extractCurrency(
      normalized,
      fallbackCurrency: 'USD',
    );
    final results = <ParsedBrokerTransaction>[];

    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || BrokerPdfParsingUtils.isBoilerplateLine(line)) continue;
      final m = _tabularTradeRowRegex.firstMatch(line);
      if (m == null) continue;

      final isin = m.group(3)!;
      if (!BrokerPdfParsingUtils.isValidIsin(isin)) continue;

      final sideTok = m.group(1)?.toUpperCase();
      final symbol = m.group(2)!;
      final date = BrokerPdfParsingUtils.extractDate(m.group(4)!);
      final rawQtyWithSign = m.group(5)!;
      final rawQtyUnsigned = m.group(6)!;
      final rawPrice = m.group(7)!;
      final midCurr = m.group(8);
      final rawColA = m.group(10)!; // Proceeds (unsigned)
      final rawColB = m.group(12)!; // Comm/Fee (unsigned)
      final rawColC = m.group(14); // Optional Net Cash (unsigned)
      final endCurr = m.group(15);

      final shares = BrokerPdfParsingUtils.parseLocalizedNumber(rawQtyUnsigned, style: style);
      final price = BrokerPdfParsingUtils.parseLocalizedNumber(rawPrice, style: style);
      final colA = BrokerPdfParsingUtils.parseLocalizedNumber(rawColA, style: style);
      final colB = BrokerPdfParsingUtils.parseLocalizedNumber(rawColB, style: style);
      final colC = rawColC != null
          ? BrokerPdfParsingUtils.parseLocalizedNumber(rawColC, style: style)
          : null;

      if (shares == null || shares <= 0 || price == null || price <= 0) continue;

      final isNegQty = rawQtyWithSign.startsWith('-') || rawQtyWithSign.startsWith('−');
      final mode = sideTok == 'SELL'
          ? ParsedBrokerMode.sell
          : (sideTok == 'BUY'
              ? ParsedBrokerMode.buy
              : (isNegQty ? ParsedBrokerMode.sell : ParsedBrokerMode.buy));

      final currency = BrokerPdfParsingUtils.normalizeCurrencyToken(
        endCurr ?? midCurr ?? docCurrency,
      );

      double gross;
      double fees;
      double total;
      if (colC != null) {
        gross = colA ?? (shares * price);
        fees = colB ?? 0.0;
        total = colC;
      } else {
        final expectedGross = shares * price;
        if (colA != null && (colA - expectedGross).abs() <= expectedGross * 0.05) {
          gross = colA;
          fees = colB ?? 0.0;
          total = mode == ParsedBrokerMode.buy
              ? gross + fees
              : (gross - fees).clamp(0.0, double.infinity);
        } else {
          fees = colA ?? 0.0;
          total = colB ??
              (mode == ParsedBrokerMode.buy ? expectedGross + fees : expectedGross - fees);
          gross = expectedGross;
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
          securityNameHint: symbol,
          shares: shares,
          unitPrice: price,
          totalAmount: total,
          fees: fees,
          taxes: 0.0,
          currencyCode: currency,
          grossAmount: gross,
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
      final hasExplicitBuy = RegExp(r'\b(?:buy|achat|kauf)\b', caseSensitive: false).hasMatch(block);
      if (!hasExplicitBuy) {
        modeOverride = ParsedBrokerMode.sell;
      }
    }

    return BrokerPdfParsingUtils.parseSingleChunk(
      block,
      brokerName: displayName,
      brokerProfileId: id,
      fallbackDate: fallbackDate,
      defaultNumberStyleBias: BrokerNumberStyle.usDotDecimal,
      fallbackCurrency: 'USD',
      preferMonthDayYear: true,
      priorityDateLabelRegexes: _priorityDateLabels,
      feeRegexes: _feeRegexes,
      taxRegexes: _taxRegexes,
      totalRegexes: _totalRegexes,
      grossRegexes: _grossRegexes,
      modeOverride: modeOverride,
    );
  }
}
