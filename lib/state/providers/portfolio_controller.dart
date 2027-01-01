import 'dart:async' show Completer, unawaited;
import 'package:flutter/foundation.dart' show VoidCallback, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/logging/app_logger.dart';
import '../../core/preferences/app_preferences.dart';
import '../../core/security/native_bridge.dart';
import '../../core/security/secure_vault_service.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/portfolio_crypto.dart';
import '../../domain/parser/portfolio_xml_codec.dart';
import '../services/home_widget_sync_service.dart';
import 'portfolio_state.dart';

typedef PortfolioSyncSnapshot = ({
  String entryId,
  int epoch,
  int mutationSeq,
  int completedSeq,
});

/// Thrown when a queued actor command belongs to an older portfolio epoch or
/// entry than the currently active session.
class StalePortfolioEpochException implements Exception {
  final int expectedEpoch;
  final int actualEpoch;
  final String? expectedEntryId;
  final String? actualEntryId;

  const StalePortfolioEpochException({
    required this.expectedEpoch,
    required this.actualEpoch,
    this.expectedEntryId,
    this.actualEntryId,
  });

  @override
  String toString() =>
      'Stale portfolio epoch: expected epoch=$expectedEpoch entry=$expectedEntryId, '
      'actual epoch=$actualEpoch entry=$actualEntryId';
}

/// Exclusive handle passed to commands executing inside [PortfolioController]'s
/// single-writer serialized command queue.
///
/// All state/password/epoch transitions and persistence commits run through this
/// context while holding the actor lock so concurrent syncs, stale-password
/// writes, and split-brain disk commits are structurally impossible.
class PortfolioActorContext {
  final PortfolioController _controller;

  const PortfolioActorContext._(this._controller);

  int get epoch => _controller._portfolioEpoch;
  PortfolioState get state => _controller.currentState;
  PortfolioClient? get client => _controller.currentState.client;
  PortfolioFileEntry? get activeEntry => _controller.currentState.activeEntry;
  String? get activePassword => _controller._activePassword;
  int get mutationSeq => _controller._mutationSeq;
  int get completedSeq => _controller._mutationCompletedSeq;

  bool isSameSession(int expectedEpoch, String? expectedEntryId) =>
      _controller._portfolioEpoch == expectedEpoch &&
      (expectedEntryId == null || _controller.currentState.activeEntry?.id == expectedEntryId);

  void setActivePassword(String? password) {
    _controller._activePassword = password;
  }

  void updateState(PortfolioState Function(PortfolioState current) updater) {
    _controller.updateState(updater);
  }

  /// Atomically replaces the active [PortfolioClient], bumps the session epoch
  /// (invalidating any queued commands from older epochs), updates
  /// `activeEntry` + `activePassword`, and refreshes home widgets & alerts.
  int replaceSession({
    required PortfolioClient client,
    required PortfolioFileEntry entry,
    required List<PortfolioFileEntry> entries,
    String? activePassword,
    bool updatePassword = true,
    bool clearScopeFilter = true,
    bool clearPendingConflict = true,
    String? pendingSafConflict,
    bool clearSafConflict = true,
    ReportingPeriod? period,
    DateTime? customStartDate,
    bool bumpEpoch = true,
  }) {
    final nextEpoch = bumpEpoch ? _controller.beginEpoch() : _controller._portfolioEpoch;
    _controller.applyLoadedSession(
      client: client,
      entry: entry,
      entries: entries,
      activePassword: activePassword,
      updatePassword: updatePassword,
      clearScopeFilter: clearScopeFilter,
      clearPendingConflict: clearPendingConflict,
      pendingSafConflict: pendingSafConflict,
      clearSafConflict: clearSafConflict,
      period: period,
      customStartDate: customStartDate,
    );
    return nextEpoch;
  }

