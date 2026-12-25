import 'dart:collection';
import 'dart:typed_data';
import 'plan_and_taxonomy_models.dart';
import 'portfolio_scale_and_format.dart';
import 'security_models.dart';
import 'transaction_models.dart';

/// Root document corresponding to `<client>` in Portfolio Performance XML.
class PortfolioClient {
  static const List<String> defaultXmlSectionOrder = [
    'version',
    'baseCurrency',
    'securities',
    'watchlists',
    'accounts',
    'portfolios',
    'plans',
    'taxonomies',
    'dashboards',
    'properties',
    'settings',
  ];

  int version;
  String baseCurrency;
  final List<Security> securities;
  final List<Watchlist> watchlists;
  final List<Account> accounts;
  final List<Portfolio> portfolios;
  final List<InvestmentPlan> plans;
  final List<Taxonomy> taxonomies;
  final Map<String, String> properties;
  final Map<String, Map<DateTime, double>> _exchangeRates; // "USD/EUR" -> date -> rate

  /// Read-only unmodifiable view of stored exchange rates (`"USD/EUR" -> date -> rate`).
  /// All mutations must go through [setExchangeRate], [setExchangeRateSeries],
  /// [mergeExchangeRates], [removeExchangeRatePair], or [clearExchangeRates] so
  /// [_fxSortedCache] is always invalidated.
  Map<String, Map<DateTime, double>> get exchangeRates =>
      Map<String, Map<DateTime, double>>.unmodifiable({
        for (final entry in _exchangeRates.entries)
          entry.key: UnmodifiableMapView<DateTime, double>(entry.value),
      });

  /// Original root child element order captured from XML decode so re-encoding
  /// preserves Portfolio Performance Desktop's exact section layout.
  final List<String> xmlSectionOrder;

  /// Preserved raw XML snippets for desktop-only sections (dashboards, settings, etc.)
  /// to guarantee lossless round-trip compatibility with Portfolio Performance Desktop.
  final Map<String, String> preservedSections;

  /// Preserved raw Protobuf (tag + payload) field chunks for desktop-only PClient fields
  /// (dashboards, settings, custom attributes, etc.) so PPPBV1 round-trips are 100% lossless.
  final List<Uint8List> preservedProtobufFields;

  /// Transient in-memory carried-over FIFO lots keyed by `PortfolioTransaction.uuid`
  /// for `transferIn` transactions inside a single-portfolio filtered view.
  /// Sendable across Dart Isolates; never serialized to XML or Protobuf.
  final Map<String, List<TransferredFifoLot>> transientTransferFifoLots;

  /// Lazily maintained sorted dayKey -> rate index for O(log N) FX lookups.
  /// Guaranteed consistent with [_exchangeRates] because all mutations go through
  /// controlled methods that invalidate the affected pair.
  final Map<String, List<(int, double)>> _fxSortedCache = {};

  /// Sets an exchange rate on [date] and immediately invalidates the sorted FX cache for [pair].
  /// Non-positive or non-finite rates are rejected to prevent division-by-zero / NaN corruption.
  void setExchangeRate(String pair, DateTime date, double rate) {
    if (!rate.isFinite || rate <= 0) return;
    final day = DateTime(date.year, date.month, date.day);
    _exchangeRates.putIfAbsent(pair, () => {})[day] = rate;
    _fxSortedCache.remove(pair);
  }

