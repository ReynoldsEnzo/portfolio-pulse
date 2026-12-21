import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores sensitive secrets (AES-256 portfolio passwords, WebDAV credentials)
/// in the hardware-backed Android Keystore / iOS Keychain / Linux libsecret.
class SecureVaultService {
  final FlutterSecureStorage _storage;

  SecureVaultService({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    await _storage.write(key: 'pp_pwd_$portfolioId', value: password);
  }

  Future<String?> readPortfolioPassword(String portfolioId) async {
    try {
      return await _storage.read(key: 'pp_pwd_$portfolioId');
    } catch (_) {
      return null;
    }
  }

  Future<void> deletePortfolioPassword(String portfolioId) async {
    try {
      await _storage.delete(key: 'pp_pwd_$portfolioId');
    } catch (_) {}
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
    } catch (_) {
      return null;
    }
  }

  Future<void> clearWebDavCredentials() async {
    try {
      await _storage.delete(key: 'webdav_url');
      await _storage.delete(key: 'webdav_user');
      await _storage.delete(key: 'webdav_pass');
    } catch (_) {}
  }
}
