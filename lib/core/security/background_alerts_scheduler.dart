import 'dart:convert';
import 'package:flutter/services.dart';
import '../../data/quotes/quote_service.dart';
import '../../domain/models/portfolio_models.dart';
import '../formatting/formatters.dart';
import '../preferences/app_preferences.dart';
import 'native_bridge.dart';
import 'secure_vault_service.dart';

/// Synchronizes enabled price alerts and recurring DCA plans from [PortfolioClient]
/// into Android's `WorkManager` (`PortfolioPulseBackgroundWorker`), called automatically
/// on app launch, portfolio switch, DCA creation/execution, and alert changes.
class BackgroundAlertsScheduler {
  static Future<bool> clearAll({PlatformBridge? platform}) {
    return (platform ?? NativeBridge.bridge).scheduleBackgroundAlerts(
      alertsJson: '[]',
      dcaJson: '[]',
      lang: '',
    );
  }

  static Future<String?> _readStoredAlertsJson(
    AppPreferencesStore prefs,
    SecureVaultService vault,
  ) async {
    final secureRaw = await vault.readPriceAlertsJson();
    if (secureRaw != null && secureRaw.isNotEmpty) {
      if (await prefs.containsKey(AppPrefKeys.legacyPriceAlerts)) {
        await prefs.remove(AppPrefKeys.legacyPriceAlerts);
      }
      return secureRaw;
    }
    final legacyRaw = await prefs.getString(AppPrefKeys.legacyPriceAlerts);
    if (legacyRaw != null && legacyRaw.isNotEmpty) {
      try {
        await vault.savePriceAlertsJson(legacyRaw);
        await prefs.remove(AppPrefKeys.legacyPriceAlerts);
      } on MissingPluginException {
        // Headless unit-test runtime without native secure storage plugin.
      } catch (_) {
        // Keep legacy value only if migration could not persist yet.
      }
      return legacyRaw;
    }
    return null;
  }

  static Future<bool> syncForClient(
    PortfolioClient client, {
    SecureVaultService? vault,
    PlatformBridge? platform,
    AppPreferencesStore? preferences,
    bool requestPermission = false,
    bool? discreetMode,
  }) async {
    final prefs = preferences ?? const SharedPreferencesAppStore();
    final bridge = platform ?? NativeBridge.bridge;
    final rawAlerts = await _readStoredAlertsJson(prefs, vault ?? SecureVaultService());
    final configuredLang = await prefs.getString(AppPrefKeys.locale) ?? '';
    final effectiveDiscreet = discreetMode ??
        ((await prefs.getBool(AppPrefKeys.discreetMode) ?? false) ||
            (await prefs.getBool(AppPrefKeys.discreetOnLaunch) ?? false));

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
      final stablePlanId =
          '${plan.name}|${plan.securityUuid ?? ''}|${plan.portfolioUuid ?? ''}|${plan.accountUuid ?? ''}';
      dcaPayload.add({
        'id': stablePlanId,
        'name': plan.name,
        'startDate': startIso,
        'intervalMonths': plan.intervalMonths <= 0 ? 1 : plan.intervalMonths,
        'amountLabel': AppFormatters.currency(
          plan.amount,
          currencyCode: planCurrency,
          discreet: effectiveDiscreet,
        ),
      });
    }

    if (requestPermission &&
        bridge.supportsLocalNotifications &&
        (alertPayload.isNotEmpty || dcaPayload.isNotEmpty)) {
      await bridge.requestNotificationPermission();
    }

    return bridge.scheduleBackgroundAlerts(
      alertsJson: jsonEncode(alertPayload),
      dcaJson: jsonEncode(dcaPayload),
      lang: configuredLang,
      requestPermission: requestPermission,
    );
  }
}
