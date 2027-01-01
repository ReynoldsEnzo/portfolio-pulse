import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_gate.dart';
import 'package:portfolio_pulse/core/security/biometric_lock_service.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryVaultService extends SecureVaultService {
  final Map<String, String> _passwords = {};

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
}

class _FakeBiometricService extends BiometricLockService {
  Future<bool> Function() onAuth;
  int authCalls = 0;

  _FakeBiometricService({required this.onAuth});

  @override
  bool get isPlatformSupported => true;

  @override
  Future<bool> isBiometricAvailable() async => true;

  @override
  Future<bool> authenticate({String reason = '', bool biometricOnly = false}) async {
    authCalls++;
    return onAuth();
  }
}

class _FakeDriveApiSession implements DriveApiSession {
  final DriveFileSummary metadata;
  final Future<DriveFileSummary> Function(String fileId, Uint8List bytes)? onUpdate;
  final Future<(DriveFileSummary, Uint8List)> Function(String fileId)? onDownload;

  _FakeDriveApiSession({
    required this.metadata,
    this.onUpdate,
    this.onDownload,
  });

  @override
  Future<List<DriveFileSummary>> listPortfolioFiles() async => [metadata];

  @override
  Future<DriveFileSummary> getFileMetadata(String fileId, {String? fallbackName}) async =>
      metadata;

  @override
  Future<(DriveFileSummary, Uint8List)> downloadFile(String fileId, {int? maxBytes}) async {
    if (onDownload != null) return onDownload!(fileId);
    return (metadata, Uint8List(0));
  }

  @override
  Future<DriveFileSummary> uploadNewFile(String name, Uint8List bytes) async {
    return metadata;
  }

  @override
  Future<DriveFileSummary> updateExistingFile(
    String fileId,
    Uint8List bytes, {
    String? ifMatchEtag,
    String? expectedMd5,
    String? expectedVersion,
  }) async {
    if (onUpdate != null) return onUpdate!(fileId, bytes);
    return metadata;
  }

  @override
  void close() {}
}

class _FakeDriveTransport implements GoogleDriveTransport {
  final DriveApiSession Function() sessionFactory;

  _FakeDriveTransport(this.sessionFactory);

  @override
  DriveAccount? get currentUser =>
      const DriveAccount(email: 'test@example.com', displayName: 'Test');

  @override
  bool get isSignedIn => true;

  @override
  bool get isPlatformSupported => true;

  @override
  Future<bool> isConfigurationReady() async => true;

  @override
  Future<DriveAccount?> signIn({bool silent = false}) async => currentUser;

  @override
  Future<void> signOut() async {}

  @override
  Future<DriveApiSession?> openSession() async => sessionFactory();
}

