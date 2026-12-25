import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/background_alerts_scheduler.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryVault extends SecureVaultService {
  final Map<String, String> _passwords = {};
  String? alertsJson;

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    _passwords[portfolioId] = password;
  }

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => _passwords[portfolioId];

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {
    _passwords.remove(portfolioId);
  }

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => null;

  @override
  Future<void> savePriceAlertsJson(String rawJson) async {
    alertsJson = rawJson;
  }

  @override
  Future<String?> readPriceAlertsJson() async => alertsJson;

  @override
  Future<void> clearPriceAlertsJson() async {
    alertsJson = null;
  }
}

class _ConfigurableBiometricService extends BiometricLockService {
  bool available;
  bool enrolledBiometrics;
  bool authResult;
  final List<({String reason, bool biometricOnly})> calls = [];

  _ConfigurableBiometricService({
    this.available = true,
    this.enrolledBiometrics = true,
    this.authResult = true,
  });

  @override
  bool get isPlatformSupported => true;

  @override
  Future<bool> isBiometricAvailable() async => available;

  @override
  Future<bool> hasEnrolledBiometrics() async => enrolledBiometrics;

  @override
  Future<bool> authenticate({
    String reason = '',
    bool biometricOnly = false,
  }) async {
    calls.add((reason: reason, biometricOnly: biometricOnly));
    final ok = biometricOnly ? enrolledBiometrics : available;
    if (!ok) return false;
    return authResult;
  }
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('de_DE');
  });

  tearDown(() {
    NativeBridge.debugOnUpdateHomeWidget = null;
    NativeBridge.debugOnClearHomeWidget = null;
    NativeBridge.debugOnScheduleBackgroundAlerts = null;
  });

  group('Biometric Settings Hardening', () {
    Future<(AppSettingsNotifier, _ConfigurableBiometricService)> pumpSettings(
      WidgetTester tester, {
      required AppSettingsState initialSettings,
      required _ConfigurableBiometricService bio,
    }) async {
      SharedPreferences.setMockInitialValues({
        'app_biometric_lock': initialSettings.biometricLockEnabled,
        'app_biometric_strict': initialSettings.biometricStrictOnly,
      });
      AppFormatters.defaultLocale = 'en_US';
      late AppSettingsNotifier settingsNotifier;
      final tempDir = await tester.runAsync(() => Directory.systemTemp.createTemp('pp_set_bio_'));
      addTearDown(() async {
        await tester.runAsync(() async {
          if (tempDir != null && await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVault();
      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biometricLockServiceProvider.overrideWithValue(bio),
            secureVaultProvider.overrideWithValue(vault),
            storageRepositoryProvider.overrideWithValue(repo),
            portfolioProvider.overrideWith((_) => ctrl),
            appSettingsProvider.overrideWith((_) {
              settingsNotifier = AppSettingsNotifier();
              // ignore: invalid_use_of_protected_member
              settingsNotifier.state = initialSettings;
              return settingsNotifier;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const SettingsAndSyncScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (settingsNotifier, bio);
    }

    Future<void> scrollToAndTap(WidgetTester tester, Finder target) async {
      await tester.scrollUntilVisible(
        target,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Disabling biometric lock fails closed when isBiometricAvailable returns false (transient PlatformException)',
      (WidgetTester tester) async {
        final bio = _ConfigurableBiometricService(
          available: false, // simulates transient PlatformException swallowed by isBiometricAvailable
          enrolledBiometrics: false,
          authResult: true,
        );
        final (notifier, _) = await pumpSettings(
          tester,
          initialSettings: const AppSettingsState(
            biometricLockEnabled: true,
            biometricStrictOnly: false,
            isLoaded: true,
          ),
          bio: bio,
        );

        await scrollToAndTap(tester, find.text('Fingerprint lock'));

        // Must have attempted authenticate and refused to disable!
        expect(bio.calls.length, 1);
        expect(bio.calls.single.biometricOnly, isFalse);
        // ignore: invalid_use_of_protected_member
        expect(notifier.state.biometricLockEnabled, isTrue);
      },
    );

    testWidgets(
      'Disabling biometric lock honors biometricStrictOnly=true',
      (WidgetTester tester) async {
        final bio = _ConfigurableBiometricService(
          available: true,
          enrolledBiometrics: true,
          authResult: true,
        );
        final (notifier, _) = await pumpSettings(
          tester,
          initialSettings: const AppSettingsState(
            biometricLockEnabled: true,
            biometricStrictOnly: true,
            isLoaded: true,
          ),
          bio: bio,
        );

        await scrollToAndTap(tester, find.text('Fingerprint lock'));

        expect(bio.calls.length, 1);
        expect(bio.calls.single.biometricOnly, isTrue);
        // ignore: invalid_use_of_protected_member
        expect(notifier.state.biometricLockEnabled, isFalse);
      },
    );

    testWidgets(
      'Enabling strict-biometric mode refuses PIN-only devices (no enrolled biometrics)',
      (WidgetTester tester) async {
        final bio = _ConfigurableBiometricService(
          available: true, // PIN/device credential available
          enrolledBiometrics: false, // NO biometrics enrolled
          authResult: true,
        );
        final (notifier, _) = await pumpSettings(
          tester,
          initialSettings: const AppSettingsState(
            biometricLockEnabled: true,
            biometricStrictOnly: false,
            isLoaded: true,
          ),
          bio: bio,
        );

        await scrollToAndTap(tester, find.text('Strict biometrics only'));

        // Must NOT enable strict mode and must NOT lock out PIN-only user!
        expect(bio.calls, isEmpty);
        // ignore: invalid_use_of_protected_member
        expect(notifier.state.biometricStrictOnly, isFalse);
      },
    );

    testWidgets(
      'Enabling strict-biometric mode succeeds only after live strict biometric verification',
      (WidgetTester tester) async {
        final bio = _ConfigurableBiometricService(
          available: true,
          enrolledBiometrics: true,
          authResult: true,
        );
        final (notifier, _) = await pumpSettings(
          tester,
          initialSettings: const AppSettingsState(
            biometricLockEnabled: true,
            biometricStrictOnly: false,
            isLoaded: true,
          ),
          bio: bio,
        );

        await scrollToAndTap(tester, find.text('Strict biometrics only'));

        expect(bio.calls.length, 1);
        expect(bio.calls.single.biometricOnly, isTrue);
        // ignore: invalid_use_of_protected_member
        expect(notifier.state.biometricStrictOnly, isTrue);
      },
    );

    testWidgets(
      'Disabling strict-biometric mode requires strict biometric auth and fails closed on cancel',
      (WidgetTester tester) async {
        final bio = _ConfigurableBiometricService(
          available: true,
          enrolledBiometrics: true,
          authResult: false, // user cancels or fails biometric check
        );
        final (notifier, _) = await pumpSettings(
          tester,
          initialSettings: const AppSettingsState(
            biometricLockEnabled: true,
            biometricStrictOnly: true,
            isLoaded: true,
          ),
          bio: bio,
        );

        await scrollToAndTap(tester, find.text('Strict biometrics only'));

        expect(bio.calls.length, 1);
        expect(bio.calls.single.biometricOnly, isTrue);
        // ignore: invalid_use_of_protected_member
        expect(notifier.state.biometricStrictOnly, isTrue);
      },
    );
  });

  group('Home Widget & WorkManager Lifecycle Hygiene', () {
    test(
      'Deleting portfolio, creating blank/demo portfolio, and failing password unlock clear/refresh widget and WorkManager prefs',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_widget_hygiene_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final widgetUpdates = <String>[];
        var widgetClearCount = 0;
        final bgSchedules = <({String alertsJson, String dcaJson})>[];

        NativeBridge.debugOnUpdateHomeWidget = ({
          required name,
          required wealth,
          required perf,
          required daily,
          required discreet,
        }) {
          widgetUpdates.add(name);
        };
        NativeBridge.debugOnClearHomeWidget = () {
          widgetClearCount++;
        };
        NativeBridge.debugOnScheduleBackgroundAlerts = ({
          required alertsJson,
          required dcaJson,
          required lang,
        }) {
          bgSchedules.add((alertsJson: alertsJson, dcaJson: dcaJson));
        };

        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final vault = _InMemoryVault();

        // Import an encrypted portfolio with a DCA plan.
        final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
        final encBytes = PortfolioXmlCodec.encodeBytes(
          demo,
          format: PortfolioFileFormat.encryptedXml,
          password: 'secret-password',
        );
        final (encEntry, _) = await repo.importBytes(
          displayName: 'Private Vault',
          bytes: encBytes,
          password: 'secret-password',
        );

        final ctrl = PortfolioController(
          storage: repo,
          vault: vault,
          autoInit: false,
        );
        final files = PortfolioFilesService(ctrl);

        Future<void> waitUntil(bool Function() predicate) async {
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (!predicate() && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        }

        // 1. Failing to unlock password-protected portfolio on initialize() MUST clear widget & WorkManager.
        await ctrl.initialize();
        await waitUntil(() => widgetClearCount >= 1 && bgSchedules.isNotEmpty);
        expect(widgetClearCount, greaterThanOrEqualTo(1));
        expect(bgSchedules.last.alertsJson, '[]');
        expect(bgSchedules.last.dcaJson, '[]');

        // 2. Creating a blank portfolio MUST update widget and clear old WorkManager alerts/DCA.
        widgetUpdates.clear();
        bgSchedules.clear();
        await files.createBlankPortfolio('Empty Portfolio', 'EUR');
        await waitUntil(() => widgetUpdates.contains('Empty Portfolio') && bgSchedules.isNotEmpty);
        expect(widgetUpdates, contains('Empty Portfolio'));
        expect(bgSchedules.last.alertsJson, '[]');
        expect(bgSchedules.last.dcaJson, '[]');

        // 3. Loading a new demo portfolio MUST update widget and sync WorkManager.
        widgetUpdates.clear();
        bgSchedules.clear();
        await files.loadNewDemoPortfolio();
        await waitUntil(() => widgetUpdates.isNotEmpty && bgSchedules.isNotEmpty);
        expect(widgetUpdates, isNotEmpty);
        expect(bgSchedules, isNotEmpty);

        // 4. Switching to locked encrypted portfolio (without password) MUST clear widget & WorkManager.
        widgetClearCount = 0;
        bgSchedules.clear();
        await ctrl.switchPortfolio(encEntry);
        await waitUntil(() => widgetClearCount >= 1 && bgSchedules.isNotEmpty);
        expect(widgetClearCount, greaterThanOrEqualTo(1));
        expect(bgSchedules.last.alertsJson, '[]');
        expect(bgSchedules.last.dcaJson, '[]');

        // 5. Deleting the active portfolio MUST clear widget & WorkManager before switching/fallback.
        widgetClearCount = 0;
        await files.deletePortfolioFile(encEntry);
        await waitUntil(() => widgetClearCount >= 1);
        expect(widgetClearCount, greaterThanOrEqualTo(1));
      },
    );

    test(
      'PriceAlertsNotifier and BackgroundAlertsScheduler migrate plaintext SharedPreferences alerts to SecureVaultService and scrub legacy key',
      () async {
        final rule = PriceAlertRule(
          id: 'alert-1',
          securityUuid: 'sec-uuid-1',
          targetPrice: 420.5,
          triggerAbove: true,
        );
        SharedPreferences.setMockInitialValues({
          'pp_price_alerts_v1': jsonEncode([rule.toJson()]),
        });
        final vault = _InMemoryVault();

        final notifier = PriceAlertsNotifier(vault: vault);
        await notifier.addRule(
          PriceAlertRule(
            id: 'alert-2',
            securityUuid: 'sec-uuid-2',
            targetPrice: 120.0,
            triggerAbove: false,
          ),
        );

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('pp_price_alerts_v1'), isFalse);
        expect(vault.alertsJson, isNotNull);
        expect(vault.alertsJson, contains('alert-1'));
        expect(vault.alertsJson, contains('alert-2'));

        // BackgroundAlertsScheduler reads from vault and clears work when clearAll is invoked.
        final calls = <({String alertsJson, String dcaJson})>[];
        NativeBridge.debugOnScheduleBackgroundAlerts = ({
          required alertsJson,
          required dcaJson,
          required lang,
        }) {
          calls.add((alertsJson: alertsJson, dcaJson: dcaJson));
        };
        await BackgroundAlertsScheduler.clearAll();
        expect(calls.single.alertsJson, '[]');
        expect(calls.single.dcaJson, '[]');

        notifier.dispose();
      },
    );
  });

  group('SAF URI Scheme Validation', () {
    test('NativeBridge rejects file:// and non-content SAF URIs before invoking native channel', () async {
      const invalidUris = [
        'file:///data/data/com.portfoliopulse.portfolio_pulse/app_flutter/secret.portfolio',
        'file:///etc/passwd',
        'FILE:///data/local/tmp/test',
        'android.resource://com.portfoliopulse.portfolio_pulse/raw/data',
        'http://example.com/portfolio.portfolio',
        'https://example.com/portfolio.portfolio',
        'content:///missing-authority/file',
        'content://com.portfoliopulse.portfolio_pulse.fileprovider/apk_updates/app.apk',
        'content://com.portfoliopulse.portfolio_pulse/internal',
        ' content://org.syncthing/padded.portfolio ',
        'content://org.syncthing/bad\nline',
        '',
      ];

      for (final uri in invalidUris) {
        expect(NativeBridge.isValidSafUri(uri), isFalse, reason: 'Expected invalid: $uri');
        await expectLater(
          () => NativeBridge.readSafUri(uri),
          throwsA(isA<ArgumentError>()),
          reason: 'readSafUri must reject: $uri',
        );
        await expectLater(
          () => NativeBridge.writeSafUri(uri, Uint8List.fromList([1, 2, 3])),
          throwsA(isA<ArgumentError>()),
          reason: 'writeSafUri must reject: $uri',
        );
      }

      const validUris = [
        'content://com.android.externalstorage.documents/document/primary%3ADocuments%2Fmy.portfolio',
        'content://org.syncthing/portfolio.portfolio',
        'content://org.nextcloud.documents/document/42',
      ];
      for (final uri in validUris) {
        expect(NativeBridge.isValidSafUri(uri), isTrue, reason: 'Expected valid: $uri');
      }
    });
  });
}
