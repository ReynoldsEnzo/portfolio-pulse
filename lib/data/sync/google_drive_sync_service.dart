import 'dart:io';
import 'dart:typed_data';
import 'package:portfolio_pulse_drive_sync/portfolio_pulse_drive_sync.dart';
import '../../core/l10n/l10n_ext.dart';
import '../storage/portfolio_storage.dart';

export 'package:portfolio_pulse_drive_sync/portfolio_pulse_drive_sync.dart'
    show DriveAccount, DriveApiSession, DriveFileSummary, GoogleDriveTransport, kGoogleDriveSupportedBuild;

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

  SyncResult({
    required this.status,
    required this.message,
    this.remoteInfo,
    this.downloadedBytes,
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

  GoogleDriveSyncService({GoogleDriveTransport? transport})
      : _transport = transport ?? GoogleDriveTransport();

  DriveAccount? get currentUser => _transport.currentUser;
  bool get isSignedIn => _transport.isSignedIn;
  bool get isPlatformSupported => _transport.isPlatformSupported;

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

  /// Smart bidirectional sync with MD5/modifiedTime conflict detection.
  Future<SyncResult> syncEntry(
    PortfolioFileEntry entry, {
    required String localMd5,
    bool forceOverwriteRemote = false,
  }) async {
    if (!isPlatformSupported) {
      return SyncResult(
        status: SyncStatus.notConnected,
        message: kGoogleDriveSupportedBuild
            ? 'Google Sign-In natif est disponible sur Android & iOS (utilisez l\'import/export local sur Linux).'
            : 'Google Drive sync is disabled in FOSS builds.',
      );
    }

    final l10n = currentAppL10n;
    final session = await _transport.openSession();
    if (session == null) {
      return SyncResult(
        status: SyncStatus.notConnected,
        message: l10n.dataDrivePleaseSignIn,
      );
    }
    try {
      final localBytes = await File(entry.localPath).readAsBytes();

      // Case 1: New file never uploaded to Drive -> upload & link (avoid double .portfolio.portfolio)
      if (entry.driveFileId == null) {
        final targetName = entry.name.toLowerCase().endsWith('.portfolio') ||
                entry.name.toLowerCase().endsWith('.xml')
            ? entry.name
            : '${entry.name}.portfolio';
        final created = await session.uploadNewFile(targetName, localBytes);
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

      final remoteChanged =
          entry.lastSyncedMd5 != null && remoteSummary.md5Checksum != entry.lastSyncedMd5;
      final localChanged = entry.hasUnsyncedChanges ||
          (entry.lastSyncedMd5 != null && localMd5 != entry.lastSyncedMd5);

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

      // Upload local version to existing Drive file
      final updated = await session.updateExistingFile(entry.driveFileId!, localBytes);
      return SyncResult(
        status: SyncStatus.uploaded,
        message: l10n.dataDriveChangesSaved,
        remoteInfo: updated,
      );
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