  /// Persists the actor's active [PortfolioClient] using the current live
  /// `(activeEntry, activePassword, epoch)` inside the already-held actor turn.
  Future<void> persistCurrentClient({
    bool forceOverwriteSaf = false,
    bool? includeCachedQuotes,
    VoidCallback? onErrorRollback,
  }) async {
    final currentClient = client;
    final currentEntry = activeEntry;
    if (currentClient == null || currentEntry == null) return;
    await _controller._persistMutationUnlocked(
      client: currentClient,
      entry: currentEntry,
      epoch: epoch,
      forceOverwriteSaf: forceOverwriteSaf,
      includeCachedQuotes: includeCachedQuotes,
      onErrorRollback: onErrorRollback,
    );
  }
}

/// Single-responsibility active portfolio session state notifier.
///
/// Owns [PortfolioState], session epoch/password tracking, reporting view
/// filters, and the serialized atomic persistence queue. Domain CRUD, file/backup
/// management, cloud/SAF sync, and live quote refresh live in dedicated sibling
/// services that compose with this controller.
class PortfolioController extends StateNotifier<PortfolioState> {
  final PortfolioStorageRepository storage;
  final SecureVaultService vault;
  final AppPreferencesStore preferences;
  final HomeWidgetSyncService homeWidget;
  final Future<void> Function(PortfolioFileEntry entry, int epoch)? onLaunchLoaded;

  String? _activePassword;
  int _portfolioEpoch = 0;
  int _mutationSeq = 0;
  int _mutationCompletedSeq = 0;
  int _inFlightMutations = 0;
  Future<void>? _activeMutationChain;

  PortfolioController.withServices({
    required this.storage,
    required this.vault,
    required this.preferences,
    required this.homeWidget,
    this.onLaunchLoaded,
    PortfolioState initialState = const PortfolioState(),
    bool autoInit = true,
  }) : super(initialState) {
    if (autoInit) {
      initialize();
    }
  }

  /// Creates a [PortfolioController] while reusing a single [SecureVaultService]
  /// and [AppPreferencesStore] instance across the controller and [HomeWidgetSyncService]
  /// when optional dependencies are omitted.
  factory PortfolioController({
    required PortfolioStorageRepository storage,
    SecureVaultService? vault,
    AppPreferencesStore? preferences,
    PlatformBridge? platform,
    HomeWidgetSyncService? homeWidget,
    Future<void> Function(PortfolioFileEntry entry, int epoch)? onLaunchLoaded,
    PortfolioState initialState = const PortfolioState(),
    bool autoInit = true,
  }) {
    final resolvedVault = vault ?? SecureVaultService();
    final resolvedPrefs = preferences ?? const SharedPreferencesAppStore();
    final resolvedHomeWidget = homeWidget ??
        HomeWidgetSyncService(
          platform: platform ?? NativeBridge.bridge,
          preferences: resolvedPrefs,
          vault: resolvedVault,
        );
    return PortfolioController.withServices(
      storage: storage,
      vault: resolvedVault,
      preferences: resolvedPrefs,
      homeWidget: resolvedHomeWidget,
      onLaunchLoaded: onLaunchLoaded,
      initialState: initialState,
      autoInit: autoInit,
    );
  }

  // ---------------------------------------------------------------------------
  // SESSION SNAPSHOT & CONCURRENCY PRIMITIVES (used by sibling services)
  // ---------------------------------------------------------------------------

  PortfolioState get currentState => state;
  String? get activePassword => _activePassword;
  int get portfolioEpoch => _portfolioEpoch;

  int beginEpoch() => ++_portfolioEpoch;

  void setActivePassword(String? password) {
    _activePassword = password;
  }

  bool isSameSession(int epoch, String entryId) =>
      epoch == _portfolioEpoch && state.activeEntry?.id == entryId;

  PortfolioSyncSnapshot? captureSyncSnapshot() {
    final entry = state.activeEntry;
    if (entry == null) return null;
    return (
      entryId: entry.id,
      epoch: _portfolioEpoch,
      mutationSeq: _mutationSeq,
      completedSeq: _mutationCompletedSeq,
    );
  }

