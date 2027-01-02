part of '../settings_and_sync_screen.dart';

extension _SettingsSyncActions on _SettingsAndSyncScreenState {
  Future<void> _uploadToWebDav({
    bool ignoreEtag = false,
    String? password,
    int? expectedEpoch,
    String? expectedEntryId,
  }) async {
    final l10n = context.l10n;
    final sync = ref.read(syncCoordinatorProvider);
    final SyncTransportResult res;
    try {
      res = await sync.syncWithWebDav(
        forceOverwriteRemote: ignoreEtag,
        password: password,
        expectedEpoch: expectedEpoch,
        expectedEntryId: expectedEntryId,
      );
    } catch (e) {
      _snack(l10n.setWebDavErrorSnack('$e'));
      return;
    }
    if (!mounted) return;

    if (res.requiresPassword) {
      final pwd = await _askPasswordDialog(title: l10n.setWebDavEncryptedTitle);
      if (pwd == null || pwd.isEmpty || !mounted) return;
      await _uploadToWebDav(
        ignoreEtag: ignoreEtag,
        password: pwd,
        expectedEpoch: expectedEpoch,
        expectedEntryId: expectedEntryId,
      );
      return;
    }

    if (res.status == SyncStatus.conflict && res.remoteId != null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.setWebDavConflictTitle),
          content: Text(l10n.setWebDavConflictBody(res.message)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.cancel)),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'compare'),
              child: Text(l10n.conflictDiffCompareButton),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'remote'),
              child: Text(l10n.setWebDavReloadRemoteButton),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'force'),
              child: Text(l10n.setWebDavForceUploadButton),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'compare') {
        final diffChoice = await openSyncConflictDiffWorkflow(
          context: context,
          ref: ref,
          source: SyncConflictSource.webDav,
          remoteId: res.remoteId,
          askPassword: (title) => _askPasswordDialog(title: title),
        );
        if (!mounted || diffChoice == null) return;
        await _applyWebDavConflictResolution(
          remoteId: res.remoteId!,
          action: diffChoice.action,
          localPassword: diffChoice.resolvedLocalPassword,
          remotePassword: diffChoice.resolvedRemotePassword,
          expectedEpoch: diffChoice.sessionEpoch,
          expectedEntryId: diffChoice.entryId,
        );
      } else if (choice == 'force') {
        await _uploadToWebDav(ignoreEtag: true);
      } else if (choice == 'remote') {
        await _applyWebDavConflictResolution(
          remoteId: res.remoteId!,
          action: SyncConflictResolutionAction.keepRemote,
        );
      }
      return;
    }

    if (res.status != SyncStatus.notConnected) {
      _snack(res.message);
    }
  }

  Future<void> _browseWebDavFiles() async {
    final l10n = context.l10n;
    final sync = ref.read(syncCoordinatorProvider);
    try {
      final files = await sync.listWebDavFiles();
      if (!mounted) return;
      if (files.isEmpty) {
        _snack(l10n.setWebDavNoFilesSnack);
        return;
      }
      final picked = await showModalBottomSheet<RemoteSyncFile>(
        context: context,
        builder: (ctx) => ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: files.length,
          separatorBuilder: (_, _) => const Divider(),
          itemBuilder: (_, i) => ListTile(
            leading: const Icon(Icons.description_rounded, color: AppColors.primaryLight),
            title: Text(files[i].name),
            onTap: () => Navigator.pop(ctx, files[i]),
          ),
        ),
      );
      if (picked != null && mounted) {
        final (downloadedFile, bytes) = await sync.downloadWebDavFile(picked.remoteId);
        if (!mounted) return;
        await _importBytesWithOptionalPassword(
          p.basenameWithoutExtension(picked.name),
          bytes,
          webdavHref: picked.remoteId,
          webdavEtag: downloadedFile.versionTag ?? picked.versionTag,
        );
      }
    } catch (e) {
      _snack(l10n.setWebDavErrorSnack('$e'));
    }
  }

  Future<void> _toggleBiometricLock(bool enable) async {
    final l10n = context.l10n;
    try {
      final bio = ref.read(biometricLockServiceProvider);
      final settings = ref.read(appSettingsProvider);
      if (!enable) {
        // Fintech security: fail-closed — ALWAYS require re-authentication on supported
        // platforms before disabling biometric lock, honoring biometricStrictOnly.
        // Never gate auth on isBiometricAvailable(), which catches transient errors.
        if (bio.isPlatformSupported) {
          final verified = await bio.authenticate(
            reason: l10n.setBiometricDisableReason,
            biometricOnly: settings.biometricStrictOnly,
          );
          if (!mounted) return;
          if (!verified) {
            _snack(l10n.setBiometricDisableCancelledSnack);
            return;
          }
        }
        if (!mounted) return;
        await ref.read(appSettingsProvider.notifier).setBiometricLockEnabled(false);
        _snack(l10n.setBiometricDisabledSnack);
        return;
      }
      if (!bio.isPlatformSupported) {
        _snack(l10n.setBiometricPlatformOnlySnack);
        return;
      }
      var useStrict = settings.biometricStrictOnly;
      final available = useStrict
          ? await bio.hasEnrolledBiometrics()
          : await bio.isBiometricAvailable();
      if (!mounted) return;
      if (!available) {
        if (useStrict && await bio.isBiometricAvailable()) {
          if (!mounted) return;
          useStrict = false;
          await ref.read(appSettingsProvider.notifier).setBiometricStrictOnly(false);
          if (!mounted) return;
        } else {
          _snack(l10n.setBiometricNotConfiguredSnack);
          return;
        }
      }
      final verified = await bio.authenticate(
        reason: l10n.setBiometricEnableReason,
        biometricOnly: useStrict,
      );
      if (!mounted) return;
      if (verified) {
        await ref.read(appSettingsProvider.notifier).setBiometricLockEnabled(true);
        _snack(l10n.setBiometricEnabledSnack);
      } else {
        _snack(l10n.setBiometricEnableCancelledSnack);
      }
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _toggleBiometricStrictOnly(bool enable) async {
    final l10n = context.l10n;
    try {
      final bio = ref.read(biometricLockServiceProvider);
      if (!bio.isPlatformSupported) {
        _snack(l10n.setBiometricPlatformOnlySnack);
        return;
      }
      if (enable) {
        // Prevent permanent lockout for PIN-only users: require enrolled biometric
        // hardware AND a live strict biometric verification before enabling.
        final hasEnrolled = await bio.hasEnrolledBiometrics();
        if (!mounted) return;
        if (!hasEnrolled) {
          _snack(l10n.setBiometricNotConfiguredSnack);
          return;
        }
        final verified = await bio.authenticate(
          reason: l10n.setBiometricEnableReason,
          biometricOnly: true,
        );
        if (!mounted) return;
        if (!verified) {
          _snack(l10n.setBiometricEnableCancelledSnack);
          return;
        }
        await ref.read(appSettingsProvider.notifier).setBiometricStrictOnly(true);
        return;
      }

      // Disabling strict-biometric mode weakens the lock policy (re-enables PIN fallback):
      // fail-closed and require strict biometric authentication first.
      final verified = await bio.authenticate(
        reason: l10n.setBiometricDisableReason,
        biometricOnly: true,
      );
      if (!mounted) return;
      if (!verified) {
        _snack(l10n.setBiometricDisableCancelledSnack);
        return;
      }
      await ref.read(appSettingsProvider.notifier).setBiometricStrictOnly(false);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _connectGoogleDrive() async {
    final l10n = context.l10n;
    try {
      final drive = ref.read(driveSyncServiceProvider);
      if (!drive.isPlatformSupported) {
        _snack(l10n.setDrivePlatformOnlySnack);
        return;
      }
      if (!await drive.isConfigurationReady()) {
        if (!mounted) return;
        _snack(l10n.dataDriveIosNotConfigured);
        return;
      }
      final user = await drive.signIn();
      if (!mounted) return;
      if (user != null) {
        _updateUi(() => _driveUserEmail = user.email);
        _snack(l10n.setDriveConnectedSnack(user.email));
      } else {
        _snack(l10n.setDriveSignInCancelledSnack);
      }
    } catch (e) {
      _snack(l10n.setDriveErrorSnack('$e'));
    }
  }

  Future<void> _browseDriveFiles() async {
    final l10n = context.l10n;
    final drive = ref.read(driveSyncServiceProvider);
    try {
      final files = await drive.listPortfolioFiles();
      if (!mounted) return;
      if (files.isEmpty) {
        _snack(l10n.setDriveNoFilesSnack);
        return;
      }
      final picked = await showModalBottomSheet<DriveFileSummary>(
        context: context,
        builder: (ctx) => ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: files.length,
          separatorBuilder: (_, _) => const Divider(),
          itemBuilder: (_, i) => ListTile(
            leading: const Icon(Icons.description_rounded, color: AppColors.primaryLight),
            title: Text(files[i].name),
            subtitle: Text(
              files[i].modifiedTime != null
                  ? l10n.setModifiedAtLabel('${files[i].modifiedTime!.toLocal()}')
                  : '',
            ),
            onTap: () => Navigator.pop(ctx, files[i]),
          ),
        ),
      );
      if (picked != null && mounted) {
        final (summary, bytes) = await drive.downloadFile(picked.id);
        if (!mounted) return;
        await _importBytesWithOptionalPassword(
          summary.name.replaceAll(RegExp(r'\.(portfolio|xml)$', caseSensitive: false), ''),
          bytes,
          driveFileId: summary.id,
          driveMd5: summary.md5Checksum,
          driveModifiedTime: summary.modifiedTime,
        );
      }
    } catch (e) {
      _snack(l10n.setDriveErrorSnack('$e'));
    }
  }

  Future<void> _runSync({
    bool forceOverwriteRemote = false,
    String? password,
    int? expectedEpoch,
    String? expectedEntryId,
  }) async {
    final l10n = context.l10n;
    final SyncResult res;
    try {
      res = await ref.read(syncCoordinatorProvider).syncWithGoogleDrive(
            forceOverwriteRemote: forceOverwriteRemote,
            password: password,
            expectedEpoch: expectedEpoch,
            expectedEntryId: expectedEntryId,
          );
    } catch (e) {
      _snack(l10n.setDriveErrorSnack('$e'));
      return;
    }

    if (!mounted) return;
    if (res.requiresPassword) {
      final pwd = await _askPasswordDialog(title: l10n.dashEncryptedDriveFileTitle);
      if (pwd == null || pwd.isEmpty || !mounted) return;
      await _runSync(
        forceOverwriteRemote: forceOverwriteRemote,
        password: pwd,
        expectedEpoch: expectedEpoch,
        expectedEntryId: expectedEntryId,
      );
      return;
    }
    if (res.status == SyncStatus.conflict) {
      await _showConflictDialog(res);
    } else {
      _snack(res.message);
    }
  }

  Future<void> _applyWebDavConflictResolution({
    required String remoteId,
    required SyncConflictResolutionAction action,
    String? localPassword,
    String? remotePassword,
    int? expectedEpoch,
    String? expectedEntryId,
  }) async {
    final l10n = context.l10n;
    final sync = ref.read(syncCoordinatorProvider);
    switch (action) {
      case SyncConflictResolutionAction.keepLocal:
        await _uploadToWebDav(
          ignoreEtag: true,
          expectedEpoch: expectedEpoch,
          expectedEntryId: expectedEntryId,
        );
      case SyncConflictResolutionAction.keepRemote:
        try {
          SyncTransportResult out;
          try {
            out = await sync.resolveWebDavConflictKeepRemote(
              remoteId,
              password: remotePassword,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          } on IncorrectPortfolioPasswordException {
            if (!mounted) return;
            final pwd = await _askPasswordDialog(title: l10n.setWebDavEncryptedTitle);
            if (pwd == null || pwd.isEmpty || !mounted) return;
            out = await sync.resolveWebDavConflictKeepRemote(
              remoteId,
              password: pwd,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          }
          if (!mounted) return;
          _snack(out.message);
        } catch (err) {
          _snack(l10n.setWebDavReloadErrorSnack('$err'));
        }
      case SyncConflictResolutionAction.saveLocalCopyAndPullRemote:
        try {
          SyncConflictSaveCopyPullResult? out;
          try {
            out = await sync.saveLocalCopyAndPullRemote(
              source: SyncConflictSource.webDav,
              remoteId: remoteId,
              localPassword: localPassword,
              remotePassword: remotePassword,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          } on IncorrectPortfolioPasswordException {
            if (!mounted) return;
            final pwd = await _askPasswordDialog(title: l10n.setWebDavEncryptedTitle);
            if (pwd == null || pwd.isEmpty || !mounted) return;
            out = await sync.saveLocalCopyAndPullRemote(
              source: SyncConflictSource.webDav,
              remoteId: remoteId,
              localPassword: localPassword,
              remotePassword: pwd,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          }
          if (!mounted || out == null) return;
          _snack(
            out.status == SyncStatus.downloaded
                ? l10n.conflictDiffSavedCopyAndPulledSnack(out.savedLocalCopy.name)
                : out.message,
          );
        } catch (err) {
          _snack(l10n.setWebDavReloadErrorSnack('$err'));
        }
    }
  }

  Future<void> _showConflictDialog(SyncResult res) async {
    final l10n = context.l10n;
    final remoteId = res.remoteInfo?.id ?? ref.read(portfolioProvider).activeEntry?.driveFileId;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.setSyncConflictTitle),
        content: Text(l10n.setSyncConflictBody(res.message)),
        actions: [
          if (remoteId != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'compare'),
              child: Text(l10n.conflictDiffCompareButton),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'copy'),
            child: Text(l10n.setSyncConflictSaveCopyButton),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'remote'),
            child: Text(l10n.setSyncConflictKeepPcButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'local'),
            child: Text(l10n.overwriteWithMobile),
          ),
        ],
      ),
    );

    if (!mounted) return;
    if (action == 'compare' && remoteId != null) {
      final diffChoice = await openSyncConflictDiffWorkflow(
        context: context,
        ref: ref,
        source: SyncConflictSource.googleDrive,
        remoteId: remoteId,
        askPassword: (title) => _askPasswordDialog(title: title),
      );
      if (!mounted || diffChoice == null) return;
      await _applyDriveConflictResolution(
        remoteId: remoteId,
        action: diffChoice.action,
        localPassword: diffChoice.resolvedLocalPassword,
        remotePassword: diffChoice.resolvedRemotePassword,
        expectedEpoch: diffChoice.sessionEpoch,
        expectedEntryId: diffChoice.entryId,
      );
    } else if (action == 'local') {
      await _runSync(forceOverwriteRemote: true);
    } else if (action == 'remote' && remoteId != null) {
      await _applyDriveConflictResolution(
        remoteId: remoteId,
        action: SyncConflictResolutionAction.keepRemote,
      );
    } else if (action == 'copy') {
      try {
        final saved = await ref.read(syncCoordinatorProvider).saveDriveBackupCopyForActive();
        if (!mounted || saved == null) return;
        ref.read(portfolioProvider.notifier).clearPendingConflict();
        _snack(l10n.setDriveBackupCopyUploadedSnack);
      } catch (e) {
        if (!mounted) return;
        _snack(l10n.setDriveErrorSnack('$e'));
      }
    }
  }

  Future<void> _applyDriveConflictResolution({
    required String remoteId,
    required SyncConflictResolutionAction action,
    String? localPassword,
    String? remotePassword,
    int? expectedEpoch,
    String? expectedEntryId,
  }) async {
    final l10n = context.l10n;
    final sync = ref.read(syncCoordinatorProvider);
    switch (action) {
      case SyncConflictResolutionAction.keepLocal:
        await _runSync(
          forceOverwriteRemote: true,
          expectedEpoch: expectedEpoch,
          expectedEntryId: expectedEntryId,
        );
      case SyncConflictResolutionAction.keepRemote:
        try {
          SyncResult out;
          try {
            out = await sync.resolveDriveConflictKeepRemote(
              remoteId,
              password: remotePassword,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          } on IncorrectPortfolioPasswordException {
            if (!mounted) return;
            final pwd = await _askPasswordDialog(title: l10n.dashEncryptedDriveFileTitle);
            if (pwd == null || pwd.isEmpty || !mounted) return;
            out = await sync.resolveDriveConflictKeepRemote(
              remoteId,
              password: pwd,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          }
          if (!mounted) return;
          _snack(out.message);
        } catch (e) {
          _snack(l10n.setDriveErrorSnack('$e'));
        }
      case SyncConflictResolutionAction.saveLocalCopyAndPullRemote:
        try {
          SyncConflictSaveCopyPullResult? out;
          try {
            out = await sync.saveLocalCopyAndPullRemote(
              source: SyncConflictSource.googleDrive,
              remoteId: remoteId,
              localPassword: localPassword,
              remotePassword: remotePassword,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          } on IncorrectPortfolioPasswordException {
            if (!mounted) return;
            final pwd = await _askPasswordDialog(title: l10n.dashEncryptedDriveFileTitle);
            if (pwd == null || pwd.isEmpty || !mounted) return;
            out = await sync.saveLocalCopyAndPullRemote(
              source: SyncConflictSource.googleDrive,
              remoteId: remoteId,
              localPassword: localPassword,
              remotePassword: pwd,
              expectedEpoch: expectedEpoch,
              expectedEntryId: expectedEntryId,
            );
          }
          if (!mounted || out == null) return;
          _snack(
            out.status == SyncStatus.downloaded
                ? l10n.conflictDiffSavedCopyAndPulledSnack(out.savedLocalCopy.name)
                : out.message,
          );
        } catch (e) {
          _snack(l10n.setDriveErrorSnack('$e'));
        }
    }
  }

  Future<void> _importLocalFile() async {
    final l10n = context.l10n;
    try {
      // Use FileType.any because Android has no registered MIME type for `.portfolio`,
      // which causes FileType.custom(allowedExtensions: ['portfolio']) to gray out .portfolio files!
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final bytes = picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (!mounted) return;
      if (bytes == null) {
        _snack(l10n.setImportReadErrorSnack);
        return;
      }

      final name = p.basenameWithoutExtension(picked.name);
      await _importBytesWithOptionalPassword(name, bytes);
    } catch (e) {
      _snack(l10n.setImportFailedSnack('$e'));
    }
  }

  Future<void> _openViaAndroidSaf() async {
    final l10n = context.l10n;
    try {
      final doc = await ref.read(platformBridgeProvider).openSafDocument();
      if (doc == null || !mounted) return;
      final name = p.basenameWithoutExtension(doc.name);
      await _importBytesWithOptionalPassword(
        name,
        doc.bytes,
        safUri: doc.uri,
      );
    } catch (e) {
      _snack(l10n.setImportFailedSnack('$e'));
    }
  }

  Future<void> _importBytesWithOptionalPassword(
    String name,
    Uint8List bytes, {
    String? driveFileId,
    String? safUri,
    String? webdavHref,
    String? webdavEtag,
    String? driveMd5,
    DateTime? driveModifiedTime,
  }) async {
    final l10n = context.l10n;
    String? password;
    if (PortfolioXmlCodec.isEncrypted(bytes)) {
      password = await _askPasswordDialog(title: l10n.setEncryptedPortfolioTitle);
      if (password == null || !mounted) return;
    }
    try {
      await ref.read(portfolioFilesProvider).importPortfolioBytes(
            name: name,
            bytes: bytes,
            password: password,
            driveFileId: driveFileId,
            safUri: safUri,
            webdavHref: webdavHref,
            webdavEtag: webdavEtag,
            driveMd5: driveMd5,
            driveModifiedTime: driveModifiedTime,
          );
      _snack(
        safUri != null
            ? l10n.setPortfolioSafLinkedSnack(name)
            : l10n.setPortfolioImportedSnack(name),
      );
    } catch (e) {
      _snack(l10n.setImportFailedSnack('$e'));
    }
  }

  Future<void> _exportActiveFile() async {
    final entry = ref.read(portfolioProvider).activeEntry;
    if (entry == null) return;
    final ext = entry.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
    try {
      await Share.shareXFiles(
        [XFile(entry.localPath)],
        subject: '${entry.name}$ext',
      );
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _renamePortfolioDialog(PortfolioFileEntry entry) async {
    final l10n = context.l10n;
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _RenamePortfolioDialog(initialName: entry.name),
    );
    if (newName == null || !mounted) return;
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    try {
      await ref.read(portfolioFilesProvider).renamePortfolioFile(entry, trimmed);
      _snack(l10n.setRenamedSnack(trimmed));
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _createBlankPortfolioDialog() async {
    final result = await showDialog<({String name, String currency})>(
      context: context,
      builder: (_) => const _CreateBlankPortfolioDialog(),
    );
    if (result == null || !mounted) return;
    final name = result.name.trim();
    if (name.isEmpty) return;
    final currency = PortfolioClient.normalizeCurrencyCode(result.currency, fallback: 'EUR');
    try {
      await ref.read(portfolioFilesProvider).createBlankPortfolio(name, currency);
      if (mounted) await _loadSnapshots();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _checkGitHubUpdate() async {
    final l10n = context.l10n;
    _updateUi(() => _isCheckingUpdate = true);
    try {
      final info = await ref.read(githubUpdateServiceProvider).checkForUpdate();
      if (!mounted) return;
      _updateUi(() {
        _latestRelease = info;
        _isCheckingUpdate = false;
      });
      _snack(
        info.isUpdateAvailable
            ? l10n.setUpdateAvailableSnack(info.tagName)
            : l10n.setAlreadyUpToDateSnack(_installedVersion),
      );
    } catch (e) {
      if (!mounted) return;
      _updateUi(() => _isCheckingUpdate = false);
      _snack(l10n.setUpdateCheckErrorSnack('$e'));
    }
  }

  Future<void> _installGitHubUpdate() async {
    final release = _latestRelease;
    if (release == null) return;
    final l10n = context.l10n;
    _updateUi(() {
      _isDownloadingUpdate = true;
      _updateProgress = 0.0;
      _updateStatusText = l10n.setPreparingDownloadStatus;
    });
    try {
      await ref.read(githubUpdateServiceProvider).downloadVerifyAndInstall(
            release,
            onProgress: (p, status) {
              if (mounted) {
                _updateUi(() {
                  _updateProgress = p;
                  _updateStatusText = status;
                });
              }
            },
          );
      if (mounted) {
        _updateUi(() => _isDownloadingUpdate = false);
      }
    } catch (e) {
      if (!mounted) return;
      _updateUi(() => _isDownloadingUpdate = false);
      _snack('$e');
    }
  }
}

class _RenamePortfolioDialog extends StatefulWidget {
  final String initialName;

  const _RenamePortfolioDialog({required this.initialName});

  @override
  State<_RenamePortfolioDialog> createState() => _RenamePortfolioDialogState();
}

class _RenamePortfolioDialogState extends State<_RenamePortfolioDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.setRenamePortfolioTitle),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        decoration: InputDecoration(
          labelText: l10n.setNewNameLabel,
          hintText: l10n.setNewNameHint,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: Text(l10n.commonRename),
        ),
      ],
    );
  }
}

class _CreateBlankPortfolioDialog extends StatefulWidget {
  const _CreateBlankPortfolioDialog();

  @override
  State<_CreateBlankPortfolioDialog> createState() => _CreateBlankPortfolioDialogState();
}

class _CreateBlankPortfolioDialogState extends State<_CreateBlankPortfolioDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _currCtrl = TextEditingController(text: 'EUR');

  @override
  void dispose() {
    _nameCtrl.dispose();
    _currCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.setNewPortfolioDialogTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: _nameCtrl, decoration: InputDecoration(labelText: l10n.commonName)),
          const SizedBox(height: 10),
          TextField(
            controller: _currCtrl,
            decoration: InputDecoration(labelText: l10n.setBaseCurrencyLabel),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            name: _nameCtrl.text,
            currency: _currCtrl.text,
          )),
          child: Text(l10n.commonCreate),
        ),
      ],
    );
  }
}
