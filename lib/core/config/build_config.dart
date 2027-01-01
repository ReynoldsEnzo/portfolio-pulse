import 'package:portfolio_pulse_drive_sync/portfolio_pulse_drive_sync.dart'
    show kGoogleDriveSupportedBuild;

/// Canonical compile-time flag identifying FOSS / F-Droid builds across the
/// entire Dart codebase (UI, Drive sync gating, and GitHub APK self-updater).
///
/// Always `true` whenever either:
/// - `--dart-define=FOSS_BUILD=true` is passed, OR
/// - the Google-free `portfolio_pulse_drive_sync_foss` override package is active
///   (`kGoogleDriveSupportedBuild == false`).
const bool kIsFossBuild =
    bool.fromEnvironment('FOSS_BUILD', defaultValue: !kGoogleDriveSupportedBuild) ||
        !kGoogleDriveSupportedBuild;
