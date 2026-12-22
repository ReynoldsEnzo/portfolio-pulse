part of '../portfolio_providers.dart';

// =============================================================================
// ACTIVE PORTFOLIO STATE & CONTROLLER
// =============================================================================

class PortfolioState {
  final bool isLoading;
  final bool isUpdatingQuotes;
  final bool isSyncing;
  final PortfolioClient? client;
  final PortfolioFileEntry? activeEntry;
  final List<PortfolioFileEntry> entries;
  final ReportingPeriod period;
  final DateTime? customStartDate;
  final String? selectedPortfolioUuid;
  final String? selectedAccountUuid;
  final SyncResult? pendingDriveConflict;
  final String? pendingSafConflict;
  final int revision; // incremented on every mutation to trigger derived recomputes
  final String? errorMessage;

  const PortfolioState({
    this.isLoading = true,
    this.isUpdatingQuotes = false,
    this.isSyncing = false,
    this.client,
    this.activeEntry,
    this.entries = const [],
    this.period = ReportingPeriod.p1Y,
    this.customStartDate,
    this.selectedPortfolioUuid,
    this.selectedAccountUuid,
    this.pendingDriveConflict,
    this.pendingSafConflict,
    this.revision = 0,
    this.errorMessage,
  });

  bool get hasScopeFilter =>
      selectedPortfolioUuid != null || selectedAccountUuid != null;

