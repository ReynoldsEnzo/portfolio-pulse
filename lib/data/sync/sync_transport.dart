import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/security/secure_vault_service.dart';
import '../../domain/models/portfolio_models.dart';
import '../storage/portfolio_storage.dart';
import 'google_drive_sync_service.dart';
import 'webdav_sync_service.dart';

enum SyncTransportKind {
  googleDrive,
  webDav,
}

class RemoteSyncFile {
  final SyncTransportKind kind;
  final String remoteId;
  final String name;
  final String? versionTag;
  final DateTime? modifiedTime;
  final int? sizeBytes;

  const RemoteSyncFile({
    required this.kind,
    required this.remoteId,
    required this.name,
    this.versionTag,
    this.modifiedTime,
    this.sizeBytes,
  });
}

class SyncTransportResult {
  final SyncTransportKind kind;
  final SyncStatus status;
  final String message;
  final String? remoteId;
  final String? versionTag;
  final DateTime? modifiedTime;
  final DriveFileSummary? driveInfo;
  final Uint8List? downloadedBytes;
  final bool requiresPassword;

  const SyncTransportResult({
    required this.kind,
    required this.status,
    required this.message,
    this.remoteId,
    this.versionTag,
    this.modifiedTime,
    this.driveInfo,
    this.downloadedBytes,
    this.requiresPassword = false,
  });

  SyncResult toLegacySyncResult() => SyncResult(
        status: status,
        message: message,
        remoteInfo: driveInfo,
        downloadedBytes: downloadedBytes,
        requiresPassword: requiresPassword,
      );
}

/// Unified cloud synchronization transport interface shared across Google Drive
/// and WebDAV (Nextcloud / OwnCloud / kDrive / Synology).
abstract interface class SyncTransport {
  SyncTransportKind get kind;

  Future<bool> isAvailable();

  Future<List<RemoteSyncFile>> listRemoteFiles();

  Future<(RemoteSyncFile, Uint8List)> downloadFile(String remoteId);

  Future<SyncTransportResult> syncEntry(
    PortfolioFileEntry entry, {
    String? localMd5,
    Uint8List? localBytes,
    bool forceOverwriteRemote = false,
  });
}

class GoogleDriveSyncTransport implements SyncTransport {
  final GoogleDriveSyncService drive;

  GoogleDriveSyncTransport(this.drive);

  @override
  SyncTransportKind get kind => SyncTransportKind.googleDrive;

  bool get isPlatformSupported => drive.isPlatformSupported;

  @override
  Future<bool> isAvailable() => drive.isConfigurationReady();

  @override
  Future<List<RemoteSyncFile>> listRemoteFiles() async {
    final files = await drive.listPortfolioFiles();
    return files
        .map(
          (f) => RemoteSyncFile(
            kind: SyncTransportKind.googleDrive,
            remoteId: f.id,
            name: f.name,
            versionTag: f.md5Checksum,
            modifiedTime: f.modifiedTime,
            sizeBytes: f.sizeBytes,
          ),
        )
        .toList();
  }

  @override
  Future<(RemoteSyncFile, Uint8List)> downloadFile(String remoteId) async {
    final (summary, bytes) = await drive.downloadFile(remoteId);
    return (
      RemoteSyncFile(
        kind: SyncTransportKind.googleDrive,
        remoteId: summary.id,
        name: summary.name,
        versionTag: summary.md5Checksum,
        modifiedTime: summary.modifiedTime,
        sizeBytes: summary.sizeBytes,
      ),
      bytes,
    );
  }

  @override
  Future<SyncTransportResult> syncEntry(
    PortfolioFileEntry entry, {
    String? localMd5,
    Uint8List? localBytes,
    bool forceOverwriteRemote = false,
  }) async {
    final bytes = localBytes ?? await File(entry.localPath).readAsBytes();
    final computedMd5 = localMd5 ?? md5.convert(bytes).toString();
    final res = await drive.syncEntry(
      entry,
      localMd5: computedMd5,
      localBytes: bytes,
      forceOverwriteRemote: forceOverwriteRemote,
    );
    return SyncTransportResult(
      kind: SyncTransportKind.googleDrive,
      status: res.status,
      message: res.message,
      remoteId: res.remoteInfo?.id ?? entry.driveFileId,
      versionTag: res.remoteInfo?.md5Checksum,
      modifiedTime: res.remoteInfo?.modifiedTime,
      driveInfo: res.remoteInfo,
      downloadedBytes: res.downloadedBytes,
    );
  }

