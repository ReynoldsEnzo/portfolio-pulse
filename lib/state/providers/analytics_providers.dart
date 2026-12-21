part of '../portfolio_providers.dart';

// =============================================================================
// DERIVED ANALYTICS PROVIDERS (Isolate-offloaded + zero-flicker state retention)
// =============================================================================

/// Enables background `Isolate.run` offloading for heavy statement & performance analytics.
/// Enabled by default in production; can be overridden to `false` in synchronous widget tests.
final useIsolateAnalyticsProvider = Provider<bool>((ref) => true);

class AnalyticsComputeState {
  final StatementOfAssets? statement;
  final PerformanceReport? performance;
  final bool isComputing;

  const AnalyticsComputeState({
    this.statement,
    this.performance,
    this.isComputing = false,
  });

  AnalyticsComputeState copyWith({
    StatementOfAssets? statement,
    PerformanceReport? performance,
    bool? isComputing,
    bool clearAll = false,
  }) {
    if (clearAll) {
      return const AnalyticsComputeState();
    }
    return AnalyticsComputeState(
      statement: statement ?? this.statement,
      performance: performance ?? this.performance,
      isComputing: isComputing ?? this.isComputing,
    );
  }
}

class AsyncAnalyticsNotifier extends StateNotifier<AnalyticsComputeState> {
  final bool useIsolate;
  int _requestId = 0;

  AsyncAnalyticsNotifier({required this.useIsolate})
      : super(const AnalyticsComputeState());

  void compute({
    required PortfolioClient? client,
    required ReportingPeriod period,
    required DateTime? customStartDate,
  }) {
    final reqId = ++_requestId;
    if (client == null) {
      state = const AnalyticsComputeState();
      return;
    }

    final now = DateTime.now();
    if (!useIsolate) {
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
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
      state = AnalyticsComputeState(
        statement: stmt,
        performance: perf,
        isComputing: false,
      );
      return;
    }

    // Retain previous statement & performance while recalculating off the UI thread (zero flicker!)
    state = state.copyWith(isComputing: true);
    unawaited(_runInIsolate(
      reqId: reqId,
      client: client,
      period: period,
      customStartDate: customStartDate,
      now: now,
    ));
  }

  Future<void> _runInIsolate({
    required int reqId,
    required PortfolioClient client,
    required ReportingPeriod period,
    required DateTime? customStartDate,
    required DateTime now,
  }) async {
    try {
      final result = await _computeAnalyticsInIsolate(
        client,
        period,
        customStartDate,
        now,
      );
      if (!mounted || reqId != _requestId) return;
      state = AnalyticsComputeState(
        statement: result.$1,
        performance: result.$2,
        isComputing: false,
      );
    } catch (e) {
      AppLogger.error('Analytics', 'Background isolate analytics failed', e);
      if (!mounted || reqId != _requestId) return;
      state = state.copyWith(isComputing: false);
    }
  }
}

/// Top-level Isolate runner with zero lexical `this` capture.
Future<(StatementOfAssets, PerformanceReport)> _computeAnalyticsInIsolate(
  PortfolioClient client,
  ReportingPeriod period,
  DateTime? customStartDate,
  DateTime now,
) {
  return Isolate.run(() {
    final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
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

final filteredClientProvider = Provider<PortfolioClient?>((ref) {
  final key = ref.watch(
    portfolioProvider.select((s) => (
          s.client,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
        )),
  );
  final client = key.$1;
  if (client == null) return null;
  return PortfolioAnalyticsEngine.createFilteredClient(
    client,
    portfolioUuid: key.$3,
    accountUuid: key.$4,
  );
});

final analyticsBundleProvider =
    StateNotifierProvider<AsyncAnalyticsNotifier, AnalyticsComputeState>((ref) {
  final useIsolate = ref.watch(useIsolateAnalyticsProvider);
  final notifier = AsyncAnalyticsNotifier(useIsolate: useIsolate);

  void schedule() {
    final client = ref.read(filteredClientProvider);
    final pState = ref.read(portfolioProvider);
    notifier.compute(
      client: client,
      period: pState.period,
      customStartDate: pState.customStartDate,
    );
  }

  ref.listen(filteredClientProvider, (_, _) => schedule());
  ref.listen(
    portfolioProvider.select((s) => (s.revision, s.period, s.customStartDate)),
    (_, _) => schedule(),
  );
  schedule();
  return notifier;
});

final isComputingAnalyticsProvider = Provider<bool>(
  (ref) => ref.watch(analyticsBundleProvider.select((s) => s.isComputing)),
);

final statementOfAssetsProvider = Provider<StatementOfAssets?>(
  (ref) => ref.watch(analyticsBundleProvider.select((s) => s.statement)),
);

final performanceReportProvider = Provider<PerformanceReport?>(
  (ref) => ref.watch(analyticsBundleProvider.select((s) => s.performance)),
);

final dividendAnalyticsProvider = Provider<DividendAnalytics?>((ref) {
  final client = ref.watch(filteredClientProvider);
  final stmt = ref.watch(statementOfAssetsProvider);
  if (client == null) return null;
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.computeDividends(client, statement: stmt);
});

final dividendForecastProvider = Provider<DividendForecastReport?>((ref) {
  final client = ref.watch(filteredClientProvider);
  final stmt = ref.watch(statementOfAssetsProvider);
  if (client == null) return null;
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.computeDividendForecast(client, statement: stmt);
});

final unifiedTransactionsProvider = Provider<List<UnifiedTransaction>>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return const [];
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.buildUnifiedTransactions(client);
});
