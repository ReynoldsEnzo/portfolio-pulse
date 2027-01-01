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
    if (num == null || den == null || !num.isFinite || !den.isFinite || num <= 0 || den <= 0) {
      return null;
    }
    final ratio = num / den;
    if (!ratio.isFinite || ratio <= 0) return null;
    return ratio;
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

/// Transient sidecar quote overlay kept cleanly separated from file-persisted
/// [Security] prices so saving `.portfolio` with `includeCachedQuotes: false`
/// never mutates or drops persisted file quotes.
class _SidecarQuoteOverlay {
  final Map<int, SecurityPrice> pricesByDayKey;
  bool isSplitAdjusted;
  LatestSecurityPrice? latest;
  DateTime? latestFetchedAt;
  DateTime? updatedAt;

  _SidecarQuoteOverlay({
    Map<int, SecurityPrice>? pricesByDayKey,
    this.isSplitAdjusted = false,
    this.latest,
    this.latestFetchedAt,
    this.updatedAt,
  }) : pricesByDayKey = pricesByDayKey ?? {};

  bool get isEmpty => pricesByDayKey.isEmpty && latest == null;
  bool get isNotEmpty => !isEmpty;
  bool get hasSplitAdjustedPrices => isSplitAdjusted && pricesByDayKey.isNotEmpty;

  void clear() {
    pricesByDayKey.clear();
    isSplitAdjusted = false;
    latest = null;
    latestFetchedAt = null;
    updatedAt = null;
  }

  _SidecarQuoteOverlay clone() {
    return _SidecarQuoteOverlay(
      pricesByDayKey: Map<int, SecurityPrice>.of(pricesByDayKey),
      isSplitAdjusted: isSplitAdjusted,
      latest: latest,
      latestFetchedAt: latestFetchedAt,
      updatedAt: updatedAt,
    );
  }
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
  final List<SecurityEvent> events;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  // Layer 1: Persisted file state (source of truth for `.portfolio` XML/Protobuf).
  final Map<int, SecurityPrice> _persistedPricesByDayKey;
  LatestSecurityPrice? _persistedLatest;
  DateTime? _persistedUpdatedAt;

  // Layer 2: Sidecar quote cache overlay (in-memory / `quotes_cache.json` provenance).
  final _SidecarQuoteOverlay _sidecar;

  // Lazily built unmodifiable sorted price views, invalidated on mutation.
  List<SecurityPrice>? _persistedPricesCache;
  List<SecurityPrice>? _effectivePricesCache;

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  static Map<int, SecurityPrice> _indexPricesByDayKey(List<SecurityPrice>? raw) {
    if (raw == null || raw.isEmpty) return {};
    final byDayKey = <int, SecurityPrice>{};
    for (final p in raw) {
      byDayKey[_dayKey(p.date)] = p;
    }
    return byDayKey;
  }

  void _invalidatePersistedPricesCache() {
    _persistedPricesCache = null;
    _effectivePricesCache = null;
  }

  void _invalidateEffectivePricesCache() {
    _effectivePricesCache = null;
  }

  /// File-persisted historical prices sorted ascending by calendar day (unmodifiable).
  List<SecurityPrice> get persistedPrices {
    final cached = _persistedPricesCache;
    if (cached != null) return cached;
    if (_persistedPricesByDayKey.isEmpty) {
      return _persistedPricesCache = const [];
    }
    final sortedKeys = _persistedPricesByDayKey.keys.toList()..sort();
    return _persistedPricesCache = List<SecurityPrice>.unmodifiable([
      for (final k in sortedKeys) _persistedPricesByDayKey[k]!,
    ]);
  }

  /// File-persisted `<latest>` quote (untouched by sidecar cache updates).
  LatestSecurityPrice? get persistedLatest => _persistedLatest;

  /// File-persisted `updatedAt` timestamp (untouched by sidecar cache updates).
  DateTime? get persistedUpdatedAt => _persistedUpdatedAt;

  /// Sidecar-cached historical prices only, sorted ascending by calendar day (unmodifiable).
  List<SecurityPrice> get cachedPrices {
    if (_sidecar.pricesByDayKey.isEmpty) return const [];
    final sortedKeys = _sidecar.pricesByDayKey.keys.toList()..sort();
    return List<SecurityPrice>.unmodifiable([
      for (final k in sortedKeys) _sidecar.pricesByDayKey[k]!,
    ]);
  }

