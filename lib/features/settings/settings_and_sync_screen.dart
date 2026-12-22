import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../../core/l10n/generated/app_localizations.dart';
import '../../core/logging/app_logger.dart';
import '../../core/security/native_bridge.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../data/storage/portfolio_storage.dart';
import '../../data/sync/google_drive_sync_service.dart';
import '../../data/sync/webdav_sync_service.dart';
import '../../data/update/github_update_service.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/portfolio_crypto.dart';
import '../../domain/parser/portfolio_xml_codec.dart';
import '../../state/portfolio_providers.dart';

part 'widgets/settings_dialogs.dart';
part 'widgets/settings_sync_actions.dart';

class SettingsAndSyncScreen extends ConsumerStatefulWidget {
  static const bool isFossBuild = bool.fromEnvironment('FOSS_BUILD', defaultValue: false);

  const SettingsAndSyncScreen({super.key});

  @override
  ConsumerState<SettingsAndSyncScreen> createState() => _SettingsAndSyncScreenState();
}

class _SettingsAndSyncScreenState extends ConsumerState<SettingsAndSyncScreen> {
  String? _driveUserEmail;
  String? _webDavUrl;
  String _installedVersion = GitHubUpdateService.currentVersion;
  List<File> _snapshots = const [];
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
    _loadSnapshots();
    _loadInstalledVersion();
  }

  Future<void> _loadInstalledVersion() async {
    final v = await GitHubUpdateService.getInstalledVersion();
    if (mounted) setState(() => _installedVersion = v);
  }

  Future<void> _loadSnapshots() async {
    final snaps = await ref.read(portfolioProvider.notifier).listSnapshotsForActive();
    if (mounted) setState(() => _snapshots = snaps);
  }

  Future<void> _loadWebDavStatus() async {
    final creds = await ref.read(secureVaultProvider).readWebDavCredentials();
    if (mounted) setState(() => _webDavUrl = creds?.$1);
  }

  @override
  Widget build(BuildContext context) {
    final pState = ref.watch(portfolioProvider);
    final settings = ref.watch(appSettingsProvider);
    final drive = ref.read(driveSyncServiceProvider);
    final activeEntry = pState.activeEntry;
    final theme = Theme.of(context);

    final l10n = AppLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n?.settings ?? 'Paramètres')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
        children: [
          // 0. GitHub Release Auto-Updater Card (hidden in F-Droid / FOSS builds)
          if (!SettingsAndSyncScreen.isFossBuild) ...[
            Text(l10n?.updatesGithubSection ?? 'Mises à jour (GitHub)', style: theme.textTheme.titleLarge),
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
                            'Version installée : v$_installedVersion',
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            _latestRelease == null
                                ? 'Vérifiez la dernière release sur GitHub'
                                : _latestRelease!.isUpdateAvailable
                                    ? 'Nouvelle version disponible : ${_latestRelease!.tagName}'
                                    : 'Votre application est à jour (${_latestRelease!.tagName})',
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
                      label: Text(l10n?.checkForUpdates ?? 'Vérifier les mises à jour'),
                    ),
                    if (_latestRelease?.isUpdateAvailable == true &&
                        _latestRelease?.apkDownloadUrl != null)
                      FilledButton.icon(
                        onPressed: _isDownloadingUpdate ? null : _installGitHubUpdate,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text('Installer ${_latestRelease!.tagName}'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          ],

          // 1. AES-256 Encryption & Format Card
          Text('Chiffrement AES-256 & Format .portfolio', style: theme.textTheme.titleLarge),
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
                                'Chiffré en AES-256 + Protobuf',
                              PortfolioFileFormat.encryptedXml => 'Chiffré en AES-256 (XML)',
                              _ => 'Non chiffré (${_formatLabel(activeEntry?.format)})',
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
                                'Format binaire moderne chiffré AES-256 (rapide, compact, compatible PC)',
                              PortfolioFileFormat.encryptedXml =>
                                'Format XML chiffré AES-256 (compatible Portfolio Performance PC)',
                              _ =>
                                'Non chiffré — activez AES-256 + Protobuf avant de synchroniser sur le cloud',
                            },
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
                    FilledButton.icon(
                      onPressed: () => _configureEncryption(useProtobuf: true),
                      icon: Icon(
                        activeEntry?.format == PortfolioFileFormat.encryptedProtobuf
                            ? Icons.check_circle_rounded
                            : Icons.enhanced_encryption_rounded,
                        size: 18,
                      ),
                      label: Text(
                        activeEntry?.format == PortfolioFileFormat.encryptedProtobuf
                            ? 'AES-256 + Protobuf (actif)'
                            : 'Chiffrer AES-256 + Protobuf',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _configureEncryption(useProtobuf: false),
                      icon: Icon(
                        activeEntry?.format == PortfolioFileFormat.encryptedXml
                            ? Icons.check_circle_rounded
                            : Icons.lock_outline_rounded,
                        size: 18,
                      ),
                      label: Text(
                        activeEntry?.format == PortfolioFileFormat.encryptedXml
                            ? 'AES-256 XML (actif)'
                            : 'Chiffrer AES-256 (XML)',
                      ),
                    ),
                    if (activeEntry?.format.isEncrypted ?? false)
                      TextButton(
                        onPressed: () async {
                          final bio = ref.read(biometricLockServiceProvider);
                          if (bio.isPlatformSupported && await bio.isBiometricAvailable()) {
                            final ok = await bio.authenticate(
                              reason: 'Confirmez votre identité pour retirer le chiffrement AES-256',
                            );
                            if (!ok) {
                              _snack('Vérification annulée : chiffrement conservé.');
                              return;
                            }
                          } else if (activeEntry != null) {
                            final stored = await ref
                                .read(secureVaultProvider)
                                .readPortfolioPassword(activeEntry.id);
                            if (stored != null && stored.isNotEmpty) {
                              final entered = await _askPasswordDialog(
                                title: 'Confirmer le mot de passe AES-256 actuel',
                              );
                              if (entered == null || entered != stored) {
                                _snack('Mot de passe incorrect : chiffrement conservé.');
                                return;
                              }
                            }
                          }
                          await ref.read(portfolioProvider.notifier).convertActivePortfolioFormat(
                                targetFormat: PortfolioFileFormat.zip,
                              );
                          _snack('Fichier repassé en ZIP XML standard.');
                        },
                        child: const Text('Déchiffrer (ZIP standard)'),
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // 2. Google Drive Sync Card (hidden in FOSS / F-Droid builds)
          if (!SettingsAndSyncScreen.isFossBuild) ...[
          Text(l10n?.syncGoogleDrive ?? 'Synchronisation Google Drive', style: theme.textTheme.titleLarge),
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
                                ? 'Connecté : $_driveUserEmail'
                                : 'Non connecté à Google Drive',
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            activeEntry?.driveFileId != null
                                ? 'Fichier lié à Google Drive'
                                : 'Portefeuille local uniquement',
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
                        label: const Text('Se connecter'),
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
                        label: const Text('Synchroniser'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _browseDriveFiles,
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('Ouvrir depuis Drive'),
                      ),
                      TextButton(
                        onPressed: () async {
                          await drive.signOut();
                          setState(() => _driveUserEmail = null);
                        },
                        child: const Text('Déconnecter'),
                      ),
                    ],
                  ],
                ),
                const Divider(height: 22),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-synchro au lancement'),
                  subtitle: const Text(
                    'Vérifie automatiquement si le fichier Drive (PC) a changé à l\'ouverture',
                  ),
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
          Text('Synchronisation WebDAV / Nextcloud', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _webDavUrl != null ? 'Serveur : $_webDavUrl' : 'Non configuré (Nextcloud, kDrive, NAS...)',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'HTTPS obligatoire • Identifiants stockés dans le Keystore matériel.',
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
                      label: Text(_webDavUrl == null ? 'Configurer WebDAV' : 'Modifier serveur'),
                    ),
                    if (_webDavUrl != null) ...[
                      FilledButton.icon(
                        onPressed: _uploadToWebDav,
                        icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                        label: const Text('Envoyer'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _browseWebDavFiles,
                        icon: const Icon(Icons.cloud_download_rounded, size: 18),
                        label: const Text('Parcourir'),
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
              Text('Fichiers .portfolio (${pState.entries.length})', style: theme.textTheme.titleLarge),
              TextButton.icon(
                onPressed: _createBlankPortfolioDialog,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Nouveau'),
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
                        '${entry.safUri != null ? ' • SAF (In-Place)' : (entry.driveFileId != null ? ' • Drive' : ' • Local')}'
                        '${entry.hasUnsyncedChanges ? ' • Modifié' : ''}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Renommer',
                            icon: const Icon(Icons.edit_outlined, size: 19),
                            onPressed: () => _renamePortfolioDialog(entry),
                          ),
                          IconButton(
                            tooltip: 'Supprimer',
                            icon: const Icon(Icons.delete_outline_rounded, size: 19),
                            onPressed: () =>
                                ref.read(portfolioProvider.notifier).deletePortfolioFile(entry),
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
                  label: const Text('Importer .portfolio'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _exportActiveFile,
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: const Text('Exporter / Partager'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (Platform.isAndroid) ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: _openViaAndroidSaf,
                icon: const Icon(Icons.folder_shared_rounded, size: 18),
                label: const Text('Ouvrir via Android SAF (Syncthing / Nextcloud / Drive sans OAuth)'),
              ),
            ),
            const SizedBox(height: 6),
          ],
          TextButton.icon(
            onPressed: () => ref.read(portfolioProvider.notifier).loadNewDemoPortfolio(),
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: const Text('Générer un portefeuille de démonstration'),
          ),

          const SizedBox(height: 20),

          // 4b. Local Snapshots & 1-Tap Restore
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Snapshots locaux (${_snapshots.length}/5)', style: theme.textTheme.titleLarge),
              TextButton.icon(
                onPressed: () async {
                  await ref.read(portfolioProvider.notifier).createManualSnapshot();
                  await _loadSnapshots();
                  _snack('Snapshot local créé.');
                },
                icon: const Icon(Icons.save_alt_rounded, size: 18),
                label: const Text('Sauvegarder'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FintechCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _snapshots.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Les 5 dernières versions de ton fichier .portfolio sont archivées automatiquement avant chaque modification.',
                    ),
                  )
                : Column(
                    children: [
                      for (int i = 0; i < _snapshots.length; i++) ...[
                        if (i > 0) const Divider(indent: 16, endIndent: 16),
                        Builder(builder: (_) {
                          final snap = _snapshots[i];
                          final stat = snap.statSync();
                          final kb = (stat.size / 1024).toStringAsFixed(1);
                          final mod = stat.modified;
                          final label =
                              '${mod.day.toString().padLeft(2, '0')}/${mod.month.toString().padLeft(2, '0')}/${mod.year} à ${mod.hour.toString().padLeft(2, '0')}:${mod.minute.toString().padLeft(2, '0')}';
                          return ListTile(
                            leading: const Icon(Icons.history_rounded, color: AppColors.primaryLight),
                            title: Text('Snapshot du $label'),
                            subtitle: Text('$kb Ko'),
                            trailing: OutlinedButton(
                              onPressed: () => _confirmRestoreSnapshot(snap, label),
                              child: const Text('Restaurer'),
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
          ),

          const SizedBox(height: 20),

          // 5. Security, Appearance & Language
          Text('Sécurité, Apparence & Langue', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.fingerprint_rounded, color: AppColors.primaryLight),
                  title: const Text('Verrouillage par empreinte digitale'),
                  subtitle: const Text(
                    'Demande votre empreinte à l\'ouverture et au retour en premier plan',
                  ),
                  value: settings.biometricLockEnabled,
                  onChanged: _toggleBiometricLock,
                ),
                if (settings.biometricLockEnabled) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Biométrie stricte uniquement'),
                    subtitle: const Text('Refuse le repli vers le code PIN de l\'appareil'),
                    value: settings.biometricStrictOnly,
                    onChanged: (v) =>
                        ref.read(appSettingsProvider.notifier).setBiometricStrictOnly(v),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Verrouillage auto (inactivité)'),
                      DropdownButton<int>(
                        value: settings.inactivityTimeoutMinutes,
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('Jamais')),
                          DropdownMenuItem(value: 1, child: Text('1 min')),
                          DropdownMenuItem(value: 5, child: Text('5 min')),
                          DropdownMenuItem(value: 15, child: Text('15 min')),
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
                  title: const Text('Bloquer captures & aperçu récent'),
                  subtitle: const Text('Active Android FLAG_SECURE et le voile d\'arrière-plan'),
                  value: settings.screenshotProtectionEnabled,
                  onChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setScreenshotProtection(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mode discret'),
                  subtitle: const Text('Masque les montants en € (les % restent visibles)'),
                  value: settings.discreetMode,
                  onChanged: (_) => ref.read(appSettingsProvider.notifier).toggleDiscreetMode(),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mode discret au démarrage'),
                  subtitle: const Text('Démarre toujours l\'application avec les € masqués'),
                  value: settings.discreetOnLaunch,
                  onChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setDiscreetOnLaunch(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Secouer pour masquer / afficher'),
                  subtitle: const Text('Secouez le téléphone pour basculer le mode discret'),
                  value: settings.shakeToToggleDiscreet,
                  onChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setShakeToToggleDiscreet(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Widget Android discret (% uniquement)'),
                  subtitle: const Text('Affiche la courbe sparkline et le % sans le montant en €'),
                  value: settings.widgetDiscreetMode,
                  onChanged: (v) async {
                    await ref.read(appSettingsProvider.notifier).setWidgetDiscreetMode(v);
                    await ref.read(portfolioProvider.notifier).refreshHomeWidgetNow(
                          overrideDiscreet: v,
                        );
                  },
                ),
                const Divider(),
                const SizedBox(height: 8),
                Text('Thème', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                SegmentedButton<ThemeMode>(
                  segments: [
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text(l10n?.darkMode ?? 'Sombre'),
                      icon: const Icon(Icons.dark_mode_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text(l10n?.lightMode ?? 'Clair'),
                      icon: const Icon(Icons.light_mode_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeMode.system,
                      label: Text(l10n?.systemMode ?? 'Système'),
                    ),
                  ],
                  selected: {settings.themeMode},
                  onSelectionChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setThemeMode(v.first),
                ),
                const SizedBox(height: 16),
                Text(l10n?.language ?? 'Langue', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'sys', label: Text('Auto')),
                    ButtonSegment(value: 'fr', label: Text('FR')),
                    ButtonSegment(value: 'en', label: Text('EN')),
                    ButtonSegment(value: 'de', label: Text('DE')),
                  ],
                  selected: {settings.locale?.languageCode ?? 'sys'},
                  onSelectionChanged: (v) {
                    final code = v.first;
                    ref
                        .read(appSettingsProvider.notifier)
                        .setLocale(code == 'sys' ? null : Locale(code));
                  },
                ),
                const Divider(height: 24),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.bug_report_outlined, color: AppColors.primaryLight),
                  title: Text(l10n?.diagnosticsLogTitle ?? 'Journal diagnostic local'),
                  subtitle: Text(
                    '${AppLogger.entries.length} • ${l10n?.diagnosticsLogSubtitle ?? 'aucun montant ni mot de passe'}',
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