  Future<DriveFileSummary> saveBackupCopy(String fileName, Uint8List bytes) =>
      drive.saveAsNewCopyOnDrive(fileName, bytes);
}

class WebDavSyncTransport implements SyncTransport {
  final WebDavSyncService webDav;
  final SecureVaultService vault;
  final PortfolioStorageRepository? storage;

  WebDavSyncTransport(this.webDav, this.vault, {this.storage});

  @override
  SyncTransportKind get kind => SyncTransportKind.webDav;

  @override
  Future<bool> isAvailable() async => (await vault.readWebDavCredentials()) != null;

  String resolveTargetHref(PortfolioFileEntry entry) {
    final ext = entry.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
    return entry.webdavHref ??
        WebDavSyncService.normalizeRemoteFileName(entry.name, extension: ext);
  }

  @override
  Future<List<RemoteSyncFile>> listRemoteFiles() async {
    final creds = await vault.readWebDavCredentials();
    if (creds == null) return const [];
    final files = await webDav.listPortfolioFiles(
      baseUrl: creds.$1,
      username: creds.$2,
      password: creds.$3,
    );
    return files
        .map(
          (f) => RemoteSyncFile(
            kind: SyncTransportKind.webDav,
            remoteId: f.href,
            name: f.name,
            versionTag: f.etag,
            sizeBytes: f.sizeBytes,
          ),
        )
        .toList();
  }

  @override
  Future<(RemoteSyncFile, Uint8List)> downloadFile(String remoteId) async {
    final creds = await vault.readWebDavCredentials();
    if (creds == null) {
      throw StateError('WebDAV credentials are not configured');
    }
    final (bytes, etag) = await webDav.downloadFile(
      baseUrl: creds.$1,
      fileHrefOrName: remoteId,
      username: creds.$2,
      password: creds.$3,
    );
    final rawName = remoteId.split('/').where((s) => s.isNotEmpty).lastOrNull ?? remoteId;
    String decodedName;
    try {
      decodedName = Uri.decodeComponent(rawName);
    } catch (_) {
      decodedName = rawName;
    }
    return (
      RemoteSyncFile(
        kind: SyncTransportKind.webDav,
        remoteId: remoteId,
        name: decodedName,
        versionTag: etag,
        sizeBytes: bytes.length,
      ),
      bytes,
    );
  }

