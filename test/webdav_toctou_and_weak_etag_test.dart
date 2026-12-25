import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/sync_transport.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/providers/portfolio_controller.dart';
import 'package:portfolio_pulse/state/services/portfolio_crud_service.dart';
import 'package:portfolio_pulse/state/services/sync_coordinator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryWebDavVault extends SecureVaultService {
  final (String, String, String)? creds;

  _InMemoryWebDavVault({this.creds});

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => creds;

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => null;

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {}

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {}
}

class _PausableStorageRepository extends PortfolioStorageRepository {
  Completer<void>? saveEntered;
  Completer<void>? allowSaveToProceed;

  _PausableStorageRepository({super.baseDirOverride});

  @override
  Future<PortfolioFileEntry> saveClient(
    PortfolioFileEntry entry,
    PortfolioClient client, {
    String? password,
    bool markUnsynced = true,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) async {
    if (saveEntered != null && !saveEntered!.isCompleted) {
      saveEntered!.complete();
    }
    if (allowSaveToProceed != null) {
      await allowSaveToProceed!.future;
    }
    return super.saveClient(
      entry,
      client,
      password: password,
      markUnsynced: markUnsynced,
      forceOverwriteSaf: forceOverwriteSaf,
      includeCachedQuotes: includeCachedQuotes,
    );
  }
}

void main() {
  group('WebDAV TOCTOU Race Guard', () {
    test(
      'syncWithWebDav drains in-flight persistMutation and uploads post-save bytes via write queue',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_webdav_toctou_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final repo = _PausableStorageRepository(baseDirOverride: tempDir);
        final initialClient = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-initial', name: 'Initial Cash', currencyCode: 'EUR')],
        );
        final initialBytes =
            PortfolioXmlCodec.encodeBytes(initialClient, format: PortfolioFileFormat.zip);
        await repo.importBytes(
          displayName: 'WebDavToctou',
          bytes: initialBytes,
          webdavHref: '/dav/WebDavToctou.portfolio',
          webdavEtag: '"etag-v1"',
        );

        Uint8List? uploadedBytes;
        String? capturedIfMatch;
        int putCount = 0;

        final mockHttp = MockClient.streaming((req, bodyStream) async {
          if (req.method == 'PUT') {
            putCount++;
            capturedIfMatch = req.headers['If-Match'];
            uploadedBytes = await bodyStream.toBytes();
            return http.StreamedResponse(
              const Stream.empty(),
              204,
              headers: {'etag': '"etag-v2"'},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });

        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);
        final vault = _InMemoryWebDavVault(
          creds: ('https://cloud.example.com/dav/', 'alice', 'secret'),
        );

        final ctrl = PortfolioController(
          storage: repo,
          vault: vault,
          autoInit: false,
        );
        addTearDown(ctrl.dispose);
        final crud = PortfolioCrudService(ctrl.mutateClient);
        final sync = SyncCoordinator(
          controller: ctrl,
          webDav: webDav,
        );
        await ctrl.initialize();

        // Pause local mutation AFTER _mutationSeq increments, BEFORE bytes hit disk.
        repo.saveEntered = Completer<void>();
        repo.allowSaveToProceed = Completer<void>();

        final editFuture = crud.saveAccount(
          Account(uuid: 'acc-inflight', name: 'In-Flight Local Edit', currencyCode: 'EUR'),
        );
        await repo.saveEntered!.future;

        // Trigger WebDAV sync while the local save is still in flight.
        final syncFuture = sync.syncWithWebDav();
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // Must NOT upload stale pre-save bytes before the in-flight mutation finishes!
        expect(putCount, 0);

        // Release the in-flight save so it writes to disk and finishes.
        repo.allowSaveToProceed!.complete();
        await editFuture;

        final syncRes = await syncFuture;
        expect(syncRes.status, SyncStatus.uploaded);
        expect(putCount, 1);
        expect(capturedIfMatch, '"etag-v1"');
        expect(uploadedBytes, isNotNull);

        // Uploaded bytes MUST contain the freshly committed local edit!
        final decodedUploaded = PortfolioXmlCodec.decodeBytes(uploadedBytes!);
        expect(
          decodedUploaded.client.accounts.any((a) => a.uuid == 'acc-inflight'),
          isTrue,
        );

        // No edits occurred after draining, so hasUnsyncedChanges is cleanly cleared.
        expect(ctrl.currentState.activeEntry?.hasUnsyncedChanges, isFalse);
        expect(ctrl.currentState.activeEntry?.webdavEtag, '"etag-v2"');
        final persisted = (await repo.listEntries()).single;
        expect(persisted.hasUnsyncedChanges, isFalse);
        expect(persisted.webdavEtag, '"etag-v2"');
      },
    );

    test(
      'Local mutation started during in-flight WebDAV PUT preserves hasUnsyncedChanges == true',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_webdav_mid_put_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final repo = _PausableStorageRepository(baseDirOverride: tempDir);
        final initialClient = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-1', name: 'Initial', currencyCode: 'EUR')],
        );
        await repo.importBytes(
          displayName: 'MidPut',
          bytes: PortfolioXmlCodec.encodeBytes(initialClient, format: PortfolioFileFormat.zip),
          webdavHref: '/dav/MidPut.portfolio',
          webdavEtag: '"etag-v1"',
        );

        final putEntered = Completer<void>();
        final allowPutFinish = Completer<void>();

        final mockHttp = MockClient.streaming((req, bodyStream) async {
          if (req.method == 'PUT') {
            await bodyStream.toBytes();
            if (!putEntered.isCompleted) putEntered.complete();
            await allowPutFinish.future;
            return http.StreamedResponse(
              const Stream.empty(),
              204,
              headers: {'etag': '"etag-v2"'},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });

        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);
        final vault = _InMemoryWebDavVault(
          creds: ('https://cloud.example.com/dav/', 'alice', 'secret'),
        );

        final ctrl = PortfolioController(
          storage: repo,
          vault: vault,
          autoInit: false,
        );
        addTearDown(ctrl.dispose);
        final crud = PortfolioCrudService(ctrl.mutateClient);
        final sync = SyncCoordinator(
          controller: ctrl,
          webDav: webDav,
        );
        await ctrl.initialize();

        final syncFuture = sync.syncWithWebDav();
        await putEntered.future;

        // Start a new local mutation while PUT is in-flight and hold it in-flight when PUT completes.
        repo.saveEntered = Completer<void>();
        repo.allowSaveToProceed = Completer<void>();
        final editFuture = crud.saveAccount(
          Account(uuid: 'acc-during-put', name: 'Edited During PUT', currencyCode: 'EUR'),
        );
        await repo.saveEntered!.future;

        allowPutFinish.complete();
        final syncRes = await syncFuture;
        expect(syncRes.status, SyncStatus.uploaded);

        repo.allowSaveToProceed!.complete();
        await editFuture;

        expect(ctrl.currentState.activeEntry?.hasUnsyncedChanges, isTrue);
        expect(ctrl.currentState.activeEntry?.webdavEtag, '"etag-v2"');
        final persisted = (await repo.listEntries()).single;
        expect(persisted.hasUnsyncedChanges, isTrue);
        expect(persisted.webdavEtag, '"etag-v2"');
      },
    );

    test(
      'WebDavSyncTransport.syncEntry with storage reads latest entry & bytes through storage write queue',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_transport_webdav_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final clientV1 = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-v1', name: 'V1', currencyCode: 'EUR')],
        );
        final (staleEntry, _) = await repo.importBytes(
          displayName: 'TransportTest',
          bytes: PortfolioXmlCodec.encodeBytes(clientV1, format: PortfolioFileFormat.zip),
          webdavHref: '/dav/TransportTest.portfolio',
          webdavEtag: '"etag-v1"',
        );

        // Update disk & registry metadata after capturing staleEntry.
        final clientV2 = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [
            Account(uuid: 'acc-v1', name: 'V1', currencyCode: 'EUR'),
            Account(uuid: 'acc-v2', name: 'V2', currencyCode: 'EUR'),
          ],
        );
        await repo.saveClient(staleEntry, clientV2);
        await repo.updateEntryMetadata(
          staleEntry.id,
          (e) => e.copyWith(webdavEtag: '"etag-fresh"'),
        );

