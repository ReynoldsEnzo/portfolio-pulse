import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for Swissquote Bank Ltd / Swissquote Bank Europe SA
/// statements in DE, FR, and EN (Swiss apostrophe thousands `1'234.56`,
/// Eidg. Umsatzabgabe / Droit de timbre / Stamp Duty, Verrechnungssteuer /
/// Impôt anticipé / Withholding Tax, and CHF/USD/EUR FX conversions).
class SwissquoteProfile implements BrokerPdfProfile {
  const SwissquoteProfile();

  @override
  String get id => 'swissquote';

  @override
  String get displayName => 'Swissquote';

  // Match Swissquote Bank / domain in header/footer while avoiding false matches
  // when another broker trades "Swissquote Group Holding / Hldg / Grp / N" (CH0010675863).
  static final RegExp _strongMatchRegex = RegExp(
    r'\bswissquote[ \t]+bank\b|\bswissquote\.(?:ch|lu|com)\b|\bswissquote[ \t]+(?:europe|ltd)\b',
    caseSensitive: false,
  );
  static final RegExp _headerSwissquoteRegex = RegExp(
    r'\bswissquote\b(?![ \t]+(?:group|grp|hldg|holding|n\b))',
    caseSensitive: false,
  );
  static final RegExp _swissquoteStockRegex = RegExp(
    r'\bswissquote[ \t]+(?:group|grp|hldg|holding)\b|\bCH0010675863\b',
    caseSensitive: false,
  );
  static final RegExp _otherBrokerHeaderRegex = RegExp(
    r'\b(?:boursobank|boursorama|fortuneo|bourse[ \t]+direct|saxo[ \t]+ban(?:que|k)|trade[ \t]+republic|interactive[ \t]+brokers|degiro|scalable[ \t]+capital|comdirect|ing-diba)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(
      r"\b(?:abschlussdatum|handelsdatum|date[ \t]+d['’]ex[ée]cution|trade[ \t]+date|valuta|date[ \t]+de[ \t]+valeur|value[ \t]+date|zahlungsdatum|datum|date)\b",
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:kommission|commission|b[öo]rsengeb[üu]hr(?:en)?|frais[ \t]+de[ \t]+bourse|exchange[ \t]+fees?|real-?time[ \t]+(?:fee|geb[üu]hr)|transaktionsgeb[üu]hr|brokerage[ \t]+fees?|frais[ \t]+de[ \t]+courtage)\b' +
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
      r'\b(?:eidg\.[ \t]+umsatzabgabe|umsatzabgabe|stempelsteuer|droit[ \t]+de[ \t]+timbre(?:[ \t]+f[ée]d[ée]ral)?|stamp[ \t]+duty|verrechnungssteuer|imp[ôo]t[ \t]+anticip[ée]|quellensteuer|retenue[ \t]+[àa][ \t]+la[ \t]+source|withholding[ \t]+tax)\b' +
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
      r'\b(?:zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|nettobetrag|montant[ \t]+net|net[ \t]+amount|total[ \t]+(?:chf|eur|usd|gbp)|total[ \t]+net|belastung|gutschrift)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|st[üu]ck|stk\.?|shares?|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTotalRegexes,
  ];

  static final List<RegExp> _grossRegexes = [
    RegExp(
      r'(?:^|\b)(?:betrag|montant[ \t]+brut|bruttobetrag|gross[ \t]+amount|kurswert|dividende[ \t]+brut|bruttodividende|(?<!net[ \t])(?<!total[ \t])amount)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|st[üu]ck|stk\.?|shares?|titres)\b)',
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
    if (_swissquoteStockRegex.hasMatch(text)) return false;
    return _headerSwissquoteRegex.hasMatch(topHeader);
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
        defaultNumberStyleBias: BrokerNumberStyle.swissApostrophe,
        fallbackCurrency: 'CHF',
        priorityDateLabelRegexes: _priorityDateLabels,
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