class _MockStreamingHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;

  _MockStreamingHttpClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => handler(request);
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get testState => state;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('de_DE');
  });

  group('1. PortfolioController Epoch & Concurrent Sync Isolation', () {
    test('Switching A -> B during A upload never corrupts B activeEntry or overwrites A file',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_epoch_race_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVaultService();

      final clientA = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      clientA.securities.first.name = 'ALPHA_SECURITY';
      final bytesA = PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.zip);
      final (entryA, _) = await repo.importBytes(
        displayName: 'Portfolio A',
        bytes: bytesA,
        driveFileId: 'drive-a',
        driveMd5: 'old-md5-a',
      );
      expect(entryA.hasDriveUnsyncedChanges, isTrue);

      final clientB = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      clientB.securities.first.name = 'BETA_SECURITY';
      final bytesB = PortfolioXmlCodec.encodeBytes(clientB, format: PortfolioFileFormat.zip);
      final (entryB, _) = await repo.importBytes(
        displayName: 'Portfolio B',
        bytes: bytesB,
      );

      final uploadStarted = Completer<void>();
      final finishUpload = Completer<DriveFileSummary>();

      final drive = GoogleDriveSyncService(
        transport: _FakeDriveTransport(
          () => _FakeDriveApiSession(
            metadata: DriveFileSummary(
              id: 'drive-a',
              name: 'Portfolio A.portfolio',
              md5Checksum: 'old-md5-a',
            ),
            onUpdate: (fileId, bytes) {
              uploadStarted.complete();
              return finishUpload.future;
            },
          ),
        ),
      );

      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );
      final crud = PortfolioCrudService(ctrl.mutateClient);
      final sync = SyncCoordinator(controller: ctrl, drive: drive);

      // Start on Portfolio A
      await ctrl.switchPortfolio(entryA);
      expect(ctrl.testState.activeEntry?.id, entryA.id);

      // Start Drive upload for A (blocks on finishUpload)
      final syncFuture = sync.syncWithGoogleDrive();
      await uploadStarted.future;

      // User switches to Portfolio B while A is still uploading
      await ctrl.switchPortfolio(entryB);
      expect(ctrl.testState.activeEntry?.id, entryB.id);
      expect(ctrl.testState.client?.securities.first.name, 'BETA_SECURITY');

      // Now A's upload completes!
      finishUpload.complete(
        DriveFileSummary(
          id: 'drive-a',
          name: 'Portfolio A.portfolio',
          md5Checksum: 'new-md5-a',
          modifiedTime: DateTime.utc(2026, 6, 16),
        ),
      );
      final syncRes = await syncFuture;
      expect(syncRes.status, SyncStatus.uploaded);

      // Active portfolio MUST STILL BE B (never corrupted to A!)
      expect(ctrl.testState.activeEntry?.id, entryB.id);
      expect(ctrl.testState.client?.securities.first.name, 'BETA_SECURITY');

      // Next mutation on B MUST write to B's file, leaving A's file intact!
      await crud.saveAccount(name: 'B Cash Account', currencyCode: 'EUR');

      final decodedA = await repo.loadFromEntry(entryA);
      final decodedB = await repo.loadFromEntry(entryB);
      expect(decodedA.client.securities.first.name, 'ALPHA_SECURITY');
      expect(decodedA.client.accounts.any((a) => a.name == 'B Cash Account'), isFalse);
      expect(decodedB.client.accounts.any((a) => a.name == 'B Cash Account'), isTrue);
    });

    test('Editing portfolio A during upload preserves hasUnsyncedChanges == true', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_mid_upload_edit_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVaultService();

      final clientA = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final bytesA = PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.zip);
      final (entryA, _) = await repo.importBytes(
        displayName: 'Portfolio A',
        bytes: bytesA,
        driveFileId: 'drive-a',
        driveMd5: 'old-md5-a',
      );
      expect(entryA.hasDriveUnsyncedChanges, isTrue);

      final uploadStarted = Completer<void>();
      final finishUpload = Completer<DriveFileSummary>();

      final drive = GoogleDriveSyncService(
        transport: _FakeDriveTransport(
          () => _FakeDriveApiSession(
            metadata: DriveFileSummary(
              id: 'drive-a',
              name: 'Portfolio A.portfolio',
              md5Checksum: 'old-md5-a',
            ),
            onUpdate: (_, _) {
              uploadStarted.complete();
              return finishUpload.future;
            },
          ),
        ),
      );

      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );
      final crud = PortfolioCrudService(ctrl.mutateClient);
      final sync = SyncCoordinator(controller: ctrl, drive: drive);
      await ctrl.switchPortfolio(entryA);

      // Start upload
      final syncFuture = sync.syncWithGoogleDrive();
      await uploadStarted.future;

      // User makes a local edit while upload is in flight
      await crud.saveAccount(name: 'Edited During Upload', currencyCode: 'EUR');

      // Upload finishes for the pre-edit snapshot
      finishUpload.complete(
        DriveFileSummary(
          id: 'drive-a',
          name: 'Portfolio A.portfolio',
          md5Checksum: 'uploaded-old-md5',
          modifiedTime: DateTime.utc(2026, 6, 16),
        ),
      );
      await syncFuture;

      // hasUnsyncedChanges MUST remain true!
      expect(ctrl.testState.activeEntry?.hasUnsyncedChanges, isTrue);
      final persisted = (await repo.listEntries()).firstWhere((e) => e.id == entryA.id);
      expect(persisted.hasUnsyncedChanges, isTrue);
    });

    test('Non-persisted refreshLiveQuotes during Drive sync does not trigger false conflict or keep hasUnsyncedChanges true', () async {
      SharedPreferences.setMockInitialValues({'app_persist_quotes_to_file': false});
      final tempDir = await Directory.systemTemp.createTemp('pp_quote_sync_race_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVaultService();

      final clientA = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final bytesA = PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.zip);
      final localMd5A = md5.convert(bytesA).toString();
      final (entryA, _) = await repo.importBytes(
        displayName: 'Portfolio A',
        bytes: bytesA,
        driveFileId: 'drive-a',
        driveMd5: 'old-md5-a',
      );

      final fakeQuotes = _FakeLiveQuoteService();

      // Part 1: Upload while non-persisted refreshLiveQuotes bumps revision
      expect(entryA.hasDriveUnsyncedChanges, isTrue);
      final uploadStarted = Completer<void>();
      final finishUpload = Completer<DriveFileSummary>();
      final driveUpload = GoogleDriveSyncService(
        transport: _FakeDriveTransport(
          () => _FakeDriveApiSession(
            metadata: DriveFileSummary(
              id: 'drive-a',
              name: 'Portfolio A.portfolio',
              md5Checksum: 'old-md5-a',
            ),
            onUpdate: (_, _) {
              uploadStarted.complete();
              return finishUpload.future;
            },
          ),
        ),
      );
      final ctrlUpload = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );
      final syncUpload = SyncCoordinator(controller: ctrlUpload, drive: driveUpload);
      final quotesUpload = QuoteRefreshService(ctrlUpload, quotes: fakeQuotes);
      await ctrlUpload.switchPortfolio(entryA);

      final uploadFuture = syncUpload.syncWithGoogleDrive();
      await uploadStarted.future;
      final revBeforeQuotes = ctrlUpload.testState.revision;
      await quotesUpload.refreshLiveQuotes();
      expect(ctrlUpload.testState.revision, greaterThan(revBeforeQuotes));

      finishUpload.complete(
        DriveFileSummary(
          id: 'drive-a',
          name: 'Portfolio A.portfolio',
          md5Checksum: localMd5A,
          modifiedTime: DateTime.utc(2026, 6, 16),
        ),
      );
      final uploadRes = await uploadFuture;
      expect(uploadRes.status, SyncStatus.uploaded);
      expect(ctrlUpload.testState.activeEntry?.hasUnsyncedChanges, isFalse);

      // Part 2: Download while non-persisted refreshLiveQuotes bumps revision -> must NOT conflict!
      final remoteClient = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      remoteClient.securities.first.name = 'REMOTE_UPDATED_ETF';
      final remoteBytes = PortfolioXmlCodec.encodeBytes(remoteClient, format: PortfolioFileFormat.zip);
      final remoteMd5 = md5.convert(remoteBytes).toString();
      final downloadStarted = Completer<void>();
      final finishDownload = Completer<(DriveFileSummary, Uint8List)>();
      final driveDownload = GoogleDriveSyncService(
        transport: _FakeDriveTransport(
          () => _FakeDriveApiSession(
            metadata: DriveFileSummary(
              id: 'drive-a',
              name: 'Portfolio A.portfolio',
              md5Checksum: remoteMd5,
              modifiedTime: DateTime.utc(2026, 6, 17),
            ),
            onDownload: (_) {
              downloadStarted.complete();
              return finishDownload.future;
            },
          ),
        ),
      );
      final ctrlDownload = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );
      final syncDownload = SyncCoordinator(controller: ctrlDownload, drive: driveDownload);
      final quotesDownload = QuoteRefreshService(ctrlDownload, quotes: fakeQuotes);
      final latestEntryA = (await repo.listEntries()).firstWhere((e) => e.id == entryA.id);
      await ctrlDownload.switchPortfolio(latestEntryA);

      final downloadFuture = syncDownload.syncWithGoogleDrive();
      await downloadStarted.future;
      await quotesDownload.refreshLiveQuotes();

      finishDownload.complete((
        DriveFileSummary(
          id: 'drive-a',
          name: 'Portfolio A.portfolio',
          md5Checksum: remoteMd5,
          modifiedTime: DateTime.utc(2026, 6, 17),
        ),
        remoteBytes,
      ));
      final downloadRes = await downloadFuture;
      expect(downloadRes.status, SyncStatus.downloaded);
      expect(ctrlDownload.testState.client?.securities.first.name, 'REMOTE_UPDATED_ETF');
      expect(ctrlDownload.testState.activeEntry?.hasUnsyncedChanges, isFalse);
    });

    test('updateActiveEntryWebDav with pre-upload snapshot detects mid-upload edits and isolates portfolio switches', () async {
      SharedPreferences.setMockInitialValues({'app_persist_quotes_to_file': false});
      final tempDir = await Directory.systemTemp.createTemp('pp_webdav_snapshot_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVaultService();

      final clientA = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final bytesA = PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.zip);
      final (entryA, _) = await repo.importBytes(displayName: 'WebDAV A', bytes: bytesA);

      final clientB = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final bytesB = PortfolioXmlCodec.encodeBytes(clientB, format: PortfolioFileFormat.zip);
      final (entryB, _) = await repo.importBytes(displayName: 'WebDAV B', bytes: bytesB);

      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );
      final crud = PortfolioCrudService(ctrl.mutateClient);
      final sync = SyncCoordinator(controller: ctrl);
      final quotes = QuoteRefreshService(ctrl, quotes: _FakeLiveQuoteService());
      await ctrl.switchPortfolio(entryA);

      // 1. Mid-upload local edit preserves hasUnsyncedChanges == true
      final snap1 = ctrl.captureSyncSnapshot()!;
      await crud.saveAccount(name: 'Mid-Upload Edit', currencyCode: 'EUR');
      await sync.updateActiveEntryWebDav(
        href: '/remote/a.portfolio',
        etag: 'etag-1',
        entryId: snap1.entryId,
        startEpoch: snap1.epoch,
        startMutationSeq: snap1.mutationSeq,
      );
      expect(ctrl.testState.activeEntry?.webdavEtag, 'etag-1');
      expect(ctrl.testState.activeEntry?.hasUnsyncedChanges, isTrue);

      // 2. Mid-upload non-persisted quote refresh does NOT prevent clearing hasUnsyncedChanges
      final snap2 = ctrl.captureSyncSnapshot()!;
      await quotes.refreshLiveQuotes();
      await sync.updateActiveEntryWebDav(
        href: '/remote/a.portfolio',
        etag: 'etag-2',
        entryId: snap2.entryId,
        startEpoch: snap2.epoch,
        startMutationSeq: snap2.mutationSeq,
      );
      expect(ctrl.testState.activeEntry?.webdavEtag, 'etag-2');
      expect(ctrl.testState.activeEntry?.hasUnsyncedChanges, isFalse);

      // 3. Mid-upload switch A -> B stamps ONLY A and never corrupts B
      final snap3 = ctrl.captureSyncSnapshot()!;
      await ctrl.switchPortfolio(entryB);
      await sync.updateActiveEntryWebDav(
        href: '/remote/a.portfolio',
        etag: 'etag-3',
        entryId: snap3.entryId,
        startEpoch: snap3.epoch,
        startMutationSeq: snap3.mutationSeq,
      );
      expect(ctrl.testState.activeEntry?.id, entryB.id);
      expect(ctrl.testState.activeEntry?.webdavEtag, isNull);
      final persistedA = (await repo.listEntries()).firstWhere((e) => e.id == entryA.id);
      expect(persistedA.webdavEtag, 'etag-3');
    });

    test('deletePortfolioFile does not force-switch user away if they manually switched to Portfolio C while deleting Portfolio A', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_delete_switch_race_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final safWriteStarted = Completer<void>();
      final allowSafWriteFinish = Completer<void>();

      final clientA = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      clientA.securities.first.name = 'PORT_A';
      final bytesA = PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.zip);

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => bytesA,
        safWriterOverride: (_, _) async {
          if (!safWriteStarted.isCompleted) safWriteStarted.complete();
          await allowSafWriteFinish.future;
          return true;
        },
      );
      final vault = _InMemoryVaultService();

      final (entryA, _) = await repo.importBytes(
        displayName: 'Portfolio A',
        bytes: bytesA,
        safUri: 'content://test/a.portfolio',
      );
      final clientB = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      clientB.securities.first.name = 'PORT_B';
      final (entryB, _) = await repo.importBytes(
        displayName: 'Portfolio B',
        bytes: PortfolioXmlCodec.encodeBytes(clientB, format: PortfolioFileFormat.zip),
      );
      final clientC = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      clientC.securities.first.name = 'PORT_C';
      final (entryC, _) = await repo.importBytes(
        displayName: 'Portfolio C',
        bytes: PortfolioXmlCodec.encodeBytes(clientC, format: PortfolioFileFormat.zip),
      );

      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );
      final crud = PortfolioCrudService(ctrl.mutateClient);
      final files = PortfolioFilesService(ctrl);
      await ctrl.switchPortfolio(entryA);

      // Start an in-flight SAF save on A so deleteEntry(A) waits on the write queue.
      final pendingSave = crud.saveAccount(name: 'Trigger Queue', currencyCode: 'EUR');
      await safWriteStarted.future;

      // Start deleting active Portfolio A while the write queue is busy.
      final deleteFuture = files.deletePortfolioFile(entryA);

      // User manually switches to Portfolio C before A finishes deleting!
      await ctrl.switchPortfolio(entryC);
      expect(ctrl.testState.activeEntry?.id, entryC.id);

      // Let A's queued write & deletion complete.
      allowSafWriteFinish.complete();
      await pendingSave.catchError((_) {});
      await deleteFuture;

      // User MUST still be on Portfolio C (NOT force-switched to Portfolio B)!
      expect(ctrl.testState.activeEntry?.id, entryC.id);
      expect(ctrl.testState.client?.securities.first.name, 'PORT_C');
      expect(ctrl.testState.entries.map((e) => e.id).toSet(), {entryB.id, entryC.id});
    });
  });

  group('2. GoogleDriveSyncService Conflict Detection with Null MD5s', () {
    test('lastSyncedMd5 == null with divergent remote MD5 reports conflict (not upToDate or overwrite)',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_drive_null_md5_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final localFile = File(p.join(tempDir.path, 'p.portfolio'));
      await localFile.writeAsBytes([1, 2, 3, 4]);
      final localMd5 = md5.convert([1, 2, 3, 4]).toString();

      bool updateCalled = false;
      final drive = GoogleDriveSyncService(
        transport: _FakeDriveTransport(
          () => _FakeDriveApiSession(
            metadata: DriveFileSummary(
              id: 'drive-1',
              name: 'p.portfolio',
              md5Checksum: 'different-remote-md5',
            ),
            onUpdate: (_, _) async {
              updateCalled = true;
              return DriveFileSummary(id: 'drive-1', name: 'p.portfolio');
            },
          ),
        ),
      );

      // Case A: driveLastSyncedMd5 == null with divergent remote MD5 -> MUST be conflict, NOT upToDate
      final entryClean = PortfolioFileEntry(
        id: '1',
        name: 'p',
        localPath: localFile.path,
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026),
        driveFileId: 'drive-1',
        driveLastSyncedMd5: null,
      );
      final resClean = await drive.syncEntry(entryClean, localMd5: localMd5);
      expect(resClean.status, SyncStatus.conflict);
      expect(updateCalled, isFalse);

      // Case B: driveLastSyncedMd5 == null with local changes -> MUST be conflict, NOT silent overwrite
      final entryDirty = entryClean.copyWith(localMd5: 'edited-local-md5');
      final resDirty = await drive.syncEntry(entryDirty, localMd5: localMd5);
      expect(resDirty.status, SyncStatus.conflict);
      expect(updateCalled, isFalse);

      // Case C: remote md5Checksum == null and no modifiedTime baseline -> MUST be conflict
      final driveNullRemoteMd5 = GoogleDriveSyncService(
        transport: _FakeDriveTransport(
          () => _FakeDriveApiSession(
            metadata: DriveFileSummary(
              id: 'drive-1',
              name: 'p.portfolio',
              md5Checksum: null,
            ),
          ),
        ),
      );
      final entryWithBaseline = entryClean.copyWith(driveLastSyncedMd5: localMd5);
      final resNullRemote = await driveNullRemoteMd5.syncEntry(
        entryWithBaseline,
        localMd5: localMd5,
      );
      expect(resNullRemote.status, SyncStatus.conflict);

      // Case D: lastSyncedMd5 == null BUT remote md5Checksum == localMd5 -> upToDate!
      final driveMatching = GoogleDriveSyncService(
        transport: _FakeDriveTransport(
          () => _FakeDriveApiSession(
            metadata: DriveFileSummary(
              id: 'drive-1',
              name: 'p.portfolio',
              md5Checksum: localMd5,
            ),
          ),
        ),
      );
      final resMatch = await driveMatching.syncEntry(entryClean, localMd5: localMd5);
      expect(resMatch.status, SyncStatus.upToDate);
    });
  });

  group('3. BiometricLockGate Cold-Start Security, Back Leak & Shake Suppression', () {
    testWidgets(
      'Does NOT mount child before first biometric unlock, blocks Back button and ignores shake while locked',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({
          'app_biometric_lock': true,
          'app_shake_discreet': true,
        });
        final authCompleter = Completer<bool>();
        final fakeBio = _FakeBiometricService(onAuth: () => authCompleter.future);
        int childInitCount = 0;
        late AppSettingsNotifier settingsNotifier;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              biometricLockServiceProvider.overrideWithValue(fakeBio),
              appSettingsProvider.overrideWith((ref) {
                settingsNotifier = AppSettingsNotifier();
                // ignore: invalid_use_of_protected_member
                settingsNotifier.state = const AppSettingsState(
                  biometricLockEnabled: true,
                  shakeToToggleDiscreet: true,
                  discreetMode: false,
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
              home: _InitSpyChild(onInit: () => childInitCount++),
            ),
          ),
        );
        await tester.pump();

        // While locked on cold start: child MUST NOT be mounted at all!
        expect(childInitCount, 0);
        expect(find.text('Verifying...'), findsOneWidget);

        // PopScope(canPop: false) must be active while locked
        final popScope = tester.widget<PopScope>(find.byType(PopScope).first);
        expect(popScope.canPop, isFalse);

        // System Back button must be consumed (returns true) while locked
        final didHandleBack = await tester.binding.handlePopRoute();
        expect(didHandleBack, isTrue);

        // Shake while locked must NOT toggle discreet mode
        expect(settingsNotifier.debugDiscreetMode, isFalse);
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'com.portfoliopulse/native',
          const StandardMethodCodec().encodeMethodCall(const MethodCall('onShake')),
          (_) {},
        );
        await tester.pump();
        expect(settingsNotifier.debugDiscreetMode, isFalse);

        // Complete biometric unlock -> NOW child mounts once!
        authCompleter.complete(true);
        await tester.pumpAndSettle();
        expect(childInitCount, 1);
        expect(find.text('SECRET_PORTFOLIO_DATA'), findsOneWidget);

        // After unlock, PopScope allows normal back navigation & shake works
        final unlockedPopScope = tester.widget<PopScope>(find.byType(PopScope).first);
        expect(unlockedPopScope.canPop, isTrue);
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'com.portfoliopulse/native',
          const StandardMethodCodec().encodeMethodCall(const MethodCall('onShake')),
          (_) {},
        );
        await tester.pump();
        expect(settingsNotifier.debugDiscreetMode, isTrue);
      },
    );
  });

  group('4. Multi-Currency DCA (executeInvestmentPlanNow)', () {
    test('Converts account EUR amount to security USD currency and records GROSS_VALUE unit',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_dca_fx_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final vault = _InMemoryVaultService();

      final eurAcc = Account(name: 'EUR Cash', currencyCode: 'EUR');
      final port = Portfolio(name: 'Main Depot', referenceAccountUuid: eurAcc.uuid);
      final usdSec = Security(
        name: 'Apple Inc.',
        currencyCode: 'USD',
        prices: [SecurityPrice(date: DateTime(2026, 6, 15), valueRaw: PpScale.doubleToPrice(110.0))],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [eurAcc],
        portfolios: [port],
        securities: [usdSec],
        exchangeRates: {
          'EUR/USD': {DateTime(2026, 6, 15): 1.10},
        },
      );

      // Plan: 105 EUR total, 5 EUR fees => 100 EUR net => 110 USD => 1.0 share at $110!
      final plan = InvestmentPlan(
        name: 'Monthly AAPL',
        securityUuid: usdSec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: eurAcc.uuid,
        startDate: DateTime(2026, 1, 1),
        intervalMonths: 1,
        amountRaw: PpScale.doubleToAmount(105.0),
        feesRaw: PpScale.doubleToAmount(5.0),
      );
      client.plans.add(plan);

      final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
      final (entry, _) = await repo.importBytes(displayName: 'FX DCA', bytes: bytes);

      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        autoInit: false,
      );
      final crud = PortfolioCrudService(ctrl.mutateClient);
      await ctrl.switchPortfolio(entry);
      ctrl.testState.client!.setExchangeRate('EUR/USD', DateTime(2026, 6, 15), 1.10);

      final loadedPlan = ctrl.testState.client!.plans.first;
      await crud.executeInvestmentPlanNow(
        loadedPlan.internalId,
        customDate: DateTime(2026, 6, 15),
      );

      final tx = ctrl.testState.client!.portfolios.first.transactions.single;
      expect(tx.currencyCode, 'EUR');
      expect(tx.amount, closeTo(105.0, 1e-6));
      expect(tx.shares, closeTo(1.0, 1e-6));

      final grossUnit = tx.units.firstWhere((u) => u.type == TransactionUnitType.grossValue);
      expect(grossUnit.currencyCode, 'EUR');
      expect(grossUnit.amount, closeTo(100.0, 1e-6));
      expect(grossUnit.forexCurrencyCode, 'USD');
      expect(grossUnit.forexAmount, closeTo(110.0, 1e-6));
      expect(grossUnit.exchangeRate, closeTo(100.0 / 110.0, 1e-6));
    });
  });

  group('5. GitHubUpdateService Stream Cap, Timeout, Cleanup & FileProvider Scoping', () {
    test('Deletes partial APK when stream exceeds maxApkBytes', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_apk_cap_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final fakeSha = 'a' * 64;
      final client = _MockStreamingHttpClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(
            Stream.value('$fakeSha  app-arm64.apk\n'.codeUnits),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.fromIterable([
            List<int>.filled(600, 1),
            List<int>.filled(600, 2),
          ]),
          200,
        );
      });

      final svc = GitHubUpdateService(
        httpClient: client,
        cacheDirOverride: tempDir,
        maxApkBytes: 1000,
      );
      final release = GitHubReleaseInfo(
        tagName: 'v9.9.9',
        version: '9.9.9',
        title: 'v9.9.9',
        releaseNotes: '',
        htmlUrl: 'https://github.com/test/test',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl:
            'https://github.com/${GitHubUpdateService.repoOwner}/${GitHubUpdateService.repoName}/releases/download/v9.9.9/app-arm64.apk',
        sha256SumsUrl:
            'https://github.com/${GitHubUpdateService.repoOwner}/${GitHubUpdateService.repoName}/releases/download/v9.9.9/SHA256SUMS.txt',
        isUpdateAvailable: true,
      );

      await expectLater(
        svc.downloadVerifyAndInstall(release, onProgress: (_, _) {}),
        throwsA(isA<Exception>()),
      );

      final apkFile = File(p.join(tempDir.path, GitHubUpdateService.apkSubdirName, 'update_9.9.9.apk'));
      expect(await apkFile.exists(), isFalse);
    });

    test('Deletes partial APK when stream stalls past streamChunkTimeout', () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_apk_timeout_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final fakeSha = 'b' * 64;
      final stallController = StreamController<List<int>>();
      addTearDown(stallController.close);

      final client = _MockStreamingHttpClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(
            Stream.value('$fakeSha  app-arm64.apk\n'.codeUnits),
            200,
          );
        }
        stallController.add(List<int>.filled(100, 7));
        return http.StreamedResponse(stallController.stream, 200);
      });

      final svc = GitHubUpdateService(
        httpClient: client,
        cacheDirOverride: tempDir,
        streamChunkTimeout: const Duration(milliseconds: 80),
      );
      final release = GitHubReleaseInfo(
        tagName: 'v9.9.8',
        version: '9.9.8',
        title: 'v9.9.8',
        releaseNotes: '',
        htmlUrl: 'https://github.com/test/test',
        apkAssetName: 'app-arm64.apk',
        apkDownloadUrl:
            'https://github.com/${GitHubUpdateService.repoOwner}/${GitHubUpdateService.repoName}/releases/download/v9.9.8/app-arm64.apk',
        sha256SumsUrl:
            'https://github.com/${GitHubUpdateService.repoOwner}/${GitHubUpdateService.repoName}/releases/download/v9.9.8/SHA256SUMS.txt',
        isUpdateAvailable: true,
      );

      await expectLater(
        svc.downloadVerifyAndInstall(release, onProgress: (_, _) {}),
        throwsA(isA<TimeoutException>()),
      );

      final apkFile = File(p.join(tempDir.path, GitHubUpdateService.apkSubdirName, 'update_9.9.8.apk'));
      expect(await apkFile.exists(), isFalse);
    });

    test('Android file_paths.xml exposes only apk_updates/ inside cache-path', () async {
      final xml = await File('android/app/src/main/res/xml/file_paths.xml').readAsString();
      expect(xml, contains('path="apk_updates/"'));
      expect(xml, isNot(contains('path="."')));
      expect(xml, isNot(contains('external-cache-path')));
    });
  });
}

extension on AppSettingsNotifier {
  // ignore: invalid_use_of_protected_member
  bool get debugDiscreetMode => state.discreetMode;
}

class _FakeLiveQuoteService extends LiveQuoteService {
  @override
  Future<QuoteUpdateSummary> updateAllQuotes(PortfolioClient client) async {
    return QuoteUpdateSummary(
      updatedSecurities: 1,
      updatedFxPairs: 0,
      errors: const [],
      updatedSecurityUuids: client.securities.isNotEmpty
          ? {client.securities.first.uuid}
          : const {},
    );
  }
}

class _InitSpyChild extends StatefulWidget {
  final VoidCallback onInit;
  const _InitSpyChild({required this.onInit});

  @override
  State<_InitSpyChild> createState() => _InitSpyChildState();
}

class _InitSpyChildState extends State<_InitSpyChild> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('SECRET_PORTFOLIO_DATA')));
  }
}
