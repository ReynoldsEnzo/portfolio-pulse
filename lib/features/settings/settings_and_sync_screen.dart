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

class SettingsAndSyncScreen extends ConsumerStatefulWidget {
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
          // 0. GitHub Release Auto-Updater Card
          Text('Mises à jour (GitHub)', style: theme.textTheme.titleLarge),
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
                      label: const Text('Vérifier les mises à jour'),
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
                            _formatLabel(activeEntry?.format),
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            (activeEntry?.format.isEncrypted ?? false)
                                ? 'Chiffré AES-256 (compatible Portfolio Performance PC)'
                                : 'Non chiffré — activez AES-256 avant de synchroniser sur le cloud',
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
                      onPressed: () => _configureEncryption(useProtobuf: false),
                      icon: const Icon(Icons.enhanced_encryption_rounded, size: 18),
                      label: const Text('Chiffrer AES-256 (XML)'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _configureEncryption(useProtobuf: true),
                      icon: const Icon(Icons.bolt_rounded, size: 18),
                      label: const Text('AES-256 + Protobuf'),
                    ),
                    if (activeEntry?.format.isEncrypted ?? false)
                      TextButton(
                        onPressed: () async {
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

          // 2. Google Drive Sync Card
          Text('Synchronisation Google Drive', style: theme.textTheme.titleLarge),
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
                  segments: const [
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text('Sombre'),
                      icon: Icon(Icons.dark_mode_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text('Clair'),
                      icon: Icon(Icons.light_mode_rounded, size: 16),
                    ),
                    ButtonSegment(value: ThemeMode.system, label: Text('Système')),
                  ],
                  selected: {settings.themeMode},
                  onSelectionChanged: (v) =>
                      ref.read(appSettingsProvider.notifier).setThemeMode(v.first),
                ),
                const SizedBox(height: 16),
                Text('Langue', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'sys', label: Text('Auto')),
                    ButtonSegment(value: 'fr', label: Text('Français')),
                    ButtonSegment(value: 'en', label: Text('English')),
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
                  title: const Text('Journal diagnostic local'),
                  subtitle: Text(
                    '${AppLogger.entries.length} événement(s) • aucun montant ni mot de passe',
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

  Future<void> _showDiagnosticsLogDialog() async {
    final text = AppLogger.exportAnonymizedText();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Journal diagnostic (anonymisé)'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              AppLogger.clear();
              Navigator.pop(ctx);
              setState(() {});
              _snack('Journal effacé.');
            },
            child: const Text('Effacer'),
          ),
          FilledButton.tonal(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (ctx.mounted) Navigator.pop(ctx);
              _snack('Journal copié dans le presse-papiers.');
            },
            child: const Text('Copier'),
          ),
        ],
      ),
    );
  }

  String _formatLabel(PortfolioFileFormat? f) {
    return switch (f) {
      PortfolioFileFormat.encryptedXml => 'AES-256 XML',
      PortfolioFileFormat.encryptedProtobuf => 'AES-256 Protobuf',
      PortfolioFileFormat.protobuf => 'Protobuf (PPPBV1)',
      PortfolioFileFormat.xml => 'XML clair',
      _ => 'ZIP XML',
    };
  }

  Future<void> _configureEncryption({required bool useProtobuf}) async {
    final pwd = await _askPasswordDialog(
      title: useProtobuf
          ? 'Chiffrer en AES-256 + Protobuf'
          : 'Chiffrer le fichier en AES-256',
      confirm: true,
    );
    if (pwd == null || pwd.isEmpty) return;

    await ref.read(portfolioProvider.notifier).convertActivePortfolioFormat(
          targetFormat: useProtobuf
              ? PortfolioFileFormat.encryptedProtobuf
              : PortfolioFileFormat.encryptedXml,
          password: pwd,
        );
    _snack('Portefeuille chiffré en AES-256 et mot de passe protégé dans le Keystore.');
  }

  Future<String?> _askPasswordDialog({
    required String title,
    bool confirm = false,
  }) async {
    final pwdCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? err;
    try {
      return await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pwdCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Mot de passe'),
              ),
              if (confirm) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Confirmer le mot de passe'),
                ),
              ],
              if (err != null) ...[
                const SizedBox(height: 8),
                Text(err!, style: const TextStyle(color: AppColors.loss, fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final p1 = pwdCtrl.text;
                if (p1.length < 4) {
                  setLocal(() => err = 'Minimum 4 caractères.');
                  return;
                }
                if (confirm && p1 != confirmCtrl.text) {
                  setLocal(() => err = 'Les mots de passe ne correspondent pas.');
                  return;
                }
                Navigator.pop(ctx, p1);
              },
              child: const Text('Valider'),
            ),
          ],
        ),
      ),
    );
    } finally {
      pwdCtrl.dispose();
      confirmCtrl.dispose();
    }
  }

  Future<void> _configureWebDavDialog() async {
    final existing = await ref.read(secureVaultProvider).readWebDavCredentials();
    if (!mounted) return;
    final urlCtrl = TextEditingController(text: existing?.$1 ?? 'https://');
    final userCtrl = TextEditingController(text: existing?.$2 ?? '');
    final passCtrl = TextEditingController(text: existing?.$3 ?? '');
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Serveur WebDAV (HTTPS)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'URL dossier WebDAV (https://...)',
                  hintText: 'https://cloud.exemple.fr/remote.php/dav/files/user/Portfolio/',
                ),
              ),
              const SizedBox(height: 10),
              TextField(controller: userCtrl, decoration: const InputDecoration(labelText: 'Utilisateur')),
              const SizedBox(height: 10),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Mot de passe / App Password'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );

      if (ok == true) {
        final url = urlCtrl.text.trim();
        if (!url.toLowerCase().startsWith('https://')) {
          _snack('Sécurité : seule une URL HTTPS chiffrée est acceptée.');
          return;
        }
        await ref.read(secureVaultProvider).saveWebDavCredentials(
              url: url,
              username: userCtrl.text.trim(),
              password: passCtrl.text,
            );
        setState(() => _webDavUrl = url);
        _snack('Serveur WebDAV enregistré dans le coffre sécurisé.');
      }
    } finally {
      urlCtrl.dispose();
      userCtrl.dispose();
      passCtrl.dispose();
    }
  }

  Future<void> _uploadToWebDav({bool ignoreEtag = false}) async {
    final creds = await ref.read(secureVaultProvider).readWebDavCredentials();
    final entry = ref.read(portfolioProvider).activeEntry;
    if (creds == null || entry == null) return;
    final ext = entry.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
    final targetHref = entry.webdavHref ?? '${entry.name}$ext';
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
            etag: newEtag ?? entry.webdavEtag,
          );
      _snack('Envoyé avec succès sur WebDAV (${entry.name}$ext).');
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
      setState(() => _driveUserEmail = user.email);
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
    setState(() => _isCheckingUpdate = true);
    try {
      final info = await ref.read(githubUpdateServiceProvider).checkForUpdate();
      if (!mounted) return;
      setState(() {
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
      setState(() => _isCheckingUpdate = false);
      _snack('Erreur vérification mise à jour : $e');
    }
  }

  Future<void> _installGitHubUpdate() async {
    final release = _latestRelease;
    if (release == null) return;
    setState(() {
      _isDownloadingUpdate = true;
      _updateProgress = 0.0;
      _updateStatusText = 'Préparation du téléchargement...';
    });
    try {
      await ref.read(githubUpdateServiceProvider).downloadVerifyAndInstall(
            release,
            onProgress: (p, status) {
              if (mounted) {
                setState(() {
                  _updateProgress = p;
                  _updateStatusText = status;
                });
              }
            },
          );
      if (mounted) {
        setState(() => _isDownloadingUpdate = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isDownloadingUpdate = false);
      _snack('$e');
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _confirmRestoreSnapshot(File snap, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restaurer ce snapshot ?'),
        content: Text(
          'Votre portefeuille actuel sera sauvegardé automatiquement avant de restaurer la version du $label.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restaurer')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await ref.read(portfolioProvider.notifier).restoreSnapshot(snap);
        await _loadSnapshots();
        _snack('Snapshot du $label restauré avec succès.');
      } catch (e) {
        _snack('Impossible de restaurer : $e');
      }
    }
  }
}
