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

  /// Minor-unit currency codes mapped to `(majorIsoCode, minorUnitsPerMajor)`.
  /// Case-sensitive keys are checked before uppercasing so `GBp` (pence) is
  /// distinguished from `GBP` (pounds).
  static const Map<String, (String major, double divisor)> _minorUnitCurrencies = {
    'GBp': ('GBP', 100.0),
    'GBX': ('GBP', 100.0),
    'GBx': ('GBP', 100.0),
    'ZAc': ('ZAR', 100.0),
    'ZAC': ('ZAR', 100.0),
    'ILA': ('ILS', 100.0),
    'ILa': ('ILS', 100.0),
    'ILX': ('ILS', 100.0),
    'USc': ('USD', 100.0),
    'USX': ('USD', 100.0),
    'EUc': ('EUR', 100.0),
    'EUX': ('EUR', 100.0),
  };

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

    final yMinor = _minorUnitCurrencies[yRaw];
    final sMinor = _minorUnitCurrencies[sRaw];
    final yMajor = yMinor?.$1 ?? yRaw.toUpperCase();
    final yDiv = yMinor?.$2 ?? 1.0;
    final sMajor = sMinor?.$1 ?? sRaw.toUpperCase();
    final sDiv = sMinor?.$2 ?? 1.0;

    if (yMajor != sMajor) return null;
    return sDiv / yDiv;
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

    // 1b. Update Yahoo Finance securities in parallel batches (O(P log P) batch upsert)
    for (int i = 0; i < yahooSecs.length; i += _maxConcurrency) {
      final batch = yahooSecs.sublist(
        i,
        (i + _maxConcurrency < yahooSecs.length) ? i + _maxConcurrency : yahooSecs.length,
      );
      await Future.wait(
        batch.map((sec) async {
          try {
            final ok = await _updateFromYahoo(sec);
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

    // 2. Update FX pairs in parallel for all foreign currencies
    final foreignCurrencies = <String>{};
    for (final s in client.securities) {
      if (s.currencyCode.toUpperCase() != client.baseCurrency.toUpperCase()) {
        foreignCurrencies.add(s.currencyCode.toUpperCase());
      }
    }
    for (final a in client.accounts) {
      if (a.currencyCode.toUpperCase() != client.baseCurrency.toUpperCase()) {
        foreignCurrencies.add(a.currencyCode.toUpperCase());
      }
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
            final ok = await _updateYahooFxPair(client, curr, client.baseCurrency.toUpperCase());
            if (ok) updatedFx++;
          } catch (e) {
            errors.add('FX $curr/${client.baseCurrency}: $e');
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

  /// Picks an adaptive Yahoo Finance range so historical gaps are always backfilled.
  static String chooseAdaptiveRange(DateTime? lastPriceDate, {DateTime? now}) {
    if (lastPriceDate == null) return '5y';
    final gapDays = (now ?? DateTime.now()).difference(lastPriceDate).inDays;
    if (gapDays <= 25) return '1mo';
    if (gapDays <= 80) return '3mo';
    if (gapDays <= 340) return '1y';
    return '5y';
  }

  Future<bool> _updateFromYahoo(Security sec) async {
    final symbol = Uri.encodeComponent(sec.tickerSymbol!.trim());
    final now = _now();
    final range = chooseAdaptiveRange(sec.latestPriceDate, now: now);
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
    final chart = json['chart'] as Map<String, dynamic>?;
    final results = chart?['result'] as List<dynamic>?;
    if (results == null || results.isEmpty) return false;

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
    final marketCurrentlyOpen =
        regularStart != null && regularEnd != null && nowEpochSec >= regularStart && nowEpochSec < regularEnd;

    final timestamps = (first['timestamp'] as List<dynamic>?)?.cast<num>();
    final indicators = first['indicators'] as Map<String, dynamic>?;
    List<dynamic>? closes;
    if (isYahooAdjustedCloseFeed(sec.feed)) {
      final adjList = indicators?['adjclose'] as List<dynamic>?;
      final adjFirst = (adjList != null && adjList.isNotEmpty)
          ? adjList.first as Map<String, dynamic>?
          : null;
      closes = adjFirst?['adjclose'] as List<dynamic>?;
    }
    if (closes == null) {
      final quoteList = indicators?['quote'] as List<dynamic>?;
      final quoteFirst = (quoteList != null && quoteList.isNotEmpty)
          ? quoteList.first as Map<String, dynamic>?
          : null;
      closes = quoteFirst?['close'] as List<dynamic>?;
    }

    final batch = <DateTime, double>{};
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
          if (newestHistoricalDate == null || day.isAfter(newestHistoricalDate)) {
            newestHistoricalDate = day;
          }
        }
      }
    }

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
    final currencies = secs.map((s) => s.currencyCode.toLowerCase()).toSet().join(',');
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
      final vs = sec.currencyCode.toLowerCase();
      final coinData = json[coinId] as Map<String, dynamic>?;
      final price = coinData?[vs];
      if (price is num && price > 0) {
        // CoinGecko `/simple/price` is an intraday spot quote -> store in `<latest>`,
        // not as a historical daily close.
        if (sec.applyCachedLatestPrice(
          today,
          price.toDouble(),
          fetchedAt: now.toUtc(),
        )) {
          updatedUuids.add(sec.uuid);
        }
      }
    }
    return updatedUuids;
  }

  Future<bool> _updateYahooFxPair(PortfolioClient client, String from, String to) async {
    final symbol = Uri.encodeComponent('$from$to=X');
    final pairKey = '$from/$to';
    final existing = client.exchangeRates[pairKey];
    DateTime? latestFxDate;
    if (existing != null && existing.isNotEmpty) {
      latestFxDate = existing.keys.reduce((a, b) => a.isAfter(b) ? a : b);
    }
    final range = chooseAdaptiveRange(latestFxDate, now: _now());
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