  /// Sidecar-cached `<latest>` quote, if any.
  LatestSecurityPrice? get cachedLatest => _sidecar.latest;

  /// Timestamp when [cachedLatest] was fetched, if known.
  DateTime? get cachedLatestFetchedAt => _sidecar.latestFetchedAt;

  /// Effective historical prices (file-persisted prices overlaid by sidecar-cached
  /// quotes), sorted ascending by calendar day (unmodifiable).
  List<SecurityPrice> get prices {
    if (_sidecar.pricesByDayKey.isEmpty) return persistedPrices;
    final cached = _effectivePricesCache;
    if (cached != null) return cached;
    final merged = <int, SecurityPrice>{
      ..._persistedPricesByDayKey,
      ..._sidecar.pricesByDayKey,
    };
    final sortedKeys = merged.keys.toList()..sort();
    return _effectivePricesCache = List<SecurityPrice>.unmodifiable([
      for (final k in sortedKeys) merged[k]!,
    ]);
  }

  /// Effective `<latest>` quote (sidecar overlay when present, else persisted).
  LatestSecurityPrice? get latest => _sidecar.latest ?? _persistedLatest;

  /// Effective `updatedAt` timestamp (latest of persisted and sidecar updates).
  DateTime? get updatedAt {
    final p = _persistedUpdatedAt;
    final c = _sidecar.updatedAt;
    if (c == null) return p;
    if (p == null) return c;
    return c.isAfter(p) ? c : p;
  }

  bool get hasCachedQuotes => _sidecar.isNotEmpty;
  bool get hasSplitAdjustedCachedPrices => _sidecar.hasSplitAdjustedPrices;

