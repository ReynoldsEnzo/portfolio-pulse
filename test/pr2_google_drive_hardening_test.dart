import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';

class _TestDriveTransport implements GoogleDriveTransport {
  final DriveApiSession Function() _factory;

  _TestDriveTransport(this._factory);

  @override
  DriveAccount? get currentUser =>
      const DriveAccount(email: 'tester@example.com', displayName: 'Tester');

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
  Future<DriveApiSession?> openSession() async => _factory();
}

void main() {
  group('PR2 Google Drive 401 token refresh & single retry', () {
    test('invalidates cached token on HTTP 401 and retries once with fresh token', () async {
      final seenAuth = <String?>[];
      int refreshCalls = 0;

      final mockHttp = MockClient.streaming((req, bodyStream) async {
        await bodyStream.toBytes();
        seenAuth.add(req.headers['Authorization']);
        if (seenAuth.length == 1) {
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"error":{"code":401,"message":"Invalid Credentials"}}')),
            401,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'f-401',
                'name': 'main.portfolio',
                'md5Checksum': 'abc',
                'trashed': false,
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json', 'etag': '"e1"'},
        );
      });

      final session = GoogleDriveTransport.createSessionForClient(
        mockHttp,
        initialAuthHeaders: {
          'Authorization': 'Bearer expired-token',
          'X-Goog-AuthUser': '0',
        },
        onRefreshAuthHeaders: () async {
          refreshCalls++;
          return {
            'Authorization': 'Bearer fresh-token',
            'X-Goog-AuthUser': '0',
          };
        },
      );
      addTearDown(session.close);

      final meta = await session.getFileMetadata('f-401');
      expect(meta.id, 'f-401');
      expect(refreshCalls, 1);
      expect(seenAuth, ['Bearer expired-token', 'Bearer fresh-token']);
    });

    test('retries at most once on persistent HTTP 401 and then fails without looping', () async {
      int attempts = 0;
      int refreshCalls = 0;

      final mockHttp = MockClient.streaming((req, bodyStream) async {
        await bodyStream.toBytes();
        attempts++;
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"error":{"code":401,"message":"Unauthorized"}}')),
          401,
          headers: {'content-type': 'application/json'},
        );
      });

      final session = GoogleDriveTransport.createSessionForClient(
        mockHttp,
        initialAuthHeaders: {'Authorization': 'Bearer expired-1'},
        onRefreshAuthHeaders: () async {
          refreshCalls++;
          return {'Authorization': 'Bearer still-bad-2'};
        },
      );
      addTearDown(session.close);

      await expectLater(
        session.getFileMetadata('f-401-persist'),
        throwsA(isA<Object>()),
      );
      expect(refreshCalls, 1);
      expect(attempts, 2);
    });
  }, skip: !kGoogleDriveSupportedBuild ? 'Disabled in FOSS builds' : false);

  group('PR2 Google Drive redirect pinning & cross-origin credential protection', () {
    test('blocks redirects to non-googleapis.com origins and HTTP downgrades', () async {
      for (final evilLocation in [
        'https://evil.example.com/steal',
        'https://googleapis.com.evil.com/steal',
        'https://evil-googleapis.com/steal',
        'https://.googleapis.com/drive/v3/files/f1',
        'https://www.googleapis.com:8443/drive/v3/files/f1',
        'http://www.googleapis.com/drive/v3/files/f1',
        'https://user:pass@www.googleapis.com/drive/v3/files/f1',
      ]) {
        final visitedHosts = <String>[];
        final mockHttp = MockClient.streaming((req, bodyStream) async {
          await bodyStream.toBytes();
          visitedHosts.add(req.url.host);
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': evilLocation},
          );
        });

        final session = GoogleDriveTransport.createSessionForClient(
          mockHttp,
          initialAuthHeaders: {
            'Authorization': 'Bearer secret-token',
            'X-Goog-AuthUser': '0',
          },
        );
        addTearDown(session.close);

        await expectLater(
          session.getFileMetadata('f1'),
          throwsA(isA<FormatException>()),
          reason: 'Redirect to $evilLocation must be blocked',
        );
        expect(visitedHosts, ['www.googleapis.com']);
      }
    });

    test('strips Authorization and X-Goog-AuthUser on cross-origin *.googleapis.com redirect, keeps on same-origin',
        () async {
      final capturedRequests = <http.BaseRequest>[];
      int step = 0;

      final mockHttp = MockClient.streaming((req, bodyStream) async {
        await bodyStream.toBytes();
        capturedRequests.add(req);
        step++;
        if (step == 1) {
          // Same-origin redirect on www.googleapis.com
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': 'https://www.googleapis.com/drive/v3/files/f1?alt=json'},
          );
        }
        if (step == 2) {
          // Cross-origin redirect within *.googleapis.com
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': 'https://content.googleapis.com/drive/v3/files/f1'},
          );
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(jsonEncode({'id': 'f1', 'name': 'p.portfolio', 'trashed': false})),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final session = GoogleDriveTransport.createSessionForClient(
        mockHttp,
        initialAuthHeaders: {
          'Authorization': 'Bearer secret-token',
          'X-Goog-AuthUser': '1',
        },
      );
      addTearDown(session.close);

      final meta = await session.getFileMetadata('f1');
      expect(meta.id, 'f1');
      expect(capturedRequests, hasLength(3));

      // Hop 1 (initial) and Hop 2 (same-origin) carry auth headers
      expect(capturedRequests[0].headers['Authorization'], 'Bearer secret-token');
      expect(capturedRequests[0].headers['X-Goog-AuthUser'], '1');
      expect(capturedRequests[1].headers['Authorization'], 'Bearer secret-token');
      expect(capturedRequests[1].headers['X-Goog-AuthUser'], '1');

      // Hop 3 (cross-origin content.googleapis.com) MUST NOT leak Authorization or X-Goog-AuthUser!
      expect(capturedRequests[2].url.host, 'content.googleapis.com');
      expect(
        capturedRequests[2].headers.keys.map((k) => k.toLowerCase()),
        isNot(anyElement(anyOf('authorization', 'x-goog-authuser'))),
      );
    });
  }, skip: !kGoogleDriveSupportedBuild ? 'Disabled in FOSS builds' : false);

  group('PR2 Google Drive signOut() vs concurrent openSession() serialization', () {
    test('signOut during in-flight openSession prevents sign-in from undoing signOut', () async {
      final silentSignInStarted = Completer<void>();
      final completeSilentSignIn = Completer<DriveAccount?>();
      int signOutCalls = 0;

      final transport = GoogleDriveTransport.createForTesting(
        signInSilentlyHandler: () async {
          if (!silentSignInStarted.isCompleted) silentSignInStarted.complete();
          return completeSilentSignIn.future;
        },
        signInHandler: () async =>
            const DriveAccount(email: 'user@example.com', displayName: 'User'),
        signOutHandler: () async {
          signOutCalls++;
        },
        authHeadersHandler: () async => {'Authorization': 'Bearer tok'},
        clearAuthCacheHandler: () async {},
      );

      final openFuture = transport.openSession();
      await silentSignInStarted.future;

      // User triggers signOut while silent sign-in inside openSession is still in flight
      final signOutFuture = transport.signOut();

      // Now the stale silent sign-in resolves with an account
      completeSilentSignIn.complete(
        const DriveAccount(email: 'user@example.com', displayName: 'User'),
      );

      final session = await openFuture;
      await signOutFuture;

      expect(session, isNull);
      expect(transport.isSignedIn, isFalse);
      expect(transport.currentUser, isNull);
      expect(signOutCalls, greaterThanOrEqualTo(1));
    });
  }, skip: !kGoogleDriveSupportedBuild ? 'Disabled in FOSS builds' : false);

  group('PR2 Google Drive trashed files, strict extension filtering, and XML upload preservation', () {
    test('getFileMetadata requests trashed field and treats trashed files as deleted/missing',
        () async {
      String? requestedFields;
      final mockHttp = MockClient.streaming((req, _) async {
        requestedFields = req.url.queryParameters['fields'];
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'f-trashed',
                'name': 'deleted.portfolio',
                'md5Checksum': 'deadbeef',
                'trashed': true,
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final session = GoogleDriveTransport.createSessionForClient(mockHttp);
      addTearDown(session.close);

      await expectLater(
        session.getFileMetadata('f-trashed'),
        throwsA(isA<DriveFileNotFoundException>()),
      );
      expect(requestedFields, isNotNull);
      expect(requestedFields, contains('trashed'));
    });

    test('listPortfolioFiles filters strictly by case-insensitive .endsWith(.portfolio/.xml)',
        () async {
      final mockHttp = MockClient.streaming((req, _) async {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'files': [
                  {'id': '1', 'name': 'Main.portfolio'},
                  {'id': '2', 'name': 'Legacy.XML'},
                  {'id': '3', 'name': 'notes.xml.txt'},
                  {'id': '4', 'name': 'backup.portfolio.bak'},
                  {'id': '5', 'name': 'archive.portfolio.zip'},
                  {'id': '6', 'name': 'my.xml_copy'},
                  {'id': '7', 'name': 'UPPER.PORTFOLIO'},
                ],
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final session = GoogleDriveTransport.createSessionForClient(mockHttp);
      addTearDown(session.close);

      final files = await session.listPortfolioFiles();
      expect(files.map((f) => f.name).toList(), [
        'Main.portfolio',
        'Legacy.XML',
        'UPPER.PORTFOLIO',
      ]);
    });

    test('preserves .xml extension when uploading an unlinked XML portfolio', () async {
      String? uploadedFileName;
      final xmlBytes = Uint8List.fromList(utf8.encode('<client/>'));
      final xmlMd5 = md5.convert(xmlBytes).toString();

      final mockHttp = MockClient.streaming((req, bodyStream) async {
        final rawBody = utf8.decode(await bodyStream.toBytes(), allowMalformed: true);
        final match = RegExp(r'"name"\s*:\s*"([^"]+)"').firstMatch(rawBody);
        uploadedFileName = match?.group(1);
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'new-xml-id',
                'name': uploadedFileName ?? 'unknown',
                'md5Checksum': xmlMd5,
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = GoogleDriveSyncService(
        transport: _TestDriveTransport(
          () => GoogleDriveTransport.createSessionForClient(mockHttp),
        ),
      );

      final entry = PortfolioFileEntry(
        id: 'xml-1',
        name: 'My Desktop Portfolio',
        localPath: '/tmp/unused.xml',
        format: PortfolioFileFormat.xml,
        lastModifiedLocal: DateTime.utc(2026, 6, 1),
      );

      final res = await service.syncEntry(
        entry,
        localMd5: xmlMd5,
        localBytes: xmlBytes,
      );
      expect(res.status, SyncStatus.uploaded);
      expect(uploadedFileName, 'My Desktop Portfolio.xml');
      expect(res.remoteInfo?.name, 'My Desktop Portfolio.xml');
    });
  }, skip: !kGoogleDriveSupportedBuild ? 'Disabled in FOSS builds' : false);
}
