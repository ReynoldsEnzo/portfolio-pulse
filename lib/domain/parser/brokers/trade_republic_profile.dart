import '../broker_pdf_importer.dart';
import 'broker_pdf_parsing_utils.dart';

/// Dedicated extractor for Trade Republic Bank GmbH statements
/// (Wertpapierabrechnung, Sparplanausführung, Dividende / Ausschüttung,
/// Order Execution, French Avis d'opéré).
class TradeRepublicProfile implements BrokerPdfProfile {
  const TradeRepublicProfile();

  @override
  String get id => 'trade_republic';

  @override
  String get displayName => 'Trade Republic';

  static final RegExp _matchRegex = RegExp(
    r'\btrade[ \t]+republic\b|\btraderepublic\.[a-z]{2,4}\b',
    caseSensitive: false,
  );

  static final List<RegExp> _priorityDateLabels = [
    RegExp(
      r'\b(?:ausf[üu]hrung(?:stag|sdatum)?|ausgef[üu]hrt[ \t]+am|ex-?tag|zahltag|valuta|datum|date[ \t]+d.ex[ée]cution|date)\b',
      caseSensitive: false,
    ),
  ];

  // Trade Republic tabular position line (uses no-space-thousands tabularNumberPattern
  // to guarantee strictly linear-time matching and prevent column gluing):
  // e.g. "2,5000 Stk.  180,00 EUR  450,00 EUR"
  static final RegExp _positionRowRegex = RegExp(
    r'(?:^|[ \t])' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'[ \t]*(?:stk\.?|st[üu]ck|anteile|shares?)[ \t]+' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'[ \t]*(' +
        BrokerPdfParsingUtils.currencyTokenCore +
        r')[ \t]+' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'[ \t]*(' +
        BrokerPdfParsingUtils.currencyTokenCore +
        r')',
    caseSensitive: false,
  );

  // Suffix-style share count: "12,3456 Stk." or "25 Stück" (linear-time tabularNumberPattern)
  static final RegExp _suffixSharesRegex = RegExp(
    r'(?:^|[ \t])' +
        BrokerPdfParsingUtils.tabularNumberPattern +
        r'[ \t]*(?:stk\.?|st[üu]ck|anteile)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _shareRegexes = [
    ...BrokerPdfParsingUtils.defaultShareRegexes,
    _suffixSharesRegex,
  ];

  static final List<RegExp> _totalRegexes = [
    RegExp(
      r'\b(?:gesamtbetrag|endbetrag|gesamt|auszahlungsbetrag|nettobetrag|betrag[ \t]+zu[ \t]+ihren[ \t]+(?:lasten|gunsten))\b' +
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
      r'\b(?:brutto(?:betrag|dividende|ertrag)?|kurswert|betrag(?![ \t]+zu[ \t]+ihren))\b' +
          BrokerPdfParsingUtils.labelDelimiter +
          BrokerPdfParsingUtils.optionalSignAndCurrency +
          BrokerPdfParsingUtils.moneyNumberPattern +
          r'(?![ \t]*(?:%|stk\.?|st[üu]ck|shares?|titres)\b)',
      caseSensitive: false,
    ),
    ...BrokerPdfParsingUtils.defaultGrossTotalRegexes,
  ];

  static final List<RegExp> _feeRegexes = [
    RegExp(
      r'\b(?:fremdkostenzuschlag|ordergeb[üu]hr(?:en)?|ausf[üu]hrungsentgelt|external[ \t]+settlement[ \t]+fee|frais[ \t]+externes)\b' +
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
      r'\b(?:kapitalertragsteuer|solidarit[äa]tszuschlag|kirchensteuer|quellensteuer(?:[ \t]+f[üu]r[ \t]+ausl[äa]ndische[ \t]+emittenten)?|vorabpauschale|finanztransaktionssteuer|withholding[ \t]+tax)\b' +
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
      final parsed = _parseBlock(block, fallbackDate: headerDate);
      if (parsed.totalAmount > 0 || parsed.shares > 0 || blocks.length == 1) {
        results.add(parsed);
      }
    }
    return results;
  }

