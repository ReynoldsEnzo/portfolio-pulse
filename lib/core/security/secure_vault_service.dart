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

  Future<void> saveWebDavCredentials({
    required String url,
    required String username,
    required String password,
  }) async {
    await _storage.write(key: 'webdav_url', value: url);
    await _storage.write(key: 'webdav_user', value: username);
    await _storage.write(key: 'webdav_pass', value: password);
  }

  Future<(String, String, String)?> readWebDavCredentials() async {
    try {
      final url = await _storage.read(key: 'webdav_url');
      final user = await _storage.read(key: 'webdav_user');
      final pass = await _storage.read(key: 'webdav_pass');
      if (url == null || url.isEmpty || user == null || pass == null) return null;
      return (url, user, pass);
    } catch (e) {
      AppLogger.warn('SecureVault', 'Failed to read WebDAV credentials', e);
      return null;
    }
  }

  Future<void> clearWebDavCredentials() async {
    Object? firstError;
    StackTrace? firstStack;
    for (final key in const ['webdav_url', 'webdav_user', 'webdav_pass']) {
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

  static const _priceAlertsKey = 'pp_price_alerts_v1';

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
      AppLogger.warn('SecureVault', 'Failed to clear price alerts', e);
    }
  }
}