  bool hasLocalMutationsSince(
    int startMutationSeq, {
    int? startCompletedSeq,
    bool checkInFlight = false,
  }) =>
      _mutationSeq != startMutationSeq ||
      (startCompletedSeq != null && _mutationCompletedSeq != startCompletedSeq) ||
      (checkInFlight && _inFlightMutations > 0);

  Future<void> drainInFlightMutations() async {
    while (_inFlightMutations > 0) {
      final pending = _activeMutationChain;
      if (pending == null) break;
      try {
        await pending;
      } catch (_) {}
      if (identical(pending, _activeMutationChain)) break;
    }
  }

  /// Enqueues [action] onto the single-writer serialized command queue owning
  /// `(client, activeEntry, activePassword, epoch)`.
  ///
  /// When [expectedEpoch] or [expectedEntryId] is provided, the command is
  /// rejected with [StalePortfolioEpochException] before running if an earlier
  /// job replaced the portfolio or bumped the epoch.
  Future<T> runActorCommand<T>(
    Future<T> Function(PortfolioActorContext ctx) action, {
    int? expectedEpoch,
    String? expectedEntryId,
    bool trackAsLocalMutation = false,
  }) async {
    final completer = Completer<void>();
    final prevChain = _activeMutationChain;
    _activeMutationChain = completer.future;
    if (trackAsLocalMutation) {
      _mutationSeq++;
      _inFlightMutations++;
    }
    try {
      if (prevChain != null) {
        try {
          await prevChain;
        } catch (_) {}
      }
      if (expectedEpoch != null && expectedEpoch != _portfolioEpoch) {
        throw StalePortfolioEpochException(
          expectedEpoch: expectedEpoch,
          actualEpoch: _portfolioEpoch,
          expectedEntryId: expectedEntryId,
          actualEntryId: state.activeEntry?.id,
        );
      }
      if (expectedEntryId != null && state.activeEntry?.id != expectedEntryId) {
        throw StalePortfolioEpochException(
          expectedEpoch: expectedEpoch ?? _portfolioEpoch,
          actualEpoch: _portfolioEpoch,
          expectedEntryId: expectedEntryId,
          actualEntryId: state.activeEntry?.id,
        );
      }
      return await action(PortfolioActorContext._(this));
    } finally {
      if (trackAsLocalMutation) {
        _inFlightMutations--;
        _mutationCompletedSeq++;
      }
      if (identical(_activeMutationChain, completer.future)) {
        _activeMutationChain = null;
      }
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// Enqueues [action] on the single-writer command queue and returns `null`
  /// cleanly (without executing [action]) if [expectedEpoch] or [expectedEntryId]
  /// became stale while waiting in the queue.
  Future<T?> runActorCommandIfCurrent<T>(
    Future<T> Function(PortfolioActorContext ctx) action, {
    required int expectedEpoch,
    String? expectedEntryId,
    bool trackAsLocalMutation = false,
  }) async {
    try {
      return await runActorCommand(
        action,
        expectedEpoch: expectedEpoch,
        expectedEntryId: expectedEntryId,
        trackAsLocalMutation: trackAsLocalMutation,
      );
    } on StalePortfolioEpochException {
      return null;
    }
  }

  Future<T> runSerializedMutation<T>(Future<T> Function() action) =>
      runActorCommand((_) => action(), trackAsLocalMutation: true);

  void updateState(PortfolioState Function(PortfolioState current) updater) {
    state = updater(state);
  }

  @visibleForTesting
  void setStateForTest(PortfolioState next) {
    state = next;
  }

  Future<bool> shouldPersistQuotesToFile() async {
    try {
      return await preferences.getBool(AppPrefKeys.persistQuotesToFile) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Applies a freshly loaded or replaced portfolio into [state] and dispatches
  /// asynchronous home-widget + background-alert updates.
  void applyLoadedSession({
    required PortfolioClient client,
    required PortfolioFileEntry entry,
    required List<PortfolioFileEntry> entries,
    String? activePassword,
    bool updatePassword = false,
    bool clearScopeFilter = true,
    bool clearPendingConflict = true,
    String? pendingSafConflict,
    bool clearSafConflict = true,
    ReportingPeriod? period,
    DateTime? customStartDate,
  }) {
    if (updatePassword) {
      _activePassword = activePassword;
    }
    state = state.copyWith(
      isLoading: false,
      isUpdatingQuotes: false,
      isSyncing: false,
      client: client,
      activeEntry: entry,
      entries: entries,
      period: period,
      customStartDate: customStartDate,
      clearScopeFilter: clearScopeFilter,
      clearPendingConflict: clearPendingConflict,
      pendingSafConflict: pendingSafConflict,
      clearSafConflict: clearSafConflict,
      clearError: true,
      revision: state.revision + 1,
    );
    unawaited(_syncHomeWidget(client, entry));
    unawaited(homeWidget.syncBackgroundAlerts(client, portfolioEntryId: entry.id));
  }

  // ---------------------------------------------------------------------------
  // PREFERENCES & LIFECYCLE
  // ---------------------------------------------------------------------------

  Future<(ReportingPeriod, DateTime?)> _loadSavedPeriodPrefs() async {
    try {
      final dateStr = await preferences.getString(AppPrefKeys.customStartDate);
      final parsedDate = dateStr != null ? DateTime.tryParse(dateStr) : null;
      final periodStr = await preferences.getString(AppPrefKeys.selectedPeriod);
      var period = ReportingPeriod.values.firstWhere(
        (p) => p.name == periodStr,
        orElse: () => ReportingPeriod.p1Y,
      );
      if (period == ReportingPeriod.custom && parsedDate == null) {
        period = ReportingPeriod.p1Y;
      }
      return (period, parsedDate);
    } catch (_) {
      return (ReportingPeriod.p1Y, null);
    }
  }

  Future<void> _savePeriodPrefs({ReportingPeriod? period, DateTime? customStartDate}) async {
    try {
      if (period != null) {
        await preferences.setString(AppPrefKeys.selectedPeriod, period.name);
      }
      if (customStartDate != null) {
        await preferences.setString(
          AppPrefKeys.customStartDate,
          AppFormatters.isoDate(customStartDate),
        );
      }
    } catch (_) {}
  }

  Future<({DecodedPortfolio decoded, PortfolioFileEntry entry, List<PortfolioFileEntry> entries, String? safConflict, String? activePassword})?>
      _loadEntryFromStorage(
    PortfolioFileEntry entry, {
    required int epoch,
    required String? explicitPassword,
    required bool savePasswordWhenProvided,
    required bool setActiveInStorage,
  }) async {
    final pwd = explicitPassword ??
        (entry.format.isEncrypted ? await vault.readPortfolioPassword(entry.id) : null);
    if (epoch != _portfolioEpoch) return null;

    DecodedPortfolio decoded;
    String? safConflictMessage;
    try {
      decoded = await storage.loadFromEntry(entry, password: pwd);
    } on SafConflictException catch (e) {
      AppLogger.warn('SAF', 'Unsynced local edits diverge from external SAF file', e);
      safConflictMessage = e.message;
      decoded = await storage.loadFromEntry(entry, password: pwd, skipSafRead: true);
    }
    if (epoch != _portfolioEpoch) return null;

    final shouldPersistPwd = savePasswordWhenProvided
        ? (explicitPassword != null && decoded.format.isEncrypted)
        : (pwd != null && decoded.format.isEncrypted);
    if (shouldPersistPwd) {
      await vault.savePortfolioPassword(entry.id, explicitPassword ?? pwd!);
      if (epoch != _portfolioEpoch) return null;
    }

    final refreshedEntries = await storage.listEntries();
    if (epoch != _portfolioEpoch) return null;
    final refreshedEntry = refreshedEntries.firstWhere(
      (e) => e.id == entry.id,
      orElse: () => entry,
    );
    if (setActiveInStorage) {
      await storage.setActivePortfolioId(refreshedEntry.id);
      if (epoch != _portfolioEpoch) return null;
    }

    return (
      decoded: decoded,
      entry: refreshedEntry,
      entries: refreshedEntries,
      safConflict: safConflictMessage,
      activePassword: decoded.format.isEncrypted ? pwd : null,
    );
  }

  Future<void> initialize({String? password}) async {
    final epoch = beginEpoch();
    state = state.copyWith(
      isLoading: true,
      isUpdatingQuotes: false,
      isSyncing: false,
      clearError: true,
    );
    List<PortfolioFileEntry> entries = const [];
    PortfolioFileEntry? selected;
    ReportingPeriod savedPeriod = state.period;
    DateTime? savedCustomDate = state.customStartDate;
    try {
      final prefs = await _loadSavedPeriodPrefs();
      if (epoch != _portfolioEpoch) return;
      savedPeriod = prefs.$1;
      savedCustomDate = prefs.$2;
      entries = await storage.listEntries();
      if (epoch != _portfolioEpoch) return;

      if (entries.isEmpty) {
        final (demoEntry, demoClient) = await storage.createDemoPortfolio();
        if (epoch != _portfolioEpoch) return;
        applyLoadedSession(
          client: demoClient,
          entry: demoEntry,
          entries: [demoEntry],
          activePassword: null,
          updatePassword: true,
          clearScopeFilter: false,
          clearPendingConflict: false,
          clearSafConflict: false,
          period: savedPeriod,
          customStartDate: savedCustomDate,
        );
        return;
      }

      final activeId = await storage.getActivePortfolioId();
      if (epoch != _portfolioEpoch) return;
      selected = entries.firstWhere((e) => e.id == activeId, orElse: () => entries.first);

      final loaded = await _loadEntryFromStorage(
        selected,
        epoch: epoch,
        explicitPassword: password,
        savePasswordWhenProvided: true,
        setActiveInStorage: false,
      );
      if (loaded == null || epoch != _portfolioEpoch) return;

      applyLoadedSession(
        client: loaded.decoded.client,
        entry: loaded.entry,
        entries: loaded.entries,
        activePassword: loaded.activePassword,
        updatePassword: true,
        clearScopeFilter: false,
        clearPendingConflict: false,
        pendingSafConflict: loaded.safConflict,
        clearSafConflict: loaded.safConflict == null,
        period: savedPeriod,
        customStartDate: savedCustomDate,
      );
      if (onLaunchLoaded != null) {
        unawaited(onLaunchLoaded!(loaded.entry, epoch));
      }
    } catch (e) {
      AppLogger.error('PortfolioController', 'initialize failed', e);
      if (epoch != _portfolioEpoch) return;
      _activePassword = null;
      state = state.copyWith(
        isLoading: false,
        clearClient: true,
        activeEntry: selected ?? state.activeEntry,
        entries: entries.isNotEmpty ? entries : state.entries,
        period: savedPeriod,
        customStartDate: savedCustomDate,
        errorMessage: e.toString(),
        requiresPassword: e is IncorrectPortfolioPasswordException,
      );
      unawaited(homeWidget.clearWidgetAndAlerts());
    }
  }

  Future<void> unlockActivePortfolio(String password) async {
    final entry = state.activeEntry;
    if (entry != null) {
      await switchPortfolio(entry, password: password);
    } else {
      await initialize(password: password);
    }
  }

  Future<void> switchPortfolio(PortfolioFileEntry entry, {String? password}) async {
    final epoch = beginEpoch();
    state = state.copyWith(
      isLoading: true,
      isUpdatingQuotes: false,
      isSyncing: false,
      clearError: true,
    );
    try {
      final loaded = await _loadEntryFromStorage(
        entry,
        epoch: epoch,
        explicitPassword: password,
        savePasswordWhenProvided: false,
        setActiveInStorage: true,
      );
      if (loaded == null || epoch != _portfolioEpoch) return;

      applyLoadedSession(
        client: loaded.decoded.client,
        entry: loaded.entry,
        entries: loaded.entries,
        activePassword: loaded.activePassword,
        updatePassword: true,
        pendingSafConflict: loaded.safConflict,
        clearSafConflict: loaded.safConflict == null,
      );
    } catch (e) {
      AppLogger.error('PortfolioController', 'switchPortfolio failed', e);
      if (epoch != _portfolioEpoch) return;
      List<PortfolioFileEntry> refreshedEntries = state.entries;
      try {
        final listed = await storage.listEntries();
        if (epoch != _portfolioEpoch) return;
        if (listed.isNotEmpty) refreshedEntries = listed;
      } catch (_) {}
      if (epoch != _portfolioEpoch) return;
      _activePassword = null;
      state = state.copyWith(
        isLoading: false,
        clearClient: true,
        activeEntry: entry,
        entries: refreshedEntries,
        errorMessage: e.toString(),
        requiresPassword: e is IncorrectPortfolioPasswordException,
      );
      unawaited(homeWidget.clearWidgetAndAlerts());
    }
  }

  // ---------------------------------------------------------------------------
  // VIEW FILTERS & WIDGET REFRESH
  // ---------------------------------------------------------------------------

  Future<void> _syncHomeWidget(
    PortfolioClient client,
    PortfolioFileEntry entry, {
    bool? overrideDiscreet,
    bool forceImmediate = false,
  }) =>
      homeWidget.syncWidget(
        client,
        entry,
        period: state.period,
        customStartDate: state.customStartDate,
        revision: state.revision,
        hasScopeFilter: state.hasScopeFilter,
        overrideDiscreet: overrideDiscreet,
        forceImmediate: forceImmediate,
      );

  Future<void> refreshHomeWidgetNow({
    bool? overrideDiscreet,
    bool forceImmediate = true,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client != null && entry != null) {
      await _syncHomeWidget(
        client,
        entry,
        overrideDiscreet: overrideDiscreet,
        forceImmediate: forceImmediate,
      );
    } else {
      await homeWidget.clearWidget();
    }
  }

  void setPeriod(ReportingPeriod period) {
    state = state.copyWith(period: period);
    unawaited(_savePeriodPrefs(period: period));
  }

  void setCustomStartDate(DateTime startDate) {
    final normalized = DateTime(startDate.year, startDate.month, startDate.day);
    state = state.copyWith(period: ReportingPeriod.custom, customStartDate: normalized);
    unawaited(_savePeriodPrefs(period: ReportingPeriod.custom, customStartDate: normalized));
  }

  void setScopeFilter({String? portfolioUuid, String? accountUuid}) {
    if (portfolioUuid == null && accountUuid == null) {
      state = state.copyWith(clearScopeFilter: true);
    } else {
      state = state
          .copyWith(clearScopeFilter: true)
          .copyWith(selectedPortfolioUuid: portfolioUuid, selectedAccountUuid: accountUuid);
    }
  }

  void clearPendingConflict() => state = state.copyWith(clearPendingConflict: true);
  void clearSafConflict() => state = state.copyWith(clearSafConflict: true);

  // ---------------------------------------------------------------------------
  // ATOMIC CLIENT MUTATION & PERSISTENCE PIPELINE
  // ---------------------------------------------------------------------------

  /// Executes an in-memory [mutator] on the active [PortfolioClient], persists
  /// atomically with automatic rollback on failure, and optionally refreshes
  /// background alerts. Both the in-memory mutation and persistence run strictly
  /// inside the same serialized turn so concurrent mutations cannot interleave
  /// or roll back each other's edits. Returning `null` from [mutator] signals a no-op.
  Future<void> mutateClient(
    VoidCallback? Function(PortfolioClient client) mutator, {
    bool persist = true,
    bool syncBackgroundAlerts = false,
    bool requestNotificationPermission = false,
  }) async {
    final initialClient = state.client;
    if (initialClient == null) return;
    final epoch = _portfolioEpoch;
    final initialEntryId = state.activeEntry?.id;

    await runActorCommandIfCurrent(
      (ctx) async {
        final client = ctx.client;
        if (client == null || !identical(client, initialClient)) return;

        final rollback = mutator(client);
        if (rollback == null) return;

        if (persist) {
          final entry = ctx.activeEntry;
          if (entry != null) {
            await _persistMutationUnlocked(
              client: client,
              entry: entry,
              epoch: ctx.epoch,
              onErrorRollback: rollback,
            );
          }
        }
        if (syncBackgroundAlerts) {
          unawaited(
            homeWidget.syncBackgroundAlerts(
              client,
              portfolioEntryId: ctx.activeEntry?.id,
              requestPermission: requestNotificationPermission,
            ),
          );
        }
      },
      expectedEpoch: epoch,
      expectedEntryId: initialEntryId,
      trackAsLocalMutation: true,
    );
  }

  Future<void> persistMutation({
    bool forceOverwriteSaf = false,
    bool? includeCachedQuotes,
    VoidCallback? onErrorRollback,
  }) async {
    final initialClient = state.client;
    final initialEntry = state.activeEntry;
    if (initialClient == null || initialEntry == null) return;
    final epoch = _portfolioEpoch;
    final entryId = initialEntry.id;

    await runActorCommandIfCurrent(
      (ctx) async {
        final client = ctx.client;
        final entry = ctx.activeEntry;
        if (client == null || entry == null || !identical(client, initialClient)) return;
        await _persistMutationUnlocked(
          client: client,
          entry: entry,
          epoch: ctx.epoch,
          forceOverwriteSaf: forceOverwriteSaf,
          includeCachedQuotes: includeCachedQuotes,
          onErrorRollback: onErrorRollback,
        );
      },
      expectedEpoch: epoch,
      expectedEntryId: entryId,
      trackAsLocalMutation: true,
    );
  }

  Future<void> _persistMutationUnlocked({
    required PortfolioClient client,
    required PortfolioFileEntry entry,
    required int epoch,
    bool forceOverwriteSaf = false,
    bool? includeCachedQuotes,
    VoidCallback? onErrorRollback,
  }) async {
    final entryId = entry.id;
    final capturedPwd = _activePassword;
    try {
      final writeCachedQuotes = includeCachedQuotes ?? await shouldPersistQuotesToFile();
      final updatedEntry = await storage.saveClient(
        entry,
        client,
        password: capturedPwd,
        forceOverwriteSaf: forceOverwriteSaf,
        includeCachedQuotes: writeCachedQuotes,
      );
      final entries = await storage.listEntries();
      if (!isSameSession(epoch, entryId)) {
        state = state.copyWith(entries: entries);
        return;
      }
      state = state.copyWith(
        activeEntry: updatedEntry,
        entries: entries,
        clearSafConflict: true,
        clearError: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(client, updatedEntry));
    } on SafConflictException catch (e) {
      AppLogger.warn('SAF', 'External modification conflict detected', e);
      final entries = await storage.listEntries();
      if (!isSameSession(epoch, entryId)) {
        state = state.copyWith(entries: entries);
        return;
      }
      state = state.copyWith(
        activeEntry: e.entry,
        entries: entries,
        pendingSafConflict: e.message,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(client, e.entry));
    } catch (e) {
      onErrorRollback?.call();
      AppLogger.error('Storage', 'Save mutation failed', e);
      if (isSameSession(epoch, entryId)) {
        state = state.copyWith(
          errorMessage: currentAppL10n.ctrlSaveFailedError('$e'),
          revision: state.revision + 1,
        );
      }
      rethrow;
    }
  }
}
