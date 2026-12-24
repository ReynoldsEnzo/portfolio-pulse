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
  final bool requiresPassword;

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
    this.requiresPassword = false,
  });

  bool get hasScopeFilter =>
      selectedPortfolioUuid != null || selectedAccountUuid != null;

  PortfolioState copyWith({
    bool? isLoading,
    bool? isUpdatingQuotes,
    bool? isSyncing,
    PortfolioClient? client,
    bool clearClient = false,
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
    bool? requiresPassword,
    bool clearError = false,
  }) {
    return PortfolioState(
      isLoading: isLoading ?? this.isLoading,
      isUpdatingQuotes: isUpdatingQuotes ?? this.isUpdatingQuotes,
      isSyncing: isSyncing ?? this.isSyncing,
      client: clearClient ? null : (client ?? this.client),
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
      requiresPassword: clearError
          ? (requiresPassword ?? false)
          : (requiresPassword ?? this.requiresPassword),
    );
  }
}

class PortfolioController extends StateNotifier<PortfolioState> {
  final PortfolioStorageRepository _storage;
  final LiveQuoteService _quotes;
  final GoogleDriveSyncService _drive;
  final SecureVaultService _vault;
  String? _activePassword;
  int _portfolioEpoch = 0;
  int _mutationSeq = 0;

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
  static const _persistQuotesToFileKey = 'app_persist_quotes_to_file';

