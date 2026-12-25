import 'dart:io';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

/// Wraps [LocalAuthentication] safely across Android, iOS, and desktop platforms.
class BiometricLockService {
  final LocalAuthentication _auth;
  bool _isAuthenticating = false;

  BiometricLockService({LocalAuthentication? auth}) : _auth = auth ?? LocalAuthentication();

  bool get isPlatformSupported => Platform.isAndroid || Platform.isIOS;

  /// True while a platform biometric prompt initiated through this service is open.
  bool get isAuthenticating => _isAuthenticating;

  /// True when the device supports biometrics OR device credentials (PIN/pattern/password).
  Future<bool> isBiometricAvailable() async {
    if (!isPlatformSupported) return false;
    try {
      final canCheck = await _auth.canCheckBiometrics;
      final supported = await _auth.isDeviceSupported();
      return canCheck || supported;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// True ONLY when biometric hardware is present AND at least one biometric
  /// credential (fingerprint, face, iris, strong/weak) is actually enrolled.
  /// Returns false for PIN/pattern-only devices so strict biometric mode cannot
  /// permanently lock out the user.
  Future<bool> hasEnrolledBiometrics() async {
    if (!isPlatformSupported) return false;
    try {
      final canCheck = await _auth.canCheckBiometrics;
      if (!canCheck) return false;
      final enrolled = await _auth.getAvailableBiometrics();
      return enrolled.isNotEmpty;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticate({
    String reason = 'Authentifiez-vous avec votre empreinte digitale pour ouvrir Portfolio Pulse',
    bool biometricOnly = false,
  }) async {
    if (!isPlatformSupported) return false; // Fail-closed on unsupported platforms
    _isAuthenticating = true;
    try {
      final available = biometricOnly
          ? await hasEnrolledBiometrics()
          : await isBiometricAvailable();
      // Fail-closed: never grant access automatically if biometric hardware/enrollment disappeared
      if (!available) return false;
      return await _auth.authenticate(
        localizedReason: reason,
        options: AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: biometricOnly,
        ),
      );
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    } finally {
      _isAuthenticating = false;
    }
  }
}
