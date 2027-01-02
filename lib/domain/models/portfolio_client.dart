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

  /// Lazily built currency-graph adjacency list for O(1) reuse in [_triangulateRate].
  Map<String, List<({String neighbor, String pairKey, bool inverted, double majorScale})>>?
      _fxGraphCache;

  /// Bounded per-day resolved FX rate cache keyed by `(fromMajor, toMajor, dayKey)`.
  /// Invalidated whenever any FX rate is added, modified, or removed.
  final Map<(String, String, int), ({double rate, bool isFallback})> _fxResolvedDayCache = {};
  static const int _maxFxResolvedCacheEntries = 65536;

  void _invalidateFxDerivedCaches() {
    _fxGraphCache = null;
    _fxResolvedDayCache.clear();
  }

  /// Normalizes an FX pair key (e.g. `" usd / eur "` -> `"USD/EUR"`) while
  /// preserving case-sensitive minor-unit codes (`"GBp/EUR"`, `"EUR/GBp"`).
  static String normalizeFxPairKey(String pair) {
    final trimmed = pair.trim();
    final sep = trimmed.indexOf('/');
    if (sep <= 0 || sep >= trimmed.length - 1) return trimmed;
    final left = normalizeCurrencyCode(trimmed.substring(0, sep));
    final right = normalizeCurrencyCode(trimmed.substring(sep + 1));
    if (left.isEmpty || right.isEmpty) return trimmed;
    return '$left/$right';
  }

  /// Returns the normalized inverse pair key (`"A/B"` -> `"B/A"`), or `null`
  /// if [pair] is not a valid distinct currency pair.
  static String? inverseFxPairKey(String pair) {
    final normalized = normalizeFxPairKey(pair);
    final sep = normalized.indexOf('/');
    if (sep <= 0 || sep >= normalized.length - 1) return null;
    final left = normalized.substring(0, sep);
    final right = normalized.substring(sep + 1);
    if (left.isEmpty || right.isEmpty || left == right) return null;
    return '$right/$left';
  }

  /// Sets an exchange rate on [date] and immediately invalidates the sorted FX cache for [pair].
  /// Non-positive or non-finite rates are rejected to prevent division-by-zero / NaN corruption.
  /// If the inverse pair already holds an entry on the same [date], it is synchronized to
  /// `1 / rate` so stale inverse entries never shadow the freshly written rate.
  void setExchangeRate(String pair, DateTime date, double rate) {
    if (!rate.isFinite || rate <= 0) return;
    final key = normalizeFxPairKey(pair);
    final day = DateTime(date.year, date.month, date.day);
    _exchangeRates.putIfAbsent(key, () => {})[day] = rate;
    _fxSortedCache.remove(key);

    final invKey = inverseFxPairKey(key);
    final invSeries = invKey != null ? _exchangeRates[invKey] : null;
    if (invSeries != null && invSeries.containsKey(day)) {
      invSeries[day] = 1.0 / rate;
      _fxSortedCache.remove(invKey);
    }
    _invalidateFxDerivedCaches();
  }

  /// Merges [rates] into [pair], overwriting matching dates without discarding
  /// older dates, and synchronizes any same-day entries already present on the
  /// inverse pair key so direct and inverse series never disagree on the same day.
  void upsertExchangeRateSeries(String pair, Map<DateTime, double> rates) {
    if (rates.isEmpty) return;
    final key = normalizeFxPairKey(pair);
    Map<DateTime, double>? target = _exchangeRates[key];
    final invKey = inverseFxPairKey(key);
    final invSeries = invKey != null ? _exchangeRates[invKey] : null;
    bool updated = false;
    bool inverseUpdated = false;

    for (final entry in rates.entries) {
      if (!entry.value.isFinite || entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      target ??= _exchangeRates.putIfAbsent(key, () => {});
      target[day] = entry.value;
      updated = true;
      if (invSeries != null && invSeries.containsKey(day)) {
        invSeries[day] = 1.0 / entry.value;
        inverseUpdated = true;
      }
    }
    if (updated) _fxSortedCache.remove(key);
    if (inverseUpdated && invKey != null) _fxSortedCache.remove(invKey);
    if (updated || inverseUpdated) _invalidateFxDerivedCaches();
  }

  /// Replaces or merges a full FX [rates] series for [pair] and invalidates its sorted cache.
  /// Non-positive or non-finite rates are skipped.
  void setExchangeRateSeries(
    String pair,
    Map<DateTime, double> rates, {
    bool overwriteExisting = true,
  }) {
    final key = normalizeFxPairKey(pair);
    final invKey = inverseFxPairKey(key);
    final invSeries = invKey != null ? _exchangeRates[invKey] : null;
    final target =
        overwriteExisting ? <DateTime, double>{} : _exchangeRates.putIfAbsent(key, () => {});
    bool inverseUpdated = false;

    for (final entry in rates.entries) {
      if (!entry.value.isFinite || entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      if (overwriteExisting) {
        target[day] = entry.value;
        if (invSeries != null && invSeries.containsKey(day)) {
          invSeries[day] = 1.0 / entry.value;
          inverseUpdated = true;
        }
      } else {
        if (!target.containsKey(day) && (invSeries == null || !invSeries.containsKey(day))) {
          target[day] = entry.value;
        }
      }
    }
    if (overwriteExisting) {
      if (target.isEmpty) {
        _exchangeRates.remove(key);
      } else {
        _exchangeRates[key] = target;
      }
    } else if (target.isEmpty) {
      _exchangeRates.remove(key);
    }
    _fxSortedCache.remove(key);
    if (inverseUpdated && invKey != null) {
      _fxSortedCache.remove(invKey);
    }
    _invalidateFxDerivedCaches();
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
    final key = normalizeFxPairKey(pair);
    _exchangeRates.remove(key);
    _fxSortedCache.remove(key);
    _invalidateFxDerivedCaches();
  }

  void clearExchangeRates() {
    _exchangeRates.clear();
    _fxSortedCache.clear();
    _invalidateFxDerivedCaches();
  }

  void invalidateFxCache([String? pair]) {
    if (pair == null) {
      _fxSortedCache.clear();
    } else {
      _fxSortedCache.remove(normalizeFxPairKey(pair));
    }
    _invalidateFxDerivedCaches();
  }

  static Map<String, Map<DateTime, double>> _initExchangeRates(
    Map<String, Map<DateTime, double>>? exchangeRates,
  ) {
    if (exchangeRates == null || exchangeRates.isEmpty) return {};
    final normalized = <String, Map<DateTime, double>>{};
    for (final entry in exchangeRates.entries) {
      final key = normalizeFxPairKey(entry.key);
      final target = normalized.putIfAbsent(key, () => {});
      for (final pt in entry.value.entries) {
        if (pt.value.isFinite && pt.value > 0) {
          target[DateTime(pt.key.year, pt.key.month, pt.key.day)] = pt.value;
        }
      }
    }
    return normalized;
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
        _exchangeRates = _initExchangeRates(exchangeRates),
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

  static bool _hasProtoFieldsInCls(Classification cls) {
    final seen = Set<Classification>.identity();
    final stack = <Classification>[cls];
    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      if (!seen.add(cur)) continue;
      if (cur.preservedProtobufFields.isNotEmpty) return true;
      if (cur.assignments.any((a) => a.preservedProtobufFields.isNotEmpty)) return true;
      stack.addAll(cur.children);
    }
    return false;
  }

  static bool _hasXmlFieldsInCls(Classification cls) {
    final seen = Set<Classification>.identity();
    final stack = <Classification>[cls];
    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      if (!seen.add(cur)) continue;
      if (cur.preservedChildrenXml.isNotEmpty) return true;
      if (cur.assignments.any((a) => a.preservedChildrenXml.isNotEmpty)) return true;
      stack.addAll(cur.children);
    }
    return false;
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

  Taxonomy? findTaxonomyById(String? id) {
    if (id == null) return null;
    for (final t in taxonomies) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Resolves a [Classification] and its owning [Taxonomy] by [id] (optionally
  /// scoped to [taxonomyId]), guarding against cyclic classification trees.
  ({Taxonomy taxonomy, Classification classification})? findClassificationWithTaxonomyById(
    String? id, {
    String? taxonomyId,
  }) {
    if (id == null) return null;
    Classification? searchNode(Classification node, Set<Classification> visited) {
      if (!visited.add(node)) return null;
      if (node.id == id) return node;
      for (final child in node.children) {
        final match = searchNode(child, visited);
        if (match != null) return match;
      }
      return null;
    }

    if (taxonomyId != null) {
      final tax = findTaxonomyById(taxonomyId);
      if (tax == null) return null;
      final found = searchNode(tax.root, Set<Classification>.identity());
      return found != null ? (taxonomy: tax, classification: found) : null;
    }
    for (final tax in taxonomies) {
      final found = searchNode(tax.root, Set<Classification>.identity());
      if (found != null) {
        return (taxonomy: tax, classification: found);
      }
    }
    return null;
  }

  Classification? findClassificationById(String? id, {String? taxonomyId}) =>
      findClassificationWithTaxonomyById(id, taxonomyId: taxonomyId)?.classification;

  InvestmentPlan? findPlanByInternalId(String? internalId) {
    if (internalId == null) return null;
    for (final p in plans) {
      if (p.internalId == internalId) return p;
    }
    return null;
  }

  Watchlist? findWatchlistByInternalId(String? internalId) {
    if (internalId == null) return null;
    for (final w in watchlists) {
      if (w.internalId == internalId) return w;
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
    'USC': ('USD', 100.0),
    'USX': ('USD', 100.0),
    'USx': ('USD', 100.0),
    'EUc': ('EUR', 100.0),
    'EUC': ('EUR', 100.0),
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

    final dayKey = _dayKeyOf(date);
    final cacheKey = (from, to, dayKey);
    final cached = _fxResolvedDayCache[cacheKey];
    if (cached != null) {
      return (rate: cached.rate * unitScale, isFallback: cached.isFallback);
    }

    ({double rate, bool isFallback}) cacheAndReturn(double majorRate, bool isFallback) {
      if (_fxResolvedDayCache.length >= _maxFxResolvedCacheEntries) {
        _fxResolvedDayCache.clear();
      }
      _fxResolvedDayCache[cacheKey] = (rate: majorRate, isFallback: isFallback);
      return (rate: majorRate * unitScale, isFallback: isFallback);
    }

    // 1. Direct or inverse pair in stored exchangeRates
    ({double rate, int dayKey, bool isFutureBackfill})? backfilledCandidate;
    final directOrInv = _lookupDirectOrInverse(from, to, date);
    if (directOrInv != null) {
      if (!directOrInv.isFutureBackfill) {
        return cacheAndReturn(directOrInv.rate, false);
      }
      backfilledCandidate = directOrInv;
    }

    // 2. Cross-pair triangulation over stored exchangeRates
    if (_exchangeRates.isNotEmpty) {
      // Fast 2-hop check through major liquidity pivots (EUR, USD, GBP, CHF),
      // choosing the freshest non-backfilled pivot path when multiple exist.
      const pivots = ['EUR', 'USD', 'GBP', 'CHF'];
      ({double rate, int minDayKey})? bestExactPivot;
      for (final pivot in pivots) {
        if (pivot == from || pivot == to) continue;
        final leg1 = _lookupDirectOrInverse(from, pivot, date);
        if (leg1 == null) continue;
        final leg2 = _lookupDirectOrInverse(pivot, to, date);
        if (leg2 != null) {
          final isBackfilled = leg1.isFutureBackfill || leg2.isFutureBackfill;
          if (!isBackfilled) {
            final minDayKey = leg1.dayKey < leg2.dayKey ? leg1.dayKey : leg2.dayKey;
            if (bestExactPivot == null || minDayKey > bestExactPivot.minDayKey) {
              bestExactPivot = (rate: leg1.rate * leg2.rate, minDayKey: minDayKey);
            }
          } else {
            final maxDayKey = leg1.dayKey > leg2.dayKey ? leg1.dayKey : leg2.dayKey;
            if (backfilledCandidate == null || maxDayKey < backfilledCandidate.dayKey) {
              backfilledCandidate = (
                rate: leg1.rate * leg2.rate,
                dayKey: maxDayKey,
                isFutureBackfill: true,
              );
            }
          }
        }
      }
      if (bestExactPivot != null) {
        return cacheAndReturn(bestExactPivot.rate, false);
      }

      // General BFS triangulation (up to 4 hops) for any connected currency graph
      final triangulatedExact = _triangulateRate(from, to, date, allowFutureBackfill: false);
      if (triangulatedExact != null) {
        return cacheAndReturn(triangulatedExact.rate, false);
      }
      if (backfilledCandidate == null) {
        final triangulatedBackfilled =
            _triangulateRate(from, to, date, allowFutureBackfill: true);
        if (triangulatedBackfilled != null) {
          backfilledCandidate = (
            rate: triangulatedBackfilled.rate,
            dayKey: 0,
            isFutureBackfill: true,
          );
        }
      }
    }

    // If a stored series exists but [date] predates all stored rates, return the
    // earliest stored rate while explicitly flagging `isFallback: true` so the UI
    // warns the user instead of silently presenting a future rate as historical truth.
    if (backfilledCandidate != null) {
      return cacheAndReturn(backfilledCandidate.rate, true);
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
      return cacheAndReturn(fromEur / toEur, true);
    }
    return cacheAndReturn(1.0, true);
  }

  ({double rate, int dayKey, bool isFutureBackfill})? _lookupDirectOrInverse(
    String from,
    String to,
    DateTime date,
  ) {
    final directKey = '$from/$to';
    final direct = _lookupRate(directKey, _exchangeRates[directKey], date);
    final validDirect = (direct != null && direct.rate > 0) ? direct : null;

    final inverseKey = '$to/$from';
    final inverse = _lookupRate(inverseKey, _exchangeRates[inverseKey], date);
    final validInverse = (inverse != null && inverse.rate > 0)
        ? (
            rate: 1.0 / inverse.rate,
            dayKey: inverse.dayKey,
            isFutureBackfill: inverse.isFutureBackfill,
          )
        : null;

    if (validDirect == null) return validInverse;
    if (validInverse == null) return validDirect;

    if (!validDirect.isFutureBackfill && validInverse.isFutureBackfill) {
      return validDirect;
    }
    if (validDirect.isFutureBackfill && !validInverse.isFutureBackfill) {
      return validInverse;
    }

    if (!validDirect.isFutureBackfill) {
      // Both are on or before [date]: pick the fresher (more recent) quote;
      // prefer direct on an exact day tie.
      return validInverse.dayKey > validDirect.dayKey ? validInverse : validDirect;
    } else {
      // Both are future-backfilled (after [date]): pick the earlier (closer) quote;
      // prefer direct on an exact day tie.
      return validInverse.dayKey < validDirect.dayKey ? validInverse : validDirect;
    }
  }

  Map<String, List<({String neighbor, String pairKey, bool inverted, double majorScale})>>
      _getOrBuildFxGraph() {
    final existing = _fxGraphCache;
    if (existing != null) return existing;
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
    _fxGraphCache = adj;
    return adj;
  }

  ({double rate, bool isFutureBackfill})? _triangulateRate(
    String from,
    String to,
    DateTime date, {
    int maxHops = 4,
    bool allowFutureBackfill = true,
  }) {
    final adj = _getOrBuildFxGraph();
    if (!adj.containsKey(from) || !adj.containsKey(to)) return null;

    final visited = <String>{from};
    final queue = Queue<({String node, double rate, int depth, bool backfilled})>()
      ..add((node: from, rate: 1.0, depth: 0, backfilled: false));

    while (queue.isNotEmpty) {
      final cur = queue.removeFirst();
      if (cur.depth >= maxHops) continue;
      final edges = adj[cur.node];
      if (edges == null) continue;

      // When both direct and inverse edges exist to the same neighbor, pick the
      // freshest non-backfilled (or closest backfilled) edge rather than map order.
      final bestByNeighbor = <String, ({
        double edgeFactor,
        int dayKey,
        bool isFutureBackfill,
      })>{};
      for (final edge in edges) {
        if (visited.contains(edge.neighbor)) continue;
        final lookup = _lookupRate(edge.pairKey, _exchangeRates[edge.pairKey], date);
        if (lookup == null || lookup.rate <= 0) continue;
        if (!allowFutureBackfill && lookup.isFutureBackfill) continue;
        final majorRate = lookup.rate * edge.majorScale;
        final edgeFactor = edge.inverted ? (1.0 / majorRate) : majorRate;
        final prev = bestByNeighbor[edge.neighbor];
        bool isBetter = prev == null;
        if (!isBetter) {
          if (!lookup.isFutureBackfill && prev.isFutureBackfill) {
            isBetter = true;
          } else if (lookup.isFutureBackfill == prev.isFutureBackfill) {
            isBetter = lookup.isFutureBackfill
                ? lookup.dayKey < prev.dayKey
                : lookup.dayKey > prev.dayKey;
          }
        }
        if (isBetter) {
          bestByNeighbor[edge.neighbor] = (
            edgeFactor: edgeFactor,
            dayKey: lookup.dayKey,
            isFutureBackfill: lookup.isFutureBackfill,
          );
        }
      }

      for (final entry in bestByNeighbor.entries) {
        final neighbor = entry.key;
        final best = entry.value;
        final nextRate = cur.rate * best.edgeFactor;
        final nextBackfilled = cur.backfilled || best.isFutureBackfill;
        if (neighbor == to) {
          return (rate: nextRate, isFutureBackfill: nextBackfilled);
        }
        visited.add(neighbor);
        queue.add((
          node: neighbor,
          rate: nextRate,
          depth: cur.depth + 1,
          backfilled: nextBackfilled,
        ));
      }
    }
    return null;
  }

  ({double rate, int dayKey, bool isFutureBackfill})? _lookupRate(
    String key,
    Map<DateTime, double>? series,
    DateTime date,
  ) {
    if (series == null || series.isEmpty) return null;
    final target = DateTime(date.year, date.month, date.day);
    final targetKey = _dayKeyOf(target);
    final exact = series[target];
    if (exact != null) {
      return (rate: exact, dayKey: targetKey, isFutureBackfill: false);
    }

    final sorted = _fxSortedCache.putIfAbsent(key, () {
      return [
        for (final e in series.entries) (_dayKeyOf(e.key), e.value),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
    });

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
      return (rate: sorted[bestIdx].$2, dayKey: sorted[bestIdx].$1, isFutureBackfill: false);
    }
    return (rate: sorted.first.$2, dayKey: sorted.first.$1, isFutureBackfill: true);
  }

  static int _dayKeyOf(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
}

