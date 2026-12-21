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

/// Fetches latest & recent historical prices from Yahoo Finance and CoinGecko,
/// plus live FX rates for multi-currency portfolios.
class LiveQuoteService {
  final http.Client _http;

  LiveQuoteService({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  Future<QuoteUpdateSummary> updateAllQuotes(PortfolioClient client) async {
    int updatedSec = 0;
    int updatedFx = 0;
    final errors = <String>[];

    // 1. Update securities
    for (final sec in client.securities) {
      if (sec.isRetired) continue;
      final feed = (sec.feed ?? 'YAHOO').toUpperCase();
      if (feed == 'MANUAL' || feed == 'NONE') continue;

      try {
        bool ok = false;
        if (feed.contains('COINGECKO')) {
          ok = await _updateFromCoinGecko(sec);
        } else if (sec.tickerSymbol != null && sec.tickerSymbol!.trim().isNotEmpty) {
          ok = await _updateFromYahoo(sec);
        }
        if (ok) updatedSec++;
      } catch (e) {
        errors.add('${sec.name}: $e');
      }
    }

    // 2. Update FX pairs for all foreign currencies used in securities or accounts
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

    for (final curr in foreignCurrencies) {
      try {
        final ok = await _updateYahooFxPair(client, curr, client.baseCurrency.toUpperCase());
        if (ok) updatedFx++;
      } catch (e) {
        errors.add('FX $curr/${client.baseCurrency}: $e');
      }
    }

    return QuoteUpdateSummary(
      updatedSecurities: updatedSec,
      updatedFxPairs: updatedFx,
      errors: errors,
    );
  }

  Future<bool> _updateFromYahoo(Security sec) async {
    final symbol = Uri.encodeComponent(sec.tickerSymbol!.trim());
    final uri = Uri.parse(
      'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=1mo&interval=1d',
    );
    final res = await _http.get(uri, headers: {
      'User-Agent': 'Mozilla/5.0 (Linux; Android 14) PortfolioPulse/1.0',
    }).timeout(const Duration(seconds: 10));

    if (res.statusCode != 200) return false;
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final chart = json['chart'] as Map<String, dynamic>?;
    final results = chart?['result'] as List<dynamic>?;
    if (results == null || results.isEmpty) return false;

    final first = results.first as Map<String, dynamic>;
    final timestamps = (first['timestamp'] as List<dynamic>?)?.cast<num>();
    final indicators = first['indicators'] as Map<String, dynamic>?;
    final quotes = (indicators?['quote'] as List<dynamic>?)?.first as Map<String, dynamic>?;
    final closes = quotes?['close'] as List<dynamic>?;

    bool anyUpdated = false;
    if (timestamps != null && closes != null) {
      for (int i = 0; i < timestamps.length && i < closes.length; i++) {
        final closeVal = closes[i];
        if (closeVal is num && closeVal > 0) {
          final dt = DateTime.fromMillisecondsSinceEpoch(timestamps[i].toInt() * 1000, isUtc: true);
          sec.upsertPrice(DateTime(dt.year, dt.month, dt.day), closeVal.toDouble());
          anyUpdated = true;
        }
      }
    }

    final meta = first['meta'] as Map<String, dynamic>?;
    final regPrice = meta?['regularMarketPrice'];
    if (regPrice is num && regPrice > 0) {
      final now = DateTime.now();
      sec.upsertPrice(DateTime(now.year, now.month, now.day), regPrice.toDouble());
      anyUpdated = true;
    }

    return anyUpdated;
  }

  Future<bool> _updateFromCoinGecko(Security sec) async {
    final coinId = (sec.tickerSymbol ?? sec.name).trim().toLowerCase();
    final vs = sec.currencyCode.toLowerCase();
    final uri = Uri.parse(
      'https://api.coingecko.com/api/v3/simple/price?ids=${Uri.encodeComponent(coinId)}&vs_currencies=$vs',
    );
    final res = await _http.get(uri).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return false;
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final coinData = json[coinId] as Map<String, dynamic>?;
    final price = coinData?[vs];
    if (price is num && price > 0) {
      final now = DateTime.now();
      sec.upsertPrice(DateTime(now.year, now.month, now.day), price.toDouble());
      return true;
    }
    return false;
  }

  Future<bool> _updateYahooFxPair(PortfolioClient client, String from, String to) async {
    final symbol = Uri.encodeComponent('$from$to=X');
    final uri = Uri.parse(
      'https://query1.finance.yahoo.com/v8/finance/chart/$symbol?range=1mo&interval=1d',
    );
    final res = await _http.get(uri, headers: {
      'User-Agent': 'Mozilla/5.0 (Linux; Android 14) PortfolioPulse/1.0',
    }).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return false;
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final results = (json['chart'] as Map<String, dynamic>?)?['result'] as List<dynamic>?;
    if (results == null || results.isEmpty) return false;

    final first = results.first as Map<String, dynamic>;
    final timestamps = (first['timestamp'] as List<dynamic>?)?.cast<num>();
    final quotes = ((first['indicators'] as Map<String, dynamic>?)?['quote'] as List<dynamic>?)
        ?.first as Map<String, dynamic>?;
    final closes = quotes?['close'] as List<dynamic>?;

    final pairKey = '$from/$to';
    final map = client.exchangeRates.putIfAbsent(pairKey, () => {});
    bool updated = false;
    if (timestamps != null && closes != null) {
      for (int i = 0; i < timestamps.length && i < closes.length; i++) {
        final c = closes[i];
        if (c is num && c > 0) {
          final dt = DateTime.fromMillisecondsSinceEpoch(timestamps[i].toInt() * 1000, isUtc: true);
          map[DateTime(dt.year, dt.month, dt.day)] = c.toDouble();
          updated = true;
        }
      }
    }
    return updated;
  }
}
