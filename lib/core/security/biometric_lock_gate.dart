import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../state/portfolio_providers.dart';
import '../l10n/l10n_ext.dart';
import '../theme/app_theme.dart';
import 'native_bridge.dart';

/// Explicit lock phase for [BiometricLockGate].
enum BiometricGatePhase {
  locked,
  authenticating,
  pendingResumeUnlock,
  unlocked,
}

/// Optional reason shown on the lock screen.
enum BiometricLockReason {
  none,
  inactivity,
  authFailed,
}

/// Immutable state owned by [BiometricGateStateMachine].
class BiometricGateMachineState {
  final BiometricGatePhase phase;
  final AppLifecycleState lifecycle;
  final bool veilVisible;
  final bool autoUnlockOnResume;
  final bool backgroundedDuringAuth;
  final BiometricLockReason reason;

  const BiometricGateMachineState({
    this.phase = BiometricGatePhase.locked,
    this.lifecycle = AppLifecycleState.resumed,
    this.veilVisible = false,
    this.autoUnlockOnResume = false,
    this.backgroundedDuringAuth = false,
    this.reason = BiometricLockReason.none,
  });

  BiometricGateMachineState copyWith({
    BiometricGatePhase? phase,
    AppLifecycleState? lifecycle,
    bool? veilVisible,
    bool? autoUnlockOnResume,
    bool? backgroundedDuringAuth,
    BiometricLockReason? reason,
  }) {
    return BiometricGateMachineState(
      phase: phase ?? this.phase,
      lifecycle: lifecycle ?? this.lifecycle,
      veilVisible: veilVisible ?? this.veilVisible,
      autoUnlockOnResume: autoUnlockOnResume ?? this.autoUnlockOnResume,
      backgroundedDuringAuth: backgroundedDuringAuth ?? this.backgroundedDuringAuth,
      reason: reason ?? this.reason,
    );
  }
}

/// Deterministic output of a [BiometricGateStateMachine] transition.
class BiometricGateTransition {
  final BiometricGateMachineState state;
  final bool shouldTriggerAuth;
  final bool shouldResetInactivityTimer;
  final bool shouldCancelInactivityTimer;
  final bool shouldUnfocus;

  const BiometricGateTransition(
    this.state, {
    this.shouldTriggerAuth = false,
    this.shouldResetInactivityTimer = false,
    this.shouldCancelInactivityTimer = false,
    this.shouldUnfocus = false,
  });
}

/// Pure, exhaustive state machine governing [BiometricLockGate].
///
/// Centralizes the security invariants:
/// - **Can only transition to [BiometricGatePhase.unlocked] while
///   `lifecycle == AppLifecycleState.resumed`** ([canTransitionToUnlocked]).
/// - When OS biometric dismissal resolves auth during `AppLifecycleState.inactive`
///   without backgrounding, enters [BiometricGatePhase.pendingResumeUnlock]
///   (child stays hidden) until `resumed` arrives, and revokes fail-closed on
///   any background lifecycle event (`hidden` / `paused` / `detached`).
class BiometricGateStateMachine {
  const BiometricGateStateMachine._();

  /// Single source of truth for unlock eligibility.
  static bool canTransitionToUnlocked(AppLifecycleState lifecycle) =>
      lifecycle == AppLifecycleState.resumed;

