import 'dart:async' show unawaited;
import 'dart:isolate';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/logging/app_logger.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';
import '../portfolio_providers.dart';

// =============================================================================
// DERIVED ANALYTICS PROVIDERS (Isolate-offloaded + zero-flicker + single dispatch)
// =============================================================================

/// Enables background `Isolate.run` offloading for heavy statement & performance analytics.
/// Enabled by default in production; can be overridden to `false` in synchronous widget tests.
final useIsolateAnalyticsProvider = Provider<bool>((ref) => true);

/// Clock source for analytics statement/performance evaluation; overridable in tests
/// to verify calendar-day rollover invalidates cached `StatementOfAssets` snapshots.
final analyticsClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

int _analyticsDayKey(DateTime dt) => dt.year * 10000 + dt.month * 100 + dt.day;

Object _buildScopeKey({
  required String? entryId,
  required int revision,
  required String? portfolioUuid,
  required String? accountUuid,
}) =>
    (entryId, revision, portfolioUuid, accountUuid);

Object _buildStatementKey({
  required String? entryId,
  required int revision,
  required String? portfolioUuid,
  required String? accountUuid,
  required DateTime now,
}) =>
    (entryId, revision, portfolioUuid, accountUuid, _analyticsDayKey(now));

class AnalyticsComputeState {
  final String? entryId;
  final Object? scopeKey;
  final Object? statementKey;
  final StatementOfAssets? statement;
  final PerformanceReport? performance;
  final bool isComputing;
  final String? errorMessage;

  const AnalyticsComputeState({
    this.entryId,
    this.scopeKey,
    this.statementKey,
    this.statement,
    this.performance,
    this.isComputing = false,
    this.errorMessage,
  });

