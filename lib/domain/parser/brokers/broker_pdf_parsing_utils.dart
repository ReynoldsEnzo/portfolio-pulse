import '../broker_pdf_importer.dart';

enum BrokerNumberStyle {
  euCommaDecimal,
  usDotDecimal,
  swissApostrophe,
  unknown,
}

class ExtractedLabeledAmount {
  final double value;
  final String? currencyCode;
  final String rawNumber;

  const ExtractedLabeledAmount({
    required this.value,
    required this.currencyCode,
    required this.rawNumber,
  });
}

class ExtractedFxDetails {
  final double? fxRate;
  final String? forexCurrencyCode;
  final double? forexGrossAmount;
  final double? settlementGrossAmount;

  /// Multiplier such that `settlementAmount = forexAmount * forexToSettlementFactor`.
  final double? forexToSettlementFactor;

  const ExtractedFxDetails({
    this.fxRate,
    this.forexCurrencyCode,
    this.forexGrossAmount,
    this.settlementGrossAmount,
    this.forexToSettlementFactor,
  });
}

/// Shared, ReDoS-safe parsing primitives for all [BrokerPdfProfile] extractors
/// and the generic fallback parser.
///
/// Regex discipline: NEVER place bare `[ \t]*` adjacent across optional groups
/// (always attach leading whitespace *inside* each optional group) so Irregexp
/// guarantees strict linear-time matching even on hostile repetitive whitespace.
class BrokerPdfParsingUtils {
  /// Matches currency symbols and ISO codes while excluding both base and quote
  /// legs of ISO FX pairs (e.g., `EUR/USD`, `EUR / USD`) so FX rate lines are
  /// never misread as currency-labeled monetary amounts.
  static const String currencyTokenCore =
      r'(?:(?<![A-Za-z])(?:US\$|CA\$|C\$|AU\$|A\$|HK\$|SG\$|S\$|NZ\$|MX\$|R\$|\$)|(?<![A-Za-z])(?<![A-Za-z]{3}\/)(?<![A-Za-z]{3} \/ )(?:EUR|USD|CHF|GBP|GBX|GBp|CAD|JPY|AUD|SEK|NOK|DKK|PLN|HKD|SGD|NZD|ZAR|ZAc|ILS|ILA|USc|MXN|BRL)(?!(?:[A-Za-z]|[ \t]*\/[ \t]*[A-Za-z]{3}\b))|(?<![A-Za-z])sFr\.?(?![A-Za-z])|[€£¥])';

  /// Matches a single formatted monetary number strictly on ONE line (never crosses `\n` or `\t`):
  /// - Apostrophe thousands (Swiss): `1'234.56`, `1’234,56`, `12'345`
  /// - Single-space thousands (French/EU/Swiss/SI): `1 234 567,89`, `1 234.56`, `1 234`
  /// - Dot thousands: `1.234.567,89`, `1.234.567`
  /// - Comma thousands: `1,234,567.89`, `1,234,567`
  /// - Plain / decimal numbers: `1234,56`, `1234.56`, `1234`
  static const String moneyNumberPattern =
      r"(\d{1,3}(?:['’]\d{3})+(?:[.,]\d+)?(?!(?:\d|[.,]\d))|\d{1,3}(?: \d{3})+(?:[.,]\d+)?(?!(?:\d|[.,]\d))|\d{1,3}(?:\.\d{3})+(?:,\d+)?(?!(?:\d|,\d))|\d{1,3}(?:,\d{3})+(?:\.\d+)?(?!(?:\d|\.\d))|\d+(?:[.,]\d+)?(?!(?:\d|[.,]\d)))";

  /// No-space-thousands number pattern for tabular rows (IBKR, DEGIRO, Trade Republic)
  /// where spaces delimit adjacent columns so `Qty Price` (e.g. `-10 210`) can NEVER
  /// glue into `10,210` and repetitive `" 234"` chains cannot backtrack quadratically.
  static const String tabularNumberPattern =
      r"(\d{1,3}(?:['’]\d{3})+(?:[.,]\d+)?(?!(?:\d|[.,]\d))|\d{1,3}(?:\.\d{3})+(?:,\d+)?(?!(?:\d|,\d))|\d{1,3}(?:,\d{3})+(?:\.\d+)?(?!(?:\d|\.\d))|\d+(?:[.,]\d+)?(?!(?:\d|[.,]\d)))";

  /// Share count pattern: same as [moneyNumberPattern] except space-thousands cannot glue
  /// a share quantity with a following dot-decimal or currency-tagged price column
  /// (e.g. `Quantité 10 250.00 USD`, `Quantité 10 250,00 €`, `Quantité 10 250 EUR`).
  static const String shareNumberPattern =
      r"(\d{1,3}(?:['’]\d{3})+(?:[.,]\d+)?(?!(?:\d|[.,]\d))|\d{1,3}(?: \d{3})+(?:,\d+)?(?!(?:\d|[.,]\d|[ \t]*" +
      currencyTokenCore +
      r"))|\d{1,3}(?:\.\d{3})+(?:,\d+)?(?!(?:\d|,\d))|\d{1,3}(?:,\d{3})+(?:\.\d+)?(?!(?:\d|\.\d))|\d+(?:[.,]\d+)?(?!(?:\d|[.,]\d)))";

  /// Optional leading sign and/or currency prefix before a labeled monetary amount.
  static const String optionalSignAndCurrency =
      r'(?:[-−+][ \t]*)?(?:' + currencyTokenCore + r'[ \t]*)?(?:[-−+][ \t]*)?';

  /// Linear-time optional percentage/rate qualifier between a tax/fee label and its amount.
  /// Leading whitespace is contained strictly inside the outer optional group.
  static const String optionalRateQualifier =
      r'(?:[ \t]*(?:\([ \t]*)?\d+(?:[.,]\d+)?[ \t]*%(?:[ \t]*\))?)?';

  /// Linear-time optional label delimiter (`:` or `-`) with leading whitespace attached
  /// inside the optional group, followed by a single trailing `[ \t]*`.
  static const String labelDelimiter = r'(?:[ \t]*[:\-])?[ \t]*';

  static final RegExp currencyTokenRegex = RegExp(currencyTokenCore);
  static final RegExp _afterCurrencyRegex = RegExp(r'^[ \t]*(' + currencyTokenCore + r')');
  static final RegExp _numCurrRegex = RegExp(
    r'(?:\d[ \t]*(' + currencyTokenCore + r')|(' + currencyTokenCore + r')[ \t]*\d)',
  );

  static final RegExp boilerplateLinePattern = RegExp(
    r'\b(?:conditions\s+g[ée]n[ée]rales|capital\s+social|r\.?c\.?s\.?\b|siren|siret|orias|acpr|si[èe]ge\s+social|soci[ée]t[ée]\s+anonyme|mentions\s+l[ée]gales|plus-?values?\s+de\s+cession|en\s+cas\s+de\s+cession|fiscalit[ée]\s+des\s+dividendes|handelsregister|amtsgericht|ust-?id|aufsichtsrat|gesch[äa]ftsf[üu]hrung|vorstand|sitz\s+der\s+gesellschaft|einlagensicherung)\b',
    caseSensitive: false,
  );

  /// Lines mentioning external counterparties, execution venues, or reference accounts
  /// that must NEVER trigger another broker's profile matcher.
  static final RegExp counterpartyContextLinePattern = RegExp(
    r'^(?:handelsplatz|ausf[üu]hrungsplatz|kontrahent|b[öo]rse|verwahrart|referenzkonto|verrechnungskonto|gegenkonto|empf[äa]nger|absender|depot[üu]bertrag|[üu]bertrag|execution[ \t]+venue|counterparty)\b',
    caseSensitive: false,
  );

  static final RegExp dividendSecurityNameLinePattern = RegExp(
    r'^dividend[ \t]+(?:yield|aristocrats|growth|select|quality|income|focus|equity|index|etf|ucits|fund|leaders|achievers)\b',
    caseSensitive: false,
  );

