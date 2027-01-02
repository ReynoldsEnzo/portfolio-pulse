import 'dart:isolate';
import 'dart:math' show max;
import '../models/portfolio_models.dart';
import 'portfolio_analytics.dart';

/// Indicates which side of a conflict contains a change.
enum DiffChangeKind {
  /// Present only in the local (mobile) snapshot.
  localOnly,

  /// Present only in the remote (cloud / PC / external SAF) snapshot.
  remoteOnly,

  /// Present in both snapshots with one or more field differences.
  modified,
}

enum AccountDiffField {
  name,
  currency,
  cashBalance,
  retired,
  note,
}

enum PortfolioDiffField {
  name,
  referenceAccount,
  retired,
  note,
}

enum SecurityDiffField {
  name,
  currency,
  ticker,
  isin,
  wkn,
  feed,
  retired,
  note,
  persistedPrices,
}

enum TransactionDiffScope {
  account,
  portfolio,
}

enum TransactionDiffField {
  date,
  type,
  security,
  shares,
  amount,
  currency,
  fees,
  taxes,
  note,
  owner,
}

enum InvestmentPlanDiffField {
  name,
  security,
  portfolio,
  account,
  autoGenerate,
  startDate,
  intervalMonths,
  amount,
  fees,
  taxes,
  note,
}

enum WatchlistDiffField {
  name,
  securities,
}

/// Immutable diff entry for an [Account].
class AccountDiffItem {
  final String uuid;
  final DiffChangeKind kind;
  final String? localName;
  final String? remoteName;
  final String? localCurrency;
  final String? remoteCurrency;
  final bool? localRetired;
  final bool? remoteRetired;
  final String? localNote;
  final String? remoteNote;
  final double localBalanceNative;
  final double remoteBalanceNative;

  /// `localBalanceNative - remoteBalanceNative` when both sides share the same
  /// currency unit (or when one side is absent); `null` if currency changed.
  final double? balanceDeltaNative;

  /// Local cash balance converted to [PortfolioDiffSummary.baseCurrency].
  final double localBalanceBase;

  /// Remote cash balance converted to [PortfolioDiffSummary.baseCurrency].
  final double remoteBalanceBase;

  /// `localBalanceBase - remoteBalanceBase` in [PortfolioDiffSummary.baseCurrency].
  final double balanceDeltaBase;

  final List<AccountDiffField> changedFields;

  AccountDiffItem({
    required this.uuid,
    required this.kind,
    this.localName,
    this.remoteName,
    this.localCurrency,
    this.remoteCurrency,
    this.localRetired,
    this.remoteRetired,
    this.localNote,
    this.remoteNote,
    required this.localBalanceNative,
    required this.remoteBalanceNative,
    required this.balanceDeltaNative,
    required this.localBalanceBase,
    required this.remoteBalanceBase,
    required this.balanceDeltaBase,
    List<AccountDiffField> changedFields = const [],
  }) : changedFields = List<AccountDiffField>.unmodifiable(changedFields);

  String get displayName => localName ?? remoteName ?? '';
  String get displayCurrency => localCurrency ?? remoteCurrency ?? '';
}

/// Immutable diff entry for a [Portfolio].
class PortfolioDiffItem {
  final String uuid;
  final DiffChangeKind kind;
  final String? localName;
  final String? remoteName;
  final String? localReferenceAccountName;
  final String? remoteReferenceAccountName;
  final bool? localRetired;
  final bool? remoteRetired;
  final String? localNote;
  final String? remoteNote;
  final List<PortfolioDiffField> changedFields;

  PortfolioDiffItem({
    required this.uuid,
    required this.kind,
    this.localName,
    this.remoteName,
    this.localReferenceAccountName,
    this.remoteReferenceAccountName,
    this.localRetired,
    this.remoteRetired,
    this.localNote,
    this.remoteNote,
    List<PortfolioDiffField> changedFields = const [],
  }) : changedFields = List<PortfolioDiffField>.unmodifiable(changedFields);

  String get displayName => localName ?? remoteName ?? '';
}

/// Immutable diff entry for a [Security] (persisted metadata & persisted prices only).
/// Never includes raw feed URLs or sidecar live-quote cache noise.
class SecurityDiffItem {
  final String uuid;
  final DiffChangeKind kind;
  final String? localName;
  final String? remoteName;
  final String? localCurrency;
  final String? remoteCurrency;
  final String? localTicker;
  final String? remoteTicker;
  final String? localIsin;
  final String? remoteIsin;
  final String? localWkn;
  final String? remoteWkn;
  final String? localFeed;
  final String? remoteFeed;
  final String? localLatestFeed;
  final String? remoteLatestFeed;
  final bool? localRetired;
  final bool? remoteRetired;
  final String? localNote;
  final String? remoteNote;
  final double? localPersistedLatestPrice;
  final double? remotePersistedLatestPrice;
  final int persistedPriceDiffCount;
  final List<SecurityDiffField> changedFields;

  SecurityDiffItem({
    required this.uuid,
    required this.kind,
    this.localName,
    this.remoteName,
    this.localCurrency,
    this.remoteCurrency,
    this.localTicker,
    this.remoteTicker,
    this.localIsin,
    this.remoteIsin,
    this.localWkn,
    this.remoteWkn,
    this.localFeed,
    this.remoteFeed,
    this.localLatestFeed,
    this.remoteLatestFeed,
    this.localRetired,
    this.remoteRetired,
    this.localNote,
    this.remoteNote,
    this.localPersistedLatestPrice,
    this.remotePersistedLatestPrice,
    this.persistedPriceDiffCount = 0,
    List<SecurityDiffField> changedFields = const [],
  }) : changedFields = List<SecurityDiffField>.unmodifiable(changedFields);

  String get displayName => localName ?? remoteName ?? '';
  String get displayCurrency => localCurrency ?? remoteCurrency ?? '';
}

/// Immutable value snapshot of one side of a transaction diff.
class TransactionDiffSnapshot {
  final DateTime date;
  final String typeLabelKey;
  final String ownerUuid;
  final String ownerName;
  final String? securityUuid;
  final String? securityName;
  final String currencyCode;
  final double amount;
  final double shares;
  final double fees;
  final double taxes;
  final String? note;

  const TransactionDiffSnapshot({
    required this.date,
    required this.typeLabelKey,
    required this.ownerUuid,
    required this.ownerName,
    this.securityUuid,
    this.securityName,
    required this.currencyCode,
    required this.amount,
    required this.shares,
    required this.fees,
    required this.taxes,
    this.note,
  });
}

/// Immutable diff entry for an [AccountTransaction] or [PortfolioTransaction].
class TransactionDiffItem {
  final String uuid;
  final TransactionDiffScope scope;
  final DiffChangeKind kind;
  final TransactionDiffSnapshot? local;
  final TransactionDiffSnapshot? remote;
  final List<TransactionDiffField> changedFields;

  TransactionDiffItem({
    required this.uuid,
    required this.scope,
    required this.kind,
    this.local,
    this.remote,
    List<TransactionDiffField> changedFields = const [],
  }) : changedFields = List<TransactionDiffField>.unmodifiable(changedFields);

  TransactionDiffSnapshot get primary => local ?? remote!;

  /// Sort timestamp (newest of local & remote dates for modified items).
  DateTime get sortDate {
    final l = local?.date;
    final r = remote?.date;
    if (l != null && r != null) return l.isAfter(r) ? l : r;
    return l ?? r ?? DateTime.fromMillisecondsSinceEpoch(0);
  }
}

