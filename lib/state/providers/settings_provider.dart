import 'dart:ui' show PlatformDispatcher;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/preferences/app_preferences.dart';
import '../../core/security/native_bridge.dart';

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
    this.shakeToToggleDiscreet = false,
    this.autoSyncDriveOnLaunch = true,
    this.persistQuotesToFile = false,
    this.widgetDiscreetMode = false,
    this.biometricLockEnabled = false,
    this.biometricStrictOnly = false,
    this.screenshotProtectionEnabled = false,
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
  final AppPreferencesStore _prefs;
  final PlatformBridge _platform;

  AppSettingsNotifier({
    AppPreferencesStore? preferences,
    PlatformBridge? platform,
  })  : _prefs = preferences ?? const SharedPreferencesAppStore(),
        _platform = platform ?? NativeBridge.bridge,
        super(const AppSettingsState()) {
    _load();
  }

  Future<void> _load() async {
    final themeStr = await _prefs.getString(AppPrefKeys.themeMode) ?? 'dark';
    final localeStr = await _prefs.getString(AppPrefKeys.locale);
    final discreetOnLaunch = await _prefs.getBool(AppPrefKeys.discreetOnLaunch) ?? false;
    final discreet = discreetOnLaunch
        ? true
        : (await _prefs.getBool(AppPrefKeys.discreetMode) ?? false);
    final shakeDiscreet = _platform.supportsShakeToDiscreet
        ? (await _prefs.getBool(AppPrefKeys.shakeDiscreet) ?? true)
        : false;
    final autoSyncDrive = await _prefs.getBool(AppPrefKeys.autoSyncDrive) ?? true;
    final persistQuotes = await _prefs.getBool(AppPrefKeys.persistQuotesToFile) ?? false;
    final widgetDiscreet = _platform.supportsHomeWidget
        ? (await _prefs.getBool(AppPrefKeys.widgetDiscreet) ?? false)
        : false;
    final biometricLock = await _prefs.getBool(AppPrefKeys.biometricLock) ?? false;
    final biometricStrict = await _prefs.getBool(AppPrefKeys.biometricStrict) ?? false;
    final screenshotProtection = _platform.supportsScreenshotProtection
        ? (await _prefs.getBool(AppPrefKeys.screenshotProtection) ?? true)
        : false;
    final timeoutMin = await _prefs.getInt(AppPrefKeys.inactivityTimeout) ?? 5;

    if (!mounted || state.isLoaded) return;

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
    await _prefs.setString(AppPrefKeys.themeMode, mode.name);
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
    await _prefs.setString(AppPrefKeys.locale, locale?.languageCode ?? '');
  }

  Future<void> toggleDiscreetMode() async {
    final next = !state.discreetMode;
    state = state.copyWith(discreetMode: next);
    await _prefs.setBool(AppPrefKeys.discreetMode, next);
  }

  Future<void> setDiscreetOnLaunch(bool enabled) async {
    state = state.copyWith(
      discreetOnLaunch: enabled,
      discreetMode: enabled ? true : state.discreetMode,
    );
    await _prefs.setBool(AppPrefKeys.discreetOnLaunch, enabled);
  }

  /// Returns `false` if shake-to-discreet is unsupported on the current platform
  /// or failed to activate natively (never fakes an enabled toggle).
  Future<bool> setShakeToToggleDiscreet(bool enabled) async {
    if (!_platform.supportsShakeToDiscreet) {
      state = state.copyWith(shakeToToggleDiscreet: false);
      return false;
    }
    final applied = await _platform.setShakeDetectorEnabled(enabled);
    if (!applied && enabled) {
      state = state.copyWith(shakeToToggleDiscreet: false);
      return false;
    }
    state = state.copyWith(shakeToToggleDiscreet: enabled);
    await _prefs.setBool(AppPrefKeys.shakeDiscreet, enabled);
    return true;
  }

  Future<void> setAutoSyncDriveOnLaunch(bool enabled) async {
    state = state.copyWith(autoSyncDriveOnLaunch: enabled);
    await _prefs.setBool(AppPrefKeys.autoSyncDrive, enabled);
  }

  Future<void> setPersistQuotesToFile(bool enabled) async {
    state = state.copyWith(persistQuotesToFile: enabled);
    await _prefs.setBool(AppPrefKeys.persistQuotesToFile, enabled);
  }

  Future<bool> setWidgetDiscreetMode(bool enabled) async {
    if (!_platform.supportsHomeWidget) {
      state = state.copyWith(widgetDiscreetMode: false);
      return false;
    }
    state = state.copyWith(widgetDiscreetMode: enabled);
    await _prefs.setBool(AppPrefKeys.widgetDiscreet, enabled);
    return true;
  }

  Future<void> setBiometricLockEnabled(bool enabled) async {
    state = state.copyWith(biometricLockEnabled: enabled);
    await _prefs.setBool(AppPrefKeys.biometricLock, enabled);
  }

  Future<void> setBiometricStrictOnly(bool strict) async {
    state = state.copyWith(biometricStrictOnly: strict);
    await _prefs.setBool(AppPrefKeys.biometricStrict, strict);
  }

  /// Returns `false` if native screenshot protection (`FLAG_SECURE`) is
  /// unsupported on this platform or failed to apply (never fakes an enabled toggle).
  Future<bool> setScreenshotProtection(bool enabled) async {
    if (!_platform.supportsScreenshotProtection) {
      state = state.copyWith(screenshotProtectionEnabled: false);
      return false;
    }
    final applied = await _platform.setFlagSecure(enabled);
    if (!applied && enabled) {
      state = state.copyWith(screenshotProtectionEnabled: false);
      return false;
    }
    state = state.copyWith(screenshotProtectionEnabled: enabled);
    await _prefs.setBool(AppPrefKeys.screenshotProtection, enabled);
    return true;
  }

  Future<void> setInactivityTimeout(int minutes) async {
    state = state.copyWith(inactivityTimeoutMinutes: minutes);
    await _prefs.setInt(AppPrefKeys.inactivityTimeout, minutes);
  }
}
