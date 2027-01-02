import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for ING-DiBa AG / ING Deutschland (ING DE) statements
/// (Direkt-Depot Wertpapierabrechnung Kauf/Verkauf/Sparplan, Dividendengutschrift,
/// Ertragsgutschrift, FX conversion via `Umgerechnet zum Devisenkurs`).
class IngDeProfile implements BrokerPdfProfile {
  const IngDeProfile();

  @override
  String get id => 'ing_de';

  @override
  String get displayName => 'ING (DE)';

  // Strictly match German ING brokerage identifiers in header/footer — NEVER
  // false-match words ending in "ing", "ING Bank" certificate issuers on DKB,
  // or another broker's statement trading "ING Groep N.V." stock (NL0011821202).
  static final RegExp _strongBrandRegex = RegExp(
    r'\bing-diba\b|\bing[ \t]+diba\b|\bwww\.ing\.de\b|\bing\.de\b|\bing[ \t]+deutschland\b|\btheodor-heuss-allee[ \t]+2\b',
    caseSensitive: false,
  );
  static final RegExp _ingStandaloneHeaderLineRegex = RegExp(
    r'(?:^|\n)[ \t]*ing(?:[ \t]+(?:ag|direkt-depot))?[ \t]*(?:\n|$)',
    caseSensitive: false,
  );
  static final RegExp _germanBrokerContextRegex = RegExp(
    r'\b(?:wertpapierabrechnung|dividendengutschrift|ertragsgutschrift|direkt-depot|endbetrag[ \t]+zu[ \t]+ihren[ \t]+(?:lasten|gunsten))\b',
    caseSensitive: false,
  );
  static final RegExp _ingStockRegex = RegExp(
    r'\bing[ \t]+groep\b|\bNL0011821202\b',
    caseSensitive: false,
  );
  static final RegExp _otherBrokerHeaderRegex = RegExp(
    r'\b(?:dkb|consorsbank|sparkasse|volksbank|comdirect|flatex|degiro|trade[ \t]+republic|scalable[ \t]+capital|swissquote|boursobank|interactive[ \t]+brokers)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(
      r'\b(?:ausf[üu]hrungstag(?:\/-?zeit)?|schlusstag|zahltag|valuta|datum)\b',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> _shareRegexes = [
    RegExp(
      r'\b(?:nominale|st[üu]ck(?:zahl)?)' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.shareNumberPattern +
          r'(?:[ \t]*(?:st[üu]ck|stk\.?))?',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultShareRegexes,
  ];

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:provision|handelsplatzgeb[üu]hr|handelsplatzentgelt|ordergeb[üu]hr(?:en)?|fremde[ \t]+spesen|courtage)\b' +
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
      r'\b(?:kapitalertragsteuer|solidarit[äa]tszuschlag|kirchensteuer|(?:ausl[äa]ndische[ \t]+|ausl\.[ \t]+)?quellensteuer|finanztransaktionssteuer)\b' +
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
      r'\b(?:endbetrag[ \t]+zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|gesamtbetrag[ \t]+zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|endbetrag|gesamtbetrag|zu[ \t]+ihren[ \t]+(?:lasten|gunsten))\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|st[üu]ck|stk\.?)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTotalRegexes,
  ];

  static final List<RegExp> _grossRegexes = [
    RegExp(
      r'\b(?:kurswert|gegenwert|brutto(?:betrag|dividende|ertrag)?)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|st[üu]ck|stk\.?)\b)',
      caseSensitive: false,
    ),
    // Matches "Umgerechnet zum Devisenkurs (EUR/USD: 1,0850) 46,08 EUR" while
    // NEVER matching the FX rate itself ("Umgerechnet zum Devisenkurs: 1,0850 EUR/USD")
    // because currencyTokenCore excludes both legs of ISO/ISO FX pairs like EUR/USD,
    // and keeping the trailing currency in a positive lookahead lets currencyNearMatch
    // read the exact trailing settlement currency directly.
    RegExp(
      r'\bumgerechnet[ \t]+zum[ \t]+devisenkurs[ \t]*\([^)\n]{1,35}\)' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?=[ \t]*' +
          BrokerPdfParsingUtils.currencyTokenCore +
          r')',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultGrossTotalRegexes,
  ];

  @override
  bool matches(String text) {
    final headerFooter = BrokerPdfParsingUtils.extractHeaderFooterText(text);
    if (_strongBrandRegex.hasMatch(headerFooter)) return true;

    final topHeader = BrokerPdfParsingUtils.extractHeaderText(text, count: 5);
    if (_otherBrokerHeaderRegex.hasMatch(topHeader)) return false;
    if (_ingStockRegex.hasMatch(text)) return false;
    return _ingStandaloneHeaderLineRegex.hasMatch(topHeader) &&
        _germanBrokerContextRegex.hasMatch(text);
  }

  @override
  List<ParsedBrokerTransaction> parse(String text) {
    final normalized = BrokerPdfParsingUtils.normalizeSpaces(text);
    final blocks = BrokerPdfParsingUtils.splitMultiOrderBlocks(normalized);
    final headerDate = blocks.length > 1
        ? BrokerPdfParsingUtils.extractHeaderDate(
            normalized,
            priorityLabelRegexes: _priorityDateLabels,
          )
        : null;

    final results = <ParsedBrokerTransaction>[];
    for (final block in blocks) {
      final parsed = BrokerPdfParsingUtils.parseSingleChunk(
        block,
        brokerName: displayName,
        brokerProfileId: id,
        fallbackDate: headerDate,
        defaultNumberStyleBias: BrokerNumberStyle.euCommaDecimal,
        fallbackCurrency: 'EUR',
        priorityDateLabelRegexes: _priorityDateLabels,
        shareRegexes: _shareRegexes,
        feeRegexes: _feeRegexes,
        taxRegexes: _taxRegexes,
        totalRegexes: _totalRegexes,
        grossRegexes: _grossRegexes,
      );
      if (parsed.totalAmount > 0 || parsed.shares > 0 || blocks.length == 1) {
        results.add(parsed);
      }
    }
    return results;
  }
}
