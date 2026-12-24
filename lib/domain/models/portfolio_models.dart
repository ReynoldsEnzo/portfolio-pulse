import 'dart:typed_data';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Portfolio Performance integer scaling factors.
/// Amounts are stored in 10^2 (cents), shares & prices in 10^8.
class PpScale {
  static const int amountFactor = 100;
  static const int shareFactor = 100000000;
  static const int priceFactor = 100000000;
  static const int weightFactor = 10000; // 100.00% = 10000

  static double amountToDouble(int raw) => raw / amountFactor;
  static int doubleToAmount(double v) => (v * amountFactor).round();

  static double sharesToDouble(int raw) => raw / shareFactor;
  static int doubleToShares(double v) => (v * shareFactor).round();

  static double priceToDouble(int raw) => raw / priceFactor;
  static int doubleToPrice(double v) => (v * priceFactor).round();
}

enum PortfolioFileFormat {
  xml,
  zip,
  protobuf,
  encryptedXml,
  encryptedProtobuf,
}

extension PortfolioFileFormatExt on PortfolioFileFormat {
  bool get isEncrypted =>
      this == PortfolioFileFormat.encryptedXml ||
      this == PortfolioFileFormat.encryptedProtobuf;

  bool get isProtobuf =>
      this == PortfolioFileFormat.protobuf ||
      this == PortfolioFileFormat.encryptedProtobuf;
}

/// Thrown when converting between XML and Protobuf would discard format-specific
/// desktop-only metadata unless the caller explicitly confirms the lossy conversion.
class LossyFormatConversionException implements Exception {
  final PortfolioFileFormat fromFormat;
  final PortfolioFileFormat targetFormat;
  final List<String> lostFields;

  const LossyFormatConversionException({
    required this.fromFormat,
    required this.targetFormat,
    required this.lostFields,
  });

