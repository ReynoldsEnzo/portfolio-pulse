import 'dart:async' show Completer;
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
/// SAF conflict/reload orchestration.
///
/// All disk snapshots, replacements, metadata commits, and session swaps run
/// through [PortfolioController]'s single-writer actor queue, and remote sync
/// operations are serialized against one another so concurrent syncs and
/// split-brain disk writes are structurally impossible.
class SyncCoordinator {
  final PortfolioController _controller;
  final PortfolioStorageRepository storage;
  final SecureVaultService vault;
  final AppPreferencesStore preferences;
  final GoogleDriveSyncTransport driveTransport;
  final WebDavSyncTransport webDavTransport;

  Future<void>? _activeSyncChain;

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

  /// Serializes remote sync operations (WebDAV, Google Drive, conflict reloads)
  /// so two cloud syncs can never overlap against the same portfolio.
  Future<T> _runExclusiveSync<T>(Future<T> Function() action) async {
    final completer = Completer<void>();
    final prev = _activeSyncChain;
    _activeSyncChain = completer.future;
    try {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      return await action();
    } finally {
      if (identical(_activeSyncChain, completer.future)) {
        _activeSyncChain = null;
      }
      if (!completer.isCompleted) completer.complete();
    }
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

  Future<void> _applyPostUploadMetadataDirect({
    required String entryId,
    required int epoch,
    required int startMutationSeq,
    int? startCompletedSeq,
    bool checkInFlight = false,
    bool clearPendingConflict = false,
    required PortfolioFileEntry Function(PortfolioFileEntry curr, bool localMutated) transform,
  }) async {
    bool isSameContext() => _controller.isSameSession(epoch, entryId);
    bool wasMutatedLocally() => _controller.hasLocalMutationsSince(
          startMutationSeq,
          startCompletedSeq: startCompletedSeq,
          checkInFlight: checkInFlight,
        );

    final sameCtxAtMeta = isSameContext();
    final mutatedBeforeMeta = sameCtxAtMeta && wasMutatedLocally();
    final updated = await storage.updateEntryMetadata(
      entryId,
      (curr) => transform(curr, !sameCtxAtMeta || mutatedBeforeMeta),
    );
    if (updated == null) return;

    final entries = await storage.listEntries();
    if (!isSameContext()) {
      _controller.updateState((s) => s.copyWith(entries: entries));
      return;
    }
    final latestEntry = entries.firstWhere((e) => e.id == entryId, orElse: () => updated);
    _controller.updateState(
      (s) => s.copyWith(
        isSyncing: false,
        activeEntry: latestEntry,
        entries: entries,
        clearPendingConflict: clearPendingConflict,
      ),
    );
  }

  Future<void> _applyPostUploadMetadataUnlocked(
    PortfolioActorContext ctx, {
    required String entryId,
    required int epoch,
    required int startMutationSeq,
    int? startCompletedSeq,
    bool checkInFlight = false,
    bool clearPendingConflict = false,
    required PortfolioFileEntry Function(PortfolioFileEntry curr, bool localMutated) transform,
  }) async {
    bool isSameContext() => ctx.isSameSession(epoch, entryId);
    bool wasMutatedLocally() => _controller.hasLocalMutationsSince(
          startMutationSeq,
          startCompletedSeq: startCompletedSeq,
          checkInFlight: checkInFlight,
        );

    final sameCtxAtMeta = isSameContext();
    final mutatedBeforeMeta = sameCtxAtMeta && wasMutatedLocally();
    final updated = await storage.updateEntryMetadata(
      entryId,
      (curr) => transform(curr, !sameCtxAtMeta || mutatedBeforeMeta),
    );
    if (updated == null) return;

    final entries = await storage.listEntries();
    if (!isSameContext()) {
      ctx.updateState((s) => s.copyWith(entries: entries));
      return;
    }
    final latestEntry = entries.firstWhere((e) => e.id == entryId, orElse: () => updated);
    ctx.updateState(
      (s) => s.copyWith(
        isSyncing: false,
        activeEntry: latestEntry,
        entries: entries,
        clearPendingConflict: clearPendingConflict,
      ),
    );
  }

  Future<void> updateActiveEntryWebDav({
    required String href,
    required String? etag,
    String? webdavLastSyncedMd5,
    String? entryId,
    int? startEpoch,
    int? startMutationSeq,
    int? startCompletedSeq,
  }) async {
    final snap = _controller.captureSyncSnapshot();
    final targetEntryId = entryId ?? snap?.entryId;
    if (targetEntryId == null) return;
    final epoch = startEpoch ?? _controller.portfolioEpoch;
    final mutSeq = startMutationSeq ?? snap?.mutationSeq ?? 0;
    final compSeq = startCompletedSeq ?? snap?.completedSeq;
    await _controller.runActorCommand((ctx) async {
      await _applyPostUploadMetadataUnlocked(
        ctx,
        entryId: targetEntryId,
        epoch: epoch,
        startMutationSeq: mutSeq,
        startCompletedSeq: compSeq,
        checkInFlight: true,
        transform: (curr, localMutated) => curr.copyWith(
          webdavHref: href,
          webdavEtag: etag,
          clearWebdavEtag: etag == null,
          webdavLastSyncedMd5: webdavLastSyncedMd5 ??
              (localMutated ? curr.webdavLastSyncedMd5 : curr.localMd5),
        ),
      );
    });
  }

  Future<void> replaceActivePortfolioBytes({
    required Uint8List bytes,
    String? password,
    String? webdavHref,
    String? webdavEtag,
    bool clearWebdavEtag = false,
    String? webdavLastSyncedMd5,
    String? driveFileId,
    String? driveLastSyncedMd5,
    DateTime? driveModifiedTime,
  }) async {
    final initialEntry = _controller.currentState.activeEntry;
    if (initialEntry == null) return;
    final startEpoch = _controller.portfolioEpoch;
    final entryId = initialEntry.id;

    await _controller.runActorCommandIfCurrent(
      (ctx) async {
        final entry = ctx.activeEntry;
        if (entry == null) return;
        final pwd = password ?? ctx.activePassword;
        ctx.updateState(
          (s) => s.copyWith(isUpdatingQuotes: false, isSyncing: true, clearError: true),
        );
        try {
          final decoded = await decodePortfolioInIsolate(bytes, password: pwd);
          if (!ctx.isSameSession(startEpoch, entryId)) return;
          await storage.hydrateFxRatesCache(decoded.client);
          await storage.hydrateQuotesCache(decoded.client);
          if (!ctx.isSameSession(startEpoch, entryId)) return;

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
            driveLastSyncedMd5: driveLastSyncedMd5,
            webdavLastSyncedMd5: webdavLastSyncedMd5,
            lastSyncedRemoteModified: driveModifiedTime,
          );
          if (decoded.format.isEncrypted) {
            if (pwd != null) {
              await vault.savePortfolioPassword(updated.id, pwd);
            }
          } else {
            try {
              await vault.deletePortfolioPassword(updated.id);
            } catch (e) {
              AppLogger.warn(
                'SecureVault',
                'Failed to clear stale password after decrypted reload',
                e,
              );
            }
          }
          final entries = await storage.listEntries();
          if (!ctx.isSameSession(startEpoch, entryId)) return;

          final shouldUpdatePassword = !decoded.format.isEncrypted || pwd != null;
          ctx.replaceSession(
            client: decoded.client,
            entry: updated,
            entries: entries,
            activePassword: decoded.format.isEncrypted ? pwd : null,
            updatePassword: shouldUpdatePassword,
            clearScopeFilter: false,
            bumpEpoch: true,
          );
        } on SafConflictException catch (e) {
          AppLogger.warn('SAF', 'External SAF conflict during in-place portfolio replace', e);
          if (ctx.isSameSession(startEpoch, entryId)) {
            ctx.updateState(
              (s) => s.copyWith(
                isSyncing: false,
                pendingSafConflict: e.message,
                revision: s.revision + 1,
              ),
            );
          }
          rethrow;
        } catch (e) {
          AppLogger.error('Storage', 'In-place portfolio replace failed', e);
          if (ctx.isSameSession(startEpoch, entryId)) {
            ctx.updateState(
              (s) => s.copyWith(
                isSyncing: false,
                errorMessage: currentAppL10n.ctrlReplaceError('$e'),
              ),
            );
          }
          rethrow;
        }
      },
      expectedEpoch: startEpoch,
      expectedEntryId: entryId,
    );
  }

