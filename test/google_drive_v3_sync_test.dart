import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';

class _ClientBackedDriveTransport implements GoogleDriveTransport {
  final DriveApiSession Function() _factory;

  _ClientBackedDriveTransport(this._factory);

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
  group('Google Drive v3 downloadFile integrity & representation handling', () {
    test('succeeds without If-Match on ?alt=media when metadata and media ETags differ or media omits ETag', () async {
      final bytes = Uint8List.fromList(utf8.encode('real-drive-portfolio-payload'));
      final checksum = md5.convert(bytes).toString();
      int mediaCalls = 0;
      bool sawIfMatchOnMedia = false;
      String? mediaEtag = '"completely-different-media-etag"';

      final mockHttp = MockClient.streaming((req, _) async {
        final isMedia = req.url.queryParameters['alt'] == 'media';
        if (req.method == 'GET' && !isMedia) {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'file-1',
                  'name': 'main.portfolio',
                  'md5Checksum': checksum,
                  'modifiedTime': '2026-06-01T10:00:00.000Z',
                  'size': '${bytes.length}',
                  'version': '7',
                }),
              ),
            ),
            200,
            headers: {
              'content-type': 'application/json',
              'etag': 'W/"metadata-projection-etag"',
            },
          );
        }
        if (req.method == 'GET' && isMedia) {
          mediaCalls++;
          if (req.headers.keys.any((k) => k.toLowerCase() == 'if-match')) {
            sawIfMatchOnMedia = true;
          }
          return http.StreamedResponse(
            Stream.value(bytes),
            200,
            headers: {
              'content-type': 'application/octet-stream',
              'etag': ?mediaEtag,
            },
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final session = GoogleDriveTransport.createSessionForClient(mockHttp);
      addTearDown(session.close);

      // Case 1: Weak metadata ETag vs distinct strong media ETag
      final (summary1, dl1) = await session.downloadFile('file-1');
      expect(mediaCalls, 1);
      expect(sawIfMatchOnMedia, isFalse);
      expect(dl1, equals(bytes));
      expect(summary1.md5Checksum, checksum);
      expect(summary1.etag, 'W/"metadata-projection-etag"');
      expect(summary1.version, '7');

      // Case 2: Media route omits ETag completely
      mediaEtag = null;
      final (summary2, dl2) = await session.downloadFile('file-1');
      expect(mediaCalls, 2);
      expect(sawIfMatchOnMedia, isFalse);
      expect(dl2, equals(bytes));
      expect(summary2.etag, 'W/"metadata-projection-etag"');
    });

    test('retries on MD5 skew and throws DrivePreconditionFailedException if skew persists', () async {
      final bytesV1 = Uint8List.fromList(utf8.encode('payload-v1'));
      final bytesV2 = Uint8List.fromList(utf8.encode('payload-v2'));
      final md5V1 = md5.convert(bytesV1).toString();
      final md5V2 = md5.convert(bytesV2).toString();

      int mediaCalls = 0;
      bool alwaysSkew = false;

      final mockHttp = MockClient.streaming((req, _) async {
        final isMedia = req.url.queryParameters['alt'] == 'media';
        if (req.method == 'GET' && !isMedia) {
          final useV2 = !alwaysSkew && mediaCalls >= 1;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'file-skew',
                  'name': 'skew.portfolio',
                  'md5Checksum': useV2 ? md5V2 : md5V1,
                  'modifiedTime': '2026-06-01T10:00:00.000Z',
                  'size': '${(useV2 ? bytesV2 : bytesV1).length}',
                  'version': useV2 ? '2' : '1',
                }),
              ),
            ),
            200,
            headers: {'content-type': 'application/json', 'etag': 'W/"v1"'},
          );
        }
        if (req.method == 'GET' && isMedia) {
          mediaCalls++;
          return http.StreamedResponse(
            Stream.value(bytesV2),
            200,
            headers: {'content-type': 'application/octet-stream'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final session = GoogleDriveTransport.createSessionForClient(mockHttp);
      addTearDown(session.close);

      // Attempt 1 sees MD5 skew (meta v1 vs bytes v2), attempt 2 converges on v2.
      final (summary, downloaded) = await session.downloadFile('file-skew');
      expect(mediaCalls, 2);
      expect(downloaded, equals(bytesV2));
      expect(summary.md5Checksum, md5V2);

      // Persistent skew across all 3 attempts fails closed with DrivePreconditionFailedException.
      alwaysSkew = true;
      mediaCalls = 0;
      await expectLater(
        session.downloadFile('file-skew'),
        throwsA(isA<DrivePreconditionFailedException>()),
      );
      expect(mediaCalls, 3);
    });

    test('falls back to post-download metadata check when md5Checksum is absent', () async {
      final bytes = Uint8List.fromList(utf8.encode('no-md5-payload'));
      int metaCalls = 0;

      final mockHttp = MockClient.streaming((req, _) async {
        final isMedia = req.url.queryParameters['alt'] == 'media';
        if (req.method == 'GET' && !isMedia) {
          metaCalls++;
          // Attempt 1: pre-meta version=1, post-meta version=2 (concurrent change!)
          // Attempt 2: pre-meta version=2, post-meta version=2 (stable!)
          final version = metaCalls == 1 ? '1' : '2';
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'file-nomd5',
                  'name': 'nomd5.portfolio',
                  'modifiedTime': '2026-06-01T10:00:00.000Z',
                  'size': '${bytes.length}',
                  'version': version,
                }),
              ),
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.method == 'GET' && isMedia) {
          return http.StreamedResponse(
            Stream.value(bytes),
            200,
            headers: {'content-type': 'application/octet-stream'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final session = GoogleDriveTransport.createSessionForClient(mockHttp);
      addTearDown(session.close);

      final (summary, downloaded) = await session.downloadFile('file-nomd5');
      expect(metaCalls, 4); // attempt 1 pre+post (skew), attempt 2 pre+post (match)
      expect(downloaded, equals(bytes));
      expect(summary.version, '2');
    });
  }, skip: !kGoogleDriveSupportedBuild ? 'Google Drive transport is disabled in FOSS builds' : false);

  group('Google Drive v3 updateExistingFile strong & weak ETag preconditions', () {
    test('enforces strong If-Match directly and uses preflight verification for weak/omitted ETags', () async {
      final bytes = Uint8List.fromList(utf8.encode('updated-bytes'));
      final md5V1 = md5.convert(utf8.encode('v1')).toString();
      final md5V2 = md5.convert(utf8.encode('v2')).toString();

      String remoteMetaEtag = 'W/"weak-v1"';
      String remoteMd5 = md5V1;
      String remoteVersion = '1';
      int metaGets = 0;
      int patchCalls = 0;
      String? lastPatchIfMatch;
      bool force412 = false;

      final mockHttp = MockClient.streaming((req, _) async {
        if (req.method == 'GET') {
          metaGets++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'file-up',
                  'name': 'up.portfolio',
                  'md5Checksum': remoteMd5,
                  'version': remoteVersion,
                }),
              ),
            ),
            200,
            headers: {
              'content-type': 'application/json',
              if (remoteMetaEtag.isNotEmpty) 'etag': remoteMetaEtag,
            },
          );
        }
        if (req.method == 'PATCH') {
          patchCalls++;
          lastPatchIfMatch = req.headers['If-Match'];
          if (lastPatchIfMatch?.startsWith('W/') == true || force412) {
            return http.StreamedResponse(
              Stream.value(utf8.encode('{"error":{"code":412,"message":"Precondition Failed"}}')),
              412,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'file-up',
                  'name': 'up.portfolio',
                  'md5Checksum': md5.convert(bytes).toString(),
                  'version': '9',
                }),
              ),
            ),
            200,
            headers: {'content-type': 'application/json', 'etag': '"strong-new"'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final session = GoogleDriveTransport.createSessionForClient(mockHttp);
      addTearDown(session.close);

      // 1. Strong ETag sends If-Match directly (no extra GET), 412 throws DrivePreconditionFailedException
      force412 = true;
      await expectLater(
        session.updateExistingFile('file-up', bytes, ifMatchEtag: '"strong-v1"'),
        throwsA(isA<DrivePreconditionFailedException>()),
      );
      expect(metaGets, 0);
      expect(lastPatchIfMatch, '"strong-v1"');

      // 2. Weak ETag mismatch detected via preflight GET without sending PATCH
      force412 = false;
      remoteMetaEtag = 'W/"weak-v2"';
      final patchesBefore = patchCalls;
      await expectLater(
        session.updateExistingFile(
          'file-up',
          bytes,
          ifMatchEtag: 'W/"weak-v1"',
          expectedMd5: md5V1,
        ),
        throwsA(isA<DrivePreconditionFailedException>()),
      );
      expect(metaGets, 1);
      expect(patchCalls, patchesBefore);

      // 3. Weak ETag unchanged -> preflight passes, PATCH succeeds WITHOUT sending weak If-Match
      lastPatchIfMatch = 'sentinel';
      remoteMetaEtag = 'W/"weak-v2"';
      remoteMd5 = md5V2;
      remoteVersion = '2';
      final resWeakOk = await session.updateExistingFile(
        'file-up',
        bytes,
        ifMatchEtag: 'W/"weak-v2"',
        expectedMd5: md5V2,
        expectedVersion: '2',
      );
      expect(patchCalls, patchesBefore + 1);
      expect(lastPatchIfMatch, isNull);
      expect(resWeakOk.etag, '"strong-new"');

      // 4. Omitted ETag with expectedMd5 mismatch -> preflight catches concurrent change
      remoteMetaEtag = '';
      remoteMd5 = md5V2;
      final patchesBeforeNoEtag = patchCalls;
      await expectLater(
        session.updateExistingFile(
          'file-up',
          bytes,
          ifMatchEtag: null,
          expectedMd5: md5V1,
        ),
        throwsA(isA<DrivePreconditionFailedException>()),
      );
      expect(patchCalls, patchesBeforeNoEtag);
    });
  }, skip: !kGoogleDriveSupportedBuild ? 'Google Drive transport is disabled in FOSS builds' : false);

  group('GoogleDriveSyncService.syncEntry conflict mapping', () {
    test('maps downloadFile DrivePreconditionFailedException to SyncStatus.conflict (not error)', () async {
      final localBytes = Uint8List.fromList(utf8.encode('local-v1'));
      final remoteBytes = Uint8List.fromList(utf8.encode('remote-v2'));
      final skewedBytes = Uint8List.fromList(utf8.encode('skewed-v3'));
      final localMd5 = md5.convert(localBytes).toString();
      final remoteMd5 = md5.convert(remoteBytes).toString();

      final mockHttp = MockClient.streaming((req, _) async {
        if (req.url.queryParameters['alt'] == 'media') {
          return http.StreamedResponse(
            Stream.value(skewedBytes),
            200,
            headers: {'content-type': 'application/octet-stream'},
          );
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'drive-dl-conflict',
                'name': 'p.portfolio',
                'md5Checksum': remoteMd5,
                'modifiedTime': '2026-06-01T10:00:00.000Z',
                'size': '${remoteBytes.length}',
                'version': '2',
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json', 'etag': 'W/"v2"'},
        );
      });

      final service = GoogleDriveSyncService(
        transport: _ClientBackedDriveTransport(
          () => GoogleDriveTransport.createSessionForClient(mockHttp),
        ),
      );
      final entry = PortfolioFileEntry(
        id: 'entry-1',
        name: 'p',
        localPath: '/tmp/unused.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime.utc(2026, 6, 1),
        driveFileId: 'drive-dl-conflict',
        driveLastSyncedMd5: localMd5,
      );

      final result = await service.syncEntry(
        entry,
        localMd5: localMd5,
        localBytes: localBytes,
      );
      expect(result.status, SyncStatus.conflict);
      expect(result.remoteInfo?.id, 'drive-dl-conflict');
      expect(result.remoteInfo?.md5Checksum, remoteMd5);
    });

    test('maps weak-ETag concurrent change during upload to SyncStatus.conflict and allows forceOverwriteRemote', () async {
      final baseBytes = Uint8List.fromList(utf8.encode('base-v1'));
      final localEditedBytes = Uint8List.fromList(utf8.encode('local-v2'));
      final concurrentRemoteBytes = Uint8List.fromList(utf8.encode('remote-v2'));
      final baseMd5 = md5.convert(baseBytes).toString();
      final localEditedMd5 = md5.convert(localEditedBytes).toString();
      final concurrentRemoteMd5 = md5.convert(concurrentRemoteBytes).toString();

      int getCalls = 0;
      int patchCalls = 0;
      final mockHttp = MockClient.streaming((req, _) async {
        if (req.method == 'GET') {
          getCalls++;
          final changed = getCalls >= 2;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'drive-up-weak',
                  'name': 'p.portfolio',
                  'md5Checksum': changed ? concurrentRemoteMd5 : baseMd5,
                  'modifiedTime': '2026-06-01T10:00:00.000Z',
                  'size': '${(changed ? concurrentRemoteBytes : baseBytes).length}',
                  'version': changed ? '2' : '1',
                }),
              ),
            ),
            200,
            headers: {
              'content-type': 'application/json',
              'etag': changed ? 'W/"weak-v2"' : 'W/"weak-v1"',
            },
          );
        }
        if (req.method == 'PATCH') {
          patchCalls++;
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'drive-up-weak',
                  'name': 'p.portfolio',
                  'md5Checksum': localEditedMd5,
                  'version': '3',
                }),
              ),
            ),
            200,
            headers: {'content-type': 'application/json', 'etag': 'W/"weak-v3"'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final service = GoogleDriveSyncService(
        transport: _ClientBackedDriveTransport(
          () => GoogleDriveTransport.createSessionForClient(mockHttp),
        ),
      );
      final entry = PortfolioFileEntry(
        id: 'entry-2',
        name: 'p',
        localPath: '/tmp/unused.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime.utc(2026, 6, 1),
        driveFileId: 'drive-up-weak',
        driveLastSyncedMd5: baseMd5,
      );

      // Normal sync detects concurrent remote change under weak ETag -> conflict, zero PATCHes
      final conflictRes = await service.syncEntry(
        entry,
        localMd5: localEditedMd5,
        localBytes: localEditedBytes,
      );
      expect(conflictRes.status, SyncStatus.conflict);
      expect(patchCalls, 0);
      expect(conflictRes.remoteInfo?.md5Checksum, concurrentRemoteMd5);

      // Explicit forceOverwriteRemote bypasses preconditions and uploads cleanly
      final forcedRes = await service.syncEntry(
        entry,
        localMd5: localEditedMd5,
        localBytes: localEditedBytes,
        forceOverwriteRemote: true,
      );
      expect(forcedRes.status, SyncStatus.uploaded);
      expect(patchCalls, 1);
      expect(forcedRes.remoteInfo?.md5Checksum, localEditedMd5);
    });

    test('fails closed as conflict when remote omits md5Checksum and modifiedTime regressed or local changed', () async {
      final baseBytes = Uint8List.fromList(utf8.encode('base-v1'));
      final localEditedBytes = Uint8List.fromList(utf8.encode('local-v2'));
      final baseMd5 = md5.convert(baseBytes).toString();
      final localEditedMd5 = md5.convert(localEditedBytes).toString();

      String remoteModIso = '2026-06-01T10:00:00.000Z';
      int patchCalls = 0;
      final mockHttp = MockClient.streaming((req, _) async {
        if (req.method == 'GET') {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'drive-nomd5-guard',
                  'name': 'p.portfolio',
                  'modifiedTime': remoteModIso,
                  'version': '2',
                }),
              ),
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.method == 'PATCH') {
          patchCalls++;
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final service = GoogleDriveSyncService(
        transport: _ClientBackedDriveTransport(
          () => GoogleDriveTransport.createSessionForClient(mockHttp),
        ),
      );
      final baselineMod = DateTime.utc(2026, 6, 1, 10, 0);
      final entry = PortfolioFileEntry(
        id: 'entry-nomd5',
        name: 'p',
        localPath: '/tmp/unused.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: baselineMod,
        driveFileId: 'drive-nomd5-guard',
        driveLastSyncedMd5: baseMd5,
        lastSyncedRemoteModified: baselineMod,
      );

      // Case 1: local edited + remote md5 absent + same modifiedTime -> MUST conflict (never overwrite)
      final localEditRes = await service.syncEntry(
        entry,
        localMd5: localEditedMd5,
        localBytes: localEditedBytes,
      );
      expect(localEditRes.status, SyncStatus.conflict);
      expect(patchCalls, 0);

      // Case 2: local unchanged + remote md5 absent + older modifiedTime (rollback) -> MUST conflict
      remoteModIso = '2026-05-31T10:00:00.000Z';
      final rollbackRes = await service.syncEntry(
        entry,
        localMd5: baseMd5,
        localBytes: baseBytes,
      );
      expect(rollbackRes.status, SyncStatus.conflict);
      expect(patchCalls, 0);
    });
  }, skip: !kGoogleDriveSupportedBuild ? 'Google Drive transport is disabled in FOSS builds' : false);
}
