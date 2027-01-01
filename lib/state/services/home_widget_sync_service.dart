import 'dart:isolate';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/logging/app_logger.dart';
import '../../core/preferences/app_preferences.dart';
import '../../core/security/background_alerts_scheduler.dart';
import '../../core/security/native_bridge.dart';
import '../../core/security/secure_vault_service.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';

typedef _WidgetMetrics = ({
  double totalWealthBase,
  String baseCurrency,
  double dailyRatio,
  double ttwror,
  List<double> spark,
});

/// Encapsulates Home Screen AppWidget refresh and WorkManager background alert
/// scheduling through injected [PlatformBridge] and [AppPreferencesStore].
///
/// When [analyticsBundleProvider] is attached via [attachAnalyticsBridge], unfiltered
/// widget updates reuse the already-computed `(StatementOfAssets, PerformanceReport)`
/// directly via [syncWidgetFromAnalytics] with zero duplicate `Isolate.run` spawns.
class HomeWidgetSyncService {
  final PlatformBridge platform;
  final AppPreferencesStore preferences;
  final SecureVaultService vault;

  int _syncEpoch = 0;
  int _analyticsBridgeCount = 0;
  int _isolateSpawnCount = 0;
  Object? _lastCacheKey;
  _WidgetMetrics? _lastMetrics;

  HomeWidgetSyncService({
    required this.platform,
    required this.preferences,
    required this.vault,
  });

  /// Number of background Isolates spawned directly by [HomeWidgetSyncService].
  @visibleForTesting
  int get isolateSpawnCount => _isolateSpawnCount;

  bool get isAnalyticsBridgeAttached => _analyticsBridgeCount > 0;

  void attachAnalyticsBridge() {
    _analyticsBridgeCount++;
  }

  void detachAnalyticsBridge() {
    if (_analyticsBridgeCount > 0) {
      _analyticsBridgeCount--;
    }
  }

  static List<double> _sampleSparkline(PerformanceReport perf) {
    final raw = perf.series;
    final spark = <double>[];
    if (raw.length >= 2) {
      final count = raw.length <= 24 ? raw.length : 24;
      final step = (raw.length - 1) / (count - 1);
      for (int i = 0; i < count; i++) {
        spark.add(raw[(i * step).round()].totalWealth);
      }
    }
    return spark;
  }

  Future<void> _dispatchWidgetPayload(
    PortfolioFileEntry entry,
    _WidgetMetrics widgetData,
    DateTime now, {
    required int epoch,
    bool? overrideDiscreet,
  }) async {
    final widgetDiscreet =
        overrideDiscreet ?? (await preferences.getBool(AppPrefKeys.widgetDiscreet) ?? false);
    if (epoch != _syncEpoch) return;

    final dailyStr = '24h ${AppFormatters.percent(widgetData.dailyRatio)}';
    await platform.updateHomeWidget(
      name: entry.name,
      wealth: widgetDiscreet
          ? AppFormatters.percent(widgetData.ttwror)
          : AppFormatters.currency(
              widgetData.totalWealthBase,
              currencyCode: widgetData.baseCurrency,
            ),
      perf: widgetDiscreet
          ? currentAppL10n.ctrlWidgetDiscreetPerf
          : 'TTWROR ${AppFormatters.percent(widgetData.ttwror)}',
      daily: dailyStr,
      updated: AppFormatters.dateShort(now),
      sparkline: widgetData.spark,
      discreet: widgetDiscreet,
      isPerfNegative: widgetData.ttwror < 0,
      isDailyNegative: widgetData.dailyRatio < 0,
    );
  }

  /// Pushes widget state directly from already-computed analytics without spawning
  /// a duplicate background Isolate.
  Future<void> syncWidgetFromAnalytics({
    required PortfolioFileEntry entry,
    required int revision,
    required ReportingPeriod period,
    DateTime? customStartDate,
    required StatementOfAssets statement,
    required PerformanceReport performance,
    bool? overrideDiscreet,
  }) async {
    final metrics = (
      totalWealthBase: statement.totalWealthBase,
      baseCurrency: statement.baseCurrency,
      dailyRatio: statement.totalDailyChangeRatio,
      ttwror: performance.ttwror,
      spark: _sampleSparkline(performance),
    );
    _lastCacheKey = (entry.id, revision, period, customStartDate);
    _lastMetrics = metrics;

    if (!platform.shouldDispatchHomeWidgetUpdate) return;
    final epoch = ++_syncEpoch;
    try {
      await _dispatchWidgetPayload(
        entry,
        metrics,
        DateTime.now(),
        epoch: epoch,
        overrideDiscreet: overrideDiscreet,
      );
    } catch (e) {
      AppLogger.warn('HomeWidget', 'Widget refresh from analytics failed', e);
    }
  }

