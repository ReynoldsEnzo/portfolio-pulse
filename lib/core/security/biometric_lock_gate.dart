import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../state/portfolio_providers.dart';
import '../l10n/l10n_ext.dart';
import '../theme/app_theme.dart';
import 'native_bridge.dart';

/// Protects the entire app behind:
/// 1. Biometric / fingerprint lock on launch & return from background
/// 2. Privacy veil on AppLifecycleState.inactive (prevents app-switcher leaks)
/// 3. Configurable inactivity auto-lock timer
/// 4. Android FLAG_SECURE screenshot / screen-recording protection
class BiometricLockGate extends ConsumerStatefulWidget {
  final Widget child;

  const BiometricLockGate({super.key, required this.child});

  @override
  ConsumerState<BiometricLockGate> createState() => _BiometricLockGateState();
}

enum _LockStatusReason { inactivity, authFailed }

class _BiometricLockGateState extends ConsumerState<BiometricLockGate>
    with WidgetsBindingObserver {
  bool _unlocked = false;
  bool _isAuthenticating = false;
  bool _hasTriggeredInitialAuth = false;
  bool _wasBackgrounded = false;
  bool _privacyVeilVisible = false;
  _LockStatusReason? _statusReason;
  Timer? _inactivityTimer;
  bool? _lastFlagSecure;
  bool? _lastShakeEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.registerShakeListener(_handleDeviceShake);
  }

  void _handleDeviceShake() {
    if (!mounted) return;
    final settings = ref.read(appSettingsProvider);
    if (!settings.shakeToToggleDiscreet) return;
    ref.read(appSettingsProvider.notifier).toggleDiscreetMode();
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    NativeBridge.registerShakeListener(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    final settings = ref.read(appSettingsProvider);
    final bioService = ref.read(biometricLockServiceProvider);
    if (!settings.biometricLockEnabled ||
        !bioService.isPlatformSupported ||
        settings.inactivityTimeoutMinutes <= 0 ||
        !_unlocked) {
      return;
    }
    _inactivityTimer = Timer(
      Duration(minutes: settings.inactivityTimeoutMinutes),
      () {
        if (mounted && _unlocked && !_isAuthenticating) {
          setState(() {
            _unlocked = false;
            _statusReason = _LockStatusReason.inactivity;
          });
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final settings = ref.read(appSettingsProvider);

    if (state == AppLifecycleState.inactive) {
      if ((settings.biometricLockEnabled || settings.screenshotProtectionEnabled) &&
          !_isAuthenticating &&
          mounted) {
        setState(() => _privacyVeilVisible = true);
      }
      return;
    }

    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _inactivityTimer?.cancel();
      if (settings.biometricLockEnabled && !_isAuthenticating) {
        _wasBackgrounded = true;
        if (mounted && _unlocked) {
          setState(() {
            _unlocked = false;
            _privacyVeilVisible = true;
            _statusReason = null;
          });
        }
      }
    } else if (state == AppLifecycleState.resumed) {
      if (mounted && _privacyVeilVisible) {
        setState(() => _privacyVeilVisible = false);
      }
      if (settings.biometricLockEnabled && _wasBackgrounded) {
        _wasBackgrounded = false;
        if (!_unlocked && !_isAuthenticating) {
          _triggerUnlock();
        }
      } else if (_unlocked) {
        _resetInactivityTimer();
      }
    }
  }

  Future<void> _triggerUnlock() async {
    if (_isAuthenticating) return;
    final bioService = ref.read(biometricLockServiceProvider);
    final settings = ref.read(appSettingsProvider);
    if (!bioService.isPlatformSupported) {
      if (mounted) setState(() => _unlocked = true);
      return;
    }

    setState(() {
      _isAuthenticating = true;
      _statusReason = null;
    });

    final ok = await bioService.authenticate(
      biometricOnly: settings.biometricStrictOnly,
    );
    if (!mounted) return;

    setState(() {
      _isAuthenticating = false;
      _unlocked = ok;
      if (!ok) {
        _statusReason = _LockStatusReason.authFailed;
      }
    });
    if (ok) _resetInactivityTimer();
  }

  @override
  Widget build(BuildContext context) {
    // Sync native Android flags via ref.listen (clean side-effect handling outside build body)
    ref.listen<AppSettingsState>(appSettingsProvider, (prev, next) {
      if (!next.isLoaded) return;
      if (_lastFlagSecure != next.screenshotProtectionEnabled) {
        _lastFlagSecure = next.screenshotProtectionEnabled;
        NativeBridge.setFlagSecure(next.screenshotProtectionEnabled);
      }
      if (_lastShakeEnabled != next.shakeToToggleDiscreet) {
        _lastShakeEnabled = next.shakeToToggleDiscreet;
        NativeBridge.setShakeDetectorEnabled(next.shakeToToggleDiscreet);
      }
    });

    final settings = ref.watch(appSettingsProvider);
    final bioService = ref.read(biometricLockServiceProvider);

    if (settings.isLoaded && _lastFlagSecure == null) {
      _lastFlagSecure = settings.screenshotProtectionEnabled;
      _lastShakeEnabled = settings.shakeToToggleDiscreet;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        NativeBridge.setFlagSecure(settings.screenshotProtectionEnabled);
        NativeBridge.setShakeDetectorEnabled(settings.shakeToToggleDiscreet);
      });
    }

    if (!settings.isLoaded) {
      return const Scaffold(
        backgroundColor: AppColors.darkBg,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (!settings.biometricLockEnabled || !bioService.isPlatformSupported) {
      return Stack(
        children: [
          widget.child,
          if (_privacyVeilVisible) const _PrivacyVeilOverlay(),
        ],
      );
    }

    if (!_unlocked && !_hasTriggeredInitialAuth) {
      _hasTriggeredInitialAuth = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_unlocked) _triggerUnlock();
      });
    }

    if (_unlocked) {
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _resetInactivityTimer(),
        child: Stack(
          children: [
            widget.child,
            if (_privacyVeilVisible) const _PrivacyVeilOverlay(),
          ],
        ),
      );
    }

    final theme = Theme.of(context);
    final l10n = context.l10n;
    final statusMessage = switch (_statusReason) {
      _LockStatusReason.inactivity => l10n.bioLockedInactivity,
      _LockStatusReason.authFailed => l10n.bioAuthFailed,
      null => null,
    };
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: theme.brightness == Brightness.dark
                ? [AppColors.darkBg, const Color(0xFF111C33), AppColors.darkBg]
                : [AppColors.lightBg, const Color(0xFFE0E7FF), AppColors.lightBg],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.primary, AppColors.secondary],
                    ),
                    borderRadius: BorderRadius.circular(26),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withValues(alpha: 0.35),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.fingerprint_rounded,
                    color: Colors.white,
                    size: 46,
                  ),
                ),
                const SizedBox(height: 26),
                Text(
                  l10n.appTitle,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.biometricLockedSubtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.textTheme.bodySmall?.color,
                  ),
                ),
                if (statusMessage != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    statusMessage,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.loss, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 36),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _isAuthenticating ? null : _triggerUnlock,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    icon: _isAuthenticating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.fingerprint_rounded, size: 22),
                    label: Text(
                      _isAuthenticating ? l10n.verifying : l10n.unlock,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PrivacyVeilOverlay extends StatelessWidget {
  const _PrivacyVeilOverlay();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.darkBg,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.shield_rounded, color: AppColors.primaryLight, size: 54),
          const SizedBox(height: 12),
          Text(
            context.l10n.appTitle,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}
