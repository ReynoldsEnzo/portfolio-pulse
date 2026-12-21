import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show PlatformDispatcher;
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/formatting/formatters.dart';
import '../core/logging/app_logger.dart';
import '../core/security/biometric_lock_service.dart';
import '../core/security/native_bridge.dart';
import '../core/security/secure_vault_service.dart';
import '../data/quotes/quote_service.dart';
import '../data/storage/portfolio_storage.dart';
import '../data/sync/google_drive_sync_service.dart';
import '../data/sync/webdav_sync_service.dart';
import '../data/update/github_update_service.dart';
import '../domain/engine/portfolio_analytics.dart';
import '../domain/models/portfolio_models.dart';
import '../domain/parser/portfolio_crypto.dart';
import '../domain/parser/portfolio_xml_codec.dart';

// =============================================================================
// APP SETTINGS (Theme, Locale, Discreet Mode)
// =============================================================================

class AppSettingsState {
  final ThemeMode themeMode;
  final Locale? locale; // null = system default
  final bool discreetMode;
  final bool discreetOnLaunch;
  final bool shakeToToggleDiscreet;
  final bool autoSyncDriveOnLaunch;
  final bool widgetDiscreetMode;
  final bool biometricLockEnabled;
  final bool biometricStrictOnly;
  final bool screenshotProtectionEnabled;
  final int inactivityTimeoutMinutes; // 0 = disabled, 1, 5, 15
  final bool isLoaded;

  const AppSettingsState({
    this.themeMode = ThemeMode.dark,
    this.locale,
    this.discreetMode = false,
    this.discreetOnLaunch = false,
    this.shakeToToggleDiscreet = true,
    this.autoSyncDriveOnLaunch = true,
    this.widgetDiscreetMode = false,
    this.biometricLockEnabled = false,
    this.biometricStrictOnly = false,
    this.screenshotProtectionEnabled = true,
    this.inactivityTimeoutMinutes = 5,
    this.isLoaded = false,
  });