  /// Exhaustive `(phase, lifecycleEvent)` transition table.
  static BiometricGateTransition onLifecycle(
    BiometricGateMachineState current,
    AppLifecycleState nextLifecycle, {
    required bool biometricLockEnabled,
    required bool screenshotProtectionEnabled,
  }) {
    final prevLifecycle = current.lifecycle;
    final wantsVeil = biometricLockEnabled || screenshotProtectionEnabled;
    final isLeavingForeground = prevLifecycle == AppLifecycleState.resumed;
    // Flutter transitions paused -> hidden -> inactive -> resumed when returning
    // from background; never treat paused -> hidden as a fresh backgrounding event.
    final isEnteringHiddenFromForeground =
        nextLifecycle == AppLifecycleState.hidden && prevLifecycle != AppLifecycleState.paused;

    return switch ((current.phase, nextLifecycle)) {
      // -----------------------------------------------------------------------
      // UNLOCKED
      // -----------------------------------------------------------------------
      (BiometricGatePhase.unlocked, AppLifecycleState.inactive) => BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            veilVisible: (isLeavingForeground && wantsVeil) ? true : current.veilVisible,
            backgroundedDuringAuth: false,
          ),
        ),
      (BiometricGatePhase.unlocked, AppLifecycleState.hidden) => isEnteringHiddenFromForeground
          ? (biometricLockEnabled
              ? BiometricGateTransition(
                  current.copyWith(
                    phase: BiometricGatePhase.locked,
                    lifecycle: nextLifecycle,
                    veilVisible: true,
                    autoUnlockOnResume: true,
                    backgroundedDuringAuth: false,
                    reason: BiometricLockReason.none,
                  ),
                  shouldCancelInactivityTimer: true,
                  shouldUnfocus: true,
                )
              : BiometricGateTransition(
                  current.copyWith(
                    lifecycle: nextLifecycle,
                    veilVisible: wantsVeil ? true : current.veilVisible,
                    backgroundedDuringAuth: false,
                  ),
                  shouldCancelInactivityTimer: true,
                ))
          : BiometricGateTransition(current.copyWith(lifecycle: nextLifecycle)),
      (BiometricGatePhase.unlocked, AppLifecycleState.paused) ||
      (BiometricGatePhase.unlocked, AppLifecycleState.detached) =>
        biometricLockEnabled
            ? BiometricGateTransition(
                current.copyWith(
                  phase: BiometricGatePhase.locked,
                  lifecycle: nextLifecycle,
                  veilVisible: true,
                  autoUnlockOnResume: true,
                  backgroundedDuringAuth: false,
                  reason: BiometricLockReason.none,
                ),
                shouldCancelInactivityTimer: true,
                shouldUnfocus: true,
              )
            : BiometricGateTransition(
                current.copyWith(
                  lifecycle: nextLifecycle,
                  veilVisible: wantsVeil ? true : current.veilVisible,
                  backgroundedDuringAuth: false,
                ),
                shouldCancelInactivityTimer: true,
              ),
      (BiometricGatePhase.unlocked, AppLifecycleState.resumed) => BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            veilVisible: false,
            autoUnlockOnResume: false,
            backgroundedDuringAuth: false,
          ),
          shouldResetInactivityTimer: true,
        ),

      // -----------------------------------------------------------------------
      // AUTHENTICATING (gate biometric prompt active)
      // -----------------------------------------------------------------------
      (BiometricGatePhase.authenticating, AppLifecycleState.inactive) => BiometricGateTransition(
          // OS biometric sheet puts Flutter into inactive without pausing it;
          // record lifecycle without marking backgroundedDuringAuth or raising a duplicate veil.
          current.copyWith(lifecycle: nextLifecycle),
        ),
      (BiometricGatePhase.authenticating, AppLifecycleState.hidden) => BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            backgroundedDuringAuth:
                isEnteringHiddenFromForeground ? true : current.backgroundedDuringAuth,
            veilVisible: isEnteringHiddenFromForeground ? true : current.veilVisible,
            autoUnlockOnResume:
                isEnteringHiddenFromForeground ? true : current.autoUnlockOnResume,
          ),
          shouldCancelInactivityTimer: true,
        ),
      (BiometricGatePhase.authenticating, AppLifecycleState.paused) ||
      (BiometricGatePhase.authenticating, AppLifecycleState.detached) =>
        BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            backgroundedDuringAuth: true,
            veilVisible: true,
            autoUnlockOnResume: true,
          ),
          shouldCancelInactivityTimer: true,
        ),
      (BiometricGatePhase.authenticating, AppLifecycleState.resumed) => BiometricGateTransition(
          // Preserve backgroundedDuringAuth so a stale auth callback from a
          // backgrounded session still fails closed on completion.
          current.copyWith(
            lifecycle: nextLifecycle,
            veilVisible: false,
          ),
        ),

      // -----------------------------------------------------------------------
      // PENDING RESUME UNLOCK (auth succeeded during OS sheet inactive window)
      // -----------------------------------------------------------------------
      (BiometricGatePhase.pendingResumeUnlock, AppLifecycleState.resumed) =>
        BiometricGateTransition(
          current.copyWith(
            phase: BiometricGatePhase.unlocked,
            lifecycle: nextLifecycle,
            veilVisible: false,
            autoUnlockOnResume: false,
            backgroundedDuringAuth: false,
            reason: BiometricLockReason.none,
          ),
          shouldTriggerAuth: false,
          shouldResetInactivityTimer: true,
        ),
      (BiometricGatePhase.pendingResumeUnlock, AppLifecycleState.inactive) =>
        BiometricGateTransition(
          current.copyWith(lifecycle: nextLifecycle),
        ),
      (BiometricGatePhase.pendingResumeUnlock, AppLifecycleState.hidden) ||
      (BiometricGatePhase.pendingResumeUnlock, AppLifecycleState.paused) ||
      (BiometricGatePhase.pendingResumeUnlock, AppLifecycleState.detached) =>
        BiometricGateTransition(
          // Fail-closed: revoke pending unlock if app backgrounds before resumed arrives.
          current.copyWith(
            phase: BiometricGatePhase.locked,
            lifecycle: nextLifecycle,
            veilVisible: true,
            autoUnlockOnResume: true,
            backgroundedDuringAuth: false,
            reason: BiometricLockReason.none,
          ),
          shouldCancelInactivityTimer: true,
        ),

      // -----------------------------------------------------------------------
      // LOCKED
      // -----------------------------------------------------------------------
      (BiometricGatePhase.locked, AppLifecycleState.inactive) => BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            veilVisible: (isLeavingForeground && wantsVeil) ? true : current.veilVisible,
          ),
        ),
      (BiometricGatePhase.locked, AppLifecycleState.hidden) => BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            veilVisible: isEnteringHiddenFromForeground && wantsVeil ? true : current.veilVisible,
            autoUnlockOnResume: (isEnteringHiddenFromForeground && biometricLockEnabled)
                ? true
                : current.autoUnlockOnResume,
          ),
          shouldCancelInactivityTimer: true,
        ),
      (BiometricGatePhase.locked, AppLifecycleState.paused) ||
      (BiometricGatePhase.locked, AppLifecycleState.detached) =>
        BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            veilVisible: wantsVeil ? true : current.veilVisible,
            autoUnlockOnResume: biometricLockEnabled ? true : current.autoUnlockOnResume,
          ),
          shouldCancelInactivityTimer: true,
        ),
      (BiometricGatePhase.locked, AppLifecycleState.resumed) => BiometricGateTransition(
          current.copyWith(
            lifecycle: nextLifecycle,
            veilVisible: false,
            autoUnlockOnResume: false,
            backgroundedDuringAuth: false,
          ),
          shouldTriggerAuth: biometricLockEnabled && current.autoUnlockOnResume,
        ),
    };
  }

  /// Begins an unlock authentication challenge.
  static BiometricGateTransition onAuthStarted(BiometricGateMachineState current) {
    if (current.phase == BiometricGatePhase.authenticating ||
        current.phase == BiometricGatePhase.pendingResumeUnlock) {
      return BiometricGateTransition(current);
    }
    return BiometricGateTransition(
      current.copyWith(
        phase: BiometricGatePhase.authenticating,
        autoUnlockOnResume: false,
        backgroundedDuringAuth: false,
        reason: BiometricLockReason.none,
      ),
    );
  }

  /// Marks a locked session to trigger biometric auth automatically on the next
  /// [AppLifecycleState.resumed] event (e.g., cold start while non-resumed).
  static BiometricGateTransition onRequireAutoUnlockOnResume(
    BiometricGateMachineState current,
  ) {
    if (current.phase != BiometricGatePhase.locked || current.autoUnlockOnResume) {
      return BiometricGateTransition(current);
    }
    return BiometricGateTransition(
      current.copyWith(autoUnlockOnResume: true),
    );
  }

  /// Resolves an unlock authentication challenge.
  /// Enforces the security invariant: can only transition to [BiometricGatePhase.unlocked]
  /// when `!backgroundedDuringAuth && lifecycle == AppLifecycleState.resumed`.
  /// When auth succeeds during `inactive` without backgrounding (OS sheet dismissal race),
  /// transitions to [BiometricGatePhase.pendingResumeUnlock] while keeping child hidden.
  static BiometricGateTransition onAuthCompleted(
    BiometricGateMachineState current, {
    required bool succeeded,
  }) {
    if (current.phase != BiometricGatePhase.authenticating) {
      return BiometricGateTransition(current);
    }
    if (succeeded) {
      if (!current.backgroundedDuringAuth && canTransitionToUnlocked(current.lifecycle)) {
        return BiometricGateTransition(
          current.copyWith(
            phase: BiometricGatePhase.unlocked,
            veilVisible: false,
            autoUnlockOnResume: false,
            backgroundedDuringAuth: false,
            reason: BiometricLockReason.none,
          ),
          shouldResetInactivityTimer: true,
        );
      }
      if (!current.backgroundedDuringAuth && current.lifecycle == AppLifecycleState.inactive) {
        return BiometricGateTransition(
          current.copyWith(
            phase: BiometricGatePhase.pendingResumeUnlock,
            veilVisible: false,
            autoUnlockOnResume: false,
            backgroundedDuringAuth: false,
            reason: BiometricLockReason.none,
          ),
          shouldTriggerAuth: false,
        );
      }
      // Fail-closed: app was backgrounded during auth or is hidden/paused/detached.
      return BiometricGateTransition(
        current.copyWith(
          phase: BiometricGatePhase.locked,
          veilVisible: true,
          autoUnlockOnResume: true,
          backgroundedDuringAuth: false,
          reason: BiometricLockReason.none,
        ),
        shouldCancelInactivityTimer: true,
      );
    }
    return BiometricGateTransition(
      current.copyWith(
        phase: BiometricGatePhase.locked,
        autoUnlockOnResume:
            current.lifecycle == AppLifecycleState.resumed ? false : current.autoUnlockOnResume,
        backgroundedDuringAuth: false,
        reason: BiometricLockReason.authFailed,
      ),
      shouldCancelInactivityTimer: true,
    );
  }

  /// Fails closed if [BiometricGatePhase.pendingResumeUnlock] does not receive
  /// [AppLifecycleState.resumed] within the bounded dismissal window.
  static BiometricGateTransition onPendingResumeTimeout(BiometricGateMachineState current) {
    if (current.phase != BiometricGatePhase.pendingResumeUnlock) {
      return BiometricGateTransition(current);
    }
    return BiometricGateTransition(
      current.copyWith(
        phase: BiometricGatePhase.locked,
        autoUnlockOnResume: false,
        backgroundedDuringAuth: false,
        reason: BiometricLockReason.none,
      ),
      shouldCancelInactivityTimer: true,
    );
  }

  /// Locks an unlocked session after inactivity timeout.
  static BiometricGateTransition onInactivityTimeout(BiometricGateMachineState current) {
    if (current.phase != BiometricGatePhase.unlocked) {
      return BiometricGateTransition(current);
    }
    return BiometricGateTransition(
      current.copyWith(
        phase: BiometricGatePhase.locked,
        backgroundedDuringAuth: false,
        reason: BiometricLockReason.inactivity,
      ),
      shouldCancelInactivityTimer: true,
      shouldUnfocus: true,
    );
  }

  /// Handles runtime settings toggles from the Settings screen.
  static BiometricGateTransition onSettingsToggled(
    BiometricGateMachineState current, {
    required bool enabledAtRuntime,
    required bool disabledAtRuntime,
  }) {
    if (enabledAtRuntime) {
      if (canTransitionToUnlocked(current.lifecycle)) {
        return BiometricGateTransition(
          current.copyWith(
            phase: BiometricGatePhase.unlocked,
            veilVisible: false,
            autoUnlockOnResume: false,
            backgroundedDuringAuth: false,
            reason: BiometricLockReason.none,
          ),
          shouldResetInactivityTimer: true,
        );
      }
      if (current.lifecycle == AppLifecycleState.inactive) {
        return BiometricGateTransition(
          current.copyWith(
            phase: BiometricGatePhase.pendingResumeUnlock,
            veilVisible: false,
            autoUnlockOnResume: false,
            backgroundedDuringAuth: false,
            reason: BiometricLockReason.none,
          ),
          shouldTriggerAuth: false,
        );
      }
      return BiometricGateTransition(
        current.copyWith(
          phase: BiometricGatePhase.locked,
          veilVisible: true,
          autoUnlockOnResume: true,
          backgroundedDuringAuth: false,
          reason: BiometricLockReason.none,
        ),
        shouldCancelInactivityTimer: true,
      );
    }
    if (disabledAtRuntime) {
      return BiometricGateTransition(
        current.copyWith(
          phase: BiometricGatePhase.locked,
          veilVisible: canTransitionToUnlocked(current.lifecycle) ? false : current.veilVisible,
          autoUnlockOnResume: false,
          backgroundedDuringAuth: false,
          reason: BiometricLockReason.none,
        ),
        shouldCancelInactivityTimer: true,
      );
    }
    return BiometricGateTransition(current);
  }
}

