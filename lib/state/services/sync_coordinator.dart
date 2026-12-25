import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/logging/app_logger.dart';
import '../../core/preferences/app_preferences.dart';
import '../../core/security/secure_vault_service.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../data/sync/google_drive_sync_service.dart';
import '../../data/sync/sync_transport.dart';
import '../../data/sync/webdav_sync_service.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/portfolio_crypto.dart';
import '../../domain/parser/portfolio_xml_codec.dart';
import '../providers/portfolio_controller.dart';

/// Unified synchronization coordinator owning Google Drive, WebDAV, and Android
/// SAF conflict/reload orchestration with epoch and mid-flight mutation guards.
class SyncCoordinator {
  final PortfolioController _controller;
  final PortfolioStorageRepository storage;
  final SecureVaultService vault;
  final AppPreferencesStore preferences;
  final GoogleDriveSyncTransport driveTransport;
  final WebDavSyncTransport webDavTransport;

  SyncCoordinator._(
    this._controller, {
    required this.storage,
    required this.vault,
    required this.preferences,
    required this.driveTransport,
    required this.webDavTransport,
  });

  factory SyncCoordinator({
    required PortfolioController controller,
    PortfolioStorageRepository? storage,
    SecureVaultService? vault,
    AppPreferencesStore? preferences,
    GoogleDriveSyncService? drive,
    WebDavSyncService? webDav,
    GoogleDriveSyncTransport? driveTransport,
    WebDavSyncTransport? webDavTransport,
  }) {
    final resolvedStorage = storage ?? controller.storage;
    final resolvedVault = vault ?? controller.vault;
    final resolvedPrefs = preferences ?? controller.preferences;
    return SyncCoordinator._(
      controller,
      storage: resolvedStorage,
      vault: resolvedVault,
      preferences: resolvedPrefs,
      driveTransport: driveTransport ?? GoogleDriveSyncTransport(drive ?? GoogleDriveSyncService()),
      webDavTransport: webDavTransport ??
          WebDavSyncTransport(
            webDav ?? WebDavSyncService(),
            resolvedVault,
            storage: resolvedStorage,
          ),
    );
  }

  SyncTransport transportFor(SyncTransportKind kind) => switch (kind) {
        SyncTransportKind.googleDrive => driveTransport,
        SyncTransportKind.webDav => webDavTransport,
      };

  Future<bool> shouldAutoSyncDriveOnLaunch(PortfolioFileEntry entry) async {
    if (entry.driveFileId == null || !driveTransport.isPlatformSupported) return false;
    if (!await driveTransport.isAvailable()) return false;
    return await preferences.getBool(AppPrefKeys.autoSyncDrive) ?? true;
  }

  Future<void> maybeAutoSyncDriveOnLaunch(PortfolioFileEntry entry, int epoch) async {
    try {
      if (!await shouldAutoSyncDriveOnLaunch(entry) ||
          !_controller.isSameSession(epoch, entry.id)) {
        return;
      }
      final res = await syncWithGoogleDrive();
      if (!_controller.isSameSession(epoch, entry.id)) return;
      if (res.status == SyncStatus.conflict || res.requiresPassword) {
        _controller.updateState((s) => s.copyWith(pendingDriveConflict: res));
      }
    } catch (e) {
      AppLogger.warn('DriveSync', 'Auto-sync on launch failed', e);
    }
  }

  // ---------------------------------------------------------------------------
  // METADATA & IN-PLACE REPLACEMENT HELPERS
  // ---------------------------------------------------------------------------

