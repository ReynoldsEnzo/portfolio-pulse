import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../domain/models/portfolio_models.dart';

class QuoteUpdateSummary {
  final int updatedSecurities;
  final int updatedFxPairs;
  final List<String> errors;
  final Set<String> updatedSecurityUuids;

  QuoteUpdateSummary({
    required this.updatedSecurities,
    required this.updatedFxPairs,
    required this.errors,
    Set<String>? updatedSecurityUuids,
  }) : updatedSecurityUuids = updatedSecurityUuids ?? const {};
}

/// Fetches latest & historical prices from Yahoo Finance (in parallel batches)
/// and CoinGecko (in a single batched HTTP call per currency to avoid 429 limits),
/// plus live FX rates for multi-currency portfolios.
class LiveQuoteService {
  static const int _maxConcurrency = 6;
  static const String _userAgent = 'Mozilla/5.0 (Linux; Android 14) PortfolioPulse/1.6';
  final http.Client _http;
  final DateTime Function() _now;

  LiveQuoteService({
    http.Client? httpClient,
    DateTime Function()? nowProvider,
  })  : _http = httpClient ?? http.Client(),
        _now = nowProvider ?? DateTime.now;

  void close() => _http.close();

  /// Returns `true` only for securities configured with a Yahoo Finance feed
  /// (`YAHOO`, `YAHOO-ADJUSTEDCLOSE`) or an unset (`null`/empty) feed.
  /// Desktop-configured feeds such as `PORTFOLIO-REPORT`, `PP`, `GENERIC_HTML_TABLE`,
  /// `ALPHAVANTAGE`, `LEEKS`, `EUROSTATHICP`, `MANUAL`, `NONE`, etc. are excluded.
  static bool isYahooFeed(String? feed) {
    final normalized = feed?.trim().toUpperCase();
    return normalized == null ||
        normalized.isEmpty ||
        normalized == 'YAHOO' ||
        normalized == 'YAHOO-ADJUSTEDCLOSE';
  }

  static bool isYahooAdjustedCloseFeed(String? feed) =>
      feed?.trim().toUpperCase() == 'YAHOO-ADJUSTEDCLOSE';

  static bool isCoinGeckoFeed(String? feed) =>
      feed?.trim().toUpperCase() == 'COINGECKO';

  static bool isSupportedMobileFeed(String? feed) =>
      isYahooFeed(feed) || isCoinGeckoFeed(feed);

  /// Whether Yahoo's intraday `regularMarketPrice` is allowed to update [sec.latest].
  static bool canUpdateLatestFromYahoo(Security sec) {
    if (!isYahooFeed(sec.feed)) return false;
    final lf = sec.latestFeed?.trim().toUpperCase();
    if (lf == null || lf.isEmpty || lf == 'SAME') return true;
    return isYahooFeed(lf);
  }

  /// Standard UTC offsets (in seconds) for major stock exchange IANA timezones,
  /// used as a fallback if Yahoo omits `meta.gmtoffset`.
  static const Map<String, int> _exchangeTimezoneOffsets = {
    'UTC': 0,
    'GMT': 0,
    'Europe/London': 0,
    'Europe/Dublin': 0,
    'Europe/Lisbon': 0,
    'Europe/Berlin': 3600,
    'Europe/Frankfurt': 3600,
    'Europe/Paris': 3600,
    'Europe/Amsterdam': 3600,
    'Europe/Brussels': 3600,
    'Europe/Zurich': 3600,
    'Europe/Vienna': 3600,
    'Europe/Milan': 3600,
    'Europe/Rome': 3600,
    'Europe/Madrid': 3600,
    'Europe/Stockholm': 3600,
    'Europe/Oslo': 3600,
    'Europe/Copenhagen': 3600,
    'Europe/Warsaw': 3600,
    'Europe/Helsinki': 7200,
    'Europe/Athens': 7200,
    'Africa/Johannesburg': 7200,
    'Asia/Jerusalem': 7200,
    'Asia/Tel_Aviv': 7200,
    'Asia/Dubai': 14400,
    'Asia/Kolkata': 19800,
    'Asia/Calcutta': 19800,
    'Asia/Bangkok': 25200,
    'Asia/Jakarta': 25200,
    'Asia/Hong_Kong': 28800,
    'Asia/Shanghai': 28800,
    'Asia/Singapore': 28800,
    'Asia/Taipei': 28800,
    'Asia/Kuala_Lumpur': 28800,
    'Asia/Tokyo': 32400,
    'Asia/Seoul': 32400,
    'Australia/Sydney': 36000,
    'Australia/Melbourne': 36000,
    'Australia/Brisbane': 36000,
    'Pacific/Auckland': 43200,
    'America/Sao_Paulo': -10800,
    'America/Argentina/Buenos_Aires': -10800,
    'America/New_York': -18000,
    'America/Toronto': -18000,
    'America/Chicago': -21600,
    'America/Mexico_City': -21600,
    'America/Denver': -25200,
    'America/Los_Angeles': -28800,
    'America/Vancouver': -28800,
  };

