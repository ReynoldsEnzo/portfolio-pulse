part of '../portfolio_providers.dart';

extension PortfolioFilesAndSyncExtension on PortfolioController {
  // ---------------------------------------------------------------------------
  // PORTFOLIO FILE MANAGEMENT
  // ---------------------------------------------------------------------------

  Future<void> switchPortfolio(PortfolioFileEntry entry, {String? password}) async {
    _s = _s.copyWith(isLoading: true, clearError: true);
    try {
      final pwd = password ??
          (entry.format.isEncrypted ? await _vault.readPortfolioPassword(entry.id) : null);
      DecodedPortfolio decoded;
      String? safConflictMessage;
      try {
        decoded = await _storage.loadFromEntry(entry, password: pwd);
      } on SafConflictException catch (e) {
        AppLogger.warn('SAF', 'Unsynced local edits diverge from external SAF file on switch', e);
        safConflictMessage = e.message;
        decoded = await _storage.loadFromEntry(
          entry,
          password: pwd,
          skipSafRead: true,
        );
      }
      final refreshedEntries = await _storage.listEntries();
      final refreshedEntry = refreshedEntries.firstWhere(
        (e) => e.id == entry.id,
        orElse: () => entry,
      );
      _activePassword = decoded.format.isEncrypted ? pwd : null;
      if (pwd != null && decoded.format.isEncrypted) {
        await _vault.savePortfolioPassword(refreshedEntry.id, pwd);
      }
      await _storage.setActivePortfolioId(refreshedEntry.id);
      _s = _s.copyWith(
        isLoading: false,
        client: decoded.client,
        activeEntry: refreshedEntry,
        entries: refreshedEntries,
        clearScopeFilter: true,
        clearPendingConflict: true,
        pendingSafConflict: safConflictMessage,
        clearSafConflict: safConflictMessage == null,
        clearError: true,
        revision: _s.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, refreshedEntry));
      unawaited(BackgroundAlertsScheduler.syncForClient(decoded.client));
    } catch (e) {
      AppLogger.error('PortfolioController', 'switchPortfolio failed', e);
      List<PortfolioFileEntry> refreshedEntries = _s.entries;
      try {
        final listed = await _storage.listEntries();
        if (listed.isNotEmpty) refreshedEntries = listed;
      } catch (_) {}
      _s = _s.copyWith(
        isLoading: false,
        clearClient: true,
        activeEntry: entry,
        entries: refreshedEntries,
        errorMessage: e.toString(),
        requiresPassword: e is IncorrectPortfolioPasswordException,
      );
    }
  }

  Future<void> importPortfolioBytes({
    required String name,
    required Uint8List bytes,
    String? password,
    String? driveFileId,
    String? safUri,
    String? webdavHref,
    String? webdavEtag,
    String? driveMd5,
    DateTime? driveModifiedTime,
  }) async {
    _s = _s.copyWith(isLoading: true, clearError: true);
    try {
      final (entry, client) = await _storage.importBytes(
        displayName: name,
        bytes: bytes,
        password: password,
        driveFileId: driveFileId,
        safUri: safUri,
        webdavHref: webdavHref,
        webdavEtag: webdavEtag,
        driveMd5: driveMd5,
        driveModifiedTime: driveModifiedTime,
      );
      _activePassword = password;
      if (password != null && entry.format.isEncrypted) {
        await _vault.savePortfolioPassword(entry.id, password);
      }
      final entries = await _storage.listEntries();
      _s = _s.copyWith(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: entries,
        clearScopeFilter: true,
        clearPendingConflict: true,
        clearSafConflict: true,
        clearError: true,
        revision: _s.revision + 1,
      );
      unawaited(_syncHomeWidget(client, entry));
      unawaited(BackgroundAlertsScheduler.syncForClient(client));
    } catch (e) {
      _s = _s.copyWith(isLoading: false, errorMessage: currentAppL10n.ctrlImportError('$e'));
      rethrow;
    }
  }

  Future<void> createBlankPortfolio(String name, String baseCurrency) async {
    final (entry, client) = await _storage.createBlankPortfolio(name, baseCurrency: baseCurrency);
    final entries = await _storage.listEntries();
    _activePassword = null;
    _s = _s.copyWith(
      isLoading: false,
      client: client,
      activeEntry: entry,
      entries: entries,
      clearScopeFilter: true,
      clearPendingConflict: true,
      clearSafConflict: true,
      clearError: true,
      revision: _s.revision + 1,
    );
  }

  Future<void> loadNewDemoPortfolio() async {
    final (entry, client) = await _storage.createDemoPortfolio();
    final entries = await _storage.listEntries();
    _activePassword = null;
    _s = _s.copyWith(
      isLoading: false,
      client: client,
      activeEntry: entry,
      entries: entries,
      clearScopeFilter: true,
      clearPendingConflict: true,
      clearSafConflict: true,
      clearError: true,
      revision: _s.revision + 1,
    );
  }

  Future<void> renamePortfolioFile(PortfolioFileEntry entry, String newName) async {
    final updated = await _storage.renameEntry(entry, newName);
    final entries = await _storage.listEntries();
    final isActive = _s.activeEntry?.id == entry.id;
    _s = _s.copyWith(
      activeEntry: isActive ? updated : _s.activeEntry,
      entries: entries,
    );
    if (isActive && _s.client != null) {
      unawaited(_syncHomeWidget(_s.client!, updated));
    }
  }

  Future<void> deletePortfolioFile(PortfolioFileEntry entry) async {
    await _storage.deleteEntry(entry);
    await _vault.deletePortfolioPassword(entry.id);
    final remaining = await _storage.listEntries();
    if (remaining.isEmpty) {
      await loadNewDemoPortfolio();
      return;
    }
    if (_s.activeEntry?.id == entry.id) {
      await switchPortfolio(remaining.first);
    } else {
      _s = _s.copyWith(entries: remaining);
    }
  }


  // ---------------------------------------------------------------------------
  // LIVE QUOTES & GOOGLE DRIVE SYNC
  // ---------------------------------------------------------------------------

  Future<QuoteUpdateSummary?> refreshLiveQuotes() async {
    final client = _s.client;
    if (client == null) return null;
    _s = _s.copyWith(isUpdatingQuotes: true);
    try {
      final summary = await _quotes.updateAllQuotes(client);
      if (summary.updatedFxPairs > 0) {
        await _storage.saveFxRatesCache(client);
      }
      if (summary.updatedSecurities > 0) {
        await _storage.saveQuotesCache(
          client,
          securityUuids: summary.updatedSecurityUuids,
        );
      }
      if (summary.updatedSecurities > 0 || summary.updatedFxPairs > 0) {
        final persistToFile = await _shouldPersistQuotesToFile();
        if (persistToFile && summary.updatedSecurities > 0) {
          await _persistMutation(includeCachedQuotes: true);
        } else {
          _s = _s.copyWith(revision: _s.revision + 1);
          final active = _s.activeEntry;
          if (active != null) {
            unawaited(_syncHomeWidget(client, active));
          }
        }
      }
      _s = _s.copyWith(isUpdatingQuotes: false);
      return summary;
    } catch (e) {
      _s = _s.copyWith(isUpdatingQuotes: false, errorMessage: e.toString());
      return null;
    }
  }

  Future<SyncResult> syncWithGoogleDrive({bool forceOverwriteRemote = false}) async {
    final entry = _s.activeEntry;
    if (entry == null) {
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlNoActivePortfolio);
    }
    _s = _s.copyWith(isSyncing: true);
    try {
      final localMd5 = await _storage.computeLocalMd5(entry);
      final res = await _drive.syncEntry(
        entry,
        localMd5: localMd5,
        forceOverwriteRemote: forceOverwriteRemote,
      );

      if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
        final dlBytes = res.downloadedBytes!;
        final pwd = _activePassword;
        final decoded = await decodePortfolioInIsolate(dlBytes, password: pwd);
        await _storage.hydrateFxRatesCache(decoded.client);
        await _storage.hydrateQuotesCache(decoded.client);
        // Atomically replace via serialized write queue + backup + update detected format
        final updated = await _storage.replaceFileBytesAtomic(
          entry,
          dlBytes,
          format: decoded.format,
          driveFileId: res.remoteInfo?.id ?? entry.driveFileId,
          lastSyncedMd5: res.remoteInfo?.md5Checksum,
          lastSyncedRemoteModified: res.remoteInfo?.modifiedTime,
          hasUnsyncedChanges: false,
        );
        final entries = await _storage.listEntries();
        _s = _s.copyWith(
          isSyncing: false,
          client: decoded.client,
          activeEntry: updated,
          entries: entries,
          clearPendingConflict: true,
          revision: _s.revision + 1,
        );
        unawaited(_syncHomeWidget(decoded.client, updated));
      } else if (res.status == SyncStatus.uploaded && res.remoteInfo != null) {
        final updated = await _storage.updateEntryMetadata(
              entry.id,
              (curr) => curr.copyWith(
                driveFileId: res.remoteInfo!.id,
                lastSyncedMd5: res.remoteInfo!.md5Checksum,
                lastSyncedRemoteModified: res.remoteInfo!.modifiedTime,
                hasUnsyncedChanges: false,
              ),
            ) ??
            entry;
        final entries = await _storage.listEntries();
        _s = _s.copyWith(
          isSyncing: false,
          activeEntry: updated,
          entries: entries,
          clearPendingConflict: true,
        );
      } else if (res.status == SyncStatus.upToDate) {
        _s = _s.copyWith(isSyncing: false, clearPendingConflict: true);
      } else {
        _s = _s.copyWith(isSyncing: false);
      }
      return res;
    } catch (e) {
      AppLogger.error('DriveSync', 'syncWithGoogleDrive failed', e);
      _s = _s.copyWith(isSyncing: false);
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlSyncError('$e'));
    }
  }

  /// Resolves a Google Drive conflict by replacing the active portfolio IN-PLACE
  /// (never creates a duplicate entry) with full AES-256 password support.
  Future<SyncResult> resolveDriveConflictKeepRemote(
    String remoteFileId, {
    String? password,
  }) async {
    final entry = _s.activeEntry;
    if (entry == null) {
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlNoActivePortfolio);
    }
    _s = _s.copyWith(isSyncing: true, clearError: true);
    try {
      final (summary, bytes) = await _drive.downloadFile(remoteFileId);
      await replaceActivePortfolioBytes(
        bytes: bytes,
        password: password,
        driveFileId: summary.id,
        driveMd5: summary.md5Checksum,
        driveModifiedTime: summary.modifiedTime,
      );
      return SyncResult(
        status: SyncStatus.downloaded,
        message: currentAppL10n.ctrlDrivePcVersionRestored,
        remoteInfo: summary,
      );
    } on IncorrectPortfolioPasswordException {
      _s = _s.copyWith(isSyncing: false);
      rethrow;
    } catch (e) {
      AppLogger.error('DriveSync', 'resolveDriveConflictKeepRemote failed', e);
      _s = _s.copyWith(isSyncing: false);
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlDriveError('$e'));
    }
  }
}
