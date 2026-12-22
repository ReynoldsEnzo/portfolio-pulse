part of '../settings_and_sync_screen.dart';

extension _SettingsSyncActions on _SettingsAndSyncScreenState {
  Future<void> _uploadToWebDav({bool ignoreEtag = false}) async {
    final creds = await ref.read(secureVaultProvider).readWebDavCredentials();
    final entry = ref.read(portfolioProvider).activeEntry;
    if (creds == null || entry == null) return;
    final ext = entry.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
    final targetHref = entry.webdavHref ??
        WebDavSyncService.normalizeRemoteFileName(entry.name, extension: ext);
    try {
      final bytes = await File(entry.localPath).readAsBytes();
      final newEtag = await ref.read(webDavSyncServiceProvider).uploadFile(
            baseUrl: creds.$1,
            fileName: targetHref,
            bytes: bytes,
            username: creds.$2,
            password: creds.$3,
            expectedEtag: ignoreEtag ? null : entry.webdavEtag,
          );
      await ref.read(portfolioProvider.notifier).updateActiveEntryWebDav(
            href: targetHref,
            etag: newEtag,
          );
      _snack('Envoyé avec succès sur WebDAV (${Uri.decodeComponent(targetHref)}).');
    } on WebDavConflictException catch (e) {
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Conflit WebDAV (HTTP 412)'),
          content: Text(
            '${e.message}\n\nSouhaitez-vous recharger la version distante ou forcer l\'envoi mobile ?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'remote'),
              child: const Text('Recharger WebDAV'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'force'),
              child: const Text('Forcer l\'envoi'),
            ),
          ],
        ),
      );
      if (choice == 'force') {
        await _uploadToWebDav(ignoreEtag: true);
      } else if (choice == 'remote') {
        try {
          final (remoteBytes, remoteEtag) =
              await ref.read(webDavSyncServiceProvider).downloadFile(
                    baseUrl: creds.$1,
                    fileHrefOrName: targetHref,
                    username: creds.$2,
                    password: creds.$3,
                  );
          String? pwd;
          if (PortfolioXmlCodec.isEncrypted(remoteBytes)) {
            pwd = await _askPasswordDialog(title: 'Fichier WebDAV chiffré');
            if (pwd == null) return;
          }
          await ref.read(portfolioProvider.notifier).replaceActivePortfolioBytes(
                bytes: remoteBytes,
                password: pwd,
                webdavHref: targetHref,
                webdavEtag: remoteEtag,
              );
          _snack('Version WebDAV rechargée sur ce portefeuille.');
        } catch (err) {
          _snack('Erreur rechargement WebDAV : $err');
        }
      }
    } catch (e) {
      _snack('Erreur WebDAV : $e');
    }
  }

  Future<void> _browseWebDavFiles() async {
    final creds = await ref.read(secureVaultProvider).readWebDavCredentials();
    if (creds == null) return;
    try {
      final files = await ref.read(webDavSyncServiceProvider).listPortfolioFiles(
            baseUrl: creds.$1,
            username: creds.$2,
            password: creds.$3,
          );
      if (!mounted) return;
      if (files.isEmpty) {
        _snack('Aucun fichier .portfolio trouvé dans ce dossier WebDAV.');
        return;
      }
      final picked = await showModalBottomSheet<WebDavFileEntry>(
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
      if (picked != null) {
        final (bytes, etag) = await ref.read(webDavSyncServiceProvider).downloadFile(
              baseUrl: creds.$1,
              fileHrefOrName: picked.href,
              username: creds.$2,
              password: creds.$3,
            );
        await _importBytesWithOptionalPassword(
          p.basenameWithoutExtension(picked.name),
          bytes,
          webdavHref: picked.href,
          webdavEtag: etag ?? picked.etag,
        );
      }
    } catch (e) {
      _snack('Erreur WebDAV : $e');
    }
  }

  Future<void> _toggleBiometricLock(bool enable) async {
    final bio = ref.read(biometricLockServiceProvider);
    if (!enable) {
      // Fintech security: require biometric re-authentication before disabling lock!
      if (bio.isPlatformSupported && await bio.isBiometricAvailable()) {
        final verified = await bio.authenticate(
          reason: 'Confirmez votre identité pour désactiver le verrouillage biométrique',
        );
        if (!verified) {
          _snack('Vérification annulée : le verrouillage reste actif.');
          return;
        }
      }
      await ref.read(appSettingsProvider.notifier).setBiometricLockEnabled(false);
      _snack('Verrouillage biométrique désactivé.');
      return;
    }
    if (!bio.isPlatformSupported) {
      _snack('Le verrouillage par empreinte est disponible sur Android et iOS.');
      return;
    }
    final available = await bio.isBiometricAvailable();
    if (!available) {
      _snack('Aucune empreinte ou sécurité biométrique configurée sur cet appareil.');
      return;
    }
    final verified = await bio.authenticate(
      reason: 'Confirmez votre empreinte digitale pour activer le verrouillage',
    );
    if (verified) {
      await ref.read(appSettingsProvider.notifier).setBiometricLockEnabled(true);
      _snack('Verrouillage par empreinte activé.');
    } else {
      _snack('Vérification annulée : le verrouillage n\'a pas été activé.');
    }
  }

  Future<void> _connectGoogleDrive() async {
    final drive = ref.read(driveSyncServiceProvider);
    if (!drive.isPlatformSupported) {
      _snack('Google Sign-In natif est disponible sur Android & iOS. Sur Linux, utilisez WebDAV ou Importer/Exporter.');
      return;
    }
    final user = await drive.signIn();
    if (user != null) {
      _updateUi(() => _driveUserEmail = user.email);
      _snack('Connecté à Google Drive (${user.email})');
    } else {
      _snack('Connexion annulée ou Client ID Google Cloud non encore configuré (voir docs/GOOGLE_DRIVE_SETUP.md).');
    }
  }

  Future<void> _browseDriveFiles() async {
    final drive = ref.read(driveSyncServiceProvider);
    try {
      final files = await drive.listPortfolioFiles();
      if (!mounted) return;
      if (files.isEmpty) {
        _snack('Aucun fichier .portfolio ou .xml trouvé sur Google Drive.');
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
              files[i].modifiedTime != null ? 'Modifié : ${files[i].modifiedTime!.toLocal()}' : '',
            ),
            onTap: () => Navigator.pop(ctx, files[i]),
          ),
        ),
      );
      if (picked != null) {
        final (summary, bytes) = await drive.downloadFile(picked.id);
        await _importBytesWithOptionalPassword(
          summary.name.replaceAll(RegExp(r'\.(portfolio|xml)$', caseSensitive: false), ''),
          bytes,
          driveFileId: summary.id,
          driveMd5: summary.md5Checksum,
          driveModifiedTime: summary.modifiedTime,
        );
      }
    } catch (e) {
      _snack('Erreur Google Drive : $e');
    }
  }

  Future<void> _runSync({bool forceOverwriteRemote = false}) async {
    final res = await ref
        .read(portfolioProvider.notifier)
        .syncWithGoogleDrive(forceOverwriteRemote: forceOverwriteRemote);

    if (!mounted) return;
    if (res.status == SyncStatus.conflict) {
      await _showConflictDialog(res);
    } else {
      _snack(res.message);
    }
  }

  Future<void> _showConflictDialog(SyncResult res) async {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Conflit de synchronisation'),
        content: Text(
          '${res.message}\n\nChoisissez comment résoudre ce conflit sans perdre de données :',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'copy'),
            child: const Text('Enregistrer en copie Drive'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'remote'),
            child: const Text('Garder version PC (Drive)'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'local'),
            child: const Text('Écraser avec mobile'),
          ),
        ],
      ),
    );

    if (action == 'local') {
      await _runSync(forceOverwriteRemote: true);
    } else if (action == 'remote' && res.remoteInfo != null) {
      final notifier = ref.read(portfolioProvider.notifier);
      try {
        SyncResult out;
        try {
          out = await notifier.resolveDriveConflictKeepRemote(res.remoteInfo!.id);
        } on IncorrectPortfolioPasswordException {
          final pwd = await _askPasswordDialog(title: 'Fichier Drive chiffré');
          if (pwd == null || pwd.isEmpty) return;
          out = await notifier.resolveDriveConflictKeepRemote(
            res.remoteInfo!.id,
            password: pwd,
          );
        }
        _snack(out.message);
      } catch (e) {
        _snack('Erreur Google Drive : $e');
      }
    } else if (action == 'copy') {
      final entry = ref.read(portfolioProvider).activeEntry;
      if (entry != null) {
        final bytes = await File(entry.localPath).readAsBytes();
        final drive = ref.read(driveSyncServiceProvider);
        final ts = DateTime.now().toIso8601String().substring(0, 16).replaceAll(':', '-');
        await drive.saveAsNewCopyOnDrive('${entry.name}_mobile_$ts.portfolio', bytes);
        _snack('Copie de sauvegarde envoyée sur Google Drive.');
      }
    }
  }

  Future<void> _importLocalFile() async {
    // Use FileType.any because Android has no registered MIME type for `.portfolio`,
    // which causes FileType.custom(allowedExtensions: ['portfolio']) to gray out .portfolio files!
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    final bytes = picked.bytes ??
        (picked.path != null ? await File(picked.path!).readAsBytes() : null);
    if (bytes == null) {
      _snack('Impossible de lire le fichier sélectionné.');
      return;
    }

    final name = p.basenameWithoutExtension(picked.name);
    await _importBytesWithOptionalPassword(name, bytes);
  }

  Future<void> _openViaAndroidSaf() async {
    final doc = await NativeBridge.openSafDocument();
    if (doc == null) return;
    final name = p.basenameWithoutExtension(doc.name);
    await _importBytesWithOptionalPassword(
      name,
      doc.bytes,
      safUri: doc.uri,
    );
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
    String? password;
    if (PortfolioXmlCodec.isEncrypted(bytes)) {
      password = await _askPasswordDialog(title: 'Fichier .portfolio chiffré');
      if (password == null) return;
    }
    try {
      await ref.read(portfolioProvider.notifier).importPortfolioBytes(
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
            ? 'Portefeuille "$name" lié en direct via Android SAF !'
            : 'Portefeuille "$name" importé avec succès.',
      );
    } catch (e) {
      _snack('Échec import : $e');
    }
  }

  Future<void> _exportActiveFile() async {
    final entry = ref.read(portfolioProvider).activeEntry;
    if (entry == null) return;
    await Share.shareXFiles(
      [XFile(entry.localPath)],
      subject: '${entry.name}.portfolio',
    );
  }

  Future<void> _renamePortfolioDialog(PortfolioFileEntry entry) async {
    final ctrl = TextEditingController(text: entry.name);
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renommer le fichier .portfolio'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nouveau nom',
            hintText: 'ex: Mon Portefeuille',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Renommer')),
        ],
      ),
    );
      if (ok == true && ctrl.text.trim().isNotEmpty) {
        await ref.read(portfolioProvider.notifier).renamePortfolioFile(entry, ctrl.text.trim());
        _snack('Renommé en "${ctrl.text.trim()}".');
      }
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _createBlankPortfolioDialog() async {
    final nameCtrl = TextEditingController();
    final currCtrl = TextEditingController(text: 'EUR');
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouveau fichier .portfolio'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nom')),
            const SizedBox(height: 10),
            TextField(controller: currCtrl, decoration: const InputDecoration(labelText: 'Devise de base')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Créer')),
        ],
      ),
    );
      if (ok == true && nameCtrl.text.trim().isNotEmpty) {
        await ref.read(portfolioProvider.notifier).createBlankPortfolio(
              nameCtrl.text.trim(),
              currCtrl.text.trim().isEmpty ? 'EUR' : currCtrl.text.trim().toUpperCase(),
            );
      }
    } finally {
      nameCtrl.dispose();
      currCtrl.dispose();
    }
  }

  Future<void> _checkGitHubUpdate() async {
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
            ? 'Nouvelle version disponible : ${info.tagName} !'
            : 'Déjà à jour (v$_installedVersion).',
      );
    } catch (e) {
      if (!mounted) return;
      _updateUi(() => _isCheckingUpdate = false);
      _snack('Erreur vérification mise à jour : $e');
    }
  }

  Future<void> _installGitHubUpdate() async {
    final release = _latestRelease;
    if (release == null) return;
    _updateUi(() {
      _isDownloadingUpdate = true;
      _updateProgress = 0.0;
      _updateStatusText = 'Préparation du téléchargement...';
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