  @override
  String toString() =>
      'Converting ${fromFormat.name} to ${targetFormat.name} would discard '
      'format-specific desktop metadata: ${lostFields.join(', ')}.';
}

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
  final Map<String, Map<DateTime, double>> exchangeRates; // "USD/EUR" -> date -> rate

  /// Original root child element order captured from XML decode so re-encoding
  /// preserves Portfolio Performance Desktop's exact section layout.
  final List<String> xmlSectionOrder;

  /// Preserved raw XML snippets for desktop-only sections (dashboards, settings, etc.)
  /// to guarantee lossless round-trip compatibility with Portfolio Performance Desktop.
  final Map<String, String> preservedSections;

  /// Preserved raw Protobuf (tag + payload) field chunks for desktop-only PClient fields
  /// (dashboards, settings, custom attributes, etc.) so PPPBV1 round-trips are 100% lossless.
  final List<Uint8List> preservedProtobufFields;

  /// Lazily maintained sorted dayKey -> rate index for O(log N) FX lookups.
  final Map<String, (int length, double firstVal, double lastVal, List<(int, double)> sorted)>
      _fxSortedCache = {};

  /// Sets an exchange rate on [date] and immediately invalidates the sorted FX cache for [pair].
  void setExchangeRate(String pair, DateTime date, double rate) {
    final day = DateTime(date.year, date.month, date.day);
    exchangeRates.putIfAbsent(pair, () => {})[day] = rate;
    _fxSortedCache.remove(pair);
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
  })  : securities = securities ?? [],
        watchlists = watchlists ?? [],
        accounts = accounts ?? [],
        portfolios = portfolios ?? [],
        plans = plans ?? [],
        taxonomies = taxonomies ?? [],
        properties = properties ?? {},
        exchangeRates = exchangeRates ?? {},
        xmlSectionOrder = xmlSectionOrder ?? [],
        preservedSections = preservedSections ?? {},
        preservedProtobufFields = preservedProtobufFields ?? [];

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
    if (cls.preservedProtobufFields.isNotEmpty) return true;
    if (cls.assignments.any((a) => a.preservedProtobufFields.isNotEmpty)) return true;
    return cls.children.any(_hasProtoFieldsInCls);
  }

  static bool _hasXmlFieldsInCls(Classification cls) {
    if (cls.preservedChildrenXml.isNotEmpty) return true;
    if (cls.assignments.any((a) => a.preservedChildrenXml.isNotEmpty)) return true;
    return cls.children.any(_hasXmlFieldsInCls);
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

  /// Convert [amount] from [fromCurrency] to [toCurrency] on [date].
  double convertCurrency(double amount, String fromCurrency, String toCurrency, DateTime date) {
    if (fromCurrency.isEmpty ||
        toCurrency.isEmpty ||
        fromCurrency.toUpperCase() == toCurrency.toUpperCase()) {
      return amount;
    }
    final rate = getExchangeRate(fromCurrency, toCurrency, date);
    return amount * rate;
  }

  double getExchangeRate(String fromCurrency, String toCurrency, DateTime date) {
    return getExchangeRateInfo(fromCurrency, toCurrency, date).rate;
  }

  /// Returns both the exchange rate and whether a static hardcoded fallback was used
  /// (so the UI can explicitly warn the user when live/cached FX rates are missing).
  ({double rate, bool isFallback}) getExchangeRateInfo(
    String fromCurrency,
    String toCurrency,
    DateTime date,
  ) {
    final from = fromCurrency.toUpperCase();
    final to = toCurrency.toUpperCase();
    if (from == to) return (rate: 1.0, isFallback: false);

    final directKey = '$from/$to';
    final direct = _lookupRate(directKey, exchangeRates[directKey], date);
    if (direct != null && direct > 0) return (rate: direct, isFallback: false);

    final inverseKey = '$to/$from';
    final inverse = _lookupRate(inverseKey, exchangeRates[inverseKey], date);
    if (inverse != null && inverse > 0) return (rate: 1.0 / inverse, isFallback: false);

    // Fallback reasonable static approximations if offline and no rate series stored
    const eurPerUnit = <String, double>{
      'EUR': 1.0,
      'USD': 0.92,
      'GBP': 1.18,
      'CHF': 1.06,
      'JPY': 0.0061,
      'CAD': 0.65,
      'AUD': 0.59,
      'SEK': 0.087,
      'NOK': 0.085,
      'DKK': 0.134,
    };
    final fromEur = eurPerUnit[from];
    final toEur = eurPerUnit[to];
    if (fromEur != null && toEur != null) {
      return (rate: fromEur / toEur, isFallback: true);
    }
    return (rate: 1.0, isFallback: true);
  }

  double? _lookupRate(String key, Map<DateTime, double>? series, DateTime date) {
    if (series == null || series.isEmpty) return null;
    final target = DateTime(date.year, date.month, date.day);
    final exact = series[target];
    if (exact != null) return exact;

    final firstVal = series.values.first;
    final lastVal = series.values.last;
    final cached = _fxSortedCache[key];
    List<(int, double)> sorted;
    if (cached != null &&
        cached.$1 == series.length &&
        cached.$2 == firstVal &&
        cached.$3 == lastVal) {
      sorted = cached.$4;
    } else {
      sorted = [
        for (final e in series.entries) (_dayKeyOf(e.key), e.value),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      _fxSortedCache[key] = (series.length, firstVal, lastVal, sorted);
    }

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
    return bestIdx >= 0 ? sorted[bestIdx].$2 : sorted.first.$2;
  }

  static int _dayKeyOf(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
}

class SecurityEvent {
  final String type; // e.g. STOCK_SPLIT, NOTE, DIVIDEND_PAYMENT
  final DateTime date;
  final String? details;
  final String? source;
  final String? xmlClass;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  SecurityEvent({
    required this.type,
    required this.date,
    this.details,
    this.source,
    this.xmlClass,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  /// Parses split ratio string such as `"10:1"` -> `10.0` (newShares / oldShares).
  double? get splitRatio {
    if (type.toUpperCase() != 'STOCK_SPLIT' || details == null) return null;
    final parts = details!.split(':');
    if (parts.length != 2) return null;
    final num = double.tryParse(parts[0].trim().replaceAll(',', '.'));
    final den = double.tryParse(parts[1].trim().replaceAll(',', '.'));
    if (num != null && den != null && num > 0 && den > 0) {
      return num / den;
    }
    return null;
  }
}

class SecurityPrice {
  final DateTime date;
  final int valueRaw; // scaled by 10^8

  SecurityPrice({required this.date, required this.valueRaw});

  factory SecurityPrice.fromDouble({required DateTime date, required double price}) {
    return SecurityPrice(
      date: DateTime(date.year, date.month, date.day),
      valueRaw: PpScale.doubleToPrice(price),
    );
  }

  double get value => PpScale.priceToDouble(valueRaw);
}

class LatestSecurityPrice {
  final DateTime date;
  final int valueRaw;
  final int highRaw;
  final int lowRaw;
  final int volume;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  LatestSecurityPrice({
    required this.date,
    required this.valueRaw,
    this.highRaw = -1,
    this.lowRaw = -1,
    this.volume = -1,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get value => PpScale.priceToDouble(valueRaw);
}

class Security {
  final String uuid;
  String? onlineId;
  String name;
  String currencyCode;
  String? isin;
  String? wkn;
  String? tickerSymbol;
  String? note;
  String? feed; // e.g., YAHOO, COINGECKO, MANUAL
  String? feedUrl;
  String? latestFeed;
  String? latestFeedUrl;
  bool isRetired;
  final List<SecurityPrice> prices;
  LatestSecurityPrice? latest;
  DateTime? updatedAt;
  final List<SecurityEvent> events;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  // Provenance tracking for sidecar-cached quotes so that saving the master
  // `.portfolio` file with `includeCachedQuotes: false` never pollutes it.
  final Set<int> _cachedPriceDayKeys = {};
  final Map<int, SecurityPrice> _persistedPriceBackups = {};
  LatestSecurityPrice? _persistedLatest;
  bool _hasCachedLatest = false;
  DateTime? _persistedUpdatedAt;
  bool _hasPersistedUpdatedAtBackup = false;
  DateTime? _cachedLatestFetchedAt;

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  bool get hasCachedQuotes => _cachedPriceDayKeys.isNotEmpty || _hasCachedLatest;

  void _backupUpdatedAtIfNeeded() {
    if (!_hasPersistedUpdatedAtBackup) {
      _persistedUpdatedAt = updatedAt;
      _hasPersistedUpdatedAtBackup = true;
    }
  }

  Security({
    String? uuid,
    this.onlineId,
    required this.name,
    this.currencyCode = 'EUR',
    this.isin,
    this.wkn,
    this.tickerSymbol,
    this.note,
    this.feed = 'YAHOO',
    this.feedUrl,
    this.latestFeed,
    this.latestFeedUrl,
    this.isRetired = false,
    List<SecurityPrice>? prices,
    this.latest,
    this.updatedAt,
    List<SecurityEvent>? events,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        prices = prices ?? [],
        events = events ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  /// Returns the quote price on or immediately before [date] in O(log P) via binary search.
  /// Assumes [prices] is sorted ascending by date (enforced on load & upsert).
  double getPriceOn(DateTime date) {
    final targetKey = date.year * 10000 + date.month * 100 + date.day;

    SecurityPrice? best;
    if (prices.isNotEmpty) {
      int lo = 0;
      int hi = prices.length - 1;
      int bestIdx = -1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final d = prices[mid].date;
        final k = d.year * 10000 + d.month * 100 + d.day;
        if (k <= targetKey) {
          bestIdx = mid;
          lo = mid + 1;
        } else {
          hi = mid - 1;
        }
      }
      if (bestIdx >= 0) best = prices[bestIdx];
    }

    if (latest != null) {
      final ld = latest!.date;
      final latestKey = ld.year * 10000 + ld.month * 100 + ld.day;
      if (latestKey <= targetKey) {
        final bestKey = best == null
            ? -1
            : (best.date.year * 10000 + best.date.month * 100 + best.date.day);
        if (best == null || latestKey >= bestKey) {
          return latest!.value;
        }
      }
    }

    if (best != null) return best.value;
    if (prices.isNotEmpty) return prices.first.value;
    if (latest != null) return latest!.value;
    return 0.0;
  }

  double get latestPrice {
    if (latest != null) {
      if (prices.isEmpty) return latest!.value;
      final lastHist = prices.last;
      if (!latest!.date.isBefore(lastHist.date)) return latest!.value;
      return lastHist.value;
    }
    if (prices.isNotEmpty) return prices.last.value;
    return 0.0;
  }

  DateTime? get latestPriceDate {
    if (latest != null && (prices.isEmpty || !latest!.date.isBefore(prices.last.date))) {
      return latest!.date;
    }
    return prices.isNotEmpty ? prices.last.date : null;
  }

  /// Adds or replaces a persisted price on the given date, keeping prices sorted ascending.
  void upsertPrice(DateTime date, double price) {
    final day = DateTime(date.year, date.month, date.day);
    final k = _dayKey(day);
    final newPrice = SecurityPrice.fromDouble(date: day, price: price);
    final idx = prices.indexWhere(
      (p) => p.date.year == day.year && p.date.month == day.month && p.date.day == day.day,
    );
    if (idx >= 0) {
      prices[idx] = newPrice;
    } else {
      prices.add(newPrice);
      prices.sort((a, b) => a.date.compareTo(b.date));
    }
    _cachedPriceDayKeys.remove(k);
    _persistedPriceBackups.remove(k);
    if (latest == null || !day.isBefore(latest!.date)) {
      final prev = latest;
      latest = LatestSecurityPrice(
        date: day,
        valueRaw: newPrice.valueRaw,
        preservedChildrenXml: prev?.preservedChildrenXml,
        preservedProtobufFields: prev?.preservedProtobufFields,
      );
      _hasCachedLatest = false;
      _persistedLatest = null;
      _cachedLatestFetchedAt = null;
    }
    updatedAt = DateTime.now();
    _persistedUpdatedAt = updatedAt;
    _hasPersistedUpdatedAtBackup = false;
  }

  /// Merges a batch of persisted historical prices in O(P log P) (sorting ONCE instead of per point).
  void upsertPricesBatch(Map<DateTime, double> batch) {
    if (batch.isEmpty) return;
    final byDayKey = <int, SecurityPrice>{
      for (final p in prices) _dayKey(p.date): p,
    };
    SecurityPrice? newest;
    for (final entry in batch.entries) {
      if (entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      final k = _dayKey(day);
      final sp = SecurityPrice.fromDouble(date: day, price: entry.value);
      byDayKey[k] = sp;
      _cachedPriceDayKeys.remove(k);
      _persistedPriceBackups.remove(k);
      if (newest == null || !sp.date.isBefore(newest.date)) {
        newest = sp;
      }
    }
    final sortedKeys = byDayKey.keys.toList()..sort();
    prices
      ..clear()
      ..addAll([for (final k in sortedKeys) byDayKey[k]!]);
    if (newest != null && (latest == null || !newest.date.isBefore(latest!.date))) {
      final prev = latest;
      latest = LatestSecurityPrice(
        date: newest.date,
        valueRaw: newest.valueRaw,
        preservedChildrenXml: prev?.preservedChildrenXml,
        preservedProtobufFields: prev?.preservedProtobufFields,
      );
      _hasCachedLatest = false;
      _persistedLatest = null;
      _cachedLatestFetchedAt = null;
    }
    updatedAt = DateTime.now();
    _persistedUpdatedAt = updatedAt;
    _hasPersistedUpdatedAtBackup = false;
  }

  /// Merges fetched/cached historical closes into [prices] in memory while tracking
  /// their provenance so saving with `includeCachedQuotes: false` never pollutes the file.
  /// Returns `true` if any price point was added or updated.
  bool applyCachedPricesBatch(
    Map<DateTime, double> batch, {
    bool overwriteExisting = true,
    bool updateLatestFromNewest = false,
  }) {
    if (batch.isEmpty) return false;
    final byDayKey = <int, SecurityPrice>{
      for (final p in prices) _dayKey(p.date): p,
    };
    bool changed = false;
    SecurityPrice? newest;
    for (final entry in batch.entries) {
      if (entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      final k = _dayKey(day);
      final existing = byDayKey[k];
      if (existing != null && !overwriteExisting) continue;
      final sp = SecurityPrice.fromDouble(date: day, price: entry.value);
      if (newest == null || !sp.date.isBefore(newest.date)) {
        newest = sp;
      }
      if (existing != null && existing.valueRaw == sp.valueRaw) continue;
      if (existing != null && !_cachedPriceDayKeys.contains(k)) {
        _persistedPriceBackups.putIfAbsent(k, () => existing);
      }
      _cachedPriceDayKeys.add(k);
      byDayKey[k] = sp;
      changed = true;
    }
    if (changed) {
      final sortedKeys = byDayKey.keys.toList()..sort();
      prices
        ..clear()
        ..addAll([for (final k in sortedKeys) byDayKey[k]!]);
      _backupUpdatedAtIfNeeded();
      updatedAt = DateTime.now();
    }
    if (updateLatestFromNewest &&
        newest != null &&
        (latest == null || newest.date.isAfter(latest!.date))) {
      applyCachedLatestPrice(newest.date, newest.value);
    }
    return changed;
  }

  /// Updates only the intraday/latest quote ([latest]) without touching historical [prices],
  /// tracking cache provenance so saving with `includeCachedQuotes: false` leaves the file clean.
  bool applyCachedLatestPrice(
    DateTime date,
    double price, {
    double? high,
    double? low,
    int? volume,
    DateTime? fetchedAt,
    bool allowSameDayOverwrite = true,
  }) {
    if (price <= 0) return false;
    final day = DateTime(date.year, date.month, date.day);
    if (latest != null) {
      final curKey = _dayKey(latest!.date);
      final newKey = _dayKey(day);
      if (newKey < curKey) return false;
      if (newKey == curKey && !allowSameDayOverwrite) return false;
    }
    if (!_hasCachedLatest) {
      _persistedLatest = latest;
      _hasCachedLatest = true;
    }
    _backupUpdatedAtIfNeeded();
    final prev = latest;
    latest = LatestSecurityPrice(
      date: day,
      valueRaw: PpScale.doubleToPrice(price),
      highRaw: (high != null && high > 0) ? PpScale.doubleToPrice(high) : -1,
      lowRaw: (low != null && low > 0) ? PpScale.doubleToPrice(low) : -1,
      volume: (volume != null && volume >= 0) ? volume : -1,
      preservedChildrenXml: prev?.preservedChildrenXml,
      preservedProtobufFields: prev?.preservedProtobufFields,
    );
    _cachedLatestFetchedAt = fetchedAt ?? DateTime.now().toUtc();
    updatedAt = DateTime.now();
    return true;
  }

  /// Marks all currently loaded/fetched prices as persisted in the master file.
  void markAllPricesPersisted() {
    _cachedPriceDayKeys.clear();
    _persistedPriceBackups.clear();
    _persistedLatest = null;
    _hasCachedLatest = false;
    _persistedUpdatedAt = null;
    _hasPersistedUpdatedAtBackup = false;
    _cachedLatestFetchedAt = null;
  }

  /// Historical prices to serialize into XML/Protobuf.
  /// When [includeCached] is `false`, excludes sidecar-cached prices and restores
  /// any original file-persisted prices that were overlaid in memory.
  List<SecurityPrice> pricesForEncoding({bool includeCached = true}) {
    if (includeCached || _cachedPriceDayKeys.isEmpty) return prices;
    final byDayKey = <int, SecurityPrice>{};
    for (final p in prices) {
      final k = _dayKey(p.date);
      if (!_cachedPriceDayKeys.contains(k)) {
        byDayKey[k] = p;
      }
    }
    byDayKey.addAll(_persistedPriceBackups);
    final sortedKeys = byDayKey.keys.toList()..sort();
    return [for (final k in sortedKeys) byDayKey[k]!];
  }

  /// Latest intraday price to serialize into XML/Protobuf.
  LatestSecurityPrice? latestForEncoding({bool includeCached = true}) {
    if (includeCached || !_hasCachedLatest) return latest;
    return _persistedLatest;
  }

  /// `updatedAt` timestamp to serialize into XML/Protobuf.
  DateTime? updatedAtForEncoding({bool includeCached = true}) {
    if (includeCached || !_hasPersistedUpdatedAtBackup) return updatedAt;
    return _persistedUpdatedAt;
  }

  /// Exports only sidecar-cached historical closes and cached `<latest>` for
  /// persistence in `quotes_cache.json`. Returns `null` if nothing is cached.
  Map<String, dynamic>? exportCachedQuotesJson() {
    if (!hasCachedQuotes) return null;
    final cachedPrices = <String, double>{};
    if (_cachedPriceDayKeys.isNotEmpty) {
      for (final p in prices) {
        if (_cachedPriceDayKeys.contains(_dayKey(p.date))) {
          final iso =
              '${p.date.year.toString().padLeft(4, '0')}-${p.date.month.toString().padLeft(2, '0')}-${p.date.day.toString().padLeft(2, '0')}';
          cachedPrices[iso] = p.value;
        }
      }
    }
    Map<String, dynamic>? cachedLatestJson;
    if (_hasCachedLatest && latest != null) {
      final ld = latest!.date;
      final iso =
          '${ld.year.toString().padLeft(4, '0')}-${ld.month.toString().padLeft(2, '0')}-${ld.day.toString().padLeft(2, '0')}';
      cachedLatestJson = {
        'date': iso,
        'value': latest!.value,
        if (latest!.highRaw > 0) 'high': PpScale.priceToDouble(latest!.highRaw),
        if (latest!.lowRaw > 0) 'low': PpScale.priceToDouble(latest!.lowRaw),
        if (latest!.volume >= 0) 'volume': latest!.volume,
        if (_cachedLatestFetchedAt != null)
          'fetchedAt': _cachedLatestFetchedAt!.toUtc().toIso8601String(),
      };
    }
    if (cachedPrices.isEmpty && cachedLatestJson == null) return null;
    return {
      if (cachedPrices.isNotEmpty) 'prices': cachedPrices,
      'latest': ?cachedLatestJson,
    };
  }
}

class Watchlist {
  String name;
  final List<String> securityUuids;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Watchlist({
    required this.name,
    List<String>? securityUuids,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : securityUuids = securityUuids ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];
}

enum TransactionUnitType {
  grossValue,
  tax,
  fee,
}

class TransactionUnit {
  final TransactionUnitType type;
  final String currencyCode;
  final int amountRaw; // 10^2
  final String? forexCurrencyCode;
  final int? forexAmountRaw; // 10^2
  final double? exchangeRate;

  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  TransactionUnit({
    required this.type,
    required this.currencyCode,
    required this.amountRaw,
    this.forexCurrencyCode,
    this.forexAmountRaw,
    this.exchangeRate,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get amount => PpScale.amountToDouble(amountRaw);
  double? get forexAmount =>
      forexAmountRaw == null ? null : PpScale.amountToDouble(forexAmountRaw!);

  String get xmlType {
    switch (type) {
      case TransactionUnitType.grossValue:
        return 'GROSS_VALUE';
      case TransactionUnitType.tax:
        return 'TAX';
      case TransactionUnitType.fee:
        return 'FEE';
    }
  }

  static TransactionUnitType fromXmlType(String raw) {
    switch (raw.toUpperCase()) {
      case 'GROSS_VALUE':
        return TransactionUnitType.grossValue;
      case 'TAX':
        return TransactionUnitType.tax;
      case 'FEE':
      default:
        return TransactionUnitType.fee;
    }
  }
}

enum AccountTransactionType {
  deposit,
  removal,
  interest,
  interestCharge,
  dividends,
  fees,
  feesRefund,
  taxes,
  taxRefund,
  buy,
  sell,
  transferIn,
  transferOut,
}

extension AccountTransactionTypeExt on AccountTransactionType {
  String get xmlName {
    switch (this) {
      case AccountTransactionType.deposit:
        return 'DEPOSIT';
      case AccountTransactionType.removal:
        return 'REMOVAL';
      case AccountTransactionType.interest:
        return 'INTEREST';
      case AccountTransactionType.interestCharge:
        return 'INTEREST_CHARGE';
      case AccountTransactionType.dividends:
        return 'DIVIDENDS';
      case AccountTransactionType.fees:
        return 'FEES';
      case AccountTransactionType.feesRefund:
        return 'FEES_REFUND';
      case AccountTransactionType.taxes:
        return 'TAXES';
      case AccountTransactionType.taxRefund:
        return 'TAX_REFUND';
      case AccountTransactionType.buy:
        return 'BUY';
      case AccountTransactionType.sell:
        return 'SELL';
      case AccountTransactionType.transferIn:
        return 'TRANSFER_IN';
      case AccountTransactionType.transferOut:
        return 'TRANSFER_OUT';
    }
  }

  bool get isCredit {
    switch (this) {
      case AccountTransactionType.deposit:
      case AccountTransactionType.interest:
      case AccountTransactionType.dividends:
      case AccountTransactionType.feesRefund:
      case AccountTransactionType.taxRefund:
      case AccountTransactionType.sell:
      case AccountTransactionType.transferIn:
        return true;
      case AccountTransactionType.removal:
      case AccountTransactionType.interestCharge:
      case AccountTransactionType.fees:
      case AccountTransactionType.taxes:
      case AccountTransactionType.buy:
      case AccountTransactionType.transferOut:
        return false;
    }
  }

  static AccountTransactionType fromXml(String raw) {
    for (final v in AccountTransactionType.values) {
      if (v.xmlName == raw.toUpperCase()) return v;
    }
    return AccountTransactionType.deposit;
  }
}

enum PortfolioTransactionType {
  buy,
  sell,
  deliveryInbound,
  deliveryOutbound,
  transferIn,
  transferOut,
}

extension PortfolioTransactionTypeExt on PortfolioTransactionType {
  String get xmlName {
    switch (this) {
      case PortfolioTransactionType.buy:
        return 'BUY';
      case PortfolioTransactionType.sell:
        return 'SELL';
      case PortfolioTransactionType.deliveryInbound:
        return 'DELIVERY_INBOUND';
      case PortfolioTransactionType.deliveryOutbound:
        return 'DELIVERY_OUTBOUND';
      case PortfolioTransactionType.transferIn:
        return 'TRANSFER_IN';
      case PortfolioTransactionType.transferOut:
        return 'TRANSFER_OUT';
    }
  }

  bool get isPurchaseOrInbound {
    return this == PortfolioTransactionType.buy ||
        this == PortfolioTransactionType.deliveryInbound ||
        this == PortfolioTransactionType.transferIn;
  }

  static PortfolioTransactionType fromXml(String raw) {
    for (final v in PortfolioTransactionType.values) {
      if (v.xmlName == raw.toUpperCase()) return v;
    }
    return PortfolioTransactionType.buy;
  }
}

enum CrossEntryType {
  buySell,
  accountTransfer,
  portfolioTransfer,
}

/// Links two paired transactions (e.g., Portfolio BUY <-> Account BUY, or Transfer Out <-> Transfer In).
class CrossEntryRef {
  final CrossEntryType type;
  final String? portfolioUuid;
  final String? portfolioTransactionUuid;
  final String? accountUuid;
  final String? accountTransactionUuid;
  final String? accountFromUuid;
  final String? accountFromTxUuid;
  final String? accountToUuid;
  final String? accountToTxUuid;
  final String? portfolioFromUuid;
  final String? portfolioFromTxUuid;
  final String? portfolioToUuid;
  final String? portfolioToTxUuid;
  final List<String> preservedChildrenXml;

  CrossEntryRef({
    required this.type,
    this.portfolioUuid,
    this.portfolioTransactionUuid,
    this.accountUuid,
    this.accountTransactionUuid,
    this.accountFromUuid,
    this.accountFromTxUuid,
    this.accountToUuid,
    this.accountToTxUuid,
    this.portfolioFromUuid,
    this.portfolioFromTxUuid,
    this.portfolioToUuid,
    this.portfolioToTxUuid,
    List<String>? preservedChildrenXml,
  }) : preservedChildrenXml = preservedChildrenXml ?? [];
}

class AccountTransaction {
  final String uuid;
  DateTime date;
  String currencyCode;
  int amountRaw; // 10^2
  int sharesRaw; // 10^8 (optional, used e.g. on dividends)
  AccountTransactionType type;
  String? securityUuid;
  String? note;
  String? source;
  final List<TransactionUnit> units;
  CrossEntryRef? crossEntry;
  DateTime? updatedAt;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  AccountTransaction({
    String? uuid,
    required this.date,
    required this.currencyCode,
    required this.amountRaw,
    this.sharesRaw = 0,
    required this.type,
    this.securityUuid,
    this.note,
    this.source,
    List<TransactionUnit>? units,
    this.crossEntry,
    this.updatedAt,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        units = units ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get amount => PpScale.amountToDouble(amountRaw);
  double get shares => PpScale.sharesToDouble(sharesRaw);

  double get fees => units
      .where((u) => u.type == TransactionUnitType.fee)
      .fold(0.0, (sum, u) => sum + u.amount);

  double get taxes => units
      .where((u) => u.type == TransactionUnitType.tax)
      .fold(0.0, (sum, u) => sum + u.amount);
}

class Account {
  final String uuid;
  String name;
  String currencyCode;
  bool isRetired;
  String? note;
  DateTime? updatedAt;
  final List<AccountTransaction> transactions;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Account({
    String? uuid,
    required this.name,
    this.currencyCode = 'EUR',
    this.isRetired = false,
    this.note,
    this.updatedAt,
    List<AccountTransaction>? transactions,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        transactions = transactions ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double balanceOn(DateTime date) {
    final endOfDay = DateTime(date.year, date.month, date.day, 23, 59, 59);
    int totalRaw = 0;
    for (final tx in transactions) {
      if (!tx.date.isAfter(endOfDay)) {
        totalRaw += tx.type.isCredit ? tx.amountRaw : -tx.amountRaw;
      }
    }
    return PpScale.amountToDouble(totalRaw);
  }
}

class PortfolioTransaction {
  final String uuid;
  DateTime date;
  String currencyCode;
  int amountRaw; // 10^2 (gross + fees + taxes for BUY, gross - fees - taxes for SELL)
  int sharesRaw; // 10^8
  PortfolioTransactionType type;
  String securityUuid;
  String? note;
  String? source;
  final List<TransactionUnit> units;
  CrossEntryRef? crossEntry;
  DateTime? updatedAt;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  PortfolioTransaction({
    String? uuid,
    required this.date,
    required this.currencyCode,
    required this.amountRaw,
    required this.sharesRaw,
    required this.type,
    required this.securityUuid,
    this.note,
    this.source,
    List<TransactionUnit>? units,
    this.crossEntry,
    this.updatedAt,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        units = units ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get amount => PpScale.amountToDouble(amountRaw);
  double get shares => PpScale.sharesToDouble(sharesRaw);

  double get fees => units
      .where((u) => u.type == TransactionUnitType.fee)
      .fold(0.0, (sum, u) => sum + u.amount);

  double get taxes => units
      .where((u) => u.type == TransactionUnitType.tax)
      .fold(0.0, (sum, u) => sum + u.amount);

  /// Net amount excluding fees and taxes.
  double get grossValue {
    if (type.isPurchaseOrInbound) {
      return (amount - fees - taxes).clamp(0.0, double.infinity);
    } else {
      return amount + fees + taxes;
    }
  }
}

class Portfolio {
  final String uuid;
  String name;
  String? referenceAccountUuid;
  bool isRetired;
  String? note;
  DateTime? updatedAt;
  final List<PortfolioTransaction> transactions;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Portfolio({
    String? uuid,
    required this.name,
    this.referenceAccountUuid,
    this.isRetired = false,
    this.note,
    this.updatedAt,
    List<PortfolioTransaction>? transactions,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        transactions = transactions ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];
}

class InvestmentPlan {
  String name;
  String? note;
  String? securityUuid;
  String? portfolioUuid;
  String? accountUuid;
  bool autoGenerate;
  DateTime startDate;
  int intervalMonths;
  int amountRaw; // 10^2
  int feesRaw; // 10^2
  int taxesRaw; // 10^2
  final List<String> transactionUuids;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  InvestmentPlan({
    required this.name,
    this.note,
    this.securityUuid,
    this.portfolioUuid,
    this.accountUuid,
    this.autoGenerate = false,
    required this.startDate,
    this.intervalMonths = 1,
    required this.amountRaw,
    this.feesRaw = 0,
    this.taxesRaw = 0,
    List<String>? transactionUuids,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : transactionUuids = transactionUuids ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get amount => PpScale.amountToDouble(amountRaw);
  double get fees => PpScale.amountToDouble(feesRaw);
  double get taxes => PpScale.amountToDouble(taxesRaw);
}

enum InvestmentVehicleType {
  security,
  account,
}

class ClassificationAssignment {
  final InvestmentVehicleType vehicleType;
  final String vehicleUuid;
  int weight; // out of 10000
  int rank;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  ClassificationAssignment({
    required this.vehicleType,
    required this.vehicleUuid,
    this.weight = PpScale.weightFactor,
    this.rank = 0,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get weightRatio => weight / PpScale.weightFactor;
}

class Classification {
  final String id;
  String name;
  String? colorHex; // e.g., "#6366F1"
  int weight; // target weight out of 10000
  int rank;
  String? note;
  final List<Classification> children;
  final List<ClassificationAssignment> assignments;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Classification({
    String? id,
    required this.name,
    this.colorHex,
    this.weight = 0,
    this.rank = 0,
    this.note,
    List<Classification>? children,
    List<ClassificationAssignment>? assignments,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : id = id ?? _uuid.v4(),
        children = children ?? [],
        assignments = assignments ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get targetWeightRatio => weight / PpScale.weightFactor;
}

class Taxonomy {
  final String id;
  String name;
  String? source;
  final List<String> dimensions;
  Classification root;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Taxonomy({
    String? id,
    required this.name,
    this.source,
    List<String>? dimensions,
    required this.root,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : id = id ?? _uuid.v4(),
        dimensions = dimensions ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];
}
