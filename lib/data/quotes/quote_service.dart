import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../../domain/models/portfolio_models.dart';

class _YahooRateLimitException implements Exception {
  const _YahooRateLimitException();
  @override
  String toString() => 'HTTP 429';
}

class _FxRefreshCycleState {
  bool rateLimited = false;
  final Map<String, ({int rangeRank, Future<({bool ok, Object? error, bool rateLimited})> future})>
      directResults = {};
  final Set<String> failedPairs = {};
  final Map<String, int> succeededRangeRank = {};

  static int rangeRank(String range) => switch (range) {
        '1mo' => 1,
        '3mo' => 2,
        '1y' => 3,
        '5y' => 4,
        'max' => 5,
        _ => 1,
      };
}

enum _DstRule {
  none,
  eu,
  us,
  au,
  nz,
  il,
}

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
  static const int defaultMaxResponseBytes = 10 * 1024 * 1024; // 10 MB safety cap
  static const Duration defaultRequestTimeout = Duration(seconds: 12);
  static const String _userAgent = 'Mozilla/5.0 (Linux; Android 14) PortfolioPulse/1.13.0';
  final http.Client _http;
  final DateTime Function() _now;
  final int _maxResponseBytes;
  final Duration _requestTimeout;

  LiveQuoteService({
    http.Client? httpClient,
    DateTime Function()? nowProvider,
    int? maxResponseBytes,
    Duration? requestTimeout,
  })  : _http = httpClient ?? http.Client(),
        _now = nowProvider ?? DateTime.now,
        _maxResponseBytes = maxResponseBytes ?? defaultMaxResponseBytes,
        _requestTimeout = requestTimeout ?? defaultRequestTimeout;

  void close() => _http.close();

  Future<({int statusCode, String body})> _getBoundedBody(Uri uri) async {
    final req = http.Request('GET', uri)
      ..followRedirects = true
      ..headers['User-Agent'] = _userAgent;
    final streamed = await _http.send(req).timeout(_requestTimeout);
    final declaredLength = streamed.contentLength;
    if (declaredLength != null && declaredLength > _maxResponseBytes) {
      try {
        await streamed.stream.drain<void>().timeout(const Duration(seconds: 2));
      } catch (_) {}
      throw FormatException(
        'Quote response too large ($declaredLength bytes > $_maxResponseBytes byte limit).',
      );
    }
    final builder = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(_requestTimeout);
    int total = 0;
    await for (final chunk in streamed.stream.timeout(_requestTimeout)) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('Quote response timed out.', _requestTimeout);
      }
      total += chunk.length;
      if (total > _maxResponseBytes) {
        throw FormatException(
          'Quote response too large (> $_maxResponseBytes byte limit).',
        );
      }
      builder.add(chunk);
    }
    return (
      statusCode: streamed.statusCode,
      body: utf8.decode(builder.toBytes(), allowMalformed: true),
    );
  }

  static double? _parseFiniteNum(Object? raw) {
    if (raw is num) {
      final d = raw.toDouble();
      return d.isFinite ? d : null;
    }
    if (raw is String) {
      final parsed = double.tryParse(raw.trim());
      return (parsed != null && parsed.isFinite) ? parsed : null;
    }
    return null;
  }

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
    final lf = sec.latestFeed?.trim().toUpperCase();
    if (lf == null || lf.isEmpty || lf == 'SAME') {
      return isYahooFeed(sec.feed);
    }
    return lf == 'YAHOO' || lf == 'YAHOO-ADJUSTEDCLOSE';
  }

  /// Whether CoinGecko's spot quote is allowed to update [sec.latest].
  static bool canUpdateLatestFromCoinGecko(Security sec) {
    final lf = sec.latestFeed?.trim().toUpperCase();
    if (lf == null || lf.isEmpty || lf == 'SAME') {
      return isCoinGeckoFeed(sec.feed);
    }
    return lf == 'COINGECKO';
  }

  /// Standard UTC offsets (in seconds) and DST rules for major stock exchange
  /// IANA timezones, enabling exact historical date resolution across DST transitions
  /// even when `meta.gmtoffset` reflects only today's offset.
  static const Map<String, ({int stdOffset, _DstRule rule})> _exchangeTimezoneSpecs = {
    'UTC': (stdOffset: 0, rule: _DstRule.none),
    'GMT': (stdOffset: 0, rule: _DstRule.none),
    'Europe/London': (stdOffset: 0, rule: _DstRule.eu),
    'Europe/Dublin': (stdOffset: 0, rule: _DstRule.eu),
    'Europe/Lisbon': (stdOffset: 0, rule: _DstRule.eu),
    'Europe/Berlin': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Frankfurt': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Paris': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Amsterdam': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Brussels': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Zurich': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Vienna': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Milan': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Rome': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Madrid': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Stockholm': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Oslo': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Copenhagen': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Warsaw': (stdOffset: 3600, rule: _DstRule.eu),
    'Europe/Helsinki': (stdOffset: 7200, rule: _DstRule.eu),
    'Europe/Athens': (stdOffset: 7200, rule: _DstRule.eu),
    'Africa/Johannesburg': (stdOffset: 7200, rule: _DstRule.none),
    'Asia/Jerusalem': (stdOffset: 7200, rule: _DstRule.il),
    'Asia/Tel_Aviv': (stdOffset: 7200, rule: _DstRule.il),
    'Asia/Dubai': (stdOffset: 14400, rule: _DstRule.none),
    'Asia/Kolkata': (stdOffset: 19800, rule: _DstRule.none),
    'Asia/Calcutta': (stdOffset: 19800, rule: _DstRule.none),
    'Asia/Bangkok': (stdOffset: 25200, rule: _DstRule.none),
    'Asia/Jakarta': (stdOffset: 25200, rule: _DstRule.none),
    'Asia/Hong_Kong': (stdOffset: 28800, rule: _DstRule.none),
    'Asia/Shanghai': (stdOffset: 28800, rule: _DstRule.none),
    'Asia/Singapore': (stdOffset: 28800, rule: _DstRule.none),
    'Asia/Taipei': (stdOffset: 28800, rule: _DstRule.none),
    'Asia/Kuala_Lumpur': (stdOffset: 28800, rule: _DstRule.none),
    'Asia/Tokyo': (stdOffset: 32400, rule: _DstRule.none),
    'Asia/Seoul': (stdOffset: 32400, rule: _DstRule.none),
    'Australia/Sydney': (stdOffset: 36000, rule: _DstRule.au),
    'Australia/Melbourne': (stdOffset: 36000, rule: _DstRule.au),
    'Australia/Brisbane': (stdOffset: 36000, rule: _DstRule.none),
    'Pacific/Auckland': (stdOffset: 43200, rule: _DstRule.nz),
    'America/Sao_Paulo': (stdOffset: -10800, rule: _DstRule.none),
    'America/Argentina/Buenos_Aires': (stdOffset: -10800, rule: _DstRule.none),
    'America/New_York': (stdOffset: -18000, rule: _DstRule.us),
    'America/Toronto': (stdOffset: -18000, rule: _DstRule.us),
    'America/Chicago': (stdOffset: -21600, rule: _DstRule.us),
    'America/Mexico_City': (stdOffset: -21600, rule: _DstRule.none),
    'America/Denver': (stdOffset: -25200, rule: _DstRule.us),
    'America/Los_Angeles': (stdOffset: -28800, rule: _DstRule.us),
    'America/Vancouver': (stdOffset: -28800, rule: _DstRule.us),
  };

  static int _nthWeekdayDay(int year, int month, int weekday, int n) {
    final firstWeekday = DateTime.utc(year, month, 1).weekday;
    final offset = (weekday - firstWeekday + 7) % 7;
    return 1 + offset + (n - 1) * 7;
  }

  static int _lastWeekdayDay(int year, int month, int weekday) {
    final lastDay = DateTime.utc(year, month + 1, 0);
    final offset = (lastDay.weekday - weekday + 7) % 7;
    return lastDay.day - offset;
  }

  static int _utcSec(int year, int month, int day, int hour) =>
      DateTime.utc(year, month, day, hour).millisecondsSinceEpoch ~/ 1000;

  static bool _isDstAt(int epochSeconds, int stdOffset, _DstRule rule) {
    if (rule == _DstRule.none) return false;
    final approxYear =
        DateTime.fromMillisecondsSinceEpoch((epochSeconds + stdOffset) * 1000, isUtc: true).year;
    switch (rule) {
      case _DstRule.none:
        return false;
      case _DstRule.eu:
        // EU/UK/CH: last Sun of March 01:00 UTC -> last Sun of October 01:00 UTC
        final start = _utcSec(approxYear, 3, _lastWeekdayDay(approxYear, 3, DateTime.sunday), 1);
        final end = _utcSec(approxYear, 10, _lastWeekdayDay(approxYear, 10, DateTime.sunday), 1);
        return epochSeconds >= start && epochSeconds < end;
      case _DstRule.us:
        // US/Canada: since 2007 2nd Sun Mar 02:00 std -> 1st Sun Nov 02:00 dst;
        // pre-2007: 1st Sun Apr 02:00 std -> last Sun Oct 02:00 dst.
        final int start;
        final int end;
        if (approxYear >= 2007) {
          start = _utcSec(approxYear, 3, _nthWeekdayDay(approxYear, 3, DateTime.sunday, 2), 2) -
              stdOffset;
          end = _utcSec(approxYear, 11, _nthWeekdayDay(approxYear, 11, DateTime.sunday, 1), 2) -
              (stdOffset + 3600);
        } else {
          start = _utcSec(approxYear, 4, _nthWeekdayDay(approxYear, 4, DateTime.sunday, 1), 2) -
              stdOffset;
          end = _utcSec(approxYear, 10, _lastWeekdayDay(approxYear, 10, DateTime.sunday), 2) -
              (stdOffset + 3600);
        }
        return epochSeconds >= start && epochSeconds < end;
      case _DstRule.au:
        // Australia (NSW/VIC): 1st Sun Oct 02:00 AEST -> 1st Sun Apr 03:00 AEDT
        final end = _utcSec(approxYear, 4, _nthWeekdayDay(approxYear, 4, DateTime.sunday, 1), 3) -
            (stdOffset + 3600);
        final start = _utcSec(approxYear, 10, _nthWeekdayDay(approxYear, 10, DateTime.sunday, 1), 2) -
            stdOffset;
        return epochSeconds < end || epochSeconds >= start;
      case _DstRule.nz:
        // New Zealand: last Sun Sep 02:00 NZST -> 1st Sun Apr 03:00 NZDT
        final end = _utcSec(approxYear, 4, _nthWeekdayDay(approxYear, 4, DateTime.sunday, 1), 3) -
            (stdOffset + 3600);
        final start = _utcSec(approxYear, 9, _lastWeekdayDay(approxYear, 9, DateTime.sunday), 2) -
            stdOffset;
        return epochSeconds < end || epochSeconds >= start;
      case _DstRule.il:
        // Israel: Friday before last Sun Mar 02:00 IST -> last Sun Oct 02:00 IDT
        final lastSunMar = _lastWeekdayDay(approxYear, 3, DateTime.sunday);
        final start = _utcSec(approxYear, 3, lastSunMar - 2, 2) - stdOffset;
        final end = _utcSec(approxYear, 10, _lastWeekdayDay(approxYear, 10, DateTime.sunday), 2) -
            (stdOffset + 3600);
        return epochSeconds >= start && epochSeconds < end;
    }
  }

  /// Converts a Unix timestamp (seconds) into the exchange's local calendar date
  /// using DST-aware rules for [exchangeTimezoneName] (preferred for historical bars)
  /// or [gmtOffsetSeconds] as fallback when the timezone name is unknown or omitted.
  /// Prevents both exchanges opening before 00:00 UTC (ASX, NZX) and midnight FX bars
  /// (`Europe/London`) from shifting by 1 day across DST transitions.
  static DateTime exchangeLocalDate(
    int epochSeconds, {
    int? gmtOffsetSeconds,
    String? exchangeTimezoneName,
  }) {
    final tzKey = exchangeTimezoneName?.trim();
    final spec = tzKey != null ? _exchangeTimezoneSpecs[tzKey] : null;
    final int offset;
    if (spec != null) {
      offset = spec.stdOffset + (_isDstAt(epochSeconds, spec.stdOffset, spec.rule) ? 3600 : 0);
    } else {
      offset = gmtOffsetSeconds ?? 0;
    }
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
    int updatedFx = 0;
    final errors = <String>[];
    final updatedUuids = <String>{};

    final coinGeckoSecs = <Security>[];
    final yahooSecs = <Security>[];
    for (final sec in client.securities) {
      if (sec.isRetired) continue;
      if (isCoinGeckoFeed(sec.feed) || canUpdateLatestFromCoinGecko(sec)) {
        coinGeckoSecs.add(sec);
      }
      if ((isYahooFeed(sec.feed) || canUpdateLatestFromYahoo(sec)) &&
          sec.tickerSymbol != null &&
          sec.tickerSymbol!.trim().isNotEmpty) {
        yahooSecs.add(sec);
      }
    }

    // Determine earliest transaction dates so new or partially-populated securities
    // and FX pairs backfill history back to first activity (1Y-5Y / max).
    // Include transaction currencies, linked security currencies, AND unit currencies
    // (including forexCurrencyCode) so buying a USD ETF from an EUR account in 2016
    // properly records earliestTxByCurr['USD'] = 2016 and fetches 'max' USD/EUR history.
    final secByUuid = {for (final s in client.securities) s.uuid: s};
    final earliestTxBySec = <String, DateTime>{};
    final earliestTxByCurr = <String, DateTime>{};

    void recordCurrDate(String? rawCode, DateTime d) {
      if (rawCode == null || rawCode.trim().isEmpty) return;
      final major = PortfolioClient.resolveCurrencyUnit(rawCode).major;
      if (major.isEmpty) return;
      final prevC = earliestTxByCurr[major];
      if (prevC == null || d.isBefore(prevC)) earliestTxByCurr[major] = d;
    }

    for (final p in client.portfolios) {
      for (final tx in p.transactions) {
        final d = DateTime(tx.date.year, tx.date.month, tx.date.day);
        final prevSec = earliestTxBySec[tx.securityUuid];
        if (prevSec == null || d.isBefore(prevSec)) {
          earliestTxBySec[tx.securityUuid] = d;
        }
        recordCurrDate(tx.currencyCode, d);
        final sec = secByUuid[tx.securityUuid];
        if (sec != null) recordCurrDate(sec.currencyCode, d);
        for (final u in tx.units) {
          recordCurrDate(u.currencyCode, d);
          recordCurrDate(u.forexCurrencyCode, d);
        }
      }
    }
    for (final a in client.accounts) {
      for (final tx in a.transactions) {
        final d = DateTime(tx.date.year, tx.date.month, tx.date.day);
        recordCurrDate(tx.currencyCode, d);
        if (tx.securityUuid != null) {
          final sec = secByUuid[tx.securityUuid!];
          if (sec != null) recordCurrDate(sec.currencyCode, d);
        }
        for (final u in tx.units) {
          recordCurrDate(u.currencyCode, d);
          recordCurrDate(u.forexCurrencyCode, d);
        }
      }
    }

    // 1a. Update CoinGecko securities (1 batched spot call + adaptive daily history)
    if (coinGeckoSecs.isNotEmpty) {
      try {
        final updatedCoinUuids = await _updateCoinGeckoBatch(
          coinGeckoSecs,
          errors,
          earliestTxBySec: earliestTxBySec,
        );
        updatedUuids.addAll(updatedCoinUuids);
      } catch (e) {
        errors.add('CoinGecko: $e');
      }
    }

    // 1b. Update Yahoo Finance securities in parallel batches (O(P log P) batch upsert)
    final yahooCycle = _FxRefreshCycleState();
    for (int i = 0; i < yahooSecs.length; i += _maxConcurrency) {
      if (yahooCycle.rateLimited) break;
      final batch = yahooSecs.sublist(
        i,
        (i + _maxConcurrency < yahooSecs.length) ? i + _maxConcurrency : yahooSecs.length,
      );
      await Future.wait(
        batch.map((sec) async {
          if (yahooCycle.rateLimited) return;
          try {
            final ok = await _updateFromYahoo(
              sec,
              yahooCycle: yahooCycle,
              earliestNeededDate: earliestTxBySec[sec.uuid],
            );
            if (ok) {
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
    //    and includes currencies referenced by transactions and transaction units).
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
    for (final curr in earliestTxByCurr.keys) {
      addForeignMajor(curr);
    }

    final fxList = foreignCurrencies.toList();
    for (int i = 0; i < fxList.length; i += _maxConcurrency) {
      if (yahooCycle.rateLimited) break;
      final batch = fxList.sublist(
        i,
        (i + _maxConcurrency < fxList.length) ? i + _maxConcurrency : fxList.length,
      );
      await Future.wait(
        batch.map((curr) async {
          if (yahooCycle.rateLimited) return;
          try {
            final ok = await _updateYahooFxPair(
              client,
              curr,
              baseMajor,
              fxCycle: yahooCycle,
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
      updatedSecurities: updatedUuids.length,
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
        bool hasDividendEvent,
        DateTime? latestAdjustmentEventDate,
      })?> _fetchYahooChart(
    Security sec,
    String symbol,
    String range,
    DateTime now, {
    required _FxRefreshCycleState yahooCycle,
    bool? useAdjustedCloseOverride,
  }) async {
    if (yahooCycle.rateLimited) throw const _YahooRateLimitException();
    final useAdjClose = useAdjustedCloseOverride ?? isYahooAdjustedCloseFeed(sec.feed);
    final eventsParam = useAdjClose ? 'splits,div' : 'splits';
    final uri = Uri.parse(
      'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=$range&interval=1d&events=$eventsParam',
    );
    final res = await _getBoundedBody(uri);

    if (res.statusCode == 429) {
      yahooCycle.rateLimited = true;
      throw const _YahooRateLimitException();
    }
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final chart = json['chart'] as Map<String, dynamic>?;
    final results = chart?['result'] as List<dynamic>?;
    if (results == null || results.isEmpty || results.first is! Map<String, dynamic>) {
      return null;
    }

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

    final timestamps = first['timestamp'] as List<dynamic>?;
    final indicators = first['indicators'] as Map<String, dynamic>?;
    List<dynamic>? closes;
    if (useAdjClose) {
      final adjList = indicators?['adjclose'] as List<dynamic>?;
      final adjFirst = (adjList != null && adjList.isNotEmpty && adjList.first is Map<String, dynamic>)
          ? adjList.first as Map<String, dynamic>
          : null;
      closes = adjFirst?['adjclose'] as List<dynamic>?;
    }
    if (closes == null) {
      final quoteList = indicators?['quote'] as List<dynamic>?;
      final quoteFirst =
          (quoteList != null && quoteList.isNotEmpty && quoteList.first is Map<String, dynamic>)
              ? quoteList.first as Map<String, dynamic>
              : null;
      closes = quoteFirst?['close'] as List<dynamic>?;
    }

    final events = first['events'] as Map<String, dynamic>?;
    final splits = events?['splits'] as Map<String, dynamic>?;
    final hasSplitEvent = splits != null && splits.isNotEmpty;
    final dividends = events?['dividends'] as Map<String, dynamic>?;
    final hasDividendEvent = dividends != null && dividends.isNotEmpty;

    DateTime? latestAdjustmentEventDate;
    void recordEventDates(Map<String, dynamic>? eventMap) {
      if (eventMap == null) return;
      for (final entry in eventMap.entries) {
        int? epochSec;
        if (entry.value is Map<String, dynamic>) {
          final rawDate = (entry.value as Map<String, dynamic>)['date'];
          if (rawDate is num && rawDate.isFinite) epochSec = rawDate.toInt();
        }
        epochSec ??= int.tryParse(entry.key);
        if (epochSec != null && epochSec > 0) {
          final day = exchangeLocalDate(
            epochSec,
            gmtOffsetSeconds: gmtOffset,
            exchangeTimezoneName: tzName,
          );
          if (latestAdjustmentEventDate == null || day.isAfter(latestAdjustmentEventDate!)) {
            latestAdjustmentEventDate = day;
          }
        }
      }
    }

    recordEventDates(splits);
    if (useAdjClose) recordEventDates(dividends);

    final batch = <DateTime, double>{};
    DateTime? earliestHistoricalDate;
    DateTime? newestHistoricalDate;
    if (timestamps != null && closes != null) {
      for (int i = 0; i < timestamps.length && i < closes.length; i++) {
        final rawTs = timestamps[i];
        final closeVal = closes[i];
        if (rawTs is num &&
            rawTs.isFinite &&
            closeVal is num &&
            closeVal > 0 &&
            !closeVal.isNaN &&
            !closeVal.isInfinite) {
          final ts = rawTs.toInt();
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
      hasDividendEvent: hasDividendEvent,
      latestAdjustmentEventDate: latestAdjustmentEventDate,
    );
  }

  Future<bool> _updateFromYahoo(
    Security sec, {
    required _FxRefreshCycleState yahooCycle,
    DateTime? earliestNeededDate,
  }) async {
    if (yahooCycle.rateLimited) return false;
    final symbol = Uri.encodeComponent(sec.tickerSymbol!.trim());
    final now = _now();
    final updateHistorical = isYahooFeed(sec.feed);
    final updateLatest = canUpdateLatestFromYahoo(sec);
    if (!updateHistorical && !updateLatest) return false;

    final firstStored = sec.prices.isNotEmpty ? sec.prices.first.date : null;
    final lastStored = sec.prices.isNotEmpty ? sec.prices.last.date : null;
    final range = updateHistorical
        ? chooseAdaptiveRange(
            lastStored,
            firstPriceDate: firstStored,
            existingPriceCount: sec.prices.length,
            earliestNeededDate: earliestNeededDate,
            now: now,
          )
        : '5d';

    final useAdjClose = updateHistorical
        ? isYahooAdjustedCloseFeed(sec.feed)
        : isYahooAdjustedCloseFeed(sec.latestFeed);

    final initialFetch = await _fetchYahooChart(
      sec,
      symbol,
      range,
      now,
      yahooCycle: yahooCycle,
      useAdjustedCloseOverride: useAdjClose,
    );
    if (initialFetch == null) return false;
    var fetched = initialFetch;

    var batch = Map<DateTime, double>.of(fetched.batch);
    var earliestBatchDate = fetched.earliestDate;
    var newestHistoricalDate = fetched.newestDate;

    // Detect retroactive stock split (and, for YAHOO-ADJUSTEDCLOSE, dividend) adjustments.
    // Yahoo v8 rescales all historical closes by the split/dividend factor; overwriting
    // only a short '1mo' window while leaving older stored prices unadjusted injects a cliff.
    // Only mark `isSplitAdjusted` when an actual price-scale shift is detected against
    // existing effective or persisted prices (never sticky just because Yahoo included
    // historical split/dividend metadata in a window whose prices already match).
    final ratioThreshold = useAdjClose ? 0.001 : 0.15;

    ({
      List<(DateTime date, double ratio)> overlapByDate,
      double? medianRatio,
      double? boundaryRatio,
      bool medianShifted,
      bool boundaryShifted,
    }) analyzeOverlapAgainst(
      Map<DateTime, double> candidateBatch,
      Map<int, double> referenceByKey,
    ) {
      final overlap = <(DateTime date, double ratio)>[];
      for (final entry in candidateBatch.entries) {
        final oldVal = referenceByKey[_dayKey(entry.key)];
        if (oldVal != null && oldVal > 1e-9) {
          overlap.add((entry.key, entry.value / oldVal));
        }
      }
      overlap.sort((a, b) => a.$1.compareTo(b.$1));
      final sortedRatios = [for (final e in overlap) e.$2]..sort();
      final double? median =
          sortedRatios.isNotEmpty ? sortedRatios[sortedRatios.length ~/ 2] : null;
      final double? boundary = overlap.isNotEmpty ? overlap.first.$2 : null;
      return (
        overlapByDate: overlap,
        medianRatio: median,
        boundaryRatio: boundary,
        medianShifted: median != null && (median - 1.0).abs() > ratioThreshold,
        boundaryShifted: boundary != null && (boundary - 1.0).abs() > ratioThreshold,
      );
    }

    bool effectiveShifted = false;
    bool persistedShifted = false;
    if (updateHistorical &&
        batch.isNotEmpty &&
        earliestBatchDate != null &&
        sec.prices.isNotEmpty) {
      final hasOlderExistingPrices = sec.prices.first.date.isBefore(earliestBatchDate);
      final existingByKey = <int, double>{
        for (final p in sec.prices) _dayKey(p.date): p.value,
      };

      var analysis = analyzeOverlapAgainst(batch, existingByKey);
      final bool hasRelevantEvent =
          fetched.hasSplitEvent || (useAdjClose && fetched.hasDividendEvent);
      // Only let event metadata trigger a `'max'` verification fetch when older stored
      // prices exist AND we have no pre-event overlap already proving they are adjusted.
      final bool eventNeedsMaxCheck = hasRelevantEvent &&
          hasOlderExistingPrices &&
          (analysis.overlapByDate.isEmpty ||
              fetched.latestAdjustmentEventDate == null ||
              !analysis.overlapByDate.first.$1.isBefore(fetched.latestAdjustmentEventDate!));

      if (analysis.medianShifted || analysis.boundaryShifted || eventNeedsMaxCheck) {
        if (hasOlderExistingPrices && range != 'max') {
          try {
            final fullFetch = await _fetchYahooChart(
              sec,
              symbol,
              'max',
              now,
              yahooCycle: yahooCycle,
              useAdjustedCloseOverride: useAdjClose,
            );
            if (fullFetch != null && fullFetch.batch.isNotEmpty) {
              fetched = fullFetch;
              batch = Map<DateTime, double>.of(fullFetch.batch);
              earliestBatchDate = fullFetch.earliestDate;
              newestHistoricalDate = fullFetch.newestDate;
              // Recompute overlap ratios against the newly fetched 'max' series so
              // pre-'max' manual points are rescaled by the true left-boundary ratio,
              // never by a stale short-window ('1mo') ratio.
              analysis = analyzeOverlapAgainst(batch, existingByKey);
            }
          } on _YahooRateLimitException {
            rethrow;
          } catch (_) {
            // Fall back to rescaling remaining older stored quotes below
          }
        }

        effectiveShifted = analysis.medianShifted || analysis.boundaryShifted;

        // If stored prices still predate the earliest returned Yahoo quote (e.g. pre-Yahoo
        // manual history or partial feed), rescale those older points using the consistent
        // left-boundary adjustment ratio so no artificial split/dividend cliff remains.
        final rescaleRatio =
            analysis.boundaryShifted ? analysis.boundaryRatio : analysis.medianRatio;
        if (effectiveShifted &&
            earliestBatchDate != null &&
            rescaleRatio != null &&
            analysis.overlapByDate.isNotEmpty &&
            (rescaleRatio - 1.0).abs() > ratioThreshold) {
          final leftWindowEnd = analysis.overlapByDate.first.$1.add(const Duration(days: 90));
          final boundarySamples = analysis.overlapByDate
              .where((e) => !e.$1.isAfter(leftWindowEnd))
              .take(3);
          final boundaryConsistent = boundarySamples.every(
            (e) => (e.$2 / rescaleRatio - 1.0).abs() <= (useAdjClose ? 0.02 : 0.10),
          );
          if (boundaryConsistent) {
            for (final p in sec.prices) {
              if (p.date.isBefore(earliestBatchDate)) {
                final day = DateTime(p.date.year, p.date.month, p.date.day);
                batch.putIfAbsent(day, () => p.value * rescaleRatio);
              }
            }
          }
        }
      }
    }

    if (updateHistorical && batch.isNotEmpty && sec.persistedPrices.isNotEmpty) {
      final persistedByKey = <int, double>{
        for (final p in sec.persistedPrices) _dayKey(p.date): p.value,
      };
      final persistedAnalysis = analyzeOverlapAgainst(batch, persistedByKey);
      persistedShifted = persistedAnalysis.medianShifted || persistedAnalysis.boundaryShifted;
    }

    final bool isSplitAdjusted = effectiveShifted || persistedShifted;

    final meta = fetched.meta;
    final gmtOffset = fetched.gmtOffset;
    final tzName = fetched.tzName;
    final scale = fetched.scale;
    final nowEpochSec = now.toUtc().millisecondsSinceEpoch ~/ 1000;

    bool updated = false;
    if (updateHistorical && batch.isNotEmpty) {
      sec.applyCachedPricesBatch(
        batch,
        overwriteExisting: true,
        updateLatestFromNewest: false,
        isSplitAdjusted: isSplitAdjusted,
        replaceExistingCachedPrices: effectiveShifted,
      );
      updated = true;
    }

    // Store intraday / live regularMarketPrice in `<latest>` (never in historical `prices`).
    if (updateLatest) {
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
          forceOverwrite: isSplitAdjusted,
        );
        if (appliedLatest) updated = true;
      } else if (newestHistoricalDate != null) {
        final newestVal = batch[newestHistoricalDate]!;
        final curLatestDay = sec.latest == null
            ? null
            : DateTime(sec.latest!.date.year, sec.latest!.date.month, sec.latest!.date.day);
        if (isSplitAdjusted || curLatestDay == null || !newestHistoricalDate.isBefore(curLatestDay)) {
          final appliedLatest = sec.applyCachedLatestPrice(
            newestHistoricalDate,
            newestVal,
            fetchedAt: now.toUtc(),
            forceOverwrite: isSplitAdjusted,
          );
          if (appliedLatest) updated = true;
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

  static int? _chooseCoinGeckoHistoryDays(
    Security sec, {
    DateTime? earliestNeededDate,
    required DateTime todayUtc,
  }) {
    // CoinGecko public API supports up to 365 days of daily history.
    final yesterdayUtc = DateTime.utc(todayUtc.year, todayUtc.month, todayUtc.day - 1);
    if (sec.prices.isEmpty) return 365;
    final first = sec.prices.first.date;
    final last = sec.prices.last.date;
    final firstUtc = DateTime.utc(first.year, first.month, first.day);
    final lastUtc = DateTime.utc(last.year, last.month, last.day);

    final gapDays = todayUtc.difference(lastUtc).inDays;
    int requiredDays = gapDays > 0 ? gapDays + 2 : 0;

    if (sec.prices.length < 20 || lastUtc.difference(firstUtc).inDays < 300) {
      if (requiredDays < 365) requiredDays = 365;
    }
    if (earliestNeededDate != null) {
      final neededUtc = DateTime.utc(
        earliestNeededDate.year,
        earliestNeededDate.month,
        earliestNeededDate.day,
      );
      final minSupported = DateTime.utc(todayUtc.year, todayUtc.month, todayUtc.day - 360);
      final effectiveNeeded = neededUtc.isBefore(minSupported) ? minSupported : neededUtc;
      if (firstUtc.isAfter(effectiveNeeded)) {
        final neededSpan = todayUtc.difference(effectiveNeeded).inDays + 2;
        if (neededSpan > requiredDays) requiredDays = neededSpan;
      }
    }

    // Already up-to-date through yesterday with sufficient historical coverage.
    if (!lastUtc.isBefore(yesterdayUtc) && requiredDays <= 2) {
      return null;
    }
    return requiredDays.clamp(2, 365);
  }

  Future<Set<String>> _updateCoinGeckoBatch(
    List<Security> secs,
    List<String> errors, {
    Map<String, DateTime> earliestTxBySec = const {},
  }) async {
    final now = _now();
    final nowUtc = now.toUtc();
    final todayUtc = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day);
    final todayUtcCalendar = DateTime(nowUtc.year, nowUtc.month, nowUtc.day);
    final updatedUuids = <String>{};
    bool rateLimited = false;

    // 1. Batched spot quotes via `/simple/price` (1 HTTP call for all coins)
    final spotSecs = secs.where(canUpdateLatestFromCoinGecko).toList();
    if (spotSecs.isNotEmpty) {
      final ids = spotSecs.map(resolveCoinGeckoId).toSet().join(',');
      final currencies = spotSecs
          .map((s) => PortfolioClient.resolveCurrencyUnit(s.currencyCode).major.toLowerCase())
          .where((c) => c.isNotEmpty)
          .toSet()
          .join(',');
      if (ids.isNotEmpty && currencies.isNotEmpty) {
        final uri = Uri.parse(
          'https://api.coingecko.com/api/v3/simple/price?ids=${Uri.encodeComponent(ids)}&vs_currencies=${Uri.encodeComponent(currencies)}',
        );
        try {
          final res = await _getBoundedBody(uri);
          if (res.statusCode == 429) {
            errors.add('CoinGecko: HTTP 429');
            return updatedUuids;
          }
          if (res.statusCode != 200) {
            errors.add('CoinGecko spot: HTTP ${res.statusCode}');
          } else {
            final decoded = jsonDecode(res.body);
            if (decoded is Map<String, dynamic>) {
              for (final sec in spotSecs) {
                final coinId = resolveCoinGeckoId(sec);
                final unit = PortfolioClient.resolveCurrencyUnit(sec.currencyCode);
                final vs = unit.major.toLowerCase();
                final rawCoinData = decoded[coinId];
                if (rawCoinData is! Map<String, dynamic>) continue;
                final price = _parseFiniteNum(rawCoinData[vs]);
                if (price != null && price > 0) {
                  // CoinGecko `/simple/price` is an intraday spot quote -> store in `<latest>`,
                  // normalized to UTC calendar day consistently with daily history.
                  if (sec.applyCachedLatestPrice(
                    todayUtcCalendar,
                    price * unit.divisor,
                    fetchedAt: nowUtc,
                  )) {
                    updatedUuids.add(sec.uuid);
                  }
                }
              }
            }
          }
        } catch (e) {
          errors.add('CoinGecko spot: $e');
        }
      }
    }

    // 2. Historical daily closes via `/coins/{id}/market_chart?interval=daily`
    //    so charts, daily change, 24/7 weekend crypto detection, and correlation work.
    final historySecs = secs.where((s) => isCoinGeckoFeed(s.feed)).toList();
    for (final sec in historySecs) {
      if (rateLimited) break;
      final days = _chooseCoinGeckoHistoryDays(
        sec,
        earliestNeededDate: earliestTxBySec[sec.uuid],
        todayUtc: todayUtc,
      );
      if (days == null) continue;

      final coinId = resolveCoinGeckoId(sec);
      final unit = PortfolioClient.resolveCurrencyUnit(sec.currencyCode);
      final vs = unit.major.toLowerCase();
      if (coinId.isEmpty || vs.isEmpty) continue;

      try {
        final histUri = Uri.parse(
          'https://api.coingecko.com/api/v3/coins/${Uri.encodeComponent(coinId)}'
          '/market_chart?vs_currency=${Uri.encodeComponent(vs)}&days=$days&interval=daily',
        );
        final histRes = await _getBoundedBody(histUri);
        if (histRes.statusCode == 429) {
          rateLimited = true;
          errors.add('CoinGecko: HTTP 429');
          continue;
        }
        if (histRes.statusCode != 200) {
          errors.add('${sec.name}: CoinGecko history HTTP ${histRes.statusCode}');
          continue;
        }

        final decoded = jsonDecode(histRes.body);
        if (decoded is! Map<String, dynamic>) continue;
        final rawPrices = decoded['prices'];
        if (rawPrices is! List<dynamic>) continue;

        final histBatch = <DateTime, double>{};
        final histLatestTsByDay = <DateTime, int>{};
        const double maxValidTsMs = 8640000000000000.0;
        for (final entry in rawPrices) {
          if (entry is! List<dynamic> || entry.length < 2) continue;
          final tsNum = _parseFiniteNum(entry[0]);
          final valNum = _parseFiniteNum(entry[1]);
          if (tsNum == null || tsNum <= 0 || tsNum > maxValidTsMs) continue;
          if (valNum == null || valNum <= 0) continue;
          final scaledTs = tsNum < 100000000000 ? tsNum * 1000.0 : tsNum;
          if (!scaledTs.isFinite || scaledTs > maxValidTsMs) continue;
          final tsMs = scaledTs.round();
          final dtUtc = DateTime.fromMillisecondsSinceEpoch(tsMs, isUtc: true);
          final dayUtc = DateTime.utc(dtUtc.year, dtUtc.month, dtUtc.day);
          // Skip today's incomplete intraday point (today's spot belongs in `<latest>`).
          if (!dayUtc.isBefore(todayUtc)) continue;
          final dayKey = DateTime(dayUtc.year, dayUtc.month, dayUtc.day);
          final prevTs = histLatestTsByDay[dayKey];
          if (prevTs == null || tsMs >= prevTs) {
            histLatestTsByDay[dayKey] = tsMs;
            histBatch[dayKey] = valNum * unit.divisor;
          }
        }
        if (histBatch.isNotEmpty) {
          sec.applyCachedPricesBatch(
            histBatch,
            overwriteExisting: true,
            updateLatestFromNewest: false,
          );
          updatedUuids.add(sec.uuid);
        }
      } catch (e) {
        errors.add('${sec.name}: CoinGecko history $e');
      }
    }

    return updatedUuids;
  }

  /// Fetches FX rates for [from]/[to] from Yahoo Finance.
  /// Falls back to the inverse pair (`$to$from=X`) when the direct pair is unavailable,
  /// and to USD cross-pair legs (`$from/USD` + `USD/$to`) so [PortfolioClient.getExchangeRateInfo]
  /// can triangulate minor/exotic currency pairs without falling back to `1.0`.
  /// Deduplicates and caches failed/succeeded pairs per refresh cycle and immediately
  /// halts fallback amplification on HTTP 429 rate-limiting.
  Future<bool> _updateYahooFxPair(
    PortfolioClient client,
    String from,
    String to, {
    required _FxRefreshCycleState fxCycle,
    DateTime? earliestNeededDate,
  }) async {
    final fromMajor = PortfolioClient.resolveCurrencyUnit(from).major;
    final toMajor = PortfolioClient.resolveCurrencyUnit(to).major;
    if (fromMajor.isEmpty || toMajor.isEmpty || fromMajor == toMajor) return false;
    if (fxCycle.rateLimited) return false;

    Object? primaryError;
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        fromMajor,
        toMajor,
        fxCycle: fxCycle,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } on _YahooRateLimitException {
      rethrow;
    } catch (e) {
      primaryError = e;
    }

    if (fxCycle.rateLimited) {
      if (primaryError != null) throw primaryError;
      return false;
    }

    // Fallback 1: inverse pair (e.g. EURKRW=X when KRWEUR=X returns 404)
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        toMajor,
        fromMajor,
        fxCycle: fxCycle,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } on _YahooRateLimitException {
      rethrow;
    } catch (_) {
      // Fall through to USD triangulation
    }

    if (fxCycle.rateLimited) {
      if (primaryError != null) throw primaryError;
      return false;
    }

    // Fallback 2: USD cross-pair legs so client.getExchangeRateInfo triangulates
    if (fromMajor != 'USD' && toMajor != 'USD') {
      final leg1 = await _fetchYahooFxEitherDirection(
        client,
        fromMajor,
        'USD',
        fxCycle: fxCycle,
        earliestNeededDate: earliestNeededDate,
      );
      if (fxCycle.rateLimited) {
        throw const _YahooRateLimitException();
      }
      final leg2 = leg1
          ? await _fetchYahooFxEitherDirection(
              client,
              'USD',
              toMajor,
              fxCycle: fxCycle,
              earliestNeededDate: earliestNeededDate,
            )
          : false;
      if (fxCycle.rateLimited) {
        throw const _YahooRateLimitException();
      }
      if (leg1 && leg2) return true;
    }

    if (primaryError != null) throw primaryError;
    return false;
  }

  Future<bool> _fetchYahooFxEitherDirection(
    PortfolioClient client,
    String a,
    String b, {
    required _FxRefreshCycleState fxCycle,
    DateTime? earliestNeededDate,
  }) async {
    if (fxCycle.rateLimited) throw const _YahooRateLimitException();
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        a,
        b,
        fxCycle: fxCycle,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } on _YahooRateLimitException {
      rethrow;
    } catch (_) {}
    if (fxCycle.rateLimited) throw const _YahooRateLimitException();
    try {
      if (await _fetchAndStoreYahooFxDirect(
        client,
        b,
        a,
        fxCycle: fxCycle,
        earliestNeededDate: earliestNeededDate,
      )) {
        return true;
      }
    } on _YahooRateLimitException {
      rethrow;
    } catch (_) {}
    return false;
  }

  Future<bool> _fetchAndStoreYahooFxDirect(
    PortfolioClient client,
    String from,
    String to, {
    required _FxRefreshCycleState fxCycle,
    DateTime? earliestNeededDate,
  }) async {
    if (fxCycle.rateLimited) throw const _YahooRateLimitException();
    final pairKey = '$from/$to';
    final inversePairKey = '$to/$from';
    if (fxCycle.failedPairs.contains(pairKey)) return false;

    final directExisting = client.exchangeRates[pairKey];
    final inverseExisting = client.exchangeRates[inversePairKey];
    DateTime? firstFxDate;
    DateTime? latestFxDate;
    final coveredDayKeys = <int>{};
    void recordCoverage(Map<DateTime, double>? series) {
      if (series == null || series.isEmpty) return;
      for (final dt in series.keys) {
        final day = DateTime(dt.year, dt.month, dt.day);
        coveredDayKeys.add(_dayKey(day));
        if (firstFxDate == null || day.isBefore(firstFxDate!)) firstFxDate = day;
        if (latestFxDate == null || day.isAfter(latestFxDate!)) latestFxDate = day;
      }
    }

    recordCoverage(directExisting);
    recordCoverage(inverseExisting);

    final now = _now();
    final range = chooseAdaptiveRange(
      latestFxDate,
      firstPriceDate: firstFxDate,
      existingPriceCount: coveredDayKeys.length,
      earliestNeededDate: earliestNeededDate,
      now: now,
    );
    final requiredRank = _FxRefreshCycleState.rangeRank(range);

    final existingRank = fxCycle.succeededRangeRank[pairKey];
    if (existingRank != null && existingRank >= requiredRank) {
      return true;
    }

    final inFlight = fxCycle.directResults[pairKey];
    if (inFlight != null && inFlight.rangeRank >= requiredRank) {
      final res = await inFlight.future;
      if (res.rateLimited) throw const _YahooRateLimitException();
      if (res.error != null) throw res.error!;
      return res.ok;
    }

    Future<({bool ok, Object? error, bool rateLimited})> execute() async {
      try {
        final symbol = Uri.encodeComponent('$from$to=X');
        final uri = Uri.parse(
          'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=$range&interval=1d',
        );
        final res = await _getBoundedBody(uri);
        if (res.statusCode == 429) {
          fxCycle.rateLimited = true;
          fxCycle.failedPairs.add(pairKey);
          return (ok: false, error: const _YahooRateLimitException(), rateLimited: true);
        }
        if (res.statusCode != 200) {
          fxCycle.failedPairs.add(pairKey);
          return (ok: false, error: Exception('HTTP ${res.statusCode}'), rateLimited: false);
        }
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final results = (json['chart'] as Map<String, dynamic>?)?['result'] as List<dynamic>?;
        if (results == null || results.isEmpty || results.first is! Map<String, dynamic>) {
          fxCycle.failedPairs.add(pairKey);
          return (ok: false, error: null, rateLimited: false);
        }

        final first = results.first as Map<String, dynamic>;
        final meta = first['meta'] as Map<String, dynamic>?;
        final gmtOffset = _extractGmtOffset(meta);
        final tzName = meta?['exchangeTimezoneName'] as String?;
        final regularPeriod = (meta?['currentTradingPeriod'] as Map<String, dynamic>?)?['regular']
            as Map<String, dynamic>?;
        final regularStart = (regularPeriod?['start'] as num?)?.toInt();
        final regularEnd = (regularPeriod?['end'] as num?)?.toInt();
        final nowEpochSec = now.toUtc().millisecondsSinceEpoch ~/ 1000;
        final sessionNotClosed =
            regularStart != null && regularEnd != null && nowEpochSec < regularEnd;

        final timestamps = first['timestamp'] as List<dynamic>?;
        final quoteList = (first['indicators'] as Map<String, dynamic>?)?['quote'] as List<dynamic>?;
        final quotes = (quoteList != null &&
                quoteList.isNotEmpty &&
                quoteList.first is Map<String, dynamic>)
            ? quoteList.first as Map<String, dynamic>
            : null;
        final closes = quotes?['close'] as List<dynamic>?;

        final fxBatch = <DateTime, double>{};
        if (timestamps != null && closes != null) {
          for (int i = 0; i < timestamps.length && i < closes.length; i++) {
            final rawTs = timestamps[i];
            final c = closes[i];
            if (rawTs is num &&
                rawTs.isFinite &&
                c is num &&
                c > 0 &&
                !c.isNaN &&
                !c.isInfinite) {
              final ts = rawTs.toInt();
              // Filter incomplete intraday FX bars while the current trading session
              // is still open so only settled daily closes overwrite historical FX rates.
              if (sessionNotClosed && ts >= regularStart) continue;
              final dt = exchangeLocalDate(
                ts,
                gmtOffsetSeconds: gmtOffset,
                exchangeTimezoneName: tzName,
              );
              fxBatch[dt] = c.toDouble();
            }
          }
        }
        if (fxBatch.isEmpty) {
          fxCycle.failedPairs.add(pairKey);
          return (ok: false, error: null, rateLimited: false);
        }
        client.upsertExchangeRateSeries(pairKey, fxBatch);
        final prevDirect = fxCycle.succeededRangeRank[pairKey] ?? 0;
        if (requiredRank > prevDirect) fxCycle.succeededRangeRank[pairKey] = requiredRank;
        final prevInv = fxCycle.succeededRangeRank[inversePairKey] ?? 0;
        if (requiredRank > prevInv) fxCycle.succeededRangeRank[inversePairKey] = requiredRank;
        return (ok: true, error: null, rateLimited: false);
      } catch (e) {
        fxCycle.failedPairs.add(pairKey);
        return (ok: false, error: e, rateLimited: false);
      }
    }

    final future = execute();
    fxCycle.directResults[pairKey] = (rangeRank: requiredRank, future: future);
    final outcome = await future;
    if (outcome.rateLimited) throw const _YahooRateLimitException();
    if (outcome.error != null) throw outcome.error!;
    return outcome.ok;
  }
}
