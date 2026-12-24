part of '../portfolio_providers.dart';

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
  final bool persistQuotesToFile;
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
    this.persistQuotesToFile = false,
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
    bool? persistQuotesToFile,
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
      persistQuotesToFile: persistQuotesToFile ?? this.persistQuotesToFile,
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
    final persistQuotes = prefs.getBool('app_persist_quotes_to_file') ?? false;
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
      persistQuotesToFile: persistQuotes,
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
      'fr' => 'fr_FR',
      'de' => 'de_DE',
      _ => 'en_US',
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

  Future<void> setPersistQuotesToFile(bool enabled) async {
    state = state.copyWith(persistQuotesToFile: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_persist_quotes_to_file', enabled);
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