  Future<bool> _shouldPersistQuotesToFile() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_persistQuotesToFileKey) ?? false;
    } catch (_) {
      return false;
    }
  }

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

  Future<void> initialize({String? password}) async {
    final epoch = ++_portfolioEpoch;
    state = state.copyWith(isLoading: true, clearError: true);
    List<PortfolioFileEntry> entries = const [];
    PortfolioFileEntry? selected;
    ReportingPeriod savedPeriod = state.period;
    DateTime? savedCustomDate = state.customStartDate;
    try {
      final prefs = await _loadSavedPeriodPrefs();
      if (epoch != _portfolioEpoch) return;
      savedPeriod = prefs.$1;
      savedCustomDate = prefs.$2;
      entries = await _storage.listEntries();
      if (epoch != _portfolioEpoch) return;
      if (entries.isEmpty) {
        final (demoEntry, demoClient) = await _storage.createDemoPortfolio();
        if (epoch != _portfolioEpoch) return;
        entries = [demoEntry];
        state = state.copyWith(
          isLoading: false,
          client: demoClient,
          activeEntry: demoEntry,
          entries: entries,
          period: savedPeriod,
          customStartDate: savedCustomDate,
          clearError: true,
          revision: state.revision + 1,
        );
        return;
      }

      final activeId = await _storage.getActivePortfolioId();
      if (epoch != _portfolioEpoch) return;
      selected = entries.firstWhere(
        (e) => e.id == activeId,
        orElse: () => entries.first,
      );
      final savedPwd = password ??
          (selected.format.isEncrypted
              ? await _vault.readPortfolioPassword(selected.id)
              : null);
      if (epoch != _portfolioEpoch) return;
      DecodedPortfolio decoded;
      String? safConflictMessage;
      try {
        decoded = await _storage.loadFromEntry(selected, password: savedPwd);
      } on SafConflictException catch (e) {
        AppLogger.warn('SAF', 'Unsynced local edits diverge from external SAF file on launch', e);
        safConflictMessage = e.message;
        decoded = await _storage.loadFromEntry(
          selected,
          password: savedPwd,
          skipSafRead: true,
        );
      }
      if (epoch != _portfolioEpoch) return;
      if (password != null && decoded.format.isEncrypted) {
        await _vault.savePortfolioPassword(selected.id, password);
        if (epoch != _portfolioEpoch) return;
      }
      final refreshedEntries = await _storage.listEntries();
      if (epoch != _portfolioEpoch) return;
      final refreshedSelected = refreshedEntries.firstWhere(
        (e) => e.id == selected!.id,
        orElse: () => selected!,
      );
      _activePassword = decoded.format.isEncrypted ? savedPwd : null;
      state = state.copyWith(
        isLoading: false,
        client: decoded.client,
        activeEntry: refreshedSelected,
        entries: refreshedEntries,
        period: savedPeriod,
        customStartDate: savedCustomDate,
        pendingSafConflict: safConflictMessage,
        clearSafConflict: safConflictMessage == null,
        clearError: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, refreshedSelected));
      unawaited(BackgroundAlertsScheduler.syncForClient(decoded.client));
      unawaited(_maybeAutoSyncDriveOnLaunch(refreshedSelected, epoch));
    } catch (e) {
      AppLogger.error('PortfolioController', 'initialize failed', e);
      if (epoch != _portfolioEpoch) return;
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
    }
  }

  /// Retries opening the currently selected portfolio with a user-provided [password]
  /// and saves it to the hardware-backed Keystore/Keychain on success.
  Future<void> unlockActivePortfolio(String password) async {
    final entry = state.activeEntry;
    if (entry != null) {
      await switchPortfolio(entry, password: password);
    } else {
      await initialize(password: password);
    }
  }

  Future<void> _maybeAutoSyncDriveOnLaunch(PortfolioFileEntry entry, int epoch) async {
    if (entry.driveFileId == null || !_drive.isPlatformSupported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _portfolioEpoch || state.activeEntry?.id != entry.id) return;
      final autoSync = prefs.getBool('app_auto_sync_drive') ?? true;
      if (!autoSync) return;
      final res = await syncWithGoogleDrive();
      if (epoch != _portfolioEpoch || state.activeEntry?.id != entry.id) return;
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

  Future<void> restoreSnapshot(File backupFile, {String? password}) async {
    final entry = state.activeEntry;
    if (entry == null) return;
    final epoch = ++_portfolioEpoch;
    final capturedPwd = _activePassword;
    final pwd = password ??
        capturedPwd ??
        (entry.format.isEncrypted ? await _vault.readPortfolioPassword(entry.id) : null);
    if (epoch != _portfolioEpoch) return;
    final (updated, decoded) = await _storage.restoreBackup(
      entry,
      backupFile,
      password: pwd,
    );
    if (epoch != _portfolioEpoch) return;
    if (pwd != null && decoded.format.isEncrypted) {
      _activePassword = pwd;
      await _vault.savePortfolioPassword(updated.id, pwd);
      if (epoch != _portfolioEpoch) return;
    } else if (!decoded.format.isEncrypted) {
      _activePassword = null;
    }
    final entries = await _storage.listEntries();
    if (epoch != _portfolioEpoch) return;
    state = state.copyWith(
      isLoading: false,
      client: decoded.client,
      activeEntry: updated,
      entries: entries,
      clearScopeFilter: true,
      clearPendingConflict: true,
      clearSafConflict: true,
      clearError: true,
      revision: state.revision + 1,
    );
    unawaited(_syncHomeWidget(decoded.client, updated));
    unawaited(BackgroundAlertsScheduler.syncForClient(decoded.client));
  }

  Future<void> _persistMutation({
    bool markUnsynced = true,
    bool forceOverwriteSaf = false,
    bool? includeCachedQuotes,
    VoidCallback? onErrorRollback,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;
    final epoch = _portfolioEpoch;
    final entryId = entry.id;
    final capturedPwd = _activePassword;
    _mutationSeq++;
    try {
      final writeCachedQuotes = includeCachedQuotes ?? await _shouldPersistQuotesToFile();
      final updatedEntry = await _storage.saveClient(
        entry,
        client,
        password: capturedPwd,
        markUnsynced: markUnsynced,
        forceOverwriteSaf: forceOverwriteSaf,
        includeCachedQuotes: writeCachedQuotes,
      );
      final entries = await _storage.listEntries();
      if (epoch != _portfolioEpoch || state.activeEntry?.id != entryId) {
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
      final entries = await _storage.listEntries();
      if (epoch != _portfolioEpoch || state.activeEntry?.id != entryId) {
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
      if (epoch == _portfolioEpoch && state.activeEntry?.id == entryId) {
        state = state.copyWith(
          errorMessage: currentAppL10n.ctrlSaveFailedError('$e'),
          revision: state.revision + 1,
        );
      }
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
    final epoch = ++_portfolioEpoch;
    final pwd = password ?? _activePassword;
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final decoded = await _storage.loadFromEntry(
        entry,
        password: pwd,
        createBackupBeforeSafOverwrite: true,
        resetUnsyncedOnSafReload: true,
      );
      if (epoch != _portfolioEpoch) return;
      final entries = await _storage.listEntries();
      if (epoch != _portfolioEpoch) return;
      final updated = entries.firstWhere((e) => e.id == entry.id, orElse: () => entry);
      if (pwd != null && decoded.format.isEncrypted) {
        _activePassword = pwd;
        await _vault.savePortfolioPassword(updated.id, pwd);
        if (epoch != _portfolioEpoch) return;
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
      if (epoch == _portfolioEpoch) {
        state = state.copyWith(isSyncing: false, errorMessage: currentAppL10n.ctrlSafError('$e'));
      }
      rethrow;
    }
  }

  /// Resolves a SAF conflict by forcing the mobile version onto the linked SAF document.
  Future<void> resolveSafConflictForceLocal() async {
    await _persistMutation(markUnsynced: false, forceOverwriteSaf: true);
  }

  /// Captures the active portfolio identity, epoch, and persisted mutation sequence
  /// before an external async upload (e.g. WebDAV) starts, so post-upload metadata
  /// updates can detect mid-upload local edits or portfolio switches.
  ({String entryId, int epoch, int mutationSeq})? captureSyncSnapshot() {
    final entry = state.activeEntry;
    if (entry == null) return null;
    return (entryId: entry.id, epoch: _portfolioEpoch, mutationSeq: _mutationSeq);
  }

  /// Updates a portfolio's WebDAV href & ETag metadata atomically in the registry.
  /// Pass [entryId], [startEpoch], and [startMutationSeq] from [captureSyncSnapshot]
  /// taken BEFORE the WebDAV upload begins so mid-upload edits preserve
  /// `hasUnsyncedChanges = true` and portfolio switches never stamp the wrong entry.
  Future<void> updateActiveEntryWebDav({
    required String href,
    required String? etag,
    String? entryId,
    int? startEpoch,
    int? startMutationSeq,
  }) async {
    final targetEntryId = entryId ?? state.activeEntry?.id;
    if (targetEntryId == null) return;
    final epoch = startEpoch ?? _portfolioEpoch;
    final baselineMutationSeq = startMutationSeq ?? _mutationSeq;

    bool isSameContext() =>
        epoch == _portfolioEpoch && state.activeEntry?.id == targetEntryId;
    bool wasMutatedLocally() => _mutationSeq != baselineMutationSeq;

    var updated = await _storage.updateEntryMetadata(
      targetEntryId,
      (curr) {
        final sameContext = isSameContext();
        final mutated = sameContext && wasMutatedLocally();
        return curr.copyWith(
          webdavHref: href,
          webdavEtag: etag,
          clearWebdavEtag: etag == null,
          hasUnsyncedChanges: sameContext ? mutated : curr.hasUnsyncedChanges,
        );
      },
    );
    if (updated != null) {
      // Re-check in case a persisted local mutation occurred while updateEntryMetadata awaited.
      if (isSameContext() && !updated.hasUnsyncedChanges && wasMutatedLocally()) {
        updated = await _storage.updateEntryMetadata(
              targetEntryId,
              (curr) => curr.copyWith(hasUnsyncedChanges: true),
            ) ??
            updated.copyWith(hasUnsyncedChanges: true);
      }
      final entries = await _storage.listEntries();
      if (!isSameContext()) {
        state = state.copyWith(entries: entries);
        return;
      }
      final finalEntry =
          wasMutatedLocally() ? updated.copyWith(hasUnsyncedChanges: true) : updated;
      state = state.copyWith(activeEntry: finalEntry, entries: entries);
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
    final epoch = ++_portfolioEpoch;
    final pwd = password ?? _activePassword;
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final decoded = await decodePortfolioInIsolate(bytes, password: pwd);
      if (epoch != _portfolioEpoch) return;
      await _storage.hydrateFxRatesCache(decoded.client);
      await _storage.hydrateQuotesCache(decoded.client);
      if (epoch != _portfolioEpoch) return;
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
      if (epoch != _portfolioEpoch) return;
      if (pwd != null && decoded.format.isEncrypted) {
        _activePassword = pwd;
        await _vault.savePortfolioPassword(updated.id, pwd);
        if (epoch != _portfolioEpoch) return;
      }
      final entries = await _storage.listEntries();
      if (epoch != _portfolioEpoch) return;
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
      if (epoch == _portfolioEpoch) {
        state = state.copyWith(isSyncing: false, errorMessage: currentAppL10n.ctrlReplaceError('$e'));
      }
      rethrow;
    }
  }

  /// Changes the storage format of the active portfolio (e.g. ZIP -> AES-256 Encrypted XML
  /// or Binary Protobuf) atomically, updating the hardware-backed Keystore/Keychain ONLY
  /// after the converted file has been durably written to disk (and SAF if linked).
  ///
  /// Throws [LossyFormatConversionException] if converting between XML and Protobuf
  /// would discard format-specific preserved desktop metadata unless
  /// [allowLossyCrossFormatConversion] is explicitly set to `true`.
  Future<void> convertActivePortfolioFormat({
    required PortfolioFileFormat targetFormat,
    String? password,
    bool allowLossyCrossFormatConversion = false,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;
    final epoch = _portfolioEpoch;
    final entryId = entry.id;

    if (targetFormat.isEncrypted && (password == null || password.isEmpty)) {
      throw ArgumentError('Password required for AES-256 encryption');
    }

    final lostFields = client.getCrossFormatLossyFields(
      fromFormat: entry.format,
      targetFormat: targetFormat,
    );
    if (lostFields.isNotEmpty && !allowLossyCrossFormatConversion) {
      throw LossyFormatConversionException(
        fromFormat: entry.format,
        targetFormat: targetFormat,
        lostFields: lostFields,
      );
    }

    final targetPassword = targetFormat.isEncrypted ? password : null;
    final writeCachedQuotes = await _shouldPersistQuotesToFile();
    if (epoch != _portfolioEpoch || state.activeEntry?.id != entryId) return;
    _mutationSeq++;
    final PortfolioFileEntry saved;
    try {
      saved = await _storage.convertEntryFormat(
        entry,
        client,
        targetFormat: targetFormat,
        password: targetPassword,
        includeCachedQuotes: writeCachedQuotes,
      );
    } on SafConflictException catch (e) {
      AppLogger.warn('SAF', 'External modification conflict detected during format conversion', e);
      if (epoch == _portfolioEpoch && state.activeEntry?.id == entryId) {
        state = state.copyWith(
          pendingSafConflict: e.message,
          revision: state.revision + 1,
        );
      }
      rethrow;
    }

    // Only update hardware Keystore/Keychain AFTER persistence succeeded.
    try {
      if (targetFormat.isEncrypted) {
        await _vault.savePortfolioPassword(saved.id, targetPassword!);
      } else {
        await _vault.deletePortfolioPassword(saved.id);
      }
    } catch (e) {
      AppLogger.error('SecureVault', 'Failed to sync Keystore after format conversion', e);
    }

    final entries = await _storage.listEntries();
    if (epoch != _portfolioEpoch || state.activeEntry?.id != entryId) {
      state = state.copyWith(entries: entries);
      return;
    }
    _activePassword = targetPassword;
    state = state.copyWith(
      activeEntry: saved,
      entries: entries,
      clearSafConflict: true,
      clearError: true,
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