  Future<void> _applyPostUploadMetadata({
    required String entryId,
    required int epoch,
    required int startMutationSeq,
    int? startCompletedSeq,
    bool checkInFlight = false,
    bool clearPendingConflict = false,
    required PortfolioFileEntry Function(PortfolioFileEntry curr, bool hasUnsynced) transform,
  }) async {
    bool isSameContext() => _controller.isSameSession(epoch, entryId);
    bool wasMutatedLocally() => _controller.hasLocalMutationsSince(
          startMutationSeq,
          startCompletedSeq: startCompletedSeq,
          checkInFlight: checkInFlight,
        );

    final sameCtxAtMeta = isSameContext();
    final mutatedBeforeMeta = sameCtxAtMeta && wasMutatedLocally();
    var updated = await storage.updateEntryMetadata(
      entryId,
      (curr) => transform(curr, sameCtxAtMeta ? mutatedBeforeMeta : curr.hasUnsyncedChanges),
    );
    if (updated == null) return;

    if (isSameContext() && !updated.hasUnsyncedChanges && wasMutatedLocally()) {
      updated = await storage.updateEntryMetadata(
            entryId,
            (curr) => curr.copyWith(hasUnsyncedChanges: true),
          ) ??
          updated.copyWith(hasUnsyncedChanges: true);
    }
    final entries = await storage.listEntries();
    if (!isSameContext()) {
      _controller.updateState((s) => s.copyWith(entries: entries));
      return;
    }
    final finalEntry = wasMutatedLocally() ? updated.copyWith(hasUnsyncedChanges: true) : updated;
    _controller.updateState(
      (s) => s.copyWith(
        isSyncing: false,
        activeEntry: finalEntry,
        entries: entries,
        clearPendingConflict: clearPendingConflict,
      ),
    );
  }

  Future<void> updateActiveEntryWebDav({
    required String href,
    required String? etag,
    String? lastSyncedMd5,
    String? entryId,
    int? startEpoch,
    int? startMutationSeq,
    int? startCompletedSeq,
  }) async {
    final snap = _controller.captureSyncSnapshot();
    final targetEntryId = entryId ?? snap?.entryId;
    if (targetEntryId == null) return;
    await _applyPostUploadMetadata(
      entryId: targetEntryId,
      epoch: startEpoch ?? _controller.portfolioEpoch,
      startMutationSeq: startMutationSeq ?? snap?.mutationSeq ?? 0,
      startCompletedSeq: startCompletedSeq ?? snap?.completedSeq,
      checkInFlight: true,
      transform: (curr, hasUnsynced) => curr.copyWith(
        webdavHref: href,
        webdavEtag: etag,
        clearWebdavEtag: etag == null,
        lastSyncedMd5: lastSyncedMd5 ?? curr.lastSyncedMd5,
        hasUnsyncedChanges: hasUnsynced,
      ),
    );
  }