  Future<void> syncWidget(
    PortfolioClient client,
    PortfolioFileEntry entry, {
    required ReportingPeriod period,
    DateTime? customStartDate,
    int? revision,
    bool hasScopeFilter = false,
    bool? overrideDiscreet,
    bool forceImmediate = false,
  }) async {
    if (!platform.shouldDispatchHomeWidgetUpdate) return;
    final cacheKey = revision != null ? (entry.id, revision, period, customStartDate) : null;

    // Reuse cached widget metrics when only metadata (portfolio name) or discreet mode changed.
    if (cacheKey != null && cacheKey == _lastCacheKey && _lastMetrics != null) {
      final epoch = ++_syncEpoch;
      try {
        await _dispatchWidgetPayload(
          entry,
          _lastMetrics!,
          DateTime.now(),
          epoch: epoch,
          overrideDiscreet: overrideDiscreet,
        );
      } catch (e) {
        AppLogger.warn('HomeWidget', 'Cached widget refresh failed', e);
      }
      return;
    }

    // When analyticsBundleProvider is active for an unfiltered portfolio, avoid spawning
    // a duplicate Isolate — analyticsBundleProvider will push results via syncWidgetFromAnalytics.
    if (!forceImmediate &&
        overrideDiscreet == null &&
        isAnalyticsBridgeAttached &&
        !hasScopeFilter) {
      return;
    }

    final epoch = ++_syncEpoch;
    try {
      final now = DateTime.now();
      _isolateSpawnCount++;
      final widgetData = await _computeWidgetDataInIsolate(
        client,
        period,
        customStartDate,
        now,
      );
      if (epoch != _syncEpoch) return;
      _lastCacheKey = cacheKey;
      _lastMetrics = widgetData;

      await _dispatchWidgetPayload(
        entry,
        widgetData,
        now,
        epoch: epoch,
        overrideDiscreet: overrideDiscreet,
      );
    } catch (e) {
      AppLogger.warn('HomeWidget', 'Widget refresh failed', e);
    }
  }

  Future<void> clearWidget() async {
    _syncEpoch++;
    _lastCacheKey = null;
    _lastMetrics = null;
    if (!platform.shouldDispatchHomeWidgetClear) return;
    try {
      await platform.clearHomeWidget();
    } catch (e) {
      AppLogger.warn('HomeWidget', 'Widget clear failed', e);
    }
  }

  Future<void> clearWidgetAndAlerts() async {
    await clearWidget();
    try {
      await BackgroundAlertsScheduler.clearAll(platform: platform);
    } catch (e) {
      AppLogger.warn('BackgroundAlerts', 'Clear background alerts failed', e);
    }
  }

  Future<bool> syncBackgroundAlerts(
    PortfolioClient client, {
    String? portfolioEntryId,
    bool requestPermission = false,
  }) async {
    try {
      return await BackgroundAlertsScheduler.syncForClient(
        client,
        portfolioEntryId: portfolioEntryId,
        vault: vault,
        platform: platform,
        preferences: preferences,
        requestPermission: requestPermission,
      );
    } catch (e) {
      AppLogger.warn('BackgroundAlerts', 'Sync background alerts failed', e);
      return false;
    }
  }
}

Future<_WidgetMetrics> _computeWidgetDataInIsolate(
  PortfolioClient client,
  ReportingPeriod period,
  DateTime? customStart,
  DateTime now,
) {
  return Isolate.run(() {
    final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
    final start = PortfolioAnalyticsEngine.resolvePeriodStart(
      client,
      period,
      now,
      customStartDate: customStart,
    );
    final perf = PortfolioAnalyticsEngine.computePerformance(
      client,
      startDate: start,
      endDate: now,
    );

    final raw = perf.series;
    final spark = <double>[];
    if (raw.length >= 2) {
      final count = raw.length <= 24 ? raw.length : 24;
      final step = (raw.length - 1) / (count - 1);
      for (int i = 0; i < count; i++) {
        spark.add(raw[(i * step).round()].totalWealth);
      }
    }
    return (
      totalWealthBase: stmt.totalWealthBase,
      baseCurrency: client.baseCurrency,
      dailyRatio: stmt.totalDailyChangeRatio,
      ttwror: perf.ttwror,
      spark: spark,
    );
  });
}
