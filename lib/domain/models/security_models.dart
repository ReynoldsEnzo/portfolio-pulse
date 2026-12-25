import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import 'portfolio_scale_and_format.dart';

const _uuid = Uuid();

class SecurityEvent {
  final String type; // e.g. STOCK_SPLIT, NOTE, DIVIDEND_PAYMENT
  final DateTime date;
  final String? details;
  final String? source;
  final String xmlTagName; // e.g. 'event' or 'dividendEvent'
  final String? xmlClass;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  SecurityEvent({
    required this.type,
    required this.date,
    this.details,
    this.source,
    this.xmlTagName = 'event',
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
  bool _hasSplitAdjustedCachedPrices = false;
  LatestSecurityPrice? _persistedLatest;
  bool _hasCachedLatest = false;
  DateTime? _persistedUpdatedAt;
  bool _hasPersistedUpdatedAtBackup = false;
  DateTime? _cachedLatestFetchedAt;

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  bool get hasCachedQuotes => _cachedPriceDayKeys.isNotEmpty || _hasCachedLatest;
  bool get hasSplitAdjustedCachedPrices => _hasSplitAdjustedCachedPrices;

  void _backupUpdatedAtIfNeeded() {
    if (!_hasPersistedUpdatedAtBackup) {
      _persistedUpdatedAt = updatedAt;
      _hasPersistedUpdatedAtBackup = true;
    }
  }

  /// Sorts [raw] ascending by calendar day and deduplicates same-day entries
  /// (keeping the last entry per calendar day, matching upper-bound binary search).
  static List<SecurityPrice> sortAndDeduplicatePrices(List<SecurityPrice>? raw) {
    if (raw == null || raw.isEmpty) return [];
    final byDayKey = <int, SecurityPrice>{};
    for (final p in raw) {
      byDayKey[_dayKey(p.date)] = p;
    }
    final sortedKeys = byDayKey.keys.toList()..sort();
    return [for (final k in sortedKeys) byDayKey[k]!];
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
        prices = sortAndDeduplicatePrices(prices),
        events = events ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  /// Returns a new [Security] instance with updated metadata while preserving
  /// all prices, events, desktop metadata, and sidecar quote cache provenance,
  /// avoiding in-place UI mutations that would defeat CRUD rollback on save failure.
  Security copyWithMetadata({
    String? name,
    String? currencyCode,
    String? Function()? tickerSymbol,
    String? Function()? isin,
    String? Function()? wkn,
    String? Function()? note,
    String? Function()? feed,
    String? Function()? feedUrl,
    String? Function()? latestFeed,
    String? Function()? latestFeedUrl,
    String? Function()? onlineId,
    bool? isRetired,
    DateTime? updatedAt,
  }) {
    final copy = Security(
      uuid: uuid,
      onlineId: onlineId != null ? onlineId() : this.onlineId,
      name: name ?? this.name,
      currencyCode: currencyCode ?? this.currencyCode,
      isin: isin != null ? isin() : this.isin,
      wkn: wkn != null ? wkn() : this.wkn,
      tickerSymbol: tickerSymbol != null ? tickerSymbol() : this.tickerSymbol,
      note: note != null ? note() : this.note,
      feed: feed != null ? feed() : this.feed,
      feedUrl: feedUrl != null ? feedUrl() : this.feedUrl,
      latestFeed: latestFeed != null ? latestFeed() : this.latestFeed,
      latestFeedUrl: latestFeedUrl != null ? latestFeedUrl() : this.latestFeedUrl,
      isRetired: isRetired ?? this.isRetired,
      prices: List<SecurityPrice>.of(prices),
      latest: latest,
      updatedAt: updatedAt ?? this.updatedAt,
      events: List<SecurityEvent>.of(events),
      preservedChildrenXml: List<String>.of(preservedChildrenXml),
      preservedProtobufFields: List<Uint8List>.of(preservedProtobufFields),
    );
    copy._cachedPriceDayKeys.addAll(_cachedPriceDayKeys);
    copy._persistedPriceBackups.addAll(_persistedPriceBackups);
    copy._hasSplitAdjustedCachedPrices = _hasSplitAdjustedCachedPrices;
    copy._persistedLatest = _persistedLatest;
    copy._hasCachedLatest = _hasCachedLatest;
    copy._persistedUpdatedAt = _persistedUpdatedAt;
    copy._hasPersistedUpdatedAtBackup = _hasPersistedUpdatedAtBackup;
    copy._cachedLatestFetchedAt = _cachedLatestFetchedAt;
    return copy;
  }

  /// Returns the quote price on or immediately before [date] in O(log P) via binary search,
  /// or `null` if [date] predates all available quotes (never backfills future prices).
  /// Assumes [prices] is sorted ascending by date (enforced on load & upsert).
  double? getPriceOnOrNull(DateTime date) {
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

    return best?.value;
  }

  /// Returns the quote price on or immediately before [date] in O(log P) via binary search,
  /// or `0.0` if no quote exists on or before [date] (never backfills future prices).
  double getPriceOn(DateTime date) => getPriceOnOrNull(date) ?? 0.0;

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

  /// Adds or replaces a persisted price on the given date, keeping prices sorted ascending
  /// and deduplicated by calendar day.
  void upsertPrice(DateTime date, double price) {
    if (!price.isFinite || price <= 0) {
      throw ArgumentError.value(price, 'price', 'Price must be a finite positive number');
    }
    final day = DateTime(date.year, date.month, date.day);
    final k = _dayKey(day);
    final newPrice = SecurityPrice.fromDouble(date: day, price: price);
    prices.removeWhere((p) => _dayKey(p.date) == k);
    prices.add(newPrice);
    prices.sort((a, b) => _dayKey(a.date).compareTo(_dayKey(b.date)));
    _cachedPriceDayKeys.remove(k);
    _persistedPriceBackups.remove(k);
    if (latest == null || k >= _dayKey(latest!.date)) {
      final prev = latest;
      final sameLatestDay = prev != null && _dayKey(prev.date) == k;
      latest = LatestSecurityPrice(
        date: day,
        valueRaw: newPrice.valueRaw,
        highRaw: sameLatestDay ? prev.highRaw : -1,
        lowRaw: sameLatestDay ? prev.lowRaw : -1,
        volume: sameLatestDay ? prev.volume : -1,
        preservedChildrenXml: prev?.preservedChildrenXml.toList(),
        preservedProtobufFields: prev?.preservedProtobufFields.toList(),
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
      if (!entry.value.isFinite || entry.value <= 0) continue;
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
    if (newest != null && (latest == null || _dayKey(newest.date) >= _dayKey(latest!.date))) {
      final prev = latest;
      final sameLatestDay = prev != null && _dayKey(prev.date) == _dayKey(newest.date);
      latest = LatestSecurityPrice(
        date: newest.date,
        valueRaw: newest.valueRaw,
        highRaw: sameLatestDay ? prev.highRaw : -1,
        lowRaw: sameLatestDay ? prev.lowRaw : -1,
        volume: sameLatestDay ? prev.volume : -1,
        preservedChildrenXml: prev?.preservedChildrenXml.toList(),
        preservedProtobufFields: prev?.preservedProtobufFields.toList(),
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
    bool isSplitAdjusted = false,
  }) {
    if (batch.isEmpty) return false;
    final byDayKey = <int, SecurityPrice>{
      for (final p in prices) _dayKey(p.date): p,
    };
    bool changed = false;
    SecurityPrice? newest;
    for (final entry in batch.entries) {
      if (!entry.value.isFinite || entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      final k = _dayKey(day);
      final existing = byDayKey[k];
      if (existing != null && !overwriteExisting) continue;
      final sp = SecurityPrice.fromDouble(date: day, price: entry.value);
      if (newest == null || !sp.date.isBefore(newest.date)) {
        newest = sp;
      }
      if (existing != null && existing.valueRaw == sp.valueRaw) {
        if (isSplitAdjusted) {
          _cachedPriceDayKeys.add(k);
        }
        continue;
      }
      if (existing != null && !_cachedPriceDayKeys.contains(k)) {
        _persistedPriceBackups.putIfAbsent(k, () => existing);
      }
      _cachedPriceDayKeys.add(k);
      byDayKey[k] = sp;
      changed = true;
    }
    if (isSplitAdjusted && _cachedPriceDayKeys.isNotEmpty) {
      _hasSplitAdjustedCachedPrices = true;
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
      if (applyCachedLatestPrice(newest.date, newest.value)) {
        changed = true;
      }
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
    if (!price.isFinite || price <= 0) return false;
    final day = DateTime(date.year, date.month, date.day);
    final newKey = _dayKey(day);
    if (latest != null) {
      final curKey = _dayKey(latest!.date);
      if (newKey < curKey) return false;
      if (newKey == curKey && !allowSameDayOverwrite) return false;
    }
    if (!_hasCachedLatest) {
      _persistedLatest = latest;
      _hasCachedLatest = true;
    }
    _backupUpdatedAtIfNeeded();
    final prev = latest;
    final sameLatestDay = prev != null && _dayKey(prev.date) == newKey;
    final nextHighRaw = (high != null && high.isFinite && high > 0)
        ? PpScale.doubleToPrice(high)
        : (sameLatestDay ? prev.highRaw : -1);
    final nextLowRaw = (low != null && low.isFinite && low > 0)
        ? PpScale.doubleToPrice(low)
        : (sameLatestDay ? prev.lowRaw : -1);
    final nextVolume = (volume != null && volume >= 0)
        ? volume
        : (sameLatestDay ? prev.volume : -1);
    latest = LatestSecurityPrice(
      date: day,
      valueRaw: PpScale.doubleToPrice(price),
      highRaw: nextHighRaw,
      lowRaw: nextLowRaw,
      volume: nextVolume,
      preservedChildrenXml: prev?.preservedChildrenXml.toList(),
      preservedProtobufFields: prev?.preservedProtobufFields.toList(),
    );
    _cachedLatestFetchedAt = fetchedAt ?? DateTime.now().toUtc();
    updatedAt = DateTime.now();
    return true;
  }

  /// Marks all currently loaded/fetched prices as persisted in the master file.
  void markAllPricesPersisted() {
    _cachedPriceDayKeys.clear();
    _persistedPriceBackups.clear();
    _hasSplitAdjustedCachedPrices = false;
    _persistedLatest = null;
    _hasCachedLatest = false;
    _persistedUpdatedAt = null;
    _hasPersistedUpdatedAtBackup = false;
    _cachedLatestFetchedAt = null;
  }

  /// Captures a complete rollback closure for all price & cache provenance state
  /// so failed persistence restores [Security] cleanly in memory.
  void Function() capturePriceSnapshot() {
    final prevPrices = List<SecurityPrice>.of(prices);
    final prevLatest = latest;
    final prevUpdatedAt = updatedAt;
    final prevCachedKeys = Set<int>.of(_cachedPriceDayKeys);
    final prevBackups = Map<int, SecurityPrice>.of(_persistedPriceBackups);
    final prevHasSplitAdjustedCached = _hasSplitAdjustedCachedPrices;
    final prevPersistedLatest = _persistedLatest;
    final prevHasCachedLatest = _hasCachedLatest;
    final prevPersistedUpdatedAt = _persistedUpdatedAt;
    final prevHasPersistedUpdatedAtBackup = _hasPersistedUpdatedAtBackup;
    final prevCachedLatestFetchedAt = _cachedLatestFetchedAt;
    return () {
      prices
        ..clear()
        ..addAll(prevPrices);
      latest = prevLatest;
      updatedAt = prevUpdatedAt;
      _cachedPriceDayKeys
        ..clear()
        ..addAll(prevCachedKeys);
      _persistedPriceBackups
        ..clear()
        ..addAll(prevBackups);
      _hasSplitAdjustedCachedPrices = prevHasSplitAdjustedCached;
      _persistedLatest = prevPersistedLatest;
      _hasCachedLatest = prevHasCachedLatest;
      _persistedUpdatedAt = prevPersistedUpdatedAt;
      _hasPersistedUpdatedAtBackup = prevHasPersistedUpdatedAtBackup;
      _cachedLatestFetchedAt = prevCachedLatestFetchedAt;
    };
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
      if (_hasSplitAdjustedCachedPrices && cachedPrices.isNotEmpty) 'splitAdjusted': true,
      'latest': ?cachedLatestJson,
    };
  }
}

class Watchlist {
  /// Stable in-memory identity token used to preserve XStream references
  /// across list deletions/reordering (never serialized to XML or Protobuf).
  String internalId;
  String name;
  final List<String> securityUuids;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Watchlist({
    String? internalId,
    required this.name,
    List<String>? securityUuids,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : internalId = internalId ?? _uuid.v4(),
        securityUuids = securityUuids ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];
}

