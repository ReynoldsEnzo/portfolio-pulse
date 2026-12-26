import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:typed_data';
import '../../core/l10n/l10n_ext.dart';
import '../../core/logging/app_logger.dart';
import '../../core/security/secure_vault_service.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../domain/models/portfolio_models.dart';
import '../providers/portfolio_controller.dart';

/// Immutable metadata for a local `.bak` snapshot file loaded asynchronously off the UI thread.
class SnapshotFileInfo {
  final File file;
  final int sizeBytes;
  final DateTime modified;

  const SnapshotFileInfo({
    required this.file,
    required this.sizeBytes,
    required this.modified,
  });
}

/// Dedicated service for `.portfolio` file lifecycle (import, create, rename,
/// delete, format conversion) and local `.bak` snapshot backup/restore.
class PortfolioFilesService {
  final PortfolioController _controller;
  final PortfolioStorageRepository storage;
  final SecureVaultService vault;

  PortfolioFilesService(
    this._controller, {
    PortfolioStorageRepository? storage,
    SecureVaultService? vault,
  })  : storage = storage ?? _controller.storage,
        vault = vault ?? _controller.vault;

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
    final epoch = _controller.beginEpoch();
    _controller.updateState(
      (s) => s.copyWith(isLoading: true, isUpdatingQuotes: false, isSyncing: false, clearError: true),
    );
    try {
      final (entry, client) = await storage.importBytes(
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
        await vault.savePortfolioPassword(entry.id, password);
      }
      final entries = await storage.listEntries();
      if (epoch != _controller.portfolioEpoch) {
        _controller.updateState((s) => s.copyWith(entries: entries));
        return;
      }
      _controller.applyLoadedSession(
        client: client,
        entry: entry,
        entries: entries,
        activePassword: entry.format.isEncrypted ? password : null,
        updatePassword: true,
      );
    } catch (e) {
      if (epoch == _controller.portfolioEpoch) {
        _controller.updateState(
          (s) => s.copyWith(isLoading: false, errorMessage: currentAppL10n.ctrlImportError('$e')),
        );
      }
      rethrow;
    }
  }

  Future<void> _activateCreatedPortfolio(
    Future<(PortfolioFileEntry, PortfolioClient)> Function() creator,
  ) async {
    final epoch = _controller.beginEpoch();
    final (entry, client) = await creator();
    final entries = await storage.listEntries();
    if (epoch != _controller.portfolioEpoch) {
      _controller.updateState((s) => s.copyWith(entries: entries));
      return;
    }
    _controller.applyLoadedSession(
      client: client,
      entry: entry,
      entries: entries,
      activePassword: null,
      updatePassword: true,
    );
  }

  Future<void> createBlankPortfolio(String name, String baseCurrency) =>
      _activateCreatedPortfolio(() => storage.createBlankPortfolio(name, baseCurrency: baseCurrency));

  Future<void> loadNewDemoPortfolio() => _activateCreatedPortfolio(storage.createDemoPortfolio);

  Future<void> renamePortfolioFile(PortfolioFileEntry entry, String newName) async {
    final updated = await storage.renameEntry(entry, newName);
    final entries = await storage.listEntries();
    final isActive = _controller.currentState.activeEntry?.id == entry.id;
    _controller.updateState(
      (s) => s.copyWith(
        activeEntry: isActive ? updated : s.activeEntry,
        entries: entries,
      ),
    );
    if (isActive && _controller.currentState.client != null) {
      unawaited(_controller.refreshHomeWidgetNow());
    }
  }

  Future<void> deletePortfolioFile(PortfolioFileEntry entry) async {
    final wasActive = _controller.currentState.activeEntry?.id == entry.id;
    final deleteEpoch = wasActive ? _controller.beginEpoch() : _controller.portfolioEpoch;
    if (wasActive) {
      _controller.setActivePassword(null);
      await _controller.homeWidget.clearWidgetAndAlerts();
    }
    await storage.deleteEntry(entry);
    try {
      await vault.deletePortfolioPassword(entry.id);
    } catch (e) {
      AppLogger.error('SecureVault', 'Failed to delete password for removed portfolio', e);
    }
    final remaining = await storage.listEntries();
    if (remaining.isEmpty) {
      await loadNewDemoPortfolio();
      return;
    }
    final stillNeedsSwitch = (wasActive && _controller.portfolioEpoch == deleteEpoch) ||
        (_controller.currentState.activeEntry?.id == entry.id &&
            !_controller.currentState.isLoading);
    if (stillNeedsSwitch) {
      await _controller.switchPortfolio(remaining.first);
    } else {
      _controller.updateState((s) => s.copyWith(entries: remaining));
    }
  }

  Future<void> convertActivePortfolioFormat({
    required PortfolioFileFormat targetFormat,
    String? password,
    bool allowLossyCrossFormatConversion = false,
  }) async {
    final client = _controller.currentState.client;
    final entry = _controller.currentState.activeEntry;
    if (client == null || entry == null) {
      throw StateError('Cannot convert portfolio format while portfolio is locked or unloaded.');
    }
    final epoch = _controller.portfolioEpoch;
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
    final writeCachedQuotes = await _controller.shouldPersistQuotesToFile();
    if (!_controller.isSameSession(epoch, entryId)) return;

    final PortfolioFileEntry saved;
    try {
      saved = await _controller.runSerializedMutation(
        () => storage.convertEntryFormat(
          entry,
          client,
          targetFormat: targetFormat,
          password: targetPassword,
          includeCachedQuotes: writeCachedQuotes,
        ),
      );
    } on SafConflictException catch (e) {
      AppLogger.warn('SAF', 'External modification conflict detected during format conversion', e);
      if (_controller.isSameSession(epoch, entryId)) {
        _controller.updateState(
          (s) => s.copyWith(pendingSafConflict: e.message, revision: s.revision + 1),
        );
      }
      rethrow;
    }

    try {
      if (targetFormat.isEncrypted) {
        await vault.savePortfolioPassword(saved.id, targetPassword!);
      } else {
        await vault.deletePortfolioPassword(saved.id);
      }
    } catch (e) {
      AppLogger.error('SecureVault', 'Failed to sync Keystore after format conversion', e);
    }

    final entries = await storage.listEntries();
    if (!_controller.isSameSession(epoch, entryId)) {
      _controller.updateState((s) => s.copyWith(entries: entries));
      return;
    }
    _controller.setActivePassword(targetPassword);
    _controller.updateState(
      (s) => s.copyWith(
        activeEntry: saved,
        entries: entries,
        clearSafConflict: true,
        clearError: true,
        revision: s.revision + 1,
      ),
    );
  }

  Future<List<File>> listSnapshotsForActive() async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null) return const [];
    return storage.listBackupsFor(entry.id);
  }

  /// Lists local `.bak` snapshots along with asynchronously resolved size & timestamp
  /// metadata so UI `build()` methods never perform synchronous filesystem `statSync()` I/O.
  Future<List<SnapshotFileInfo>> listSnapshotInfosForActive() async {
    final files = await listSnapshotsForActive();
    if (files.isEmpty) return const [];
    final resolved = await Future.wait(
      files.map((file) async {
        try {
          final stat = await file.stat();
          if (stat.type == FileSystemEntityType.notFound) return null;
          return SnapshotFileInfo(
            file: file,
            sizeBytes: stat.size,
            modified: stat.modified,
          );
        } catch (_) {
          return null;
        }
      }),
    );
    return resolved.whereType<SnapshotFileInfo>().toList();
  }

  Future<void> createManualSnapshot() async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null) return;
    await storage.createManualBackup(entry);
  }

  Future<void> restoreSnapshot(File backupFile, {String? password}) async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null) return;
    final startEpoch = _controller.portfolioEpoch;
    final entryId = entry.id;
    final pwd = password ??
        _controller.activePassword ??
        (entry.format.isEncrypted ? await vault.readPortfolioPassword(entry.id) : null);

    // Decode & restore BEFORE advancing _portfolioEpoch so a failed restore (wrong
    // password, corrupt snapshot, SAF conflict) never invalidates the active session.
    final (updated, decoded) = await storage.restoreBackup(entry, backupFile, password: pwd);
    String? nextActivePwd;
    if (pwd != null && decoded.format.isEncrypted) {
      nextActivePwd = pwd;
      await vault.savePortfolioPassword(updated.id, pwd);
    } else if (!decoded.format.isEncrypted) {
      nextActivePwd = null;
      try {
        await vault.deletePortfolioPassword(updated.id);
      } catch (e) {
        AppLogger.warn(
          'SecureVault',
          'Failed to clear stale password after decrypted snapshot restore',
          e,
        );
      }
    }

    final entries = await storage.listEntries();
    if (!_controller.isSameSession(startEpoch, entryId)) return;
    _controller.beginEpoch();
    _controller.applyLoadedSession(
      client: decoded.client,
      entry: updated,
      entries: entries,
      activePassword: nextActivePwd,
      updatePassword: true,
    );
  }
}
