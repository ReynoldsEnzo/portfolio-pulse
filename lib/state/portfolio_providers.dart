import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/preferences/app_preferences.dart';
import '../core/security/biometric_lock_service.dart';
import '../core/security/native_bridge.dart';
import '../core/security/secure_vault_service.dart';
import '../data/quotes/quote_service.dart';
import '../data/storage/portfolio_storage.dart';
import '../data/sync/google_drive_sync_service.dart';
import '../data/sync/webdav_sync_service.dart';
import '../data/update/github_update_service.dart';
import 'providers/portfolio_controller.dart';
import 'providers/portfolio_state.dart';
import 'providers/settings_provider.dart';
import 'services/home_widget_sync_service.dart';
import 'services/portfolio_crud_service.dart';
import 'services/portfolio_files_service.dart';
import 'services/quote_refresh_service.dart';
import 'services/sync_coordinator.dart';

export '../core/preferences/app_preferences.dart';
export '../data/sync/sync_transport.dart';
export 'providers/analytics_providers.dart';
export 'providers/portfolio_controller.dart';
export 'providers/portfolio_state.dart';
export 'providers/settings_provider.dart';
export 'services/home_widget_sync_service.dart';
export 'services/portfolio_crud_service.dart';
export 'services/portfolio_files_service.dart';
export 'services/quote_refresh_service.dart';
export 'services/sync_coordinator.dart';

// =============================================================================
// CORE PLATFORM & INFRASTRUCTURE PROVIDERS
// =============================================================================

final appPreferencesProvider = Provider<AppPreferencesStore>(
  (ref) => const SharedPreferencesAppStore(),
);

final platformBridgeProvider = Provider<PlatformBridge>(
  (ref) => NativeBridge.bridge,
);

final storageRepositoryProvider = Provider((ref) => PortfolioStorageRepository());

final liveQuoteServiceProvider = Provider((ref) {
  final svc = LiveQuoteService();
  ref.onDispose(svc.close);
  return svc;
});

final driveSyncServiceProvider = Provider((ref) {
  return GoogleDriveSyncService(
    platformBridge: ref.read(platformBridgeProvider),
  );
});

final webDavSyncServiceProvider = Provider((ref) {
  final svc = WebDavSyncService();
  ref.onDispose(svc.close);
  return svc;
});

final githubUpdateServiceProvider = Provider((ref) {
  final svc = GitHubUpdateService();
  ref.onDispose(svc.close);
  return svc;
});

final biometricLockServiceProvider = Provider((ref) => BiometricLockService());
final secureVaultProvider = Provider((ref) => SecureVaultService());

final homeWidgetSyncServiceProvider = Provider((ref) {
  return HomeWidgetSyncService(
    platform: ref.read(platformBridgeProvider),
    preferences: ref.read(appPreferencesProvider),
    vault: ref.read(secureVaultProvider),
  );
});

// =============================================================================
// STATE NOTIFIER PROVIDERS
// =============================================================================

final appSettingsProvider =
    StateNotifierProvider<AppSettingsNotifier, AppSettingsState>((ref) {
  return AppSettingsNotifier(
    preferences: ref.read(appPreferencesProvider),
    platform: ref.read(platformBridgeProvider),
  );
});

final StateNotifierProvider<PortfolioController, PortfolioState> portfolioProvider =
    StateNotifierProvider<PortfolioController, PortfolioState>((ref) {
  return PortfolioController.withServices(
    storage: ref.read(storageRepositoryProvider),
    vault: ref.read(secureVaultProvider),
    preferences: ref.read(appPreferencesProvider),
    homeWidget: ref.read(homeWidgetSyncServiceProvider),
    onLaunchLoaded: (entry, epoch) =>
        ref.read(syncCoordinatorProvider).maybeAutoSyncDriveOnLaunch(entry, epoch),
  );
});

// =============================================================================
// DOMAIN & USE-CASE SERVICE PROVIDERS
// =============================================================================

final Provider<PortfolioCrudService> portfolioCrudProvider = Provider((ref) {
  final ctrl = ref.watch(portfolioProvider.notifier);
  return PortfolioCrudService(
    ctrl.mutateClient,
    currentEpoch: () => ctrl.portfolioEpoch,
  );
});

final Provider<PortfolioFilesService> portfolioFilesProvider = Provider((ref) {
  return PortfolioFilesService(ref.watch(portfolioProvider.notifier));
});

final Provider<QuoteRefreshService> quoteRefreshServiceProvider = Provider((ref) {
  return QuoteRefreshService(
    ref.watch(portfolioProvider.notifier),
    quotes: ref.read(liveQuoteServiceProvider),
  );
});

final Provider<SyncCoordinator> syncCoordinatorProvider = Provider((ref) {
  return SyncCoordinator(
    controller: ref.watch(portfolioProvider.notifier),
    drive: ref.read(driveSyncServiceProvider),
    webDav: ref.read(webDavSyncServiceProvider),
  );
});