  /// Replaces or merges a full FX [rates] series for [pair] and invalidates its sorted cache.
  /// Non-positive or non-finite rates are skipped.
  void setExchangeRateSeries(
    String pair,
    Map<DateTime, double> rates, {
    bool overwriteExisting = true,
  }) {
    final target = overwriteExisting ? <DateTime, double>{} : _exchangeRates.putIfAbsent(pair, () => {});
    for (final entry in rates.entries) {
      if (!entry.value.isFinite || entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      if (overwriteExisting) {
        target[day] = entry.value;
      } else {
        target.putIfAbsent(day, () => entry.value);
      }
    }
    if (overwriteExisting) {
      if (target.isEmpty) {
        _exchangeRates.remove(pair);
      } else {
        _exchangeRates[pair] = target;
      }
    }
    _fxSortedCache.remove(pair);
  }

  /// Merges multiple FX pair series into [_exchangeRates] and invalidates affected caches.
  void mergeExchangeRates(
    Map<String, Map<DateTime, double>> rates, {
    bool overwriteExisting = true,
  }) {
    for (final entry in rates.entries) {
      setExchangeRateSeries(
        entry.key,
        entry.value,
        overwriteExisting: overwriteExisting,
      );
    }
  }

  void removeExchangeRatePair(String pair) {
    _exchangeRates.remove(pair);
    _fxSortedCache.remove(pair);
  }

  void clearExchangeRates() {
    _exchangeRates.clear();
    _fxSortedCache.clear();
  }

  void invalidateFxCache([String? pair]) {
    if (pair == null) {
      _fxSortedCache.clear();
    } else {
      _fxSortedCache.remove(pair);
    }
  }

  PortfolioClient({
    this.version = 66,
    this.baseCurrency = 'EUR',
    List<Security>? securities,
    List<Watchlist>? watchlists,
    List<Account>? accounts,
    List<Portfolio>? portfolios,
    List<InvestmentPlan>? plans,
    List<Taxonomy>? taxonomies,
    Map<String, String>? properties,
    Map<String, Map<DateTime, double>>? exchangeRates,
    List<String>? xmlSectionOrder,
    Map<String, String>? preservedSections,
    List<Uint8List>? preservedProtobufFields,
    Map<String, List<TransferredFifoLot>>? transientTransferFifoLots,
  })  : securities = securities ?? [],
        watchlists = watchlists ?? [],
        accounts = accounts ?? [],
        portfolios = portfolios ?? [],
        plans = plans ?? [],
        taxonomies = taxonomies ?? [],
        properties = properties ?? {},
        _exchangeRates = {
          if (exchangeRates != null)
            for (final entry in exchangeRates.entries)
              entry.key: {
                for (final pt in entry.value.entries)
                  if (pt.value.isFinite && pt.value > 0)
                    DateTime(pt.key.year, pt.key.month, pt.key.day): pt.value,
              },
        },
        xmlSectionOrder = xmlSectionOrder ?? [],
        preservedSections = preservedSections ?? {},
        preservedProtobufFields = preservedProtobufFields ?? [],
        transientTransferFifoLots = transientTransferFifoLots ?? {};

  /// Returns format-specific desktop-only metadata categories that cannot be
  /// represented natively when converting between XML and Protobuf formats.
  List<String> getCrossFormatLossyFields({
    required PortfolioFileFormat fromFormat,
    required PortfolioFileFormat targetFormat,
  }) {
    if (fromFormat.isProtobuf == targetFormat.isProtobuf) {
      return const [];
    }
    final lost = <String>[];
    if (!fromFormat.isProtobuf && targetFormat.isProtobuf) {
      // XML -> Protobuf: raw XML desktop sections & entity-level XML children
      for (final section in preservedSections.keys) {
        lost.add('<$section>');
      }
      if (securities.any(
        (s) =>
            s.preservedChildrenXml.isNotEmpty ||
            (s.latest?.preservedChildrenXml.isNotEmpty ?? false),
      )) {
        lost.add('security XML metadata');
      }
      if (securities.any(
        (s) => s.events.any((e) => e.preservedChildrenXml.isNotEmpty || e.xmlClass != null),
      )) {
        lost.add('security event XML metadata');
      }
      final hasEntityXmlFields = accounts.any(
            (a) =>
                a.preservedChildrenXml.isNotEmpty ||
                a.transactions.any(
                  (t) =>
                      t.preservedChildrenXml.isNotEmpty ||
                      (t.crossEntry?.preservedChildrenXml.isNotEmpty ?? false) ||
                      t.units.any((u) => u.preservedChildrenXml.isNotEmpty),
                ),
          ) ||
          portfolios.any(
            (p) =>
                p.preservedChildrenXml.isNotEmpty ||
                p.transactions.any(
                  (t) =>
                      t.preservedChildrenXml.isNotEmpty ||
                      (t.crossEntry?.preservedChildrenXml.isNotEmpty ?? false) ||
                      t.units.any((u) => u.preservedChildrenXml.isNotEmpty),
                ),
          ) ||
          watchlists.any((w) => w.preservedChildrenXml.isNotEmpty) ||
          plans.any((p) => p.preservedChildrenXml.isNotEmpty) ||
          taxonomies.any(
            (t) => t.preservedChildrenXml.isNotEmpty || _hasXmlFieldsInCls(t.root),
          );
      if (hasEntityXmlFields) {
        lost.add('XML entity metadata');
      }
    } else {
      // Protobuf -> XML: opaque Protobuf desktop fields on client and child models
      if (preservedProtobufFields.isNotEmpty) {
        lost.add('Protobuf desktop sections');
      }
      final hasEntityProtoFields = securities.any(
            (s) =>
                s.preservedProtobufFields.isNotEmpty ||
                (s.latest?.preservedProtobufFields.isNotEmpty ?? false) ||
                s.events.any((e) => e.preservedProtobufFields.isNotEmpty),
          ) ||
          accounts.any(
            (a) =>
                a.preservedProtobufFields.isNotEmpty ||
                a.transactions.any(
                  (t) =>
                      t.preservedProtobufFields.isNotEmpty ||
                      t.units.any((u) => u.preservedProtobufFields.isNotEmpty),
                ),
          ) ||
          portfolios.any(
            (p) =>
                p.preservedProtobufFields.isNotEmpty ||
                p.transactions.any(
                  (t) =>
                      t.preservedProtobufFields.isNotEmpty ||
                      t.units.any((u) => u.preservedProtobufFields.isNotEmpty),
                ),
          ) ||
          watchlists.any((w) => w.preservedProtobufFields.isNotEmpty) ||
          plans.any((p) => p.preservedProtobufFields.isNotEmpty) ||
          taxonomies.any((t) => t.preservedProtobufFields.isNotEmpty || _hasProtoFieldsInCls(t.root));
      if (hasEntityProtoFields) {
        lost.add('Protobuf entity metadata');
      }
    }
    return lost;
  }

  bool hasCrossFormatLossyFields({
    required PortfolioFileFormat fromFormat,
    required PortfolioFileFormat targetFormat,
  }) =>
      getCrossFormatLossyFields(fromFormat: fromFormat, targetFormat: targetFormat).isNotEmpty;

  static bool _hasProtoFieldsInCls(Classification cls, [Set<Classification>? visited]) {
    final seen = visited ?? Set<Classification>.identity();
    if (!seen.add(cls)) return false;
    if (cls.preservedProtobufFields.isNotEmpty) return true;
    if (cls.assignments.any((a) => a.preservedProtobufFields.isNotEmpty)) return true;
    return cls.children.any((c) => _hasProtoFieldsInCls(c, seen));
  }

  static bool _hasXmlFieldsInCls(Classification cls, [Set<Classification>? visited]) {
    final seen = visited ?? Set<Classification>.identity();
    if (!seen.add(cls)) return false;
    if (cls.preservedChildrenXml.isNotEmpty) return true;
    if (cls.assignments.any((a) => a.preservedChildrenXml.isNotEmpty)) return true;
    return cls.children.any((c) => _hasXmlFieldsInCls(c, seen));
  }

  Security? findSecurityByUuid(String? uuid) {
    if (uuid == null) return null;
    for (final s in securities) {
      if (s.uuid == uuid) return s;
    }
    return null;
  }

  Account? findAccountByUuid(String? uuid) {
    if (uuid == null) return null;
    for (final a in accounts) {
      if (a.uuid == uuid) return a;
    }
    return null;
  }

  Portfolio? findPortfolioByUuid(String? uuid) {
    if (uuid == null) return null;
    for (final p in portfolios) {
      if (p.uuid == uuid) return p;
    }
    return null;
  }

  /// Minor-unit currency codes mapped to `(majorIsoCode, minorUnitsPerMajor)`.
  /// Case-sensitive keys are checked BEFORE uppercasing so `GBp` (pence) is never
  /// conflated with `GBP` (pounds).
  static const Map<String, (String major, double divisor)> minorUnitCurrencies = {
    'GBp': ('GBP', 100.0),
    'GBX': ('GBP', 100.0),
    'GBx': ('GBP', 100.0),
    'ZAc': ('ZAR', 100.0),
    'ZAC': ('ZAR', 100.0),
    'ZAx': ('ZAR', 100.0),
    'ZAX': ('ZAR', 100.0),
    'ILA': ('ILS', 100.0),
    'ILa': ('ILS', 100.0),
    'ILX': ('ILS', 100.0),
    'ILx': ('ILS', 100.0),
    'USc': ('USD', 100.0),
    'USX': ('USD', 100.0),
    'USx': ('USD', 100.0),
    'EUc': ('EUR', 100.0),
    'EUX': ('EUR', 100.0),
    'EUx': ('EUR', 100.0),
  };

  /// Normalizes a currency code without destroying case-sensitive minor-unit
  /// codes (`GBp`, `GBx`, `ZAc`, `USc`, `EUc`, `ILa`, etc.).
  static String normalizeCurrencyCode(String raw, {String fallback = ''}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return fallback;
    if (minorUnitCurrencies.containsKey(trimmed)) return trimmed;
    return trimmed.toUpperCase();
  }

  /// Resolves a currency code (potentially a minor-unit code such as `GBp`, `GBX`,
  /// `ZAc`, `ILA`, or `USc`) into its canonical uppercase major ISO code and the
  /// number of units per 1 major unit (`100.0` for minor units, `1.0` for major units).
  static ({String major, double divisor}) resolveCurrencyUnit(String currencyCode) {
    final trimmed = currencyCode.trim();
    if (trimmed.isEmpty) return (major: '', divisor: 1.0);
    final exact = minorUnitCurrencies[trimmed];
    if (exact != null) return (major: exact.$1, divisor: exact.$2);
    final upper = trimmed.toUpperCase();
    // Safe for uppercase minor codes (GBX, ZAC, ILA, USX, etc.) because major
    // ISO codes like GBP/USD/EUR/ZAR/ILS are never keys in minorUnitCurrencies.
    final upperMinor = minorUnitCurrencies[upper];
    if (upperMinor != null) return (major: upperMinor.$1, divisor: upperMinor.$2);
    return (major: upper, divisor: 1.0);
  }

  /// Returns `true` when [a] and [b] represent the exact same currency and unit scale
  /// (e.g. `GBp` and `GBX` match; `GBp` and `GBP` do NOT match).
  static bool isSameCurrencyUnit(String a, String b) {
    final ua = resolveCurrencyUnit(a);
    final ub = resolveCurrencyUnit(b);
    return ua.major == ub.major && ua.divisor == ub.divisor;
  }

  /// Convert [amount] from [fromCurrency] to [toCurrency] on [date].
  double convertCurrency(double amount, String fromCurrency, String toCurrency, DateTime date) {
    final fTrim = fromCurrency.trim();
    final tTrim = toCurrency.trim();
    if (fTrim.isEmpty || tTrim.isEmpty || fTrim == tTrim) {
      return amount;
    }
    final rate = getExchangeRate(fTrim, tTrim, date);
    return amount * rate;
  }

  double getExchangeRate(String fromCurrency, String toCurrency, DateTime date) {
    return getExchangeRateInfo(fromCurrency, toCurrency, date).rate;
  }

  /// Returns both the exchange rate and whether a static hardcoded fallback was used
  /// (so the UI can explicitly warn the user when live/cached FX rates are missing).
  ///
  /// Handles minor-unit currencies (`GBp`, `GBX`, `ZAc`, `ILA`, `USc`, etc.),
  /// direct/inverse stored pairs, and multi-hop cross-pair triangulation over
  /// [exchangeRates] before falling back to static approximations.
  ({double rate, bool isFallback}) getExchangeRateInfo(
    String fromCurrency,
    String toCurrency,
    DateTime date,
  ) {
    final fromUnit = resolveCurrencyUnit(fromCurrency);
    final toUnit = resolveCurrencyUnit(toCurrency);
    if (fromUnit.major.isEmpty || toUnit.major.isEmpty) {
      return (rate: 1.0, isFallback: false);
    }

    final from = fromUnit.major;
    final to = toUnit.major;
    final unitScale = toUnit.divisor / fromUnit.divisor;
    if (from == to) return (rate: unitScale, isFallback: false);

    // 1. Direct or inverse pair in stored exchangeRates
    ({double rate, bool isFutureBackfill})? backfilledCandidate;
    final directOrInv = _lookupDirectOrInverse(from, to, date);
    if (directOrInv != null) {
      if (!directOrInv.isFutureBackfill) {
        return (rate: directOrInv.rate * unitScale, isFallback: false);
      }
      backfilledCandidate = directOrInv;
    }

    // 2. Cross-pair triangulation over stored exchangeRates
    if (_exchangeRates.isNotEmpty) {
      // Fast 2-hop check through major liquidity pivots (EUR, USD, GBP, CHF)
      const pivots = ['EUR', 'USD', 'GBP', 'CHF'];
      for (final pivot in pivots) {
        if (pivot == from || pivot == to) continue;
        final leg1 = _lookupDirectOrInverse(from, pivot, date);
        if (leg1 == null) continue;
        final leg2 = _lookupDirectOrInverse(pivot, to, date);
        if (leg2 != null) {
          final isBackfilled = leg1.isFutureBackfill || leg2.isFutureBackfill;
          if (!isBackfilled) {
            return (rate: leg1.rate * leg2.rate * unitScale, isFallback: false);
          }
          backfilledCandidate ??= (
            rate: leg1.rate * leg2.rate,
            isFutureBackfill: true,
          );
        }
      }

      // General BFS triangulation (up to 4 hops) for any connected currency graph
      final triangulatedExact = _triangulateRate(from, to, date, allowFutureBackfill: false);
      if (triangulatedExact != null) {
        return (rate: triangulatedExact.rate * unitScale, isFallback: false);
      }
      if (backfilledCandidate == null) {
        final triangulatedBackfilled =
            _triangulateRate(from, to, date, allowFutureBackfill: true);
        if (triangulatedBackfilled != null) {
          backfilledCandidate = triangulatedBackfilled;
        }
      }
    }

    // If a stored series exists but [date] predates all stored rates, return the
    // earliest stored rate while explicitly flagging `isFallback: true` so the UI
    // warns the user instead of silently presenting a future rate as historical truth.
    if (backfilledCandidate != null) {
      return (rate: backfilledCandidate.rate * unitScale, isFallback: true);
    }

    // 3. Offline static approximations when no live/cached rate series can reach the pair
    const eurPerUnit = <String, double>{
      'EUR': 1.0,
      'USD': 0.92,
      'GBP': 1.18,
      'CHF': 1.06,
      'JPY': 0.0061,
      'CAD': 0.65,
      'AUD': 0.59,
      'NZD': 0.54,
      'SEK': 0.087,
      'NOK': 0.085,
      'DKK': 0.134,
      'PLN': 0.233,
      'CZK': 0.040,
      'HUF': 0.0025,
      'RON': 0.20,
      'BGN': 0.511,
      'ISK': 0.0067,
      'HKD': 0.118,
      'SGD': 0.69,
      'CNY': 0.127,
      'CNH': 0.127,
      'TWD': 0.0285,
      'KRW': 0.00066,
      'INR': 0.0108,
      'ZAR': 0.050,
      'ILS': 0.25,
      'BRL': 0.16,
      'MXN': 0.046,
      'TRY': 0.026,
      'IDR': 0.000058,
      'MYR': 0.21,
      'PHP': 0.016,
      'THB': 0.027,
      'AED': 0.25,
      'SAR': 0.245,
      'CLP': 0.00095,
      'COP': 0.00022,
      'PEN': 0.245,
      'KWD': 3.00,
      'QAR': 0.253,
    };
    final fromEur = eurPerUnit[from];
    final toEur = eurPerUnit[to];
    if (fromEur != null && toEur != null) {
      return (rate: (fromEur / toEur) * unitScale, isFallback: true);
    }
    return (rate: 1.0 * unitScale, isFallback: true);
  }

  ({double rate, bool isFutureBackfill})? _lookupDirectOrInverse(
    String from,
    String to,
    DateTime date,
  ) {
    final directKey = '$from/$to';
    final direct = _lookupRate(directKey, _exchangeRates[directKey], date);
    if (direct != null && direct.rate > 0 && !direct.isFutureBackfill) {
      return direct;
    }

    final inverseKey = '$to/$from';
    final inverse = _lookupRate(inverseKey, _exchangeRates[inverseKey], date);
    if (inverse != null && inverse.rate > 0 && !inverse.isFutureBackfill) {
      return (rate: 1.0 / inverse.rate, isFutureBackfill: false);
    }

    if (direct != null && direct.rate > 0) return direct;
    if (inverse != null && inverse.rate > 0) {
      return (rate: 1.0 / inverse.rate, isFutureBackfill: inverse.isFutureBackfill);
    }

    return null;
  }

  ({double rate, bool isFutureBackfill})? _triangulateRate(
    String from,
    String to,
    DateTime date, {
    int maxHops = 4,
    bool allowFutureBackfill = true,
  }) {
    final adj =
        <String, List<({String neighbor, String pairKey, bool inverted, double majorScale})>>{};
    for (final entry in _exchangeRates.entries) {
      if (entry.value.isEmpty) continue;
      final sep = entry.key.indexOf('/');
      if (sep <= 0 || sep >= entry.key.length - 1) continue;
      final unitA = resolveCurrencyUnit(entry.key.substring(0, sep));
      final unitB = resolveCurrencyUnit(entry.key.substring(sep + 1));
      final a = unitA.major;
      final b = unitB.major;
      if (a.isEmpty || b.isEmpty || a == b) continue;
      // 1 unit of rawA = rawRate units of rawB  =>  1 aMajor = rawRate * (aDiv / bDiv) bMajor
      final majorScale = unitA.divisor / unitB.divisor;
      adj.putIfAbsent(a, () => []).add((
        neighbor: b,
        pairKey: entry.key,
        inverted: false,
        majorScale: majorScale,
      ));
      adj.putIfAbsent(b, () => []).add((
        neighbor: a,
        pairKey: entry.key,
        inverted: true,
        majorScale: majorScale,
      ));
    }
    if (!adj.containsKey(from) || !adj.containsKey(to)) return null;

    final visited = <String>{from};
    final queue = Queue<({String node, double rate, int depth, bool backfilled})>()
      ..add((node: from, rate: 1.0, depth: 0, backfilled: false));

    while (queue.isNotEmpty) {
      final cur = queue.removeFirst();
      if (cur.depth >= maxHops) continue;
      final edges = adj[cur.node];
      if (edges == null) continue;
      for (final edge in edges) {
        if (visited.contains(edge.neighbor)) continue;
        final lookup = _lookupRate(edge.pairKey, _exchangeRates[edge.pairKey], date);
        if (lookup == null || lookup.rate <= 0) continue;
        if (!allowFutureBackfill && lookup.isFutureBackfill) continue;
        final majorRate = lookup.rate * edge.majorScale;
        final edgeFactor = edge.inverted ? (1.0 / majorRate) : majorRate;
        final nextRate = cur.rate * edgeFactor;
        final nextBackfilled = cur.backfilled || lookup.isFutureBackfill;
        if (edge.neighbor == to) {
          return (rate: nextRate, isFutureBackfill: nextBackfilled);
        }
        visited.add(edge.neighbor);
        queue.add((
          node: edge.neighbor,
          rate: nextRate,
          depth: cur.depth + 1,
          backfilled: nextBackfilled,
        ));
      }
    }
    return null;
  }

  ({double rate, bool isFutureBackfill})? _lookupRate(
    String key,
    Map<DateTime, double>? series,
    DateTime date,
  ) {
    if (series == null || series.isEmpty) return null;
    final target = DateTime(date.year, date.month, date.day);
    final exact = series[target];
    if (exact != null) return (rate: exact, isFutureBackfill: false);

    final sorted = _fxSortedCache.putIfAbsent(key, () {
      return [
        for (final e in series.entries) (_dayKeyOf(e.key), e.value),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
    });

    final targetKey = _dayKeyOf(target);
    // O(log N) upper-bound binary search for latest entry <= targetKey
    int lo = 0;
    int hi = sorted.length - 1;
    int bestIdx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (sorted[mid].$1 <= targetKey) {
        bestIdx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (bestIdx >= 0) {
      return (rate: sorted[bestIdx].$2, isFutureBackfill: false);
    }
    return (rate: sorted.first.$2, isFutureBackfill: true);
  }

  static int _dayKeyOf(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
}

