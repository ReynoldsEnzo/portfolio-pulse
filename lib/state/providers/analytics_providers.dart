part of '../portfolio_providers.dart';

// =============================================================================
// DERIVED ANALYTICS PROVIDERS (Isolate-offloaded + zero-flicker + single dispatch)
// =============================================================================

/// Enables background `Isolate.run` offloading for heavy statement & performance analytics.
/// Enabled by default in production; can be overridden to `false` in synchronous widget tests.
final useIsolateAnalyticsProvider = Provider<bool>((ref) => true);

class AnalyticsComputeState {
  final String? entryId;
  final Object? statementKey;
  final StatementOfAssets? statement;
  final PerformanceReport? performance;
  final bool isComputing;
  final String? errorMessage;

  const AnalyticsComputeState({
    this.entryId,
    this.statementKey,
    this.statement,
    this.performance,
    this.isComputing = false,
    this.errorMessage,
  });

  AnalyticsComputeState copyWith({
    String? entryId,
    Object? statementKey,
    StatementOfAssets? statement,
    PerformanceReport? performance,
    bool? isComputing,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AnalyticsComputeState(
      entryId: entryId ?? this.entryId,
      statementKey: statementKey ?? this.statementKey,
      statement: statement ?? this.statement,
      performance: performance ?? this.performance,
      isComputing: isComputing ?? this.isComputing,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AsyncAnalyticsNotifier extends StateNotifier<AnalyticsComputeState> {
  final bool useIsolate;
  int _requestId = 0;
  int _isolateLaunchCount = 0;
  Object? _lastStatementKey;

  /// Exposed for unit/integration tests to verify single-dispatch Isolate behavior.
  int get isolateLaunchCount => _isolateLaunchCount;

  AsyncAnalyticsNotifier({required this.useIsolate})
      : super(const AnalyticsComputeState());

  void compute({
    required PortfolioClient? client,
    required String? entryId,
    required Object statementKey,
    required ReportingPeriod period,
    required DateTime? customStartDate,
  }) {
    final reqId = ++_requestId;
    if (client == null) {
      _lastStatementKey = null;
      state = const AnalyticsComputeState();
      return;
    }

    final isSamePortfolio = entryId != null && entryId == state.entryId;
    final canReuseStatement =
        isSamePortfolio && _lastStatementKey == statementKey && state.statement != null;
    final reusedStatement = canReuseStatement ? state.statement : null;

    final now = DateTime.now();
    if (!useIsolate) {
      final stmt = reusedStatement ?? PortfolioAnalyticsEngine.computeStatementOfAssets(client);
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
        entryId: entryId,
        statementKey: statementKey,
        statement: stmt,
        performance: perf,
        isComputing: false,
      );
      return;
    }

    // Never leak Portfolio A's numbers while switching to Portfolio B:
    // retain previous statement/performance ONLY when staying on the same portfolio entry!
    if (isSamePortfolio) {
      state = state.copyWith(isComputing: true, clearError: true);
    } else {
      _lastStatementKey = null;
      state = AnalyticsComputeState(entryId: entryId, isComputing: true);
    }

    _isolateLaunchCount++;
    unawaited(_runInIsolate(
      reqId: reqId,
      entryId: entryId,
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
        statementKey: statementKey,
        statement: stmt,
        performance: perf,
        isComputing: false,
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
    final pState = ref.read(portfolioProvider);
    final rawClient = pState.client;
    final client = rawClient == null
        ? null
        : PortfolioAnalyticsEngine.createFilteredClient(
            rawClient,
            portfolioUuid: pState.selectedPortfolioUuid,
            accountUuid: pState.selectedAccountUuid,
          );
    final entryId = pState.activeEntry?.id;
    final statementKey = (
      entryId,
      pState.revision,
      pState.selectedPortfolioUuid,
      pState.selectedAccountUuid,
    );
    notifier.compute(
      client: client,
      entryId: entryId,
      statementKey: statementKey,
      period: pState.period,
      customStartDate: pState.customStartDate,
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
  final expectedKey = ref.watch(
    portfolioProvider.select((s) => (
          s.activeEntry?.id,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
        )),
  );
  final stmtState = ref.watch(
    analyticsBundleProvider.select((s) => (s.statement, s.statementKey)),
  );
  final stmt = stmtState.$1;
  // Never combine a newly-filtered client with a stale StatementOfAssets while the Isolate runs
  if (stmt == null || stmtState.$2 != expectedKey) return null;
  return PortfolioAnalyticsEngine.computeDividends(client, statement: stmt);
});

final dividendForecastProvider = Provider<DividendForecastReport?>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return null;
  final expectedKey = ref.watch(
    portfolioProvider.select((s) => (
          s.activeEntry?.id,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
        )),
  );
  final stmtState = ref.watch(
    analyticsBundleProvider.select((s) => (s.statement, s.statementKey)),
  );
  final stmt = stmtState.$1;
  // Never combine a newly-filtered client with a stale StatementOfAssets while the Isolate runs
  if (stmt == null || stmtState.$2 != expectedKey) return null;
  return PortfolioAnalyticsEngine.computeDividendForecast(client, statement: stmt);
});

final unifiedTransactionsProvider = Provider<List<UnifiedTransaction>>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return const [];
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.buildUnifiedTransactions(client);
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

/// Memoized provider for Risk & Fees analytics strictly scoped to [filteredClientProvider]
/// and synchronized with [statementOfAssetsProvider] (zero heavy computation in widget `build()`).
final riskAndFeesAnalyticsProvider = Provider<RiskAndFeesAnalytics?>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return null;
  final expectedKey = ref.watch(
    portfolioProvider.select((s) => (
          s.activeEntry?.id,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
        )),
  );
  final stmtState = ref.watch(
    analyticsBundleProvider.select((s) => (s.statement, s.statementKey)),
  );
  final stmt = stmtState.$1;
  // Never combine a newly-filtered client with a stale StatementOfAssets while the Isolate runs
  if (stmt == null || stmtState.$2 != expectedKey) return null;

  final fxExposure = PortfolioAnalyticsEngine.computeCurrencyExposure(client, statement: stmt);
  final fxEntries = fxExposure.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final correlation = PortfolioAnalyticsEngine.computeCorrelationMatrix(client, statement: stmt);
  final feesReport = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(client);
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
});
