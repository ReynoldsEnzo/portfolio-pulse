import 'dart:convert';
import 'package:crypto/crypto.dart';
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
  static final Expando<Future<void>> _alertsStoreQueues = Expando<Future<void>>('alertsStoreQueue');

  /// Serializes all read-modify-write operations on stored price-alert JSON
  /// for a given [vault] instance across [PriceAlertsNotifier], [syncForClient],
  /// and [removeRulesForPortfolio] so concurrent background syncs, portfolio
  /// deletions, and UI edits cannot clobber each other or resurrect deleted alerts,
  /// without leaking static queue state across isolated test zones/instances.
  static Future<T> runSerializedAlertsOp<T>(
    SecureVaultService vault,
    Future<T> Function() action,
  ) {
    final prev = _alertsStoreQueues[vault];
    final next = prev != null ? prev.then((_) => action()) : Future<T>.sync(action);
    late final Future<void> tail;
    tail = next.then<void>((_) {}, onError: (_, _) {}).whenComplete(() {
      if (identical(_alertsStoreQueues[vault], tail)) {
        _alertsStoreQueues[vault] = null;
      }
    });
    _alertsStoreQueues[vault] = tail;
    return next;
  }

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

  /// Removes stored price alert rules scoped to a deleted [portfolioEntryId].
  static Future<void> removeRulesForPortfolio(
    String portfolioEntryId, {
    SecureVaultService? vault,
    AppPreferencesStore? preferences,
  }) {
    final prefs = preferences ?? const SharedPreferencesAppStore();
    final resolvedVault = vault ?? SecureVaultService();
    return runSerializedAlertsOp(resolvedVault, () async {
      final rawAlerts = await _readStoredAlertsJson(prefs, resolvedVault);
      if (rawAlerts == null || rawAlerts.isEmpty) return;
      try {
        final decoded = jsonDecode(rawAlerts);
        if (decoded is! List<dynamic>) return;
        final remaining = <dynamic>[];
        bool removedAny = false;
        for (final item in decoded) {
          if (item is Map<String, dynamic> && item['portfolioEntryId'] == portfolioEntryId) {
            removedAny = true;
            continue;
          }
          remaining.add(item);
        }
        if (!removedAny) return;
        final encoded = jsonEncode(remaining);
        try {
          await resolvedVault.savePriceAlertsJson(encoded);
        } on MissingPluginException {
          await prefs.setString(AppPrefKeys.legacyPriceAlerts, encoded);
        }
      } catch (_) {
        // Best-effort cleanup on portfolio deletion.
      }
    });
  }

  static Future<bool> syncForClient(
    PortfolioClient client, {
    String? portfolioEntryId,
    SecureVaultService? vault,
    PlatformBridge? platform,
    AppPreferencesStore? preferences,
    bool requestPermission = false,
    bool? discreetMode,
  }) async {
    final prefs = preferences ?? const SharedPreferencesAppStore();
    final resolvedVault = vault ?? SecureVaultService();
    final bridge = platform ?? NativeBridge.bridge;
    final configuredLang = await prefs.getString(AppPrefKeys.locale) ?? '';
    final effectiveDiscreet = discreetMode ??
        ((await prefs.getBool(AppPrefKeys.discreetMode) ?? false) ||
            (await prefs.getBool(AppPrefKeys.discreetOnLaunch) ?? false));

    final alertPayload =
        await runSerializedAlertsOp<List<Map<String, dynamic>>>(resolvedVault, () async {
      final rawAlerts = await _readStoredAlertsJson(prefs, resolvedVault);
      final payload = <Map<String, dynamic>>[];
      if (rawAlerts != null && rawAlerts.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawAlerts) as List<dynamic>;
          bool migratedVault = false;
          for (final item in decoded) {
            if (item is! Map<String, dynamic>) continue;
            if (item['enabled'] == false) continue;
            final secUuid = item['securityUuid'] as String?;
            final targetPrice = (item['targetPrice'] as num?)?.toDouble();
            if (secUuid == null || targetPrice == null || targetPrice <= 0) continue;

            final rulePortfolioId = item['portfolioEntryId'] as String?;
            final liveSec = client.findSecurityByUuid(secUuid);
            final isOwnedByActive = (rulePortfolioId != null &&
                    portfolioEntryId != null &&
                    rulePortfolioId == portfolioEntryId) ||
                (rulePortfolioId == null && liveSec != null);

            if (isOwnedByActive || (portfolioEntryId == null && liveSec != null)) {
              final bool isValidFeedAndTicker;
              String? feedName;
              String ticker = '';
              if (liveSec != null && !liveSec.isRetired) {
                final isCoinGecko = LiveQuoteService.isCoinGeckoFeed(liveSec.feed);
                final isYahoo = LiveQuoteService.isYahooFeed(liveSec.feed);
                if (isCoinGecko || isYahoo) {
                  feedName = isCoinGecko ? 'COINGECKO' : 'YAHOO';
                  ticker = isCoinGecko
                      ? LiveQuoteService.resolveCoinGeckoId(liveSec)
                      : (liveSec.tickerSymbol?.trim() ?? '');
                }
                isValidFeedAndTicker = feedName != null && ticker.isNotEmpty;
              } else {
                isValidFeedAndTicker = false;
              }

              if (!isValidFeedAndTicker) {
                // Security deleted, retired, or switched to a manual/empty feed:
                // clear any stale cached worker metadata so switching portfolios
                // will never re-schedule a dead alert in WorkManager.
                if (item.containsKey('feed') || item.containsKey('ticker')) {
                  item.remove('feed');
                  item.remove('ticker');
                  migratedVault = true;
                }
                continue;
              }

              // Safely migrate legacy rule / refresh cached metadata so switching to another
              // portfolio never wipes or disables this portfolio's background alerts.
              if ((portfolioEntryId != null && item['portfolioEntryId'] != portfolioEntryId) ||
                  item['securityName'] != liveSec!.name ||
                  item['ticker'] != ticker ||
                  item['feed'] != feedName ||
                  item['currencyCode'] != liveSec.currencyCode) {
                if (portfolioEntryId != null && item['portfolioEntryId'] == null) {
                  item['portfolioEntryId'] = portfolioEntryId;
                }
                item['securityName'] = liveSec!.name;
                item['ticker'] = ticker;
                item['feed'] = feedName;
                item['currencyCode'] = liveSec.currencyCode;
                migratedVault = true;
              }

              payload.add({
                'id': item['id'] as String? ?? secUuid,
                'name': liveSec.name,
                'ticker': ticker,
                'feed': feedName,
                'currency': liveSec.currencyCode,
                'targetPrice': targetPrice,
                'triggerAbove': item['triggerAbove'] as bool? ?? true,
              });
            } else {
              // Rule belongs to another portfolio (or unmigrated legacy rule from another
              // portfolio): preserve its WorkManager schedule from cached worker metadata.
              final cachedFeed = (item['feed'] as String?)?.toUpperCase() ?? '';
              final cachedTicker = (item['ticker'] as String?)?.trim() ?? '';
              if ((cachedFeed == 'YAHOO' || cachedFeed == 'COINGECKO') &&
                  cachedTicker.isNotEmpty) {
                payload.add({
                  'id': item['id'] as String? ?? secUuid,
                  'name': (item['securityName'] as String?)?.trim().isNotEmpty == true
                      ? (item['securityName'] as String).trim()
                      : cachedTicker,
                  'ticker': cachedTicker,
                  'feed': cachedFeed,
                  'currency': (item['currencyCode'] as String?)?.trim().isNotEmpty == true
                      ? (item['currencyCode'] as String).trim()
                      : client.baseCurrency,
                  'targetPrice': targetPrice,
                  'triggerAbove': item['triggerAbove'] as bool? ?? true,
                });
              }
            }
          }
          if (migratedVault) {
            final encoded = jsonEncode(decoded);
            try {
              await resolvedVault.savePriceAlertsJson(encoded);
            } on MissingPluginException {
              await prefs.setString(AppPrefKeys.legacyPriceAlerts, encoded);
            } catch (_) {
              // Best-effort metadata cache persistence.
            }
          }
        } catch (_) {
          // Ignore malformed legacy alert entries
        }
      }
      return payload;
    });

    final dcaPayload = <Map<String, dynamic>>[];
    final seenPlanCounts = <String, int>{};
    for (final plan in client.plans) {
      final sd = plan.startDate;
      final startIso =
          '${sd.year.toString().padLeft(4, '0')}-${sd.month.toString().padLeft(2, '0')}-${sd.day.toString().padLeft(2, '0')}';
      final acc = client.findAccountByUuid(plan.accountUuid);
      final sec = client.findSecurityByUuid(plan.securityUuid);
      final planCurrency = acc?.currencyCode ?? sec?.currencyCode ?? client.baseCurrency;
      final effectiveInterval = plan.intervalMonths <= 0 ? 1 : plan.intervalMonths;
      final basePlanKey =
          '${plan.name}|${plan.securityUuid ?? ''}|${plan.portfolioUuid ?? ''}|${plan.accountUuid ?? ''}|$startIso|$effectiveInterval|${plan.amountRaw}';
      final occurrence = seenPlanCounts.update(basePlanKey, (v) => v + 1, ifAbsent: () => 0);
      // Hash the composite tuple so duplicate plans never collide AND raw amounts
      // never leak into the serialized JSON ID under Discreet Mode.
      final stablePlanId =
          'dca_${sha256.convert(utf8.encode('$basePlanKey#$occurrence')).toString().substring(0, 24)}';
      dcaPayload.add({
        'id': stablePlanId,
        'name': plan.name,
        'startDate': startIso,
        'intervalMonths': effectiveInterval,
        'amountLabel': AppFormatters.currency(
          plan.amount,
          currencyCode: planCurrency,
          discreet: effectiveDiscreet,
        ),
      });
    }

    bool requestedPermissionAlready = false;
    if (requestPermission &&
        bridge.supportsLocalNotifications &&
        (alertPayload.isNotEmpty || dcaPayload.isNotEmpty)) {
      await bridge.requestNotificationPermission();
      requestedPermissionAlready = true;
    }

    return bridge.scheduleBackgroundAlerts(
      alertsJson: jsonEncode(alertPayload),
      dcaJson: jsonEncode(dcaPayload),
      lang: configuredLang,
      requestPermission: requestPermission && !requestedPermissionAlready,
    );
  }
}