  AnalyticsComputeState copyWith({
    String? entryId,
    Object? scopeKey,
    Object? statementKey,
    StatementOfAssets? statement,
    PerformanceReport? performance,
    bool? isComputing,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AnalyticsComputeState(
      entryId: entryId ?? this.entryId,
      scopeKey: scopeKey ?? this.scopeKey,
      statementKey: statementKey ?? this.statementKey,
      statement: statement ?? this.statement,
      performance: performance ?? this.performance,
      isComputing: isComputing ?? this.isComputing,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

typedef AnalyticsComputedCallback = void Function({
  required PortfolioFileEntry? activeEntry,
  required int revision,
  required ReportingPeriod period,
  required DateTime? customStartDate,
  required bool isScopeFiltered,
  required StatementOfAssets statement,
  required PerformanceReport performance,
});

class AsyncAnalyticsNotifier extends StateNotifier<AnalyticsComputeState> {
  final bool useIsolate;
  final AnalyticsComputedCallback? onComputed;
  int _requestId = 0;
  int _isolateLaunchCount = 0;
  Object? _lastStatementKey;

  /// Exposed for unit/integration tests to verify single-dispatch Isolate behavior.
  int get isolateLaunchCount => _isolateLaunchCount;

  AsyncAnalyticsNotifier({required this.useIsolate, this.onComputed})
      : super(const AnalyticsComputeState());

  void compute({
    required PortfolioClient? client,
    String? entryId,
    PortfolioFileEntry? activeEntry,
    int revision = 0,
    bool isScopeFiltered = false,
    Object? scopeKey,
    required Object statementKey,
    required ReportingPeriod period,
    required DateTime? customStartDate,
    DateTime? asOfDate,
  }) {
    final resolvedEntryId = entryId ?? activeEntry?.id;
    final resolvedScopeKey = scopeKey ?? statementKey;
    final reqId = ++_requestId;
    if (client == null) {
      _lastStatementKey = null;
      state = const AnalyticsComputeState();
      return;
    }

    final isSamePortfolio = resolvedEntryId != null && resolvedEntryId == state.entryId;
    final canReuseStatement =
        isSamePortfolio && _lastStatementKey == statementKey && state.statement != null;
    final reusedStatement = canReuseStatement ? state.statement : null;

    final now = asOfDate ?? DateTime.now();
    if (!useIsolate) {
      final stmt = reusedStatement ??
          PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: now);
      final start = PortfolioAnalyticsEngine.resolvePeriodStart(
        client,
        period,
        now,
        customStartDate: customStartDate,
      );
      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: start,
        endDate: now,
      );
      _lastStatementKey = statementKey;
      state = AnalyticsComputeState(
        entryId: resolvedEntryId,
        scopeKey: resolvedScopeKey,
        statementKey: statementKey,
        statement: stmt,
        performance: perf,
        isComputing: false,
      );
      onComputed?.call(
        activeEntry: activeEntry,
        revision: revision,
        period: period,
        customStartDate: customStartDate,
        isScopeFiltered: isScopeFiltered,
        statement: stmt,
        performance: perf,
      );
      return;
    }

    // Never leak Portfolio A's numbers while switching to Portfolio B:
    // retain previous statement/performance ONLY when staying on the same portfolio entry!
    if (isSamePortfolio) {
      state = state.copyWith(isComputing: true, clearError: true);
    } else {
      _lastStatementKey = null;
      state = AnalyticsComputeState(entryId: resolvedEntryId, isComputing: true);
    }

    _isolateLaunchCount++;
    unawaited(_runInIsolate(
      reqId: reqId,
      entryId: resolvedEntryId,
      activeEntry: activeEntry,
      revision: revision,
      isScopeFiltered: isScopeFiltered,
      scopeKey: resolvedScopeKey,
      statementKey: statementKey,
      client: client,
      reusedStatement: reusedStatement,
      period: period,
      customStartDate: customStartDate,
      now: now,
    ));
  }

  Future<void> _runInIsolate({
    required int reqId,
    required String? entryId,
    required PortfolioFileEntry? activeEntry,
    required int revision,
    required bool isScopeFiltered,
    required Object scopeKey,
    required Object statementKey,
    required PortfolioClient client,
    required StatementOfAssets? reusedStatement,
    required ReportingPeriod period,
    required DateTime? customStartDate,
    required DateTime now,
  }) async {
    try {
      final StatementOfAssets stmt;
      final PerformanceReport perf;
      if (reusedStatement != null) {
        // Period-only change: keep exact StatementOfAssets instance on main isolate
        // without copying it across Isolates, and compute ONLY PerformanceReport!
        stmt = reusedStatement;
        perf = await _computePerformanceOnlyInIsolate(
          client,
          period,
          customStartDate,
          now,
        );
      } else {
        final result = await _computeAnalyticsInIsolate(
          client,
          period,
          customStartDate,
          now,
        );
        stmt = result.$1;
        perf = result.$2;
      }
      if (!mounted || reqId != _requestId) return;
      _lastStatementKey = statementKey;
      state = AnalyticsComputeState(
        entryId: entryId,
        scopeKey: scopeKey,
        statementKey: statementKey,
        statement: stmt,
        performance: perf,
        isComputing: false,
      );
      onComputed?.call(
        activeEntry: activeEntry,
        revision: revision,
        period: period,
        customStartDate: customStartDate,
        isScopeFiltered: isScopeFiltered,
        statement: stmt,
        performance: perf,
      );
    } catch (e) {
      AppLogger.error('Analytics', 'Background isolate analytics failed', e);
      if (!mounted || reqId != _requestId) return;
      state = state.copyWith(isComputing: false, errorMessage: e.toString());
    }
  }
}

/// Top-level Isolate runner for full analytics with zero lexical `this` capture.
Future<(StatementOfAssets, PerformanceReport)> _computeAnalyticsInIsolate(
  PortfolioClient client,
  ReportingPeriod period,
  DateTime? customStartDate,
  DateTime now,
) {
  return Isolate.run(() {
    final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: now);
    final start = PortfolioAnalyticsEngine.resolvePeriodStart(
      client,
      period,
      now,
      customStartDate: customStartDate,
    );
    final perf = PortfolioAnalyticsEngine.computePerformance(
      client,
      startDate: start,
      endDate: now,
    );
    return (stmt, perf);
  });
}

/// Top-level Isolate runner for period-only changes (skips redundant StatementOfAssets).
Future<PerformanceReport> _computePerformanceOnlyInIsolate(
  PortfolioClient client,
  ReportingPeriod period,
  DateTime? customStartDate,
  DateTime now,
) {
  return Isolate.run(() {
    final start = PortfolioAnalyticsEngine.resolvePeriodStart(
      client,
      period,
      now,
      customStartDate: customStartDate,
    );
    return PortfolioAnalyticsEngine.computePerformance(
      client,
      startDate: start,
      endDate: now,
    );
  });
}

/// Per-container single-entry memo cache shared between [filteredClientProvider]
/// and [analyticsBundleProvider] so `createFilteredClient` runs strictly once per
/// `(client, revision, scope)` tuple while keeping [analyticsBundleProvider]'s
/// dispatch synchronous on [portfolioProvider] mutations.
class _ScopedClientCache {
  PortfolioClient? _rawClient;
  (int, String?, String?)? _meta;
  PortfolioClient? _scoped;

