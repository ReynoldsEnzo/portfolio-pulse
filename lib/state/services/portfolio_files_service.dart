import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import '../../core/l10n/l10n_ext.dart';
import '../../core/logging/app_logger.dart';
import '../../core/security/background_alerts_scheduler.dart';
import '../../core/security/biometric_lock_service.dart';
import '../../core/security/secure_vault_service.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/portfolio_crypto.dart';
import '../providers/portfolio_controller.dart';

/// Thrown when an operation on an encrypted portfolio (decrypting or
/// re-encrypting) is attempted without an explicit verified [PortfolioReauthProof].
class ReauthenticationRequiredException implements Exception {
  final String message;

  const ReauthenticationRequiredException(this.message);

  @override
  String toString() => message;
}

/// Unforgeable proof token issued exclusively by [PortfolioFilesService] after
/// verifying the user's current password or biometrics against the active
/// encrypted portfolio entry and epoch.
class PortfolioReauthProof {
  final String entryId;
  final int epoch;

  const PortfolioReauthProof._({
    required this.entryId,
    required this.epoch,
  });
}

Future<bool> _verifyEncryptedPortfolioPasswordInIsolate(
  Uint8List fileBytes,
  String password,
) async {
  try {
    await Isolate.run(
      () => PortfolioCrypto.decryptPortfolioBytes(
        encryptedBytes: fileBytes,
        password: password,
      ),
    );
    return true;
  } catch (_) {
    return false;
  }
}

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
    try {
      await BackgroundAlertsScheduler.removeRulesForPortfolio(
        entry.id,
        vault: vault,
        preferences: _controller.preferences,
      );
    } catch (e) {
      AppLogger.warn('BackgroundAlerts', 'Failed to prune price alerts for removed portfolio', e);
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
      final activeClient = _controller.currentState.client;
      if (activeClient != null) {
        unawaited(
          _controller.homeWidget.syncBackgroundAlerts(
            activeClient,
            portfolioEntryId: _controller.currentState.activeEntry?.id,
          ),
        );
      }
    }
  }

  /// Verifies [currentPassword] against the active encrypted portfolio (Keystore,
  /// active session password, or on-disk ciphertext) and issues a session-bound
  /// [PortfolioReauthProof] required by [convertActivePortfolioFormat].
  Future<PortfolioReauthProof> verifyCurrentPasswordForReauth(
    String currentPassword,
  ) async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null || _controller.currentState.client == null) {
      throw StateError('No active unlocked portfolio to verify.');
    }
    if (currentPassword.isEmpty) {
      throw const IncorrectPortfolioPasswordException();
    }
    final epoch = _controller.portfolioEpoch;
    final entryId = entry.id;

    String? stored;
    try {
      stored = await vault.readPortfolioPassword(entryId);
    } catch (e) {
      AppLogger.warn('SecureVault', 'Failed to read stored password during re-auth', e);
    }
    final inMemory = _controller.activePassword;
    final expected = (stored != null && stored.isNotEmpty)
        ? stored
        : ((inMemory != null && inMemory.isNotEmpty) ? inMemory : null);

    bool verified = false;
    if (expected != null) {
      verified = currentPassword == expected;
    } else if (entry.format.isEncrypted) {
      try {
        final bytes = await File(entry.localPath).readAsBytes();
        verified = await _verifyEncryptedPortfolioPasswordInIsolate(bytes, currentPassword);
      } catch (_) {
        verified = false;
      }
    }
    if (!verified) {
      throw const IncorrectPortfolioPasswordException();
    }
    if (!_controller.isSameSession(epoch, entryId)) {
      throw const ReauthenticationRequiredException(
        'Active portfolio changed during re-authentication.',
      );
    }
    return PortfolioReauthProof._(entryId: entryId, epoch: epoch);
  }

  /// Verifies user biometrics via [biometricService] and issues a session-bound
  /// [PortfolioReauthProof] required by [convertActivePortfolioFormat].
  Future<PortfolioReauthProof> verifyBiometricForReauth(
    BiometricLockService biometricService, {
    required String reason,
    bool biometricOnly = false,
  }) async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null || _controller.currentState.client == null) {
      throw StateError('No active unlocked portfolio to verify.');
    }
    final epoch = _controller.portfolioEpoch;
    final entryId = entry.id;
    final ok = await biometricService.authenticate(
      reason: reason,
      biometricOnly: biometricOnly,
    );
    if (!ok) {
      throw const ReauthenticationRequiredException('Biometric verification failed or cancelled.');
    }
    if (!_controller.isSameSession(epoch, entryId)) {
      throw const ReauthenticationRequiredException(
        'Active portfolio changed during re-authentication.',
      );
    }
    return PortfolioReauthProof._(entryId: entryId, epoch: epoch);
  }

  Future<void> convertActivePortfolioFormat({
    required PortfolioFileFormat targetFormat,
    String? password,
    bool allowLossyCrossFormatConversion = false,
    PortfolioReauthProof? reauthProof,
  }) async {
    final initialClient = _controller.currentState.client;
    final initialEntry = _controller.currentState.activeEntry;
    if (initialClient == null || initialEntry == null) {
      throw StateError('Cannot convert portfolio format while portfolio is locked or unloaded.');
    }
    final epoch = _controller.portfolioEpoch;
    final entryId = initialEntry.id;

    if (initialEntry.format.isEncrypted &&
        (reauthProof == null ||
            reauthProof.entryId != entryId ||
            reauthProof.epoch != epoch)) {
      throw const ReauthenticationRequiredException(
        'Re-authentication proof is required before decrypting or re-encrypting an encrypted portfolio.',
      );
    }

    if (targetFormat.isEncrypted && (password == null || password.isEmpty)) {
      throw ArgumentError('Password required for AES-256 encryption');
    }

    final targetPassword = targetFormat.isEncrypted ? password : null;
    final writeCachedQuotes = await _controller.shouldPersistQuotesToFile();

    // Run the entire format conversion, Keystore sync, and activePassword/state
    // commit inside a single actor turn so no concurrent edit can ever encrypt
    // with a stale password or race with the file extension rename.
    await _controller.runActorCommandIfCurrent(
      (ctx) async {
        final client = ctx.client;
        final entry = ctx.activeEntry;
        if (client == null || entry == null || !identical(client, initialClient)) return;

        if (entry.format.isEncrypted &&
            (reauthProof == null ||
                reauthProof.entryId != entry.id ||
                reauthProof.epoch != ctx.epoch)) {
          throw const ReauthenticationRequiredException(
            'Re-authentication proof is required before decrypting or re-encrypting an encrypted portfolio.',
          );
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

        final PortfolioFileEntry saved;
        try {
          saved = await storage.convertEntryFormat(
            entry,
            client,
            targetFormat: targetFormat,
            password: targetPassword,
            includeCachedQuotes: writeCachedQuotes,
          );
        } on SafConflictException catch (e) {
          AppLogger.warn(
            'SAF',
            'External modification conflict detected during format conversion',
            e,
          );
          if (ctx.isSameSession(epoch, entryId)) {
            ctx.updateState(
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
        if (!ctx.isSameSession(epoch, entryId)) {
          ctx.updateState((s) => s.copyWith(entries: entries));
          return;
        }
        ctx.setActivePassword(targetPassword);
        ctx.updateState(
          (s) => s.copyWith(
            activeEntry: saved,
            entries: entries,
            clearSafConflict: true,
            clearError: true,
            revision: s.revision + 1,
          ),
        );
      },
      expectedEpoch: epoch,
      expectedEntryId: entryId,
      trackAsLocalMutation: true,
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

  Future<File?> createManualSnapshot() async {
    final entry = _controller.currentState.activeEntry;
    if (entry == null) return null;
    return storage.createManualBackup(entry);
  }

  Future<void> restoreSnapshot(File backupFile, {String? password}) async {
    final initialEntry = _controller.currentState.activeEntry;
    if (initialEntry == null) return;
    final startEpoch = _controller.portfolioEpoch;
    final entryId = initialEntry.id;

    // Run snapshot restore inside the single-writer actor so it serializes
    // against in-flight saves/syncs and atomically bumps epoch on success
    // (rejecting any older queued edits) while leaving epoch intact on error.
    await _controller.runActorCommandIfCurrent(
      (ctx) async {
        final entry = ctx.activeEntry;
        if (entry == null) return;
        final pwd = password ??
            ctx.activePassword ??
            (entry.format.isEncrypted ? await vault.readPortfolioPassword(entry.id) : null);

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
        if (!ctx.isSameSession(startEpoch, entryId)) return;
        ctx.replaceSession(
          client: decoded.client,
          entry: updated,
          entries: entries,
          activePassword: nextActivePwd,
          updatePassword: true,
          bumpEpoch: true,
        );
      },
      expectedEpoch: startEpoch,
      expectedEntryId: entryId,
    );
  }
}