  @override
  Future<SyncTransportResult> syncEntry(
    PortfolioFileEntry entry, {
    String? localMd5,
    Uint8List? localBytes,
    bool forceOverwriteRemote = false,
  }) async {
    final creds = await vault.readWebDavCredentials();
    if (creds == null) {
      return const SyncTransportResult(
        kind: SyncTransportKind.webDav,
        status: SyncStatus.notConnected,
        message: 'WebDAV is not configured.',
      );
    }
    var effectiveEntry = entry;
    var targetHref = resolveTargetHref(effectiveEntry);
    try {
      final Uint8List bytes;
      final String computedMd5;
      if (localBytes != null) {
        bytes = localBytes;
        computedMd5 = localMd5 ?? md5.convert(bytes).toString();
      } else if (storage != null) {
        final (freshEntry, diskBytes, diskMd5) = await storage!.readLatestEntryAndBytesMd5(entry);
        effectiveEntry = freshEntry;
        targetHref = resolveTargetHref(effectiveEntry);
        bytes = diskBytes;
        computedMd5 = localMd5 ?? diskMd5;
      } else {
        bytes = await File(effectiveEntry.localPath).readAsBytes();
        computedMd5 = localMd5 ?? md5.convert(bytes).toString();
      }

      String displayTarget;
      try {
        displayTarget = Uri.decodeComponent(targetHref);
      } catch (_) {
        displayTarget = targetHref;
      }

      final isLinked = effectiveEntry.webdavHref != null;
      final baselineMd5 = effectiveEntry.webdavLastSyncedMd5;
      final localChanged = baselineMd5 == null || computedMd5 != baselineMd5;
      String? uploadExpectedEtag = forceOverwriteRemote ? null : effectiveEntry.webdavEtag;

      if (isLinked && !forceOverwriteRemote) {
        final baselineEtag = effectiveEntry.webdavEtag?.trim();
        final hasBaselineEtag = baselineEtag != null && baselineEtag.isNotEmpty;

        if (!localChanged) {
          final probe = await webDav.probeRemoteFile(
            baseUrl: creds.$1,
            fileHrefOrName: targetHref,
            username: creds.$2,
            password: creds.$3,
          );
          if (probe.exists) {
            if (hasBaselineEtag && probe.etag != null) {
              if (WebDavSyncService.etagsMatchWeak(probe.etag!, baselineEtag)) {
                return SyncTransportResult(
                  kind: SyncTransportKind.webDav,
                  status: SyncStatus.upToDate,
                  message: currentAppL10n.dataDriveUpToDate,
                  remoteId: targetHref,
                  versionTag: probe.etag,
                );
              }
              // Remote ETag changed while local has no unsynced changes -> download newer remote!
              final (remoteBytes, dlEtag) = await webDav.downloadFile(
                baseUrl: creds.$1,
                fileHrefOrName: targetHref,
                username: creds.$2,
                password: creds.$3,
              );
              final effectiveEtag = dlEtag ?? probe.etag;
              if (md5.convert(remoteBytes).toString() == computedMd5) {
                return SyncTransportResult(
                  kind: SyncTransportKind.webDav,
                  status: SyncStatus.upToDate,
                  message: currentAppL10n.dataDriveUpToDate,
                  remoteId: targetHref,
                  versionTag: effectiveEtag,
                );
              }
              return SyncTransportResult(
                kind: SyncTransportKind.webDav,
                status: SyncStatus.downloaded,
                message: currentAppL10n.setWebDavReloadedSnack,
                remoteId: targetHref,
                versionTag: effectiveEtag,
                downloadedBytes: remoteBytes,
              );
            }
            if (hasBaselineEtag && probe.etag == null) {
              // Server omitted ETag on HEAD despite having a baseline ETag -> fail closed!
              return SyncTransportResult(
                kind: SyncTransportKind.webDav,
                status: SyncStatus.conflict,
                message:
                    '${currentAppL10n.setWebDavConflictTitle}: remote ETag could not be verified before sync.',
                remoteId: targetHref,
              );
            }
            // Linked without baseline ETag (e.g., Synology/Nginx/Apache omitted ETag or
            // transient post-PUT HEAD failure): inspect remote via GET and compare content MD5.
            final (remoteBytes, dlEtag) = await webDav.downloadFile(
              baseUrl: creds.$1,
              fileHrefOrName: targetHref,
              username: creds.$2,
              password: creds.$3,
            );
            final effectiveEtag = dlEtag ?? probe.etag;
            if (md5.convert(remoteBytes).toString() == computedMd5) {
              return SyncTransportResult(
                kind: SyncTransportKind.webDav,
                status: SyncStatus.upToDate,
                message: currentAppL10n.dataDriveUpToDate,
                remoteId: targetHref,
                versionTag: effectiveEtag,
              );
            }
            if (computedMd5 == baselineMd5) {
              return SyncTransportResult(
                kind: SyncTransportKind.webDav,
                status: SyncStatus.downloaded,
                message: currentAppL10n.setWebDavReloadedSnack,
                remoteId: targetHref,
                versionTag: effectiveEtag,
                downloadedBytes: remoteBytes,
              );
            }
            return SyncTransportResult(
              kind: SyncTransportKind.webDav,
              status: SyncStatus.conflict,
              message:
                  '${currentAppL10n.setWebDavConflictTitle}: remote file differs without a verifiable ETag.',
              remoteId: targetHref,
            );
          }
          // HEAD returned 404/410: fall through to conditional PUT ONLY for strong ETag
          // (If-Match, which RFC 9110 rejects with 412 if absent); because `!localChanged`
          // guarantees `baselineMd5 != null`, both weak ETag and missing-ETag MUST fail
          // closed so a remotely deleted file is never resurrected via If-None-Match: *.
          if (!hasBaselineEtag || !WebDavSyncService.isStrongEtag(baselineEtag)) {
            return SyncTransportResult(
              kind: SyncTransportKind.webDav,
              status: SyncStatus.conflict,
              message:
                  '${currentAppL10n.setWebDavConflictTitle}: remote file was deleted or moved by another device.',
              remoteId: targetHref,
            );
          }
        } else if (!hasBaselineEtag) {
          // Local has unsynced edits on a linked WebDAV file with NO baseline ETag:
          // probe remote first so we never resurrect a deleted file or blindly overwrite.
          final probe = await webDav.probeRemoteFile(
            baseUrl: creds.$1,
            fileHrefOrName: targetHref,
            username: creds.$2,
            password: creds.$3,
          );
          if (!probe.exists) {
            if (baselineMd5 != null) {
              return SyncTransportResult(
                kind: SyncTransportKind.webDav,
                status: SyncStatus.conflict,
                message:
                    '${currentAppL10n.setWebDavConflictTitle}: remote file was deleted or moved by another device.',
                remoteId: targetHref,
              );
            }
          } else if (baselineMd5 == null) {
            return SyncTransportResult(
              kind: SyncTransportKind.webDav,
              status: SyncStatus.conflict,
              message:
                  '${currentAppL10n.setWebDavConflictTitle}: server provided no baseline ETag; confirm overwrite or reload the remote version.',
              remoteId: targetHref,
            );
          } else {
            // Reconcile missing baseline ETag (e.g. after a transient post-PUT HEAD failure):
            // verify the remote content still matches `baselineMd5` and recover a live ETag
            // so the conditional PUT succeeds cleanly without a permanent conflict loop.
            final (remoteBytes, dlEtag) = await webDav.downloadFile(
              baseUrl: creds.$1,
              fileHrefOrName: targetHref,
              username: creds.$2,
              password: creds.$3,
            );
            final effectiveEtag = (dlEtag ?? probe.etag)?.trim();
            final remoteMd5 = md5.convert(remoteBytes).toString();
            if (remoteMd5 == computedMd5) {
              return SyncTransportResult(
                kind: SyncTransportKind.webDav,
                status: SyncStatus.upToDate,
                message: currentAppL10n.dataDriveUpToDate,
                remoteId: targetHref,
                versionTag: (effectiveEtag != null && effectiveEtag.isNotEmpty)
                    ? effectiveEtag
                    : null,
              );
            }
            if (remoteMd5 == baselineMd5 &&
                effectiveEtag != null &&
                effectiveEtag.isNotEmpty) {
              uploadExpectedEtag = effectiveEtag;
            } else {
              return SyncTransportResult(
                kind: SyncTransportKind.webDav,
                status: SyncStatus.conflict,
                message: remoteMd5 != baselineMd5
                    ? '${currentAppL10n.setWebDavConflictTitle}: remote file was modified by another device.'
                    : '${currentAppL10n.setWebDavConflictTitle}: server provided no baseline ETag; confirm overwrite or reload the remote version.',
                remoteId: targetHref,
              );
            }
          }
        }
      }

      final newEtag = await webDav.uploadFile(
        baseUrl: creds.$1,
        fileName: targetHref,
        bytes: bytes,
        username: creds.$2,
        password: creds.$3,
        expectedEtag: uploadExpectedEtag,
        forceOverwrite: forceOverwriteRemote,
      );
      return SyncTransportResult(
        kind: SyncTransportKind.webDav,
        status: SyncStatus.uploaded,
        message: currentAppL10n.setWebDavUploadSuccessSnack(displayTarget),
        remoteId: targetHref,
        versionTag: newEtag,
      );
    } on WebDavConflictException catch (e) {
      return SyncTransportResult(
        kind: SyncTransportKind.webDav,
        status: SyncStatus.conflict,
        message: e.message,
        remoteId: targetHref,
      );
    } catch (e) {
      return SyncTransportResult(
        kind: SyncTransportKind.webDav,
        status: SyncStatus.error,
        message: currentAppL10n.setWebDavErrorSnack('$e'),
        remoteId: targetHref,
      );
    }
  }
}
