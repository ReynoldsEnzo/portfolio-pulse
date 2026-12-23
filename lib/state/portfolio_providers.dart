import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show PlatformDispatcher;
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/formatting/formatters.dart';
import '../core/l10n/l10n_ext.dart';
import '../core/logging/app_logger.dart';
import '../core/security/background_alerts_scheduler.dart';
import '../core/security/biometric_lock_service.dart';
import '../core/security/native_bridge.dart';
import '../core/security/secure_vault_service.dart';
import '../data/quotes/quote_service.dart';
import '../data/storage/portfolio_storage.dart';
import '../data/sync/google_drive_sync_service.dart';
import '../data/sync/webdav_sync_service.dart';
import '../data/update/github_update_service.dart';
import '../domain/engine/portfolio_analytics.dart';
import '../domain/models/portfolio_models.dart';
import '../domain/parser/portfolio_crypto.dart';
import '../domain/parser/portfolio_xml_codec.dart';

part 'providers/settings_provider.dart';
part 'providers/portfolio_controller.dart';
part 'providers/portfolio_files_and_sync_extension.dart';
part 'providers/portfolio_crud_extension.dart';
part 'providers/analytics_providers.dart';

final storageRepositoryProvider = Provider((ref) => PortfolioStorageRepository());
final liveQuoteServiceProvider = Provider((ref) {
  final svc = LiveQuoteService();
  ref.onDispose(svc.close);
  return svc;
});
final driveSyncServiceProvider = Provider((ref) => GoogleDriveSyncService());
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


final portfolioProvider = StateNotifierProvider<PortfolioController, PortfolioState>((ref) {
  return PortfolioController(
    ref.read(storageRepositoryProvider),
    ref.read(liveQuoteServiceProvider),
    ref.read(driveSyncServiceProvider),
    vault: ref.read(secureVaultProvider),
  );
});

