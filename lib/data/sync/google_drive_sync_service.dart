import 'dart:io';
import 'dart:typed_data';
import 'package:portfolio_pulse_drive_sync/portfolio_pulse_drive_sync.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/security/native_bridge.dart';
import '../../domain/models/portfolio_models.dart';
import '../storage/portfolio_storage.dart';

export 'package:portfolio_pulse_drive_sync/portfolio_pulse_drive_sync.dart'
    show
        DriveAccount,
        DriveApiSession,
        DriveFileNotFoundException,
        DriveFileSummary,
        DrivePreconditionFailedException,
        GoogleDriveTransport,
        kGoogleDriveSupportedBuild;

enum SyncStatus {
  upToDate,
  uploaded,
  downloaded,
  conflict,
  notConnected,
  error,
}

class SyncResult {
  final SyncStatus status;
  final String message;
  final DriveFileSummary? remoteInfo;
  final Uint8List? downloadedBytes;
  final bool requiresPassword;

  SyncResult({
    required this.status,
    required this.message,
    this.remoteInfo,
    this.downloadedBytes,
    this.requiresPassword = false,
  });
}

/// Google Drive v3 synchronization service with MD5 & modifiedTime conflict detection.
///
/// The actual Google Sign-In / Drive v3 API transport is provided by the
/// `portfolio_pulse_drive_sync` package, which is swapped to the zero-dependency
/// `portfolio_pulse_drive_sync_foss` stub via `pubspec_overrides.foss.yaml` for
/// F-Droid / FOSS builds.
class GoogleDriveSyncService {
  static const int maxDownloadBytes = GoogleDriveTransport.maxDownloadBytes;

  final GoogleDriveTransport _transport;

  GoogleDriveSyncService({
    GoogleDriveTransport? transport,
    PlatformBridge? platformBridge,
  }) : _transport = transport ??
            GoogleDriveTransport(
              iosConfigurationChecker:
                  (platformBridge ?? NativeBridge.bridge).isIosGoogleSignInConfigured,
            );

  DriveAccount? get currentUser => _transport.currentUser;
  bool get isSignedIn => _transport.isSignedIn;
  bool get isPlatformSupported => _transport.isPlatformSupported;

  /// Verifies that platform OAuth config (including iOS `GIDClientID` &
  /// `CFBundleURLTypes`) is ready before attempting Google Sign-In.
  Future<bool> isConfigurationReady() => _transport.isConfigurationReady();

  Future<DriveAccount?> signIn({bool silent = false}) => _transport.signIn(silent: silent);

  Future<void> signOut() => _transport.signOut();

  /// Lists all `.portfolio` and `.xml` files stored on the user's Google Drive.
  Future<List<DriveFileSummary>> listPortfolioFiles() async {
    final session = await _transport.openSession();
    if (session == null) return [];
    try {
      return await session.listPortfolioFiles();
    } finally {
      session.close();
    }
  }

  Future<(DriveFileSummary, Uint8List)> downloadFile(String fileId) async {
    final session = await _transport.openSession();
    if (session == null) {
      throw StateError('Not connected to Google Drive');
    }
    try {
      return await session.downloadFile(fileId, maxBytes: maxDownloadBytes);
    } finally {
      session.close();
    }
  }