        Uint8List? uploadedBytes;
        String? capturedIfMatch;
        final mockHttp = MockClient.streaming((req, bodyStream) async {
          if (req.method == 'PUT') {
            capturedIfMatch = req.headers['If-Match'];
            uploadedBytes = await bodyStream.toBytes();
            return http.StreamedResponse(
              const Stream.empty(),
              204,
              headers: {'etag': '"etag-v3"'},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);
        final vault = _InMemoryWebDavVault(
          creds: ('https://cloud.example.com/dav/', 'alice', 'secret'),
        );

        final transport = WebDavSyncTransport(webDav, vault, storage: repo);
        // Pass staleEntry without localBytes — transport must read fresh entry + bytes via queue.
        final res = await transport.syncEntry(staleEntry);
        expect(res.status, SyncStatus.uploaded);
        expect(capturedIfMatch, '"etag-fresh"');
        final decoded = PortfolioXmlCodec.decodeBytes(uploadedBytes!);
        expect(decoded.client.accounts.any((a) => a.uuid == 'acc-v2'), isTrue);
      },
    );

    test(
      'Switching portfolio while syncWithWebDav drains an in-flight mutation aborts without uploading or corrupting the new active portfolio',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_webdav_switch_drain_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final repo = _PausableStorageRepository(baseDirOverride: tempDir);
        final clientA = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-a', name: 'Cash A', currencyCode: 'EUR')],
        );
        final clientB = PortfolioClient(
          baseCurrency: 'USD',
          accounts: [Account(uuid: 'acc-b', name: 'Cash B', currencyCode: 'USD')],
        );
        final (entryA, _) = await repo.importBytes(
          displayName: 'Alpha',
          bytes: PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.zip),
          webdavHref: '/dav/Alpha.portfolio',
          webdavEtag: '"etag-a"',
        );
        final (entryB, _) = await repo.importBytes(
          displayName: 'Beta',
          bytes: PortfolioXmlCodec.encodeBytes(clientB, format: PortfolioFileFormat.zip),
        );
        await repo.setActivePortfolioId(entryA.id);