  PortfolioClient? getOrBuild({
    required PortfolioClient? rawClient,
    required int revision,
    required String? portfolioUuid,
    required String? accountUuid,
  }) {
    if (rawClient == null) {
      _rawClient = null;
      _meta = null;
      _scoped = null;
      return null;
    }
    final meta = (revision, portfolioUuid, accountUuid);
    if (!identical(rawClient, _rawClient) || meta != _meta || _scoped == null) {
      _scoped = PortfolioAnalyticsEngine.createFilteredClient(
        rawClient,
        portfolioUuid: portfolioUuid,
        accountUuid: accountUuid,
      );
      _rawClient = rawClient;
      _meta = meta;
    }
    return _scoped;
  }
}

final _scopedClientCacheProvider = Provider<_ScopedClientCache>(
  (ref) => _ScopedClientCache(),
);

final filteredClientProvider = Provider<PortfolioClient?>((ref) {
  final key = ref.watch(
    portfolioProvider.select((s) => (
          s.client,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
        )),
  );
  return ref.read(_scopedClientCacheProvider).getOrBuild(
        rawClient: key.$1,
        revision: key.$2,
        portfolioUuid: key.$3,
        accountUuid: key.$4,
      );
});

final analyticsBundleProvider =
    StateNotifierProvider<AsyncAnalyticsNotifier, AnalyticsComputeState>((ref) {
  final useIsolate = ref.watch(useIsolateAnalyticsProvider);
  final homeWidget = ref.read(homeWidgetSyncServiceProvider);
  homeWidget.attachAnalyticsBridge();
  ref.onDispose(homeWidget.detachAnalyticsBridge);

  final notifier = AsyncAnalyticsNotifier(
    useIsolate: useIsolate,
    onComputed: ({
      required activeEntry,
      required revision,
      required period,
      required customStartDate,
      required isScopeFiltered,
      required statement,
      required performance,
    }) {
      if (activeEntry != null && !isScopeFiltered) {
        unawaited(
          homeWidget.syncWidgetFromAnalytics(
            entry: activeEntry,
            revision: revision,
            period: period,
            customStartDate: customStartDate,
            statement: statement,
            performance: performance,
          ),
        );
      }
    },
  );

  void schedule() {
    final pState = ref.read(portfolioProvider);
    final client = ref.read(_scopedClientCacheProvider).getOrBuild(
          rawClient: pState.client,
          revision: pState.revision,
          portfolioUuid: pState.selectedPortfolioUuid,
          accountUuid: pState.selectedAccountUuid,
        );
    final activeEntry = pState.activeEntry;
    final entryId = activeEntry?.id;
    final now = ref.read(analyticsClockProvider)();
    final scopeKey = _buildScopeKey(
      entryId: entryId,
      revision: pState.revision,
      portfolioUuid: pState.selectedPortfolioUuid,
      accountUuid: pState.selectedAccountUuid,
    );
    final statementKey = _buildStatementKey(
      entryId: entryId,
      revision: pState.revision,
      portfolioUuid: pState.selectedPortfolioUuid,
      accountUuid: pState.selectedAccountUuid,
      now: now,
    );
    notifier.compute(
      client: client,
      activeEntry: activeEntry,
      revision: pState.revision,
      isScopeFiltered: pState.hasScopeFilter,
      scopeKey: scopeKey,
      statementKey: statementKey,
      period: pState.period,
      customStartDate: pState.customStartDate,
      asOfDate: now,
    );
  }

  // Single unified listener prevents double Isolate.run execution when revision changes!
  ref.listen(
    portfolioProvider.select((s) => (
          s.client,
          s.activeEntry?.id,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
          s.period,
          s.customStartDate,
        )),
    (_, _) => schedule(),
  );
  ref.listen(analyticsClockProvider, (_, _) => schedule());
  schedule();
  return notifier;
});

final isComputingAnalyticsProvider = Provider<bool>(
  (ref) => ref.watch(analyticsBundleProvider.select((s) => s.isComputing)),
);

final analyticsErrorProvider = Provider<String?>(
  (ref) => ref.watch(analyticsBundleProvider.select((s) => s.errorMessage)),
);

final statementOfAssetsProvider = Provider<StatementOfAssets?>(
  (ref) => ref.watch(analyticsBundleProvider.select((s) => s.statement)),
);

final performanceReportProvider = Provider<PerformanceReport?>(
  (ref) => ref.watch(analyticsBundleProvider.select((s) => s.performance)),
);

final dividendAnalyticsProvider = Provider<DividendAnalytics?>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return null;
  final expectedScopeKey = ref.watch(
    portfolioProvider.select((s) => _buildScopeKey(
          entryId: s.activeEntry?.id,
          revision: s.revision,
          portfolioUuid: s.selectedPortfolioUuid,
          accountUuid: s.selectedAccountUuid,
        )),
  );
  final stmtState = ref.watch(
    analyticsBundleProvider.select((s) => (s.statement, s.scopeKey)),
  );
  final stmt = stmtState.$1;
  // Never combine a newly-filtered client with a stale StatementOfAssets while the Isolate runs,
  // while keeping valid data visible across midnight until analyticsBundleProvider refreshes.
  if (stmt == null || stmtState.$2 != expectedScopeKey) return null;
  return PortfolioAnalyticsEngine.computeDividends(
    client,
    asOfDate: stmt.asOfDate,
    statement: stmt,
  );
});

