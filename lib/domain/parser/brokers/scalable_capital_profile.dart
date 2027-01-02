import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for Scalable Capital / Baader Bank statements
/// (Wertpapierabrechnung Kauf/Verkauf/Sparplan, Ausschüttung / Dividende /
/// Fonds-Ausschüttung, both Baader Bank and Scalable Broker native formats).
class ScalableCapitalProfile implements BrokerPdfProfile {
  const ScalableCapitalProfile();

  @override
  String get id => 'scalable_capital';

  @override
  String get displayName => 'Scalable Capital';

  static final RegExp _scalableMatchRegex = RegExp(
    r'\bscalable[ \t]+capital\b|\bscalable\.capital\b',
    caseSensitive: false,
  );
  static final RegExp _baaderHeaderRegex = RegExp(
    r'\bbaader[ \t]+bank\b',
    caseSensitive: false,
  );
  static final RegExp _baaderStockRegex = RegExp(
    r'\bDE0005088108\b',
    caseSensitive: false,
  );
  static final RegExp _otherGermanBrokerHeaderRegex = RegExp(
    r'\b(?:comdirect|ing-diba|ing\.de|trade[ \t]+republic|dkb|consorsbank|flatex|degiro|swissquote|boursobank|interactive[ \t]+brokers)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(
      r'\b(?:handelsdatum|ausf[üu]hrung(?:stag|sdatum)?|schlusstag|zahlbarkeitstag|zahltag|valuta|datum|date)\b',
      caseSensitive: false,
    ),
  ];

  // Baader Bank / Scalable Capital share lines (linear-time tabularNumberPattern for suffix):
  static final List<RegExp> _shareRegexes = [
    RegExp(
      r'\b(?:nominale|st[üu]ck(?:zahl)?|anzahl)' +
          BrokerPdfParsingUtils.labelDelimiter +
          r'(?:(?:stk\.?|st[üu]ck)[ \t]+)?' +
          BrokerPdfParsingUtils.shareNumberPattern,
      caseSensitive: false,
    ),
    RegExp(
      r'\bstk\.?[ \t]+' + BrokerPdfParsingUtils.tabularNumberPattern,
      caseSensitive: false,
    ),
    RegExp(
      r'(?:^|[ \t])' + BrokerPdfParsingUtils.tabularNumberPattern + r'[ \t]*(?:stk\.?|st[üu]ck)\b',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultShareRegexes,
  ];

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:ordergeb[üu]hr(?:en)?|provision|fremde[ \t]+spesen|handelsplatzgeb[üu]hr|transaktionsentgelt|frais[ \t]+d.ordre)\b' +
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
      r'\b(?:kapitalertragsteuer|solidarit[äa]tszuschlag|kirchensteuer|(?:ausl[äa]ndische[ \t]+|ausl\.[ \t]+)?quellensteuer|vorabpauschale|finanztransaktionssteuer|withholding[ \t]+tax)\b' +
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
      r'\b(?:zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|gesamtbetrag|endbetrag|auszahlungsbetrag|nettobetrag|belastung|gutschrift)\b(?:[ \t]+konto[^\n:]{0,30})?' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|stk\.?|st[üu]ck|shares?|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTotalRegexes,
  ];

  static final List<RegExp> _grossRegexes = [
    RegExp(
      r'\b(?:kurswert|bruttobetrag|bruttodividende|bruttoaussch[üu]ttung|brutto|aussch[üu]ttungsbetrag|betrag[ \t]+in[ \t]+(?:usd|eur|chf|gbp))\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|stk\.?|st[üu]ck|shares?|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultGrossTotalRegexes,
  ];

  @override
  bool matches(String text) {
    final headerFooter = BrokerPdfParsingUtils.extractHeaderFooterText(text);
    if (_scalableMatchRegex.hasMatch(headerFooter)) return true;

    // Only match Baader Bank when it is the issuer in the top header (NOT OTC
    // Handelsplatz/Kontrahent on a Comdirect/ING statement and NOT Baader Bank AG stock).
    final topHeader = BrokerPdfParsingUtils.extractHeaderText(text, count: 5);
    if (_otherGermanBrokerHeaderRegex.hasMatch(topHeader)) return false;
    if (_baaderStockRegex.hasMatch(text)) return false;
    return _baaderHeaderRegex.hasMatch(topHeader);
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