  PortfolioState copyWith({
    bool? isLoading,
    bool? isUpdatingQuotes,
    bool? isSyncing,
    PortfolioClient? client,
    PortfolioFileEntry? activeEntry,
    List<PortfolioFileEntry>? entries,
    ReportingPeriod? period,
    DateTime? customStartDate,
    String? selectedPortfolioUuid,
    String? selectedAccountUuid,
    bool clearScopeFilter = false,
    SyncResult? pendingDriveConflict,
    bool clearPendingConflict = false,
    String? pendingSafConflict,
    bool clearSafConflict = false,
    int? revision,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PortfolioState(
      isLoading: isLoading ?? this.isLoading,
      isUpdatingQuotes: isUpdatingQuotes ?? this.isUpdatingQuotes,
      isSyncing: isSyncing ?? this.isSyncing,
      client: client ?? this.client,
      activeEntry: activeEntry ?? this.activeEntry,
      entries: entries ?? this.entries,
      period: period ?? this.period,
      customStartDate: customStartDate ?? this.customStartDate,
      selectedPortfolioUuid:
          clearScopeFilter ? null : (selectedPortfolioUuid ?? this.selectedPortfolioUuid),
      selectedAccountUuid:
          clearScopeFilter ? null : (selectedAccountUuid ?? this.selectedAccountUuid),
      pendingDriveConflict: clearPendingConflict
          ? null
          : (pendingDriveConflict ?? this.pendingDriveConflict),
      pendingSafConflict: clearSafConflict
          ? null
          : (pendingSafConflict ?? this.pendingSafConflict),
      revision: revision ?? this.revision,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class PortfolioController extends StateNotifier<PortfolioState> {
  final PortfolioStorageRepository _storage;
  final LiveQuoteService _quotes;
  final GoogleDriveSyncService _drive;
  final SecureVaultService _vault;
  String? _activePassword;

  PortfolioController(
    this._storage,
    this._quotes,
    this._drive, {
    SecureVaultService? vault,
    bool autoInit = true,
  })  : _vault = vault ?? SecureVaultService(),
        super(const PortfolioState()) {
    if (autoInit) {
      initialize();
    }
  }

  static const _customDateKey = 'pp_custom_start_date_v1';
  static const _periodKey = 'pp_selected_period_v1';

  Future<(ReportingPeriod, DateTime?)> _loadSavedPeriodPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final dateStr = prefs.getString(_customDateKey);
      final parsedDate = dateStr != null ? DateTime.tryParse(dateStr) : null;
      final periodStr = prefs.getString(_periodKey);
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
      final prefs = await SharedPreferences.getInstance();
      if (period != null) {
        await prefs.setString(_periodKey, period.name);
      }
      if (customStartDate != null) {
        await prefs.setString(_customDateKey, AppFormatters.isoDate(customStartDate));
      }
    } catch (_) {}
  }

  Future<void> initialize() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final (savedPeriod, savedCustomDate) = await _loadSavedPeriodPrefs();
      var entries = await _storage.listEntries();
      if (entries.isEmpty) {
        final (demoEntry, demoClient) = await _storage.createDemoPortfolio();
        entries = [demoEntry];
        state = state.copyWith(
          isLoading: false,
          client: demoClient,
          activeEntry: demoEntry,
          entries: entries,
          period: savedPeriod,
          customStartDate: savedCustomDate,
          revision: state.revision + 1,
        );
        return;
      }

      final activeId = await _storage.getActivePortfolioId();
      final selected = entries.firstWhere(
        (e) => e.id == activeId,
        orElse: () => entries.first,
      );
      final savedPwd = selected.format.isEncrypted
          ? await _vault.readPortfolioPassword(selected.id)
          : null;
      _activePassword = savedPwd;
      final decoded = await _storage.loadFromEntry(selected, password: savedPwd);
      final refreshedEntries = await _storage.listEntries();
      final refreshedSelected = refreshedEntries.firstWhere(
        (e) => e.id == selected.id,
        orElse: () => selected,
      );
      state = state.copyWith(
        isLoading: false,
        client: decoded.client,
        activeEntry: refreshedSelected,
        entries: refreshedEntries,
        period: savedPeriod,
        customStartDate: savedCustomDate,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, refreshedSelected));
      unawaited(BackgroundAlertsScheduler.syncForClient(decoded.client));
      unawaited(_maybeAutoSyncDriveOnLaunch(refreshedSelected));
    } catch (e) {
      AppLogger.error('PortfolioController', 'initialize failed', e);
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> _maybeAutoSyncDriveOnLaunch(PortfolioFileEntry entry) async {
    if (entry.driveFileId == null || !_drive.isPlatformSupported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final autoSync = prefs.getBool('app_auto_sync_drive') ?? true;
      if (!autoSync) return;
      final res = await syncWithGoogleDrive();
      if (res.status == SyncStatus.conflict) {
        state = state.copyWith(pendingDriveConflict: res);
      }
    } catch (e) {
      AppLogger.warn('DriveSync', 'Auto-sync on launch failed', e);
    }
  }

  Future<void> refreshHomeWidgetNow({bool? overrideDiscreet}) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client != null && entry != null) {
      await _syncHomeWidget(client, entry, overrideDiscreet: overrideDiscreet);
    }
  }

  Future<void> _syncHomeWidget(
    PortfolioClient client,
    PortfolioFileEntry entry, {
    bool? overrideDiscreet,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final widgetDiscreet = overrideDiscreet ?? (prefs.getBool('app_widget_discreet') ?? false);
      final period = state.period;
      final customStart = state.customStartDate;
      final now = DateTime.now();

      // Offload widget analytics computation to a top-level background isolate (zero `this` capture!)
      final widgetData = await _computeWidgetDataInIsolate(
        client,
        period,
        customStart,
        now,
      );

      final dailyStr = '24h ${AppFormatters.percent(widgetData.dailyRatio)}';
      await NativeBridge.updateHomeWidget(
        name: entry.name,
        wealth: widgetDiscreet
            ? AppFormatters.percent(widgetData.ttwror)
            : AppFormatters.currency(widgetData.totalWealthBase, currencyCode: widgetData.baseCurrency),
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
    } catch (e) {
      AppLogger.warn('HomeWidget', 'Widget refresh failed', e);
    }
  }

  void setPeriod(ReportingPeriod period) {
    state = state.copyWith(period: period);
    unawaited(_savePeriodPrefs(period: period));
  }

  void setCustomStartDate(DateTime startDate) {
    final normalized = DateTime(startDate.year, startDate.month, startDate.day);
    state = state.copyWith(
      period: ReportingPeriod.custom,
      customStartDate: normalized,
    );
    unawaited(_savePeriodPrefs(period: ReportingPeriod.custom, customStartDate: normalized));
  }

  void setScopeFilter({String? portfolioUuid, String? accountUuid}) {
    if (portfolioUuid == null && accountUuid == null) {
      state = state.copyWith(clearScopeFilter: true);
    } else {
      state = state.copyWith(
        clearScopeFilter: true,
      ).copyWith(
        selectedPortfolioUuid: portfolioUuid,
        selectedAccountUuid: accountUuid,
      );
    }
  }

  void clearPendingConflict() {
    state = state.copyWith(clearPendingConflict: true);
  }

  Future<List<File>> listSnapshotsForActive() async {
    final entry = state.activeEntry;
    if (entry == null) return const [];
    return _storage.listBackupsFor(entry.id);
  }

  Future<void> createManualSnapshot() async {
    final entry = state.activeEntry;
    if (entry == null) return;
    await _storage.createManualBackup(entry);
  }

  Future<void> restoreSnapshot(File backupFile) async {
    final entry = state.activeEntry;
    if (entry == null) return;
    final (updated, decoded) = await _storage.restoreBackup(
      entry,
      backupFile,
      password: _activePassword,
    );
    final entries = await _storage.listEntries();
    state = state.copyWith(
      client: decoded.client,
      activeEntry: updated,
      entries: entries,
      clearScopeFilter: true,
      revision: state.revision + 1,
    );
    unawaited(_syncHomeWidget(decoded.client, updated));
  }

  Future<void> _persistMutation({
    bool markUnsynced = true,
    bool forceOverwriteSaf = false,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;
    try {
      final updatedEntry = await _storage.saveClient(
        entry,
        client,
        password: _activePassword,
        markUnsynced: markUnsynced,
        forceOverwriteSaf: forceOverwriteSaf,
      );
      final entries = await _storage.listEntries();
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
      final entries = await _storage.listEntries();
      state = state.copyWith(
        activeEntry: e.entry,
        entries: entries,
        pendingSafConflict: e.message,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(client, e.entry));
    } catch (e) {
      AppLogger.error('Storage', 'Save mutation failed', e);
      state = state.copyWith(
        errorMessage: currentAppL10n.ctrlSaveFailedError('$e'),
        revision: state.revision + 1,
      );
      rethrow;
    }
  }

  void clearSafConflict() {
    state = state.copyWith(clearSafConflict: true);
  }

  /// Resolves a SAF conflict by reloading the external file (PC/Syncthing/Nextcloud) in-place.
  Future<void> resolveSafConflictKeepExternal({String? password}) async {
    final entry = state.activeEntry;
    if (entry == null || entry.safUri == null) return;
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final pwd = password ?? _activePassword;
      final decoded = await _storage.loadFromEntry(
        entry,
        password: pwd,
        createBackupBeforeSafOverwrite: true,
        resetUnsyncedOnSafReload: true,
      );
      final entries = await _storage.listEntries();
      final updated = entries.firstWhere((e) => e.id == entry.id, orElse: () => entry);
      if (pwd != null && updated.format.isEncrypted) {
        _activePassword = pwd;
        await _vault.savePortfolioPassword(updated.id, pwd);
      }
      state = state.copyWith(
        isSyncing: false,
        client: decoded.client,
        activeEntry: updated,
        entries: entries,
        clearSafConflict: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, updated));
    } catch (e) {
      AppLogger.error('SAF', 'Reload external SAF document failed', e);
      state = state.copyWith(isSyncing: false, errorMessage: currentAppL10n.ctrlSafError('$e'));
      rethrow;
    }
  }

  /// Resolves a SAF conflict by forcing the mobile version onto the linked SAF document.
  Future<void> resolveSafConflictForceLocal() async {
    await _persistMutation(markUnsynced: false, forceOverwriteSaf: true);
  }

  /// Updates the active portfolio's WebDAV href & ETag metadata atomically in the registry.
  Future<void> updateActiveEntryWebDav({
    required String href,
    required String? etag,
  }) async {
    final entry = state.activeEntry;
    if (entry == null) return;
    final updated = await _storage.updateEntryMetadata(
      entry.id,
      (curr) => curr.copyWith(
        webdavHref: href,
        webdavEtag: etag,
        clearWebdavEtag: etag == null,
        hasUnsyncedChanges: false,
      ),
    );
    if (updated != null) {
      final entries = await _storage.listEntries();
      state = state.copyWith(activeEntry: updated, entries: entries);
    }
  }

  /// Replaces the active portfolio file bytes in-place (e.g., on WebDAV 412 conflict reload).
  Future<void> replaceActivePortfolioBytes({
    required Uint8List bytes,
    String? password,
    String? webdavHref,
    String? webdavEtag,
    String? driveFileId,
    String? driveMd5,
    DateTime? driveModifiedTime,
  }) async {
    final entry = state.activeEntry;
    if (entry == null) return;
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final pwd = password ?? _activePassword;
      final decoded = await decodePortfolioInIsolate(bytes, password: pwd);
      await _storage.hydrateFxRatesCache(decoded.client);
      final updated = await _storage.replaceFileBytesAtomic(
        entry,
        bytes,
        format: decoded.format,
        driveFileId: driveFileId ?? entry.driveFileId,
        webdavHref: webdavHref ?? entry.webdavHref,
        webdavEtag: webdavEtag ?? entry.webdavEtag,
        lastSyncedMd5: driveMd5,
        lastSyncedRemoteModified: driveModifiedTime,
        hasUnsyncedChanges: false,
      );
      if (pwd != null && updated.format.isEncrypted) {
        _activePassword = pwd;
        await _vault.savePortfolioPassword(updated.id, pwd);
      }
      final entries = await _storage.listEntries();
      state = state.copyWith(
        isSyncing: false,
        client: decoded.client,
        activeEntry: updated,
        entries: entries,
        clearPendingConflict: true,
        clearSafConflict: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, updated));
    } catch (e) {
      AppLogger.error('Storage', 'In-place portfolio replace failed', e);
      state = state.copyWith(isSyncing: false, errorMessage: currentAppL10n.ctrlReplaceError('$e'));
      rethrow;
    }
  }

  /// Changes the storage format of the active portfolio (e.g. ZIP -> AES-256 Encrypted XML
  /// or Binary Protobuf) and saves the password in the hardware-backed Keystore/Keychain.
  Future<void> convertActivePortfolioFormat({
    required PortfolioFileFormat targetFormat,
    String? password,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;

    final updatedEntry = entry.copyWith(format: targetFormat);
    if (targetFormat.isEncrypted) {
      if (password == null || password.isEmpty) {
        throw ArgumentError('Password required for AES-256 encryption');
      }
      _activePassword = password;
      await _vault.savePortfolioPassword(entry.id, password);
    } else {
      _activePassword = null;
      await _vault.deletePortfolioPassword(entry.id);
    }

    final saved = await _storage.saveClient(
      updatedEntry,
      client,
      password: _activePassword,
      markUnsynced: true,
    );
    final entries = await _storage.listEntries();
    state = state.copyWith(
      activeEntry: saved,
      entries: entries,
      revision: state.revision + 1,
    );
  }

  PortfolioState get _s => state;
  set _s(PortfolioState v) => state = v;
}

Future<
    ({
      double totalWealthBase,
      String baseCurrency,
      double dailyRatio,
      double ttwror,
      List<double> spark,
    })> _computeWidgetDataInIsolate(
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
        spark.add(raw[(i * step).round()].cumulativeTtwror * 100.0);
      }
    }
    return (
      totalWealthBase: stmt.totalWealthBase,
      baseCurrency: stmt.baseCurrency,
      dailyRatio: stmt.totalDailyChangeRatio,
      ttwror: perf.ttwror,
      spark: spark,
    );
  });
}