/// Protects the entire app behind:
/// 1. Biometric / fingerprint lock on launch & return from background
/// 2. Privacy veil on AppLifecycleState.inactive (prevents app-switcher leaks)
/// 3. Configurable inactivity auto-lock timer
/// 4. Android FLAG_SECURE screenshot / screen-recording protection
class BiometricLockGate extends ConsumerStatefulWidget {
  /// Maximum time [BiometricGatePhase.pendingResumeUnlock] waits for the OS
  /// biometric sheet to dismiss and deliver [AppLifecycleState.resumed] before
  /// failing closed back to [BiometricGatePhase.locked].
  static const Duration pendingResumeTimeout = Duration(seconds: 2);

  final Widget child;

  const BiometricLockGate({super.key, required this.child});

  @override
  ConsumerState<BiometricLockGate> createState() => _BiometricLockGateState();
}

class _BiometricLockGateState extends ConsumerState<BiometricLockGate>
    with WidgetsBindingObserver {
  BiometricGateMachineState _machine = const BiometricGateMachineState();
  bool _hasUnlockedOnce = false;
  bool _hasTriggeredInitialAuth = false;
  Timer? _inactivityTimer;
  Timer? _pendingResumeTimer;
  bool? _lastFlagSecure;
  bool? _lastShakeEnabled;
  late final PlatformBridge _platform;

  @override
  void initState() {
    super.initState();
    _platform = ref.read(platformBridgeProvider);
    final initialLifecycle = WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    _machine = BiometricGateMachineState(lifecycle: initialLifecycle);
    WidgetsBinding.instance.addObserver(this);
    _platform.registerShakeListener(_handleDeviceShake);
  }

  bool _isChildHidden(AppSettingsState settings) {
    final bioService = ref.read(biometricLockServiceProvider);
    final isProtected =
        settings.isLoaded && settings.biometricLockEnabled && bioService.isPlatformSupported;
    final isLocked = isProtected && _machine.phase != BiometricGatePhase.unlocked;
    return !settings.isLoaded || isLocked || _machine.veilVisible;
  }

  void _handleDeviceShake() {
    if (!mounted) return;
    final settings = ref.read(appSettingsProvider);
    if (_isChildHidden(settings) || !settings.shakeToToggleDiscreet) return;
    unawaited(_toggleDiscreetFromShake());
  }

  Future<void> _toggleDiscreetFromShake() async {
    await ref.read(appSettingsProvider.notifier).toggleDiscreetMode();
    if (!mounted) return;
    final pState = ref.read(portfolioProvider);
    final client = pState.client;
    if (client != null) {
      await ref.read(homeWidgetSyncServiceProvider).syncBackgroundAlerts(
            client,
            portfolioEntryId: pState.activeEntry?.id,
          );
    }
  }

  @override
  Future<bool> didPopRoute() async {
    final settings = ref.read(appSettingsProvider);
    if (_isChildHidden(settings)) {
      // Block Android system Back button while locked, loading, or veiled.
      return true;
    }
    return super.didPopRoute();
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    _pendingResumeTimer?.cancel();
    _platform.registerShakeListener(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncPendingResumeTimer() {
    if (_machine.phase == BiometricGatePhase.pendingResumeUnlock) {
      _pendingResumeTimer ??= Timer(
        BiometricLockGate.pendingResumeTimeout,
        _handlePendingResumeTimeout,
      );
    } else {
      _pendingResumeTimer?.cancel();
      _pendingResumeTimer = null;
    }
  }

  void _handlePendingResumeTimeout() {
    _pendingResumeTimer = null;
    if (!mounted || _machine.phase != BiometricGatePhase.pendingResumeUnlock) {
      return;
    }
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      final settings = ref.read(appSettingsProvider);
      _applyTransition(
        BiometricGateStateMachine.onLifecycle(
          _machine,
          AppLifecycleState.resumed,
          biometricLockEnabled: settings.biometricLockEnabled,
          screenshotProtectionEnabled: settings.screenshotProtectionEnabled,
        ),
      );
      return;
    }
    _applyTransition(BiometricGateStateMachine.onPendingResumeTimeout(_machine));
  }

  void _syncBindingResumedIfNeeded(
    AppSettingsState settings, {
    bool callSetState = false,
    bool allowAutoTriggerAuth = true,
  }) {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        _machine.lifecycle == AppLifecycleState.inactive) {
      _applyTransition(
        BiometricGateStateMachine.onLifecycle(
          _machine,
          AppLifecycleState.resumed,
          biometricLockEnabled: allowAutoTriggerAuth ? settings.biometricLockEnabled : false,
          screenshotProtectionEnabled: settings.screenshotProtectionEnabled,
        ),
        callSetState: callSetState,
      );
    }
  }

  void _applyTransition(BiometricGateTransition transition, {bool callSetState = true}) {
    if (transition.shouldCancelInactivityTimer) {
      _inactivityTimer?.cancel();
    }
    if (transition.shouldUnfocus) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    if (callSetState && mounted) {
      setState(() {
        _machine = transition.state;
        if (_machine.phase == BiometricGatePhase.unlocked) {
          _hasUnlockedOnce = true;
        }
      });
    } else {
      _machine = transition.state;
      if (_machine.phase == BiometricGatePhase.unlocked) {
        _hasUnlockedOnce = true;
      }
    }
    _syncPendingResumeTimer();
    if (transition.shouldResetInactivityTimer) {
      _resetInactivityTimer();
    }
    if (transition.shouldTriggerAuth &&
        !ref.read(biometricLockServiceProvider).isAuthenticating) {
      _triggerUnlock();
    }
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    final settings = ref.read(appSettingsProvider);
    final bioService = ref.read(biometricLockServiceProvider);
    if (!settings.biometricLockEnabled ||
        !bioService.isPlatformSupported ||
        settings.inactivityTimeoutMinutes <= 0 ||
        _machine.phase != BiometricGatePhase.unlocked) {
      return;
    }
    _inactivityTimer = Timer(
      Duration(minutes: settings.inactivityTimeoutMinutes),
      () {
        if (!mounted) return;
        _applyTransition(BiometricGateStateMachine.onInactivityTimeout(_machine));
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final settings = ref.read(appSettingsProvider);
    final transition = BiometricGateStateMachine.onLifecycle(
      _machine,
      state,
      biometricLockEnabled: settings.biometricLockEnabled,
      screenshotProtectionEnabled: settings.screenshotProtectionEnabled,
    );
    _applyTransition(transition);
  }

  Future<void> _triggerUnlock() async {
    if (_machine.phase == BiometricGatePhase.authenticating ||
        _machine.phase == BiometricGatePhase.pendingResumeUnlock) {
      return;
    }
    _hasTriggeredInitialAuth = true;
    final bioService = ref.read(biometricLockServiceProvider);
    final settings = ref.read(appSettingsProvider);
    if (!bioService.isPlatformSupported) {
      _applyTransition(
        BiometricGateStateMachine.onAuthCompleted(
          BiometricGateStateMachine.onAuthStarted(_machine).state,
          succeeded: true,
        ),
      );
      return;
    }

    _applyTransition(BiometricGateStateMachine.onAuthStarted(_machine));

    final l10n = mounted ? context.l10n : currentAppL10n;
    final ok = await bioService.authenticate(
      reason: '${l10n.unlock} — ${l10n.appTitle}',
      biometricOnly: settings.biometricStrictOnly,
    );
    if (!mounted) return;

    // Defensive OEM sync: if the platform binding already returned to resumed
    // without delivering didChangeAppLifecycleState(resumed) yet, sync before
    // resolving auth (keeping backgroundedDuringAuth intact).
    _syncBindingResumedIfNeeded(ref.read(appSettingsProvider));

    _applyTransition(
      BiometricGateStateMachine.onAuthCompleted(_machine, succeeded: ok),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = ref.read(platformBridgeProvider);
    ref.listen<AppSettingsState>(appSettingsProvider, (prev, next) {
      if (!next.isLoaded) return;
      if (_lastFlagSecure != next.screenshotProtectionEnabled) {
        _lastFlagSecure = next.screenshotProtectionEnabled;
        platform.setFlagSecure(next.screenshotProtectionEnabled);
      }

      final enabledAtRuntime =
          prev != null && prev.isLoaded && !prev.biometricLockEnabled && next.biometricLockEnabled;
      final disabledAtRuntime =
          prev != null && prev.biometricLockEnabled && !next.biometricLockEnabled;

      if (enabledAtRuntime || disabledAtRuntime) {
        if (enabledAtRuntime) {
          _hasTriggeredInitialAuth = true;
        }
        _syncBindingResumedIfNeeded(
          next,
          callSetState: false,
          allowAutoTriggerAuth: false,
        );
        _applyTransition(
          BiometricGateStateMachine.onSettingsToggled(
            _machine,
            enabledAtRuntime: enabledAtRuntime,
            disabledAtRuntime: disabledAtRuntime,
          ),
          callSetState: false,
        );
      } else if (prev != null &&
          prev.inactivityTimeoutMinutes != next.inactivityTimeoutMinutes &&
          _machine.phase == BiometricGatePhase.unlocked &&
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
    final isLocked = isProtected && _machine.phase != BiometricGatePhase.unlocked;
    final showLoading = !settings.isLoaded;
    final hideChild = showLoading || isLocked || _machine.veilVisible;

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
      if (_machine.lifecycle == AppLifecycleState.resumed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _machine.phase != BiometricGatePhase.locked) return;
          if (_machine.lifecycle == AppLifecycleState.resumed) {
            _triggerUnlock();
          } else {
            _applyTransition(
              BiometricGateStateMachine.onRequireAutoUnlockOnResume(_machine),
              callSetState: false,
            );
          }
        });
      } else {
        _applyTransition(
          BiometricGateStateMachine.onRequireAutoUnlockOnResume(_machine),
          callSetState: false,
        );
      }
    }

    return PopScope(
      canPop: !hideChild,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: isProtected && _machine.phase == BiometricGatePhase.unlocked
            ? (_) => _resetInactivityTimer()
            : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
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
            else if (_machine.veilVisible)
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
    final isVerifying = _machine.phase == BiometricGatePhase.authenticating ||
        _machine.phase == BiometricGatePhase.pendingResumeUnlock;
    final statusMessage = switch (_machine.reason) {
      BiometricLockReason.inactivity => l10n.bioLockedInactivity,
      BiometricLockReason.authFailed => l10n.bioAuthFailed,
      BiometricLockReason.none => null,
    };
    final accent = AppColors.accentFor(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: theme.cardTheme.color ?? theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: theme.colorScheme.outline,
                    width: 1,
                  ),
                ),
                child: Icon(
                  Icons.fingerprint_rounded,
                  color: accent,
                  size: 38,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                l10n.appTitle,
                style: theme.textTheme.headlineMedium,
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
                  style: TextStyle(
                    color: AppColors.lossFor(context),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: isVerifying ? null : _triggerUnlock,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: isVerifying
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.fingerprint_rounded, size: 20),
                  label: Text(
                    isVerifying ? l10n.verifying : l10n.unlock,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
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
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppColors.darkCard,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.darkBorder),
            ),
            child: const Icon(Icons.shield_outlined, color: AppColors.primaryLight, size: 32),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.appTitle,
            style: const TextStyle(
              fontFamily: AppTypography.serifFamily,
              fontFamilyFallback: AppTypography.serifFallback,
              color: AppColors.darkTextPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}