  AppSettingsState copyWith({
    ThemeMode? themeMode,
    Locale? locale,
    bool clearLocale = false,
    bool? discreetMode,
    bool? discreetOnLaunch,
    bool? shakeToToggleDiscreet,
    bool? autoSyncDriveOnLaunch,
    bool? widgetDiscreetMode,
    bool? biometricLockEnabled,
    bool? biometricStrictOnly,
    bool? screenshotProtectionEnabled,
    int? inactivityTimeoutMinutes,
    bool? isLoaded,
  }) {
    return AppSettingsState(
      themeMode: themeMode ?? this.themeMode,
      locale: clearLocale ? null : (locale ?? this.locale),
      discreetMode: discreetMode ?? this.discreetMode,
      discreetOnLaunch: discreetOnLaunch ?? this.discreetOnLaunch,
      shakeToToggleDiscreet: shakeToToggleDiscreet ?? this.shakeToToggleDiscreet,
      autoSyncDriveOnLaunch: autoSyncDriveOnLaunch ?? this.autoSyncDriveOnLaunch,
      widgetDiscreetMode: widgetDiscreetMode ?? this.widgetDiscreetMode,
      biometricLockEnabled: biometricLockEnabled ?? this.biometricLockEnabled,
      biometricStrictOnly: biometricStrictOnly ?? this.biometricStrictOnly,
      screenshotProtectionEnabled:
          screenshotProtectionEnabled ?? this.screenshotProtectionEnabled,
      inactivityTimeoutMinutes:
          inactivityTimeoutMinutes ?? this.inactivityTimeoutMinutes,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

class AppSettingsNotifier extends StateNotifier<AppSettingsState> {
  AppSettingsNotifier() : super(const AppSettingsState()) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final themeStr = prefs.getString('app_theme_mode') ?? 'dark';
    final localeStr = prefs.getString('app_locale');
    final discreetOnLaunch = prefs.getBool('app_discreet_on_launch') ?? false;
    final discreet = discreetOnLaunch ? true : (prefs.getBool('app_discreet_mode') ?? false);
    final shakeDiscreet = prefs.getBool('app_shake_discreet') ?? true;
    final autoSyncDrive = prefs.getBool('app_auto_sync_drive') ?? true;
    final widgetDiscreet = prefs.getBool('app_widget_discreet') ?? false;
    final biometricLock = prefs.getBool('app_biometric_lock') ?? false;
    final biometricStrict = prefs.getBool('app_biometric_strict') ?? false;
    final screenshotProtection = prefs.getBool('app_screenshot_protection') ?? true;
    final timeoutMin = prefs.getInt('app_inactivity_timeout') ?? 5;

    final themeMode = switch (themeStr) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
    final resolvedLocale = localeStr != null && localeStr.isNotEmpty ? Locale(localeStr) : null;
    AppFormatters.defaultLocale = _resolveFormatterLocale(resolvedLocale);
    state = AppSettingsState(
      themeMode: themeMode,
      locale: resolvedLocale,
      discreetMode: discreet,
      discreetOnLaunch: discreetOnLaunch,
      shakeToToggleDiscreet: shakeDiscreet,
      autoSyncDriveOnLaunch: autoSyncDrive,
      widgetDiscreetMode: widgetDiscreet,
      biometricLockEnabled: biometricLock,
      biometricStrictOnly: biometricStrict,
      screenshotProtectionEnabled: screenshotProtection,
      inactivityTimeoutMinutes: timeoutMin,
      isLoaded: true,
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_theme_mode', mode.name);
  }

  static String _resolveFormatterLocale(Locale? explicitLocale) {
    final lang = (explicitLocale ?? PlatformDispatcher.instance.locale).languageCode.toLowerCase();
    return switch (lang) {
      'en' => 'en_US',
      'de' => 'de_DE',
      _ => 'fr_FR',
    };
  }

  Future<void> setLocale(Locale? locale) async {
    AppFormatters.defaultLocale = _resolveFormatterLocale(locale);
    state = state.copyWith(locale: locale, clearLocale: locale == null);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_locale', locale?.languageCode ?? '');
  }

  Future<void> toggleDiscreetMode() async {
    final next = !state.discreetMode;
    state = state.copyWith(discreetMode: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_discreet_mode', next);
  }

  Future<void> setDiscreetOnLaunch(bool enabled) async {
    state = state.copyWith(
      discreetOnLaunch: enabled,
      discreetMode: enabled ? true : state.discreetMode,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_discreet_on_launch', enabled);
  }

  Future<void> setShakeToToggleDiscreet(bool enabled) async {
    state = state.copyWith(shakeToToggleDiscreet: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_shake_discreet', enabled);
    await NativeBridge.setShakeDetectorEnabled(enabled);
  }

  Future<void> setAutoSyncDriveOnLaunch(bool enabled) async {
    state = state.copyWith(autoSyncDriveOnLaunch: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_auto_sync_drive', enabled);
  }

  Future<void> setWidgetDiscreetMode(bool enabled) async {
    state = state.copyWith(widgetDiscreetMode: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_widget_discreet', enabled);
  }

  Future<void> setBiometricLockEnabled(bool enabled) async {
    state = state.copyWith(biometricLockEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_biometric_lock', enabled);
  }

  Future<void> setBiometricStrictOnly(bool strict) async {
    state = state.copyWith(biometricStrictOnly: strict);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_biometric_strict', strict);
  }

  Future<void> setScreenshotProtection(bool enabled) async {
    state = state.copyWith(screenshotProtectionEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_screenshot_protection', enabled);
    await NativeBridge.setFlagSecure(enabled);
  }

  Future<void> setInactivityTimeout(int minutes) async {
    state = state.copyWith(inactivityTimeoutMinutes: minutes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('app_inactivity_timeout', minutes);
  }
}

final appSettingsProvider =
    StateNotifierProvider<AppSettingsNotifier, AppSettingsState>((ref) => AppSettingsNotifier());

// =============================================================================
// REPOSITORIES & SERVICES
// =============================================================================

final storageRepositoryProvider = Provider((ref) => PortfolioStorageRepository());
final liveQuoteServiceProvider = Provider((ref) {
  final svc = LiveQuoteService();
  ref.onDispose(svc.close);
  return svc;
});
final driveSyncServiceProvider = Provider((ref) => GoogleDriveSyncService());
final webDavSyncServiceProvider = Provider((ref) {
  final svc = WebDavSyncService();
  ref.onDispose(svc.close);
  return svc;
});
final githubUpdateServiceProvider = Provider((ref) {
  final svc = GitHubUpdateService();
  ref.onDispose(svc.close);
  return svc;
});
final biometricLockServiceProvider = Provider((ref) => BiometricLockService());
final secureVaultProvider = Provider((ref) => SecureVaultService());

// =============================================================================
// ACTIVE PORTFOLIO STATE & CONTROLLER
// =============================================================================

class PortfolioState {
  final bool isLoading;
  final bool isUpdatingQuotes;
  final bool isSyncing;
  final PortfolioClient? client;
  final PortfolioFileEntry? activeEntry;
  final List<PortfolioFileEntry> entries;
  final ReportingPeriod period;
  final DateTime? customStartDate;
  final String? selectedPortfolioUuid;
  final String? selectedAccountUuid;
  final SyncResult? pendingDriveConflict;
  final String? pendingSafConflict;
  final int revision; // incremented on every mutation to trigger derived recomputes
  final String? errorMessage;

  const PortfolioState({
    this.isLoading = true,
    this.isUpdatingQuotes = false,
    this.isSyncing = false,
    this.client,
    this.activeEntry,
    this.entries = const [],
    this.period = ReportingPeriod.p1Y,
    this.customStartDate,
    this.selectedPortfolioUuid,
    this.selectedAccountUuid,
    this.pendingDriveConflict,
    this.pendingSafConflict,
    this.revision = 0,
    this.errorMessage,
  });

  bool get hasScopeFilter =>
      selectedPortfolioUuid != null || selectedAccountUuid != null;

  PortfolioState copyWith({
    bool? isLoading,
    bool? isUpdatingQuotes,
    bool? isSyncing,
    PortfolioClient? client,
    PortfolioFileEntry? activeEntry,
    List<PortfolioFileEntry>? entries,
    ReportingPeriod? period,
    DateTime? customStartDate,
    String? selectedPortfolioUuid,
    String? selectedAccountUuid,
    bool clearScopeFilter = false,
    SyncResult? pendingDriveConflict,
    bool clearPendingConflict = false,
    String? pendingSafConflict,
    bool clearSafConflict = false,
    int? revision,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PortfolioState(
      isLoading: isLoading ?? this.isLoading,
      isUpdatingQuotes: isUpdatingQuotes ?? this.isUpdatingQuotes,
      isSyncing: isSyncing ?? this.isSyncing,
      client: client ?? this.client,
      activeEntry: activeEntry ?? this.activeEntry,
      entries: entries ?? this.entries,
      period: period ?? this.period,
      customStartDate: customStartDate ?? this.customStartDate,
      selectedPortfolioUuid:
          clearScopeFilter ? null : (selectedPortfolioUuid ?? this.selectedPortfolioUuid),
      selectedAccountUuid:
          clearScopeFilter ? null : (selectedAccountUuid ?? this.selectedAccountUuid),
      pendingDriveConflict: clearPendingConflict
          ? null
          : (pendingDriveConflict ?? this.pendingDriveConflict),
      pendingSafConflict: clearSafConflict
          ? null
          : (pendingSafConflict ?? this.pendingSafConflict),
      revision: revision ?? this.revision,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class PortfolioController extends StateNotifier<PortfolioState> {
  final PortfolioStorageRepository _storage;
  final LiveQuoteService _quotes;
  final GoogleDriveSyncService _drive;
  final SecureVaultService _vault;
  String? _activePassword;

  PortfolioController(
    this._storage,
    this._quotes,
    this._drive, {
    SecureVaultService? vault,
    bool autoInit = true,
  })  : _vault = vault ?? SecureVaultService(),
        super(const PortfolioState()) {
    if (autoInit) {
      initialize();
    }
  }

  Future<void> initialize() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      var entries = await _storage.listEntries();
      if (entries.isEmpty) {
        final (demoEntry, demoClient) = await _storage.createDemoPortfolio();
        entries = [demoEntry];
        state = state.copyWith(
          isLoading: false,
          client: demoClient,
          activeEntry: demoEntry,
          entries: entries,
          revision: state.revision + 1,
        );
        return;
      }

      final activeId = await _storage.getActivePortfolioId();
      final selected = entries.firstWhere(
        (e) => e.id == activeId,
        orElse: () => entries.first,
      );
      final savedPwd = selected.format.isEncrypted
          ? await _vault.readPortfolioPassword(selected.id)
          : null;
      _activePassword = savedPwd;
      final decoded = await _storage.loadFromEntry(selected, password: savedPwd);
      final refreshedEntries = await _storage.listEntries();
      final refreshedSelected = refreshedEntries.firstWhere(
        (e) => e.id == selected.id,
        orElse: () => selected,
      );
      state = state.copyWith(
        isLoading: false,
        client: decoded.client,
        activeEntry: refreshedSelected,
        entries: refreshedEntries,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, refreshedSelected));
      unawaited(_maybeAutoSyncDriveOnLaunch(refreshedSelected));
    } catch (e) {
      AppLogger.error('PortfolioController', 'initialize failed', e);
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> _maybeAutoSyncDriveOnLaunch(PortfolioFileEntry entry) async {
    if (entry.driveFileId == null || !_drive.isPlatformSupported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final autoSync = prefs.getBool('app_auto_sync_drive') ?? true;
      if (!autoSync) return;
      final res = await syncWithGoogleDrive();
      if (res.status == SyncStatus.conflict) {
        state = state.copyWith(pendingDriveConflict: res);
      }
    } catch (e) {
      AppLogger.warn('DriveSync', 'Auto-sync on launch failed', e);
    }
  }

  Future<void> refreshHomeWidgetNow({bool? overrideDiscreet}) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client != null && entry != null) {
      await _syncHomeWidget(client, entry, overrideDiscreet: overrideDiscreet);
    }
  }

  Future<void> _syncHomeWidget(
    PortfolioClient client,
    PortfolioFileEntry entry, {
    bool? overrideDiscreet,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final widgetDiscreet = overrideDiscreet ?? (prefs.getBool('app_widget_discreet') ?? false);
      final period = state.period;
      final customStart = state.customStartDate;
      final now = DateTime.now();

      // Offload widget analytics computation to a background isolate so startup
      // and mutations NEVER double-compute on the UI thread!
      final widgetData = await Isolate.run(() {
        final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
        final start = PortfolioAnalyticsEngine.resolvePeriodStart(
          client,
          period,
          now,
          customStartDate: customStart,
        );
        final perf = PortfolioAnalyticsEngine.computePerformance(
          client,
          startDate: start,
          endDate: now,
        );

        final raw = perf.series;
        final spark = <double>[];
        if (raw.length >= 2) {
          final count = raw.length <= 24 ? raw.length : 24;
          final step = (raw.length - 1) / (count - 1);
          for (int i = 0; i < count; i++) {
            spark.add(raw[(i * step).round()].cumulativeTtwror * 100.0);
          }
        }
        return (
          totalWealthBase: stmt.totalWealthBase,
          baseCurrency: stmt.baseCurrency,
          dailyRatio: stmt.totalDailyChangeRatio,
          ttwror: perf.ttwror,
          spark: spark,
        );
      });

      final dailyStr = '24h ${AppFormatters.percent(widgetData.dailyRatio)}';
      await NativeBridge.updateHomeWidget(
        name: entry.name,
        wealth: widgetDiscreet
            ? AppFormatters.percent(widgetData.ttwror)
            : AppFormatters.currency(widgetData.totalWealthBase, currencyCode: widgetData.baseCurrency),
        perf: widgetDiscreet
            ? 'Mode discret • TTWROR'
            : 'TTWROR ${AppFormatters.percent(widgetData.ttwror)}',
        daily: dailyStr,
        updated: AppFormatters.dateShort(now),
        sparkline: widgetData.spark,
        discreet: widgetDiscreet,
        isPerfNegative: widgetData.ttwror < 0,
        isDailyNegative: widgetData.dailyRatio < 0,
      );
    } catch (e) {
      AppLogger.warn('HomeWidget', 'Widget refresh failed', e);
    }
  }

  void setPeriod(ReportingPeriod period) {
    state = state.copyWith(period: period);
  }

  void setCustomStartDate(DateTime startDate) {
    state = state.copyWith(
      period: ReportingPeriod.custom,
      customStartDate: DateTime(startDate.year, startDate.month, startDate.day),
    );
  }

  void setScopeFilter({String? portfolioUuid, String? accountUuid}) {
    if (portfolioUuid == null && accountUuid == null) {
      state = state.copyWith(clearScopeFilter: true);
    } else {
      state = state.copyWith(
        clearScopeFilter: true,
      ).copyWith(
        selectedPortfolioUuid: portfolioUuid,
        selectedAccountUuid: accountUuid,
      );
    }
  }

  void clearPendingConflict() {
    state = state.copyWith(clearPendingConflict: true);
  }

  Future<List<File>> listSnapshotsForActive() async {
    final entry = state.activeEntry;
    if (entry == null) return const [];
    return _storage.listBackupsFor(entry.id);
  }

  Future<void> createManualSnapshot() async {
    final entry = state.activeEntry;
    if (entry == null) return;
    await _storage.createManualBackup(entry);
  }

  Future<void> restoreSnapshot(File backupFile) async {
    final entry = state.activeEntry;
    if (entry == null) return;
    final (updated, decoded) = await _storage.restoreBackup(
      entry,
      backupFile,
      password: _activePassword,
    );
    final entries = await _storage.listEntries();
    state = state.copyWith(
      client: decoded.client,
      activeEntry: updated,
      entries: entries,
      clearScopeFilter: true,
      revision: state.revision + 1,
    );
    unawaited(_syncHomeWidget(decoded.client, updated));
  }

  Future<void> _persistMutation({
    bool markUnsynced = true,
    bool forceOverwriteSaf = false,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;
    try {
      final updatedEntry = await _storage.saveClient(
        entry,
        client,
        password: _activePassword,
        markUnsynced: markUnsynced,
        forceOverwriteSaf: forceOverwriteSaf,
      );
      final entries = await _storage.listEntries();
      state = state.copyWith(
        activeEntry: updatedEntry,
        entries: entries,
        clearSafConflict: true,
        clearError: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(client, updatedEntry));
    } on SafConflictException catch (e) {
      AppLogger.warn('SAF', 'External modification conflict detected', e);
      final entries = await _storage.listEntries();
      state = state.copyWith(
        activeEntry: e.entry,
        entries: entries,
        pendingSafConflict: e.message,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(client, e.entry));
    } catch (e) {
      AppLogger.error('Storage', 'Save mutation failed', e);
      state = state.copyWith(
        errorMessage: 'Échec d\'enregistrement : $e',
        revision: state.revision + 1,
      );
      rethrow;
    }
  }

  void clearSafConflict() {
    state = state.copyWith(clearSafConflict: true);
  }

  /// Resolves a SAF conflict by reloading the external file (PC/Syncthing/Nextcloud) in-place.
  Future<void> resolveSafConflictKeepExternal({String? password}) async {
    final entry = state.activeEntry;
    if (entry == null || entry.safUri == null) return;
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final pwd = password ?? _activePassword;
      final decoded = await _storage.loadFromEntry(entry, password: pwd);
      final entries = await _storage.listEntries();
      final updated = entries.firstWhere((e) => e.id == entry.id, orElse: () => entry);
      if (pwd != null && updated.format.isEncrypted) {
        _activePassword = pwd;
        await _vault.savePortfolioPassword(updated.id, pwd);
      }
      state = state.copyWith(
        isSyncing: false,
        client: decoded.client,
        activeEntry: updated,
        entries: entries,
        clearSafConflict: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, updated));
    } catch (e) {
      AppLogger.error('SAF', 'Reload external SAF document failed', e);
      state = state.copyWith(isSyncing: false, errorMessage: 'Erreur SAF : $e');
      rethrow;
    }
  }

  /// Resolves a SAF conflict by forcing the mobile version onto the linked SAF document.
  Future<void> resolveSafConflictForceLocal() async {
    await _persistMutation(markUnsynced: false, forceOverwriteSaf: true);
  }

  /// Updates the active portfolio's WebDAV href & ETag metadata atomically in the registry.
  Future<void> updateActiveEntryWebDav({
    required String href,
    required String? etag,
  }) async {
    final entry = state.activeEntry;
    if (entry == null) return;
    final updated = await _storage.updateEntryMetadata(
      entry.id,
      (curr) => curr.copyWith(
        webdavHref: href,
        webdavEtag: etag,
        hasUnsyncedChanges: false,
      ),
    );
    if (updated != null) {
      final entries = await _storage.listEntries();
      state = state.copyWith(activeEntry: updated, entries: entries);
    }
  }

  /// Replaces the active portfolio file bytes in-place (e.g., on WebDAV 412 conflict reload).
  Future<void> replaceActivePortfolioBytes({
    required Uint8List bytes,
    String? password,
    String? webdavHref,
    String? webdavEtag,
    String? driveFileId,
    String? driveMd5,
    DateTime? driveModifiedTime,
  }) async {
    final entry = state.activeEntry;
    if (entry == null) return;
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final pwd = password ?? _activePassword;
      final decoded = await Isolate.run(
        () => PortfolioXmlCodec.decodeBytes(bytes, password: pwd),
      );
      await _storage.hydrateFxRatesCache(decoded.client);
      final updated = await _storage.replaceFileBytesAtomic(
        entry,
        bytes,
        format: decoded.format,
        driveFileId: driveFileId ?? entry.driveFileId,
        webdavHref: webdavHref ?? entry.webdavHref,
        webdavEtag: webdavEtag ?? entry.webdavEtag,
        lastSyncedMd5: driveMd5,
        lastSyncedRemoteModified: driveModifiedTime,
        hasUnsyncedChanges: false,
      );
      if (pwd != null && updated.format.isEncrypted) {
        _activePassword = pwd;
        await _vault.savePortfolioPassword(updated.id, pwd);
      }
      final entries = await _storage.listEntries();
      state = state.copyWith(
        isSyncing: false,
        client: decoded.client,
        activeEntry: updated,
        entries: entries,
        clearPendingConflict: true,
        clearSafConflict: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, updated));
    } catch (e) {
      AppLogger.error('Storage', 'In-place portfolio replace failed', e);
      state = state.copyWith(isSyncing: false, errorMessage: 'Erreur remplacement : $e');
      rethrow;
    }
  }

  /// Changes the storage format of the active portfolio (e.g. ZIP -> AES-256 Encrypted XML
  /// or Binary Protobuf) and saves the password in the hardware-backed Keystore/Keychain.
  Future<void> convertActivePortfolioFormat({
    required PortfolioFileFormat targetFormat,
    String? password,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;

    final updatedEntry = entry.copyWith(format: targetFormat);
    if (targetFormat.isEncrypted) {
      if (password == null || password.isEmpty) {
        throw ArgumentError('Password required for AES-256 encryption');
      }
      _activePassword = password;
      await _vault.savePortfolioPassword(entry.id, password);
    } else {
      _activePassword = null;
      await _vault.deletePortfolioPassword(entry.id);
    }

    final saved = await _storage.saveClient(
      updatedEntry,
      client,
      password: _activePassword,
      markUnsynced: true,
    );
    final entries = await _storage.listEntries();
    state = state.copyWith(
      activeEntry: saved,
      entries: entries,
      revision: state.revision + 1,
    );
  }

  // ---------------------------------------------------------------------------
  // PORTFOLIO FILE MANAGEMENT
  // ---------------------------------------------------------------------------

  Future<void> switchPortfolio(PortfolioFileEntry entry, {String? password}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final pwd = password ??
          (entry.format.isEncrypted ? await _vault.readPortfolioPassword(entry.id) : null);
      final decoded = await _storage.loadFromEntry(entry, password: pwd);
      _activePassword = pwd;
      if (pwd != null && entry.format.isEncrypted) {
        await _vault.savePortfolioPassword(entry.id, pwd);
      }
      await _storage.setActivePortfolioId(entry.id);
      state = state.copyWith(
        isLoading: false,
        client: decoded.client,
        activeEntry: entry,
        clearScopeFilter: true,
        clearPendingConflict: true,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(decoded.client, entry));
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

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
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final (entry, client) = await _storage.importBytes(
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
      _activePassword = password;
      if (password != null && entry.format.isEncrypted) {
        await _vault.savePortfolioPassword(entry.id, password);
      }
      final entries = await _storage.listEntries();
      state = state.copyWith(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: entries,
        revision: state.revision + 1,
      );
      unawaited(_syncHomeWidget(client, entry));
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: 'Erreur d\'import : $e');
      rethrow;
    }
  }

  Future<void> createBlankPortfolio(String name, String baseCurrency) async {
    final (entry, client) = await _storage.createBlankPortfolio(name, baseCurrency: baseCurrency);
    final entries = await _storage.listEntries();
    state = state.copyWith(
      client: client,
      activeEntry: entry,
      entries: entries,
      revision: state.revision + 1,
    );
  }

  Future<void> loadNewDemoPortfolio() async {
    final (entry, client) = await _storage.createDemoPortfolio();
    final entries = await _storage.listEntries();
    state = state.copyWith(
      client: client,
      activeEntry: entry,
      entries: entries,
      revision: state.revision + 1,
    );
  }

  Future<void> renamePortfolioFile(PortfolioFileEntry entry, String newName) async {
    final updated = await _storage.renameEntry(entry, newName);
    final entries = await _storage.listEntries();
    final isActive = state.activeEntry?.id == entry.id;
    state = state.copyWith(
      activeEntry: isActive ? updated : state.activeEntry,
      entries: entries,
    );
    if (isActive && state.client != null) {
      unawaited(_syncHomeWidget(state.client!, updated));
    }
  }

  Future<void> deletePortfolioFile(PortfolioFileEntry entry) async {
    await _storage.deleteEntry(entry);
    await _vault.deletePortfolioPassword(entry.id);
    final remaining = await _storage.listEntries();
    if (remaining.isEmpty) {
      await loadNewDemoPortfolio();
      return;
    }
    if (state.activeEntry?.id == entry.id) {
      await switchPortfolio(remaining.first);
    }
    state = state.copyWith(entries: remaining);
  }

  // ---------------------------------------------------------------------------
  // TRANSACTIONS CRUD
  // ---------------------------------------------------------------------------

  Future<void> addBuyOrSell({
    required Portfolio portfolio,
    Account? account,
    required Security security,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    PortfolioTransaction? existingTx,
    Portfolio? originalPortfolio,
    Account? originalAccount,
    AccountTransaction? originalAccountTx,
    bool persist = true,
  }) async {
    final client = state.client;
    if (client == null) return;

    // Remove the original transaction from its ORIGINAL container (prevents duplication
    // if the user moved the tx to a different portfolio or switched from account -> security!)
    if (existingTx != null) {
      final ownerPort = originalPortfolio ??
          client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == existingTx.uuid))
              .firstOrNull ??
          portfolio;
      await deletePortfolioTransaction(ownerPort, existingTx, persist: false);
    } else if (originalAccountTx != null) {
      final ownerAcc = originalAccount ??
          client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == originalAccountTx.uuid))
              .firstOrNull;
      if (ownerAcc != null) {
        await deleteAccountTransaction(ownerAcc, originalAccountTx, persist: false);
      }
    }

    // Preserve any existing GROSS_VALUE forex units (embedded broker FX rate!)
    final preservedGrossUnits = existingTx?.units
            .where((u) => u.type == TransactionUnitType.grossValue)
            .toList() ??
        const <TransactionUnit>[];

    final units = <TransactionUnit>[...preservedGrossUnits];
    if (fees > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(fees),
      ));
    }
    if (taxes > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(taxes),
      ));
    }

    final pTx = PortfolioTransaction(
      uuid: existingTx?.uuid,
      date: date,
      currencyCode: currencyCode,
      amountRaw: PpScale.doubleToAmount(totalAmount),
      sharesRaw: PpScale.doubleToShares(shares),
      type: type,
      securityUuid: security.uuid,
      note: note,
      source: existingTx?.source,
      units: units,
      updatedAt: DateTime.now(),
      preservedProtobufFields: existingTx?.preservedProtobufFields,
    );

    if ((type == PortfolioTransactionType.buy || type == PortfolioTransactionType.sell) &&
        account != null) {
      final aTx = AccountTransaction(
        date: date,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(totalAmount),
        sharesRaw: PpScale.doubleToShares(shares),
        type: type == PortfolioTransactionType.buy
            ? AccountTransactionType.buy
            : AccountTransactionType.sell,
        securityUuid: security.uuid,
        note: note,
        source: existingTx?.source,
        updatedAt: DateTime.now(),
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portfolio.uuid,
        portfolioTransactionUuid: pTx.uuid,
        accountUuid: account.uuid,
        accountTransactionUuid: aTx.uuid,
      );
      pTx.crossEntry = cross;
      aTx.crossEntry = cross;
      account.transactions.add(aTx);
    }

    portfolio.transactions.add(pTx);
    if (persist) await _persistMutation();
  }

  Future<void> addAccountTransaction({
    required Account account,
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? securityUuid,
    double shares = 0.0,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    Account? transferTargetAccount,
    AccountTransaction? existingTx,
    Account? originalAccount,
    Portfolio? originalPortfolio,
    PortfolioTransaction? originalPortfolioTx,
  }) async {
    final client = state.client;
    if (client == null) return;

    // Remove the original transaction from its ORIGINAL container (prevents duplication/orphans!)
    if (originalPortfolioTx != null) {
      final ownerPort = originalPortfolio ??
          client.portfolios
              .where((p) => p.transactions.any((t) => t.uuid == originalPortfolioTx.uuid))
              .firstOrNull;
      if (ownerPort != null) {
        await deletePortfolioTransaction(ownerPort, originalPortfolioTx, persist: false);
      }
    } else if (existingTx != null) {
      final ownerAcc = originalAccount ??
          client.accounts
              .where((a) => a.transactions.any((t) => t.uuid == existingTx.uuid))
              .firstOrNull ??
          account;
      await deleteAccountTransaction(ownerAcc, existingTx, persist: false);
    }

    final preservedGrossUnits = existingTx?.units
            .where((u) => u.type == TransactionUnitType.grossValue)
            .toList() ??
        const <TransactionUnit>[];

    final units = <TransactionUnit>[...preservedGrossUnits];
    if (fees > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(fees),
      ));
    }
    if (taxes > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(taxes),
      ));
    }

    final tx = AccountTransaction(
      uuid: existingTx?.uuid,
      date: date,
      currencyCode: account.currencyCode,
      amountRaw: PpScale.doubleToAmount(amount),
      sharesRaw: PpScale.doubleToShares(shares),
      type: type,
      securityUuid: securityUuid,
      note: note,
      source: existingTx?.source,
      units: units,
      updatedAt: DateTime.now(),
      preservedProtobufFields: existingTx?.preservedProtobufFields,
    );

    if (type == AccountTransactionType.transferOut && transferTargetAccount != null) {
      final targetAmt = client.convertCurrency(
        amount,
        account.currencyCode,
        transferTargetAccount.currencyCode,
        date,
      );
      final inTx = AccountTransaction(
        date: date,
        currencyCode: transferTargetAccount.currencyCode,
        amountRaw: PpScale.doubleToAmount(targetAmt),
        type: AccountTransactionType.transferIn,
        note: note,
        updatedAt: DateTime.now(),
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: account.uuid,
        accountFromTxUuid: tx.uuid,
        accountToUuid: transferTargetAccount.uuid,
        accountToTxUuid: inTx.uuid,
      );
      tx.crossEntry = cross;
      inTx.crossEntry = cross;
      transferTargetAccount.transactions.add(inTx);
    }

    account.transactions.add(tx);
    await _persistMutation();
  }

  Future<void> deletePortfolioTransaction(
    Portfolio portfolio,
    PortfolioTransaction tx, {
    bool persist = true,
  }) async {
    portfolio.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null && state.client != null) {
      if (cross.type == CrossEntryType.buySell && cross.accountUuid != null) {
        final acc = state.client!.findAccountByUuid(cross.accountUuid);
        acc?.transactions.removeWhere((t) => t.uuid == cross.accountTransactionUuid);
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        final otherPortUuid = cross.portfolioFromTxUuid == tx.uuid
            ? cross.portfolioToUuid
            : cross.portfolioFromUuid;
        final otherTxUuid = cross.portfolioFromTxUuid == tx.uuid
            ? cross.portfolioToTxUuid
            : cross.portfolioFromTxUuid;
        state.client!
            .findPortfolioByUuid(otherPortUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
    }
    if (persist) await _persistMutation();
  }

  Future<void> deleteAccountTransaction(
    Account account,
    AccountTransaction tx, {
    bool persist = true,
  }) async {
    account.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null && state.client != null) {
      if (cross.type == CrossEntryType.buySell && cross.portfolioUuid != null) {
        final port = state.client!.findPortfolioByUuid(cross.portfolioUuid);
        port?.transactions.removeWhere((t) => t.uuid == cross.portfolioTransactionUuid);
      } else if (cross.type == CrossEntryType.accountTransfer) {
        final otherAccUuid =
            cross.accountFromTxUuid == tx.uuid ? cross.accountToUuid : cross.accountFromUuid;
        final otherTxUuid =
            cross.accountFromTxUuid == tx.uuid ? cross.accountToTxUuid : cross.accountFromTxUuid;
        state.client!
            .findAccountByUuid(otherAccUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
    }
    if (persist) await _persistMutation();
  }

  // ---------------------------------------------------------------------------
  // SECURITIES, ACCOUNTS, PORTFOLIOS, TAXONOMIES, WATCHLISTS, PLANS CRUD
  // ---------------------------------------------------------------------------

  Future<void> saveSecurity(Security sec) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.securities.indexWhere((s) => s.uuid == sec.uuid);
    if (idx >= 0) {
      client.securities[idx] = sec;
    } else {
      client.securities.add(sec);
    }
    await _persistMutation();
  }

  Future<void> upsertSecurityPrice(Security sec, DateTime date, double price) async {
    sec.upsertPrice(date, price);
    await _persistMutation();
  }

  Future<void> saveAccount(Account acc) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.accounts.indexWhere((a) => a.uuid == acc.uuid);
    if (idx >= 0) {
      client.accounts[idx] = acc;
    } else {
      client.accounts.add(acc);
    }
    await _persistMutation();
  }

  Future<void> savePortfolio(Portfolio port) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.portfolios.indexWhere((p) => p.uuid == port.uuid);
    if (idx >= 0) {
      client.portfolios[idx] = port;
    } else {
      client.portfolios.add(port);
    }
    await _persistMutation();
  }

  Future<void> saveTaxonomy(Taxonomy tax) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.taxonomies.indexWhere((t) => t.id == tax.id);
    if (idx >= 0) {
      client.taxonomies[idx] = tax;
    } else {
      client.taxonomies.add(tax);
    }
    await _persistMutation();
  }

  Future<void> updateClassificationTargetWeight(Classification cls, int weightOutOf10000) async {
    cls.weight = weightOutOf10000.clamp(0, PpScale.weightFactor);
    await _persistMutation();
  }

  Future<void> toggleVehicleAssignment(
    Classification cls,
    InvestmentVehicleType type,
    String vehicleUuid,
  ) async {
    final idx = cls.assignments.indexWhere(
      (a) => a.vehicleType == type && a.vehicleUuid == vehicleUuid,
    );
    if (idx >= 0) {
      cls.assignments.removeAt(idx);
    } else {
      cls.assignments.add(ClassificationAssignment(vehicleType: type, vehicleUuid: vehicleUuid));
    }
    await _persistMutation();
  }

  Future<void> saveWatchlist(Watchlist watchlist, {int? replaceIndex}) async {
    final client = state.client;
    if (client == null) return;
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.watchlists.length) {
      client.watchlists[replaceIndex] = watchlist;
    } else {
      client.watchlists.add(watchlist);
    }
    await _persistMutation();
  }

  Future<void> deleteWatchlist(int index) async {
    final client = state.client;
    if (client == null || index < 0 || index >= client.watchlists.length) return;
    client.watchlists.removeAt(index);
    await _persistMutation();
  }

  Future<void> saveInvestmentPlan(InvestmentPlan plan, {int? replaceIndex}) async {
    final client = state.client;
    if (client == null) return;
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.plans.length) {
      client.plans[replaceIndex] = plan;
    } else {
      client.plans.add(plan);
    }
    await _persistMutation();
  }

  Future<void> executeInvestmentPlanNow(
    InvestmentPlan plan, {
    double? customAmount,
    double? customUnitPrice,
    double? customShares,
    double? customFees,
    DateTime? customDate,
  }) async {
    final client = state.client;
    if (client == null) return;
    final sec = client.findSecurityByUuid(plan.securityUuid);
    final port = client.findPortfolioByUuid(plan.portfolioUuid);
    final acc = client.findAccountByUuid(plan.accountUuid);
    if (sec == null || port == null) return;

    final txDate = customDate ?? DateTime.now();
    final amount = customAmount ?? plan.amount;
    final fees = customFees ?? plan.fees;
    final price = (customUnitPrice != null && customUnitPrice > 0)
        ? customUnitPrice
        : sec.latestPrice;
    final netForShares = (amount - fees - plan.taxes).clamp(0.0, double.infinity);
    final shares = customShares ?? (price > 0 ? netForShares / price : 0.0);

    if (customUnitPrice != null && customUnitPrice > 0) {
      sec.upsertPrice(txDate, customUnitPrice);
    }

    await addBuyOrSell(
      portfolio: port,
      account: acc,
      security: sec,
      date: txDate,
      type: acc != null ? PortfolioTransactionType.buy : PortfolioTransactionType.deliveryInbound,
      shares: shares,
      totalAmount: amount,
      currencyCode: acc?.currencyCode ?? sec.currencyCode,
      fees: fees,
      taxes: plan.taxes,
      note: 'Plan DCA : ${plan.name}',
      persist: false, // Persist ONCE after linking plan.transactionUuids!
    );
    if (port.transactions.isNotEmpty) {
      plan.transactionUuids.add(port.transactions.last.uuid);
    }
    await _persistMutation();
  }

  // ---------------------------------------------------------------------------
  // LIVE QUOTES & GOOGLE DRIVE SYNC
  // ---------------------------------------------------------------------------

  Future<QuoteUpdateSummary?> refreshLiveQuotes() async {
    final client = state.client;
    if (client == null) return null;
    state = state.copyWith(isUpdatingQuotes: true);
    try {
      final summary = await _quotes.updateAllQuotes(client);
      if (summary.updatedSecurities > 0 || summary.updatedFxPairs > 0) {
        await _persistMutation();
      }
      state = state.copyWith(isUpdatingQuotes: false);
      return summary;
    } catch (e) {
      state = state.copyWith(isUpdatingQuotes: false, errorMessage: e.toString());
      return null;
    }
  }

  Future<SyncResult> syncWithGoogleDrive({bool forceOverwriteRemote = false}) async {
    final entry = state.activeEntry;
    if (entry == null) {
      return SyncResult(status: SyncStatus.error, message: 'Aucun portefeuille actif.');
    }
    state = state.copyWith(isSyncing: true);
    try {
      final localMd5 = await _storage.computeLocalMd5(entry);
      final res = await _drive.syncEntry(
        entry,
        localMd5: localMd5,
        forceOverwriteRemote: forceOverwriteRemote,
      );

      if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
        final dlBytes = res.downloadedBytes!;
        final pwd = _activePassword;
        final decoded = await Isolate.run(
          () => PortfolioXmlCodec.decodeBytes(dlBytes, password: pwd),
        );
        await _storage.hydrateFxRatesCache(decoded.client);
        // Atomically replace via serialized write queue + backup + update detected format
        final updated = await _storage.replaceFileBytesAtomic(
          entry,
          dlBytes,
          format: decoded.format,
          driveFileId: res.remoteInfo?.id ?? entry.driveFileId,
          lastSyncedMd5: res.remoteInfo?.md5Checksum,
          lastSyncedRemoteModified: res.remoteInfo?.modifiedTime,
          hasUnsyncedChanges: false,
        );
        final entries = await _storage.listEntries();
        state = state.copyWith(
          isSyncing: false,
          client: decoded.client,
          activeEntry: updated,
          entries: entries,
          clearPendingConflict: true,
          revision: state.revision + 1,
        );
        unawaited(_syncHomeWidget(decoded.client, updated));
      } else if (res.status == SyncStatus.uploaded && res.remoteInfo != null) {
        final updated = await _storage.updateEntryMetadata(
              entry.id,
              (curr) => curr.copyWith(
                driveFileId: res.remoteInfo!.id,
                lastSyncedMd5: res.remoteInfo!.md5Checksum,
                lastSyncedRemoteModified: res.remoteInfo!.modifiedTime,
                hasUnsyncedChanges: false,
              ),
            ) ??
            entry;
        final entries = await _storage.listEntries();
        state = state.copyWith(
          isSyncing: false,
          activeEntry: updated,
          entries: entries,
          clearPendingConflict: true,
        );
      } else if (res.status == SyncStatus.upToDate) {
        state = state.copyWith(isSyncing: false, clearPendingConflict: true);
      } else {
        state = state.copyWith(isSyncing: false);
      }
      return res;
    } catch (e) {
      AppLogger.error('DriveSync', 'syncWithGoogleDrive failed', e);
      state = state.copyWith(isSyncing: false);
      return SyncResult(status: SyncStatus.error, message: 'Erreur sync : $e');
    }
  }

  /// Resolves a Google Drive conflict by replacing the active portfolio IN-PLACE
  /// (never creates a duplicate entry) with full AES-256 password support.
  Future<SyncResult> resolveDriveConflictKeepRemote(
    String remoteFileId, {
    String? password,
  }) async {
    final entry = state.activeEntry;
    if (entry == null) {
      return SyncResult(status: SyncStatus.error, message: 'Aucun portefeuille actif.');
    }
    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final (summary, bytes) = await _drive.downloadFile(remoteFileId);
      await replaceActivePortfolioBytes(
        bytes: bytes,
        password: password,
        driveFileId: summary.id,
        driveMd5: summary.md5Checksum,
        driveModifiedTime: summary.modifiedTime,
      );
      return SyncResult(
        status: SyncStatus.downloaded,
        message: 'Version PC (Google Drive) restaurée sur ce portefeuille.',
        remoteInfo: summary,
      );
    } on IncorrectPortfolioPasswordException {
      state = state.copyWith(isSyncing: false);
      rethrow;
    } catch (e) {
      AppLogger.error('DriveSync', 'resolveDriveConflictKeepRemote failed', e);
      state = state.copyWith(isSyncing: false);
      return SyncResult(status: SyncStatus.error, message: 'Erreur Drive : $e');
    }
  }
}