  /// Sorts [raw] ascending by calendar day and deduplicates same-day entries
  /// (keeping the last entry per calendar day, matching upper-bound binary search).
  static List<SecurityPrice> sortAndDeduplicatePrices(List<SecurityPrice>? raw) {
    if (raw == null || raw.isEmpty) return [];
    final byDayKey = _indexPricesByDayKey(raw);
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
    LatestSecurityPrice? latest,
    DateTime? updatedAt,
    List<SecurityEvent>? events,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        _persistedPricesByDayKey = _indexPricesByDayKey(prices),
        _persistedLatest = latest,
        _persistedUpdatedAt = updatedAt,
        _sidecar = _SidecarQuoteOverlay(),
        events = events ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  /// Returns a new [Security] instance with updated metadata while preserving
  /// all persisted prices, events, desktop metadata, and sidecar quote cache
  /// provenance, avoiding in-place UI mutations that would defeat CRUD rollback
  /// on save failure.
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
      prices: persistedPrices,
      latest: _persistedLatest,
      updatedAt: updatedAt ?? _persistedUpdatedAt,
      events: List<SecurityEvent>.of(events),
      preservedChildrenXml: List<String>.of(preservedChildrenXml),
      preservedProtobufFields: List<Uint8List>.of(preservedProtobufFields),
    );
    copy._sidecar.pricesByDayKey.addAll(_sidecar.pricesByDayKey);
    copy._sidecar.isSplitAdjusted = _sidecar.isSplitAdjusted;
    copy._sidecar.latest = _sidecar.latest;
    copy._sidecar.latestFetchedAt = _sidecar.latestFetchedAt;
    copy._sidecar.updatedAt = _sidecar.updatedAt;
    return copy;
  }

  /// Returns the quote price on or immediately before [date] in O(log P) via binary search,
  /// or `null` if [date] predates all available quotes (never backfills future prices).
  double? getPriceOnOrNull(DateTime date) {
    final targetKey = _dayKey(date);
    final effectivePrices = prices;

    SecurityPrice? best;
    if (effectivePrices.isNotEmpty) {
      int lo = 0;
      int hi = effectivePrices.length - 1;
      int bestIdx = -1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final k = _dayKey(effectivePrices[mid].date);
        if (k <= targetKey) {
          bestIdx = mid;
          lo = mid + 1;
        } else {
          hi = mid - 1;
        }
      }
      if (bestIdx >= 0) best = effectivePrices[bestIdx];
    }

    final effectiveLatest = latest;
    if (effectiveLatest != null) {
      final latestKey = _dayKey(effectiveLatest.date);
      if (latestKey <= targetKey) {
        final bestKey = best == null ? -1 : _dayKey(best.date);
        if (best == null || latestKey >= bestKey) {
          return effectiveLatest.value;
        }
      }
    }

    return best?.value;
  }

  /// Returns the quote price on or immediately before [date] in O(log P) via binary search,
  /// or `0.0` if no quote exists on or before [date] (never backfills future prices).
  double getPriceOn(DateTime date) => getPriceOnOrNull(date) ?? 0.0;

  double get latestPrice {
    final effectivePrices = prices;
    final effectiveLatest = latest;
    if (effectiveLatest != null) {
      if (effectivePrices.isEmpty) return effectiveLatest.value;
      final lastHist = effectivePrices.last;
      if (_dayKey(effectiveLatest.date) >= _dayKey(lastHist.date)) {
        return effectiveLatest.value;
      }
      return lastHist.value;
    }
    if (effectivePrices.isNotEmpty) return effectivePrices.last.value;
    return 0.0;
  }

  DateTime? get latestPriceDate {
    final effectivePrices = prices;
    final effectiveLatest = latest;
    if (effectiveLatest != null &&
        (effectivePrices.isEmpty ||
            _dayKey(effectiveLatest.date) >= _dayKey(effectivePrices.last.date))) {
      return effectiveLatest.date;
    }
    return effectivePrices.isNotEmpty ? effectivePrices.last.date : null;
  }

  /// Adds or replaces a persisted price on the given date, keeping persisted prices
  /// sorted ascending and deduplicated by calendar day, and removing any sidecar
  /// overlay on that date.
  void upsertPrice(DateTime date, double price) {
    if (!price.isFinite || price <= 0) {
      throw ArgumentError.value(price, 'price', 'Price must be a finite positive number');
    }
    final day = DateTime(date.year, date.month, date.day);
    final k = _dayKey(day);
    final newPrice = SecurityPrice.fromDouble(date: day, price: price);

    _persistedPricesByDayKey[k] = newPrice;
    _sidecar.pricesByDayKey.remove(k);
    if (_sidecar.pricesByDayKey.isEmpty) {
      _sidecar.isSplitAdjusted = false;
    }

    if (_persistedLatest == null || k >= _dayKey(_persistedLatest!.date)) {
      final prev = _persistedLatest;
      final sameLatestDay = prev != null && _dayKey(prev.date) == k;
      _persistedLatest = LatestSecurityPrice(
        date: day,
        valueRaw: newPrice.valueRaw,
        highRaw: sameLatestDay ? prev.highRaw : -1,
        lowRaw: sameLatestDay ? prev.lowRaw : -1,
        volume: sameLatestDay ? prev.volume : -1,
        preservedChildrenXml: prev?.preservedChildrenXml.toList(),
        preservedProtobufFields: prev?.preservedProtobufFields.toList(),
      );
    }
    if (_sidecar.latest != null && k >= _dayKey(_sidecar.latest!.date)) {
      _sidecar.latest = null;
      _sidecar.latestFetchedAt = null;
    }

    _persistedUpdatedAt = DateTime.now();
    if (_sidecar.isEmpty) {
      _sidecar.updatedAt = null;
    }
    _invalidatePersistedPricesCache();
  }

  /// Merges a batch of persisted historical prices in O(P log P), clearing any
  /// sidecar overlay entries superseded by the persisted batch.
  void upsertPricesBatch(Map<DateTime, double> batch) {
    if (batch.isEmpty) return;
    SecurityPrice? newest;
    for (final entry in batch.entries) {
      if (!entry.value.isFinite || entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      final k = _dayKey(day);
      final sp = SecurityPrice.fromDouble(date: day, price: entry.value);
      _persistedPricesByDayKey[k] = sp;
      _sidecar.pricesByDayKey.remove(k);
      if (newest == null || k >= _dayKey(newest.date)) {
        newest = sp;
      }
    }
    if (newest == null) return;

    if (_sidecar.pricesByDayKey.isEmpty) {
      _sidecar.isSplitAdjusted = false;
    }
    final newestKey = _dayKey(newest.date);
    if (_persistedLatest == null || newestKey >= _dayKey(_persistedLatest!.date)) {
      final prev = _persistedLatest;
      final sameLatestDay = prev != null && _dayKey(prev.date) == newestKey;
      _persistedLatest = LatestSecurityPrice(
        date: newest.date,
        valueRaw: newest.valueRaw,
        highRaw: sameLatestDay ? prev.highRaw : -1,
        lowRaw: sameLatestDay ? prev.lowRaw : -1,
        volume: sameLatestDay ? prev.volume : -1,
        preservedChildrenXml: prev?.preservedChildrenXml.toList(),
        preservedProtobufFields: prev?.preservedProtobufFields.toList(),
      );
    }
    if (_sidecar.latest != null && newestKey >= _dayKey(_sidecar.latest!.date)) {
      _sidecar.latest = null;
      _sidecar.latestFetchedAt = null;
    }

    _persistedUpdatedAt = DateTime.now();
    if (_sidecar.isEmpty) {
      _sidecar.updatedAt = null;
    }
    _invalidatePersistedPricesCache();
  }

  /// Merges fetched/cached historical closes into the sidecar overlay without
  /// mutating persisted file prices, so saving with `includeCachedQuotes: false`
  /// always preserves the original persisted `.portfolio` prices cleanly.
  ///
  /// When [replaceExistingCachedPrices] is `true`, clears any prior sidecar
  /// cached historical prices before applying [batch] (used when a new retroactive
  /// split or dividend adjustment rescales the full history).
  ///
  /// Returns `true` if any effective price or latest quote was added or updated.
  bool applyCachedPricesBatch(
    Map<DateTime, double> batch, {
    bool overwriteExisting = true,
    bool updateLatestFromNewest = false,
    bool isSplitAdjusted = false,
    bool replaceExistingCachedPrices = false,
  }) {
    if (batch.isEmpty) return false;

    final validByDayKey = <int, SecurityPrice>{};
    for (final entry in batch.entries) {
      if (!entry.value.isFinite || entry.value <= 0) continue;
      final day = DateTime(entry.key.year, entry.key.month, entry.key.day);
      final k = _dayKey(day);
      validByDayKey[k] = SecurityPrice.fromDouble(date: day, price: entry.value);
    }
    if (validByDayKey.isEmpty) return false;

    bool effectiveChanged = false;
    bool overlayChanged = false;
    Map<int, SecurityPrice>? previousCached;

    if (replaceExistingCachedPrices &&
        (_sidecar.pricesByDayKey.isNotEmpty || _sidecar.latest != null)) {
      if (_sidecar.pricesByDayKey.isNotEmpty) {
        previousCached = Map<int, SecurityPrice>.of(_sidecar.pricesByDayKey);
        for (final oldEntry in previousCached.entries) {
          final replacement = validByDayKey[oldEntry.key];
          final persisted = _persistedPricesByDayKey[oldEntry.key];
          final nextEffective = replacement ?? persisted;
          if (nextEffective == null || nextEffective.valueRaw != oldEntry.value.valueRaw) {
            effectiveChanged = true;
            break;
          }
        }
        _sidecar.pricesByDayKey.clear();
        _sidecar.isSplitAdjusted = false;
        overlayChanged = true;
      }
      if (_sidecar.latest != null) {
        _sidecar.latest = null;
        _sidecar.latestFetchedAt = null;
        effectiveChanged = true;
        overlayChanged = true;
      }
    }

    SecurityPrice? newest;
    for (final entry in validByDayKey.entries) {
      final k = entry.key;
      final sp = entry.value;
      final persisted = _persistedPricesByDayKey[k];
      final cached = _sidecar.pricesByDayKey[k];
      final prevEffective = (previousCached != null ? previousCached[k] : cached) ?? persisted;

      if (prevEffective != null && !overwriteExisting) continue;

      if (newest == null || k >= _dayKey(newest.date)) {
        newest = sp;
      }

      if (isSplitAdjusted) {
        // Keep the full split-adjusted series in the sidecar overlay so
        // `quotes_cache.json` stays self-consistent without ever touching
        // `_persistedPricesByDayKey`.
        if (prevEffective == null || prevEffective.valueRaw != sp.valueRaw) {
          effectiveChanged = true;
        }
        if (cached == null || cached.valueRaw != sp.valueRaw) {
          _sidecar.pricesByDayKey[k] = sp;
          overlayChanged = true;
        }
      } else if (persisted != null && persisted.valueRaw == sp.valueRaw) {
        // Fetched price matches the persisted file price: remove any redundant
        // or stale sidecar overlay on this day without touching persisted state.
        if (prevEffective != null && prevEffective.valueRaw != sp.valueRaw) {
          effectiveChanged = true;
        }
        if (cached != null) {
          if (!_sidecar.isSplitAdjusted) {
            _sidecar.pricesByDayKey.remove(k);
            overlayChanged = true;
          } else if (cached.valueRaw != sp.valueRaw) {
            _sidecar.pricesByDayKey[k] = sp;
            overlayChanged = true;
          }
        }
      } else {
        if (prevEffective == null || prevEffective.valueRaw != sp.valueRaw) {
          effectiveChanged = true;
        }
        if (cached == null || cached.valueRaw != sp.valueRaw) {
          _sidecar.pricesByDayKey[k] = sp;
          overlayChanged = true;
        }
      }
    }

    if (isSplitAdjusted && _sidecar.pricesByDayKey.isNotEmpty) {
      _sidecar.isSplitAdjusted = true;
    } else if (_sidecar.pricesByDayKey.isEmpty) {
      _sidecar.isSplitAdjusted = false;
    }

    if (effectiveChanged || overlayChanged) {
      _invalidateEffectivePricesCache();
    }
    if (_sidecar.isEmpty) {
      _sidecar.updatedAt = null;
    } else if (effectiveChanged) {
      _sidecar.updatedAt = DateTime.now();
    }

    if (updateLatestFromNewest &&
        newest != null &&
        (latest == null || _dayKey(newest.date) > _dayKey(latest!.date))) {
      if (applyCachedLatestPrice(newest.date, newest.value)) {
        effectiveChanged = true;
      }
    }
    return effectiveChanged;
  }

  /// Updates only the sidecar intraday/latest quote without touching historical
  /// prices or persisted file state, so saving with `includeCachedQuotes: false`
  /// leaves the master file clean.
  bool applyCachedLatestPrice(
    DateTime date,
    double price, {
    double? high,
    double? low,
    int? volume,
    DateTime? fetchedAt,
    bool allowSameDayOverwrite = true,
    bool forceOverwrite = false,
  }) {
    if (!price.isFinite || price <= 0) return false;
    final day = DateTime(date.year, date.month, date.day);
    final newKey = _dayKey(day);
    final prev = latest;
    if (prev != null && !forceOverwrite) {
      final curKey = _dayKey(prev.date);
      if (newKey < curKey) return false;
      if (newKey == curKey && !allowSameDayOverwrite) return false;
    }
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
    _sidecar.latest = LatestSecurityPrice(
      date: day,
      valueRaw: PpScale.doubleToPrice(price),
      highRaw: nextHighRaw,
      lowRaw: nextLowRaw,
      volume: nextVolume,
      preservedChildrenXml: prev?.preservedChildrenXml.toList(),
      preservedProtobufFields: prev?.preservedProtobufFields.toList(),
    );
    _sidecar.latestFetchedAt = fetchedAt ?? DateTime.now().toUtc();
    _sidecar.updatedAt = DateTime.now();
    return true;
  }

  /// Discards all transient sidecar-cached quotes, reverting in-memory reads back
  /// to the persisted file prices.
  void clearCachedQuotes() {
    if (_sidecar.isEmpty && _sidecar.updatedAt == null) return;
    _sidecar.clear();
    _invalidateEffectivePricesCache();
  }

  /// Captures the exact sidecar price entries currently present so that after an
  /// asynchronous isolate encode + disk write completes, only the quotes that were
  /// actually encoded are promoted into the persisted layer (concurrent live quotes
  /// arriving mid-save are never wiped or falsely marked persisted).
  ({
    Map<int, int> sidecarPriceValuesByDayKey,
    int? latestDateKey,
    int? latestValueRaw,
    DateTime? latestFetchedAt,
    DateTime? updatedAt,
  }) captureSidecarPersistenceSnapshot() {
    final latestSnap = _sidecar.latest;
    return (
      sidecarPriceValuesByDayKey: {
        for (final e in _sidecar.pricesByDayKey.entries) e.key: e.value.valueRaw,
      },
      latestDateKey: latestSnap != null ? _dayKey(latestSnap.date) : null,
      latestValueRaw: latestSnap?.valueRaw,
      latestFetchedAt: _sidecar.latestFetchedAt,
      updatedAt: _sidecar.updatedAt,
    );
  }

  /// Promotes only the sidecar quotes captured in [snapshot] into the persisted layer,
  /// preserving any newer sidecar quotes fetched concurrently while encoding/saving.
  void markSidecarSnapshotPersisted(
    ({
      Map<int, int> sidecarPriceValuesByDayKey,
      int? latestDateKey,
      int? latestValueRaw,
      DateTime? latestFetchedAt,
      DateTime? updatedAt,
    }) snapshot,
  ) {
    bool persistedChanged = false;
    bool effectiveChanged = false;

    if (snapshot.sidecarPriceValuesByDayKey.isNotEmpty) {
      snapshot.sidecarPriceValuesByDayKey.forEach((dayKey, encodedValRaw) {
        final currentSidecar = _sidecar.pricesByDayKey[dayKey];
        if (currentSidecar != null && currentSidecar.valueRaw == encodedValRaw) {
          _persistedPricesByDayKey[dayKey] = currentSidecar;
          _sidecar.pricesByDayKey.remove(dayKey);
          persistedChanged = true;
          effectiveChanged = true;
        } else {
          // Even if a newer quote replaced the sidecar bar for this day, the encoded
          // value was still persisted to disk.
          final dt = DateTime(dayKey ~/ 10000, (dayKey ~/ 100) % 100, dayKey % 100);
          _persistedPricesByDayKey[dayKey] = SecurityPrice(date: dt, valueRaw: encodedValRaw);
          persistedChanged = true;
        }
      });
    }

    if (snapshot.latestDateKey != null && snapshot.latestValueRaw != null) {
      final curLatest = _sidecar.latest;
      if (curLatest != null &&
          _dayKey(curLatest.date) == snapshot.latestDateKey &&
          curLatest.valueRaw == snapshot.latestValueRaw &&
          _sidecar.latestFetchedAt == snapshot.latestFetchedAt) {
        _persistedLatest = curLatest;
        _sidecar.latest = null;
        _sidecar.latestFetchedAt = null;
        effectiveChanged = true;
      } else {
        final dk = snapshot.latestDateKey!;
        final dt = DateTime(dk ~/ 10000, (dk ~/ 100) % 100, dk % 100);
        _persistedLatest = LatestSecurityPrice(
          date: dt,
          valueRaw: snapshot.latestValueRaw!,
        );
      }
    }

    if (snapshot.updatedAt != null &&
        (_persistedUpdatedAt == null || snapshot.updatedAt!.isAfter(_persistedUpdatedAt!))) {
      _persistedUpdatedAt = snapshot.updatedAt;
    }
    if (_sidecar.updatedAt == snapshot.updatedAt && _sidecar.isEmpty) {
      _sidecar.updatedAt = null;
    }
    if (_sidecar.pricesByDayKey.isEmpty) {
      _sidecar.isSplitAdjusted = false;
    }

    if (persistedChanged) {
      _invalidatePersistedPricesCache();
    } else if (effectiveChanged) {
      _invalidateEffectivePricesCache();
    }
  }

  /// Promotes all sidecar-cached prices, `<latest>`, and `updatedAt` into the
  /// persisted file layer and clears sidecar provenance.
  void markAllPricesPersisted() {
    if (_sidecar.isEmpty && _sidecar.updatedAt == null) return;
    if (_sidecar.pricesByDayKey.isNotEmpty) {
      _persistedPricesByDayKey.addAll(_sidecar.pricesByDayKey);
      _invalidatePersistedPricesCache();
    }
    if (_sidecar.latest != null) {
      _persistedLatest = _sidecar.latest;
    }
    if (_sidecar.updatedAt != null &&
        (_persistedUpdatedAt == null || _sidecar.updatedAt!.isAfter(_persistedUpdatedAt!))) {
      _persistedUpdatedAt = _sidecar.updatedAt;
    }
    _sidecar.clear();
    _invalidateEffectivePricesCache();
  }

  /// Captures a complete rollback closure for all persisted & sidecar price state
  /// so failed persistence restores [Security] cleanly in memory.
  void Function() capturePriceSnapshot() {
    final prevPersistedPrices = Map<int, SecurityPrice>.of(_persistedPricesByDayKey);
    final prevPersistedLatest = _persistedLatest;
    final prevPersistedUpdatedAt = _persistedUpdatedAt;
    final prevSidecar = _sidecar.clone();
    return () {
      _persistedPricesByDayKey
        ..clear()
        ..addAll(prevPersistedPrices);
      _persistedLatest = prevPersistedLatest;
      _persistedUpdatedAt = prevPersistedUpdatedAt;
      _sidecar.pricesByDayKey
        ..clear()
        ..addAll(prevSidecar.pricesByDayKey);
      _sidecar.isSplitAdjusted = prevSidecar.isSplitAdjusted;
      _sidecar.latest = prevSidecar.latest;
      _sidecar.latestFetchedAt = prevSidecar.latestFetchedAt;
      _sidecar.updatedAt = prevSidecar.updatedAt;
      _invalidatePersistedPricesCache();
    };
  }

  /// Historical prices to serialize into XML/Protobuf.
  /// When [includeCached] is `false`, returns only the persisted file prices.
  List<SecurityPrice> pricesForEncoding({bool includeCached = true}) {
    return includeCached ? prices : persistedPrices;
  }

  /// Latest intraday price to serialize into XML/Protobuf.
  LatestSecurityPrice? latestForEncoding({bool includeCached = true}) {
    return includeCached ? latest : _persistedLatest;
  }

  /// `updatedAt` timestamp to serialize into XML/Protobuf.
  DateTime? updatedAtForEncoding({bool includeCached = true}) {
    return includeCached ? updatedAt : _persistedUpdatedAt;
  }

  /// Exports only sidecar-cached historical closes and cached `<latest>` for
  /// persistence in `quotes_cache.json`. Returns `null` if nothing is cached.
  Map<String, dynamic>? exportCachedQuotesJson() {
    if (!hasCachedQuotes) return null;
    final cachedPricesMap = <String, double>{};
    if (_sidecar.pricesByDayKey.isNotEmpty) {
      final sortedKeys = _sidecar.pricesByDayKey.keys.toList()..sort();
      for (final k in sortedKeys) {
        final p = _sidecar.pricesByDayKey[k]!;
        final iso =
            '${p.date.year.toString().padLeft(4, '0')}-${p.date.month.toString().padLeft(2, '0')}-${p.date.day.toString().padLeft(2, '0')}';
        cachedPricesMap[iso] = p.value;
      }
    }
    Map<String, dynamic>? cachedLatestJson;
    final sidecarLatest = _sidecar.latest;
    if (sidecarLatest != null) {
      final ld = sidecarLatest.date;
      final iso =
          '${ld.year.toString().padLeft(4, '0')}-${ld.month.toString().padLeft(2, '0')}-${ld.day.toString().padLeft(2, '0')}';
      cachedLatestJson = {
        'date': iso,
        'value': sidecarLatest.value,
        if (sidecarLatest.highRaw > 0) 'high': PpScale.priceToDouble(sidecarLatest.highRaw),
        if (sidecarLatest.lowRaw > 0) 'low': PpScale.priceToDouble(sidecarLatest.lowRaw),
        if (sidecarLatest.volume >= 0) 'volume': sidecarLatest.volume,
        if (_sidecar.latestFetchedAt != null)
          'fetchedAt': _sidecar.latestFetchedAt!.toUtc().toIso8601String(),
      };
    }
    if (cachedPricesMap.isEmpty && cachedLatestJson == null) return null;
    return {
      if (cachedPricesMap.isNotEmpty) 'prices': cachedPricesMap,
      if (_sidecar.hasSplitAdjustedPrices && cachedPricesMap.isNotEmpty) 'splitAdjusted': true,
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

