import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

/// Wraps [LocalAuthentication] safely across Android, iOS, and desktop platforms.
class BiometricLockService {
  final LocalAuthentication _auth;
  @visibleForTesting
  final bool? platformSupportedOverride;
  int _activeAuthCount = 0;

  BiometricLockService({
    LocalAuthentication? auth,
    this.platformSupportedOverride,
  }) : _auth = auth ?? LocalAuthentication();

  bool get isPlatformSupported =>
      platformSupportedOverride ?? (Platform.isAndroid || Platform.isIOS);

  /// True while a platform biometric prompt initiated through this service is open.
  bool get isAuthenticating => _activeAuthCount > 0;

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

  /// Prompts the OS biometric / device-credential authenticator.
  ///
  /// Concurrency & lockout invariants:
  /// - Overlapping calls while a prompt is already in flight fail closed immediately
  ///   without invoking the OS prompt again and without clearing [isAuthenticating]
  ///   for the active outer call.
  /// - OS lockouts (`LockedOut` / `PermanentlyLockedOut`) always fail closed without
  ///   falling back from `biometricOnly: true` to device credentials or bypassing
  ///   OS lockout state.
  Future<bool> authenticate({
    String reason = 'Authenticate to unlock Portfolio Pulse',
    bool biometricOnly = false,
  }) async {
    if (!isPlatformSupported) return false; // Fail-closed on unsupported platforms
    if (_activeAuthCount > 0) return false; // Reject overlapping calls without clearing active state

    _activeAuthCount++;
    try {
      final available = biometricOnly
          ? await hasEnrolledBiometrics()
          : await isBiometricAvailable();
      // Fail-closed: never grant access automatically if biometric hardware/enrollment disappeared
      if (!available) return false;
      // stickyAuth: false ensures OS backgrounding immediately cancels any open
      // prompt instead of keeping the Future alive across app switches (which
      // could otherwise re-present a stale in-app prompt over the lock screen
      // or force a double biometric scan on return).
      return await _auth.authenticate(
        localizedReason: reason,
        options: AuthenticationOptions(
          stickyAuth: false,
          biometricOnly: biometricOnly,
        ),
      );
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    } finally {
      _activeAuthCount = _activeAuthCount > 0 ? _activeAuthCount - 1 : 0;
    }
  }
}
