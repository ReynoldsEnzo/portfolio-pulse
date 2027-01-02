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
          expect(res.state.autoUnlockOnResume, isFalse);
          expect(res.state.backgroundedDuringAuth, isFalse);
          expect(res.shouldResetInactivityTimer, isTrue);
        } else if (lifecycle == AppLifecycleState.inactive) {
          // OS biometric overlay dismissal race: defer unlock until resumed arrives
          // while keeping child hidden (phase != unlocked).
          expect(res.state.phase, BiometricGatePhase.pendingResumeUnlock);
          expect(res.state.phase, isNot(BiometricGatePhase.unlocked));
          expect(res.state.veilVisible, isFalse);
          expect(res.state.autoUnlockOnResume, isFalse);
          expect(res.shouldTriggerAuth, isFalse);
          expect(res.shouldResetInactivityTimer, isFalse);
        } else {
          expect(
            res.state.phase,
            BiometricGatePhase.locked,
            reason: 'Auth completing during $lifecycle MUST fail closed to locked!',
          );
          expect(res.state.veilVisible, isTrue);
          expect(res.state.autoUnlockOnResume, isTrue);
          expect(res.state.backgroundedDuringAuth, isFalse);
        }
      }
    });

    test('Real-device Android/iOS sequence: locked -> authStarted -> inactive -> authCompleted(true) -> resumed unlocks with zero loop', () {
      var s = const BiometricGateMachineState(
        phase: BiometricGatePhase.locked,
        lifecycle: AppLifecycleState.resumed,
      );

      var t = BiometricGateStateMachine.onAuthStarted(s);
      s = t.state;
      expect(s.phase, BiometricGatePhase.authenticating);
      expect(s.backgroundedDuringAuth, isFalse);
      expect(t.shouldTriggerAuth, isFalse);

      // OS BiometricPrompt / Face ID opens -> inactive (window focus loss, not backgrounded)
      t = BiometricGateStateMachine.onLifecycle(
        s,
        AppLifecycleState.inactive,
        biometricLockEnabled: true,
        screenshotProtectionEnabled: true,
      );
      s = t.state;
      expect(s.phase, BiometricGatePhase.authenticating);
      expect(s.lifecycle, AppLifecycleState.inactive);
      expect(s.backgroundedDuringAuth, isFalse);
      expect(t.shouldTriggerAuth, isFalse);

      // local_auth resolves true BEFORE OS overlay finishes dismissing
      t = BiometricGateStateMachine.onAuthCompleted(s, succeeded: true);
      s = t.state;
      expect(s.phase, BiometricGatePhase.pendingResumeUnlock);
      expect(s.autoUnlockOnResume, isFalse);
      expect(t.shouldTriggerAuth, isFalse);

      // Milliseconds later OS overlay dismisses -> resumed completes unlock without re-triggering auth
      t = BiometricGateStateMachine.onLifecycle(
        s,
        AppLifecycleState.resumed,
        biometricLockEnabled: true,
        screenshotProtectionEnabled: true,
      );
      s = t.state;
      expect(s.phase, BiometricGatePhase.unlocked);
      expect(s.lifecycle, AppLifecycleState.resumed);
      expect(s.veilVisible, isFalse);
      expect(s.autoUnlockOnResume, isFalse);
      expect(t.shouldTriggerAuth, isFalse);
      expect(t.shouldResetInactivityTimer, isTrue);
    });

    test('Attack sequence 1: pendingResumeUnlock revoked fail-closed on hidden/paused/detached', () {
      for (final bgState in const [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        var s = const BiometricGateMachineState(
          phase: BiometricGatePhase.locked,
          lifecycle: AppLifecycleState.resumed,
        );
        s = BiometricGateStateMachine.onAuthStarted(s).state;
        s = BiometricGateStateMachine.onLifecycle(
          s,
          AppLifecycleState.inactive,
          biometricLockEnabled: true,
          screenshotProtectionEnabled: true,
        ).state;
        s = BiometricGateStateMachine.onAuthCompleted(s, succeeded: true).state;
        expect(s.phase, BiometricGatePhase.pendingResumeUnlock);

        final revoked = BiometricGateStateMachine.onLifecycle(
          s,
          bgState,
          biometricLockEnabled: true,
          screenshotProtectionEnabled: true,
        );
        expect(
          revoked.state.phase,
          BiometricGatePhase.locked,
          reason: '$bgState MUST revoke pendingResumeUnlock fail-closed',
        );
        expect(revoked.state.veilVisible, isTrue);
        expect(revoked.state.autoUnlockOnResume, isTrue);
        expect(revoked.shouldCancelInactivityTimer, isTrue);
      }
    });

    test('Attack sequence 2: backgrounding mid-auth then resuming before callback returns MUST fail closed', () {
      for (final bgSequence in const [
        [AppLifecycleState.inactive, AppLifecycleState.paused, AppLifecycleState.resumed],
        [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed],
        [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.resumed],
        [AppLifecycleState.inactive, AppLifecycleState.detached, AppLifecycleState.resumed],
      ]) {
        var s = const BiometricGateMachineState(
          phase: BiometricGatePhase.locked,
          lifecycle: AppLifecycleState.resumed,
        );
        s = BiometricGateStateMachine.onAuthStarted(s).state;
        for (final ev in bgSequence) {
          s = BiometricGateStateMachine.onLifecycle(
            s,
            ev,
            biometricLockEnabled: true,
            screenshotProtectionEnabled: true,
          ).state;
        }
        expect(s.phase, BiometricGatePhase.authenticating);
        expect(s.lifecycle, AppLifecycleState.resumed);
        expect(s.backgroundedDuringAuth, isTrue,
            reason: 'backgroundedDuringAuth MUST remain true across resume until stale auth completes');

        final staleResult = BiometricGateStateMachine.onAuthCompleted(s, succeeded: true);
        expect(staleResult.state.phase, BiometricGatePhase.locked);
        expect(staleResult.state.veilVisible, isTrue);
        expect(staleResult.state.autoUnlockOnResume, isTrue);
        expect(staleResult.state.backgroundedDuringAuth, isFalse);
        expect(staleResult.shouldResetInactivityTimer, isFalse);
        expect(staleResult.shouldCancelInactivityTimer, isTrue);
      }
    });

    test('onSettingsToggled handles enabledAtRuntime safely across all lifecycle states', () {
      // resumed -> unlocked immediately
      final resumedRes = BiometricGateStateMachine.onSettingsToggled(
        const BiometricGateMachineState(
          phase: BiometricGatePhase.locked,
          lifecycle: AppLifecycleState.resumed,
        ),
        enabledAtRuntime: true,
        disabledAtRuntime: false,
      );
      expect(resumedRes.state.phase, BiometricGatePhase.unlocked);
      expect(resumedRes.state.autoUnlockOnResume, isFalse);
      expect(resumedRes.shouldResetInactivityTimer, isTrue);

      // inactive (right after Settings bio.authenticate resolves) -> pendingResumeUnlock -> resumed -> unlocked
      final inactiveRes = BiometricGateStateMachine.onSettingsToggled(
        const BiometricGateMachineState(
          phase: BiometricGatePhase.locked,
          lifecycle: AppLifecycleState.inactive,
          veilVisible: true,
        ),
        enabledAtRuntime: true,
        disabledAtRuntime: false,
      );
      expect(inactiveRes.state.phase, BiometricGatePhase.pendingResumeUnlock);
      expect(inactiveRes.state.autoUnlockOnResume, isFalse);
      expect(inactiveRes.shouldTriggerAuth, isFalse);

      final afterResume = BiometricGateStateMachine.onLifecycle(
        inactiveRes.state,
        AppLifecycleState.resumed,
        biometricLockEnabled: true,
        screenshotProtectionEnabled: true,
      );
      expect(afterResume.state.phase, BiometricGatePhase.unlocked);
      expect(afterResume.shouldTriggerAuth, isFalse);
      expect(afterResume.shouldResetInactivityTimer, isTrue);

      // hidden / paused / detached -> fail closed to locked (even if phase was unlocked!)
      for (final bg in const [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        final bgRes = BiometricGateStateMachine.onSettingsToggled(
          BiometricGateMachineState(
            phase: BiometricGatePhase.unlocked,
            lifecycle: bg,
          ),
          enabledAtRuntime: true,
          disabledAtRuntime: false,
        );
        expect(bgRes.state.phase, BiometricGatePhase.locked);
        expect(bgRes.state.veilVisible, isTrue);
        expect(bgRes.state.autoUnlockOnResume, isTrue);
      }
    });

    test('onPendingResumeTimeout fails closed to locked without triggering a loop', () {
      const pending = BiometricGateMachineState(
        phase: BiometricGatePhase.pendingResumeUnlock,
        lifecycle: AppLifecycleState.inactive,
      );
      final timedOut = BiometricGateStateMachine.onPendingResumeTimeout(pending);
      expect(timedOut.state.phase, BiometricGatePhase.locked);
      expect(timedOut.state.autoUnlockOnResume, isFalse);
      expect(timedOut.shouldTriggerAuth, isFalse);
      expect(timedOut.shouldCancelInactivityTimer, isTrue);
    });

    test('onAuthStarted clears stale autoUnlockOnResume so Cancel during inactive -> resumed never re-prompts', () {
      // Simulate post-Attack-2 fail-closed state where autoUnlockOnResume is true
      var s = const BiometricGateMachineState(
        phase: BiometricGatePhase.locked,
        lifecycle: AppLifecycleState.resumed,
        veilVisible: true,
        autoUnlockOnResume: true,
      );
      s = BiometricGateStateMachine.onAuthStarted(s).state;
      expect(s.phase, BiometricGatePhase.authenticating);
      expect(s.autoUnlockOnResume, isFalse);

      s = BiometricGateStateMachine.onLifecycle(
        s,
        AppLifecycleState.inactive,
        biometricLockEnabled: true,
        screenshotProtectionEnabled: true,
      ).state;

      // User taps Cancel during inactive
      s = BiometricGateStateMachine.onAuthCompleted(s, succeeded: false).state;
      expect(s.phase, BiometricGatePhase.locked);
      expect(s.reason, BiometricLockReason.authFailed);
      expect(s.autoUnlockOnResume, isFalse);

      // OS prompt dismisses -> resumed MUST NOT auto-trigger another prompt
      final onResume = BiometricGateStateMachine.onLifecycle(
        s,
        AppLifecycleState.resumed,
        biometricLockEnabled: true,
        screenshotProtectionEnabled: true,
      );
      expect(onResume.state.phase, BiometricGatePhase.locked);
      expect(onResume.shouldTriggerAuth, isFalse);
    });

    test('onAuthCompleted is a safe no-op if phase left authenticating (e.g., disabledAtRuntime mid-auth)', () {
      const lockedAfterDisable = BiometricGateMachineState(
        phase: BiometricGatePhase.locked,
        lifecycle: AppLifecycleState.resumed,
        veilVisible: false,
        autoUnlockOnResume: false,
      );
      final stale = BiometricGateStateMachine.onAuthCompleted(
        lockedAfterDisable,
        succeeded: true,
      );
      expect(stale.state.phase, BiometricGatePhase.locked);
      expect(stale.state.veilVisible, isFalse);
      expect(stale.state.autoUnlockOnResume, isFalse);
      expect(stale.shouldResetInactivityTimer, isFalse);
    });

    test('Every (phase, lifecycleEvent) pair produces a valid, deterministic transition', () {
      expect(BiometricGatePhase.values, contains(BiometricGatePhase.pendingResumeUnlock));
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
            // pendingResumeUnlock invariants
            if (phase == BiometricGatePhase.pendingResumeUnlock) {
              if (nextLifecycle == AppLifecycleState.resumed) {
                expect(t.state.phase, BiometricGatePhase.unlocked);
                expect(t.state.autoUnlockOnResume, isFalse);
                expect(t.shouldTriggerAuth, isFalse);
                expect(t.shouldResetInactivityTimer, isTrue);
              } else if (nextLifecycle == AppLifecycleState.inactive) {
                expect(t.state.phase, BiometricGatePhase.pendingResumeUnlock);
                expect(t.shouldTriggerAuth, isFalse);
              } else {
                expect(t.state.phase, BiometricGatePhase.locked);
                expect(t.state.veilVisible, isTrue);
                expect(t.state.autoUnlockOnResume, isTrue);
                expect(t.shouldCancelInactivityTimer, isTrue);
              }
            }
            // Never transition to unlocked unless nextLifecycle == resumed
            if (nextLifecycle != AppLifecycleState.resumed &&
                phase != BiometricGatePhase.unlocked) {
              expect(t.state.phase, isNot(BiometricGatePhase.unlocked));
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
