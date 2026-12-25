import 'package:shared_preferences/shared_preferences.dart';

/// Single source of truth for all persisted preference keys across settings,
/// portfolio controller state, and background alert scheduling.
abstract final class AppPrefKeys {
  static const themeMode = 'app_theme_mode';
  static const locale = 'app_locale';
  static const discreetMode = 'app_discreet_mode';
  static const discreetOnLaunch = 'app_discreet_on_launch';
  static const shakeDiscreet = 'app_shake_discreet';
  static const autoSyncDrive = 'app_auto_sync_drive';
  static const persistQuotesToFile = 'app_persist_quotes_to_file';
  static const widgetDiscreet = 'app_widget_discreet';
  static const biometricLock = 'app_biometric_lock';
  static const biometricStrict = 'app_biometric_strict';
  static const screenshotProtection = 'app_screenshot_protection';
  static const inactivityTimeout = 'app_inactivity_timeout';

  static const customStartDate = 'pp_custom_start_date_v1';
  static const selectedPeriod = 'pp_selected_period_v1';
  static const legacyPriceAlerts = 'pp_price_alerts_v1';
}

/// Injected key-value preferences abstraction replacing direct static
/// `SharedPreferences.getInstance()` calls throughout controllers & services.
abstract interface class AppPreferencesStore {
  Future<bool?> getBool(String key);
  Future<void> setBool(String key, bool value);
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<int?> getInt(String key);
  Future<void> setInt(String key, int value);
  Future<bool> containsKey(String key);
  Future<void> remove(String key);
}

class SharedPreferencesAppStore implements AppPreferencesStore {
  const SharedPreferencesAppStore();

  Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

  @override
  Future<bool?> getBool(String key) async => (await _prefs()).getBool(key);

  @override
  Future<void> setBool(String key, bool value) async {
    await (await _prefs()).setBool(key, value);
  }

  @override
  Future<String?> getString(String key) async => (await _prefs()).getString(key);

  @override
  Future<void> setString(String key, String value) async {
    await (await _prefs()).setString(key, value);
  }

  @override
  Future<int?> getInt(String key) async => (await _prefs()).getInt(key);

  @override
  Future<void> setInt(String key, int value) async {
    await (await _prefs()).setInt(key, value);
  }

  @override
  Future<bool> containsKey(String key) async => (await _prefs()).containsKey(key);

  @override
  Future<void> remove(String key) async {
    await (await _prefs()).remove(key);
  }
}

/// Lightweight in-memory implementation for deterministic unit tests.
class InMemoryPreferencesStore implements AppPreferencesStore {
  final Map<String, Object> _values;

  InMemoryPreferencesStore([Map<String, Object>? initial])
      : _values = Map<String, Object>.from(initial ?? const {});

  @override
  Future<bool?> getBool(String key) async {
    final v = _values[key];
    return v is bool ? v : null;
  }

  @override
  Future<void> setBool(String key, bool value) async {
    _values[key] = value;
  }

  @override
  Future<String?> getString(String key) async {
    final v = _values[key];
    return v is String ? v : null;
  }

  @override
  Future<void> setString(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<int?> getInt(String key) async {
    final v = _values[key];
    return v is int ? v : null;
  }

  @override
  Future<void> setInt(String key, int value) async {
    _values[key] = value;
  }

  @override
  Future<bool> containsKey(String key) async => _values.containsKey(key);

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }
}