  Future<void> replaceActivePortfolioBytes({
    required Uint8List bytes,
    String? password,
    String? webdavHref,
    String? webdavEtag,
    bool clearWebdavEtag = false,
    String? driveFileId,
    String? driveMd5,
    String? lastSyncedMd5,
    DateTime? driveModifiedTime,
  }) async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null) return;
    final epoch = _controller.beginEpoch();
    final pwd = password ?? _controller.activePassword;
    _controller.updateState(
      (s) => s.copyWith(isUpdatingQuotes: false, isSyncing: true, clearError: true),
    );
    try {
      final decoded = await decodePortfolioInIsolate(bytes, password: pwd);
      if (epoch != _controller.portfolioEpoch) return;
      await storage.hydrateFxRatesCache(decoded.client);
      await storage.hydrateQuotesCache(decoded.client);
      if (epoch != _controller.portfolioEpoch) return;

      final updated = await storage.replaceFileBytesAtomic(
        entry,
        bytes,
        format: decoded.format,
        zipEntryName: decoded.zipEntryName,
        clearZipEntryName: decoded.zipEntryName == null,
        driveFileId: driveFileId ?? entry.driveFileId,
        webdavHref: webdavHref ?? entry.webdavHref,
        webdavEtag: clearWebdavEtag ? null : (webdavEtag ?? entry.webdavEtag),
        clearWebdavEtag: clearWebdavEtag,
        lastSyncedMd5: lastSyncedMd5 ?? driveMd5,
        lastSyncedRemoteModified: driveModifiedTime,
        hasUnsyncedChanges: false,
      );
      if (decoded.format.isEncrypted) {
        if (pwd != null) {
          await vault.savePortfolioPassword(updated.id, pwd);
        }
      } else {
        try {
          await vault.deletePortfolioPassword(updated.id);
        } catch (e) {
          AppLogger.warn('SecureVault', 'Failed to clear stale password after decrypted reload', e);
        }
      }
      final entries = await storage.listEntries();
      if (epoch != _controller.portfolioEpoch) return;

      final shouldUpdatePassword = !decoded.format.isEncrypted || pwd != null;
      _controller.applyLoadedSession(
        client: decoded.client,
        entry: updated,
        entries: entries,
        activePassword: decoded.format.isEncrypted ? pwd : null,
        updatePassword: shouldUpdatePassword,
        clearScopeFilter: false,
      );
    } catch (e) {
      AppLogger.error('Storage', 'In-place portfolio replace failed', e);
      if (epoch == _controller.portfolioEpoch) {
        _controller.updateState(
          (s) => s.copyWith(isSyncing: false, errorMessage: currentAppL10n.ctrlReplaceError('$e')),
        );
      }
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // ANDROID SAF CONFLICT RESOLUTION
  // ---------------------------------------------------------------------------

  Future<void> resolveSafConflictKeepExternal({String? password}) async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null || entry.safUri == null) return;
    final epoch = _controller.beginEpoch();
    final pwd = password ?? _controller.activePassword;
    _controller.updateState(
      (s) => s.copyWith(isUpdatingQuotes: false, isSyncing: true, clearError: true),
    );
    try {
      final decoded = await storage.loadFromEntry(
        entry,
        password: pwd,
        createBackupBeforeSafOverwrite: true,
        resetUnsyncedOnSafReload: true,
      );
      final entries = await storage.listEntries();
      final updated = entries.firstWhere((e) => e.id == entry.id, orElse: () => entry);
      if (decoded.format.isEncrypted) {
        if (pwd != null) {
          await vault.savePortfolioPassword(updated.id, pwd);
        }
      } else {
        try {
          await vault.deletePortfolioPassword(updated.id);
        } catch (e) {
          AppLogger.warn('SecureVault', 'Failed to clear stale password after decrypted SAF reload', e);
        }
      }
      if (epoch != _controller.portfolioEpoch) return;
      final shouldUpdatePassword = !decoded.format.isEncrypted || pwd != null;
      _controller.applyLoadedSession(
        client: decoded.client,
        entry: updated,
        entries: entries,
        activePassword: decoded.format.isEncrypted ? pwd : null,
        updatePassword: shouldUpdatePassword,
        clearScopeFilter: false,
        clearPendingConflict: false,
      );
    } catch (e) {
      AppLogger.error('SAF', 'Reload external SAF document failed', e);
      if (epoch == _controller.portfolioEpoch) {
        _controller.updateState(
          (s) => s.copyWith(isSyncing: false, errorMessage: currentAppL10n.ctrlSafError('$e')),
        );
      }
      rethrow;
    }
  }

  Future<void> resolveSafConflictForceLocal() =>
      _controller.persistMutation(markUnsynced: false, forceOverwriteSaf: true);

  // ---------------------------------------------------------------------------
  // WEBDAV SYNC
  // ---------------------------------------------------------------------------

  Future<List<RemoteSyncFile>> listWebDavFiles() => webDavTransport.listRemoteFiles();

  Future<(RemoteSyncFile, Uint8List)> downloadWebDavFile(String remoteHref) =>
      webDavTransport.downloadFile(remoteHref);

  Future<SyncTransportResult> syncWithWebDav({
    bool forceOverwriteRemote = false,
    String? password,
  }) async {
    final initialEntry = _controller.currentState.activeEntry;
    if (initialEntry == null) {
      return SyncTransportResult(
        kind: SyncTransportKind.webDav,
        status: SyncStatus.error,
        message: currentAppL10n.ctrlNoActivePortfolio,
      );
    }
    final epoch = _controller.portfolioEpoch;
    final entryId = initialEntry.id;
    _controller.updateState((s) => s.copyWith(isSyncing: true));
    try {
      // Drain in-flight local saves BEFORE snapshotting sequence counters and reading
      // disk bytes so WebDAV never uploads stale pre-save bytes or clears hasUnsyncedChanges.
      await _controller.drainInFlightMutations();
      if (!_controller.isSameSession(epoch, entryId)) {
        return SyncTransportResult(
          kind: SyncTransportKind.webDav,
          status: SyncStatus.error,
          message: currentAppL10n.ctrlSyncError('Active portfolio changed during sync'),
        );
      }
      final snap = _controller.captureSyncSnapshot()!;
      final (diskEntry, localBytes, localMd5) = await storage
          .readLatestEntryAndBytesMd5(_controller.currentState.activeEntry ?? initialEntry);
      if (!_controller.isSameSession(epoch, entryId)) {
        return SyncTransportResult(
          kind: SyncTransportKind.webDav,
          status: SyncStatus.error,
          message: currentAppL10n.ctrlSyncError('Active portfolio changed during sync'),
        );
      }
      final capturedPwd = password ?? _controller.activePassword;
      final res = await webDavTransport.syncEntry(
        diskEntry,
        localMd5: localMd5,
        localBytes: localBytes,
        forceOverwriteRemote: forceOverwriteRemote,
      );

      bool isSameContext() => _controller.isSameSession(epoch, entryId);
      bool wasMutatedLocally() => _controller.hasLocalMutationsSince(
            snap.mutationSeq,
            startCompletedSeq: snap.completedSeq,
            checkInFlight: true,
          );
      SyncTransportResult conflictResult() {
        if (isSameContext()) _controller.updateState((s) => s.copyWith(isSyncing: false));
        return SyncTransportResult(
          kind: SyncTransportKind.webDav,
          status: SyncStatus.conflict,
          message:
              '${currentAppL10n.setWebDavConflictTitle}: concurrent local modifications detected.',
          remoteId: res.remoteId ?? diskEntry.webdavHref,
        );
      }

      if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) return conflictResult();

        final dlBytes = res.downloadedBytes!;
        final DecodedPortfolio decoded;
        try {
          decoded = await decodePortfolioInIsolate(dlBytes, password: capturedPwd);
        } on IncorrectPortfolioPasswordException catch (e) {
          if (isSameContext()) {
            _controller.updateState((s) => s.copyWith(isSyncing: false));
          }
          return SyncTransportResult(
            kind: SyncTransportKind.webDav,
            status: SyncStatus.error,
            message: e.message,
            remoteId: res.remoteId ?? diskEntry.webdavHref,
            versionTag: res.versionTag,
            requiresPassword: true,
          );
        }
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) return conflictResult();

        await storage.hydrateFxRatesCache(decoded.client);
        await storage.hydrateQuotesCache(decoded.client);
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) return conflictResult();

        final remoteMd5 = md5.convert(dlBytes).toString();
        final PortfolioFileEntry updated;
        try {
          updated = await storage.replaceFileBytesAtomic(
            diskEntry,
            dlBytes,
            format: decoded.format,
            zipEntryName: decoded.zipEntryName,
            clearZipEntryName: decoded.zipEntryName == null,
            webdavHref: res.remoteId ?? diskEntry.webdavHref,
            webdavEtag: res.versionTag,
            clearWebdavEtag: res.versionTag == null,
            lastSyncedMd5: remoteMd5,
            hasUnsyncedChanges: false,
            expectedLocalMd5: localMd5,
          );
        } on LocalFileChangedException {
          return conflictResult();
        } on SafConflictException catch (e) {
          AppLogger.warn('SAF', 'External SAF conflict during WebDAV download', e);
          if (isSameContext()) {
            _controller.updateState(
              (s) => s.copyWith(
                isSyncing: false,
                pendingSafConflict: e.message,
                revision: s.revision + 1,
              ),
            );
          }
          return SyncTransportResult(
            kind: SyncTransportKind.webDav,
            status: SyncStatus.conflict,
            message: e.message,
            remoteId: res.remoteId ?? diskEntry.webdavHref,
          );
        }
        if (decoded.format.isEncrypted) {
          if (password != null) {
            await vault.savePortfolioPassword(updated.id, password);
          }
        } else {
          try {
            await vault.deletePortfolioPassword(updated.id);
          } catch (e) {
            AppLogger.warn(
              'SecureVault',
              'Failed to clear stale password after decrypted WebDAV download',
              e,
            );
          }
        }
        final entries = await storage.listEntries();
        if (!isSameContext()) {
          _controller.updateState((s) => s.copyWith(entries: entries));
          return res;
        }
        final shouldUpdatePassword = !decoded.format.isEncrypted || password != null;
        _controller.applyLoadedSession(
          client: decoded.client,
          entry: updated,
          entries: entries,
          activePassword: decoded.format.isEncrypted ? capturedPwd : null,
          updatePassword: shouldUpdatePassword,
          clearScopeFilter: false,
          clearSafConflict: false,
        );
      } else if (res.status == SyncStatus.uploaded && res.remoteId != null) {
        await updateActiveEntryWebDav(
          href: res.remoteId!,
          etag: res.versionTag,
          lastSyncedMd5: localMd5,
          entryId: entryId,
          startEpoch: epoch,
          startMutationSeq: snap.mutationSeq,
          startCompletedSeq: snap.completedSeq,
        );
      } else if (res.status == SyncStatus.upToDate &&
          res.remoteId != null &&
          (diskEntry.hasUnsyncedChanges ||
              res.versionTag != diskEntry.webdavEtag ||
              diskEntry.lastSyncedMd5 != localMd5)) {
        await updateActiveEntryWebDav(
          href: res.remoteId!,
          etag: res.versionTag,
          lastSyncedMd5: localMd5,
          entryId: entryId,
          startEpoch: epoch,
          startMutationSeq: snap.mutationSeq,
          startCompletedSeq: snap.completedSeq,
        );
      } else if (isSameContext()) {
        _controller.updateState((s) => s.copyWith(isSyncing: false));
      }
      return res;
    } catch (e) {
      AppLogger.error('WebDAV', 'syncWithWebDav failed', e);
      if (_controller.isSameSession(epoch, entryId)) {
        _controller.updateState((s) => s.copyWith(isSyncing: false));
      }
      return SyncTransportResult(
        kind: SyncTransportKind.webDav,
        status: SyncStatus.error,
        message: currentAppL10n.setWebDavErrorSnack('$e'),
      );
    }
  }

  Future<SyncTransportResult> resolveWebDavConflictKeepRemote(
    String remoteHref, {
    String? password,
  }) =>
      _resolveRemoteConflict(
        kind: SyncTransportKind.webDav,
        remoteId: remoteHref,
        password: password,
        successMessage: currentAppL10n.setWebDavReloadedSnack,
        errorFormatter: currentAppL10n.setWebDavReloadErrorSnack,
      );

  // ---------------------------------------------------------------------------
  // GOOGLE DRIVE SYNC
  // ---------------------------------------------------------------------------

  Future<SyncResult> syncWithGoogleDrive({
    bool forceOverwriteRemote = false,
    String? password,
  }) async {
    final initialEntry = _controller.currentState.activeEntry;
    if (initialEntry == null) {
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlNoActivePortfolio);
    }
    final epoch = _controller.portfolioEpoch;
    final entryId = initialEntry.id;
    final capturedPwd = password ?? _controller.activePassword;
    _controller.updateState((s) => s.copyWith(isSyncing: true));
    try {
      // Drain in-flight local saves BEFORE snapshotting sequence counters and disk MD5
      // so a pre-save hash can never let a remote download clobber a freshly saved edit.
      await _controller.drainInFlightMutations();
      if (!_controller.isSameSession(epoch, entryId)) {
        return SyncResult(status: SyncStatus.upToDate, message: currentAppL10n.dataDriveUpToDate);
      }
      final snap = _controller.captureSyncSnapshot()!;
      final (diskEntry, localBytes, localMd5) = await storage
          .readLatestEntryAndBytesMd5(_controller.currentState.activeEntry ?? initialEntry);
      if (!_controller.isSameSession(epoch, entryId)) {
        return SyncResult(status: SyncStatus.upToDate, message: currentAppL10n.dataDriveUpToDate);
      }
      final transportRes = await driveTransport.syncEntry(
        diskEntry,
        localMd5: localMd5,
        localBytes: localBytes,
        forceOverwriteRemote: forceOverwriteRemote,
      );
      final res = transportRes.toLegacySyncResult();

      bool isSameContext() => _controller.isSameSession(epoch, entryId);
      bool wasMutatedLocally() => _controller.hasLocalMutationsSince(
            snap.mutationSeq,
            startCompletedSeq: snap.completedSeq,
            checkInFlight: true,
          );
      SyncResult conflictResult() {
        if (isSameContext()) _controller.updateState((s) => s.copyWith(isSyncing: false));
        return SyncResult(
          status: SyncStatus.conflict,
          message: currentAppL10n.dataDriveConflictDetected,
          remoteInfo: res.remoteInfo,
        );
      }

      if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) return conflictResult();

        final dlBytes = res.downloadedBytes!;
        final DecodedPortfolio decoded;
        try {
          decoded = await decodePortfolioInIsolate(dlBytes, password: capturedPwd);
        } on IncorrectPortfolioPasswordException catch (e) {
          if (isSameContext()) {
            _controller.updateState((s) => s.copyWith(isSyncing: false));
          }
          return SyncResult(
            status: SyncStatus.error,
            message: e.message,
            remoteInfo: res.remoteInfo,
            requiresPassword: true,
          );
        }
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) return conflictResult();

        await storage.hydrateFxRatesCache(decoded.client);
        await storage.hydrateQuotesCache(decoded.client);
        if (!isSameContext()) return res;
        if (wasMutatedLocally()) return conflictResult();

        final PortfolioFileEntry updated;
        try {
          updated = await storage.replaceFileBytesAtomic(
            diskEntry,
            dlBytes,
            format: decoded.format,
            zipEntryName: decoded.zipEntryName,
            clearZipEntryName: decoded.zipEntryName == null,
            driveFileId: res.remoteInfo?.id ?? diskEntry.driveFileId,
            lastSyncedMd5: res.remoteInfo?.md5Checksum ?? md5.convert(dlBytes).toString(),
            lastSyncedRemoteModified: res.remoteInfo?.modifiedTime,
            hasUnsyncedChanges: false,
            expectedLocalMd5: localMd5,
          );
        } on LocalFileChangedException {
          return conflictResult();
        } on SafConflictException catch (e) {
          AppLogger.warn('SAF', 'External SAF conflict during Google Drive download', e);
          if (isSameContext()) {
            _controller.updateState(
              (s) => s.copyWith(
                isSyncing: false,
                pendingSafConflict: e.message,
                revision: s.revision + 1,
              ),
            );
          }
          return SyncResult(
            status: SyncStatus.conflict,
            message: e.message,
            remoteInfo: res.remoteInfo,
          );
        }
        if (decoded.format.isEncrypted) {
          if (password != null) {
            await vault.savePortfolioPassword(updated.id, password);
          }
        } else {
          try {
            await vault.deletePortfolioPassword(updated.id);
          } catch (e) {
            AppLogger.warn(
              'SecureVault',
              'Failed to clear stale password after decrypted Google Drive download',
              e,
            );
          }
        }
        final entries = await storage.listEntries();
        if (!isSameContext()) {
          _controller.updateState((s) => s.copyWith(entries: entries));
          return res;
        }
        final shouldUpdatePassword = !decoded.format.isEncrypted || password != null;
        _controller.applyLoadedSession(
          client: decoded.client,
          entry: updated,
          entries: entries,
          activePassword: decoded.format.isEncrypted ? capturedPwd : null,
          updatePassword: shouldUpdatePassword,
          clearScopeFilter: false,
          clearSafConflict: false,
        );
      } else if (res.status == SyncStatus.uploaded && res.remoteInfo != null) {
        await _applyPostUploadMetadata(
          entryId: entryId,
          epoch: epoch,
          startMutationSeq: snap.mutationSeq,
          startCompletedSeq: snap.completedSeq,
          checkInFlight: true,
          clearPendingConflict: true,
          transform: (curr, hasUnsynced) => curr.copyWith(
            driveFileId: res.remoteInfo!.id,
            lastSyncedMd5: res.remoteInfo!.md5Checksum,
            lastSyncedRemoteModified: res.remoteInfo!.modifiedTime,
            hasUnsyncedChanges: hasUnsynced,
          ),
        );
      } else if (res.status == SyncStatus.upToDate &&
          (diskEntry.hasUnsyncedChanges ||
              diskEntry.lastSyncedMd5 != (res.remoteInfo?.md5Checksum ?? localMd5) ||
              (res.remoteInfo?.modifiedTime != null &&
                  diskEntry.lastSyncedRemoteModified != res.remoteInfo!.modifiedTime))) {
        await _applyPostUploadMetadata(
          entryId: entryId,
          epoch: epoch,
          startMutationSeq: snap.mutationSeq,
          startCompletedSeq: snap.completedSeq,
          checkInFlight: true,
          clearPendingConflict: true,
          transform: (curr, hasUnsynced) => curr.copyWith(
            driveFileId: res.remoteInfo?.id ?? curr.driveFileId,
            lastSyncedMd5: res.remoteInfo?.md5Checksum ?? localMd5,
            lastSyncedRemoteModified: res.remoteInfo?.modifiedTime ?? curr.lastSyncedRemoteModified,
            hasUnsyncedChanges: hasUnsynced,
          ),
        );
      } else if (isSameContext()) {
        _controller.updateState(
          (s) => s.copyWith(
            isSyncing: false,
            clearPendingConflict: res.status == SyncStatus.upToDate,
          ),
        );
      }
      return res;
    } catch (e) {
      AppLogger.error('DriveSync', 'syncWithGoogleDrive failed', e);
      if (_controller.isSameSession(epoch, entryId)) {
        _controller.updateState((s) => s.copyWith(isSyncing: false));
      }
      return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlSyncError('$e'));
    }
  }

  Future<SyncResult> resolveDriveConflictKeepRemote(
    String remoteFileId, {
    String? password,
  }) async {
    final res = await _resolveRemoteConflict(
      kind: SyncTransportKind.googleDrive,
      remoteId: remoteFileId,
      password: password,
      successMessage: currentAppL10n.ctrlDrivePcVersionRestored,
      errorFormatter: currentAppL10n.ctrlDriveError,
    );
    return res.toLegacySyncResult();
  }

  Future<DriveFileSummary?> saveDriveBackupCopyForActive() async {
    final initialEntry = _controller.currentState.activeEntry;
    if (initialEntry == null) return null;
    final epoch = _controller.portfolioEpoch;
    final entryId = initialEntry.id;
    await _controller.drainInFlightMutations();
    if (!_controller.isSameSession(epoch, entryId)) return null;
    final (freshEntry, bytes, _) = await storage
        .readLatestEntryAndBytesMd5(_controller.currentState.activeEntry ?? initialEntry);
    if (!_controller.isSameSession(epoch, entryId)) return null;
    final ts = DateTime.now().toIso8601String().substring(0, 16).replaceAll(':', '-');
    return driveTransport.saveBackupCopy('${freshEntry.name}_mobile_$ts.portfolio', bytes);
  }

  Future<SyncTransportResult> _resolveRemoteConflict({
    required SyncTransportKind kind,
    required String remoteId,
    required String? password,
    required String successMessage,
    required String Function(String) errorFormatter,
  }) async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null) {
      return SyncTransportResult(
        kind: kind,
        status: SyncStatus.error,
        message: currentAppL10n.ctrlNoActivePortfolio,
      );
    }
    final epoch = _controller.portfolioEpoch;
    final entryId = entry.id;
    _controller.updateState((s) => s.copyWith(isSyncing: true, clearError: true));
    try {
      final (fileInfo, bytes) = await transportFor(kind).downloadFile(remoteId);
      if (!_controller.isSameSession(epoch, entryId)) {
        return SyncTransportResult(
          kind: kind,
          status: SyncStatus.error,
          message: currentAppL10n.ctrlSyncError('Active portfolio changed during download'),
        );
      }
      await replaceActivePortfolioBytes(
        bytes: bytes,
        password: password,
        webdavHref: kind == SyncTransportKind.webDav ? remoteId : null,
        webdavEtag: kind == SyncTransportKind.webDav ? fileInfo.versionTag : null,
        clearWebdavEtag: kind == SyncTransportKind.webDav && fileInfo.versionTag == null,
        driveFileId: kind == SyncTransportKind.googleDrive ? fileInfo.remoteId : null,
        driveMd5: kind == SyncTransportKind.googleDrive ? fileInfo.versionTag : null,
        lastSyncedMd5: kind == SyncTransportKind.webDav
            ? md5.convert(bytes).toString()
            : fileInfo.versionTag,
        driveModifiedTime: kind == SyncTransportKind.googleDrive ? fileInfo.modifiedTime : null,
      );
      return SyncTransportResult(
        kind: kind,
        status: SyncStatus.downloaded,
        message: successMessage,
        remoteId: fileInfo.remoteId,
        versionTag: fileInfo.versionTag,
        modifiedTime: fileInfo.modifiedTime,
        driveInfo: kind == SyncTransportKind.googleDrive
            ? DriveFileSummary(
                id: fileInfo.remoteId,
                name: fileInfo.name,
                md5Checksum: fileInfo.versionTag,
                modifiedTime: fileInfo.modifiedTime,
                sizeBytes: fileInfo.sizeBytes,
              )
            : null,
      );
    } on IncorrectPortfolioPasswordException {
      if (_controller.isSameSession(epoch, entryId)) {
        _controller.updateState((s) => s.copyWith(isSyncing: false));
      }
      rethrow;
    } catch (e) {
      AppLogger.error(kind.name, 'resolveRemoteConflict failed', e);
      if (_controller.isSameSession(epoch, entryId)) {
        _controller.updateState((s) => s.copyWith(isSyncing: false));
      }
      return SyncTransportResult(
        kind: kind,
        status: SyncStatus.error,
        message: errorFormatter('$e'),
      );
    }
  }
}
