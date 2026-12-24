part of '../portfolio_providers.dart';

extension PortfolioFilesAndSyncExtension on PortfolioController {
  // ---------------------------------------------------------------------------
  // PORTFOLIO FILE MANAGEMENT
  // ---------------------------------------------------------------------------

  Future<void> switchPortfolio(PortfolioFileEntry entry, {String? password}) async {
    final epoch = ++_portfolioEpoch;
    _s = _s.copyWith(isLoading: true, isSyncing: false, clearError: true);
    try {
      final pwd = password ??
          (entry.format.isEncrypted ? await _vault.readPortfolioPassword(entry.id) : null);
      if (epoch != _portfolioEpoch) return;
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
      if (epoch != _portfolioEpoch) return;
      final refreshedEntries = await _storage.listEntries();
      if (epoch != _portfolioEpoch) return;
      final refreshedEntry = refreshedEntries.firstWhere(
        (e) => e.id == entry.id,
        orElse: () => entry,
      );
      if (pwd != null && decoded.format.isEncrypted) {
        await _vault.savePortfolioPassword(refreshedEntry.id, pwd);
        if (epoch != _portfolioEpoch) return;
      }
      await _storage.setActivePortfolioId(refreshedEntry.id);
      if (epoch != _portfolioEpoch) return;
      _activePassword = decoded.format.isEncrypted ? pwd : null;
      _s = _s.copyWith(
        isLoading: false,
        isSyncing: false,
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
      if (epoch != _portfolioEpoch) return;
      List<PortfolioFileEntry> refreshedEntries = _s.entries;
      try {
        final listed = await _storage.listEntries();
        if (epoch != _portfolioEpoch) return;
        if (listed.isNotEmpty) refreshedEntries = listed;
      } catch (_) {}
      if (epoch != _portfolioEpoch) return;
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
    final epoch = ++_portfolioEpoch;
    _s = _s.copyWith(isLoading: true, isSyncing: false, clearError: true);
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
      if (password != null && entry.format.isEncrypted) {
        await _vault.savePortfolioPassword(entry.id, password);
      }
      final entries = await _storage.listEntries();
      if (epoch != _portfolioEpoch) {
        _s = _s.copyWith(entries: entries);
        return;
      }
      _activePassword = entry.format.isEncrypted ? password : null;
      _s = _s.copyWith(
        isLoading: false,
        isSyncing: false,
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
      if (epoch == _portfolioEpoch) {
        _s = _s.copyWith(isLoading: false, errorMessage: currentAppL10n.ctrlImportError('$e'));
      }
      rethrow;
    }
  }

  Future<void> createBlankPortfolio(String name, String baseCurrency) async {
    final epoch = ++_portfolioEpoch;
    final (entry, client) = await _storage.createBlankPortfolio(name, baseCurrency: baseCurrency);
    final entries = await _storage.listEntries();
    if (epoch != _portfolioEpoch) {
      _s = _s.copyWith(entries: entries);
      return;
    }
    _activePassword = null;
    _s = _s.copyWith(
      isLoading: false,
      isSyncing: false,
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
    final epoch = ++_portfolioEpoch;
    final (entry, client) = await _storage.createDemoPortfolio();
    final entries = await _storage.listEntries();
    if (epoch != _portfolioEpoch) {
      _s = _s.copyWith(entries: entries);
      return;
    }
    _activePassword = null;
    _s = _s.copyWith(
      isLoading: false,
      isSyncing: false,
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
    final wasActive = _s.activeEntry?.id == entry.id;
    final deleteEpoch = wasActive ? ++_portfolioEpoch : _portfolioEpoch;
    await _storage.deleteEntry(entry);
    await _vault.deletePortfolioPassword(entry.id);
    final remaining = await _storage.listEntries();
    if (remaining.isEmpty) {
      await loadNewDemoPortfolio();
      return;
    }
    final stillNeedsSwitch = (wasActive && _portfolioEpoch == deleteEpoch) ||
        (_s.activeEntry?.id == entry.id && !_s.isLoading);
    if (stillNeedsSwitch) {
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
    final entry = _s.activeEntry;
    if (client == null) return null;
    final epoch = _portfolioEpoch;
    final entryId = entry?.id;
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
      if (epoch != _portfolioEpoch || _s.activeEntry?.id != entryId) {
        return summary;
      }
      if (summary.updatedSecurities > 0 || summary.updatedFxPairs > 0) {
        final persistToFile = await _shouldPersistQuotesToFile();
        if (epoch != _portfolioEpoch || _s.activeEntry?.id != entryId) {
          return summary;
        }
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
      if (epoch == _portfolioEpoch && _s.activeEntry?.id == entryId) {
        _s = _s.copyWith(isUpdatingQuotes: false);
      }
      return summary;
    } catch (e) {
      if (epoch == _portfolioEpoch && _s.activeEntry?.id == entryId) {
        _s = _s.copyWith(isUpdatingQuotes: false, errorMessage: e.toString());
      }
      return null;
    }
  }

  Future<SyncResult> syncWithGoogleDrive({bool forceOverwriteRemote = false}) async {
    final entry = _s.activeEntry;
    if (entry == null) {
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlNoActivePortfolio);
    }
    final epoch = _portfolioEpoch;
    final entryId = entry.id;
    final startMutationSeq = _mutationSeq;
    final capturedPwd = _activePassword;
    _s = _s.copyWith(isSyncing: true);
    try {
      final localMd5 = await _storage.computeLocalMd5(entry);
      if (epoch != _portfolioEpoch || _s.activeEntry?.id != entryId) {
        return SyncResult(status: SyncStatus.upToDate, message: currentAppL10n.dataDriveUpToDate);
      }
      final res = await _drive.syncEntry(
        entry,
        localMd5: localMd5,
        forceOverwriteRemote: forceOverwriteRemote,
      );

      bool isSameContext() => epoch == _portfolioEpoch && _s.activeEntry?.id == entryId;
      // Track persisted mutations only (_mutationSeq); non-persisted live quote refreshes
      // bump revision for UI recomputes without modifying the on-disk portfolio file.
      bool wasMutatedLocally() => _mutationSeq != startMutationSeq;

      if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
        if (!isSameContext()) {
          return res;
        }
        if (wasMutatedLocally()) {
          // Local edit occurred while downloading remote file; do not overwrite local edits.
          _s = _s.copyWith(isSyncing: false);
          return SyncResult(
            status: SyncStatus.conflict,
            message: currentAppL10n.dataDriveConflictDetected,
            remoteInfo: res.remoteInfo,
          );
        }
        final dlBytes = res.downloadedBytes!;
        final decoded = await decodePortfolioInIsolate(dlBytes, password: capturedPwd);
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) {
          _s = _s.copyWith(isSyncing: false);
          return SyncResult(
            status: SyncStatus.conflict,
            message: currentAppL10n.dataDriveConflictDetected,
            remoteInfo: res.remoteInfo,
          );
        }
        await _storage.hydrateFxRatesCache(decoded.client);
        await _storage.hydrateQuotesCache(decoded.client);
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) {
          _s = _s.copyWith(isSyncing: false);
          return SyncResult(
            status: SyncStatus.conflict,
            message: currentAppL10n.dataDriveConflictDetected,
            remoteInfo: res.remoteInfo,
          );
        }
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
        if (!isSameContext()) {
          _s = _s.copyWith(entries: entries);
          return res;
        }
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
        final sameCtxAtMeta = isSameContext();
        final mutatedBeforeMeta = sameCtxAtMeta && wasMutatedLocally();
        var updated = await _storage.updateEntryMetadata(
              entryId,
              (curr) => curr.copyWith(
                driveFileId: res.remoteInfo!.id,
                lastSyncedMd5: res.remoteInfo!.md5Checksum,
                lastSyncedRemoteModified: res.remoteInfo!.modifiedTime,
                // Preserve hasUnsyncedChanges if the user edited the portfolio while uploading,
                // or if we switched away and cannot guarantee no edits occurred.
                hasUnsyncedChanges: sameCtxAtMeta
                    ? (mutatedBeforeMeta ? true : false)
                    : curr.hasUnsyncedChanges,
              ),
            ) ??
            entry;
        // Re-check in case an edit occurred while updateEntryMetadata was awaiting
        if (isSameContext() && !mutatedBeforeMeta && wasMutatedLocally()) {
          updated = await _storage.updateEntryMetadata(
                entryId,
                (curr) => curr.copyWith(hasUnsyncedChanges: true),
              ) ??
              updated.copyWith(hasUnsyncedChanges: true);
        }
        final entries = await _storage.listEntries();
        if (!isSameContext()) {
          _s = _s.copyWith(entries: entries);
          return res;
        }
        final finalEntry =
            wasMutatedLocally() ? updated.copyWith(hasUnsyncedChanges: true) : updated;
        _s = _s.copyWith(
          isSyncing: false,
          activeEntry: finalEntry,
          entries: entries,
          clearPendingConflict: true,
        );
      } else if (res.status == SyncStatus.upToDate) {
        if (isSameContext()) {
          _s = _s.copyWith(isSyncing: false, clearPendingConflict: true);
        }
      } else {
        if (isSameContext()) {
          _s = _s.copyWith(isSyncing: false);
        }
      }
      return res;
    } catch (e) {
      AppLogger.error('DriveSync', 'syncWithGoogleDrive failed', e);
      if (epoch == _portfolioEpoch && _s.activeEntry?.id == entryId) {
        _s = _s.copyWith(isSyncing: false);
      }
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
    final epoch = _portfolioEpoch;
    final entryId = entry.id;
    _s = _s.copyWith(isSyncing: true, clearError: true);
    try {
      final (summary, bytes) = await _drive.downloadFile(remoteFileId);
      if (epoch != _portfolioEpoch || _s.activeEntry?.id != entryId) {
        return SyncResult(
          status: SyncStatus.error,
          message: currentAppL10n.ctrlSyncError('Active portfolio changed during download'),
        );
      }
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
      if (epoch == _portfolioEpoch && _s.activeEntry?.id == entryId) {
        _s = _s.copyWith(isSyncing: false);
      }
      rethrow;
    } catch (e) {
      AppLogger.error('DriveSync', 'resolveDriveConflictKeepRemote failed', e);
      if (epoch == _portfolioEpoch && _s.activeEntry?.id == entryId) {
        _s = _s.copyWith(isSyncing: false);
      }
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlDriveError('$e'));
    }
  }
}
