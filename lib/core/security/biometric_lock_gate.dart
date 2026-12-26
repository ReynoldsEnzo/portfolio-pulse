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
  bool _hasUnlockedOnce = false;
  bool _isCurrentlyHidden = true;
  bool _isAuthenticating = false;
  bool _hasTriggeredInitialAuth = false;
  bool _wasBackgrounded = false;
  bool _privacyVeilVisible = false;
  _LockStatusReason? _statusReason;
  Timer? _inactivityTimer;
  bool? _lastFlagSecure;
  bool? _lastShakeEnabled;
  AppLifecycleState? _lastLifecycleState;
  late final PlatformBridge _platform;

  @override
  void initState() {
    super.initState();
    _platform = ref.read(platformBridgeProvider);
    WidgetsBinding.instance.addObserver(this);
    _platform.registerShakeListener(_handleDeviceShake);
  }

  void _handleDeviceShake() {
    if (!mounted || _isCurrentlyHidden) return;
    final settings = ref.read(appSettingsProvider);
    if (!settings.shakeToToggleDiscreet) return;
    unawaited(_toggleDiscreetFromShake());
  }

  Future<void> _toggleDiscreetFromShake() async {
    await ref.read(appSettingsProvider.notifier).toggleDiscreetMode();
    if (!mounted) return;
    final client = ref.read(portfolioProvider).client;
    if (client != null) {
      await ref.read(homeWidgetSyncServiceProvider).syncBackgroundAlerts(client);
    }
  }

  @override
  Future<bool> didPopRoute() async {
    if (_isCurrentlyHidden) {
      // Block Android system Back button while locked, loading, or veiled.
      return true;
    }
    return super.didPopRoute();
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    _platform.registerShakeListener(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// True ONLY when this lock gate itself is running an unlock prompt while the
  /// app is already locked. In-app authentication prompts triggered from an
  /// unlocked session (e.g. Settings toggles) MUST NOT suppress the privacy veil
  /// or background re-locking.
  bool get _isGateAuthInProgress => _isAuthenticating && !_unlocked;

  bool get _isAnyAuthInProgress =>
      _isAuthenticating || ref.read(biometricLockServiceProvider).isAuthenticating;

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
        if (mounted && _unlocked && !_isGateAuthInProgress) {
          FocusManager.instance.primaryFocus?.unfocus();
          _isCurrentlyHidden = true;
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
    final prevLifecycle = _lastLifecycleState;
    _lastLifecycleState = state;
    final settings = ref.read(appSettingsProvider);

    if (state == AppLifecycleState.inactive) {
      final isLeavingForeground =
          prevLifecycle == null || prevLifecycle == AppLifecycleState.resumed;
      if (isLeavingForeground &&
          (settings.biometricLockEnabled || settings.screenshotProtectionEnabled) &&
          !_isGateAuthInProgress &&
          mounted) {
        _isCurrentlyHidden = true;
        setState(() => _privacyVeilVisible = true);
      }
      return;
    }

    // In Flutter's lifecycle state machine, returning from background transitions
    // paused -> hidden -> inactive -> resumed. Never treat paused -> hidden as a
    // new backgrounding event (which would re-lock right after a biometric prompt).
    final isEnteringBackground = state == AppLifecycleState.paused ||
        (state == AppLifecycleState.hidden && prevLifecycle != AppLifecycleState.paused);

    if (isEnteringBackground) {
      _inactivityTimer?.cancel();
      if (settings.biometricLockEnabled && !_isGateAuthInProgress) {
        _wasBackgrounded = true;
        if (mounted && (_unlocked || !_privacyVeilVisible)) {
          FocusManager.instance.primaryFocus?.unfocus();
          _isCurrentlyHidden = true;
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
        if (!_unlocked && !_isAnyAuthInProgress) {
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

    final l10n = mounted ? context.l10n : currentAppL10n;
    final ok = await bioService.authenticate(
      reason: '${l10n.unlock} — ${l10n.appTitle}',
      biometricOnly: settings.biometricStrictOnly,
    );
    if (!mounted) return;

    setState(() {
      _isAuthenticating = false;
      _unlocked = ok;
      if (ok) {
        _hasUnlockedOnce = true;
      } else {
        _statusReason = _LockStatusReason.authFailed;
      }
    });
    if (ok) _resetInactivityTimer();
  }

  @override
  Widget build(BuildContext context) {
    final platform = ref.read(platformBridgeProvider);
    // Sync native Android flags and runtime biometric toggle transitions via ref.listen
    ref.listen<AppSettingsState>(appSettingsProvider, (prev, next) {
      if (!next.isLoaded) return;
      if (_lastFlagSecure != next.screenshotProtectionEnabled) {
        _lastFlagSecure = next.screenshotProtectionEnabled;
        platform.setFlagSecure(next.screenshotProtectionEnabled);
      }

      // Enabling biometric lock from Settings already required biometric verification;
      // mark the active session unlocked immediately to prevent a second prompt or lock flash.
      final enabledAtRuntime =
          prev != null && prev.isLoaded && !prev.biometricLockEnabled && next.biometricLockEnabled;
      final disabledAtRuntime =
          prev != null && prev.biometricLockEnabled && !next.biometricLockEnabled;

      if (enabledAtRuntime) {
        _unlocked = true;
        _hasUnlockedOnce = true;
        _hasTriggeredInitialAuth = true;
        _wasBackgrounded = false;
        _privacyVeilVisible = false;
        _statusReason = null;
        _resetInactivityTimer();
      } else if (disabledAtRuntime) {
        _inactivityTimer?.cancel();
        _wasBackgrounded = false;
        _statusReason = null;
      } else if (prev != null &&
          prev.inactivityTimeoutMinutes != next.inactivityTimeoutMinutes &&
          _unlocked &&
          next.biometricLockEnabled) {
        _resetInactivityTimer();
      }
    });

    final settings = ref.watch(appSettingsProvider);
    final bioService = ref.read(biometricLockServiceProvider);

    if (settings.isLoaded && _lastFlagSecure == null) {
      _lastFlagSecure = settings.screenshotProtectionEnabled;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        platform.setFlagSecure(settings.screenshotProtectionEnabled);
      });
    }

    final isProtected =
        settings.isLoaded && settings.biometricLockEnabled && bioService.isPlatformSupported;
    final isLocked = isProtected && !_unlocked;
    final showLoading = !settings.isLoaded;
    final hideChild = showLoading || isLocked || _privacyVeilVisible;
    _isCurrentlyHidden = hideChild;

    // Only mount widget.child once settings have loaded and the session has been
    // authorized at least once (unlocked via biometrics or lock disabled/unsupported).
    // Prevents cold-start portfolio decryption, Keystore reads, Drive sync, and
    // home widget updates before biometric authentication.
    if (!showLoading && !isLocked && !_hasUnlockedOnce) {
      _hasUnlockedOnce = true;
    }

    final effectiveShakeEnabled =
        settings.isLoaded && settings.shakeToToggleDiscreet && !hideChild;
    if (settings.isLoaded && _lastShakeEnabled != effectiveShakeEnabled) {
      _lastShakeEnabled = effectiveShakeEnabled;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        platform.setShakeDetectorEnabled(effectiveShakeEnabled);
      });
    }

    if (isLocked && !_hasTriggeredInitialAuth) {
      _hasTriggeredInitialAuth = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_unlocked) _triggerUnlock();
      });
    }

    return PopScope(
      canPop: !hideChild,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: isProtected && _unlocked ? (_) => _resetInactivityTimer() : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Once authorized at least once, keep widget.child permanently mounted in a
            // fixed Element slot so subsequent locks, app switches, system SAF/PDF pickers,
            // or toggling biometric lock NEVER destroy the Navigator route stack or
            // discard unsaved form input.
            if (_hasUnlockedOnce)
              Offstage(
                offstage: hideChild,
                child: ExcludeSemantics(
                  excluding: hideChild,
                  child: AbsorbPointer(
                    absorbing: hideChild,
                    child: ExcludeFocus(
                      excluding: hideChild,
                      child: widget.child,
                    ),
                  ),
                ),
              ),
            if (showLoading)
              const Positioned.fill(
                child: Scaffold(
                  backgroundColor: AppColors.darkBg,
                  body: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (isLocked)
              Positioned.fill(
                child: _buildLockOverlay(context),
              )
            else if (_privacyVeilVisible)
              const Positioned.fill(
                child: _PrivacyVeilOverlay(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLockOverlay(BuildContext context) {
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