final portfolioProvider = StateNotifierProvider<PortfolioController, PortfolioState>((ref) {
  return PortfolioController(
    ref.read(storageRepositoryProvider),
    ref.read(liveQuoteServiceProvider),
    ref.read(driveSyncServiceProvider),
    vault: ref.read(secureVaultProvider),
  );
});

// =============================================================================
// DERIVED ANALYTICS PROVIDERS (fine-grained .select to avoid useless recomputes!)
// =============================================================================

final filteredClientProvider = Provider<PortfolioClient?>((ref) {
  final key = ref.watch(
    portfolioProvider.select((s) => (
          s.client,
          s.revision,
          s.selectedPortfolioUuid,
          s.selectedAccountUuid,
        )),
  );
  final client = key.$1;
  if (client == null) return null;
  return PortfolioAnalyticsEngine.createFilteredClient(
    client,
    portfolioUuid: key.$3,
    accountUuid: key.$4,
  );
});

final statementOfAssetsProvider = Provider<StatementOfAssets?>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return null;
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.computeStatementOfAssets(client);
});

final performanceReportProvider = Provider<PerformanceReport?>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return null;
  final cfg = ref.watch(
    portfolioProvider.select((s) => (s.revision, s.period, s.customStartDate)),
  );
  final now = DateTime.now();
  final start = PortfolioAnalyticsEngine.resolvePeriodStart(
    client,
    cfg.$2,
    now,
    customStartDate: cfg.$3,
  );
  return PortfolioAnalyticsEngine.computePerformance(client, startDate: start, endDate: now);
});

final dividendAnalyticsProvider = Provider<DividendAnalytics?>((ref) {
  final client = ref.watch(filteredClientProvider);
  final stmt = ref.watch(statementOfAssetsProvider);
  if (client == null) return null;
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.computeDividends(client, statement: stmt);
});

final dividendForecastProvider = Provider<DividendForecastReport?>((ref) {
  final client = ref.watch(filteredClientProvider);
  final stmt = ref.watch(statementOfAssetsProvider);
  if (client == null) return null;
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.computeDividendForecast(client, statement: stmt);
});

final unifiedTransactionsProvider = Provider<List<UnifiedTransaction>>((ref) {
  final client = ref.watch(filteredClientProvider);
  if (client == null) return const [];
  ref.watch(portfolioProvider.select((s) => s.revision));
  return PortfolioAnalyticsEngine.buildUnifiedTransactions(client);
});