final dividendForecastProvider = Provider<DividendForecastReport?>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return null;
  final expectedScopeKey = ref.watch(
    portfolioProvider.select((s) => _buildScopeKey(
          entryId: s.activeEntry?.id,
          revision: s.revision,
          portfolioUuid: s.selectedPortfolioUuid,
          accountUuid: s.selectedAccountUuid,
        )),
  );
  final stmtState = ref.watch(
    analyticsBundleProvider.select((s) => (s.statement, s.scopeKey)),
  );
  final stmt = stmtState.$1;
  // Never combine a newly-filtered client with a stale StatementOfAssets while the Isolate runs
  if (stmt == null || stmtState.$2 != expectedScopeKey) return null;
  return PortfolioAnalyticsEngine.computeDividendForecast(
    client,
    asOfDate: stmt.asOfDate,
    statement: stmt,
  );
});

final unifiedTransactionsProvider = Provider<List<UnifiedTransaction>>((ref) {
  final key = ref.watch(
    portfolioProvider.select((s) => (
          s.client,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
        )),
  );
  final client = key.$1;
  if (client == null) return const [];
  return PortfolioAnalyticsEngine.buildScopedUnifiedTransactions(
    client,
    portfolioUuid: key.$3,
    accountUuid: key.$4,
  );
});