  /// Converts a Unix timestamp (seconds) into the exchange's local calendar date
  /// using `meta.gmtoffset` (preferred) or `meta.exchangeTimezoneName`.
  /// Prevents exchanges that open before 00:00 UTC (e.g. ASX, NZX) from shifting by a day.
  static DateTime exchangeLocalDate(
    int epochSeconds, {
    int? gmtOffsetSeconds,
    String? exchangeTimezoneName,
  }) {
    final offset = gmtOffsetSeconds ??
        (exchangeTimezoneName != null ? _exchangeTimezoneOffsets[exchangeTimezoneName] : null) ??
        0;
    final shifted = DateTime.fromMillisecondsSinceEpoch(
      (epochSeconds + offset) * 1000,
      isUtc: true,
    );
    return DateTime(shifted.year, shifted.month, shifted.day);
  }

  /// Computes the multiplicative scale factor to convert a Yahoo Finance price in
  /// [yahooCurrency] into [securityCurrency], or returns `null` when the underlying
  /// major currencies differ (e.g. Yahoo returned `USD` for an `EUR` security).
  static double? resolveYahooCurrencyScale({
    required String? yahooCurrency,
    required String securityCurrency,
  }) {
    final yRaw = yahooCurrency?.trim();
    final sRaw = securityCurrency.trim();
    if (yRaw == null || yRaw.isEmpty || sRaw.isEmpty) return 1.0;

    final yUnit = PortfolioClient.resolveCurrencyUnit(yRaw);
    final sUnit = PortfolioClient.resolveCurrencyUnit(sRaw);
    if (yUnit.major != sUnit.major) return null;
    return sUnit.divisor / yUnit.divisor;
  }

  static int? _extractGmtOffset(Map<String, dynamic>? meta) {
    final direct = meta?['gmtoffset'];
    if (direct is num) return direct.toInt();
    final tradingPeriod = meta?['currentTradingPeriod'] as Map<String, dynamic>?;
    final regular = tradingPeriod?['regular'] as Map<String, dynamic>?;
    final regOffset = regular?['gmtoffset'];
    if (regOffset is num) return regOffset.toInt();
    return null;
  }

