import 'dart:io';
import 'dart:isolate';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/logging/app_logger.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../data/sync/google_drive_sync_service.dart';
import '../../data/update/github_update_service.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/portfolio_crypto.dart';
import '../../domain/parser/portfolio_xml_codec.dart';
import '../../state/portfolio_providers.dart';

part 'widgets/settings_dialogs.dart';
part 'widgets/settings_sync_actions.dart';

/// Top-level Isolate runner with zero lexical `this` capture to verify an AES-256
/// portfolio password directly against the encrypted file bytes off the UI thread.
Future<bool> _verifyEncryptedBytesPasswordInIsolate(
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

class SettingsAndSyncScreen extends ConsumerStatefulWidget {
  static const bool isFossBuild = bool.fromEnvironment(
    'FOSS_BUILD',
    defaultValue: !kGoogleDriveSupportedBuild,
  );

  const SettingsAndSyncScreen({super.key});

  @override
  ConsumerState<SettingsAndSyncScreen> createState() => _SettingsAndSyncScreenState();
}

class _SettingsAndSyncScreenState extends ConsumerState<SettingsAndSyncScreen> {
  String? _driveUserEmail;
  String? _webDavUrl;
  String _installedVersion = GitHubUpdateService.currentVersion;
  List<SnapshotFileInfo> _snapshots = const [];
  String? _snapshotsEntryId;
  int _snapshotsLoadToken = 0;
  bool _isCheckingUpdate = false;
  bool _isDownloadingUpdate = false;
  double _updateProgress = 0.0;
  String? _updateStatusText;
  GitHubReleaseInfo? _latestRelease;

  @override
  void initState() {
    super.initState();
    final drive = ref.read(driveSyncServiceProvider);
    _driveUserEmail = drive.currentUser?.email;
    _loadWebDavStatus();
    _loadSnapshots(syncReset: false);
    _loadInstalledVersion();
  }

  Future<void> _loadInstalledVersion() async {
    final v = await GitHubUpdateService.getInstalledVersion();
    if (mounted) setState(() => _installedVersion = v);
  }

  Future<void> _loadSnapshots({bool syncReset = true}) async {
    final targetEntryId = ref.read(portfolioProvider).activeEntry?.id;
    final token = ++_snapshotsLoadToken;
    if (_snapshotsEntryId != targetEntryId) {
      if (syncReset && mounted) {
        setState(() {
          _snapshotsEntryId = targetEntryId;
          _snapshots = const [];
        });
      } else {
        _snapshotsEntryId = targetEntryId;
        _snapshots = const [];
      }
    }
    if (targetEntryId == null) return;
    final snaps = await ref.read(portfolioFilesProvider).listSnapshotInfosForActive();
    if (!mounted ||
        token != _snapshotsLoadToken ||
        ref.read(portfolioProvider).activeEntry?.id != targetEntryId) {
      return;
    }
    setState(() {
      _snapshotsEntryId = targetEntryId;
      _snapshots = snaps;
    });
  }

  Future<void> _loadWebDavStatus() async {
    final creds = await ref.read(secureVaultProvider).readWebDavCredentials();
    if (mounted) setState(() => _webDavUrl = creds?.$1);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(
      portfolioProvider.select((s) => s.activeEntry?.id),
      (previous, next) {
        if (previous != next) {
          _loadSnapshots();
        }
      },
    );
    final pState = ref.watch(portfolioProvider);
    final settings = ref.watch(appSettingsProvider);
    final platform = ref.watch(platformBridgeProvider);
    final drive = ref.read(driveSyncServiceProvider);
    final activeEntry = pState.activeEntry;
    final visibleSnapshots =
        _snapshotsEntryId == activeEntry?.id ? _snapshots : const <SnapshotFileInfo>[];
    final theme = Theme.of(context);

    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
        children: [
          // 0. GitHub Release Auto-Updater Card (hidden in F-Droid / FOSS builds and on iOS)
          if (!SettingsAndSyncScreen.isFossBuild && !Platform.isIOS) ...[
            Text(l10n.updatesGithubSection, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: (_latestRelease?.isUpdateAvailable ?? false)
                            ? AppColors.gainSoft
                            : AppColors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        (_latestRelease?.isUpdateAvailable ?? false)
                            ? Icons.system_update_rounded
                            : Icons.verified_rounded,
                        color: (_latestRelease?.isUpdateAvailable ?? false)
                            ? AppColors.gain
                            : AppColors.primaryLight,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.setInstalledVersion(_installedVersion),
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            _latestRelease == null
                                ? l10n.setCheckLatestReleaseHint
                                : _latestRelease!.isUpdateAvailable
                                    ? l10n.setNewVersionAvailable(_latestRelease!.tagName)
                                    : l10n.setAppUpToDate(_latestRelease!.tagName),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_latestRelease?.isUpdateAvailable == true &&
                    _latestRelease!.releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: theme.colorScheme.outline),
                    ),
                    child: Text(
                      _latestRelease!.releaseNotes,
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
                if (_isDownloadingUpdate) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: _updateProgress > 0 ? _updateProgress : null,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  if (_updateStatusText != null) ...[
                    const SizedBox(height: 6),
                    Text(_updateStatusText!, style: theme.textTheme.bodySmall),
                  ],
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: (_isCheckingUpdate || _isDownloadingUpdate)
                          ? null
                          : _checkGitHubUpdate,
                      icon: _isCheckingUpdate
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(l10n.checkForUpdates),
                    ),
                    if (_latestRelease?.isUpdateAvailable == true &&
                        _latestRelease?.apkDownloadUrl != null)
                      FilledButton.icon(
                        onPressed: _isDownloadingUpdate ? null : _installGitHubUpdate,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(l10n.setInstallTag(_latestRelease!.tagName)),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          ],

          // 1. AES-256 Encryption & Format Card
          Text(l10n.setEncryptionSectionTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: (activeEntry?.format.isEncrypted ?? false)
                            ? AppColors.gainSoft
                            : AppColors.warning.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        (activeEntry?.format.isEncrypted ?? false)
                            ? Icons.lock_rounded
                            : Icons.lock_open_rounded,
                        color: (activeEntry?.format.isEncrypted ?? false)
                            ? AppColors.gain
                            : AppColors.warning,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            switch (activeEntry?.format) {
                              PortfolioFileFormat.encryptedProtobuf =>
                                l10n.setEncryptedProtobufTitle,
                              PortfolioFileFormat.encryptedXml => l10n.setEncryptedXmlTitle,
                              _ => l10n.setUnencryptedFormatTitle(_formatLabel(activeEntry?.format)),
                            },
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: (activeEntry?.format.isEncrypted ?? false)
                                  ? AppColors.gain
                                  : null,
                            ),
                          ),
                          Text(
                            switch (activeEntry?.format) {
                              PortfolioFileFormat.encryptedProtobuf =>
                                l10n.setEncryptedProtobufSubtitle,
                              PortfolioFileFormat.encryptedXml => l10n.setEncryptedXmlSubtitle,
                              _ => l10n.setUnencryptedSubtitle,
                            },
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Builder(builder: (_) {
                  final canModifyFormat = activeEntry != null && pState.client != null;
                  final isEncryptedProto =
                      activeEntry?.format == PortfolioFileFormat.encryptedProtobuf;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: canModifyFormat
                            ? () => _configureEncryption(useProtobuf: true)
                            : null,
                        icon: Icon(
                          isEncryptedProto
                              ? Icons.check_circle_rounded
                              : Icons.enhanced_encryption_rounded,
                          size: 18,
                        ),
                        label: Text(
                          isEncryptedProto
                              ? l10n.setAesProtobufActive
                              : l10n.setEncryptAesProtobuf,
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: canModifyFormat
                            ? () => _configureEncryption(useProtobuf: false)
                            : null,
                        icon: Icon(
                          activeEntry?.format == PortfolioFileFormat.encryptedXml
                              ? Icons.check_circle_rounded
                              : Icons.lock_outline_rounded,
                          size: 18,
                        ),
                        label: Text(
                          activeEntry?.format == PortfolioFileFormat.encryptedXml
                              ? l10n.setAesXmlActive
                              : l10n.setEncryptAesXml,
                        ),
                      ),
                      if (activeEntry?.format.isEncrypted ?? false)
                        TextButton(
                          onPressed: !canModifyFormat
                              ? null
                              : () async {
                                  final targetEntry = activeEntry;
                                  final bio = ref.read(biometricLockServiceProvider);
                                  final currentSettings = ref.read(appSettingsProvider);
                                  if (bio.isPlatformSupported &&
                                      (currentSettings.biometricLockEnabled ||
                                          await bio.isBiometricAvailable())) {
                                    if (!mounted) return;
                                    final ok = await bio.authenticate(
                                      reason: l10n.setBiometricRemoveEncryptionReason,
                                      biometricOnly: currentSettings.biometricLockEnabled &&
                                          currentSettings.biometricStrictOnly,
                                    );
                                    if (!mounted) return;
                                    if (!ok) {
                                      _snack(l10n.setVerificationCancelledEncryptionKept);
                                      return;
                                    }
                                  } else {
                                    // Fail-closed: always require current AES password verification
                                    // when biometric/device authentication is unavailable.
                                    final entered = await _askPasswordDialog(
                                      title: l10n.setConfirmCurrentAesPasswordTitle,
                                    );
                                    if (!mounted) return;
                                    if (entered == null || entered.isEmpty) {
                                      _snack(l10n.setVerificationCancelledEncryptionKept);
                                      return;
                                    }
                                    String? stored;
                                    try {
                                      stored = await ref
                                          .read(secureVaultProvider)
                                          .readPortfolioPassword(targetEntry.id);
                                    } catch (e) {
                                      AppLogger.warn(
                                        'SecureVault',
                                        'Failed to read stored password during decrypt verification',
                                        e,
                                      );
                                    }
                                    if (!mounted) return;
                                    final inMemory =
                                        ref.read(portfolioProvider.notifier).activePassword;
                                    final expected = (stored != null && stored.isNotEmpty)
                                        ? stored
                                        : ((inMemory != null && inMemory.isNotEmpty)
                                            ? inMemory
                                            : null);
                                    bool verified = false;
                                    if (expected != null) {
                                      verified = entered == expected;
                                    } else {
                                      // Neither Keystore nor in-memory password available:
                                      // verify directly against the encrypted file on disk off the UI thread.
                                      try {
                                        final fileBytes =
                                            await File(targetEntry.localPath).readAsBytes();
                                        verified = await _verifyEncryptedBytesPasswordInIsolate(
                                          fileBytes,
                                          entered,
                                        );
                                      } catch (_) {
                                        verified = false;
                                      }
                                    }
                                    if (!mounted) return;
                                    if (!verified) {
                                      _snack(l10n.setWrongPasswordEncryptionKept);
                                      return;
                                    }
                                  }
                                  if (!mounted) return;
                                  final liveState = ref.read(portfolioProvider);
                                  if (liveState.client == null ||
                                      liveState.activeEntry?.id != targetEntry.id) {
                                    return;
                                  }
                                  final targetFormat =
                                      targetEntry.format == PortfolioFileFormat.encryptedProtobuf
                                          ? PortfolioFileFormat.protobuf
                                          : PortfolioFileFormat.zip;
                                  try {
                                    await ref
                                        .read(portfolioFilesProvider)
                                        .convertActivePortfolioFormat(
                                          targetFormat: targetFormat,
                                        );
                                    if (!mounted) return;
                                    _snack(
                                      targetFormat == PortfolioFileFormat.protobuf
                                          ? l10n.setConvertedToProtobufSnack
                                          : l10n.setConvertedToZipSnack,
                                    );
                                    await _loadSnapshots();
                                  } catch (e) {
                                    _snack(l10n.setFormatConvertErrorSnack('$e'));
                                  }
                                },
                          child: Text(
                            isEncryptedProto
                                ? l10n.setDecryptToProtobufButton
                                : l10n.setDecryptToZipButton,
                          ),
                        ),
                    ],
                  );
                }),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 2. Google Drive Sync Card (hidden in FOSS / F-Droid builds)
          if (!SettingsAndSyncScreen.isFossBuild && kGoogleDriveSupportedBuild) ...[
          Text(l10n.syncGoogleDrive, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.cloud_sync_rounded, color: AppColors.primaryLight),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _driveUserEmail != null
                                ? l10n.setDriveConnectedAs(_driveUserEmail!)
                                : l10n.setDriveNotConnected,
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            activeEntry?.driveFileId != null
                                ? l10n.setDriveLinkedSubtitle
                                : l10n.setLocalPortfolioOnly,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_driveUserEmail == null)
                      FilledButton.icon(
                        onPressed: _connectGoogleDrive,
                        icon: const Icon(Icons.login_rounded, size: 18),
                        label: Text(l10n.setSignInButton),
                      )
                    else ...[
                      FilledButton.icon(
                        onPressed: pState.isSyncing ? null : () => _runSync(),
                        icon: pState.isSyncing
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.sync_rounded, size: 18),
                        label: Text(l10n.setSyncButton),
                      ),
                      OutlinedButton.icon(
                        onPressed: _browseDriveFiles,
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: Text(l10n.setOpenFromDriveButton),
                      ),
                      TextButton(
                        onPressed: () async {
                          await drive.signOut();
                          if (mounted) setState(() => _driveUserEmail = null);
                        },
                        child: Text(l10n.setSignOutButton),
                      ),
                    ],
                  ],
                ),
                const Divider(height: 22),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.setAutoSyncDriveTitle),
                  subtitle: Text(l10n.setAutoSyncDriveSubtitle),
                  value: settings.autoSyncDriveOnLaunch,
                  onChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setAutoSyncDriveOnLaunch(v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ],

          // 3. WebDAV / Nextcloud / kDrive Sync Card (Zero-Google alternative)
          Text(l10n.setWebDavSectionTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _webDavUrl != null
                      ? l10n.setWebDavServerLabel(_webDavUrl!)
                      : l10n.setWebDavNotConfigured,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.setWebDavHttpsHint,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _configureWebDavDialog,
                      icon: const Icon(Icons.dns_rounded, size: 18),
                      label: Text(
                        _webDavUrl == null ? l10n.setConfigureWebDavButton : l10n.setEditServerButton,
                      ),
                    ),
                    if (_webDavUrl != null) ...[
                      FilledButton.icon(
                        onPressed: pState.isSyncing ? null : _uploadToWebDav,
                        icon: pState.isSyncing
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.cloud_upload_rounded, size: 18),
                        label: Text(l10n.setWebDavUploadButton),
                      ),
                      OutlinedButton.icon(
                        onPressed: _browseWebDavFiles,
                        icon: const Icon(Icons.cloud_download_rounded, size: 18),
                        label: Text(l10n.setWebDavBrowseButton),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 4. Managed .portfolio Files
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l10n.setPortfolioFilesSection(pState.entries.length), style: theme.textTheme.titleLarge),
              TextButton.icon(
                onPressed: _createBlankPortfolioDialog,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(l10n.setNewButton),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FintechCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (int i = 0; i < pState.entries.length; i++) ...[
                  if (i > 0) const Divider(indent: 16, endIndent: 16),
                  Builder(builder: (_) {
                    final entry = pState.entries[i];
                    final isActive = entry.id == activeEntry?.id;
                    return ListTile(
                      onTap: () => ref.read(portfolioProvider.notifier).switchPortfolio(entry),
                      leading: Icon(
                        entry.format.isEncrypted
                            ? Icons.lock_rounded
                            : (isActive
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded),
                        color: isActive ? AppColors.primaryLight : null,
                      ),
                      title: Text(
                        entry.name,
                        style: TextStyle(fontWeight: isActive ? FontWeight.w800 : FontWeight.w500),
                      ),
                      subtitle: Text(
                        '${_formatLabel(entry.format)}'
                        '${entry.safUri != null ? ' • ${l10n.setBadgeSafInPlace}' : (entry.driveFileId != null ? ' • Drive' : (entry.webdavHref != null ? ' • WebDAV' : ' • ${l10n.statusLocal}'))}'
                        '${entry.hasUnsyncedChanges ? ' • ${l10n.dashStatusModifiedShort}' : ''}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: l10n.commonRename,
                            icon: const Icon(Icons.edit_outlined, size: 19),
                            onPressed: () => _renamePortfolioDialog(entry),
                          ),
                          IconButton(
                            tooltip: l10n.delete,
                            icon: const Icon(Icons.delete_outline_rounded, size: 19),
                            onPressed: () => _confirmDeletePortfolio(entry),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _importLocalFile,
                  icon: const Icon(Icons.file_open_rounded, size: 18),
                  label: Text(l10n.setImportPortfolioShort),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _exportActiveFile,
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: Text(l10n.setExportShareShort),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (platform.supportsSaf) ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: _openViaAndroidSaf,
                icon: const Icon(Icons.folder_shared_rounded, size: 18),
                label: Text(l10n.setOpenViaSafLongButton),
              ),
            ),
            const SizedBox(height: 6),
          ],
          TextButton.icon(
            onPressed: () => ref.read(portfolioFilesProvider).loadNewDemoPortfolio(),
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Text(l10n.setGenerateDemoPortfolio),
          ),

          const SizedBox(height: 20),

          // 4b. Local Snapshots & 1-Tap Restore
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l10n.setLocalSnapshotsSection(visibleSnapshots.length), style: theme.textTheme.titleLarge),
              TextButton.icon(
                onPressed: () async {
                  await ref.read(portfolioFilesProvider).createManualSnapshot();
                  if (!mounted) return;
                  await _loadSnapshots();
                  _snack(l10n.setLocalSnapshotCreatedSnack);
                },
                icon: const Icon(Icons.save_alt_rounded, size: 18),
                label: Text(l10n.setBackupSnapshotButton),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FintechCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: visibleSnapshots.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(l10n.setSnapshotsEmptyInfo),
                  )
                : Column(
                    children: [
                      for (int i = 0; i < visibleSnapshots.length; i++) ...[
                        if (i > 0) const Divider(indent: 16, endIndent: 16),
                        Builder(builder: (_) {
                          final snap = visibleSnapshots[i];
                          final kb = (snap.sizeBytes / 1024).toStringAsFixed(1);
                          final mod = snap.modified;
                          final dateStr =
                              '${mod.day.toString().padLeft(2, '0')}/${mod.month.toString().padLeft(2, '0')}/${mod.year}';
                          final timeStr =
                              '${mod.hour.toString().padLeft(2, '0')}:${mod.minute.toString().padLeft(2, '0')}';
                          final label = l10n.setSnapshotDateTimeAt(dateStr, timeStr);
                          return ListTile(
                            leading: const Icon(Icons.history_rounded, color: AppColors.primaryLight),
                            title: Text(l10n.setSnapshotItemTitle(label)),
                            subtitle: Text(l10n.setFileSizeKb(kb)),
                            trailing: OutlinedButton(
                              onPressed: () => _confirmRestoreSnapshot(snap.file, label),
                              child: Text(l10n.commonRestore),
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
          ),

          const SizedBox(height: 20),

          // 5. Security, Appearance & Language
          Text(l10n.setSecurityAppearanceSection, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.fingerprint_rounded, color: AppColors.primaryLight),
                  title: Text(l10n.setFingerprintLockTitle),
                  subtitle: Text(l10n.setFingerprintLockSubtitle),
                  value: settings.biometricLockEnabled,
                  onChanged: _toggleBiometricLock,
                ),
                if (settings.biometricLockEnabled) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.setStrictBiometricTitle),
                    subtitle: Text(l10n.setStrictBiometricSubtitle),
                    value: settings.biometricStrictOnly,
                    onChanged: _toggleBiometricStrictOnly,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.setAutoLockInactivityLabel),
                      DropdownButton<int>(
                        value: settings.inactivityTimeoutMinutes,
                        items: [
                          DropdownMenuItem(value: 0, child: Text(l10n.setInactivityNever)),
                          DropdownMenuItem(value: 1, child: Text(l10n.setInactivityMinutes(1))),
                          DropdownMenuItem(value: 5, child: Text(l10n.setInactivityMinutes(5))),
                          DropdownMenuItem(value: 15, child: Text(l10n.setInactivityMinutes(15))),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            ref.read(appSettingsProvider.notifier).setInactivityTimeout(v);
                          }
                        },
                      ),
                    ],
                  ),
                ],
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.screenshot_monitor_rounded, color: AppColors.secondary),
                  title: Text(l10n.setBlockScreenshotsTitle),
                  subtitle: Text(
                    platform.supportsScreenshotProtection
                        ? l10n.setBlockScreenshotsSubtitle
                        : l10n.setAndroidOnlyHint(l10n.setBlockScreenshotsSubtitle),
                  ),
                  value: platform.supportsScreenshotProtection &&
                      settings.screenshotProtectionEnabled,
                  onChanged: platform.supportsScreenshotProtection
                      ? (v) =>
                          ref.read(appSettingsProvider.notifier).setScreenshotProtection(v)
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.discreetMode),
                  subtitle: Text(l10n.setDiscreetModeSubtitle),
                  value: settings.discreetMode,
                  onChanged: (_) async {
                    await ref.read(appSettingsProvider.notifier).toggleDiscreetMode();
                    if (!mounted) return;
                    final c = ref.read(portfolioProvider).client;
                    if (c != null) {
                      await ref.read(homeWidgetSyncServiceProvider).syncBackgroundAlerts(c);
                    }
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.setDiscreetOnLaunchTitle),
                  subtitle: Text(l10n.setDiscreetOnLaunchSubtitle),
                  value: settings.discreetOnLaunch,
                  onChanged: (v) async {
                    await ref.read(appSettingsProvider.notifier).setDiscreetOnLaunch(v);
                    if (!mounted) return;
                    final c = ref.read(portfolioProvider).client;
                    if (c != null) {
                      await ref.read(homeWidgetSyncServiceProvider).syncBackgroundAlerts(c);
                    }
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.setShakeToToggleTitle),
                  subtitle: Text(
                    platform.supportsShakeToDiscreet
                        ? l10n.setShakeToToggleSubtitle
                        : l10n.setAndroidOnlyHint(l10n.setShakeToToggleSubtitle),
                  ),
                  value: platform.supportsShakeToDiscreet && settings.shakeToToggleDiscreet,
                  onChanged: platform.supportsShakeToDiscreet
                      ? (v) =>
                          ref.read(appSettingsProvider.notifier).setShakeToToggleDiscreet(v)
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.setWidgetDiscreetTitle),
                  subtitle: Text(
                    platform.supportsHomeWidget
                        ? l10n.setWidgetDiscreetSubtitle
                        : l10n.setAndroidOnlyHint(l10n.setWidgetDiscreetSubtitle),
                  ),
                  value: platform.supportsHomeWidget && settings.widgetDiscreetMode,
                  onChanged: platform.supportsHomeWidget
                      ? (v) async {
                          await ref.read(appSettingsProvider.notifier).setWidgetDiscreetMode(v);
                          if (!mounted) return;
                          await ref.read(portfolioProvider.notifier).refreshHomeWidgetNow(
                                overrideDiscreet: v,
                              );
                        }
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.setPersistQuotesTitle),
                  subtitle: Text(l10n.setPersistQuotesSubtitle),
                  value: settings.persistQuotesToFile,
                  onChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setPersistQuotesToFile(v),
                ),
                const Divider(),
                const SizedBox(height: 8),
                Text(l10n.setThemeLabel, style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                SegmentedButton<ThemeMode>(
                  segments: [
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text(l10n.darkMode),
                      icon: const Icon(Icons.dark_mode_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text(l10n.lightMode),
                      icon: const Icon(Icons.light_mode_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeMode.system,
                      label: Text(l10n.systemMode),
                    ),
                  ],
                  selected: {settings.themeMode},
                  onSelectionChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setThemeMode(v.first),
                ),
                const SizedBox(height: 16),
                Text(l10n.language, style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'sys', label: Text(l10n.setLanguageAuto)),
                    const ButtonSegment(value: 'fr', label: Text('FR')),
                    const ButtonSegment(value: 'en', label: Text('EN')),
                    const ButtonSegment(value: 'de', label: Text('DE')),
                  ],
                  selected: {settings.locale?.languageCode ?? 'sys'},
                  onSelectionChanged: (v) async {
                    final code = v.first;
                    await ref
                        .read(appSettingsProvider.notifier)
                        .setLocale(code == 'sys' ? null : Locale(code));
                    if (!mounted) return;
                    final c = ref.read(portfolioProvider).client;
                    if (c != null) {
                      await ref.read(homeWidgetSyncServiceProvider).syncBackgroundAlerts(c);
                    }
                  },
                ),
                const Divider(height: 24),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.bug_report_outlined, color: AppColors.primaryLight),
                  title: Text(l10n.diagnosticsLogTitle),
                  subtitle: Text(
                    '${AppLogger.entries.length} • ${l10n.diagnosticsLogSubtitle}',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _showDiagnosticsLogDialog,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _updateUi(VoidCallback fn) {
    if (mounted) setState(fn);
  }
}