        int putCount = 0;
        final mockHttp = MockClient.streaming((req, _) async {
          if (req.method == 'PUT') putCount++;
          return http.StreamedResponse(const Stream.empty(), 204);
        });
        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);
        final vault = _InMemoryWebDavVault(
          creds: ('https://cloud.example.com/dav/', 'alice', 'secret'),
        );

        final ctrl = PortfolioController(storage: repo, vault: vault, autoInit: false);
        addTearDown(ctrl.dispose);
        final crud = PortfolioCrudService(ctrl.mutateClient);
        final sync = SyncCoordinator(controller: ctrl, webDav: webDav);
        await ctrl.initialize();

        repo.saveEntered = Completer<void>();
        repo.allowSaveToProceed = Completer<void>();
        final editFuture = crud.saveAccount(
          Account(uuid: 'acc-a-edit', name: 'Alpha Edit', currencyCode: 'EUR'),
        );
        await repo.saveEntered!.future;

        final syncFuture = sync.syncWithWebDav();
        await ctrl.switchPortfolio(entryB);

        repo.allowSaveToProceed!.complete();
        await editFuture;
        final res = await syncFuture;

        expect(res.status, SyncStatus.error);
        expect(putCount, 0);
        expect(ctrl.currentState.activeEntry?.id, entryB.id);
        expect(ctrl.currentState.isSyncing, isFalse);
      },
    );
  });

  group('WebDAV Weak-ETag Preflight HEAD Fail-Closed', () {
    const baseUrl = 'https://nas.example.com/dav/';
    const fileName = 'portfolio.portfolio';
    final payload = Uint8List.fromList([1, 2, 3, 4]);

    test('Transient HEAD timeout, socket error, 500, 403, and 302 fail closed without sending PUT',
        () async {
      final scenarios = <String, Future<http.StreamedResponse> Function()>{
        'timeout': () => throw TimeoutException('HEAD timed out'),
        'socket error': () => throw const SocketException('Network unreachable'),
        'HTTP 500': () async => http.StreamedResponse(const Stream.empty(), 500),
        'HTTP 403': () async => http.StreamedResponse(const Stream.empty(), 403),
        'HTTP 302 redirect': () async => http.StreamedResponse(
              const Stream.empty(),
              302,
              headers: {'location': 'https://evil.example.com/dav/portfolio.portfolio'},
            ),
      };

      for (final entry in scenarios.entries) {
        int putCount = 0;
        final mockHttp = MockClient.streaming((req, _) async {
          if (req.method == 'HEAD') {
            return entry.value();
          }
          if (req.method == 'PUT') {
            putCount++;
            return http.StreamedResponse(const Stream.empty(), 204);
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final svc = WebDavSyncService(httpClient: mockHttp);
        addTearDown(svc.close);

        await expectLater(
          svc.uploadFile(
            baseUrl: baseUrl,
            fileName: fileName,
            bytes: payload,
            username: 'u',
            password: 'p',
            expectedEtag: 'W/"v1"',
          ),
          throwsA(isA<Object>()),
          reason: 'Expected weak-ETag preflight HEAD ${entry.key} to fail closed',
        );
        expect(
          putCount,
          0,
          reason: 'PUT must NEVER be sent when weak-ETag preflight HEAD fails (${entry.key})',
        );
      }
    });

    test('HEAD 404, 410, or 200 without ETag throws WebDavConflictException without sending PUT',
        () async {
      for (final statusCode in [404, 410, 200]) {
        int putCount = 0;
        final mockHttp = MockClient.streaming((req, _) async {
          if (req.method == 'HEAD') {
            return http.StreamedResponse(const Stream.empty(), statusCode);
          }
          if (req.method == 'PUT') {
            putCount++;
            return http.StreamedResponse(const Stream.empty(), 204);
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final svc = WebDavSyncService(httpClient: mockHttp);
        addTearDown(svc.close);

        await expectLater(
          svc.uploadFile(
            baseUrl: baseUrl,
            fileName: fileName,
            bytes: payload,
            username: 'u',
            password: 'p',
            expectedEtag: 'W/"v1"',
          ),
          throwsA(isA<WebDavConflictException>()),
          reason: 'HEAD $statusCode without verifiable ETag must throw WebDavConflictException',
        );
        expect(putCount, 0);
      }
    });

    test(
      'WebDavSyncTransport maps HEAD 500 to SyncStatus.error and HEAD missing ETag to SyncStatus.conflict without PUT',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('pp_wd_transport_weak_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final localFile = File('${tempDir.path}/p.portfolio')..writeAsBytesSync(payload);
        final entry = PortfolioFileEntry(
          id: 'e1',
          name: 'p',
          localPath: localFile.path,
          format: PortfolioFileFormat.zip,
          lastModifiedLocal: DateTime(2026),
          webdavHref: '/dav/p.portfolio',
          webdavEtag: 'W/"v1"',
        );
        final vault = _InMemoryWebDavVault(creds: (baseUrl, 'u', 'p'));

        // Case 1: HEAD 500 -> SyncStatus.error, 0 PUTs
        int putCount = 0;
        final svc500 = WebDavSyncService(
          httpClient: MockClient.streaming((req, _) async {
            if (req.method == 'HEAD') return http.StreamedResponse(const Stream.empty(), 500);
            if (req.method == 'PUT') putCount++;
            return http.StreamedResponse(const Stream.empty(), 204);
          }),
        );
        addTearDown(svc500.close);
        final res500 = await WebDavSyncTransport(svc500, vault).syncEntry(
          entry,
          localBytes: payload,
        );
        expect(res500.status, SyncStatus.error);
        expect(putCount, 0);

        // Case 2: HEAD 200 without ETag -> SyncStatus.conflict, 0 PUTs
        final svcNoEtag = WebDavSyncService(
          httpClient: MockClient.streaming((req, _) async {
            if (req.method == 'HEAD') return http.StreamedResponse(const Stream.empty(), 200);
            if (req.method == 'PUT') putCount++;
            return http.StreamedResponse(const Stream.empty(), 204);
          }),
        );
        addTearDown(svcNoEtag.close);
        final resNoEtag = await WebDavSyncTransport(svcNoEtag, vault).syncEntry(
          entry,
          localBytes: payload,
        );
        expect(resNoEtag.status, SyncStatus.conflict);
        expect(putCount, 0);
      },
    );

    test(
      'Weak ETag matching strong HEAD ETag upgrades PUT with If-Match, and post-PUT HEAD failure stays best-effort',
      () async {
        int headCount = 0;
        String? putIfMatch;
        final mockHttp = MockClient.streaming((req, _) async {
          if (req.method == 'HEAD') {
            headCount++;
            if (headCount == 1) {
              // Preflight HEAD returns strong ETag equivalent to W/"v1"
              return http.StreamedResponse(
                const Stream.empty(),
                200,
                headers: {'etag': '"v1"'},
              );
            }
            // Post-PUT HEAD fails transiently -> upload must still succeed with null ETag!
            return http.StreamedResponse(const Stream.empty(), 503);
          }
          if (req.method == 'PUT') {
            putIfMatch = req.headers['If-Match'];
            return http.StreamedResponse(const Stream.empty(), 204);
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final svc = WebDavSyncService(httpClient: mockHttp);
        addTearDown(svc.close);

        final returnedEtag = await svc.uploadFile(
          baseUrl: baseUrl,
          fileName: fileName,
          bytes: payload,
          username: 'u',
          password: 'p',
          expectedEtag: 'W/"v1"',
        );
        expect(putIfMatch, '"v1"');
        expect(headCount, 2);
        expect(returnedEtag, isNull);
      },
    );

    test(
      'Weak ETag matching weak HEAD ETag uploads without If-Match, while mismatched weak HEAD ETag conflicts with 0 PUTs',
      () async {
        String remoteEtag = 'W/"v1"';
        int putCount = 0;
        bool sawIfMatch = false;
        final mockHttp = MockClient.streaming((req, _) async {
          if (req.method == 'HEAD') {
            return http.StreamedResponse(
              const Stream.empty(),
              200,
              headers: {'etag': remoteEtag},
            );
          }
          if (req.method == 'PUT') {
            putCount++;
            sawIfMatch = req.headers.containsKey('If-Match');
            remoteEtag = 'W/"v2"';
            return http.StreamedResponse(
              const Stream.empty(),
              204,
              headers: {'etag': remoteEtag},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final svc = WebDavSyncService(httpClient: mockHttp);
        addTearDown(svc.close);

        final nextEtag = await svc.uploadFile(
          baseUrl: baseUrl,
          fileName: fileName,
          bytes: payload,
          username: 'u',
          password: 'p',
          expectedEtag: 'W/"v1"',
        );
        expect(nextEtag, 'W/"v2"');
        expect(putCount, 1);
        expect(sawIfMatch, isFalse);

        // Remote is now W/"v2", so uploading with stale W/"v1" MUST fail with conflict and 0 extra PUTs.
        await expectLater(
          svc.uploadFile(
            baseUrl: baseUrl,
            fileName: fileName,
            bytes: payload,
            username: 'u',
            password: 'p',
            expectedEtag: 'W/"v1"',
          ),
          throwsA(isA<WebDavConflictException>()),
        );
        expect(putCount, 1);
      },
    );
  });
}
