import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../domain/models/portfolio_models.dart';

class QuoteUpdateSummary {
  final int updatedSecurities;
  final int updatedFxPairs;
  final List<String> errors;

  QuoteUpdateSummary({
    required this.updatedSecurities,
    required this.updatedFxPairs,
    required this.errors,
  });
}

/// Fetches latest & historical prices from Yahoo Finance (in parallel batches)
/// and CoinGecko (in a single batched HTTP call per currency to avoid 429 limits),
/// plus live FX rates for multi-currency portfolios.
class LiveQuoteService {
  static const int _maxConcurrency = 6;
  static const String _userAgent = 'Mozilla/5.0 (Linux; Android 14) PortfolioPulse/1.6';
  final http.Client _http;

  LiveQuoteService({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  void close() => _http.close();

  Future<QuoteUpdateSummary> updateAllQuotes(PortfolioClient client) async {
    int updatedSec = 0;
    int updatedFx = 0;
    final errors = <String>[];

    final active = client.securities.where((sec) {
      if (sec.isRetired) return false;
      final feed = (sec.feed ?? 'YAHOO').toUpperCase();
      return feed != 'MANUAL' && feed != 'NONE';
    }).toList();

    final coinGeckoSecs = <Security>[];
    final yahooSecs = <Security>[];
    for (final sec in active) {
      final feed = (sec.feed ?? 'YAHOO').toUpperCase();
      if (feed.contains('COINGECKO')) {
        coinGeckoSecs.add(sec);
      } else if (sec.tickerSymbol != null && sec.tickerSymbol!.trim().isNotEmpty) {
        yahooSecs.add(sec);
      }
    }

    // 1a. Batch all CoinGecko securities into 1 HTTP call (avoids HTTP 429 rate-limits)
    if (coinGeckoSecs.isNotEmpty) {
      try {
        updatedSec += await _updateCoinGeckoBatch(coinGeckoSecs, errors);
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
            if (ok) updatedSec++;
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
    final range = chooseAdaptiveRange(sec.latestPriceDate);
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
    final timestamps = (first['timestamp'] as List<dynamic>?)?.cast<num>();
    final indicators = first['indicators'] as Map<String, dynamic>?;
    final quotes = (indicators?['quote'] as List<dynamic>?)?.first as Map<String, dynamic>?;
    final closes = quotes?['close'] as List<dynamic>?;

    final batch = <DateTime, double>{};
    if (timestamps != null && closes != null) {
      for (int i = 0; i < timestamps.length && i < closes.length; i++) {
        final closeVal = closes[i];
        if (closeVal is num && closeVal > 0) {
          final dt = DateTime.fromMillisecondsSinceEpoch(timestamps[i].toInt() * 1000, isUtc: true);
          batch[DateTime(dt.year, dt.month, dt.day)] = closeVal.toDouble();
        }
      }
    }

    final meta = first['meta'] as Map<String, dynamic>?;
    final regPrice = meta?['regularMarketPrice'];
    if (regPrice is num && regPrice > 0) {
      final now = DateTime.now();
      batch[DateTime(now.year, now.month, now.day)] = regPrice.toDouble();
    }

    if (batch.isEmpty) return false;
    sec.upsertPricesBatch(batch);
    return true;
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

  Future<int> _updateCoinGeckoBatch(List<Security> secs, List<String> errors) async {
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
      return 0;
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    int updated = 0;
    for (final sec in secs) {
      final coinId = resolveCoinGeckoId(sec);
      final vs = sec.currencyCode.toLowerCase();
      final coinData = json[coinId] as Map<String, dynamic>?;
      final price = coinData?[vs];
      if (price is num && price > 0) {
        sec.upsertPrice(today, price.toDouble());
        updated++;
      }
    }
    return updated;
  }

  Future<bool> _updateYahooFxPair(PortfolioClient client, String from, String to) async {
    final symbol = Uri.encodeComponent('$from$to=X');
    final pairKey = '$from/$to';
    final existing = client.exchangeRates[pairKey];
    DateTime? latestFxDate;
    if (existing != null && existing.isNotEmpty) {
      latestFxDate = existing.keys.reduce((a, b) => a.isAfter(b) ? a : b);
    }
    final range = chooseAdaptiveRange(latestFxDate);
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
    final timestamps = (first['timestamp'] as List<dynamic>?)?.cast<num>();
    final quotes = ((first['indicators'] as Map<String, dynamic>?)?['quote'] as List<dynamic>?)
        ?.first as Map<String, dynamic>?;
    final closes = quotes?['close'] as List<dynamic>?;

    bool updated = false;
    if (timestamps != null && closes != null) {
      for (int i = 0; i < timestamps.length && i < closes.length; i++) {
        final c = closes[i];
        if (c is num && c > 0) {
          final dt = DateTime.fromMillisecondsSinceEpoch(timestamps[i].toInt() * 1000, isUtc: true);
          client.setExchangeRate(pairKey, dt, c.toDouble());
          updated = true;
        }
      }
    }
    return updated;
  }
}
