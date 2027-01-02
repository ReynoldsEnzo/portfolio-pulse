import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for Comdirect (comdirect – eine Marke der Commerzbank AG)
/// statements (Wertpapierabrechnung Kauf/Verkauf, Ertragsgutschrift,
/// Dividendengutschrift, Steuerliche Behandlung, multi-currency FX).
class ComdirectProfile implements BrokerPdfProfile {
  const ComdirectProfile();

  @override
  String get id => 'comdirect';

  @override
  String get displayName => 'Comdirect';

  static final RegExp _matchRegex = RegExp(
    r'\bcomdirect\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(
      r'\b(?:gesch[äa]ftstag|ausf[üu]hrungstag|zahlbarkeitstag|valuta|datum)\b',
      caseSensitive: false,
    ),
  ];

  // Comdirect often prints "St. 15,000" or "Nennwert: St. 10" or "Stück: 25"
  static final List<RegExp> _shareRegexes = [
    RegExp(
      r'\b(?:nennwert|st[üu]ck(?:zahl)?|bestand)' +
          BrokerPdfParsingUtils.labelDelimiter +
          r'(?:(?:st\.?|st[üu]ck)[ \t]+)?' +
          BrokerPdfParsingUtils.shareNumberPattern,
      caseSensitive: false,
    ),
    RegExp(
      r'\bst\.[ \t]+' + BrokerPdfParsingUtils.tabularNumberPattern,
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultShareRegexes,
  ];

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:provision|b[öo]rsenplatzabh[äa]ngiges[ \t]+entgelt|orderentgelt|fremde[ \t]+spesen|umschreibeentgelt|variablen?[ \t]+spesen|courtage)\b' +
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
      r'\b(?:kapitalertragsteuer|solidarit[äa]tszuschlag|kirchensteuer|(?:ausl[äa]ndische[ \t]+|ausl\.[ \t]+)?quellensteuer|abgeltungsteuer|finanztransaktionssteuer)\b' +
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
    // Priority 1: explicit net / post-tax totals (excluding pre-tax "vor Steuern").
    RegExp(
      r'\b(?:zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|endbetrag|gesamtbetrag|auszahlungsbetrag|gutschrift|belastung)\b(?:[ \t]+nach[ \t]+steuern)?(?![ \t]+vor[ \t]+steuern\b)' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|st\.?|st[üu]ck|stk\.?)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTotalRegexes,
    // Fallback: "vor Steuern" only when no net/post-tax total line exists (e.g. tax-free buys).
    RegExp(
      r'\b(?:zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|endbetrag|gesamtbetrag|auszahlungsbetrag|gutschrift|belastung)[ \t]+vor[ \t]+steuern\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|st\.?|st[üu]ck|stk\.?)\b)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> _grossRegexes = [
    RegExp(
      r'\b(?:kurswert|bruttobetrag|bruttodividende|ausmachender[ \t]+betrag|bruttoertrag)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|st\.?|st[üu]ck|stk\.?)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultGrossTotalRegexes,
  ];

  @override
  bool matches(String text) {
    final headerFooter = BrokerPdfParsingUtils.extractHeaderFooterText(text);
    return _matchRegex.hasMatch(headerFooter);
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
