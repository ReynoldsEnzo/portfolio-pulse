import 'dart:io';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

/// Wraps [LocalAuthentication] safely across Android, iOS, and desktop platforms.
class BiometricLockService {
  final LocalAuthentication _auth;

  BiometricLockService({LocalAuthentication? auth}) : _auth = auth ?? LocalAuthentication();

  bool get isPlatformSupported => Platform.isAndroid || Platform.isIOS;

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

  Future<bool> authenticate({
    String reason = 'Authentifiez-vous avec votre empreinte digitale pour ouvrir Portfolio Pulse',
    bool biometricOnly = false,
  }) async {
    if (!isPlatformSupported) return false; // Fail-closed on unsupported platforms
    try {
      final available = await isBiometricAvailable();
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
    }
  }
}