/// Immutable diff entry for an [InvestmentPlan].
class InvestmentPlanDiffItem {
  final String id;
  final DiffChangeKind kind;
  final String? localName;
  final String? remoteName;
  final String? localSecurityName;
  final String? remoteSecurityName;
  final String? localPortfolioName;
  final String? remotePortfolioName;
  final String? localAccountName;
  final String? remoteAccountName;
  final String? localCurrency;
  final String? remoteCurrency;
  final bool? localAutoGenerate;
  final bool? remoteAutoGenerate;
  final DateTime? localStartDate;
  final DateTime? remoteStartDate;
  final int? localIntervalMonths;
  final int? remoteIntervalMonths;
  final double? localAmount;
  final double? remoteAmount;
  final double? localFees;
  final double? remoteFees;
  final double? localTaxes;
  final double? remoteTaxes;
  final String? localNote;
  final String? remoteNote;
  final List<InvestmentPlanDiffField> changedFields;

  InvestmentPlanDiffItem({
    required this.id,
    required this.kind,
    this.localName,
    this.remoteName,
    this.localSecurityName,
    this.remoteSecurityName,
    this.localPortfolioName,
    this.remotePortfolioName,
    this.localAccountName,
    this.remoteAccountName,
    this.localCurrency,
    this.remoteCurrency,
    this.localAutoGenerate,
    this.remoteAutoGenerate,
    this.localStartDate,
    this.remoteStartDate,
    this.localIntervalMonths,
    this.remoteIntervalMonths,
    this.localAmount,
    this.remoteAmount,
    this.localFees,
    this.remoteFees,
    this.localTaxes,
    this.remoteTaxes,
    this.localNote,
    this.remoteNote,
    List<InvestmentPlanDiffField> changedFields = const [],
  }) : changedFields = List<InvestmentPlanDiffField>.unmodifiable(changedFields);

  String get displayName => localName ?? remoteName ?? '';
  String get displayCurrency => localCurrency ?? remoteCurrency ?? '';
}

/// Immutable diff entry for a [Watchlist].
class WatchlistDiffItem {
  final String id;
  final DiffChangeKind kind;
  final String? localName;
  final String? remoteName;
  final int localSecurityCount;
  final int remoteSecurityCount;
  final List<String> localOnlySecurityNames;
  final List<String> remoteOnlySecurityNames;
  final List<WatchlistDiffField> changedFields;

  WatchlistDiffItem({
    required this.id,
    required this.kind,
    this.localName,
    this.remoteName,
    required this.localSecurityCount,
    required this.remoteSecurityCount,
    List<String> localOnlySecurityNames = const [],
    List<String> remoteOnlySecurityNames = const [],
    List<WatchlistDiffField> changedFields = const [],
  })  : localOnlySecurityNames = List<String>.unmodifiable(localOnlySecurityNames),
        remoteOnlySecurityNames = List<String>.unmodifiable(remoteOnlySecurityNames),
        changedFields = List<WatchlistDiffField>.unmodifiable(changedFields);

  String get displayName => localName ?? remoteName ?? '';
}

/// Complete, immutable, Isolate-safe diff between two [PortfolioClient] snapshots.
class PortfolioDiffSummary {
  final String baseCurrency;
  final String remoteBaseCurrency;
  final bool baseCurrencyChanged;

  /// Local total net wealth in [baseCurrency] (computed using persisted prices only).
  final double localTotalWealthBase;

  /// Remote total net wealth converted to [baseCurrency] (computed using persisted prices only).
  final double remoteTotalWealthBase;

  /// `localTotalWealthBase - remoteTotalWealthBase` in [baseCurrency].
  final double netWealthDeltaBase;

  final List<AccountDiffItem> accounts;
  final List<PortfolioDiffItem> portfolios;
  final List<SecurityDiffItem> securities;

  /// Account & portfolio transaction diffs sorted newest-first.
  final List<TransactionDiffItem> transactions;

  final List<InvestmentPlanDiffItem> plans;
  final List<WatchlistDiffItem> watchlists;

  PortfolioDiffSummary({
    required this.baseCurrency,
    required this.remoteBaseCurrency,
    required this.baseCurrencyChanged,
    required this.localTotalWealthBase,
    required this.remoteTotalWealthBase,
    required this.netWealthDeltaBase,
    List<AccountDiffItem> accounts = const [],
    List<PortfolioDiffItem> portfolios = const [],
    List<SecurityDiffItem> securities = const [],
    List<TransactionDiffItem> transactions = const [],
    List<InvestmentPlanDiffItem> plans = const [],
    List<WatchlistDiffItem> watchlists = const [],
  })  : accounts = List<AccountDiffItem>.unmodifiable(accounts),
        portfolios = List<PortfolioDiffItem>.unmodifiable(portfolios),
        securities = List<SecurityDiffItem>.unmodifiable(securities),
        transactions = List<TransactionDiffItem>.unmodifiable(transactions),
        plans = List<InvestmentPlanDiffItem>.unmodifiable(plans),
        watchlists = List<WatchlistDiffItem>.unmodifiable(watchlists);

  int get localOnlyTransactionCount =>
      transactions.where((t) => t.kind == DiffChangeKind.localOnly).length;

  int get remoteOnlyTransactionCount =>
      transactions.where((t) => t.kind == DiffChangeKind.remoteOnly).length;

  int get modifiedTransactionCount =>
      transactions.where((t) => t.kind == DiffChangeKind.modified).length;

  int get localOnlyEntityCount =>
      accounts.where((e) => e.kind == DiffChangeKind.localOnly).length +
      portfolios.where((e) => e.kind == DiffChangeKind.localOnly).length +
      securities.where((e) => e.kind == DiffChangeKind.localOnly).length +
      plans.where((e) => e.kind == DiffChangeKind.localOnly).length +
      watchlists.where((e) => e.kind == DiffChangeKind.localOnly).length;

  int get remoteOnlyEntityCount =>
      accounts.where((e) => e.kind == DiffChangeKind.remoteOnly).length +
      portfolios.where((e) => e.kind == DiffChangeKind.remoteOnly).length +
      securities.where((e) => e.kind == DiffChangeKind.remoteOnly).length +
      plans.where((e) => e.kind == DiffChangeKind.remoteOnly).length +
      watchlists.where((e) => e.kind == DiffChangeKind.remoteOnly).length;

  int get modifiedEntityCount =>
      accounts.where((e) => e.kind == DiffChangeKind.modified).length +
      portfolios.where((e) => e.kind == DiffChangeKind.modified).length +
      securities.where((e) => e.kind == DiffChangeKind.modified).length +
      plans.where((e) => e.kind == DiffChangeKind.modified).length +
      watchlists.where((e) => e.kind == DiffChangeKind.modified).length;

  int get localOnlyCount => localOnlyTransactionCount + localOnlyEntityCount;
  int get remoteOnlyCount => remoteOnlyTransactionCount + remoteOnlyEntityCount;
  int get modifiedCount => modifiedTransactionCount + modifiedEntityCount;

  int get totalChanges =>
      transactions.length +
      accounts.length +
      portfolios.length +
      securities.length +
      plans.length +
      watchlists.length +
      (baseCurrencyChanged ? 1 : 0);

  bool get isEmpty => totalChanges == 0;
  bool get hasChanges => !isEmpty;
}