  ParsedBrokerTransaction _parseBlock(String block, {DateTime? fallbackDate}) {
    final style = BrokerPdfParsingUtils.detectNumberStyle(
      block,
      defaultBias: BrokerNumberStyle.euCommaDecimal,
    );

    double? tableShares;
    double? tablePrice;
    String? tablePriceCurrency;
    double? tableGross;
    String? tableGrossCurrency;

    for (final rawLine in block.split('\n')) {
      if (BrokerPdfParsingUtils.isBoilerplateLine(rawLine)) continue;
      final m = _positionRowRegex.firstMatch(rawLine);
      if (m != null) {
        final s = BrokerPdfParsingUtils.parseLocalizedNumber(m.group(1)!, style: style);
        final p = BrokerPdfParsingUtils.parseLocalizedNumber(m.group(2)!, style: style);
        final pc = BrokerPdfParsingUtils.normalizeCurrencyToken(m.group(3)!);
        final g = BrokerPdfParsingUtils.parseLocalizedNumber(m.group(4)!, style: style);
        final gc = BrokerPdfParsingUtils.normalizeCurrencyToken(m.group(5)!);
        if (s != null && s > 0 && p != null && p > 0) {
          tableShares = s;
          tablePrice = p;
          tablePriceCurrency = pc;
          if (g != null && g > 0) {
            tableGross = g;
            tableGrossCurrency = gc;
          }
          break;
        }
      }
    }

    final currency = BrokerPdfParsingUtils.extractCurrency(
      block,
      totalRegexes: _totalRegexes,
      feeRegexes: _feeRegexes,
      taxRegexes: _taxRegexes,
      fallbackCurrency: tableGrossCurrency ?? 'EUR',
    );

    ExtractedFxDetails? fxOverride;
    double? unitPriceOverride;
    if (tablePrice != null && tablePriceCurrency != null) {
      final baseFx = BrokerPdfParsingUtils.extractFxDetails(
        block,
        style: style,
        settlementCurrency: currency,
        grossRegexes: _grossRegexes,
        priceAmount: ExtractedLabeledAmount(
          value: tablePrice,
          currencyCode: tablePriceCurrency,
          rawNumber: '',
        ),
        shares: tableShares ?? 0.0,
      );
      if (tableGross != null && tableGrossCurrency != null) {
        final isForeignGross = tableGrossCurrency != currency;
        final forexGross = isForeignGross ? tableGross : baseFx.forexGrossAmount;
        final settlementGross = !isForeignGross ? tableGross : baseFx.settlementGrossAmount;
        final forexCurr = isForeignGross ? tableGrossCurrency : baseFx.forexCurrencyCode;
        double? factor = baseFx.forexToSettlementFactor;
        double? fxRate = baseFx.fxRate;
        if (forexGross != null &&
            forexGross > 1e-9 &&
            settlementGross != null &&
            settlementGross > 1e-9) {
          factor = settlementGross / forexGross;
          fxRate ??= forexGross / settlementGross;
        }
        fxOverride = ExtractedFxDetails(
          fxRate: fxRate,
          forexCurrencyCode: forexCurr,
          forexGrossAmount: forexGross,
          settlementGrossAmount: settlementGross,
          forexToSettlementFactor: factor,
        );
      } else {
        fxOverride = baseFx;
      }

      if (tablePriceCurrency != currency &&
          fxOverride.forexToSettlementFactor != null &&
          fxOverride.forexToSettlementFactor! > 0) {
        unitPriceOverride = tablePrice * fxOverride.forexToSettlementFactor!;
      } else if (tablePriceCurrency == currency) {
        unitPriceOverride = tablePrice;
      }
    }

    return BrokerPdfParsingUtils.parseSingleChunk(
      block,
      brokerName: displayName,
      brokerProfileId: id,
      fallbackDate: fallbackDate,
      defaultNumberStyleBias: BrokerNumberStyle.euCommaDecimal,
      fallbackCurrency: currency,
      priorityDateLabelRegexes: _priorityDateLabels,
      shareRegexes: _shareRegexes,
      feeRegexes: _feeRegexes,
      taxRegexes: _taxRegexes,
      totalRegexes: _totalRegexes,
      grossRegexes: _grossRegexes,
      sharesOverride: tableShares,
      unitPriceOverride: unitPriceOverride,
      currencyOverride: currency,
      fxOverride: fxOverride,
    );
  }
}
