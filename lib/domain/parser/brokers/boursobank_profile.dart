import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for BoursoBank / Boursorama Banque statements
/// (Avis d'opéré PEA/CTO, Avis d'opération sur titres / Dividendes,
/// narrow NBSP `\u202F` amounts, TTF, prélèvements sociaux & FX conversions).
class BoursoBankProfile implements BrokerPdfProfile {
  const BoursoBankProfile();

  @override
  String get id => 'boursobank';

  @override
  String get displayName => 'BoursoBank';

  static final RegExp _matchRegex = RegExp(
    r'\bboursobank\b|\bboursorama\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(
      r"\b(?:date[ \t]+d['’]ex[ée]cution|date[ \t]+de[ \t]+n[ée]gociation|date[ \t]+d['’]op[ée]ration|date[ \t]+de[ \t]+paiement|date[ \t]+de[ \t]+d[ée]tachement|date[ \t]+de[ \t]+valeur|date)\b",
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> _totalRegexes = [
    RegExp(
      r'\bmontant[ \t]+(?:total[ \t]+)?net(?:[ \t]+(?:[àa][ \t]+(?:votre[ \t]+)?(?:d[ée]bit|cr[ée]dit)|r[ée]gl[ée]|pay[ée]))?' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bnet[ \t]+[àa][ \t]+(?:payer|cr[ée]diter|d[ée]biter|votre[ \t]+(?:d[ée]bit|cr[ée]dit))' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTotalRegexes,
  ];

  static final List<RegExp> _grossRegexes = [
    RegExp(
      r'\b(?:contre-?valeur(?:[ \t]+(?:eur|en[ \t]+euros?))?|montant[ \t]+brut(?:[ \t]+en[ \t]+devise)?|dividende[ \t]+brut)\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultGrossTotalRegexes,
  ];

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:frais[ \t]+de[ \t]+courtage|commission[ \t]+de[ \t]+courtage|commission[ \t]+de[ \t]+change|frais[ \t]+de[ \t]+change|droits?[ \t]+d.entr[ée]e)\b' +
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
      r'\b(?:taxe[ \t]+sur[ \t]+les[ \t]+transactions[ \t]+financi[èe]res|ttf|pr[ée]l[èe]vement[ \t]+forfaitaire(?:\s+non\s+lib[ée]ratoire)?|imp[ôo]t[ \t]+sur[ \t]+le[ \t]+revenu|pr[ée]l[èe]vements?[ \t]+sociaux|retenue[ \t]+[àa][ \t]+la[ \t]+source)\b' +
          BrokerPdfParsingUtils.optionalRateQualifier +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultTaxRegexes,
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