/// Top-level Isolate entry point for off-main-thread portfolio diffing.
/// Zero lexical `this` capture guarantees SendPort safety.
Future<PortfolioDiffSummary> computePortfolioDiffInIsolate(
  PortfolioClient local,
  PortfolioClient remote, {
  DateTime? asOfDate,
}) =>
    Isolate.run(
      () => PortfolioDiffEngine.diff(
        local: local,
        remote: remote,
        asOfDate: asOfDate,
      ),
    );

/// Pure-Dart O(N) UUID-indexed diff engine comparing two [PortfolioClient] snapshots.
class PortfolioDiffEngine {
  static const double _amountEps = 1e-6;
  static const double _priceRelEps = 1e-4; // 0.01% relative materiality threshold

  /// Computes an immutable [PortfolioDiffSummary] comparing [local] against [remote].
  ///
  /// - Uses O(N) UUID-indexed maps for accounts, portfolios, securities, and transactions.
  /// - Intentionally ignores transient sidecar live-quote overlays (`cachedPrices`,
  ///   `cachedLatest`), reporting security price diffs only when persisted prices
  ///   materially changed.
  /// - Safe to execute inside `Isolate.run`.
  static PortfolioDiffSummary diff({
    required PortfolioClient local,
    required PortfolioClient remote,
    DateTime? asOfDate,
  }) {
    final now = asOfDate ?? DateTime.now();
    final effectiveAsOf = DateTime(now.year, now.month, now.day);

    final localBaseCurr =
        PortfolioClient.normalizeCurrencyCode(local.baseCurrency, fallback: 'EUR');
    final remoteBaseCurr =
        PortfolioClient.normalizeCurrencyCode(remote.baseCurrency, fallback: 'EUR');
    final baseCurrencyChanged = !PortfolioClient.isSameCurrencyUnit(localBaseCurr, remoteBaseCurr);

    // Build persisted-only valuation views sharing missing FX pairs so sidecar live-quote
    // noise or one-sided FX cache hydration never fabricates phantom wealth/balance deltas.
    final localValClient = _persistedValuationView(local, fallbackFxFrom: remote);
    final remoteValClient = _persistedValuationView(remote, fallbackFxFrom: local);

    final localSecByUuid = {for (final s in local.securities) s.uuid: s};
    final remoteSecByUuid = {for (final s in remote.securities) s.uuid: s};
    final localAccByUuid = {for (final a in local.accounts) a.uuid: a};
    final remoteAccByUuid = {for (final a in remote.accounts) a.uuid: a};
    final localPortByUuid = {for (final p in local.portfolios) p.uuid: p};
    final remotePortByUuid = {for (final p in remote.portfolios) p.uuid: p};

    final accounts = _diffAccounts(
      local: local,
      remote: remote,
      localValClient: localValClient,
      remoteValClient: remoteValClient,
      baseCurrency: localBaseCurr,
      asOf: effectiveAsOf,
    );

    final portfolios = _diffPortfolios(
      local: local,
      remote: remote,
      localAccByUuid: localAccByUuid,
      remoteAccByUuid: remoteAccByUuid,
    );

    final securities = _diffSecurities(
      local: local,
      remote: remote,
    );

    final transactions = _diffTransactions(
      local: local,
      remote: remote,
      localSecByUuid: localSecByUuid,
      remoteSecByUuid: remoteSecByUuid,
    );

    final plans = _diffPlans(
      local: local,
      remote: remote,
      localSecByUuid: localSecByUuid,
      remoteSecByUuid: remoteSecByUuid,
      localAccByUuid: localAccByUuid,
      remoteAccByUuid: remoteAccByUuid,
      localPortByUuid: localPortByUuid,
      remotePortByUuid: remotePortByUuid,
    );

    final watchlists = _diffWatchlists(
      local: local,
      remote: remote,
      localSecByUuid: localSecByUuid,
      remoteSecByUuid: remoteSecByUuid,
    );

    final localStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
      localValClient,
      asOfDate: effectiveAsOf,
    );
    final remoteStmt = PortfolioAnalyticsEngine.computeStatementOfAssets(
      remoteValClient,
      asOfDate: effectiveAsOf,
    );

    final localTotalWealthBase = localStmt.totalWealthBase;
    final remoteTotalWealthBase = baseCurrencyChanged
        ? localValClient.convertCurrency(
            remoteStmt.totalWealthBase,
            remoteBaseCurr,
            localBaseCurr,
            effectiveAsOf,
          )
        : remoteStmt.totalWealthBase;
    final rawDelta = localTotalWealthBase - remoteTotalWealthBase;
    final netWealthDeltaBase = rawDelta.abs() <= _amountEps ? 0.0 : rawDelta;