  Future<QuoteUpdateSummary> updateAllQuotes(PortfolioClient client) async {
    int updatedSec = 0;
    int updatedFx = 0;
    final errors = <String>[];
    final updatedUuids = <String>{};

    final coinGeckoSecs = <Security>[];
    final yahooSecs = <Security>[];
    for (final sec in client.securities) {
      if (sec.isRetired) continue;
      if (isCoinGeckoFeed(sec.feed)) {
        coinGeckoSecs.add(sec);
      } else if (isYahooFeed(sec.feed) &&
          sec.tickerSymbol != null &&
          sec.tickerSymbol!.trim().isNotEmpty) {
        yahooSecs.add(sec);
      }
    }

    // 1a. Batch all CoinGecko securities into 1 HTTP call (avoids HTTP 429 rate-limits)
    if (coinGeckoSecs.isNotEmpty) {
      try {
        final updatedCoinUuids = await _updateCoinGeckoBatch(coinGeckoSecs, errors);
        updatedSec += updatedCoinUuids.length;
        updatedUuids.addAll(updatedCoinUuids);
      } catch (e) {
        errors.add('CoinGecko: $e');
      }
    }

    // Determine earliest transaction dates so new or partially-populated securities
    // and FX pairs backfill history back to first activity (1Y-5Y / max).
    final earliestTxBySec = <String, DateTime>{};
    final earliestTxByCurr = <String, DateTime>{};
    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        final d = DateTime(tx.date.year, tx.date.month, tx.date.day);
        final prevSec = earliestTxBySec[tx.securityUuid];
        if (prevSec == null || d.isBefore(prevSec)) {
          earliestTxBySec[tx.securityUuid] = d;
        }
        final major = PortfolioClient.resolveCurrencyUnit(tx.currencyCode).major;
        if (major.isNotEmpty) {
          final prevC = earliestTxByCurr[major];
          if (prevC == null || d.isBefore(prevC)) earliestTxByCurr[major] = d;
        }
      }
    }
    for (final a in client.accounts) {
      for (final tx in a.transactions) {
        final d = DateTime(tx.date.year, tx.date.month, tx.date.day);
        final major = PortfolioClient.resolveCurrencyUnit(tx.currencyCode).major;
        if (major.isNotEmpty) {
          final prevC = earliestTxByCurr[major];
          if (prevC == null || d.isBefore(prevC)) earliestTxByCurr[major] = d;
        }
      }
    }

    // 1b. Update Yahoo Finance securities in parallel batches (O(P log P) batch upsert)
    for (int i = 0; i < yahooSecs.length; i += _maxConcurrency) {
      final batch = yahooSecs.sublist(
        i,
        (i + _maxConcurrency < yahooSecs.length) ? i + _maxConcurrency : yahooSecs.length,
      );
      await Future.wait(
        batch.map((sec) async {
          try {
            final ok = await _updateFromYahoo(
              sec,
              earliestNeededDate: earliestTxBySec[sec.uuid],
            );
            if (ok) {
              updatedSec++;
              updatedUuids.add(sec.uuid);
            }
          } catch (e) {
            errors.add('${sec.name}: $e');
          }
        }),
      );
    }

    // 2. Update FX pairs in parallel for all foreign major currencies
    //    (resolves minor-unit codes like GBp/GBX -> GBP, ZAc -> ZAR, ILA -> ILS, USc -> USD
    //    so Yahoo is queried for GBPEUR=X instead of 404 GBXEUR=X).
    final baseMajor = PortfolioClient.resolveCurrencyUnit(client.baseCurrency).major;
    final foreignCurrencies = <String>{};
    void addForeignMajor(String rawCode) {
      final major = PortfolioClient.resolveCurrencyUnit(rawCode).major;
      if (major.isNotEmpty && major != baseMajor) {
        foreignCurrencies.add(major);
      }
    }
    for (final s in client.securities) {
      addForeignMajor(s.currencyCode);
    }
    for (final a in client.accounts) {
      addForeignMajor(a.currencyCode);
    }

    final fxList = foreignCurrencies.toList();
    for (int i = 0; i < fxList.length; i += _maxConcurrency) {
      final batch = fxList.sublist(
        i,
        (i + _maxConcurrency < fxList.length) ? i + _maxConcurrency : fxList.length,
      );
      await Future.wait(
        batch.map((curr) async {
          try {
            final ok = await _updateYahooFxPair(
              client,
              curr,
              baseMajor,
              earliestNeededDate: earliestTxByCurr[curr],
            );
            if (ok) updatedFx++;
          } catch (e) {
            errors.add('FX $curr/$baseMajor: $e');
          }
        }),
      );
    }

    return QuoteUpdateSummary(
      updatedSecurities: updatedSec,
      updatedFxPairs: updatedFx,
      errors: errors,
      updatedSecurityUuids: updatedUuids,
    );
  }

  /// Picks an adaptive Yahoo Finance range so both recent gaps and missing
  /// historical depth (e.g. a new security with only 1 quote today, or quotes
  /// starting after the earliest transaction) are backfilled properly.
  static String chooseAdaptiveRange(
    DateTime? lastPriceDate, {
    DateTime? firstPriceDate,
    int? existingPriceCount,
    DateTime? earliestNeededDate,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    if (lastPriceDate == null) {
      if (earliestNeededDate != null &&
          refNow.difference(earliestNeededDate).inDays > 365 * 5) {
        return 'max';
      }
      return '5y';
    }

    int requiredDays = refNow.difference(lastPriceDate).inDays;

    // Backfill 5Y history when stored history is too sparse/short (e.g. a new security
    // with 1 quote today has gapDays == 0, which previously fetched only '1mo' forever).
    if (existingPriceCount != null && existingPriceCount < 20) {
      if (requiredDays < 365 * 2) requiredDays = 365 * 2;
    }
    if (firstPriceDate != null) {
      final spanDays = lastPriceDate.difference(firstPriceDate).inDays;
      if (spanDays < 300 && requiredDays < 365 * 2) {
        requiredDays = 365 * 2;
      }
      if (earliestNeededDate != null && firstPriceDate.isAfter(earliestNeededDate)) {
        final neededDays = refNow.difference(earliestNeededDate).inDays;
        if (neededDays > requiredDays) requiredDays = neededDays;
      }
    } else if (earliestNeededDate != null) {
      final neededDays = refNow.difference(earliestNeededDate).inDays;
      if (neededDays > requiredDays) requiredDays = neededDays;
    }

    if (requiredDays <= 25) return '1mo';
    if (requiredDays <= 80) return '3mo';
    if (requiredDays <= 340) return '1y';
    if (requiredDays <= 365 * 5) return '5y';
    return 'max';
  }

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  Future<
      ({
        Map<String, dynamic>? meta,
        Map<DateTime, double> batch,
        DateTime? earliestDate,
        DateTime? newestDate,
        int? gmtOffset,
        String? tzName,
        double scale,
        bool hasSplitEvent,
      })?> _fetchYahooChart(
    Security sec,
    String symbol,
    String range,
    DateTime now,
  ) async {
    final uri = Uri.parse(
      'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=$range&interval=1d&events=splits',
    );
    final res = await _http.get(uri, headers: {
      'User-Agent': _userAgent,
    }).timeout(const Duration(seconds: 12));

    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final chart = json['chart'] as Map<String, dynamic>?;
    final results = chart?['result'] as List<dynamic>?;
    if (results == null || results.isEmpty) return null;

    final first = results.first as Map<String, dynamic>;
    final meta = first['meta'] as Map<String, dynamic>?;

    final yahooCurrency = meta?['currency'] as String?;
    final scale = resolveYahooCurrencyScale(
      yahooCurrency: yahooCurrency,
      securityCurrency: sec.currencyCode,
    );
    if (scale == null) {
      throw FormatException(
        'Currency mismatch (Yahoo $yahooCurrency vs ${sec.currencyCode})',
      );
    }

    final gmtOffset = _extractGmtOffset(meta);
    final tzName = meta?['exchangeTimezoneName'] as String?;

    final regularPeriod = (meta?['currentTradingPeriod'] as Map<String, dynamic>?)?['regular']
        as Map<String, dynamic>?;
    final regularStart = (regularPeriod?['start'] as num?)?.toInt();
    final regularEnd = (regularPeriod?['end'] as num?)?.toInt();
    final nowEpochSec = now.toUtc().millisecondsSinceEpoch ~/ 1000;
    final marketCurrentlyOpen = regularStart != null &&
        regularEnd != null &&
        nowEpochSec >= regularStart &&
        nowEpochSec < regularEnd;

    final timestamps = (first['timestamp'] as List<dynamic>?)?.cast<num>();
    final indicators = first['indicators'] as Map<String, dynamic>?;
    List<dynamic>? closes;
    if (isYahooAdjustedCloseFeed(sec.feed)) {
      final adjList = indicators?['adjclose'] as List<dynamic>?;
      final adjFirst =
          (adjList != null && adjList.isNotEmpty) ? adjList.first as Map<String, dynamic>? : null;
      closes = adjFirst?['adjclose'] as List<dynamic>?;
    }
    if (closes == null) {
      final quoteList = indicators?['quote'] as List<dynamic>?;
      final quoteFirst = (quoteList != null && quoteList.isNotEmpty)
          ? quoteList.first as Map<String, dynamic>?
          : null;
      closes = quoteFirst?['close'] as List<dynamic>?;
    }

    final events = first['events'] as Map<String, dynamic>?;
    final splits = events?['splits'] as Map<String, dynamic>?;
    final hasSplitEvent = splits != null && splits.isNotEmpty;

    final batch = <DateTime, double>{};
    DateTime? earliestHistoricalDate;
    DateTime? newestHistoricalDate;
    if (timestamps != null && closes != null) {
      for (int i = 0; i < timestamps.length && i < closes.length; i++) {
        final closeVal = closes[i];
        if (closeVal is num && closeVal > 0 && !closeVal.isNaN && !closeVal.isInfinite) {
          final ts = timestamps[i].toInt();
          // Skip today's incomplete intraday bar while the exchange is still open;
          // intraday prices belong in `<latest>` via `regularMarketPrice`.
          if (marketCurrentlyOpen && ts >= regularStart) continue;
          final day = exchangeLocalDate(
            ts,
            gmtOffsetSeconds: gmtOffset,
            exchangeTimezoneName: tzName,
          );
          batch[day] = closeVal.toDouble() * scale;
          if (earliestHistoricalDate == null || day.isBefore(earliestHistoricalDate)) {
            earliestHistoricalDate = day;
          }
          if (newestHistoricalDate == null || day.isAfter(newestHistoricalDate)) {
            newestHistoricalDate = day;
          }
        }
      }
    }

    return (
      meta: meta,
      batch: batch,
      earliestDate: earliestHistoricalDate,
      newestDate: newestHistoricalDate,
      gmtOffset: gmtOffset,
      tzName: tzName,
      scale: scale,
      hasSplitEvent: hasSplitEvent,
    );
  }

  Future<bool> _updateFromYahoo(
    Security sec, {
    DateTime? earliestNeededDate,
  }) async {
    final symbol = Uri.encodeComponent(sec.tickerSymbol!.trim());
    final now = _now();
    final firstStored = sec.prices.isNotEmpty ? sec.prices.first.date : null;
    final lastStored = sec.prices.isNotEmpty ? sec.prices.last.date : null;
    final range = chooseAdaptiveRange(
      lastStored,
      firstPriceDate: firstStored,
      existingPriceCount: sec.prices.length,
      earliestNeededDate: earliestNeededDate,
      now: now,
    );

    final initialFetch = await _fetchYahooChart(sec, symbol, range, now);
    if (initialFetch == null) return false;
    var fetched = initialFetch;

    var batch = Map<DateTime, double>.of(fetched.batch);
    var earliestBatchDate = fetched.earliestDate;
    var newestHistoricalDate = fetched.newestDate;

    // Detect retroactive stock split adjustment (Yahoo v8 divides all historical closes
    // by the split factor). If a short window (e.g. '1mo') overwrites recent prices while
    // leaving older stored prices at pre-split 10x levels, it injects a fake -90% crash cliff!
    if (batch.isNotEmpty && earliestBatchDate != null && sec.prices.isNotEmpty) {
      final hasOlderExistingPrices = sec.prices.first.date.isBefore(earliestBatchDate);
      if (hasOlderExistingPrices) {
        final existingByKey = <int, double>{
          for (final p in sec.prices) _dayKey(p.date): p.value,
        };
        final overlapRatios = <double>[];
        for (final entry in batch.entries) {
          final oldVal = existingByKey[_dayKey(entry.key)];
          if (oldVal != null && oldVal > 1e-9) {
            overlapRatios.add(entry.value / oldVal);
          }
        }
        overlapRatios.sort();
        final double? medianRatio =
            overlapRatios.isNotEmpty ? overlapRatios[overlapRatios.length ~/ 2] : null;
        final bool splitRatioDetected =
            medianRatio != null && (medianRatio - 1.0).abs() > 0.15;

        if (splitRatioDetected || fetched.hasSplitEvent) {
          if (range != 'max') {
            try {
              final fullFetch = await _fetchYahooChart(sec, symbol, 'max', now);
              if (fullFetch != null && fullFetch.batch.isNotEmpty) {
                fetched = fullFetch;
                batch = Map<DateTime, double>.of(fullFetch.batch);
                earliestBatchDate = fullFetch.earliestDate;
                newestHistoricalDate = fullFetch.newestDate;
              }
            } catch (_) {
              // Fall back to rescaling remaining older stored quotes below
            }
          }

          // If stored prices still predate the earliest returned Yahoo quote (e.g. pre-Yahoo
          // manual history or partial feed) and overlapping dates show a consistent split ratio,
          // rescale those older points so no artificial split cliff remains.
          if (earliestBatchDate != null &&
              splitRatioDetected &&
              overlapRatios.every((r) => (r / medianRatio - 1.0).abs() <= 0.10)) {
            for (final p in sec.prices) {
              if (p.date.isBefore(earliestBatchDate)) {
                final day = DateTime(p.date.year, p.date.month, p.date.day);
                batch.putIfAbsent(day, () => p.value * medianRatio);
              }
            }
          }
        }
      }
    }

    final meta = fetched.meta;
    final gmtOffset = fetched.gmtOffset;
    final tzName = fetched.tzName;
    final scale = fetched.scale;
    final nowEpochSec = now.toUtc().millisecondsSinceEpoch ~/ 1000;

    bool updated = false;
    if (batch.isNotEmpty) {
      sec.applyCachedPricesBatch(
        batch,
        overwriteExisting: true,
        updateLatestFromNewest: false,
      );
      updated = true;
    }

    // Store intraday / live regularMarketPrice in `<latest>` (never in historical `prices`).
    if (canUpdateLatestFromYahoo(sec)) {
      final regPrice = meta?['regularMarketPrice'];
      if (regPrice is num && regPrice > 0 && !regPrice.isNaN && !regPrice.isInfinite) {
        final regTime = (meta?['regularMarketTime'] as num?)?.toInt();
        final latestDate = (regTime != null && regTime > 0)
            ? exchangeLocalDate(
                regTime,
                gmtOffsetSeconds: gmtOffset,
                exchangeTimezoneName: tzName,
              )
            : (newestHistoricalDate ??
                exchangeLocalDate(
                  nowEpochSec,
                  gmtOffsetSeconds: gmtOffset,
                  exchangeTimezoneName: tzName,
                ));
        final dayHigh = (meta?['regularMarketDayHigh'] as num?)?.toDouble();
        final dayLow = (meta?['regularMarketDayLow'] as num?)?.toDouble();
        final volume = (meta?['regularMarketVolume'] as num?)?.toInt();
        final appliedLatest = sec.applyCachedLatestPrice(
          latestDate,
          regPrice.toDouble() * scale,
          high: (dayHigh != null && dayHigh > 0) ? dayHigh * scale : null,
          low: (dayLow != null && dayLow > 0) ? dayLow * scale : null,
          volume: volume,
          fetchedAt: now.toUtc(),
        );
        if (appliedLatest) updated = true;
      } else if (newestHistoricalDate != null) {
        final newestVal = batch[newestHistoricalDate]!;
        if (sec.latest == null || newestHistoricalDate.isAfter(sec.latest!.date)) {
          sec.applyCachedLatestPrice(
            newestHistoricalDate,
            newestVal,
            fetchedAt: now.toUtc(),
          );
        }
      }
    }

    return updated;
  }

  /// Resolves CoinGecko coin ID using Portfolio Performance's `onlineId` first,
  /// falling back to `tickerSymbol` or `name`.
  static String resolveCoinGeckoId(Security sec) {
    final online = sec.onlineId?.trim();
    if (online != null && online.isNotEmpty) return online.toLowerCase();
    final ticker = sec.tickerSymbol?.trim();
    if (ticker != null && ticker.isNotEmpty) return ticker.toLowerCase();
    return sec.name.trim().toLowerCase();
  }

  Future<Set<String>> _updateCoinGeckoBatch(List<Security> secs, List<String> errors) async {
    final ids = secs.map(resolveCoinGeckoId).toSet().join(',');
    final currencies = secs
        .map((s) => PortfolioClient.resolveCurrencyUnit(s.currencyCode).major.toLowerCase())
        .where((c) => c.isNotEmpty)
        .toSet()
        .join(',');
    final uri = Uri.parse(
      'https://api.coingecko.com/api/v3/simple/price?ids=${Uri.encodeComponent(ids)}&vs_currencies=${Uri.encodeComponent(currencies)}',
    );
    final res = await _http.get(uri, headers: {'User-Agent': _userAgent}).timeout(
      const Duration(seconds: 12),
    );
    if (res.statusCode != 200) {
      errors.add('CoinGecko: HTTP ${res.statusCode}');
      return const {};
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final now = _now();
    final today = DateTime(now.year, now.month, now.day);
    final updatedUuids = <String>{};
    for (final sec in secs) {
      final coinId = resolveCoinGeckoId(sec);
      final unit = PortfolioClient.resolveCurrencyUnit(sec.currencyCode);
      final vs = unit.major.toLowerCase();
      final coinData = json[coinId] as Map<String, dynamic>?;
      final price = coinData?[vs];
      if (price is num && price > 0) {
        // CoinGecko `/simple/price` is an intraday spot quote -> store in `<latest>`,
        // not as a historical daily close.
        if (sec.applyCachedLatestPrice(
          today,
          price.toDouble() * unit.divisor,
          fetchedAt: now.toUtc(),
        )) {
          updatedUuids.add(sec.uuid);
        }
      }
    }
    return updatedUuids;
  }

  /// Fetches FX rates for [from]/[to] from Yahoo Finance.
  /// Falls back to the inverse pair (`$to$from=X`) when the direct pair is unavailable,
  /// and to USD cross-pair legs (`$from/USD` + `USD/$to`) so [PortfolioClient.getExchangeRateInfo]
  /// can triangulate minor/exotic currency pairs without falling back to `1.0`.
  Future<bool> _updateYahooFxPair(
    PortfolioClient client,
    String from,
    String to, {
    DateTime? earliestNeededDate,
  }) async {
    final fromMajor = PortfolioClient.resolveCurrencyUnit(from).major;
    final toMajor = PortfolioClient.resolveCurrencyUnit(to).major;
    if (fromMajor.isEmpty || toMajor.isEmpty || fromMajor == toMajor) return false;

    Object? primaryError;
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        fromMajor,
        toMajor,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } catch (e) {
      primaryError = e;
    }

    // Fallback 1: inverse pair (e.g. EURKRW=X when KRWEUR=X returns 404)
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        toMajor,
        fromMajor,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } catch (_) {
      // Fall through to USD triangulation
    }

    // Fallback 2: USD cross-pair legs so client.getExchangeRateInfo triangulates
    if (fromMajor != 'USD' && toMajor != 'USD') {
      final leg1 = await _fetchYahooFxEitherDirection(
        client,
        fromMajor,
        'USD',
        earliestNeededDate: earliestNeededDate,
      );
      final leg2 = leg1
          ? await _fetchYahooFxEitherDirection(
              client,
              'USD',
              toMajor,
              earliestNeededDate: earliestNeededDate,
            )
          : false;
      if (leg1 && leg2) return true;
    }

    if (primaryError != null) throw primaryError;
    return false;
  }

  Future<bool> _fetchYahooFxEitherDirection(
    PortfolioClient client,
    String a,
    String b, {
    DateTime? earliestNeededDate,
  }) async {
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        a,
        b,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } catch (_) {}
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        b,
        a,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<bool> _fetchAndStoreYahooFxDirect(
    PortfolioClient client,
    String from,
    String to, {
    DateTime? earliestNeededDate,
  }) async {
    final symbol = Uri.encodeComponent('$from$to=X');
    final pairKey = '$from/$to';
    final existing = client.exchangeRates[pairKey];
    DateTime? firstFxDate;
    DateTime? latestFxDate;
    if (existing != null && existing.isNotEmpty) {
      firstFxDate = existing.keys.reduce((a, b) => a.isBefore(b) ? a : b);
      latestFxDate = existing.keys.reduce((a, b) => a.isAfter(b) ? a : b);
    }
    final range = chooseAdaptiveRange(
      latestFxDate,
      firstPriceDate: firstFxDate,
      existingPriceCount: existing?.length ?? 0,
      earliestNeededDate: earliestNeededDate,
      now: _now(),
    );
    final uri = Uri.parse(
      'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=$range&interval=1d',
    );
    final res = await _http.get(uri, headers: {
      'User-Agent': _userAgent,
    }).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final results = (json['chart'] as Map<String, dynamic>?)?['result'] as List<dynamic>?;
    if (results == null || results.isEmpty) return false;

    final first = results.first as Map<String, dynamic>;
    final meta = first['meta'] as Map<String, dynamic>?;
    final gmtOffset = _extractGmtOffset(meta);
    final tzName = meta?['exchangeTimezoneName'] as String?;
    final timestamps = (first['timestamp'] as List<dynamic>?)?.cast<num>();
    final quotes = ((first['indicators'] as Map<String, dynamic>?)?['quote'] as List<dynamic>?)
        ?.first as Map<String, dynamic>?;
    final closes = quotes?['close'] as List<dynamic>?;

    bool updated = false;
    if (timestamps != null && closes != null) {
      for (int i = 0; i < timestamps.length && i < closes.length; i++) {
        final c = closes[i];
        if (c is num && c > 0 && !c.isNaN && !c.isInfinite) {
          final dt = exchangeLocalDate(
            timestamps[i].toInt(),
            gmtOffsetSeconds: gmtOffset,
            exchangeTimezoneName: tzName,
          );
          client.setExchangeRate(pairKey, dt, c.toDouble());
          updated = true;
        }
      }
    }
    return updated;
  }
}