class RiskAndFeesAnalytics {
  final String baseCurrency;
  final double totalWealthBase;
  final List<MapEntry<String, double>> fxEntries;
  final ({List<Security> securities, List<List<double>> matrix}) correlation;
  final ({
    Map<int, double> feesByYear,
    Map<int, double> taxesByYear,
    double totalFees,
    double totalTaxes,
  }) feesReport;
  final List<int> feeAndTaxYears;

  const RiskAndFeesAnalytics({
    required this.baseCurrency,
    required this.totalWealthBase,
    required this.fxEntries,
    required this.correlation,
    required this.feesReport,
    required this.feeAndTaxYears,
  });
}

/// Memoized taxonomy allocation & rebalancing report keyed by taxonomy ID and
/// synchronized with [statementOfAssetsProvider] so UI keystrokes (e.g. cash-flow
/// rebalancing input) never recompute taxonomy trees in `build()`.
final taxonomyReportProvider = Provider.family<TaxonomyReport?, String>((ref, taxonomyId) {
  final client = ref.watch(portfolioProvider.select((s) => s.client));
  if (client == null) return null;
  final expectedScopeKey = ref.watch(
    portfolioProvider.select((s) => _buildScopeKey(
          entryId: s.activeEntry?.id,
          revision: s.revision,
          portfolioUuid: s.selectedPortfolioUuid,
          accountUuid: s.selectedAccountUuid,
        )),
  );
  final stmtState = ref.watch(
    analyticsBundleProvider.select((s) => (s.statement, s.scopeKey)),
  );
  final stmt = stmtState.$1;
  if (stmt == null || stmtState.$2 != expectedScopeKey) return null;
  final tax = client.taxonomies.where((t) => t.id == taxonomyId).firstOrNull;
  if (tax == null) return null;
  return PortfolioAnalyticsEngine.computeTaxonomyReport(client, tax, statement: stmt);
});

class RiskAndFeesComputeState {
  final String? entryId;
  final Object? statementKey;
  final RiskAndFeesAnalytics? data;
  final bool isComputing;

  const RiskAndFeesComputeState({
    this.entryId,
    this.statementKey,
    this.data,
    this.isComputing = false,
  });
}

class AsyncRiskAndFeesNotifier extends StateNotifier<RiskAndFeesComputeState> {
  final bool useIsolate;
  int _requestId = 0;
  int _isolateLaunchCount = 0;

  int get isolateLaunchCount => _isolateLaunchCount;

  AsyncRiskAndFeesNotifier({required this.useIsolate})
      : super(const RiskAndFeesComputeState());

  void compute({
    required PortfolioClient? client,
    required StatementOfAssets? statement,
    required String? entryId,
    required Object? statementKey,
  }) {
    final reqId = ++_requestId;
    if (client == null || statement == null || statementKey == null) {
      state = const RiskAndFeesComputeState();
      return;
    }
    if (state.statementKey == statementKey && state.data != null && !state.isComputing) {
      return;
    }

    if (!useIsolate) {
      final result = _computeRiskAndFeesSync(client, statement);
      state = RiskAndFeesComputeState(
        entryId: entryId,
        statementKey: statementKey,
        data: result,
        isComputing: false,
      );
      return;
    }

    final isSamePortfolio = entryId != null && entryId == state.entryId;
    state = RiskAndFeesComputeState(
      entryId: entryId,
      statementKey: statementKey,
      data: isSamePortfolio ? state.data : null,
      isComputing: true,
    );

    _isolateLaunchCount++;
    unawaited(_runInIsolate(
      reqId: reqId,
      entryId: entryId,
      statementKey: statementKey,
      client: client,
      statement: statement,
    ));
  }

