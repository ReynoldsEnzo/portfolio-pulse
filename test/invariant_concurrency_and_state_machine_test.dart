import 'dart:async';
import 'dart:io';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_gate.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/holdings/holdings_screen.dart';
import 'package:portfolio_pulse/features/risk/risk_and_fees_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryVault extends SecureVaultService {
  final Map<String, String> _passwords = {};
  (String, String, String)? webDavCreds;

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
  Future<(String, String, String)?> readWebDavCredentials() async => webDavCreds;
}

void main() {
  group('BiometricGateStateMachine Exhaustive Transition Table Laws', () {
    test('Invariant: can ONLY transition to unlocked while lifecycle == AppLifecycleState.resumed', () {
      for (final lifecycle in AppLifecycleState.values) {
        final state = BiometricGateMachineState(
          phase: BiometricGatePhase.authenticating,
          lifecycle: lifecycle,
        );
        final res = BiometricGateStateMachine.onAuthCompleted(state, succeeded: true);
        if (lifecycle == AppLifecycleState.resumed) {
          expect(res.state.phase, BiometricGatePhase.unlocked);
          expect(res.state.veilVisible, isFalse);
          expect(res.shouldResetInactivityTimer, isTrue);
        } else {
          expect(
            res.state.phase,
            BiometricGatePhase.locked,
            reason: 'Auth completing during $lifecycle MUST fail closed to locked!',
          );
          expect(res.state.veilVisible, isTrue);
          expect(res.state.autoUnlockOnResume, isTrue);
        }
      }
    });

    test('Every (phase, lifecycleEvent) pair produces a valid, deterministic transition', () {
      for (final phase in BiometricGatePhase.values) {
        for (final prevLifecycle in AppLifecycleState.values) {
          for (final nextLifecycle in AppLifecycleState.values) {
            final initial = BiometricGateMachineState(
              phase: phase,
              lifecycle: prevLifecycle,
              autoUnlockOnResume: phase == BiometricGatePhase.locked,
            );
            final t = BiometricGateStateMachine.onLifecycle(
              initial,
              nextLifecycle,
              biometricLockEnabled: true,
              screenshotProtectionEnabled: true,
            );
            expect(t.state.lifecycle, nextLifecycle);
            // Leaving foreground while unlocked to paused/detached MUST lock immediately
            if (phase == BiometricGatePhase.unlocked &&
                (nextLifecycle == AppLifecycleState.paused ||
                    nextLifecycle == AppLifecycleState.detached)) {
              expect(t.state.phase, BiometricGatePhase.locked);
              expect(t.state.veilVisible, isTrue);
              expect(t.state.autoUnlockOnResume, isTrue);
            }
            // Entering resumed clears privacy veil
            if (nextLifecycle == AppLifecycleState.resumed) {
              expect(t.state.veilVisible, isFalse);
            }
          }
        }
      }
    });
  });

  group('Domain & Service Security Gate Laws', () {
    test('convertActivePortfolioFormat requires valid PortfolioReauthProof for BOTH decrypt and re-encrypt', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_reauth_gate_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _MemoryVault();
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
      );
      final encBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.encryptedXml,
        password: 'current-secret',
      );
      final (entry, _) = await repo.importBytes(
        displayName: 'Encrypted',
        bytes: encBytes,
        password: 'current-secret',
      );
      await vault.savePortfolioPassword(entry.id, 'current-secret');

      final ctrl = PortfolioController(storage: repo, vault: vault, autoInit: false);
      addTearDown(ctrl.dispose);
      final files = PortfolioFilesService(ctrl);
      await ctrl.initialize();

      // 1. Decrypting without reauthProof MUST throw ReauthenticationRequiredException
      await expectLater(
        files.convertActivePortfolioFormat(targetFormat: PortfolioFileFormat.zip),
        throwsA(isA<ReauthenticationRequiredException>()),
      );

      // 2. Re-encrypting with a new password without reauthProof MUST ALSO throw!
      await expectLater(
        files.convertActivePortfolioFormat(
          targetFormat: PortfolioFileFormat.encryptedXml,
          password: 'attacker-password',
        ),
        throwsA(isA<ReauthenticationRequiredException>()),
      );

      // 3. Wrong current password cannot mint a proof
      await expectLater(
        files.verifyCurrentPasswordForReauth('wrong-password'),
        throwsA(anything),
      );

      // 4. Valid current password mints a proof -> re-encrypt succeeds and atomically updates activePassword!
      final proof = await files.verifyCurrentPasswordForReauth('current-secret');
      await files.convertActivePortfolioFormat(
        targetFormat: PortfolioFileFormat.encryptedXml,
        password: 'rotated-password',
        reauthProof: proof,
      );
      expect(ctrl.activePassword, 'rotated-password');
      expect(await vault.readPortfolioPassword(entry.id), 'rotated-password');

      // 5. Proof bound to an older epoch is rejected after reload/switch
      ctrl.beginEpoch();
      await expectLater(
        files.convertActivePortfolioFormat(
          targetFormat: PortfolioFileFormat.zip,
          reauthProof: proof,
        ),
        throwsA(isA<ReauthenticationRequiredException>()),
      );
    });

    test('Entity & transaction preconditions reject invalid inputs upfront with ZERO partial state mutation', () async {
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Depot', referenceAccountUuid: acc.uuid);
      final sec = Security(uuid: 'sec-1', name: 'ETF', currencyCode: 'EUR');
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [sec],
      );
      final crud = PortfolioCrudService.inMemory(client);

      // Security currency change is ALLOWED when 0 transactions exist
      await crud.updateSecurity(uuid: sec.uuid, name: 'ETF', currencyCode: 'USD');
      expect(client.findSecurityByUuid(sec.uuid)!.currencyCode, 'USD');

      // Revert to EUR and add a valid buy
      await crud.updateSecurity(uuid: sec.uuid, name: 'ETF', currencyCode: 'EUR');
      await crud.createBuyOrSell(
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        securityUuid: sec.uuid,
        date: DateTime(2026, 1, 10),
        type: PortfolioTransactionType.buy,
        shares: 10,
        totalAmount: 1000,
        currencyCode: 'EUR',
        fees: 5,
      );
      expect(port.transactions, hasLength(1));
      expect(acc.transactions, hasLength(1));

      // Security currency change MUST now be BLOCKED at service boundary!
      await expectLater(
        crud.updateSecurity(uuid: sec.uuid, name: 'ETF', currencyCode: 'USD'),
        throwsStateError,
      );
      expect(client.findSecurityByUuid(sec.uuid)!.currencyCode, 'EUR');

      // Invalid buy/sell inputs MUST fail upfront without leaving half-mutated lists or adding pendingNewSecurity
      const pendingDraft = SecurityDraft(uuid: 'sec-pending', name: 'Pending');
      for (final badCase in [
        () => crud.createBuyOrSell(
              portfolioUuid: port.uuid,
              accountUuid: acc.uuid,
              securityUuid: pendingDraft.uuid,
              pendingNewSecurity: pendingDraft,
              date: DateTime(2026, 2, 1),
              type: PortfolioTransactionType.buy,
              shares: 0,
              totalAmount: 100,
              currencyCode: 'EUR',
            ),
        () => crud.createBuyOrSell(
              portfolioUuid: port.uuid,
              accountUuid: acc.uuid,
              securityUuid: pendingDraft.uuid,
              pendingNewSecurity: pendingDraft,
              date: DateTime(2026, 2, 1),
              type: PortfolioTransactionType.buy,
              shares: double.nan,
              totalAmount: 100,
              currencyCode: 'EUR',
            ),
        () => crud.createBuyOrSell(
              portfolioUuid: port.uuid,
              accountUuid: acc.uuid,
              securityUuid: pendingDraft.uuid,
              pendingNewSecurity: pendingDraft,
              date: DateTime(2026, 2, 1),
              type: PortfolioTransactionType.buy,
              shares: 5,
              totalAmount: 100,
              fees: 60,
              taxes: 40, // fees + taxes == totalAmount -> rejected!
              currencyCode: 'EUR',
            ),
        () => crud.createAccountTransaction(
              accountUuid: acc.uuid,
              date: DateTime(2026, 2, 1),
              type: AccountTransactionType.deposit,
              amount: 0,
            ),
        () => crud.createAccountTransaction(
              accountUuid: acc.uuid,
              date: DateTime(2026, 2, 1),
              type: AccountTransactionType.deposit,
              amount: double.infinity,
            ),
        () => crud.createAccountTransaction(
              accountUuid: acc.uuid,
              date: DateTime(2026, 2, 1),
              type: AccountTransactionType.transferOut,
              amount: 100,
              transferTargetAccountUuid: acc.uuid, // self-transfer rejected!
            ),
      ]) {
        await expectLater(badCase(), throwsArgumentError);
      }

      // Zero partial mutation occurred across all invalid attempts
      expect(client.securities.any((s) => s.uuid == 'sec-pending'), isFalse);
      expect(port.transactions, hasLength(1));
      expect(acc.transactions, hasLength(1));
    });
  });

  group('Single-Writer Command Queue (Actor) Concurrency Laws', () {
    test('syncWithWebDav download atomically bumps epoch and rejects queued edits from the old epoch', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_actor_epoch_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final localClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-local', name: 'Local', currencyCode: 'EUR')],
      );
      final remoteClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-remote', name: 'Remote PC', currencyCode: 'EUR')],
      );
      final remoteBytes = PortfolioXmlCodec.encodeBytes(remoteClient, format: PortfolioFileFormat.zip);

      await repo.importBytes(
        displayName: 'Synced',
        bytes: PortfolioXmlCodec.encodeBytes(localClient, format: PortfolioFileFormat.zip),
        webdavHref: '/dav/Synced.portfolio',
        webdavEtag: '"v1"',
      );
      // Mark entry as clean against v1 so WebDAV downloads v2 cleanly
      final entries = await repo.listEntries();
      await repo.updateEntryMetadata(
        entries.single.id,
        (e) => e.copyWith(webdavLastSyncedMd5: e.localMd5),
      );

      final vault = _MemoryVault()
        ..webDavCreds = ('https://cloud.example.com/dav/', 'user', 'pass');
      final mockHttp = MockClient.streaming((req, _) async {
        if (req.method == 'HEAD') {
          return http.StreamedResponse(const Stream.empty(), 200, headers: {'etag': '"v2"'});
        }
        if (req.method == 'GET') {
          return http.StreamedResponse(
            Stream.value(remoteBytes),
            200,
            headers: {'etag': '"v2"'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });
      final webDav = WebDavSyncService(httpClient: mockHttp);
      addTearDown(webDav.close);

      final ctrl = PortfolioController(storage: repo, vault: vault, autoInit: false);
      addTearDown(ctrl.dispose);
      final sync = SyncCoordinator(controller: ctrl, webDav: webDav);
      await ctrl.initialize();

      final epochBefore = ctrl.portfolioEpoch;
      final res = await sync.syncWithWebDav();
      expect(res.status, SyncStatus.downloaded);
      expect(ctrl.portfolioEpoch, greaterThan(epochBefore),
          reason: 'syncWithWebDav download MUST atomically bump epoch');
      expect(ctrl.currentState.client!.findAccountByUuid('acc-remote'), isNotNull);

      // Any queued job tagged with epochBefore is rejected immediately
      await expectLater(
        ctrl.runActorCommand(
          (_) async => fail('Stale epoch job must never execute'),
          expectedEpoch: epochBefore,
        ),
        throwsA(isA<StalePortfolioEpochException>()),
      );
    });
  });

  group('Shared PortfolioScreenGuard & RiskAndFeesScreen UI Laws', () {
    testWidgets('RiskAndFeesScreen and HoldingsScreen render an AppBar and never deadlock when locked/unloaded', (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      late Directory tempDir;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('pp_screen_guard_');
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });
      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);

      for (final screen in const <Widget>[RiskAndFeesScreen(), HoldingsScreen()]) {
        final ctrl = PortfolioController(storage: repo, autoInit: false);
        ctrl.setStateForTest(
          const PortfolioState(
            isLoading: false,
            errorMessage: 'Portfolio is locked',
            requiresPassword: true,
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(screen.runtimeType),
            overrides: [
              portfolioProvider.overrideWith((_) => ctrl),
              useIsolateAnalyticsProvider.overrideWithValue(false),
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
              home: screen,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppBar), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Portfolio is locked'), findsOneWidget);
      }
    });
  });
}