  // ---------------------------------------------------------------------------
  // ANDROID SAF CONFLICT RESOLUTION
  // ---------------------------------------------------------------------------

  Future<void> resolveSafConflictKeepExternal({String? password}) async {
    final initialEntry = _controller.currentState.activeEntry;
    if (initialEntry == null || initialEntry.safUri == null) return;
    final startEpoch = _controller.portfolioEpoch;
    final entryId = initialEntry.id;

    await _controller.runActorCommandIfCurrent(
      (ctx) async {
        final entry = ctx.activeEntry;
        if (entry == null || entry.safUri == null) return;
        final pwd = password ?? ctx.activePassword;
        ctx.updateState(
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
              AppLogger.warn(
                'SecureVault',
                'Failed to clear stale password after decrypted SAF reload',
                e,
              );
            }
          }
          if (!ctx.isSameSession(startEpoch, entryId)) return;
          final shouldUpdatePassword = !decoded.format.isEncrypted || pwd != null;
          ctx.replaceSession(
            client: decoded.client,
            entry: updated,
            entries: entries,
            activePassword: decoded.format.isEncrypted ? pwd : null,
            updatePassword: shouldUpdatePassword,
            clearScopeFilter: false,
            clearPendingConflict: false,
            bumpEpoch: true,
          );
        } catch (e) {
          AppLogger.error('SAF', 'Reload external SAF document failed', e);
          if (ctx.isSameSession(startEpoch, entryId)) {
            ctx.updateState(
              (s) => s.copyWith(isSyncing: false, errorMessage: currentAppL10n.ctrlSafError('$e')),
            );
          }
          rethrow;
        }
      },
      expectedEpoch: startEpoch,
      expectedEntryId: entryId,
    );
  }

  Future<void> resolveSafConflictForceLocal() =>
      _controller.persistMutation(forceOverwriteSaf: true);

  // ---------------------------------------------------------------------------
  // WEBDAV SYNC
  // ---------------------------------------------------------------------------

  Future<List<RemoteSyncFile>> listWebDavFiles() => webDavTransport.listRemoteFiles();

  Future<(RemoteSyncFile, Uint8List)> downloadWebDavFile(String remoteHref) =>
      webDavTransport.downloadFile(remoteHref);

  Future<SyncTransportResult> syncWithWebDav({
    bool forceOverwriteRemote = false,
    String? password,
  }) =>
      _runExclusiveSync(() async {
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
          // Phase 1 (Actor): serialize behind all in-flight local edits & capture
          // the exact disk bytes, MD5, mutation sequence, and active password.
          final preSync = await _controller.runActorCommandIfCurrent(
            (ctx) async {
              final active = ctx.activeEntry;
              if (active == null) return null;
              final snap = _controller.captureSyncSnapshot()!;
              final (diskEntry, localBytes, localMd5) =
                  await storage.readLatestEntryAndBytesMd5(active);
              if (!ctx.isSameSession(epoch, entryId)) return null;
              return (
                snap: snap,
                diskEntry: diskEntry,
                localBytes: localBytes,
                localMd5: localMd5,
                capturedPwd: password ?? ctx.activePassword,
              );
            },
            expectedEpoch: epoch,
            expectedEntryId: entryId,
          );
          if (preSync == null) {
            return SyncTransportResult(
              kind: SyncTransportKind.webDav,
              status: SyncStatus.error,
              message: currentAppL10n.ctrlSyncError('Active portfolio changed during sync'),
            );
          }

          final snap = preSync.snap;
          final diskEntry = preSync.diskEntry;
          final localBytes = preSync.localBytes;
          final localMd5 = preSync.localMd5;
          final capturedPwd = preSync.capturedPwd;

          // Phase 2 (Network I/O): run outside the actor lock so non-persisted
          // UI/quote operations are never deadlocked by slow remote servers.
          final res = await webDavTransport.syncEntry(
            diskEntry,
            localMd5: localMd5,
            localBytes: localBytes,
            forceOverwriteRemote: forceOverwriteRemote,
          );

          bool wasMutatedLocally() => _controller.hasLocalMutationsSince(
                snap.mutationSeq,
                startCompletedSeq: snap.completedSeq,
                checkInFlight: true,
              );

          // Fast-path conflict detection when a local edit started during network I/O
          // so a download never blocks behind an in-flight save only to conflict anyway.
          if (res.status == SyncStatus.downloaded &&
              res.downloadedBytes != null &&
              wasMutatedLocally()) {
            if (_controller.isSameSession(epoch, entryId)) {
              _controller.updateState((s) => s.copyWith(isSyncing: false));
            }
            return SyncTransportResult(
              kind: SyncTransportKind.webDav,
              status: SyncStatus.conflict,
              message:
                  '${currentAppL10n.setWebDavConflictTitle}: concurrent local modifications detected.',
              remoteId: res.remoteId ?? diskEntry.webdavHref,
            );
          }

          // When an upload or upToDate metadata stamp finishes while a new local save
          // is already holding the actor, update the remote sync metadata directly via
          // the serialized registry queue (never touching the .portfolio file or client)
          // so localMd5 vs webdavLastSyncedMd5 preserves hasUnsyncedChanges without deadlock.
          if (wasMutatedLocally() && res.status != SyncStatus.downloaded) {
            if (res.status == SyncStatus.uploaded && res.remoteId != null) {
              await _applyPostUploadMetadataDirect(
                entryId: entryId,
                epoch: epoch,
                startMutationSeq: snap.mutationSeq,
                startCompletedSeq: snap.completedSeq,
                checkInFlight: true,
                transform: (curr, _) => curr.copyWith(
                  webdavHref: res.remoteId!,
                  webdavEtag: res.versionTag,
                  clearWebdavEtag: res.versionTag == null,
                  webdavLastSyncedMd5: localMd5,
                ),
              );
            } else if (res.status == SyncStatus.upToDate &&
                res.remoteId != null &&
                ((res.versionTag != null && res.versionTag != diskEntry.webdavEtag) ||
                    diskEntry.webdavLastSyncedMd5 != localMd5 ||
                    diskEntry.webdavHref != res.remoteId)) {
              await _applyPostUploadMetadataDirect(
                entryId: entryId,
                epoch: epoch,
                startMutationSeq: snap.mutationSeq,
                startCompletedSeq: snap.completedSeq,
                checkInFlight: true,
                transform: (curr, _) => curr.copyWith(
                  webdavHref: res.remoteId!,
                  webdavEtag: res.versionTag ?? curr.webdavEtag,
                  webdavLastSyncedMd5: localMd5,
                ),
              );
            } else if (_controller.isSameSession(epoch, entryId)) {
              _controller.updateState((s) => s.copyWith(isSyncing: false));
            }
            return res;
          }

          // Phase 3 (Actor Commit): re-verify epoch & local mutations atomically
          // inside the single-writer actor before touching disk or state.
          final committed = await _controller.runActorCommandIfCurrent(
            (ctx) async {

              SyncTransportResult conflictResult() {
                if (ctx.isSameSession(epoch, entryId)) {
                  ctx.updateState((s) => s.copyWith(isSyncing: false));
                }
                return SyncTransportResult(
                  kind: SyncTransportKind.webDav,
                  status: SyncStatus.conflict,
                  message:
                      '${currentAppL10n.setWebDavConflictTitle}: concurrent local modifications detected.',
                  remoteId: res.remoteId ?? diskEntry.webdavHref,
                );
              }

              if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
                if (wasMutatedLocally()) return conflictResult();

                final dlBytes = res.downloadedBytes!;
                final DecodedPortfolio decoded;
                try {
                  decoded = await decodePortfolioInIsolate(dlBytes, password: capturedPwd);
                } on IncorrectPortfolioPasswordException catch (e) {
                  if (ctx.isSameSession(epoch, entryId)) {
                    ctx.updateState((s) => s.copyWith(isSyncing: false));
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
                if (!ctx.isSameSession(epoch, entryId)) return res;
                if (wasMutatedLocally()) return conflictResult();

                await storage.hydrateFxRatesCache(decoded.client);
                await storage.hydrateQuotesCache(decoded.client);
                if (!ctx.isSameSession(epoch, entryId)) return res;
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
                    webdavLastSyncedMd5: remoteMd5,
                    expectedLocalMd5: localMd5,
                  );
                } on LocalFileChangedException {
                  return conflictResult();
                } on SafConflictException catch (e) {
                  AppLogger.warn('SAF', 'External SAF conflict during WebDAV download', e);
                  if (ctx.isSameSession(epoch, entryId)) {
                    ctx.updateState(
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
                if (!ctx.isSameSession(epoch, entryId)) {
                  ctx.updateState((s) => s.copyWith(entries: entries));
                  return res;
                }
                final shouldUpdatePassword = !decoded.format.isEncrypted || password != null;
                ctx.replaceSession(
                  client: decoded.client,
                  entry: updated,
                  entries: entries,
                  activePassword: decoded.format.isEncrypted ? capturedPwd : null,
                  updatePassword: shouldUpdatePassword,
                  clearScopeFilter: false,
                  clearSafConflict: false,
                  bumpEpoch: true,
                );
              } else if (res.status == SyncStatus.uploaded && res.remoteId != null) {
                await _applyPostUploadMetadataUnlocked(
                  ctx,
                  entryId: entryId,
                  epoch: epoch,
                  startMutationSeq: snap.mutationSeq,
                  startCompletedSeq: snap.completedSeq,
                  checkInFlight: true,
                  transform: (curr, _) => curr.copyWith(
                    webdavHref: res.remoteId!,
                    webdavEtag: res.versionTag,
                    clearWebdavEtag: res.versionTag == null,
                    webdavLastSyncedMd5: localMd5,
                  ),
                );
              } else if (res.status == SyncStatus.upToDate &&
                  res.remoteId != null &&
                  ((res.versionTag != null && res.versionTag != diskEntry.webdavEtag) ||
                      diskEntry.webdavLastSyncedMd5 != localMd5 ||
                      diskEntry.webdavHref != res.remoteId)) {
                await _applyPostUploadMetadataUnlocked(
                  ctx,
                  entryId: entryId,
                  epoch: epoch,
                  startMutationSeq: snap.mutationSeq,
                  startCompletedSeq: snap.completedSeq,
                  checkInFlight: true,
                  transform: (curr, _) => curr.copyWith(
                    webdavHref: res.remoteId!,
                    webdavEtag: res.versionTag ?? curr.webdavEtag,
                    webdavLastSyncedMd5: localMd5,
                  ),
                );
              } else if (ctx.isSameSession(epoch, entryId)) {
                ctx.updateState((s) => s.copyWith(isSyncing: false));
              }
              return res;
            },
            expectedEpoch: epoch,
            expectedEntryId: entryId,
          );
          return committed ?? res;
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
      });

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
  }) =>
      _runExclusiveSync(() async {
        final initialEntry = _controller.currentState.activeEntry;
        if (initialEntry == null) {
          return SyncResult(
            status: SyncStatus.error,
            message: currentAppL10n.ctrlNoActivePortfolio,
          );
        }
        final epoch = _controller.portfolioEpoch;
        final entryId = initialEntry.id;
        _controller.updateState((s) => s.copyWith(isSyncing: true));
        try {
          // Phase 1 (Actor): serialize behind in-flight local edits & snapshot disk bytes.
          final preSync = await _controller.runActorCommandIfCurrent(
            (ctx) async {
              final active = ctx.activeEntry;
              if (active == null) return null;
              final snap = _controller.captureSyncSnapshot()!;
              final (diskEntry, localBytes, localMd5) =
                  await storage.readLatestEntryAndBytesMd5(active);
              if (!ctx.isSameSession(epoch, entryId)) return null;
              return (
                snap: snap,
                diskEntry: diskEntry,
                localBytes: localBytes,
                localMd5: localMd5,
                capturedPwd: password ?? ctx.activePassword,
              );
            },
            expectedEpoch: epoch,
            expectedEntryId: entryId,
          );
          if (preSync == null) {
            return SyncResult(
              status: SyncStatus.upToDate,
              message: currentAppL10n.dataDriveUpToDate,
            );
          }

          final snap = preSync.snap;
          final diskEntry = preSync.diskEntry;
          final localBytes = preSync.localBytes;
          final localMd5 = preSync.localMd5;
          final capturedPwd = preSync.capturedPwd;

          // Phase 2 (Network I/O): run outside the actor lock.
          final transportRes = await driveTransport.syncEntry(
            diskEntry,
            localMd5: localMd5,
            localBytes: localBytes,
            forceOverwriteRemote: forceOverwriteRemote,
          );
          final res = transportRes.toLegacySyncResult();

          bool wasMutatedLocally() => _controller.hasLocalMutationsSince(
                snap.mutationSeq,
                startCompletedSeq: snap.completedSeq,
                checkInFlight: true,
              );

          if (res.status == SyncStatus.downloaded &&
              res.downloadedBytes != null &&
              wasMutatedLocally()) {
            if (_controller.isSameSession(epoch, entryId)) {
              _controller.updateState((s) => s.copyWith(isSyncing: false));
            }
            return SyncResult(
              status: SyncStatus.conflict,
              message: currentAppL10n.dataDriveConflictDetected,
              remoteInfo: res.remoteInfo,
            );
          }

          if (wasMutatedLocally() && res.status != SyncStatus.downloaded) {
            if (res.status == SyncStatus.uploaded && res.remoteInfo != null) {
              await _applyPostUploadMetadataDirect(
                entryId: entryId,
                epoch: epoch,
                startMutationSeq: snap.mutationSeq,
                startCompletedSeq: snap.completedSeq,
                checkInFlight: true,
                clearPendingConflict: true,
                transform: (curr, _) => curr.copyWith(
                  driveFileId: res.remoteInfo!.id,
                  driveLastSyncedMd5: res.remoteInfo!.md5Checksum ?? localMd5,
                  lastSyncedRemoteModified: res.remoteInfo!.modifiedTime,
                ),
              );
            } else if (res.status == SyncStatus.upToDate &&
                (diskEntry.driveLastSyncedMd5 != (res.remoteInfo?.md5Checksum ?? localMd5) ||
                    (res.remoteInfo?.id != null && diskEntry.driveFileId != res.remoteInfo!.id) ||
                    (res.remoteInfo?.modifiedTime != null &&
                        diskEntry.lastSyncedRemoteModified != res.remoteInfo!.modifiedTime))) {
              await _applyPostUploadMetadataDirect(
                entryId: entryId,
                epoch: epoch,
                startMutationSeq: snap.mutationSeq,
                startCompletedSeq: snap.completedSeq,
                checkInFlight: true,
                clearPendingConflict: true,
                transform: (curr, _) => curr.copyWith(
                  driveFileId: res.remoteInfo?.id ?? curr.driveFileId,
                  driveLastSyncedMd5: res.remoteInfo?.md5Checksum ?? localMd5,
                  lastSyncedRemoteModified:
                      res.remoteInfo?.modifiedTime ?? curr.lastSyncedRemoteModified,
                ),
              );
            } else if (_controller.isSameSession(epoch, entryId)) {
              _controller.updateState(
                (s) => s.copyWith(
                  isSyncing: false,
                  clearPendingConflict: res.status == SyncStatus.upToDate,
                ),
              );
            }
            return res;
          }

          // Phase 3 (Actor Commit): re-verify epoch & local mutations atomically.
          final committed = await _controller.runActorCommandIfCurrent(
            (ctx) async {

              SyncResult conflictResult() {
                if (ctx.isSameSession(epoch, entryId)) {
                  ctx.updateState((s) => s.copyWith(isSyncing: false));
                }
                return SyncResult(
                  status: SyncStatus.conflict,
                  message: currentAppL10n.dataDriveConflictDetected,
                  remoteInfo: res.remoteInfo,
                );
              }

              if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
                if (wasMutatedLocally()) return conflictResult();

                final dlBytes = res.downloadedBytes!;
                final DecodedPortfolio decoded;
                try {
                  decoded = await decodePortfolioInIsolate(dlBytes, password: capturedPwd);
                } on IncorrectPortfolioPasswordException catch (e) {
                  if (ctx.isSameSession(epoch, entryId)) {
                    ctx.updateState((s) => s.copyWith(isSyncing: false));
                  }
                  return SyncResult(
                    status: SyncStatus.error,
                    message: e.message,
                    remoteInfo: res.remoteInfo,
                    requiresPassword: true,
                  );
                }
                if (!ctx.isSameSession(epoch, entryId)) return res;
                if (wasMutatedLocally()) return conflictResult();

                await storage.hydrateFxRatesCache(decoded.client);
                await storage.hydrateQuotesCache(decoded.client);
                if (!ctx.isSameSession(epoch, entryId)) return res;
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
                    driveLastSyncedMd5:
                        res.remoteInfo?.md5Checksum ?? md5.convert(dlBytes).toString(),
                    lastSyncedRemoteModified: res.remoteInfo?.modifiedTime,
                    expectedLocalMd5: localMd5,
                  );
                } on LocalFileChangedException {
                  return conflictResult();
                } on SafConflictException catch (e) {
                  AppLogger.warn('SAF', 'External SAF conflict during Google Drive download', e);
                  if (ctx.isSameSession(epoch, entryId)) {
                    ctx.updateState(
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
                if (!ctx.isSameSession(epoch, entryId)) {
                  ctx.updateState((s) => s.copyWith(entries: entries));
                  return res;
                }
                final shouldUpdatePassword = !decoded.format.isEncrypted || password != null;
                ctx.replaceSession(
                  client: decoded.client,
                  entry: updated,
                  entries: entries,
                  activePassword: decoded.format.isEncrypted ? capturedPwd : null,
                  updatePassword: shouldUpdatePassword,
                  clearScopeFilter: false,
                  clearSafConflict: false,
                  bumpEpoch: true,
                );
              } else if (res.status == SyncStatus.uploaded && res.remoteInfo != null) {
                await _applyPostUploadMetadataUnlocked(
                  ctx,
                  entryId: entryId,
                  epoch: epoch,
                  startMutationSeq: snap.mutationSeq,
                  startCompletedSeq: snap.completedSeq,
                  checkInFlight: true,
                  clearPendingConflict: true,
                  transform: (curr, _) => curr.copyWith(
                    driveFileId: res.remoteInfo!.id,
                    driveLastSyncedMd5: res.remoteInfo!.md5Checksum ?? localMd5,
                    lastSyncedRemoteModified: res.remoteInfo!.modifiedTime,
                  ),
                );
              } else if (res.status == SyncStatus.upToDate &&
                  (diskEntry.driveLastSyncedMd5 != (res.remoteInfo?.md5Checksum ?? localMd5) ||
                      (res.remoteInfo?.id != null && diskEntry.driveFileId != res.remoteInfo!.id) ||
                      (res.remoteInfo?.modifiedTime != null &&
                          diskEntry.lastSyncedRemoteModified != res.remoteInfo!.modifiedTime))) {
                await _applyPostUploadMetadataUnlocked(
                  ctx,
                  entryId: entryId,
                  epoch: epoch,
                  startMutationSeq: snap.mutationSeq,
                  startCompletedSeq: snap.completedSeq,
                  checkInFlight: true,
                  clearPendingConflict: true,
                  transform: (curr, _) => curr.copyWith(
                    driveFileId: res.remoteInfo?.id ?? curr.driveFileId,
                    driveLastSyncedMd5: res.remoteInfo?.md5Checksum ?? localMd5,
                    lastSyncedRemoteModified:
                        res.remoteInfo?.modifiedTime ?? curr.lastSyncedRemoteModified,
                  ),
                );
              } else if (ctx.isSameSession(epoch, entryId)) {
                ctx.updateState(
                  (s) => s.copyWith(
                    isSyncing: false,
                    clearPendingConflict: res.status == SyncStatus.upToDate,
                  ),
                );
              }
              return res;
            },
            expectedEpoch: epoch,
            expectedEntryId: entryId,
          );
          return committed ?? res;
        } catch (e) {
          AppLogger.error('DriveSync', 'syncWithGoogleDrive failed', e);
          if (_controller.isSameSession(epoch, entryId)) {
            _controller.updateState((s) => s.copyWith(isSyncing: false));
          }
          return SyncResult(status: SyncStatus.error, message: currentAppL10n.ctrlSyncError('$e'));
        }
      });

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
    final snapshot = await _controller.runActorCommandIfCurrent(
      (ctx) async {
        final active = ctx.activeEntry;
        if (active == null) return null;
        final (freshEntry, bytes, _) = await storage.readLatestEntryAndBytesMd5(active);
        if (!ctx.isSameSession(epoch, entryId)) return null;
        return (entry: freshEntry, bytes: bytes);
      },
      expectedEpoch: epoch,
      expectedEntryId: entryId,
    );
    if (snapshot == null || !_controller.isSameSession(epoch, entryId)) return null;
    final ts = DateTime.now().toUtc().toIso8601String().substring(0, 16).replaceAll(':', '-');
    final ext = snapshot.entry.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
    final baseName = snapshot.entry.name
        .trim()
        .replaceAll(RegExp(r'\.(portfolio|xml)$', caseSensitive: false), '');
    return driveTransport.saveBackupCopy(
      '${baseName.isEmpty ? 'portfolio' : baseName}_mobile_$ts$ext',
      snapshot.bytes,
    );
  }

  Future<SyncTransportResult> _resolveRemoteConflict({
    required SyncTransportKind kind,
    required String remoteId,
    required String? password,
    required String successMessage,
    required String Function(String) errorFormatter,
  }) =>
      _runExclusiveSync(() async {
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
          final downloadedMd5 = md5.convert(bytes).toString();
          await replaceActivePortfolioBytes(
            bytes: bytes,
            password: password,
            webdavHref: kind == SyncTransportKind.webDav ? remoteId : null,
            webdavEtag: kind == SyncTransportKind.webDav ? fileInfo.versionTag : null,
            clearWebdavEtag: kind == SyncTransportKind.webDav && fileInfo.versionTag == null,
            webdavLastSyncedMd5: kind == SyncTransportKind.webDav ? downloadedMd5 : null,
            driveFileId: kind == SyncTransportKind.googleDrive ? fileInfo.remoteId : null,
            driveLastSyncedMd5: kind == SyncTransportKind.googleDrive
                ? (fileInfo.versionTag ?? downloadedMd5)
                : null,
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
        } on SafConflictException catch (e) {
          if (_controller.isSameSession(epoch, entryId)) {
            _controller.updateState(
              (s) => s.copyWith(
                isSyncing: false,
                pendingSafConflict: e.message,
                revision: s.revision + 1,
              ),
            );
          }
          return SyncTransportResult(
            kind: kind,
            status: SyncStatus.conflict,
            message: e.message,
            remoteId: remoteId,
          );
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
      });
}