    return PortfolioDiffSummary(
      baseCurrency: localBaseCurr,
      remoteBaseCurrency: remoteBaseCurr,
      baseCurrencyChanged: baseCurrencyChanged,
      localTotalWealthBase: localTotalWealthBase,
      remoteTotalWealthBase: remoteTotalWealthBase,
      netWealthDeltaBase: netWealthDeltaBase,
      accounts: accounts,
      portfolios: portfolios,
      securities: securities,
      transactions: transactions,
      plans: plans,
      watchlists: watchlists,
    );
  }

  /// Creates a lightweight read-only valuation view of [source] with all transient
  /// sidecar quotes stripped (using persisted prices only) and missing FX pairs
  /// supplemented from [fallbackFxFrom]. Never mutates [source].
  static PortfolioClient _persistedValuationView(
    PortfolioClient source, {
    required PortfolioClient fallbackFxFrom,
  }) {
    final hasAnySidecar = source.securities.any((s) => s.hasCachedQuotes);
    final sourceFx = source.exchangeRates;
    final fallbackFx = fallbackFxFrom.exchangeRates;

    Map<String, Map<DateTime, double>>? mergedFx;
    for (final entry in fallbackFx.entries) {
      final inv = PortfolioClient.inverseFxPairKey(entry.key);
      if (!sourceFx.containsKey(entry.key) &&
          (inv == null || !sourceFx.containsKey(inv))) {
        mergedFx ??= {
          for (final e in sourceFx.entries) e.key: Map<DateTime, double>.of(e.value),
        };
        mergedFx[entry.key] = Map<DateTime, double>.of(entry.value);
      }
    }

    if (!hasAnySidecar && mergedFx == null) {
      return source;
    }

    final securities = hasAnySidecar
        ? [
            for (final s in source.securities)
              s.hasCachedQuotes
                  ? Security(
                      uuid: s.uuid,
                      onlineId: s.onlineId,
                      name: s.name,
                      currencyCode: s.currencyCode,
                      isin: s.isin,
                      wkn: s.wkn,
                      tickerSymbol: s.tickerSymbol,
                      note: s.note,
                      feed: s.feed,
                      isRetired: s.isRetired,
                      prices: s.persistedPrices,
                      latest: s.persistedLatest,
                      updatedAt: s.persistedUpdatedAt,
                      events: s.events,
                    )
                  : s,
          ]
        : source.securities;

    return PortfolioClient(
      version: source.version,
      baseCurrency: source.baseCurrency,
      securities: securities,
      watchlists: source.watchlists,
      accounts: source.accounts,
      portfolios: source.portfolios,
      plans: source.plans,
      taxonomies: source.taxonomies,
      exchangeRates: mergedFx ?? sourceFx,
    );
  }

  // ---------------------------------------------------------------------------
  // ACCOUNTS
  // ---------------------------------------------------------------------------

  static List<AccountDiffItem> _diffAccounts({
    required PortfolioClient local,
    required PortfolioClient remote,
    required PortfolioClient localValClient,
    required PortfolioClient remoteValClient,
    required String baseCurrency,
    required DateTime asOf,
  }) {
    final localMap = _indexByKey(local.accounts, (a) => a.uuid);
    final remoteMap = _indexByKey(remote.accounts, (a) => a.uuid);
    final out = <AccountDiffItem>[];

    for (final entry in localMap.entries) {
      final l = entry.value;
      final r = remoteMap[entry.key];
      final lBal = l.balanceOn(asOf);
      final lBase = localValClient.convertCurrency(lBal, l.currencyCode, baseCurrency, asOf);
      if (r == null) {
        out.add(
          AccountDiffItem(
            uuid: l.uuid,
            kind: DiffChangeKind.localOnly,
            localName: l.name,
            localCurrency: l.currencyCode,
            localRetired: l.isRetired,
            localNote: _normStr(l.note),
            localBalanceNative: lBal,
            remoteBalanceNative: 0.0,
            balanceDeltaNative: lBal,
            localBalanceBase: lBase,
            remoteBalanceBase: 0.0,
            balanceDeltaBase: lBase,
          ),
        );
      } else {
        final rBal = r.balanceOn(asOf);
        final rBase = remoteValClient.convertCurrency(rBal, r.currencyCode, baseCurrency, asOf);
        final sameCurr = PortfolioClient.isSameCurrencyUnit(l.currencyCode, r.currencyCode);
        final deltaNative = sameCurr ? (lBal - rBal) : null;
        final deltaBase = lBase - rBase;

        final changed = <AccountDiffField>[];
        if (l.name != r.name) changed.add(AccountDiffField.name);
        if (!sameCurr) changed.add(AccountDiffField.currency);
        final balanceChanged = sameCurr
            ? (deltaNative!.abs() > _amountEps)
            : (deltaBase.abs() > _amountEps || (lBal - rBal).abs() > _amountEps);
        if (balanceChanged) changed.add(AccountDiffField.cashBalance);
        if (l.isRetired != r.isRetired) changed.add(AccountDiffField.retired);
        if (_normStr(l.note) != _normStr(r.note)) changed.add(AccountDiffField.note);

        if (changed.isNotEmpty) {
          out.add(
            AccountDiffItem(
              uuid: l.uuid,
              kind: DiffChangeKind.modified,
              localName: l.name,
              remoteName: r.name,
              localCurrency: l.currencyCode,
              remoteCurrency: r.currencyCode,
              localRetired: l.isRetired,
              remoteRetired: r.isRetired,
              localNote: _normStr(l.note),
              remoteNote: _normStr(r.note),
              localBalanceNative: lBal,
              remoteBalanceNative: rBal,
              balanceDeltaNative:
                  deltaNative == null ? null : (deltaNative.abs() <= _amountEps ? 0.0 : deltaNative),
              localBalanceBase: lBase,
              remoteBalanceBase: rBase,
              balanceDeltaBase: deltaBase.abs() <= _amountEps ? 0.0 : deltaBase,
              changedFields: changed,
            ),
          );
        }
      }
    }

    for (final entry in remoteMap.entries) {
      if (localMap.containsKey(entry.key)) continue;
      final r = entry.value;
      final rBal = r.balanceOn(asOf);
      final rBase = remoteValClient.convertCurrency(rBal, r.currencyCode, baseCurrency, asOf);
      out.add(
        AccountDiffItem(
          uuid: r.uuid,
          kind: DiffChangeKind.remoteOnly,
          remoteName: r.name,
          remoteCurrency: r.currencyCode,
          remoteRetired: r.isRetired,
          remoteNote: _normStr(r.note),
          localBalanceNative: 0.0,
          remoteBalanceNative: rBal,
          balanceDeltaNative: -rBal,
          localBalanceBase: 0.0,
          remoteBalanceBase: rBase,
          balanceDeltaBase: -rBase,
        ),
      );
    }

    out.sort((a, b) {
      final nameCmp = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      return nameCmp != 0 ? nameCmp : a.uuid.compareTo(b.uuid);
    });
    return out;
  }

  // ---------------------------------------------------------------------------
  // PORTFOLIOS
  // ---------------------------------------------------------------------------

  static List<PortfolioDiffItem> _diffPortfolios({
    required PortfolioClient local,
    required PortfolioClient remote,
    required Map<String, Account> localAccByUuid,
    required Map<String, Account> remoteAccByUuid,
  }) {
    final localMap = _indexByKey(local.portfolios, (p) => p.uuid);
    final remoteMap = _indexByKey(remote.portfolios, (p) => p.uuid);
    final out = <PortfolioDiffItem>[];

    for (final entry in localMap.entries) {
      final l = entry.value;
      final r = remoteMap[entry.key];
      final lRefName =
          l.referenceAccountUuid != null ? localAccByUuid[l.referenceAccountUuid!]?.name : null;
      if (r == null) {
        out.add(
          PortfolioDiffItem(
            uuid: l.uuid,
            kind: DiffChangeKind.localOnly,
            localName: l.name,
            localReferenceAccountName: lRefName,
            localRetired: l.isRetired,
            localNote: _normStr(l.note),
          ),
        );
      } else {
        final rRefName =
            r.referenceAccountUuid != null ? remoteAccByUuid[r.referenceAccountUuid!]?.name : null;
        final changed = <PortfolioDiffField>[];
        if (l.name != r.name) changed.add(PortfolioDiffField.name);
        if (_normStr(l.referenceAccountUuid) != _normStr(r.referenceAccountUuid)) {
          changed.add(PortfolioDiffField.referenceAccount);
        }
        if (l.isRetired != r.isRetired) changed.add(PortfolioDiffField.retired);
        if (_normStr(l.note) != _normStr(r.note)) changed.add(PortfolioDiffField.note);

        if (changed.isNotEmpty) {
          out.add(
            PortfolioDiffItem(
              uuid: l.uuid,
              kind: DiffChangeKind.modified,
              localName: l.name,
              remoteName: r.name,
              localReferenceAccountName: lRefName,
              remoteReferenceAccountName: rRefName,
              localRetired: l.isRetired,
              remoteRetired: r.isRetired,
              localNote: _normStr(l.note),
              remoteNote: _normStr(r.note),
              changedFields: changed,
            ),
          );
        }
      }
    }

    for (final entry in remoteMap.entries) {
      if (localMap.containsKey(entry.key)) continue;
      final r = entry.value;
      final rRefName =
          r.referenceAccountUuid != null ? remoteAccByUuid[r.referenceAccountUuid!]?.name : null;
      out.add(
        PortfolioDiffItem(
          uuid: r.uuid,
          kind: DiffChangeKind.remoteOnly,
          remoteName: r.name,
          remoteReferenceAccountName: rRefName,
          remoteRetired: r.isRetired,
          remoteNote: _normStr(r.note),
        ),
      );
    }

    out.sort((a, b) {
      final nameCmp = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      return nameCmp != 0 ? nameCmp : a.uuid.compareTo(b.uuid);
    });
    return out;
  }

  // ---------------------------------------------------------------------------
  // SECURITIES (persisted metadata & persisted prices; sidecar quotes ignored)
  // ---------------------------------------------------------------------------

  static List<SecurityDiffItem> _diffSecurities({
    required PortfolioClient local,
    required PortfolioClient remote,
  }) {
    final localMap = _indexByKey(local.securities, (s) => s.uuid);
    final remoteMap = _indexByKey(remote.securities, (s) => s.uuid);
    final out = <SecurityDiffItem>[];

    for (final entry in localMap.entries) {
      final l = entry.value;
      final r = remoteMap[entry.key];
      final lPersistedLatest = _latestPersistedPrice(l);
      if (r == null) {
        out.add(
          SecurityDiffItem(
            uuid: l.uuid,
            kind: DiffChangeKind.localOnly,
            localName: l.name,
            localCurrency: l.currencyCode,
            localTicker: _normStr(l.tickerSymbol),
            localIsin: _normStr(l.isin),
            localWkn: _normStr(l.wkn),
            localFeed: _normStr(l.feed),
            localLatestFeed: _normStr(l.latestFeed),
            localRetired: l.isRetired,
            localNote: _normStr(l.note),
            localPersistedLatestPrice: lPersistedLatest,
          ),
        );
      } else {
        final rPersistedLatest = _latestPersistedPrice(r);
        final changed = <SecurityDiffField>[];
        if (l.name != r.name) changed.add(SecurityDiffField.name);
        if (!PortfolioClient.isSameCurrencyUnit(l.currencyCode, r.currencyCode)) {
          changed.add(SecurityDiffField.currency);
        }
        if (_normStr(l.tickerSymbol) != _normStr(r.tickerSymbol)) {
          changed.add(SecurityDiffField.ticker);
        }
        if (_normStr(l.isin) != _normStr(r.isin)) {
          changed.add(SecurityDiffField.isin);
        }
        if (_normStr(l.wkn) != _normStr(r.wkn)) {
          changed.add(SecurityDiffField.wkn);
        }
        if (_normStr(l.feed) != _normStr(r.feed) ||
            _normStr(l.latestFeed) != _normStr(r.latestFeed)) {
          changed.add(SecurityDiffField.feed);
        }
        if (l.isRetired != r.isRetired) {
          changed.add(SecurityDiffField.retired);
        }
        if (_normStr(l.note) != _normStr(r.note)) {
          changed.add(SecurityDiffField.note);
        }

        final priceDiffCount = _countMaterialPersistedPriceDiffs(l, r);
        if (priceDiffCount > 0) {
          changed.add(SecurityDiffField.persistedPrices);
        }

        if (changed.isNotEmpty) {
          out.add(
            SecurityDiffItem(
              uuid: l.uuid,
              kind: DiffChangeKind.modified,
              localName: l.name,
              remoteName: r.name,
              localCurrency: l.currencyCode,
              remoteCurrency: r.currencyCode,
              localTicker: _normStr(l.tickerSymbol),
              remoteTicker: _normStr(r.tickerSymbol),
              localIsin: _normStr(l.isin),
              remoteIsin: _normStr(r.isin),
              localWkn: _normStr(l.wkn),
              remoteWkn: _normStr(r.wkn),
              localFeed: _normStr(l.feed),
              remoteFeed: _normStr(r.feed),
              localLatestFeed: _normStr(l.latestFeed),
              remoteLatestFeed: _normStr(r.latestFeed),
              localRetired: l.isRetired,
              remoteRetired: r.isRetired,
              localNote: _normStr(l.note),
              remoteNote: _normStr(r.note),
              localPersistedLatestPrice: lPersistedLatest,
              remotePersistedLatestPrice: rPersistedLatest,
              persistedPriceDiffCount: priceDiffCount,
              changedFields: changed,
            ),
          );
        }
      }
    }

    for (final entry in remoteMap.entries) {
      if (localMap.containsKey(entry.key)) continue;
      final r = entry.value;
      out.add(
        SecurityDiffItem(
          uuid: r.uuid,
          kind: DiffChangeKind.remoteOnly,
          remoteName: r.name,
          remoteCurrency: r.currencyCode,
          remoteTicker: _normStr(r.tickerSymbol),
          remoteIsin: _normStr(r.isin),
          remoteWkn: _normStr(r.wkn),
          remoteFeed: _normStr(r.feed),
          remoteLatestFeed: _normStr(r.latestFeed),
          remoteRetired: r.isRetired,
          remoteNote: _normStr(r.note),
          remotePersistedLatestPrice: _latestPersistedPrice(r),
        ),
      );
    }

    out.sort((a, b) {
      final nameCmp = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      return nameCmp != 0 ? nameCmp : a.uuid.compareTo(b.uuid);
    });
    return out;
  }

  static double? _latestPersistedPrice(Security s) {
    final hist = s.persistedPrices;
    final latest = s.persistedLatest;
    if (latest != null) {
      if (hist.isEmpty || _dayKey(latest.date) >= _dayKey(hist.last.date)) {
        return latest.value;
      }
      return hist.last.value;
    }
    return hist.isNotEmpty ? hist.last.value : null;
  }

  static bool _pricesMateriallyDiffer(double a, double b) {
    final diff = (a - b).abs();
    if (diff <= _amountEps) return false;
    final denom = max(a.abs(), b.abs());
    if (denom <= _amountEps) return diff > _amountEps;
    return (diff / denom) > _priceRelEps;
  }

  /// Counts material differences across Layer 1 (`persistedPrices` and `persistedLatest`)
  /// using an O(P) sorted two-pointer merge scan. Sidecar overlay quotes are never read.
  static int _countMaterialPersistedPriceDiffs(Security local, Security remote) {
    final lPrices = local.persistedPrices;
    final rPrices = remote.persistedPrices;
    int i = 0;
    int j = 0;
    int diffs = 0;

    while (i < lPrices.length && j < rPrices.length) {
      final lk = _dayKey(lPrices[i].date);
      final rk = _dayKey(rPrices[j].date);
      if (lk == rk) {
        if (lPrices[i].valueRaw != rPrices[j].valueRaw &&
            _pricesMateriallyDiffer(lPrices[i].value, rPrices[j].value)) {
          diffs++;
        }
        i++;
        j++;
      } else if (lk < rk) {
        diffs++;
        i++;
      } else {
        diffs++;
        j++;
      }
    }
    diffs += (lPrices.length - i) + (rPrices.length - j);

    final ll = local.persistedLatest;
    final rl = remote.persistedLatest;
    if ((ll == null) != (rl == null)) {
      diffs++;
    } else if (ll != null && rl != null) {
      if (_dayKey(ll.date) != _dayKey(rl.date) ||
          (ll.valueRaw != rl.valueRaw && _pricesMateriallyDiffer(ll.value, rl.value))) {
        diffs++;
      }
    }

    return diffs;
  }

  // ---------------------------------------------------------------------------
  // TRANSACTIONS (O(N) UUID-indexed across all accounts & portfolios, newest-first)
  // ---------------------------------------------------------------------------

  static List<TransactionDiffItem> _diffTransactions({
    required PortfolioClient local,
    required PortfolioClient remote,
    required Map<String, Security> localSecByUuid,
    required Map<String, Security> remoteSecByUuid,
  }) {
    final out = <TransactionDiffItem>[];

    // 1. Portfolio transactions
    final localPortTxs = <String, ({Portfolio owner, PortfolioTransaction tx})>{};
    final localPortCounts = <String, int>{};
    for (final port in local.portfolios) {
      for (final tx in port.transactions) {
        _putUnique(localPortTxs, localPortCounts, tx.uuid, (owner: port, tx: tx));
      }
    }
    final remotePortTxs = <String, ({Portfolio owner, PortfolioTransaction tx})>{};
    final remotePortCounts = <String, int>{};
    for (final port in remote.portfolios) {
      for (final tx in port.transactions) {
        _putUnique(remotePortTxs, remotePortCounts, tx.uuid, (owner: port, tx: tx));
      }
    }

    for (final entry in localPortTxs.entries) {
      final lItem = entry.value;
      final rItem = remotePortTxs[entry.key];
      final lSnap = _portfolioTxSnapshot(lItem.owner, lItem.tx, localSecByUuid);
      if (rItem == null) {
        out.add(
          TransactionDiffItem(
            uuid: lItem.tx.uuid,
            scope: TransactionDiffScope.portfolio,
            kind: DiffChangeKind.localOnly,
            local: lSnap,
          ),
        );
      } else {
        final rSnap = _portfolioTxSnapshot(rItem.owner, rItem.tx, remoteSecByUuid);
        final changed = _comparePortfolioTx(lItem.owner, lItem.tx, rItem.owner, rItem.tx);
        if (changed.isNotEmpty) {
          out.add(
            TransactionDiffItem(
              uuid: lItem.tx.uuid,
              scope: TransactionDiffScope.portfolio,
              kind: DiffChangeKind.modified,
              local: lSnap,
              remote: rSnap,
              changedFields: changed,
            ),
          );
        }
      }
    }

    for (final entry in remotePortTxs.entries) {
      if (localPortTxs.containsKey(entry.key)) continue;
      final rItem = entry.value;
      out.add(
        TransactionDiffItem(
          uuid: rItem.tx.uuid,
          scope: TransactionDiffScope.portfolio,
          kind: DiffChangeKind.remoteOnly,
          remote: _portfolioTxSnapshot(rItem.owner, rItem.tx, remoteSecByUuid),
        ),
      );
    }

    // 2. Account transactions
    final localAccTxs = <String, ({Account owner, AccountTransaction tx})>{};
    final localAccCounts = <String, int>{};
    for (final acc in local.accounts) {
      for (final tx in acc.transactions) {
        _putUnique(localAccTxs, localAccCounts, tx.uuid, (owner: acc, tx: tx));
      }
    }
    final remoteAccTxs = <String, ({Account owner, AccountTransaction tx})>{};
    final remoteAccCounts = <String, int>{};
    for (final acc in remote.accounts) {
      for (final tx in acc.transactions) {
        _putUnique(remoteAccTxs, remoteAccCounts, tx.uuid, (owner: acc, tx: tx));
      }
    }

    for (final entry in localAccTxs.entries) {
      final lItem = entry.value;
      final rItem = remoteAccTxs[entry.key];
      final lSnap = _accountTxSnapshot(lItem.owner, lItem.tx, localSecByUuid);
      if (rItem == null) {
        out.add(
          TransactionDiffItem(
            uuid: lItem.tx.uuid,
            scope: TransactionDiffScope.account,
            kind: DiffChangeKind.localOnly,
            local: lSnap,
          ),
        );
      } else {
        final rSnap = _accountTxSnapshot(rItem.owner, rItem.tx, remoteSecByUuid);
        final changed = _compareAccountTx(lItem.owner, lItem.tx, rItem.owner, rItem.tx);
        if (changed.isNotEmpty) {
          out.add(
            TransactionDiffItem(
              uuid: lItem.tx.uuid,
              scope: TransactionDiffScope.account,
              kind: DiffChangeKind.modified,
              local: lSnap,
              remote: rSnap,
              changedFields: changed,
            ),
          );
        }
      }
    }

    for (final entry in remoteAccTxs.entries) {
      if (localAccTxs.containsKey(entry.key)) continue;
      final rItem = entry.value;
      out.add(
        TransactionDiffItem(
          uuid: rItem.tx.uuid,
          scope: TransactionDiffScope.account,
          kind: DiffChangeKind.remoteOnly,
          remote: _accountTxSnapshot(rItem.owner, rItem.tx, remoteSecByUuid),
        ),
      );
    }

    // Sort newest-first, deterministic tie-breaking on UUID.
    out.sort((a, b) {
      final cmp = b.sortDate.compareTo(a.sortDate);
      if (cmp != 0) return cmp;
      return a.uuid.compareTo(b.uuid);
    });
    return out;
  }

  static TransactionDiffSnapshot _portfolioTxSnapshot(
    Portfolio owner,
    PortfolioTransaction tx,
    Map<String, Security> secByUuid,
  ) {
    return TransactionDiffSnapshot(
      date: tx.date,
      typeLabelKey: tx.type.xmlName,
      ownerUuid: owner.uuid,
      ownerName: owner.name,
      securityUuid: tx.securityUuid,
      securityName: secByUuid[tx.securityUuid]?.name,
      currencyCode: tx.currencyCode,
      amount: tx.amount,
      shares: tx.shares,
      fees: tx.fees,
      taxes: tx.taxes,
      note: _normStr(tx.note),
    );
  }

  static TransactionDiffSnapshot _accountTxSnapshot(
    Account owner,
    AccountTransaction tx,
    Map<String, Security> secByUuid,
  ) {
    return TransactionDiffSnapshot(
      date: tx.date,
      typeLabelKey: tx.type.xmlName,
      ownerUuid: owner.uuid,
      ownerName: owner.name,
      securityUuid: tx.securityUuid,
      securityName: tx.securityUuid != null ? secByUuid[tx.securityUuid!]?.name : null,
      currencyCode: tx.currencyCode,
      amount: tx.amount,
      shares: tx.shares,
      fees: tx.fees,
      taxes: tx.taxes,
      note: _normStr(tx.note),
    );
  }

  static List<TransactionDiffField> _comparePortfolioTx(
    Portfolio lOwner,
    PortfolioTransaction l,
    Portfolio rOwner,
    PortfolioTransaction r,
  ) {
    final changed = <TransactionDiffField>[];
    if (!_sameDateTime(l.date, r.date)) changed.add(TransactionDiffField.date);
    if (l.type != r.type) changed.add(TransactionDiffField.type);
    if (l.securityUuid != r.securityUuid) changed.add(TransactionDiffField.security);
    if (l.sharesRaw != r.sharesRaw) changed.add(TransactionDiffField.shares);
    if (l.amountRaw != r.amountRaw) changed.add(TransactionDiffField.amount);
    if (!PortfolioClient.isSameCurrencyUnit(l.currencyCode, r.currencyCode)) {
      changed.add(TransactionDiffField.currency);
    }
    if (!_sameUnitsOfType(l.units, r.units, TransactionUnitType.fee)) {
      changed.add(TransactionDiffField.fees);
    }
    if (!_sameUnitsOfType(l.units, r.units, TransactionUnitType.tax)) {
      changed.add(TransactionDiffField.taxes);
    }
    if (_normStr(l.note) != _normStr(r.note)) changed.add(TransactionDiffField.note);
    if (lOwner.uuid != rOwner.uuid) changed.add(TransactionDiffField.owner);
    return changed;
  }

  static List<TransactionDiffField> _compareAccountTx(
    Account lOwner,
    AccountTransaction l,
    Account rOwner,
    AccountTransaction r,
  ) {
    final changed = <TransactionDiffField>[];
    if (!_sameDateTime(l.date, r.date)) changed.add(TransactionDiffField.date);
    if (l.type != r.type) changed.add(TransactionDiffField.type);
    if (_normStr(l.securityUuid) != _normStr(r.securityUuid)) {
      changed.add(TransactionDiffField.security);
    }
    if (l.sharesRaw != r.sharesRaw) changed.add(TransactionDiffField.shares);
    if (l.amountRaw != r.amountRaw) changed.add(TransactionDiffField.amount);
    if (!PortfolioClient.isSameCurrencyUnit(l.currencyCode, r.currencyCode)) {
      changed.add(TransactionDiffField.currency);
    }
    if (!_sameUnitsOfType(l.units, r.units, TransactionUnitType.fee)) {
      changed.add(TransactionDiffField.fees);
    }
    if (!_sameUnitsOfType(l.units, r.units, TransactionUnitType.tax)) {
      changed.add(TransactionDiffField.taxes);
    }
    if (_normStr(l.note) != _normStr(r.note)) changed.add(TransactionDiffField.note);
    if (lOwner.uuid != rOwner.uuid) changed.add(TransactionDiffField.owner);
    return changed;
  }

  static bool _sameUnitsOfType(
    List<TransactionUnit> a,
    List<TransactionUnit> b,
    TransactionUnitType type,
  ) {
    int rawA = 0;
    int rawB = 0;
    final currTotalsA = <String, int>{};
    final currTotalsB = <String, int>{};
    for (final u in a) {
      if (u.type != type) continue;
      rawA += u.amountRaw;
      final c = PortfolioClient.normalizeCurrencyCode(u.currencyCode);
      currTotalsA[c] = (currTotalsA[c] ?? 0) + u.amountRaw;
    }
    for (final u in b) {
      if (u.type != type) continue;
      rawB += u.amountRaw;
      final c = PortfolioClient.normalizeCurrencyCode(u.currencyCode);
      currTotalsB[c] = (currTotalsB[c] ?? 0) + u.amountRaw;
    }
    if (rawA != rawB) return false;
    if (currTotalsA.length != currTotalsB.length) return false;
    for (final e in currTotalsA.entries) {
      if (currTotalsB[e.key] != e.value) return false;
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // INVESTMENT PLANS (matched across independent decodes where internalId rotates)
  // ---------------------------------------------------------------------------

  static List<InvestmentPlanDiffItem> _diffPlans({
    required PortfolioClient local,
    required PortfolioClient remote,
    required Map<String, Security> localSecByUuid,
    required Map<String, Security> remoteSecByUuid,
    required Map<String, Account> localAccByUuid,
    required Map<String, Account> remoteAccByUuid,
    required Map<String, Portfolio> localPortByUuid,
    required Map<String, Portfolio> remotePortByUuid,
  }) {
    final matchedPairs = <(InvestmentPlan, InvestmentPlan)>[];
    final unmatchedLocal = <int>{for (int i = 0; i < local.plans.length; i++) i};
    final unmatchedRemote = <int>{for (int i = 0; i < remote.plans.length; i++) i};

    void matchByKey(String? Function(InvestmentPlan) keyOf) {
      final remoteByKey = <String, List<int>>{};
      for (final ri in unmatchedRemote) {
        final k = keyOf(remote.plans[ri]);
        if (k != null) remoteByKey.putIfAbsent(k, () => []).add(ri);
      }
      final toConsume = <(int, int)>[];
      for (final li in unmatchedLocal) {
        final k = keyOf(local.plans[li]);
        if (k == null) continue;
        final candidates = remoteByKey[k];
        if (candidates != null && candidates.isNotEmpty) {
          final ri = candidates.removeAt(0);
          toConsume.add((li, ri));
        }
      }
      for (final (li, ri) in toConsume) {
        unmatchedLocal.remove(li);
        unmatchedRemote.remove(ri);
        matchedPairs.add((local.plans[li], remote.plans[ri]));
      }
    }

    // Pass 1: exact in-memory internalId (cloned clients)
    matchByKey((p) => p.internalId);
    // Pass 2: exact structural key (name + target entities)
    matchByKey(
      (p) => '${p.name.trim()}|${p.securityUuid ?? ''}|${p.portfolioUuid ?? ''}|${p.accountUuid ?? ''}',
    );
    // Pass 3: trimmed name (captures edits to amount/interval/security on a named plan)
    matchByKey((p) {
      final n = p.name.trim();
      return n.isEmpty ? null : n;
    });
    // Pass 4: structural identity without name (captures renaming an existing plan)
    matchByKey(
      (p) => '${p.securityUuid ?? ''}|${p.portfolioUuid ?? ''}|${p.accountUuid ?? ''}|${_dayKey(p.startDate)}',
    );

    String planCurrency(
      InvestmentPlan p,
      Map<String, Account> accMap,
      Map<String, Security> secMap,
      String fallback,
    ) =>
        accMap[p.accountUuid]?.currencyCode ??
        secMap[p.securityUuid]?.currencyCode ??
        fallback;

    final out = <InvestmentPlanDiffItem>[];

    for (final (l, r) in matchedPairs) {
      final changed = <InvestmentPlanDiffField>[];
      if (l.name != r.name) changed.add(InvestmentPlanDiffField.name);
      if (_normStr(l.securityUuid) != _normStr(r.securityUuid)) {
        changed.add(InvestmentPlanDiffField.security);
      }
      if (_normStr(l.portfolioUuid) != _normStr(r.portfolioUuid)) {
        changed.add(InvestmentPlanDiffField.portfolio);
      }
      if (_normStr(l.accountUuid) != _normStr(r.accountUuid)) {
        changed.add(InvestmentPlanDiffField.account);
      }
      if (l.autoGenerate != r.autoGenerate) changed.add(InvestmentPlanDiffField.autoGenerate);
      if (_dayKey(l.startDate) != _dayKey(r.startDate)) {
        changed.add(InvestmentPlanDiffField.startDate);
      }
      if (l.intervalMonths != r.intervalMonths) {
        changed.add(InvestmentPlanDiffField.intervalMonths);
      }
      if (l.amountRaw != r.amountRaw) changed.add(InvestmentPlanDiffField.amount);
      if (l.feesRaw != r.feesRaw) changed.add(InvestmentPlanDiffField.fees);
      if (l.taxesRaw != r.taxesRaw) changed.add(InvestmentPlanDiffField.taxes);
      if (_normStr(l.note) != _normStr(r.note)) changed.add(InvestmentPlanDiffField.note);

      if (changed.isNotEmpty) {
        out.add(
          InvestmentPlanDiffItem(
            id: l.internalId,
            kind: DiffChangeKind.modified,
            localName: l.name,
            remoteName: r.name,
            localSecurityName: localSecByUuid[l.securityUuid]?.name,
            remoteSecurityName: remoteSecByUuid[r.securityUuid]?.name,
            localPortfolioName: localPortByUuid[l.portfolioUuid]?.name,
            remotePortfolioName: remotePortByUuid[r.portfolioUuid]?.name,
            localAccountName: localAccByUuid[l.accountUuid]?.name,
            remoteAccountName: remoteAccByUuid[r.accountUuid]?.name,
            localCurrency: planCurrency(l, localAccByUuid, localSecByUuid, local.baseCurrency),
            remoteCurrency: planCurrency(r, remoteAccByUuid, remoteSecByUuid, remote.baseCurrency),
            localAutoGenerate: l.autoGenerate,
            remoteAutoGenerate: r.autoGenerate,
            localStartDate: l.startDate,
            remoteStartDate: r.startDate,
            localIntervalMonths: l.intervalMonths,
            remoteIntervalMonths: r.intervalMonths,
            localAmount: l.amount,
            remoteAmount: r.amount,
            localFees: l.fees,
            remoteFees: r.fees,
            localTaxes: l.taxes,
            remoteTaxes: r.taxes,
            localNote: _normStr(l.note),
            remoteNote: _normStr(r.note),
            changedFields: changed,
          ),
        );
      }
    }

    for (final li in unmatchedLocal) {
      final l = local.plans[li];
      out.add(
        InvestmentPlanDiffItem(
          id: l.internalId,
          kind: DiffChangeKind.localOnly,
          localName: l.name,
          localSecurityName: localSecByUuid[l.securityUuid]?.name,
          localPortfolioName: localPortByUuid[l.portfolioUuid]?.name,
          localAccountName: localAccByUuid[l.accountUuid]?.name,
          localCurrency: planCurrency(l, localAccByUuid, localSecByUuid, local.baseCurrency),
          localAutoGenerate: l.autoGenerate,
          localStartDate: l.startDate,
          localIntervalMonths: l.intervalMonths,
          localAmount: l.amount,
          localFees: l.fees,
          localTaxes: l.taxes,
          localNote: _normStr(l.note),
        ),
      );
    }

    for (final ri in unmatchedRemote) {
      final r = remote.plans[ri];
      out.add(
        InvestmentPlanDiffItem(
          id: r.internalId,
          kind: DiffChangeKind.remoteOnly,
          remoteName: r.name,
          remoteSecurityName: remoteSecByUuid[r.securityUuid]?.name,
          remotePortfolioName: remotePortByUuid[r.portfolioUuid]?.name,
          remoteAccountName: remoteAccByUuid[r.accountUuid]?.name,
          remoteCurrency: planCurrency(r, remoteAccByUuid, remoteSecByUuid, remote.baseCurrency),
          remoteAutoGenerate: r.autoGenerate,
          remoteStartDate: r.startDate,
          remoteIntervalMonths: r.intervalMonths,
          remoteAmount: r.amount,
          remoteFees: r.fees,
          remoteTaxes: r.taxes,
          remoteNote: _normStr(r.note),
        ),
      );
    }

    out.sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return out;
  }

  // ---------------------------------------------------------------------------
  // WATCHLISTS (matched across independent decodes where internalId rotates)
  // ---------------------------------------------------------------------------

  static List<WatchlistDiffItem> _diffWatchlists({
    required PortfolioClient local,
    required PortfolioClient remote,
    required Map<String, Security> localSecByUuid,
    required Map<String, Security> remoteSecByUuid,
  }) {
    final matchedPairs = <(Watchlist, Watchlist)>[];
    final unmatchedLocal = <int>{for (int i = 0; i < local.watchlists.length; i++) i};
    final unmatchedRemote = <int>{for (int i = 0; i < remote.watchlists.length; i++) i};

    void matchByKey(String? Function(Watchlist) keyOf) {
      final remoteByKey = <String, List<int>>{};
      for (final ri in unmatchedRemote) {
        final k = keyOf(remote.watchlists[ri]);
        if (k != null) remoteByKey.putIfAbsent(k, () => []).add(ri);
      }
      final toConsume = <(int, int)>[];
      for (final li in unmatchedLocal) {
        final k = keyOf(local.watchlists[li]);
        if (k == null) continue;
        final candidates = remoteByKey[k];
        if (candidates != null && candidates.isNotEmpty) {
          final ri = candidates.removeAt(0);
          toConsume.add((li, ri));
        }
      }
      for (final (li, ri) in toConsume) {
        unmatchedLocal.remove(li);
        unmatchedRemote.remove(ri);
        matchedPairs.add((local.watchlists[li], remote.watchlists[ri]));
      }
    }

    // Pass 1: exact internalId
    matchByKey((w) => w.internalId);
    // Pass 2: exact trimmed name
    matchByKey((w) {
      final n = w.name.trim();
      return n.isEmpty ? null : n;
    });
    // Pass 3: identical non-empty sorted security UUID set (captures watchlist rename)
    matchByKey((w) {
      if (w.securityUuids.isEmpty) return null;
      final sorted = w.securityUuids.toSet().toList()..sort();
      return sorted.join(',');
    });

    final out = <WatchlistDiffItem>[];

    for (final (l, r) in matchedPairs) {
      final lSet = l.securityUuids.toSet();
      final rSet = r.securityUuids.toSet();
      final localOnlyUuids = lSet.difference(rSet);
      final remoteOnlyUuids = rSet.difference(lSet);

      final changed = <WatchlistDiffField>[];
      if (l.name != r.name) changed.add(WatchlistDiffField.name);
      if (localOnlyUuids.isNotEmpty || remoteOnlyUuids.isNotEmpty) {
        changed.add(WatchlistDiffField.securities);
      }

      if (changed.isNotEmpty) {
        final localOnlyNames = [
          for (final u in localOnlyUuids) localSecByUuid[u]?.name ?? remoteSecByUuid[u]?.name ?? u,
        ]..sort();
        final remoteOnlyNames = [
          for (final u in remoteOnlyUuids) remoteSecByUuid[u]?.name ?? localSecByUuid[u]?.name ?? u,
        ]..sort();
        out.add(
          WatchlistDiffItem(
            id: l.internalId,
            kind: DiffChangeKind.modified,
            localName: l.name,
            remoteName: r.name,
            localSecurityCount: lSet.length,
            remoteSecurityCount: rSet.length,
            localOnlySecurityNames: localOnlyNames,
            remoteOnlySecurityNames: remoteOnlyNames,
            changedFields: changed,
          ),
        );
      }
    }

    for (final li in unmatchedLocal) {
      final l = local.watchlists[li];
      final lSet = l.securityUuids.toSet();
      final names = [for (final u in lSet) localSecByUuid[u]?.name ?? u]..sort();
      out.add(
        WatchlistDiffItem(
          id: l.internalId,
          kind: DiffChangeKind.localOnly,
          localName: l.name,
          localSecurityCount: lSet.length,
          remoteSecurityCount: 0,
          localOnlySecurityNames: names,
        ),
      );
    }

    for (final ri in unmatchedRemote) {
      final r = remote.watchlists[ri];
      final rSet = r.securityUuids.toSet();
      final names = [for (final u in rSet) remoteSecByUuid[u]?.name ?? u]..sort();
      out.add(
        WatchlistDiffItem(
          id: r.internalId,
          kind: DiffChangeKind.remoteOnly,
          remoteName: r.name,
          localSecurityCount: 0,
          remoteSecurityCount: rSet.length,
          remoteOnlySecurityNames: names,
        ),
      );
    }

    out.sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return out;
  }

  // ---------------------------------------------------------------------------
  // HELPERS
  // ---------------------------------------------------------------------------

  static Map<String, T> _indexByKey<T>(List<T> items, String Function(T) keyOf) {
    final map = <String, T>{};
    final counts = <String, int>{};
    for (final item in items) {
      _putUnique(map, counts, keyOf(item), item);
    }
    return map;
  }

  static void _putUnique<T>(
    Map<String, T> map,
    Map<String, int> counts,
    String key,
    T value,
  ) {
    final next = (counts[key] ?? 0) + 1;
    counts[key] = next;
    if (next == 1 && !map.containsKey(key)) {
      map[key] = value;
      return;
    }
    var suffix = next;
    var candidate = '$key#$suffix';
    while (map.containsKey(candidate)) {
      suffix++;
      candidate = '$key#$suffix';
    }
    counts[key] = suffix;
    map[candidate] = value;
  }

  static String? _normStr(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  static bool _sameDateTime(DateTime a, DateTime b) =>
      a.year == b.year &&
      a.month == b.month &&
      a.day == b.day &&
      a.hour == b.hour &&
      a.minute == b.minute &&
      a.second == b.second;
}
