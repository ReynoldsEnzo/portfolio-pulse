import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../logging/app_logger.dart';

/// Stores sensitive secrets (AES-256 portfolio passwords, WebDAV credentials)
/// in the hardware-backed Android Keystore / iOS Keychain / Linux libsecret.
class SecureVaultService {
  /// Hardened default storage configuration:
  /// - Android: `resetOnError: false` prevents transient Keystore errors from
  ///   silently running `deleteAll()` and wiping every saved secret.
  /// - iOS: `KeychainAccessibility.unlocked_this_device` prevents secrets from
  ///   migrating across devices via iCloud / iTunes backups.
  static const FlutterSecureStorage defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      synchronizable: false,
    ),
  );

  static const _webDavBundleKey = 'webdav_credentials_v2';
  static const _legacyWebDavUrlKey = 'webdav_url';
  static const _legacyWebDavUserKey = 'webdav_user';
  static const _legacyWebDavPassKey = 'webdav_pass';
  static const _legacyWebDavKeys = [
    _legacyWebDavUrlKey,
    _legacyWebDavUserKey,
    _legacyWebDavPassKey,
  ];
  static const _priceAlertsKey = 'pp_price_alerts_v1';

  final FlutterSecureStorage _storage;

  SecureVaultService({FlutterSecureStorage? storage})
      : _storage = storage ?? defaultStorage;

  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    await _storage.write(key: 'pp_pwd_$portfolioId', value: password);
  }

  Future<String?> readPortfolioPassword(String portfolioId) async {
    try {
      return await _storage.read(key: 'pp_pwd_$portfolioId');
    } catch (e) {
      AppLogger.warn('SecureVault', 'Failed to read portfolio password', e);
      return null;
    }
  }

  Future<void> deletePortfolioPassword(String portfolioId) async {
    try {
      await _storage.delete(key: 'pp_pwd_$portfolioId');
    } catch (e) {
      AppLogger.error('SecureVault', 'Failed to delete portfolio password', e);
      rethrow;
    }
  }

  /// Persists WebDAV `(url, username, password)` atomically as a single JSON
  /// payload so a partial write or crash can never pair a new server URL with
  /// an old server's password.
  Future<void> saveWebDavCredentials({
    required String url,
    required String username,
    required String password,
  }) async {
    final encoded = jsonEncode(<String, String>{
      'url': url,
      'username': username,
      'password': password,
    });
    await _storage.write(key: _webDavBundleKey, value: encoded);
    await _scrubLegacyWebDavKeysBestEffort();
  }

  Future<(String, String, String)?> readWebDavCredentials() async {
    try {
      final rawBundle = await _storage.read(key: _webDavBundleKey);
      if (rawBundle != null) {
        if (rawBundle.isEmpty) return null;
        final decoded = jsonDecode(rawBundle);
        if (decoded is! Map) {
          AppLogger.warn('SecureVault', 'Malformed atomic WebDAV credentials bundle');
          return null;
        }
        final url = decoded['url'];
        final user = decoded['username'];
        final pass = decoded['password'];
        if (url is! String || url.isEmpty || user is! String || pass is! String) {
          AppLogger.warn('SecureVault', 'Incomplete atomic WebDAV credentials bundle');
          return null;
        }
        return (url, user, pass);
      }

      // Backward-compatible migration from legacy 3-key format.
      final url = await _storage.read(key: _legacyWebDavUrlKey);
      final user = await _storage.read(key: _legacyWebDavUserKey);
      final pass = await _storage.read(key: _legacyWebDavPassKey);
      if (url == null || url.isEmpty || user == null || pass == null) return null;

      try {
        final migrated = jsonEncode(<String, String>{
          'url': url,
          'username': user,
          'password': pass,
        });
        await _storage.write(key: _webDavBundleKey, value: migrated);
        await _scrubLegacyWebDavKeysBestEffort();
      } catch (e) {
        AppLogger.warn('SecureVault', 'Failed to migrate legacy WebDAV credentials to atomic bundle', e);
      }
      return (url, user, pass);
    } catch (e) {
      AppLogger.warn('SecureVault', 'Failed to read WebDAV credentials', e);
      return null;
    }
  }

  Future<void> _scrubLegacyWebDavKeysBestEffort() async {
    for (final key in _legacyWebDavKeys) {
      try {
        await _storage.delete(key: key);
      } catch (e) {
        AppLogger.warn('SecureVault', 'Failed to clean up legacy WebDAV key ($key)', e);
      }
    }
  }

  Future<void> clearWebDavCredentials() async {
    Object? firstError;
    StackTrace? firstStack;
    // Delete legacy keys BEFORE the atomic v2 bundle so a partial failure can
    // never leave stale legacy keys behind to be re-migrated on the next read.
    for (final key in const [..._legacyWebDavKeys, _webDavBundleKey]) {
      try {
        await _storage.delete(key: key);
      } catch (e, st) {
        AppLogger.error('SecureVault', 'Failed to delete WebDAV credential ($key)', e);
        firstError ??= e;
        firstStack ??= st;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  Future<void> savePriceAlertsJson(String rawJson) async {
    await _storage.write(key: _priceAlertsKey, value: rawJson);
  }

  Future<String?> readPriceAlertsJson() async {
    try {
      return await _storage.read(key: _priceAlertsKey);
    } catch (e) {
      AppLogger.warn('SecureVault', 'Failed to read price alerts', e);
      return null;
    }
  }

  Future<void> clearPriceAlertsJson() async {
    try {
      await _storage.delete(key: _priceAlertsKey);
    } catch (e) {
      AppLogger.error('SecureVault', 'Failed to clear price alerts', e);
      rethrow;
    }
  }
}
