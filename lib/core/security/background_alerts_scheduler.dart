import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/quotes/quote_service.dart';
import '../../domain/models/portfolio_models.dart';
import '../formatting/formatters.dart';
import 'native_bridge.dart';

/// Synchronizes enabled price alerts and recurring DCA plans from [PortfolioClient]
/// into Android's `WorkManager` (`PortfolioPulseBackgroundWorker`), called automatically
/// on app launch, portfolio switch, DCA creation/execution, and alert changes.
class BackgroundAlertsScheduler {
  static const _alertsKey = 'pp_price_alerts_v1';

  static Future<void> syncForClient(PortfolioClient client) async {
    final prefs = await SharedPreferences.getInstance();
    final rawAlerts = prefs.getString(_alertsKey);
    final configuredLang = prefs.getString('app_locale') ?? '';

    final alertPayload = <Map<String, dynamic>>[];
    if (rawAlerts != null && rawAlerts.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAlerts) as List<dynamic>;
        for (final item in decoded) {
          if (item is! Map<String, dynamic>) continue;
          if (item['enabled'] == false) continue;
          final secUuid = item['securityUuid'] as String?;
          final targetPrice = (item['targetPrice'] as num?)?.toDouble();
          if (secUuid == null || targetPrice == null || targetPrice <= 0) continue;
          final sec = client.findSecurityByUuid(secUuid);
          if (sec == null || sec.isRetired) continue;
          final isCoinGecko = LiveQuoteService.isCoinGeckoFeed(sec.feed);
          final isYahoo = LiveQuoteService.isYahooFeed(sec.feed);
          if (!isCoinGecko && !isYahoo) continue;
          final ticker = isCoinGecko
              ? LiveQuoteService.resolveCoinGeckoId(sec)
              : (sec.tickerSymbol?.trim() ?? '');
          if (ticker.isEmpty) continue;
          alertPayload.add({
            'id': item['id'] as String? ?? secUuid,
            'name': sec.name,
            'ticker': ticker,
            'feed': isCoinGecko ? 'COINGECKO' : 'YAHOO',
            'currency': sec.currencyCode,
            'targetPrice': targetPrice,
            'triggerAbove': item['triggerAbove'] as bool? ?? true,
          });
        }
      } catch (_) {
        // Ignore malformed legacy alert entries
      }
    }

    final dcaPayload = <Map<String, dynamic>>[];
    for (final plan in client.plans) {
      final sd = plan.startDate;
      final startIso =
          '${sd.year.toString().padLeft(4, '0')}-${sd.month.toString().padLeft(2, '0')}-${sd.day.toString().padLeft(2, '0')}';
      final acc = client.findAccountByUuid(plan.accountUuid);
      final sec = client.findSecurityByUuid(plan.securityUuid);
      final planCurrency = acc?.currencyCode ?? sec?.currencyCode ?? client.baseCurrency;
      dcaPayload.add({
        'name': plan.name,
        'startDate': startIso,
        'intervalMonths': plan.intervalMonths <= 0 ? 1 : plan.intervalMonths,
        'amountLabel': AppFormatters.currency(plan.amount, currencyCode: planCurrency),
      });
    }

    await NativeBridge.scheduleBackgroundAlerts(
      alertsJson: jsonEncode(alertPayload),
      dcaJson: jsonEncode(dcaPayload),
      lang: configuredLang,
    );
  }
}