  Future<void> _runInIsolate({
    required int reqId,
    required String? entryId,
    required Object statementKey,
    required PortfolioClient client,
    required StatementOfAssets statement,
  }) async {
    try {
      final result = await _computeRiskAndFeesInIsolate(client, statement);
      if (!mounted || reqId != _requestId) return;
      state = RiskAndFeesComputeState(
        entryId: entryId,
        statementKey: statementKey,
        data: result,
        isComputing: false,
      );
    } catch (e) {
      AppLogger.error('RiskAnalytics', 'Background isolate risk analytics failed', e);
      if (!mounted || reqId != _requestId) return;
      state = RiskAndFeesComputeState(
        entryId: entryId,
        statementKey: statementKey,
        data: state.data,
        isComputing: false,
      );
    }
  }
}

RiskAndFeesAnalytics _computeRiskAndFeesSync(
  PortfolioClient client,
  StatementOfAssets stmt,
) {
  final fxExposure = PortfolioAnalyticsEngine.computeCurrencyExposure(client, statement: stmt);
  final fxEntries = fxExposure.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final correlation = PortfolioAnalyticsEngine.computeCorrelationMatrix(client, statement: stmt);
  final feesReport = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(
    client,
    asOfDate: stmt.asOfDate,
  );
  final allYears = {...feesReport.feesByYear.keys, ...feesReport.taxesByYear.keys}.toList()
    ..sort((a, b) => b.compareTo(a));

  return RiskAndFeesAnalytics(
    baseCurrency: client.baseCurrency,
    totalWealthBase: stmt.totalWealthBase,
    fxEntries: fxEntries,
    correlation: correlation,
    feesReport: feesReport,
    feeAndTaxYears: allYears,
  );
}

/// Top-level Isolate runner for Risk & Fees (correlation matrix, FX exposure, yearly fees/taxes)
/// with zero lexical `this` capture so `computeCorrelationMatrix` never blocks the UI thread.
Future<RiskAndFeesAnalytics> _computeRiskAndFeesInIsolate(
  PortfolioClient client,
  StatementOfAssets stmt,
) {
  return Isolate.run(() => _computeRiskAndFeesSync(client, stmt));
}

final riskAndFeesBundleProvider =
    StateNotifierProvider<AsyncRiskAndFeesNotifier, RiskAndFeesComputeState>((ref) {
  final useIsolate = ref.watch(useIsolateAnalyticsProvider);
  final notifier = AsyncRiskAndFeesNotifier(useIsolate: useIsolate);

  void schedule() {
    final client = ref.read(filteredClientProvider);
    final pState = ref.read(portfolioProvider);
    final expectedScopeKey = _buildScopeKey(
      entryId: pState.activeEntry?.id,
      revision: pState.revision,
      portfolioUuid: pState.selectedPortfolioUuid,
      accountUuid: pState.selectedAccountUuid,
    );
    final bundle = ref.read(analyticsBundleProvider);
    final stmt = bundle.statement;
    if (client == null || stmt == null || bundle.scopeKey != expectedScopeKey) {
      notifier.compute(
        client: null,
        statement: null,
        entryId: pState.activeEntry?.id,
        statementKey: null,
      );
      return;
    }
    notifier.compute(
      client: client,
      statement: stmt,
      entryId: pState.activeEntry?.id,
      statementKey: bundle.statementKey,
    );
  }

  ref.listen(filteredClientProvider, (_, _) => schedule());
  ref.listen(
    analyticsBundleProvider.select((s) => (s.statement, s.scopeKey, s.statementKey)),
    (_, _) => schedule(),
  );
  schedule();
  return notifier;
});

/// Isolate-offloaded provider for Risk & Fees analytics strictly scoped to [filteredClientProvider]
/// and synchronized with [statementOfAssetsProvider] (zero correlation computation on the UI thread).
final riskAndFeesAnalyticsProvider = Provider<RiskAndFeesAnalytics?>(
  (ref) => ref.watch(riskAndFeesBundleProvider.select((s) => s.data)),
);
