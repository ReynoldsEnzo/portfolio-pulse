import 'dart:async';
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
import 'package:portfolio_pulse/core/security/biometric_lock_gate.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryVaultService extends SecureVaultService {
  final Map<String, String> _passwords = {};

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    _passwords[portfolioId] = password;
  }

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async {
    return _passwords[portfolioId];
  }

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {
    _passwords.remove(portfolioId);
  }
}

class _FakeBiometricService extends BiometricLockService {
  Future<bool> Function() onAuth;
  int authCalls = 0;
  bool _fakeAuthenticating = false;

  _FakeBiometricService({required this.onAuth});

  @override
  bool get isPlatformSupported => true;

  @override
  bool get isAuthenticating => _fakeAuthenticating;

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<bool> authenticate({
    String reason = '',
    bool biometricOnly = false,
  }) async {
    authCalls++;
    _fakeAuthenticating = true;
    try {
      return await onAuth();
    } finally {
      _fakeAuthenticating = false;
    }
  }
}

/// Pumps real-world async time inside [testWidgets] until [predicate] holds,
/// allowing background `Isolate.run` + disk I/O operations to finish cleanly.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxSteps = 80,
}) async {
  for (int i = 0; i < maxSteps; i++) {
    if (predicate()) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
  }
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('de_DE');
  });

  group('Startup Deadlock & Recovery UI', () {
    Widget buildDashboardTestApp({
      required PortfolioStorageRepository repo,
      required SecureVaultService vault,
      required PortfolioController controller,
    }) {
      AppFormatters.defaultLocale = 'en_US';
      return ProviderScope(
        overrides: [
          useIsolateAnalyticsProvider.overrideWithValue(false),
          storageRepositoryProvider.overrideWithValue(repo),
          secureVaultProvider.overrideWithValue(vault),
          portfolioProvider.overrideWith((_) => controller),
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
          home: const DashboardScreen(),
        ),
      );
    }

    testWidgets(
      'Encrypted portfolio with missing/changed password shows recovery UI instead of infinite spinner and unlocks on valid password',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late _InMemoryVaultService vault;
        late PortfolioFileEntry entry;
        late PortfolioController ctrl;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_recovery_pwd_');
          repo = PortfolioStorageRepository(baseDirOverride: tempDir);
          vault = _InMemoryVaultService();

          final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
          final encBytes = PortfolioXmlCodec.encodeBytes(
            demo,
            format: PortfolioFileFormat.encryptedXml,
            password: 'desktop-new-password',
          );
          final imported = await repo.importBytes(
            displayName: 'Encrypted Vault',
            bytes: encBytes,
            password: 'desktop-new-password',
          );
          entry = imported.$1;

          // Vault has NO password (simulates invalidated Keystore or changed Desktop password).
          expect(await vault.readPortfolioPassword(entry.id), isNull);

          ctrl = PortfolioController(
            storage: repo,
            vault: vault,
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        await tester.pumpWidget(buildDashboardTestApp(
          repo: repo,
          vault: vault,
          controller: ctrl,
        ));
        await tester.pump();
        await _pumpUntil(tester, () => find.text('Password Required').evaluate().isNotEmpty);

        // Must NOT be stuck on a bare CircularProgressIndicator!
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Password Required'), findsOneWidget);
        expect(find.text('Encrypted Vault'), findsOneWidget);
        expect(find.text('Decrypt'), findsOneWidget);

        // Wrong password keeps recovery screen up (never bricks).
        await tester.enterText(find.byType(TextField), 'wrong-password');
        await tester.tap(find.text('Decrypt'));
        await tester.pump();
        await _pumpUntil(
          tester,
          () => !ctrl.currentTestState.isLoading && ctrl.currentTestState.errorMessage != null,
        );
        expect(find.text('Password Required'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        // Correct password unlocks, saves to vault, and renders the full Dashboard!
        await tester.enterText(find.byType(TextField), 'desktop-new-password');
        await tester.tap(find.text('Decrypt'));
        await tester.pump();
        await _pumpUntil(tester, () => find.text('Total Wealth').evaluate().isNotEmpty);

        expect(find.text('Total Wealth'), findsOneWidget);
        final savedPwd = await tester.runAsync(() => vault.readPortfolioPassword(entry.id));
        expect(savedPwd, 'desktop-new-password');
      },
    );

    testWidgets(
      'Corrupted XML portfolio shows recovery UI with .bak snapshot restore that recovers the app',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late _InMemoryVaultService vault;
        late PortfolioController ctrl;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_recovery_bak_');
          repo = PortfolioStorageRepository(baseDirOverride: tempDir);
          vault = _InMemoryVaultService();

          final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
          final validBytes = PortfolioXmlCodec.encodeBytes(demo, format: PortfolioFileFormat.zip);
          final (entry, _) = await repo.importBytes(
            displayName: 'Main Portfolio',
            bytes: validBytes,
          );

          // Create a valid .bak snapshot, then corrupt the active file on disk.
          final snap = await repo.createManualBackup(entry);
          expect(snap, isNotNull);
          await File(entry.localPath).writeAsBytes(
            Uint8List.fromList(utf8.encode('<client><corrupted-xml')),
            flush: true,
          );

          ctrl = PortfolioController(
            storage: repo,
            vault: vault,
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        await tester.pumpWidget(buildDashboardTestApp(
          repo: repo,
          vault: vault,
          controller: ctrl,
        ));
        await tester.pump();
        await _pumpUntil(tester, () => find.text('Restore').evaluate().isNotEmpty);

        // Recovery screen renders error details and the .bak snapshot.
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Unable to Open Portfolio'), findsOneWidget);
        expect(find.text('Local backups (.bak) (1)'), findsOneWidget);
        expect(find.text('Restore'), findsOneWidget);

        // Scroll to and tap Restore, then confirm dialog.
        await tester.ensureVisible(find.text('Restore'));
        await tester.tap(find.text('Restore'));
        await tester.pumpAndSettle();

        expect(find.text('Restore this snapshot?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
        await tester.pump();
        await _pumpUntil(tester, () => find.text('Total Wealth').evaluate().isNotEmpty);

        // Dashboard recovers cleanly without wiping app data!
        expect(find.text('Total Wealth'), findsOneWidget);
      },
    );

    testWidgets(
      'Corrupted active portfolio allows switching to another healthy portfolio from recovery screen',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late _InMemoryVaultService vault;
        late PortfolioController ctrl;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_recovery_switch_');
          repo = PortfolioStorageRepository(baseDirOverride: tempDir);
          vault = _InMemoryVaultService();

          final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
          final validBytes = PortfolioXmlCodec.encodeBytes(demo, format: PortfolioFileFormat.zip);
          await repo.importBytes(displayName: 'Healthy Portfolio', bytes: validBytes);
          final (brokenEntry, _) = await repo.importBytes(
            displayName: 'Broken Portfolio',
            bytes: validBytes,
          );

          // Corrupt the active portfolio (Broken Portfolio).
          await File(brokenEntry.localPath).writeAsBytes(
            Uint8List.fromList(utf8.encode('NOT_A_PORTFOLIO')),
            flush: true,
          );

          ctrl = PortfolioController(
            storage: repo,
            vault: vault,
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        await tester.pumpWidget(buildDashboardTestApp(
          repo: repo,
          vault: vault,
          controller: ctrl,
        ));
        await tester.pump();
        await _pumpUntil(
          tester,
          () =>
              find.text('Switch Portfolio').evaluate().isNotEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );

        expect(find.text('Unable to Open Portfolio'), findsOneWidget);
        expect(find.text('Switch Portfolio'), findsOneWidget);

        await tester.tap(find.text('Switch Portfolio'));
        await tester.pumpAndSettle();

        expect(find.text('Healthy Portfolio'), findsOneWidget);
        await tester.tap(find.text('Healthy Portfolio'));
        await tester.pump();
        await _pumpUntil(tester, () => find.text('Total Wealth').evaluate().isNotEmpty);

        expect(find.text('Total Wealth'), findsOneWidget);
      },
    );
  });

  group('BiometricLockGate Tree Preservation & Lifecycle', () {
    testWidgets(
      'Keeps Navigator route stack and unsaved TextField input mounted across app-switch lock/unlock cycle',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        bool authResult = true;
        final fakeBio = _FakeBiometricService(onAuth: () async => authResult);
        int formMountCount = 0;
        int formDisposeCount = 0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: _TestHomeWithPushRoute(
                onFormInit: () => formMountCount++,
                onFormDispose: () => formDisposeCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initial unlock succeeded on launch.
        expect(fakeBio.authCalls, 1);
        expect(find.text('Open Editor'), findsOneWidget);

        // Push a form route and type unsaved input (like a TransactionEditorScreen).
        await tester.tap(find.text('Open Editor'));
        await tester.pumpAndSettle();
        expect(find.text('Unsaved Order Form'), findsOneWidget);
        expect(formMountCount, 1);
        expect(formDisposeCount, 0);

        await tester.enterText(find.byType(TextField), '123.45');
        await tester.pump();

        // Simulate switching to a broker app or opening Android SAF/PDF picker using
        // Flutter's standard lifecycle sequence: inactive -> hidden -> paused.
        authResult = false;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        // Child is hidden behind privacy veil (offstage), NOT disposed!
        expect(find.text('Unsaved Order Form'), findsNothing);
        expect(formDisposeCount, 0);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(formDisposeCount, 0);

        // Return to app: hidden -> inactive -> resumed (auth fails first).
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        // Lock overlay renders immediately on resume transition; child still offstage & mounted!
        expect(find.text('Unlock'), findsOneWidget);
        expect(find.text('Unsaved Order Form'), findsNothing);
        expect(formDisposeCount, 0);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(fakeBio.authCalls, 2);
        expect(find.text('Unlock'), findsOneWidget);
        expect(find.text('Unsaved Order Form'), findsNothing);
        expect(formDisposeCount, 0);

        // Retry unlock and succeed -> pushed route AND unsaved text are 100% preserved!
        authResult = true;
        await tester.tap(find.text('Unlock'));
        await tester.pumpAndSettle();

        expect(fakeBio.authCalls, 3);
        expect(find.text('Unsaved Order Form'), findsOneWidget);
        expect(find.text('123.45'), findsOneWidget);
        expect(formMountCount, 1);
        expect(formDisposeCount, 0);
      },
    );

    testWidgets(
      'Enabling biometric lock at runtime from Settings does not unmount routes or trigger an immediate second prompt',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final fakeBio = _FakeBiometricService(onAuth: () async => true);
        int settingsMountCount = 0;
        int settingsDisposeCount = 0;
        late AppSettingsNotifier settingsNotifier;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                settingsNotifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                settingsNotifier.state = const AppSettingsState(
                  biometricLockEnabled: false,
                  isLoaded: true,
                );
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: _TestHomeWithPushRoute(
                onFormInit: () => settingsMountCount++,
                onFormDispose: () => settingsDisposeCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Push a nested route (simulating Settings screen).
        await tester.tap(find.text('Open Editor'));
        await tester.pumpAndSettle();
        expect(find.text('Unsaved Order Form'), findsOneWidget);
        expect(settingsMountCount, 1);
        expect(settingsDisposeCount, 0);

        // Enable biometric lock at runtime (as Settings does right after user authenticates).
        await settingsNotifier.setBiometricLockEnabled(true);
        await tester.pumpAndSettle();

        // Must NOT trigger an immediate second biometric prompt or destroy the pushed route!
        expect(fakeBio.authCalls, 0);
        expect(find.text('Unlock'), findsNothing);
        expect(find.text('Unsaved Order Form'), findsOneWidget);
        expect(settingsMountCount, 1);
        expect(settingsDisposeCount, 0);

        // Subsequent background -> foreground DOES lock and prompt once, still preserving the route.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(settingsDisposeCount, 0);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        expect(find.text('Unlock'), findsOneWidget);
        expect(settingsDisposeCount, 0);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(fakeBio.authCalls, 1);
        expect(find.text('Unsaved Order Form'), findsOneWidget);
        expect(settingsMountCount, 1);
        expect(settingsDisposeCount, 0);
      },
    );

    testWidgets(
      'In-app auth while unlocked raises privacy veil on inactive and re-locks if backgrounded (blocks Home-button bypass)',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        final pendingInAppAuth = Completer<bool>();
        int callIdx = 0;
        final fakeBio = _FakeBiometricService(
          onAuth: () async {
            callIdx++;
            if (callIdx == 1) return true; // initial app unlock
            if (callIdx == 2) return pendingInAppAuth.future; // in-app Settings toggle prompt
            return false; // subsequent gate challenge fails until user authenticates
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('SETTINGS_CONTENT'))),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('SETTINGS_CONTENT'), findsOneWidget);
        expect(fakeBio.authCalls, 1);

        // Start an in-app biometric confirmation while unlocked (e.g. toggling biometric lock).
        final inAppAuthFuture = fakeBio.authenticate(reason: 'Confirm action');
        expect(fakeBio.isAuthenticating, isTrue);

        // Exploit step 1: user taps Home -> inactive MUST raise the privacy veil immediately.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        expect(find.text('SETTINGS_CONTENT'), findsNothing);

        // Exploit step 2: hidden -> paused MUST re-lock the session even though in-app auth is active.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();

        // Exploit step 3: in-app prompt cancels in the background.
        pendingInAppAuth.complete(false);
        expect(await inAppAuthFuture, isFalse);
        expect(fakeBio.isAuthenticating, isFalse);

        // Exploit step 4: returning later MUST stay locked and challenge via BiometricLockGate.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(fakeBio.authCalls, 3); // 1 initial + 1 in-app + 1 mandatory re-unlock challenge
        expect(find.text('SETTINGS_CONTENT'), findsNothing);
        expect(find.text('Unlock'), findsOneWidget);
      },
    );

    testWidgets(
      'In-app fingerprint overlay (inactive -> resumed without paused) veils briefly and returns unlocked without duplicate prompt',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        final pendingInAppAuth = Completer<bool>();
        bool initialAuthDone = false;
        final fakeBio = _FakeBiometricService(
          onAuth: () async {
            if (!initialAuthDone) {
              initialAuthDone = true;
              return true;
            }
            return pendingInAppAuth.future;
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('SETTINGS_CONTENT'))),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('SETTINGS_CONTENT'), findsOneWidget);
        expect(fakeBio.authCalls, 1);

        final inAppAuthFuture = fakeBio.authenticate(reason: 'Confirm action');
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        expect(find.text('SETTINGS_CONTENT'), findsNothing);

        pendingInAppAuth.complete(true);
        await inAppAuthFuture;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(fakeBio.authCalls, 2); // 1 initial + 1 in-app only
        expect(find.text('SETTINGS_CONTENT'), findsOneWidget);
      },
    );

    testWidgets(
      'Real-device Android/iOS BiometricPrompt inactive timing race unlocks cleanly in exactly 1 call without looping',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        var authCompleter = Completer<bool>();
        final fakeBio = _FakeBiometricService(onAuth: () => authCompleter.future);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('PORTFOLIO_DASHBOARD'))),
            ),
          ),
        );
        // Post-frame callback starts initial biometric auth.
        await tester.pump();
        expect(fakeBio.authCalls, 1);
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);

        // 1. OS BiometricPrompt / Face ID opens -> Flutter enters inactive.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);

        // 2. Fingerprint recognized -> authenticate() resolves true BEFORE OS sheet dismisses.
        authCompleter.complete(true);
        await tester.pump();
        // Security invariant: child MUST remain hidden until AppLifecycleState.resumed arrives!
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);
        expect(fakeBio.authCalls, 1);

        // 3. Milliseconds later, OS sheet dismisses -> Flutter emits resumed.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        // MUST be unlocked with exactly 1 authenticate() call (NO infinite loop!).
        expect(fakeBio.authCalls, 1);
        expect(find.text('PORTFOLIO_DASHBOARD'), findsOneWidget);

        // Verify a full background -> return cycle also unlocks in exactly 1 additional call.
        authCompleter = Completer<bool>();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(fakeBio.authCalls, 2);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        authCompleter.complete(true);
        await tester.pump();
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(fakeBio.authCalls, 2);
        expect(find.text('PORTFOLIO_DASHBOARD'), findsOneWidget);
      },
    );

    testWidgets(
      'Attack 1: backgrounding after auth succeeds in inactive revokes pendingResumeUnlock and never reveals child',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        var authCompleter = Completer<bool>();
        final fakeBio = _FakeBiometricService(onAuth: () => authCompleter.future);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('SECRET_HOLDINGS'))),
            ),
          ),
        );
        await tester.pump();
        expect(fakeBio.authCalls, 1);

        // Prompt opens -> inactive -> auth resolves true -> pendingResumeUnlock
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        authCompleter.complete(true);
        await tester.pump();
        expect(find.text('SECRET_HOLDINGS'), findsNothing);

        // User backgrounds app before resumed arrives -> MUST revoke pending unlock!
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(find.text('SECRET_HOLDINGS'), findsNothing);

        // Returning later MUST challenge again (not reuse revoked pending unlock)
        authCompleter = Completer<bool>();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(fakeBio.authCalls, 2);
        expect(find.text('SECRET_HOLDINGS'), findsNothing);

        authCompleter.complete(false);
        await tester.pumpAndSettle();
        expect(find.text('SECRET_HOLDINGS'), findsNothing);
        expect(find.text('Unlock'), findsOneWidget);
      },
    );

    testWidgets(
      'Attack 2: backgrounding mid-auth then resuming before stale auth callback returns MUST fail closed',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        final staleAuthCompleter = Completer<bool>();
        final fakeBio = _FakeBiometricService(onAuth: () => staleAuthCompleter.future);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('SECRET_HOLDINGS'))),
            ),
          ),
        );
        await tester.pump();
        expect(fakeBio.authCalls, 1);

        // Prompt opens -> inactive -> user backgrounds app -> user returns to resumed
        // BEFORE the stale authenticate() future resolves!
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(find.text('SECRET_HOLDINGS'), findsNothing);

        // Stale auth resolves true -> MUST fail closed because backgroundedDuringAuth == true!
        staleAuthCompleter.complete(true);
        await tester.pumpAndSettle();
        expect(find.text('SECRET_HOLDINGS'), findsNothing);
        expect(find.text('Unlock'), findsOneWidget);
        expect(fakeBio.authCalls, 1);
      },
    );

    testWidgets(
      'Enabling biometric lock at runtime while lifecycle is inactive unlocks cleanly on resumed without prompting again',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final fakeBio = _FakeBiometricService(onAuth: () async => true);
        int settingsMountCount = 0;
        int settingsDisposeCount = 0;
        late AppSettingsNotifier settingsNotifier;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                settingsNotifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                settingsNotifier.state = const AppSettingsState(
                  biometricLockEnabled: false,
                  isLoaded: true,
                );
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: _TestHomeWithPushRoute(
                onFormInit: () => settingsMountCount++,
                onFormDispose: () => settingsDisposeCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Editor'));
        await tester.pumpAndSettle();
        expect(find.text('Unsaved Order Form'), findsOneWidget);

        // Simulate Settings calling bio.authenticate() -> OS sheet puts app into inactive,
        // then authenticate() resolves true and Settings enables biometricLockEnabled BEFORE resumed!
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        await settingsNotifier.setBiometricLockEnabled(true);
        await tester.pump();

        // While still inactive, child MUST stay hidden (pendingResumeUnlock).
        expect(find.text('Unsaved Order Form'), findsNothing);
        expect(fakeBio.authCalls, 0);

        // OS sheet dismisses -> resumed unlocks cleanly without locking out or re-prompting!
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(fakeBio.authCalls, 0);
        expect(find.text('Unsaved Order Form'), findsOneWidget);
        expect(settingsMountCount, 1);
        expect(settingsDisposeCount, 0);
      },
    );

    testWidgets(
      'Bounded pendingResumeUnlock fallback fails closed if resumed never arrives',
      (WidgetTester tester) async {
        addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        final authCompleter = Completer<bool>();
        final fakeBio = _FakeBiometricService(onAuth: () => authCompleter.future);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('PORTFOLIO_DASHBOARD'))),
            ),
          ),
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        authCompleter.complete(true);
        await tester.pump();
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);
        expect(find.text('Verifying...'), findsOneWidget);

        // Duplicate inactive event mid-window must NOT extend/reset the bounded timeout.
        await tester.pump(const Duration(milliseconds: 1000));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump(const Duration(milliseconds: 1050));

        // If OEM/window never returns resumed within timeout, fail closed to locked with enabled Unlock button.
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);
        expect(find.text('Unlock'), findsOneWidget);
        expect(fakeBio.authCalls, 1);

        // A late resumed after timeout must NOT trigger an infinite re-prompt loop.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);
        expect(find.text('Unlock'), findsOneWidget);
        expect(fakeBio.authCalls, 1);
      },
    );

    testWidgets(
      'Cancelling biometric prompt during inactive -> resumed stays cleanly locked with zero re-prompt loop',
      (WidgetTester tester) async {
        addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        final authCompleter = Completer<bool>();
        final fakeBio = _FakeBiometricService(onAuth: () => authCompleter.future);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('PORTFOLIO_DASHBOARD'))),
            ),
          ),
        );
        await tester.pump();
        expect(fakeBio.authCalls, 1);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();

        // User cancels prompt before OS sheet finishes dismissing
        authCompleter.complete(false);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(fakeBio.authCalls, 1);
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);
        expect(find.text('Unlock'), findsOneWidget);
      },
    );

    testWidgets(
      'OEM resumed arriving before authenticate() resolves unlocks cleanly in 1 call',
      (WidgetTester tester) async {
        addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
        SharedPreferences.setMockInitialValues({'app_biometric_lock': true});
        final authCompleter = Completer<bool>();
        final fakeBio = _FakeBiometricService(onAuth: () => authCompleter.future);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                final notifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                notifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  isLoaded: true,
                );
                return notifier;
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
              builder: (context, child) => BiometricLockGate(
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('PORTFOLIO_DASHBOARD'))),
            ),
          ),
        );
        await tester.pump();
        expect(fakeBio.authCalls, 1);

        // Prompt opens -> inactive, then OS resumes BEFORE Future<bool> completes.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(find.text('PORTFOLIO_DASHBOARD'), findsNothing);

        authCompleter.complete(true);
        await tester.pumpAndSettle();
        expect(fakeBio.authCalls, 1);
        expect(find.text('PORTFOLIO_DASHBOARD'), findsOneWidget);
      },
    );
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get currentTestState => state;
}

class _TestHomeWithPushRoute extends StatelessWidget {
  final VoidCallback onFormInit;
  final VoidCallback onFormDispose;

  const _TestHomeWithPushRoute({
    required this.onFormInit,
    required this.onFormDispose,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: FilledButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => _TestEditorFormScreen(
                onInit: onFormInit,
                onDispose: onFormDispose,
              ),
            ),
          ),
          child: const Text('Open Editor'),
        ),
      ),
    );
  }
}

class _TestEditorFormScreen extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _TestEditorFormScreen({
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_TestEditorFormScreen> createState() => _TestEditorFormScreenState();
}

class _TestEditorFormScreenState extends State<_TestEditorFormScreen> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Unsaved Order Form')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: TextField(controller: _ctrl),
      ),
    );
  }
}