  static final RegExp quantFieldLinePattern = RegExp(
    r'\b(?:quantit[ée]|nombre[ \t]+de[ \t]+(?:titres|parts|actions)|nb[ \t]*titres|shares?|st[üu]ck|stk\.?|anzahl|nominale|nennwert|qty|quantity|cours|prix|ausf[üu]hrungskurs|kurs|kurswert|price|t\.?[ \t]*price|frais|courtages?|commissions?|kommission|provision|fremdkostenzuschlag|ordergeb[üu]hr|fees?|comm/fee|taxe|imp[ôo]ts?|pr[ée]l[èe]vements?[ \t]+sociaux|retenue|ttf|steuer|kapitalertragsteuer|solidarit[äa]tszuschlag|kirchensteuer|quellensteuer|verrechnungssteuer|umsatzabgabe|stamp[ \t]+duty|withholding|montant|net[ \t]+[àa]|total|gesamt(?:betrag)?|endbetrag|nettobetrag|zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|net[ \t]+amount|proceeds)\b',
    caseSensitive: false,
  );

  static final RegExp isinCandidateRegex = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}[0-9])\b');

  // Precompiled generic patterns (strictly linear-time, no adjacent `[ \t]*`)
  static final List<RegExp> defaultShareRegexes = [
    RegExp(
      r'\bquantit[ée](?:[ \t]+(?:ex[ée]cut[ée]e|n[ée]goci[ée]e))?' +
          labelDelimiter +
          shareNumberPattern,
      caseSensitive: false,
    ),
    RegExp(
      r'\bnombre[ \t]+de[ \t]+(?:titres|parts|actions)' + labelDelimiter + shareNumberPattern,
      caseSensitive: false,
    ),
    RegExp(r'\bnb[ \t]*titres' + labelDelimiter + shareNumberPattern, caseSensitive: false),
    RegExp(r'\bquantity' + labelDelimiter + r'[+\-−]?' + shareNumberPattern, caseSensitive: false),
    RegExp(r'\bshares?' + labelDelimiter + r'[+\-−]?' + shareNumberPattern, caseSensitive: false),
    RegExp(r'\bst[üu]ck(?:zahl)?' + labelDelimiter + shareNumberPattern, caseSensitive: false),
    RegExp(r'\banzahl' + labelDelimiter + shareNumberPattern, caseSensitive: false),
    RegExp(
      r'\bnominale' + labelDelimiter + r'(?:(?:st[üu]ck|stk\.?)[ \t]+)?' + shareNumberPattern,
      caseSensitive: false,
    ),
    RegExp(r'\bqty' + labelDelimiter + r'[+\-−]?' + shareNumberPattern, caseSensitive: false),
  ];

  static final List<RegExp> defaultPriceRegexes = [
    RegExp(
      r'\bcours(?![ \t]+de[ \t]+change\b)(?:[ \t]+(?:d.ex[ée]cution|ex[ée]cut[ée]|unitaire|moyen))?' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bprix(?:[ \t]+(?:unitaire|d.ex[ée]cution|ex[ée]cut[ée]))?' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bausf[üu]hrungskurs' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bkurs\b(?!(?:[ \t]*[=:])?[ \t]*\d+[.,]\d+[ \t]*(?:eur|usd|chf|gbp)\/)' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    RegExp(
      r'\b(?:t\.?[ \t]*price|trade[ \t]+price|unit[ \t]+price|price)\b' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> defaultFeeSummaryRegexes = [
    RegExp(
      r'\b(?:frais[ \t]+totaux|total[ \t]+(?:des[ \t]+)?frais|total[ \t]+fees?|total[ \t]+commissions?|gesamtkosten)\b' +
          optionalRateQualifier +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> defaultFeeRegexes = [
    RegExp(
      r'\b(?:frais[ \t]+de[ \t]+courtage|frais[ \t]+de[ \t]+bourse|frais[ \t]+de[ \t]+transaction|frais|courtages?|commissions?|kommission|provision|fremdkostenzuschlag|ordergeb[üu]hr(?:en)?|orderentgelt|handelsplatzgeb[üu]hr|b[öo]rsenplatzabh[äa]ngiges[ \t]+entgelt|b[öo]rsengeb[üu]hr(?:en)?|fremde[ \t]+spesen|transaktionsgeb[üu]hr(?:en)?|autofx[ \t]+(?:geb[üu]hr|fee)|comm/fee|exchange[ \t]+fees?|transaction[ \t]+fees?|brokerage[ \t]+fees?)\b' +
          optionalRateQualifier +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bfees?\b' +
          optionalRateQualifier +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> defaultTaxSummaryRegexes = [
    RegExp(
      r'\b(?:total[ \t]+(?:des[ \t]+)?(?:imp[ôo]ts?|taxes?)|total[ \t]+withholding[ \t]+tax|steuern[ \t]+gesamt)\b' +
          optionalRateQualifier +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> defaultTaxRegexes = [
    RegExp(
      r'\b(?:taxe[ \t]+sur[ \t]+les[ \t]+transactions[ \t]+financi[èe]res|droit[ \t]+de[ \t]+timbre|imp[ôo]t[ \t]+anticip[ée]|imp[ôo]ts?(?:[ \t]+sur[ \t]+le[ \t]+revenu|[ \t]+sur[ \t]+les[ \t]+dividendes)?|taxes?|retenue[ \t]+[àa][ \t]+la[ \t]+source|pr[ée]l[èe]vements?[ \t]+sociaux|ttf|kapitalertragsteuer|solidarit[äa]tszuschlag|kirchensteuer|(?:ausl[äa]ndische[ \t]+|ausl\.[ \t]+)?quellensteuer|verrechnungssteuer|eidg\.[ \t]+umsatzabgabe|umsatzabgabe|stempelsteuer|steuer|withholding[ \t]+tax|dividend[ \t]+tax|stamp[ \t]+duty|dividendbelasting)\b' +
          optionalRateQualifier +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*%)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> defaultTotalRegexes = [
    RegExp(
      r'\bmontant[ \t]+(?:total[ \t]+)?net(?:[ \t]+(?:[àa][ \t]+(?:votre[ \t]+)?(?:d[ée]bit|cr[ée]dit)|r[ée]gl[ée]|pay[ée]))?' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bnet[ \t]+[àa][ \t]+(?:payer|cr[ée]diter|d[ée]biter)' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    RegExp(
      r'\b(?:endbetrag|gesamtbetrag|nettobetrag|auszahlungsbetrag|zu[ \t]+ihren[ \t]+(?:lasten|gunsten)|belastung|gutschrift)(?:[ \t]+zu[ \t]+ihren[ \t]+(?:lasten|gunsten))?' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    RegExp(
      r'\btotal\b(?![ \t]+(?:de[ \t]+|des[ \t]+)?(?:titres|parts|actions|shares?|st[üu]ck|quantit[ée]|qty|frais|fees?|imp[ôo]ts?|taxes?|commissions?)\b)(?:[ \t]+(?:net|g[ée]n[ée]ral|amount|eur|usd|chf|gbp))?' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bgesamt\b' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bnet[ \t]+(?:amount|proceeds|total|credit|debit)\b' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> defaultGrossTotalRegexes = [
    RegExp(
      r'\bmontant[ \t]+brut\b' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
    RegExp(
      r'\b(?:dividende[ \t]+brut|gross[ \t]+(?:amount|dividend|proceeds)|brutto(?:betrag|dividende|ertrag)?|kurswert|ausmachender[ \t]+betrag|local[ \t]+value|(?<!net[ \t])proceeds)\b' +
          labelDelimiter +
          optionalSignAndCurrency +
          moneyNumberPattern +
          r'(?![ \t]*(?:%|titres|parts|actions|shares?|st[üu]ck)\b)',
      caseSensitive: false,
    ),
  ];

  // Date regexes (strictly linear-time, precompiled)
  static final RegExp _dmySlashDotRegex = RegExp(r'\b(\d{2})[/\.\-](\d{2})[/\.\-](\d{4})\b');
  static final RegExp _ymdDashRegex = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b');
  static final RegExp _dmyNamedMonthRegex = RegExp(
    r'\b(\d{1,2})\.?[ \t]+(jan(?:uar|vier|uary)?|feb(?:ruar|ruary)?|f[ée]v(?:rier)?|m[äa]r(?:z)?|mar(?:ch|s)?|apr(?:il)?|avr(?:il)?|mai|may|jun(?:i|e)?|juin|jul(?:i|y)?|juil(?:let)?|aug(?:ust)?|ao[ûu]t?|sep(?:t(?:ember|embre)?)?|okt(?:ober)?|oct(?:ober|obre)?|nov(?:ember|embre)?|dez(?:ember)?|dec(?:ember)?|d[ée]c(?:embre)?)\.?[ \t]+(\d{4})\b',
    caseSensitive: false,
  );
  static final RegExp _mdyNamedMonthRegex = RegExp(
    r'\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?[ \t]+(\d{1,2}),[ \t]+(\d{4})\b',
    caseSensitive: false,
  );

  // FX rate regexes (strictly linear-time: leading whitespace attached inside each optional group!)
  static final List<RegExp> _fxRateRegexes = [
    RegExp(
      r'\b(?:wechselkurs|umrechnungskurs|devisenkurs|taux[ \t]+de[ \t]+change|cours[ \t]+de[ \t]+change|exchange[ \t]+rate|fx[ \t]+rate|conversion[ \t]+rate)\b(?:[ \t]*[:=])?(?:[ \t]*\(?([A-Z]{3})[ \t]*\/[ \t]*([A-Z]{3})\)?)?(?:[ \t]*[:=])?[ \t]*(\d+(?:[.,]\d+)?)(?:[ \t]*([A-Z]{3})[ \t]*\/[ \t]*([A-Z]{3}))?',
      caseSensitive: false,
    ),
    RegExp(
      r'\b1[ \t]+([A-Z]{3})[ \t]*=[ \t]*(\d+(?:[.,]\d+)?)[ \t]+([A-Z]{3})\b',
      caseSensitive: false,
    ),
  ];

  static final RegExp _stripDottedDates1 = RegExp(r'\b\d{1,2}\.\d{1,2}\.\d{2,4}\b');
  static final RegExp _stripDottedDates2 = RegExp(r'\b\d{4}\.\d{1,2}\.\d{1,2}\b');
  static final RegExp _swissNumberStyleRegex = RegExp(r"\d{1,3}(?:['’]\d{3})+(?:[.,]\d+)?");
  static final RegExp _euNumberStyleRegex = RegExp(
    r'(?<![.,\d])(?:\d{1,3}(?:\.\d{3})+,\d+|[1-9]\d{0,2}(?:\.\d{3}){2,}|0,\d+|\d+,(?:\d{1,2}|\d{4,}))(?![.,\d])',
  );
  static final RegExp _usNumberStyleRegex = RegExp(
    r'(?<![.,\d])(?:\d{1,3}(?:,\d{3})+\.\d+|[1-9]\d{0,2}(?:,\d{3}){2,}|0\.\d+|\d+\.(?:\d{1,2}|\d{4,}))(?![.,\d])',
  );

  static final RegExp _explicitCurrencyFieldRegex = RegExp(
    r'\b(?:devise(?:\s+de\s+r[èe]glement)?|currency|settlement[ \t]+currency|w[äa]hrung|monnaie|konto-?w[äa]hrung)[ \t]*[:\-][ \t]*(' +
        currencyTokenCore +
        r')',
    caseSensitive: false,
  );

  // Mode detection regexes (precompiled, strictly line-scoped)
  static final RegExp _buyLineRegex = RegExp(
    r"^(?:(?:(?:ordre|avis|confirmation|bordereau)\s+d['’]|ex[ée]cution\s+d['’]un\s+ordre\s+d['’])(?:achat(?:\s+(?:au\s+comptant|srd|titres?|en\s+bourse))?|acquisition|souscription)\b|(?:achat(?:\s+(?:au\s+comptant|srd|titres?|en\s+bourse))?|souscription|wertpapierabrechnung\s+kauf|wertpapierkauf|sparplan(?:ausf[üu]hrung)?|kauf(?:\s+(?:order|aus\s+sparplan))?|market-?order\s+kauf|limit-?order\s+kauf|buy(?:\s+order)?|purchase)\b|acquisition\b(?![ \t]*:))",
    caseSensitive: false,
  );
  static final RegExp _buyFieldRegex = RegExp(
    r"\b(?:sens|type(?:\s+d['’](?:ordre|op[ée]ration))?|op[ée]ration|nature(?:\s+de\s+l['’]op[ée]ration)?|order\s*type|side|action|transaktion|gesch[äa]ftsart|auftrag)[ \t]*[:\-][ \t]*(?:achat|acquisition|souscription|kauf|wertpapierkauf|sparplan|buy|purchase)\b",
    caseSensitive: false,
  );
  static final RegExp _buyHeaderSuffixRegex = RegExp(
    r"[-–—:][ \t]*(?:achat(?:\s+au\s+comptant)?|kauf(?:\s+aus\s+sparplan)?|wertpapierkauf|buy(?:\s+order)?)\s*$",
    caseSensitive: false,
  );
  static final RegExp _buyPhraseRegex = RegExp(
    r"\b(?:ordre|avis|confirmation|bordereau|ex[ée]cution\s+d['’]un\s+ordre)\s+d['’](?:achat|acquisition|souscription)\b|\b(?:wertpapierabrechnung\s+kauf|kauf\s+aus\s+sparplan|market-?order\s+kauf|limit-?order\s+kauf|buy\s+order)\b",
    caseSensitive: false,
  );

  static final RegExp _sellLineRegex = RegExp(
    r"^(?:(?:ordre|avis|confirmation|bordereau)\s+de\s+|ex[ée]cution\s+d['’]un\s+ordre\s+de\s+)?(?:vente(?:\s+(?:au\s+comptant|srd|titres?|en\s+bourse))?|cession(?:\s+de\s+titres)?|wertpapierabrechnung\s+verkauf|wertpapierverkauf|verkauf(?:\s+order)?|market-?order\s+verkauf|limit-?order\s+verkauf|sell(?:\s+order)?)\b",
    caseSensitive: false,
  );
  static final RegExp _sellFieldRegex = RegExp(
    r"\b(?:sens|type(?:\s+d['’](?:ordre|op[ée]ration))?|op[ée]ration|nature(?:\s+de\s+l['’]op[ée]ration)?|order\s*type|side|action|transaktion|gesch[äa]ftsart|auftrag)[ \t]*[:\-][ \t]*(?:vente|cession|verkauf|wertpapierverkauf|sell)\b",
    caseSensitive: false,
  );
  static final RegExp _sellHeaderSuffixRegex = RegExp(
    r"[-–—:][ \t]*(?:vente(?:\s+au\s+comptant)?|cession|verkauf|wertpapierverkauf|sell(?:\s+order)?)\s*$",
    caseSensitive: false,
  );
  static final RegExp _sellPhraseRegex = RegExp(
    r"\b(?:ordre|avis|confirmation|bordereau|ex[ée]cution\s+d['’]un\s+ordre)\s+de\s+(?:vente|cession)\b|\b(?:wertpapierabrechnung\s+verkauf|market-?order\s+verkauf|limit-?order\s+verkauf|sell\s+order)\b",
    caseSensitive: false,
  );

  static final RegExp _divLineRegex = RegExp(
    r"^(?:(?:avis\s+de\s+)?(?:paiement|versement|distribution|d[ée]tachement|mise\s+en\s+paiement)\s+(?:de\s+|du\s+|des\s+|d['’])?)?(?:dividendes?|dividendengutschrift|aussch[üu]ttung(?:sgutschrift)?|ertragsgutschrift|ertragsabrechnung|d[ée]tachement(?:\s+de\s+coupon)?|coupon(?:\s+d['’]int[ée]r[êe]t)?|cash\s+dividend|dividend(?:\s+(?:payment|distribution|credit|notice))?)\b",
    caseSensitive: false,
  );
  static final RegExp _divFieldRegex = RegExp(
    r"\b(?:type(?:\s+d['’]op[ée]ration)?|op[ée]ration|nature(?:\s+de\s+l['’]op[ée]ration)?|event|transaktion|gesch[äa]ftsart)[ \t]*[:\-][ \t]*(?:dividendes?|dividendengutschrift|aussch[üu]ttung|ertragsgutschrift|d[ée]tachement|coupon|cash\s+dividend|dividend)\b",
    caseSensitive: false,
  );
  static final RegExp _divHeaderSuffixRegex = RegExp(
    r"[-–—:][ \t]*(?:dividendes?|dividendengutschrift|aussch[üu]ttung|ertragsgutschrift|d[ée]tachement|coupon|dividend(?:\s+payment)?)\s*$",
    caseSensitive: false,
  );
  static final RegExp _divPhraseRegex = RegExp(
    r"\b(?:dividende\s+(?:brut|net|unitaire|par\s+(?:action|part|titre))|dividend\s+(?:per\s+share|amount|paid)|cash\s+dividend|dividendengutschrift|ertragsgutschrift|d[ée]tachement\s+de\s+coupon|paiement\s+de\s+dividende|aussch[üu]ttung\s+pro\s+st[üu]ck|dividende\s+pro\s+st[üu]ck)\b",
    caseSensitive: false,
  );

  static final RegExp _multiSpacesRegex = RegExp(r' {3,}');
  static final RegExp _multiTabsRegex = RegExp(r'\t{2,}');

  static String normalizeSpaces(String raw) {
    return raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ') // NBSP
        .replaceAll('\u202F', ' ') // Narrow NBSP (French PDFs: 1 234,56 €)
        .replaceAll('\u2009', ' ') // Thin space
        .replaceAll('\u2007', ' ') // Figure space
        .replaceAll(_multiSpacesRegex, '  ') // Preserve 2-space column gaps while blocking whitespace bombs
        .replaceAll(_multiTabsRegex, '\t');
  }

  static bool isBoilerplateLine(String line) => boilerplateLinePattern.hasMatch(line);

  /// Extracts non-empty lines from the document header (first [headerLines]) and
  /// footer (last [footerLines]), excluding counterparty/venue/reference-account
  /// lines so mentions of another broker in the body cannot hijack profile detection.
  static String extractHeaderFooterText(
    String text, {
    int headerLines = 10,
    int footerLines = 8,
  }) {
    final nonEmpty = <String>[];
    for (final raw in text.split('\n')) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (counterpartyContextLinePattern.hasMatch(trimmed)) continue;
      nonEmpty.add(trimmed);
    }
    if (nonEmpty.length <= headerLines + footerLines) {
      return nonEmpty.join('\n');
    }
    return [
      ...nonEmpty.take(headerLines),
      ...nonEmpty.skip(nonEmpty.length - footerLines),
    ].join('\n');
  }

  /// Extracts the top [count] non-empty header lines (excluding counterparty lines).
  static String extractHeaderText(String text, {int count = 6}) {
    final out = <String>[];
    for (final raw in text.split('\n')) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (counterpartyContextLinePattern.hasMatch(trimmed)) continue;
      out.add(trimmed);
      if (out.length >= count) break;
    }
    return out.join('\n');
  }

  /// Extracts the statement header date strictly *before* the first valid ISIN,
  /// preventing Order 1's date from leaking into Order 2 on multi-order statements.
  static DateTime? extractHeaderDate(
    String normalized, {
    List<RegExp>? priorityLabelRegexes,
  }) {
    final firstIsin = findValidIsinMatches(normalized).firstOrNull;
    if (firstIsin == null || firstIsin.start <= 0) return null;
    return extractDate(
      normalized.substring(0, firstIsin.start),
      priorityLabelRegexes: priorityLabelRegexes,
    );
  }

  /// Validates an ISO 6166 ISIN using the official Luhn mod-10 check-digit algorithm.
  static bool isValidIsin(String candidate) {
    if (candidate.length != 12) return false;
    final c0 = candidate.codeUnitAt(0);
    final c1 = candidate.codeUnitAt(1);
    if (c0 < 0x41 || c0 > 0x5A || c1 < 0x41 || c1 > 0x5A) return false;
    final last = candidate.codeUnitAt(11);
    if (last < 0x30 || last > 0x39) return false;

    final digits = <int>[];
    for (int i = 0; i < 12; i++) {
      final code = candidate.codeUnitAt(i);
      if (code >= 0x30 && code <= 0x39) {
        digits.add(code - 0x30);
      } else if (code >= 0x41 && code <= 0x5A) {
        final v = code - 55; // A=10..Z=35
        digits.add(v ~/ 10);
        digits.add(v % 10);
      } else {
        return false;
      }
    }

    int sum = 0;
    bool doubleDigit = false;
    for (int i = digits.length - 1; i >= 0; i--) {
      var d = digits[i];
      if (doubleDigit) {
        d *= 2;
        if (d > 9) d -= 9;
      }
      sum += d;
      doubleDigit = !doubleDigit;
    }
    return sum % 10 == 0;
  }

  static List<RegExpMatch> findValidIsinMatches(String text) {
    return [
      for (final m in isinCandidateRegex.allMatches(text))
        if (isValidIsin(m.group(1)!)) m,
    ];
  }

  static String normalizeCurrencyToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed == 'sFr.' ||
        trimmed == 'sFr' ||
        trimmed.toUpperCase() == 'SFR.' ||
        trimmed.toUpperCase() == 'SFR') {
      return 'CHF';
    }
    switch (trimmed) {
      case '€':
        return 'EUR';
      case r'$':
      case r'US$':
        return 'USD';
      case r'CA$':
      case r'C$':
        return 'CAD';
      case r'A$':
      case r'AU$':
        return 'AUD';
      case r'HK$':
        return 'HKD';
      case r'S$':
      case r'SG$':
        return 'SGD';
      case r'NZ$':
        return 'NZD';
      case r'MX$':
        return 'MXN';
      case r'R$':
        return 'BRL';
      case '£':
        return 'GBP';
      case '¥':
        return 'JPY';
      case 'GBp':
        return 'GBp';
      case 'ZAc':
        return 'ZAc';
      case 'USc':
        return 'USc';
      case 'ILA':
        return 'ILA';
      default:
        return trimmed.toUpperCase();
    }
  }

  static DateTime? _validDate(int? y, int? m, int? d) {
    if (y == null || m == null || d == null) return null;
    if (y < 1900 || y > 2100 || m < 1 || m > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, m, d);
    if (dt.year != y || dt.month != m || dt.day != d) return null;
    return dt;
  }

  static int? _monthNameToNumber(String raw) {
    final s = raw.toLowerCase().replaceAll('.', '');
    if (s.startsWith('jan')) return 1;
    if (s.startsWith('feb') || s.startsWith('fév') || s.startsWith('fev')) return 2;
    if (s.startsWith('mär') || s.startsWith('mar')) return 3;
    if (s.startsWith('apr') || s.startsWith('avr')) return 4;
    if (s == 'mai' || s == 'may') return 5;
    if (s.startsWith('jun') || s == 'juin') return 6;
    if (s.startsWith('jul') || s.startsWith('juil')) return 7;
    if (s.startsWith('aug') || s.startsWith('aoû') || s.startsWith('aou')) return 8;
    if (s.startsWith('sep')) return 9;
    if (s.startsWith('okt') || s.startsWith('oct')) return 10;
    if (s.startsWith('nov')) return 11;
    if (s.startsWith('dez') || s.startsWith('dec') || s.startsWith('déc')) return 12;
    return null;
  }

  /// Extracts a valid calendar date, optionally prioritizing labeled date lines first
  /// (e.g. `Ausführungstag`, `Date d'exécution`, `Trade Date`, `Zahltag`).
  /// Picks the **earliest character offset** across all supported date formats
  /// so an ISO `YYYY-MM-DD` date at the top is never overridden by a `DD.MM.YYYY`
  /// date lower down in the same line or document.
  static DateTime? extractDate(
    String text, {
    List<RegExp>? priorityLabelRegexes,
    bool preferMonthDayYear = false,
  }) {
    if (priorityLabelRegexes != null && priorityLabelRegexes.isNotEmpty) {
      final lines = text.split('\n');
      for (final rx in priorityLabelRegexes) {
        for (final rawLine in lines) {
          if (isBoilerplateLine(rawLine)) continue;
          final m = rx.firstMatch(rawLine);
          if (m != null) {
            final tail = rawLine.substring(m.start);
            final dt = _extractFirstDateInChunk(
              tail,
              preferMonthDayYear: preferMonthDayYear,
            );
            if (dt != null) return dt;
          }
        }
      }
    }
    return _extractFirstDateInChunk(text, preferMonthDayYear: preferMonthDayYear);
  }

  static DateTime? _extractFirstDateInChunk(
    String text, {
    bool preferMonthDayYear = false,
  }) {
    int bestPos = 1 << 30;
    DateTime? bestDate;

    void consider(int pos, DateTime? dt) {
      if (dt != null && pos < bestPos) {
        bestPos = pos;
        bestDate = dt;
      }
    }

    for (final m in _dmySlashDotRegex.allMatches(text)) {
      final p1 = int.tryParse(m.group(1)!);
      final p2 = int.tryParse(m.group(2)!);
      final y = int.tryParse(m.group(3)!);
      final isSlash = m.group(0)!.contains('/');
      DateTime? dt;
      if (preferMonthDayYear && isSlash) {
        dt = _validDate(y, p1, p2) ?? _validDate(y, p2, p1);
      } else {
        dt = _validDate(y, p2, p1);
        if (dt == null && isSlash) {
          // Unambiguous US slash date like 05/15/2025 (month=05, day=15)
          dt = _validDate(y, p1, p2);
        }
      }
      if (dt != null) {
        consider(m.start, dt);
        break;
      }
    }

    for (final m in _ymdDashRegex.allMatches(text)) {
      final dt = _validDate(
        int.tryParse(m.group(1)!),
        int.tryParse(m.group(2)!),
        int.tryParse(m.group(3)!),
      );
      if (dt != null) {
        consider(m.start, dt);
        break;
      }
    }

    for (final m in _dmyNamedMonthRegex.allMatches(text)) {
      final dt = _validDate(
        int.tryParse(m.group(3)!),
        _monthNameToNumber(m.group(2)!),
        int.tryParse(m.group(1)!),
      );
      if (dt != null) {
        consider(m.start, dt);
        break;
      }
    }

    for (final m in _mdyNamedMonthRegex.allMatches(text)) {
      final dt = _validDate(
        int.tryParse(m.group(3)!),
        _monthNameToNumber(m.group(1)!),
        int.tryParse(m.group(2)!),
      );
      if (dt != null) {
        consider(m.start, dt);
        break;
      }
    }

    return bestDate;
  }

  static ParsedBrokerMode detectMode(String normalized) {
    bool hasBuy = false;
    bool hasSell = false;
    bool hasDividend = false;

    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || isBoilerplateLine(line)) continue;

      if (_buyLineRegex.hasMatch(line) ||
          _buyFieldRegex.hasMatch(line) ||
          _buyHeaderSuffixRegex.hasMatch(line) ||
          _buyPhraseRegex.hasMatch(line)) {
        hasBuy = true;
      }
      if (_sellLineRegex.hasMatch(line) ||
          _sellFieldRegex.hasMatch(line) ||
          _sellHeaderSuffixRegex.hasMatch(line) ||
          _sellPhraseRegex.hasMatch(line)) {
        hasSell = true;
      }
      if (!dividendSecurityNameLinePattern.hasMatch(line)) {
        if (_divLineRegex.hasMatch(line) ||
            _divFieldRegex.hasMatch(line) ||
            _divHeaderSuffixRegex.hasMatch(line) ||
            _divPhraseRegex.hasMatch(line)) {
          hasDividend = true;
        }
      }
    }

    if (hasBuy && !hasSell) return ParsedBrokerMode.buy;
    if (hasSell && !hasBuy) return ParsedBrokerMode.sell;
    if (hasDividend) return ParsedBrokerMode.dividend;
    return ParsedBrokerMode.buy;
  }

  static BrokerNumberStyle detectNumberStyle(
    String text, {
    BrokerNumberStyle? defaultBias,
  }) {
    final sanitized = text
        .replaceAll(_stripDottedDates1, ' ')
        .replaceAll(_stripDottedDates2, ' ');

    final quantLines = sanitized
        .split('\n')
        .where(
          (l) =>
              !isBoilerplateLine(l) &&
              (quantFieldLinePattern.hasMatch(l) || currencyTokenRegex.hasMatch(l)),
        )
        .join('\n');

    final fromQuant = _detectNumberStyleInChunk(quantLines);
    if (fromQuant != BrokerNumberStyle.unknown) return fromQuant;
    final fromAll = _detectNumberStyleInChunk(sanitized);
    if (fromAll != BrokerNumberStyle.unknown) return fromAll;
    return defaultBias ?? BrokerNumberStyle.unknown;
  }

  static BrokerNumberStyle _detectNumberStyleInChunk(String chunk) {
    if (chunk.isEmpty) return BrokerNumberStyle.unknown;

    if (_swissNumberStyleRegex.hasMatch(chunk)) {
      return BrokerNumberStyle.swissApostrophe;
    }

    final euMatches = _euNumberStyleRegex.allMatches(chunk).length;
    final usMatches = _usNumberStyleRegex.allMatches(chunk).length;

    if (euMatches > 0 && usMatches == 0) return BrokerNumberStyle.euCommaDecimal;
    if (usMatches > 0 && euMatches == 0) return BrokerNumberStyle.usDotDecimal;
    if (euMatches >= usMatches * 2 && euMatches > 0) return BrokerNumberStyle.euCommaDecimal;
    if (usMatches >= euMatches * 2 && usMatches > 0) return BrokerNumberStyle.usDotDecimal;
    return BrokerNumberStyle.unknown;
  }

  static double? parseLocalizedNumber(
    String raw, {
    BrokerNumberStyle style = BrokerNumberStyle.unknown,
    bool preferTripleDigitThousands = false,
  }) {
    var s = raw.trim().replaceAll(RegExp(r"[ '’]+"), '');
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
          (style == BrokerNumberStyle.usDotDecimal ||
              (style == BrokerNumberStyle.unknown && preferTripleDigitThousands))) {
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
          (style == BrokerNumberStyle.euCommaDecimal ||
              (style == BrokerNumberStyle.unknown && preferTripleDigitThousands))) {
        s = s.replaceAll('.', '');
      }
    }
    return double.tryParse(s);
  }

  static String? currencyNearMatch(String text, RegExpMatch match) {
    final lineStart = text.lastIndexOf('\n', match.start) + 1;
    final nl = text.indexOf('\n', match.end);
    final lineEnd = nl < 0 ? text.length : nl;

    // 1. Prefer currency immediately following the matched number on the same line
    final after = text.substring(match.end, lineEnd);
    final afterMatch = _afterCurrencyRegex.firstMatch(after);
    if (afterMatch != null) return normalizeCurrencyToken(afterMatch.group(1)!);

    // 2. Check currency prefix captured inside the label->number span (e.g. "Price: $400.00")
    final inside = text.substring(match.start, match.end);
    final insideMatch = currencyTokenRegex.firstMatch(inside);
    if (insideMatch != null) return normalizeCurrencyToken(insideMatch.group(0)!);

    // 3. Check anywhere else on that same transaction line
    final line = text.substring(lineStart, lineEnd);
    final lineMatch = currencyTokenRegex.firstMatch(line);
    if (lineMatch != null) return normalizeCurrencyToken(lineMatch.group(0)!);

    return null;
  }

  static String extractCurrency(
    String normalized, {
    List<RegExp>? totalRegexes,
    List<RegExp>? priceRegexes,
    List<RegExp>? feeSummaryRegexes,
    List<RegExp>? feeRegexes,
    List<RegExp>? taxSummaryRegexes,
    List<RegExp>? taxRegexes,
    String fallbackCurrency = 'EUR',
  }) {
    final nonBoilerplateLines = normalized
        .split('\n')
        .where((l) => l.trim().isNotEmpty && !isBoilerplateLine(l))
        .toList();

    String? findCurrencyForPatterns(List<RegExp> patterns) {
      for (final rx in patterns) {
        for (final line in nonBoilerplateLines) {
          final m = rx.firstMatch(line);
          if (m != null) {
            final c = currencyNearMatch(line, m);
            if (c != null) return c;
          }
        }
      }
      return null;
    }

    final fromTotal = findCurrencyForPatterns(totalRegexes ?? defaultTotalRegexes);
    if (fromTotal != null) return fromTotal;

    for (final patterns in [
      priceRegexes ?? defaultPriceRegexes,
      feeSummaryRegexes ?? defaultFeeSummaryRegexes,
      feeRegexes ?? defaultFeeRegexes,
      taxSummaryRegexes ?? defaultTaxSummaryRegexes,
      taxRegexes ?? defaultTaxRegexes,
    ]) {
      final found = findCurrencyForPatterns(patterns);
      if (found != null) return found;
    }

    for (final line in nonBoilerplateLines) {
      final explicitField = _explicitCurrencyFieldRegex.firstMatch(line);
      if (explicitField != null && explicitField.group(1) != null) {
        return normalizeCurrencyToken(explicitField.group(1)!);
      }
    }

    final counts = <String, int>{};
    for (final line in nonBoilerplateLines) {
      for (final m in _numCurrRegex.allMatches(line)) {
        final tok = m.group(1) ?? m.group(2);
        if (tok != null) {
          final norm = normalizeCurrencyToken(tok);
          counts[norm] = (counts[norm] ?? 0) + 1;
        }
      }
    }
    if (counts.isNotEmpty) {
      String best = counts.keys.first;
      int bestCount = counts[best]!;
      counts.forEach((k, v) {
        if (v > bestCount) {
          best = k;
          bestCount = v;
        }
      });
      return best;
    }

    return fallbackCurrency;
  }

  static ExtractedLabeledAmount? extractLabeledAmount(
    String text,
    List<RegExp> patterns, {
    BrokerNumberStyle style = BrokerNumberStyle.unknown,
    bool preferTripleDigitThousands = false,
  }) {
    final lines = text.split('\n');
    for (final rx in patterns) {
      for (final rawLine in lines) {
        if (isBoilerplateLine(rawLine)) continue;
        for (final m in rx.allMatches(rawLine)) {
          final rawNum = m.group(1);
          if (rawNum == null) continue;
          final v = parseLocalizedNumber(
            rawNum,
            style: style,
            preferTripleDigitThousands: preferTripleDigitThousands,
          );
          if (v != null && v > 0) {
            return ExtractedLabeledAmount(
              value: v,
              currencyCode: currencyNearMatch(rawLine, m),
              rawNumber: rawNum,
            );
          }
        }
      }
    }
    return null;
  }

  static double? extractLabeledNumber(
    String text,
    List<RegExp> patterns, {
    BrokerNumberStyle style = BrokerNumberStyle.unknown,
    bool preferTripleDigitThousands = false,
  }) {
    return extractLabeledAmount(
      text,
      patterns,
      style: style,
      preferTripleDigitThousands: preferTripleDigitThousands,
    )?.value;
  }

  static double _convertToSettlement(
    ExtractedLabeledAmount entry, {
    required String settlementCurrency,
    String? forexCurrencyCode,
    double? forexToSettlementFactor,
  }) {
    if (entry.currencyCode != null &&
        forexCurrencyCode != null &&
        entry.currencyCode == forexCurrencyCode &&
        entry.currencyCode != settlementCurrency &&
        forexToSettlementFactor != null &&
        forexToSettlementFactor > 0) {
      return entry.value * forexToSettlementFactor;
    }
    return entry.value;
  }

  /// Sums all distinct non-zero labeled fee/tax items (converting foreign-currency
  /// lines into [settlementCurrency] before comparing against summary rows so
  /// summary and itemized sums are always compared in the same currency).
  static double extractSummedLabeledNumbers(
    String text, {
    required List<RegExp> itemRegexes,
    required List<RegExp> summaryRegexes,
    BrokerNumberStyle style = BrokerNumberStyle.unknown,
    String settlementCurrency = 'EUR',
    String? forexCurrencyCode,
    double? forexToSettlementFactor,
  }) {
    double? summaryMax;
    double individualSum = 0.0;

    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || isBoilerplateLine(line)) continue;

      final summarySpans = <(int, int)>[];
      for (final rx in summaryRegexes) {
        for (final m in rx.allMatches(line)) {
          final rawNum = m.group(1);
          if (rawNum == null) continue;
          summarySpans.add((m.start, m.end));
          final v = parseLocalizedNumber(
            rawNum,
            style: style,
            preferTripleDigitThousands: false,
          );
          if (v != null && v > 0) {
            final converted = _convertToSettlement(
              ExtractedLabeledAmount(
                value: v,
                currencyCode: currencyNearMatch(line, m),
                rawNumber: rawNum,
              ),
              settlementCurrency: settlementCurrency,
              forexCurrencyCode: forexCurrencyCode,
              forexToSettlementFactor: forexToSettlementFactor,
            );
            if (summaryMax == null || converted > summaryMax) {
              summaryMax = converted;
            }
          }
        }
      }

      final matchedItemSpans = <(int, int)>[];
      for (final rx in itemRegexes) {
        for (final m in rx.allMatches(line)) {
          final rawNum = m.group(1);
          if (rawNum == null) continue;
          final overlapsSummary =
              summarySpans.any((s) => m.start < s.$2 && m.end > s.$1);
          if (overlapsSummary) continue;
          final overlapsItem =
              matchedItemSpans.any((s) => m.start < s.$2 && m.end > s.$1);
          if (overlapsItem) continue;
          matchedItemSpans.add((m.start, m.end));
          final v = parseLocalizedNumber(
            rawNum,
            style: style,
            preferTripleDigitThousands: false,
          );
          if (v != null && v > 0) {
            individualSum += _convertToSettlement(
              ExtractedLabeledAmount(
                value: v,
                currencyCode: currencyNearMatch(line, m),
                rawNumber: rawNum,
              ),
              settlementCurrency: settlementCurrency,
              forexCurrencyCode: forexCurrencyCode,
              forexToSettlementFactor: forexToSettlementFactor,
            );
          }
        }
      }
    }

    if (summaryMax != null && summaryMax >= individualSum) {
      return summaryMax;
    }
    return individualSum;
  }

  /// Extracts FX rate, foreign currency, and foreign/settlement gross values from [text].
  ///
  /// Always parses FX rate decimals with `preferTripleDigitThousands: false` and
  /// `BrokerNumberStyle.unknown` so 3-decimal dot FX rates (e.g. `1.085 EUR/USD`)
  /// on EU-comma documents are never multiplied by 1,000x.
  static ExtractedFxDetails extractFxDetails(
    String normalized, {
    required BrokerNumberStyle style,
    required String settlementCurrency,
    List<RegExp>? grossRegexes,
    ExtractedLabeledAmount? priceAmount,
    double shares = 0.0,
    double? settlementTotalHint,
  }) {
    double? fxRate;
    String? pairLeft;
    String? pairRight;

    final lines = normalized.split('\n');
    for (final rawLine in lines) {
      if (isBoilerplateLine(rawLine)) continue;
      final m0 = _fxRateRegexes[0].firstMatch(rawLine);
      if (m0 != null && m0.group(3) != null) {
        final parsed = parseLocalizedNumber(
          m0.group(3)!,
          style: BrokerNumberStyle.unknown,
          preferTripleDigitThousands: false,
        );
        if (parsed != null && parsed > 0) {
          fxRate = parsed;
          pairLeft = (m0.group(1) ?? m0.group(4))?.toUpperCase();
          pairRight = (m0.group(2) ?? m0.group(5))?.toUpperCase();
          break;
        }
      }
      final m1 = _fxRateRegexes[1].firstMatch(rawLine);
      if (m1 != null && m1.group(2) != null) {
        final parsed = parseLocalizedNumber(
          m1.group(2)!,
          style: BrokerNumberStyle.unknown,
          preferTripleDigitThousands: false,
        );
        if (parsed != null && parsed > 0) {
          fxRate = parsed;
          pairLeft = m1.group(1)?.toUpperCase();
          pairRight = m1.group(3)?.toUpperCase();
          break;
        }
      }
    }

    double? settlementGross;
    double? forexGross;
    String? forexCurrency;

    final effectiveGrossRegexes = grossRegexes ?? defaultGrossTotalRegexes;
    for (final rx in effectiveGrossRegexes) {
      for (final rawLine in lines) {
        if (isBoilerplateLine(rawLine)) continue;
        for (final m in rx.allMatches(rawLine)) {
          final rawNum = m.group(1);
          if (rawNum == null) continue;
          final v = parseLocalizedNumber(rawNum, style: style);
          if (v == null || v <= 0) continue;
          final curr = currencyNearMatch(rawLine, m);
          if (curr != null && curr != settlementCurrency) {
            forexGross ??= v;
            forexCurrency ??= curr;
          } else {
            settlementGross ??= v;
          }
        }
      }
    }

    if (forexCurrency == null &&
        priceAmount?.currencyCode != null &&
        priceAmount!.currencyCode != settlementCurrency) {
      forexCurrency = priceAmount.currencyCode;
      if (forexGross == null && shares > 0) {
        forexGross = shares * priceAmount.value;
      }
    }

    if (forexCurrency == null && pairLeft != null && pairRight != null) {
      if (pairLeft == settlementCurrency && pairRight != settlementCurrency) {
        forexCurrency = pairRight;
      } else if (pairRight == settlementCurrency && pairLeft != settlementCurrency) {
        forexCurrency = pairLeft;
      }
    }

    // Determine exact conversion multiplier: `settlementAmount = forexAmount * factor`
    double? forexToSettlementFactor;
    if (forexGross != null &&
        forexGross > 1e-9 &&
        settlementGross != null &&
        settlementGross > 1e-9) {
      forexToSettlementFactor = settlementGross / forexGross;
      fxRate ??= forexGross / settlementGross;
    } else if (fxRate != null &&
        fxRate > 1e-9 &&
        forexCurrency != null &&
        forexCurrency != settlementCurrency) {
      if (pairLeft == settlementCurrency && pairRight == forexCurrency) {
        // e.g. 1 EUR = 1.0850 USD -> 1 USD = (1 / 1.0850) EUR
        forexToSettlementFactor = 1.0 / fxRate;
      } else if (pairLeft == forexCurrency && pairRight == settlementCurrency) {
        // e.g. 1 USD = 0.8950 CHF -> 1 USD = 0.8950 CHF
        forexToSettlementFactor = fxRate;
      } else if (forexGross != null &&
          forexGross > 1e-9 &&
          settlementTotalHint != null &&
          settlementTotalHint > 1e-9) {
        // Disambiguate unlabeled FX rate direction against settlement total
        // (handles both USD/CHF 0.8950 direct quotes and EUR/USD 1.0850 indirect quotes).
        final mulCandidate = forexGross * fxRate;
        final divCandidate = forexGross / fxRate;
        final mulRelErr = (mulCandidate - settlementTotalHint).abs() / settlementTotalHint;
        final divRelErr = (divCandidate - settlementTotalHint).abs() / settlementTotalHint;
        forexToSettlementFactor = mulRelErr < divRelErr ? fxRate : (1.0 / fxRate);
      } else {
        forexToSettlementFactor = settlementCurrency == 'EUR' ? (1.0 / fxRate) : fxRate;
      }
      if (settlementGross == null && forexGross != null) {
        settlementGross = forexGross * forexToSettlementFactor;
      } else if (forexGross == null &&
          settlementGross != null &&
          forexToSettlementFactor > 1e-9) {
        forexGross = settlementGross / forexToSettlementFactor;
      }
    }

    return ExtractedFxDetails(
      fxRate: fxRate,
      forexCurrencyCode: forexCurrency,
      forexGrossAmount: forexGross,
      settlementGrossAmount: settlementGross,
      forexToSettlementFactor: forexToSettlementFactor,
    );
  }

  static double? _peekSettlementNetTotal(
    String normalized, {
    required BrokerNumberStyle style,
    required String settlementCurrency,
    required List<RegExp> totalRegexes,
  }) {
    final lines = normalized.split('\n');
    for (final rx in totalRegexes) {
      for (final rawLine in lines) {
        if (isBoilerplateLine(rawLine)) continue;
        for (final m in rx.allMatches(rawLine)) {
          final raw = m.group(1);
          if (raw == null) continue;
          final lineCurr = currencyNearMatch(rawLine, m);
          if (lineCurr != null && lineCurr != settlementCurrency) continue;
          final v = parseLocalizedNumber(raw, style: style, preferTripleDigitThousands: false);
          if (v != null && v > 0) return v;
        }
      }
    }
    return null;
  }

  static double extractTotalAmount(
    String normalized, {
    required BrokerNumberStyle style,
    required ParsedBrokerMode mode,
    required double shares,
    required double unitPrice,
    required double fees,
    required double taxes,
    required String settlementCurrency,
    List<RegExp>? totalRegexes,
    List<RegExp>? grossRegexes,
    ExtractedFxDetails? fxDetails,
  }) {
    final lines = normalized.split('\n');
    double? matchPatterns(List<RegExp> patterns, {required bool isGross}) {
      for (final rx in patterns) {
        for (final rawLine in lines) {
          if (isBoilerplateLine(rawLine)) continue;
          for (final m in rx.allMatches(rawLine)) {
            final raw = m.group(1);
            if (raw == null) continue;
            final lineCurr = currencyNearMatch(rawLine, m);
            if (!isGross &&
                lineCurr != null &&
                lineCurr != settlementCurrency &&
                fxDetails?.forexCurrencyCode == lineCurr) {
              continue;
            }
            if (style != BrokerNumberStyle.unknown) {
              final v = parseLocalizedNumber(raw, style: style, preferTripleDigitThousands: false);
              if (v != null && v > 0) return v;
            } else {
              final asDecimal = parseLocalizedNumber(
                raw,
                style: style,
                preferTripleDigitThousands: false,
              );
              final asThousands = parseLocalizedNumber(
                raw,
                style: style,
                preferTripleDigitThousands: true,
              );
              if (asDecimal != null &&
                  asThousands != null &&
                  (asDecimal - asThousands).abs() > 1e-9 &&
                  shares > 0 &&
                  unitPrice > 0) {
                final gross = shares * unitPrice;
                final expected = isGross
                    ? gross
                    : (mode == ParsedBrokerMode.buy
                        ? gross + fees + taxes
                        : (gross - fees - taxes > 0 ? gross - fees - taxes : gross));
                final errDec = (asDecimal - expected).abs();
                final errThou = (asThousands - expected).abs();
                final chosen = errThou < errDec ? asThousands : asDecimal;
                if (chosen > 0) return chosen;
              }
              if (asDecimal != null && asDecimal > 0) return asDecimal;
            }
          }
        }
      }
      return null;
    }

    final netTotal = matchPatterns(totalRegexes ?? defaultTotalRegexes, isGross: false);
    if (netTotal != null) return netTotal;

    final settlementGross = fxDetails?.settlementGrossAmount ??
        matchPatterns(grossRegexes ?? defaultGrossTotalRegexes, isGross: true);
    if (settlementGross != null) {
      return mode == ParsedBrokerMode.buy
          ? settlementGross + fees + taxes
          : (settlementGross - fees - taxes).clamp(0.0, double.infinity);
    }
    return 0.0;
  }

  static String? extractSecurityNameHint(String normalized, String? isin) {
    if (isin == null) return null;
    final lines = normalized
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final idx = lines.indexWhere((l) => l.contains(isin));
    if (idx < 0) return null;

    final isinLine = lines[idx];
    final beforeIsin = isinLine
        .substring(0, isinLine.indexOf(isin))
        .replaceAll(RegExp(r'\b(?:isin|wkn)\b[:\s-]*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\(\[\|:\-–—]+$'), '')
        .trim();
    if (beforeIsin.length > 3 &&
        beforeIsin.length < 80 &&
        !_looksLikeFieldHeader(beforeIsin)) {
      return beforeIsin;
    }

    if (idx > 0 &&
        lines[idx - 1].length > 3 &&
        lines[idx - 1].length < 80 &&
        !_looksLikeFieldHeader(lines[idx - 1])) {
      return lines[idx - 1];
    }
    return null;
  }

  static bool _looksLikeFieldHeader(String line) {
    return RegExp(
      r'^(?:isin|wkn|datum|date|auftrag|order|wertpapierabrechnung|abrechnung|avis|kauf|verkauf|achat|vente|buy|sell|dividende|dividend)\b[:\s-]*$',
      caseSensitive: false,
    ).hasMatch(line);
  }

  /// Splits a multi-order statement into strictly non-overlapping chunks anchored
  /// on distinct valid ISO 6166 ISIN orders (including repeated orders for the same ISIN).
  static List<String> splitMultiOrderBlocks(String normalized) {
    final isinMatches = findValidIsinMatches(normalized);
    if (isinMatches.length <= 1) return [normalized];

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
          between.contains('\n\n') || quantFieldLinePattern.hasMatch(between);
      if (sameIsin && !hasSeparation) {
        continue;
      }
      anchors.add(m);
    }

    if (anchors.length <= 1) return [normalized];

    final boundaries = <int>[0];
    for (int i = 0; i + 1 < anchors.length; i++) {
      boundaries.add(_findOrderSplitOffset(normalized, anchors[i].end, anchors[i + 1].start));
    }
    boundaries.add(normalized.length);

    return [
      for (int i = 0; i < anchors.length; i++)
        normalized.substring(boundaries[i], boundaries[i + 1]),
    ];
  }

  static int _findOrderSplitOffset(String text, int prevEnd, int nextStart) {
    if (nextStart <= prevEnd) return nextStart;

    final blankLine = text.lastIndexOf('\n\n', nextStart);
    if (blankLine >= prevEnd) {
      return blankLine + 2;
    }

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
      if (quantFieldLinePattern.hasMatch(line)) {
        splitPos = lineEnd < text.length ? lineEnd + 1 : lineEnd;
      }
      if (nl < 0 || nl >= nextLineStart) break;
      cursor = nl + 1;
    }
    return splitPos;
  }

  /// Parses a single statement chunk using optional broker-specific overrides layered
  /// on top of the battle-tested generic extractors.
  static ParsedBrokerTransaction parseSingleChunk(
    String normalized, {
    required String brokerName,
    String? brokerProfileId,
    DateTime? fallbackDate,
    BrokerNumberStyle? defaultNumberStyleBias,
    String fallbackCurrency = 'EUR',
    bool preferMonthDayYear = false,
    List<RegExp>? priorityDateLabelRegexes,
    List<RegExp>? shareRegexes,
    List<RegExp>? priceRegexes,
    List<RegExp>? feeSummaryRegexes,
    List<RegExp>? feeRegexes,
    List<RegExp>? taxSummaryRegexes,
    List<RegExp>? taxRegexes,
    List<RegExp>? totalRegexes,
    List<RegExp>? grossRegexes,
    ParsedBrokerMode? modeOverride,
    double? sharesOverride,
    double? unitPriceOverride,
    double? feesOverride,
    double? taxesOverride,
    double? totalOverride,
    String? currencyOverride,
    String? isinOverride,
    String? securityNameOverride,
    DateTime? dateOverride,
    ExtractedFxDetails? fxOverride,
  }) {
    final mode = modeOverride ?? detectMode(normalized);
    final isin = isinOverride ?? findValidIsinMatches(normalized).firstOrNull?.group(1);

    final extractedDate = dateOverride ??
        extractDate(
          normalized,
          priorityLabelRegexes: priorityDateLabelRegexes,
          preferMonthDayYear: preferMonthDayYear,
        );
    final dateDetected = extractedDate != null || fallbackDate != null;
    final date = extractedDate ?? fallbackDate ?? DateTime.now();

    final effectiveTotalRegexes = totalRegexes ?? defaultTotalRegexes;
    final effectivePriceRegexes = priceRegexes ?? defaultPriceRegexes;
    final effectiveFeeSummaryRegexes = feeSummaryRegexes ?? defaultFeeSummaryRegexes;
    final effectiveFeeRegexes = feeRegexes ?? defaultFeeRegexes;
    final effectiveTaxSummaryRegexes = taxSummaryRegexes ?? defaultTaxSummaryRegexes;
    final effectiveTaxRegexes = taxRegexes ?? defaultTaxRegexes;
    final effectiveGrossRegexes = grossRegexes ?? defaultGrossTotalRegexes;
    final effectiveShareRegexes = shareRegexes ?? defaultShareRegexes;

    final currency = currencyOverride ??
        extractCurrency(
          normalized,
          totalRegexes: effectiveTotalRegexes,
          priceRegexes: effectivePriceRegexes,
          feeSummaryRegexes: effectiveFeeSummaryRegexes,
          feeRegexes: effectiveFeeRegexes,
          taxSummaryRegexes: effectiveTaxSummaryRegexes,
          taxRegexes: effectiveTaxRegexes,
          fallbackCurrency: fallbackCurrency,
        );

    final numberStyle = detectNumberStyle(normalized, defaultBias: defaultNumberStyleBias);

    final shares = sharesOverride ??
        extractLabeledNumber(
          normalized,
          effectiveShareRegexes,
          style: numberStyle,
          preferTripleDigitThousands: false,
        ) ??
        0.0;

    final priceExtracted = unitPriceOverride == null
        ? extractLabeledAmount(
            normalized,
            effectivePriceRegexes,
            style: numberStyle,
            preferTripleDigitThousands: false,
          )
        : null;

    final totalHint = totalOverride ??
        _peekSettlementNetTotal(
          normalized,
          style: numberStyle,
          settlementCurrency: currency,
          totalRegexes: effectiveTotalRegexes,
        );

    final fx = fxOverride ??
        extractFxDetails(
          normalized,
          style: numberStyle,
          settlementCurrency: currency,
          grossRegexes: effectiveGrossRegexes,
          priceAmount: priceExtracted,
          shares: shares,
          settlementTotalHint: totalHint,
        );

    double unitPrice = unitPriceOverride ?? (priceExtracted?.value ?? 0.0);
    // Keep unitPrice strictly denominated in settlement `currency` when the extracted
    // price was quoted in `forexCurrencyCode` and FX conversion is known.
    if (unitPriceOverride == null &&
        priceExtracted != null &&
        priceExtracted.currencyCode != null &&
        priceExtracted.currencyCode != currency) {
      if (fx.forexToSettlementFactor != null && fx.forexToSettlementFactor! > 0) {
        unitPrice = priceExtracted.value * fx.forexToSettlementFactor!;
      } else if (fx.settlementGrossAmount != null &&
          fx.settlementGrossAmount! > 0 &&
          shares > 0) {
        unitPrice = fx.settlementGrossAmount! / shares;
      }
    }

    final fees = feesOverride ??
        extractSummedLabeledNumbers(
          normalized,
          itemRegexes: effectiveFeeRegexes,
          summaryRegexes: effectiveFeeSummaryRegexes,
          style: numberStyle,
          settlementCurrency: currency,
          forexCurrencyCode: fx.forexCurrencyCode,
          forexToSettlementFactor: fx.forexToSettlementFactor,
        );

    final taxes = taxesOverride ??
        extractSummedLabeledNumbers(
          normalized,
          itemRegexes: effectiveTaxRegexes,
          summaryRegexes: effectiveTaxSummaryRegexes,
          style: numberStyle,
          settlementCurrency: currency,
          forexCurrencyCode: fx.forexCurrencyCode,
          forexToSettlementFactor: fx.forexToSettlementFactor,
        );

    double total = totalOverride ??
        extractTotalAmount(
          normalized,
          style: numberStyle,
          mode: mode,
          shares: shares,
          unitPrice: unitPrice,
          fees: fees,
          taxes: taxes,
          settlementCurrency: currency,
          totalRegexes: effectiveTotalRegexes,
          grossRegexes: effectiveGrossRegexes,
          fxDetails: fx,
        );

    if (total <= 0 && shares > 0 && unitPrice > 0) {
      final gross = shares * unitPrice;
      total = mode == ParsedBrokerMode.buy
          ? gross + fees + taxes
          : (gross - fees - taxes).clamp(0.0, double.infinity);
    }

    double? grossAmount = fx.settlementGrossAmount;
    if (grossAmount == null && total > 0) {
      if (mode == ParsedBrokerMode.buy && (fees > 0 || taxes > 0)) {
        final derived = total - fees - taxes;
        if (derived > 0) grossAmount = derived;
      } else if (mode != ParsedBrokerMode.buy && (fees > 0 || taxes > 0)) {
        grossAmount = total + fees + taxes;
      }
    }

    if (unitPrice <= 0 &&
        shares > 0 &&
        grossAmount != null &&
        grossAmount > 0 &&
        mode != ParsedBrokerMode.dividend) {
      unitPrice = grossAmount / shares;
    }

    final nameHint = securityNameOverride ?? extractSecurityNameHint(normalized, isin);

    return ParsedBrokerTransaction(
      brokerName: brokerName,
      brokerProfileId: brokerProfileId,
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
      grossAmount: grossAmount,
      fxRate: fx.fxRate,
      forexCurrencyCode: fx.forexCurrencyCode,
      forexGrossAmount: fx.forexGrossAmount,
      rawExcerpt: normalized.length > 400 ? '${normalized.substring(0, 400)}...' : normalized,
    );
  }
}
