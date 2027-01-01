import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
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

class _TestWebDavVault extends SecureVaultService {
  final (String, String, String)? creds;

  _TestWebDavVault({this.creds});

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => creds;

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => null;

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {}

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {}
}

Uint8List _encodePortfolio(String accountName) {
  final client = PortfolioClient(
    baseCurrency: 'EUR',
    accounts: [Account(uuid: 'acc-1', name: accountName, currencyCode: 'EUR')],
  );
  return PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
}

void main() {
  group('PR2 WebDAV Security: _resolveFileUri userInfo & base-path containment', () {
    test('rejects embedded userInfo in baseUrl and in fileHrefOrName', () async {
      int requestsSent = 0;
      final mockHttp = MockClient.streaming((req, _) async {
        requestsSent++;
        return http.StreamedResponse(
          Stream.value([1, 2, 3]),
          200,
          headers: {'etag': '"ok"'},
        );
      });
      final svc = WebDavSyncService(httpClient: mockHttp);
      addTearDown(svc.close);

      // Embedded userInfo in baseUrl
      await expectLater(
        svc.listPortfolioFiles(
          baseUrl: 'https://alice:secret@cloud.example.com/dav/',
          username: 'alice',
          password: 'secret',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        svc.downloadFile(
          baseUrl: 'https://alice:secret@cloud.example.com/dav/',
          fileHrefOrName: 'p.portfolio',
          username: 'alice',
          password: 'secret',
        ),
        throwsA(isA<FormatException>()),
      );

      // Embedded userInfo in absolute or scheme-relative href
      for (final badHref in [
        'https://evil:pass@cloud.example.com/dav/p.portfolio',
        'https://evil@cloud.example.com/dav/p.portfolio',
        '//evil:pass@cloud.example.com/dav/p.portfolio',
      ]) {
        await expectLater(
          svc.downloadFile(
            baseUrl: 'https://cloud.example.com/dav/',
            fileHrefOrName: badHref,
            username: 'alice',
            password: 'secret',
          ),
          throwsA(isA<FormatException>()),
          reason: 'Expected userInfo href "$badHref" to be rejected',
        );
      }
      expect(requestsSent, 0);
    });

    test('enforces base-path containment and blocks .. / sibling / encoded traversal', () async {
      int requestsSent = 0;
      final mockHttp = MockClient.streaming((req, _) async {
        requestsSent++;
        return http.StreamedResponse(
          Stream.value([1, 2, 3]),
          200,
          headers: {'etag': '"ok"'},
        );
      });
      final svc = WebDavSyncService(httpClient: mockHttp);
      addTearDown(svc.close);

      const baseUrl = 'https://cloud.example.com/remote.php/dav/files/alice/Finance/';

      final blockedHrefs = [
        '../secret.portfolio',
        'sub/../../secret.portfolio',
        '/remote.php/dav/files/alice/other.portfolio',
        '/remote.php/dav/files/alice/Finance-evil/p.portfolio',
        '/remote.php/dav/files/alice/Finance/%2e%2e/secret.portfolio',
        '/remote.php/dav/files/alice/Finance/..%2fsecret.portfolio',
        '/remote.php/dav/files/alice/Finance/sub%5c..%5csecret.portfolio',
        '/remote.php/dav/files/alice/Finance/',
        '/remote.php/dav/files/alice/Finance/p.portfolio?smuggle=1',
        '/remote.php/dav/files/alice/Finance/p.portfolio#frag',
        '/other/p.portfolio',
      ];

      for (final bad in blockedHrefs) {
        await expectLater(
          svc.downloadFile(
            baseUrl: baseUrl,
            fileHrefOrName: bad,
            username: 'alice',
            password: 'secret',
          ),
          throwsA(isA<FormatException>()),
          reason: 'Expected traversal href "$bad" to be rejected',
        );
      }
      expect(requestsSent, 0);

      // Valid paths strictly within baseUrl succeed
      final (bytes1, _) = await svc.downloadFile(
        baseUrl: baseUrl,
        fileHrefOrName: 'sub/my.portfolio',
        username: 'alice',
        password: 'secret',
      );
      expect(bytes1, [1, 2, 3]);
      final (bytes2, _) = await svc.downloadFile(
        baseUrl: baseUrl,
        fileHrefOrName: '/remote.php/dav/files/alice/Finance/nested/file%20name.portfolio',
        username: 'alice',
        password: 'secret',
      );
      expect(bytes2, [1, 2, 3]);
      // Slashes in portfolio display names are sanitized by normalizeRemoteFileName
      final normalizedSlashName = WebDavSyncService.normalizeRemoteFileName(
        '60/40 ETF',
        extension: '.portfolio',
      );
      expect(normalizedSlashName, '60_40%20ETF.portfolio');
      final (bytes3, _) = await svc.downloadFile(
        baseUrl: baseUrl,
        fileHrefOrName: normalizedSlashName,
        username: 'alice',
        password: 'secret',
      );
      expect(bytes3, [1, 2, 3]);
      expect(requestsSent, 3);
    });
  });

  group('PR2 WebDAV PROPFIND XML parsing', () {
    test('ignores 404 propstats and reads properties from 200 propstats only', () async {
      const propfindXml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/good.portfolio</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag/>
        <D:getcontentlength/>
        <D:resourcetype><D:collection/></D:resourcetype>
      </D:prop>
      <D:status>HTTP/1.1 404 Not Found</D:status>
    </D:propstat>
    <D:propstat>
      <D:prop>
        <D:getetag>"real-etag-200"</D:getetag>
        <D:getcontentlength>4096</D:getcontentlength>
        <D:resourcetype/>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/no_etag.xml</D:href>
    <D:propstat>
      <D:prop>
        <D:resourcetype/>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
    <D:propstat>
      <D:prop>
        <D:getetag/>
        <D:getcontentlength/>
      </D:prop>
      <D:status>HTTP/1.1 404 Not Found</D:status>
    </D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/all_404.portfolio</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag/>
      </D:prop>
      <D:status>HTTP/1.1 404 Not Found</D:status>
    </D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/smuggled?x=/.portfolio</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag>"smuggled"</D:getetag>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
</D:multistatus>''';

      final mockHttp = MockClient.streaming((req, _) async {
        return http.StreamedResponse(Stream.value(utf8.encode(propfindXml)), 207);
      });
      final svc = WebDavSyncService(httpClient: mockHttp);
      addTearDown(svc.close);

      final files = await svc.listPortfolioFiles(
        baseUrl: 'https://cloud.example.com/dav/',
        username: 'u',
        password: 'p',
      );
      expect(files, hasLength(2));
      expect(files[0].name, 'good.portfolio');
      expect(files[0].etag, '"real-etag-200"');
      expect(files[0].sizeBytes, 4096);

      expect(files[1].name, 'no_etag.xml');
      expect(files[1].etag, isNull);
      expect(files[1].sizeBytes, isNull);
    });

    test('handles literal % characters in remote filenames without crashing', () async {
      const propfindXml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/100%_equity.portfolio</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag>"e1"</D:getetag>
        <D:getcontentlength>10</D:getcontentlength>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/My%20100%_fund.xml</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag>"e2"</D:getetag>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/encoded%25sign.portfolio</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag>"e3"</D:getetag>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
</D:multistatus>''';

      final mockHttp = MockClient.streaming((req, _) async {
        return http.StreamedResponse(Stream.value(utf8.encode(propfindXml)), 207);
      });
      final svc = WebDavSyncService(httpClient: mockHttp);
      addTearDown(svc.close);

      final files = await svc.listPortfolioFiles(
        baseUrl: 'https://cloud.example.com/dav/',
        username: 'u',
        password: 'p',
      );
      expect(files, hasLength(3));
      expect(files[0].name, '100%_equity.portfolio');
      expect(files[1].name, 'My 100%_fund.xml');
      expect(files[2].name, 'encoded%sign.portfolio');
    });
  });

  group('PR2 WebDAV upload/download timeouts', () {
    test('computeUploadTimeout scales above 25s for multi-MB payloads and stays bounded', () {
      final small = WebDavSyncService.computeUploadTimeout(1024);
      final medium = WebDavSyncService.computeUploadTimeout(20 * 1024 * 1024);
      final large = WebDavSyncService.computeUploadTimeout(100 * 1024 * 1024);

      expect(small, greaterThanOrEqualTo(const Duration(seconds: 30)));
      expect(medium, greaterThan(const Duration(seconds: 60)));
      expect(large, greaterThanOrEqualTo(medium));
      expect(large, lessThanOrEqualTo(WebDavSyncService.defaultTotalTransferTimeout));
    });

    test('uploadFile honors configured totalTransferTimeout instead of hardcoded 25s', () async {
      final mockHttp = MockClient.streaming((req, _) async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        return http.StreamedResponse(const Stream.empty(), 204);
      });
      final svc = WebDavSyncService(
        httpClient: mockHttp,
        totalTransferTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(svc.close);

      await expectLater(
        svc.uploadFile(
          baseUrl: 'https://cloud.example.com/dav/',
          fileName: 'p.portfolio',
          bytes: Uint8List.fromList([1, 2, 3]),
          username: 'u',
          password: 'p',
          forceOverwrite: true,
        ),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('PR2 WebDAV weak-ETag / missing-ETag state transitions', () {
    test(
      'does NOT resurrect remotely deleted WebDAV file when webdavEtag is null and webdavLastSyncedMd5 exists',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('pp_wd_no_resurrect_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final v1Bytes = _encodePortfolio('V1 Synced');
        final v2Bytes = _encodePortfolio('V2 Local Edit');
        final v1Md5 = md5.convert(v1Bytes).toString();
        final v2Md5 = md5.convert(v2Bytes).toString();

        final localFile = File('${tempDir.path}/p.portfolio')..writeAsBytesSync(v1Bytes);
        final vault = _TestWebDavVault(creds: ('https://cloud.example.com/dav/', 'u', 'p'));

        int putCount = 0;
        final mockHttp = MockClient.streaming((req, bodyStream) async {
          if (req.method == 'HEAD') {
            return http.StreamedResponse(const Stream.empty(), 404);
          }
          if (req.method == 'PUT') {
            await bodyStream.toBytes();
            putCount++;
            return http.StreamedResponse(
              const Stream.empty(),
              201,
              headers: {'etag': '"resurrected"'},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);
        final transport = WebDavSyncTransport(webDav, vault);

        final entry = PortfolioFileEntry(
          id: 'e1',
          name: 'p',
          localPath: localFile.path,
          format: PortfolioFileFormat.zip,
          lastModifiedLocal: DateTime.utc(2026, 6, 1),
          webdavHref: '/dav/p.portfolio',
          webdavEtag: null,
          localMd5: v1Md5,
          webdavLastSyncedMd5: v1Md5,
        );

        // Case 1: local unchanged, remote deleted (404) -> MUST conflict, 0 PUTs!
        final resUnchanged = await transport.syncEntry(entry, localBytes: v1Bytes, localMd5: v1Md5);
        expect(resUnchanged.status, SyncStatus.conflict);
        expect(putCount, 0);

        // Case 2: local edited, remote deleted (404) -> MUST conflict, 0 PUTs!
        final resChanged = await transport.syncEntry(entry, localBytes: v2Bytes, localMd5: v2Md5);
        expect(resChanged.status, SyncStatus.conflict);
        expect(putCount, 0);

        // Case 3: explicit forceOverwriteRemote -> allowed to push
        final resForced = await transport.syncEntry(
          entry,
          localBytes: v2Bytes,
          localMd5: v2Md5,
          forceOverwriteRemote: true,
        );
        expect(resForced.status, SyncStatus.uploaded);
        expect(putCount, 1);
      },
    );

    test(
      'transient post-PUT fetchEtag failure reconciles cleanly on subsequent local edit + sync without permanent conflict',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_wd_etag_reconcile_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final v0Bytes = _encodePortfolio('V0');
        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        await repo.importBytes(
          displayName: 'Reconcile',
          bytes: v0Bytes,
          webdavHref: '/dav/Reconcile.portfolio',
          webdavEtag: '"etag-v0"',
        );

        Uint8List serverBytes = v0Bytes;
        String serverEtag = '"etag-v0"';
        bool failNextHead = true;
        int putCount = 0;
        String? lastPutIfMatch;

        final mockHttp = MockClient.streaming((req, bodyStream) async {
          if (req.method == 'HEAD') {
            if (failNextHead) {
              failNextHead = false;
              return http.StreamedResponse(const Stream.empty(), 503);
            }
            return http.StreamedResponse(
              const Stream.empty(),
              200,
              headers: {'etag': serverEtag},
            );
          }
          if (req.method == 'GET') {
            return http.StreamedResponse(
              Stream.value(serverBytes),
              200,
              headers: {'etag': serverEtag},
            );
          }
          if (req.method == 'PUT') {
            putCount++;
            lastPutIfMatch = req.headers['If-Match'];
            if (lastPutIfMatch != null && lastPutIfMatch != serverEtag) {
              return http.StreamedResponse(const Stream.empty(), 412);
            }
            serverBytes = await bodyStream.toBytes();
            serverEtag = '"etag-v$putCount"';
            if (putCount == 1) {
              // First PUT omits ETag, triggering post-PUT HEAD which transiently fails with 503
              return http.StreamedResponse(const Stream.empty(), 204);
            }
            return http.StreamedResponse(
              const Stream.empty(),
              204,
              headers: {'etag': serverEtag},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });

        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);
        final vault = _TestWebDavVault(creds: ('https://cloud.example.com/dav/', 'u', 'p'));
        final ctrl = PortfolioController(storage: repo, vault: vault, autoInit: false);
        addTearDown(ctrl.dispose);
        final crud = PortfolioCrudService(ctrl.mutateClient);
        final sync = SyncCoordinator(controller: ctrl, webDav: webDav);
        await ctrl.initialize();

        // 1. Local edit V1 -> sync #1 uploads V1 (204 without ETag + transient 503 HEAD)
        await crud.saveAccount(uuid: 'acc-1', name: 'V1', currencyCode: 'EUR');
        final res1 = await sync.syncWithWebDav();
        expect(res1.status, SyncStatus.uploaded);
        expect(putCount, 1);

        // 2. Local edit V2 -> sync #2 MUST reconcile cleanly (verify remote matches baseline V1,
        //    recover "etag-v1", send If-Match: "etag-v1", upload V2 -> "etag-v2")!
        await crud.saveAccount(uuid: 'acc-1', name: 'V2', currencyCode: 'EUR');
        final res2 = await sync.syncWithWebDav();
        expect(res2.status, SyncStatus.uploaded);
        expect(putCount, 2);
        expect(lastPutIfMatch, '"etag-v1"');
        expect(ctrl.currentState.activeEntry!.webdavEtag, '"etag-v2"');

        // 3. Verify safety: if remote DOES change while webdavEtag is null, sync MUST conflict (0 PUTs)
        await repo.updateEntryMetadata(
          ctrl.currentState.activeEntry!.id,
          (e) => e.copyWith(clearWebdavEtag: true),
        );
        await ctrl.initialize();
        serverBytes = _encodePortfolio('V3 Concurrent Other Device');
        serverEtag = '"etag-other"';
        await crud.saveAccount(uuid: 'acc-1', name: 'V3 Local', currencyCode: 'EUR');
        final res3 = await sync.syncWithWebDav();
        expect(res3.status, SyncStatus.conflict);
        expect(putCount, 2);
      },
    );
  });
}