  /// Smart bidirectional sync with MD5/modifiedTime conflict detection and HTTP If-Match.
  Future<SyncResult> syncEntry(
    PortfolioFileEntry entry, {
    required String localMd5,
    Uint8List? localBytes,
    bool forceOverwriteRemote = false,
  }) async {
    final l10n = currentAppL10n;
    if (!isPlatformSupported) {
      return SyncResult(
        status: SyncStatus.notConnected,
        message: kGoogleDriveSupportedBuild
            ? l10n.setDrivePlatformOnlySnack
            : l10n.dataDriveDisabledInFoss,
      );
    }

    if (!await isConfigurationReady()) {
      return SyncResult(
        status: SyncStatus.notConnected,
        message: l10n.dataDriveIosNotConfigured,
      );
    }

    final session = await _transport.openSession();
    if (session == null) {
      return SyncResult(
        status: SyncStatus.notConnected,
        message: l10n.dataDrivePleaseSignIn,
      );
    }
    try {
      final bytesToSync = localBytes ?? await File(entry.localPath).readAsBytes();

      // Case 1: New file never uploaded to Drive -> upload & link (preserve .xml for XML portfolios)
      if (entry.driveFileId == null) {
        final trimmedName = entry.name.trim();
        final lowerName = trimmedName.toLowerCase();
        final isXml = entry.format == PortfolioFileFormat.xml;
        final String targetName;
        if (isXml) {
          if (lowerName.endsWith('.xml')) {
            targetName = trimmedName;
          } else {
            final stem = trimmedName.replaceAll(
              RegExp(r'\.portfolio$', caseSensitive: false),
              '',
            );
            targetName = '${stem.isEmpty ? 'portfolio' : stem}.xml';
          }
        } else {
          if (lowerName.endsWith('.portfolio')) {
            targetName = trimmedName;
          } else {
            final stem = trimmedName.replaceAll(
              RegExp(r'\.xml$', caseSensitive: false),
              '',
            );
            targetName = '${stem.isEmpty ? 'portfolio' : stem}.portfolio';
          }
        }
        final created = await session.uploadNewFile(targetName, bytesToSync);
        return SyncResult(
          status: SyncStatus.uploaded,
          message: l10n.dataDriveUploadedFile(created.name),
          remoteInfo: created,
        );
      }

      // Case 2: Linked file -> fetch remote metadata first
      final remoteSummary = await session.getFileMetadata(
        entry.driveFileId!,
        fallbackName: entry.name,
      );

      final remoteMd5 = remoteSummary.md5Checksum;
      final baselineMd5 = entry.driveLastSyncedMd5;
      final remoteMod = remoteSummary.modifiedTime;
      final baselineMod = entry.lastSyncedRemoteModified;

      // Exact content hash match -> already up-to-date regardless of missing baseline metadata.
      if (remoteMd5 != null && remoteMd5 == localMd5) {
        return SyncResult(
          status: SyncStatus.upToDate,
          message: l10n.dataDriveUpToDate,
          remoteInfo: remoteSummary,
        );
      }

      late final bool remoteChanged;
      late final bool localChanged;

      if (baselineMd5 != null && remoteMd5 != null) {
        remoteChanged = remoteMd5 != baselineMd5;
        localChanged = localMd5 != baselineMd5;
      } else if (baselineMd5 != null && baselineMod != null && remoteMod != null) {
        // Remote omitted md5Checksum, so we cannot cryptographically verify remote
        // content against baselineMd5. Only trust a strictly newer timestamp when
        // local is unchanged, or an identical timestamp when local is unchanged;
        // fail-closed as conflict on backward timestamps (possible rollback) or
        // local modifications (possible same-timestamp remote edit).
        final localHasChanged = localMd5 != baselineMd5;
        if (remoteMod.isAfter(baselineMod)) {
          remoteChanged = true;
          localChanged = localHasChanged;
        } else if (remoteMod.isBefore(baselineMod) || localHasChanged) {
          remoteChanged = true;
          localChanged = true;
        } else {
          remoteChanged = false;
          localChanged = false;
        }
      } else {
        // Missing Drive baseline MD5 or missing both remote MD5 and modifiedTime baseline:
        // cannot safely assume either side is unchanged -> fail-closed as conflict
        // unless forceOverwriteRemote is explicitly requested.
        remoteChanged = true;
        localChanged = true;
      }

      if (!remoteChanged && !localChanged) {
        return SyncResult(
          status: SyncStatus.upToDate,
          message: l10n.dataDriveUpToDate,
          remoteInfo: remoteSummary,
        );
      }

      if (remoteChanged && localChanged && !forceOverwriteRemote) {
        return SyncResult(
          status: SyncStatus.conflict,
          message: l10n.dataDriveConflictDetected,
          remoteInfo: remoteSummary,
        );
      }

      try {
        if (remoteChanged && !localChanged) {
          final (summary, bytes) = await session.downloadFile(
            entry.driveFileId!,
            maxBytes: maxDownloadBytes,
          );
          return SyncResult(
            status: SyncStatus.downloaded,
            message: l10n.dataDriveDownloadedNewer,
            remoteInfo: summary,
            downloadedBytes: bytes,
          );
        }

        // Upload local version to existing Drive file with conditional precondition
        final updated = await session.updateExistingFile(
          entry.driveFileId!,
          bytesToSync,
          ifMatchEtag: forceOverwriteRemote ? null : remoteSummary.etag,
          expectedMd5: forceOverwriteRemote ? null : remoteSummary.md5Checksum,
          expectedVersion: forceOverwriteRemote ? null : remoteSummary.version,
        );
        return SyncResult(
          status: SyncStatus.uploaded,
          message: l10n.dataDriveChangesSaved,
          remoteInfo: updated,
        );
      } on DrivePreconditionFailedException {
        DriveFileSummary? latestRemote = remoteSummary;
        try {
          latestRemote = await session.getFileMetadata(
            entry.driveFileId!,
            fallbackName: entry.name,
          );
        } catch (_) {}
        return SyncResult(
          status: SyncStatus.conflict,
          message: l10n.dataDriveConflictDetected,
          remoteInfo: latestRemote,
        );
      }
    } finally {
      session.close();
    }
  }

  Future<DriveFileSummary> saveAsNewCopyOnDrive(String name, Uint8List bytes) async {
    final session = await _transport.openSession();
    if (session == null) throw StateError('Not signed in');
    try {
      return await session.uploadNewFile(name, bytes);
    } finally {
      session.close();
    }
  }
}
