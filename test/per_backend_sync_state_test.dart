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
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/providers/portfolio_controller.dart';
import 'package:portfolio_pulse/state/services/portfolio_crud_service.dart';
import 'package:portfolio_pulse/state/services/sync_coordinator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryVault extends SecureVaultService {
  final (String, String, String)? webDavCreds;

  _InMemoryVault({this.webDavCreds});

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => webDavCreds;

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => null;

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {}

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {}
}

class _FakeDriveSession implements DriveApiSession {
  DriveFileSummary Function() getMetadataFn;
  Future<DriveFileSummary> Function(String fileId, Uint8List bytes) onUpdate;
  Future<(DriveFileSummary, Uint8List)> Function(String fileId) onDownload;

  _FakeDriveSession({
    required this.getMetadataFn,
    required this.onUpdate,
    required this.onDownload,
  });

  @override
  void close() {}

  @override
  Future<(DriveFileSummary, Uint8List)> downloadFile(String fileId, {int? maxBytes}) =>
      onDownload(fileId);

  @override
  Future<DriveFileSummary> getFileMetadata(String fileId, {String? fallbackName}) async =>
      getMetadataFn();

  @override
  Future<List<DriveFileSummary>> listPortfolioFiles() async => [getMetadataFn()];

  @override
  Future<DriveFileSummary> updateExistingFile(
    String fileId,
    Uint8List bytes, {
    String? ifMatchEtag,
    String? expectedMd5,
    String? expectedVersion,
  }) =>
      onUpdate(fileId, bytes);

  @override
  Future<DriveFileSummary> uploadNewFile(String fileName, Uint8List bytes) async =>
      DriveFileSummary(
        id: 'drive-new',
        name: fileName,
        md5Checksum: md5.convert(bytes).toString(),
        modifiedTime: DateTime.utc(2026, 6, 1),
      );
}

class _FakeDriveTransport extends GoogleDriveTransport {
  final DriveApiSession Function() sessionFactory;

  _FakeDriveTransport(this.sessionFactory);

  @override
  bool get isPlatformSupported => true;

  @override
  bool get isSignedIn => true;

  @override
  DriveAccount? get currentUser =>
      const DriveAccount(email: 'test@example.com', displayName: 'Test');

  @override
  Future<bool> isConfigurationReady() async => true;

  @override
  Future<DriveApiSession?> openSession() async => sessionFactory();
}

Uint8List _encodeAccount(String name) {
  final client = PortfolioClient(
    baseCurrency: 'EUR',
    accounts: [Account(uuid: 'acc-1', name: name, currencyCode: 'EUR')],
  );
  return PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
}

void main() {
  group('Per-backend sync state isolation (driveLastSyncedMd5, webdavLastSyncedMd5, safDirty)', () {
    test(
      'Dual-linked Drive + WebDAV: syncing WebDAV after local edit keeps Drive dirty and Drive uploads instead of clobbering with stale remote',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_split_drive_webdav_up_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final bytesV1 = _encodeAccount('V1 Initial');
        final md5V1 = md5.convert(bytesV1).toString();

        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final (entry, _) = await repo.importBytes(
          displayName: 'DualCloud',
          bytes: bytesV1,
          driveFileId: 'drive-1',
          driveMd5: md5V1,
          webdavHref: '/dav/DualCloud.portfolio',
          webdavEtag: '"etag-v1"',
        );
        expect(entry.driveLastSyncedMd5, md5V1);
        expect(entry.webdavLastSyncedMd5, md5V1);
        expect(entry.localMd5, md5V1);
        expect(entry.hasDriveUnsyncedChanges, isFalse);
        expect(entry.hasWebDavUnsyncedChanges, isFalse);
        expect(entry.hasUnsyncedChanges, isFalse);

        // Simulated remote states: both start at V1
        Uint8List webdavRemoteBytes = bytesV1;
        String webdavEtag = '"etag-v1"';
        Uint8List driveRemoteBytes = bytesV1;
        int driveUploadCount = 0;
        int driveDownloadCount = 0;

        final mockHttp = MockClient.streaming((req, bodyStream) async {
          if (req.method == 'HEAD') {
            return http.StreamedResponse(
              const Stream.empty(),
              200,
              headers: {'etag': webdavEtag},
            );
          }
          if (req.method == 'GET') {
            return http.StreamedResponse(
              Stream.value(webdavRemoteBytes),
              200,
              headers: {'etag': webdavEtag},
            );
          }
          if (req.method == 'PUT') {
            webdavRemoteBytes = await bodyStream.toBytes();
            webdavEtag = '"etag-v2"';
            return http.StreamedResponse(
              const Stream.empty(),
              204,
              headers: {'etag': webdavEtag},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);

        final drive = GoogleDriveSyncService(
          transport: _FakeDriveTransport(
            () => _FakeDriveSession(
              getMetadataFn: () => DriveFileSummary(
                id: 'drive-1',
                name: 'DualCloud.portfolio',
                md5Checksum: md5.convert(driveRemoteBytes).toString(),
                modifiedTime: DateTime.utc(2026, 6, 1),
              ),
              onUpdate: (_, bytes) async {
                driveUploadCount++;
                driveRemoteBytes = bytes;
                return DriveFileSummary(
                  id: 'drive-1',
                  name: 'DualCloud.portfolio',
                  md5Checksum: md5.convert(bytes).toString(),
                  modifiedTime: DateTime.utc(2026, 6, 2),
                );
              },
              onDownload: (_) async {
                driveDownloadCount++;
                return (
                  DriveFileSummary(
                    id: 'drive-1',
                    name: 'DualCloud.portfolio',
                    md5Checksum: md5.convert(driveRemoteBytes).toString(),
                    modifiedTime: DateTime.utc(2026, 6, 1),
                  ),
                  driveRemoteBytes,
                );
              },
            ),
          ),
        );

        final vault = _InMemoryVault(
          webDavCreds: ('https://cloud.example.com/dav/', 'alice', 'secret'),
        );
        final ctrl = PortfolioController(storage: repo, vault: vault, autoInit: false);
        addTearDown(ctrl.dispose);
        final crud = PortfolioCrudService(ctrl.mutateClient);
        final sync = SyncCoordinator(controller: ctrl, drive: drive, webDav: webDav);
        await ctrl.initialize();

        // 1. Local edit -> V2
        await crud.saveAccount(
          uuid: 'acc-1',
          name: 'V2 Mobile Edit',
          currencyCode: 'EUR',
        );
        final afterEdit = ctrl.currentState.activeEntry!;
        final md5V2 = afterEdit.localMd5!;
        expect(md5V2, isNot(md5V1));
        expect(afterEdit.hasDriveUnsyncedChanges, isTrue);
        expect(afterEdit.hasWebDavUnsyncedChanges, isTrue);
        expect(afterEdit.hasUnsyncedChanges, isTrue);

        // 2. Sync WebDAV ONLY -> uploads V2
        final webDavRes = await sync.syncWithWebDav();
        expect(webDavRes.status, SyncStatus.uploaded);
        final afterWebDav = ctrl.currentState.activeEntry!;
        expect(afterWebDav.webdavLastSyncedMd5, md5V2);
        expect(afterWebDav.hasWebDavUnsyncedChanges, isFalse);
        // Drive baseline MUST stay M1 so Drive knows it still needs to upload V2!
        expect(afterWebDav.driveLastSyncedMd5, md5V1);
        expect(afterWebDav.hasDriveUnsyncedChanges, isTrue);
        expect(afterWebDav.hasUnsyncedChanges, isTrue);

        // 3. Sync Drive (which still has V1) -> MUST UPLOAD V2, NEVER download stale V1!
        final driveRes = await sync.syncWithGoogleDrive();
        expect(driveRes.status, SyncStatus.uploaded);
        expect(driveUploadCount, 1);
        expect(driveDownloadCount, 0);
        expect(ctrl.currentState.client!.findAccountByUuid('acc-1')!.name, 'V2 Mobile Edit');

        final afterBoth = ctrl.currentState.activeEntry!;
        expect(afterBoth.driveLastSyncedMd5, md5V2);
        expect(afterBoth.webdavLastSyncedMd5, md5V2);
        expect(afterBoth.hasDriveUnsyncedChanges, isFalse);
        expect(afterBoth.hasWebDavUnsyncedChanges, isFalse);
        expect(afterBoth.hasUnsyncedChanges, isFalse);
      },
    );

    test(
      'Dual-linked Drive + WebDAV: downloading V2 from WebDAV preserves Drive baseline M1 and detects Drive conflict on V3',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_split_drive_webdav_dl_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final bytesV1 = _encodeAccount('V1 Base');
        final bytesV2 = _encodeAccount('V2 From WebDAV');
        final bytesV3 = _encodeAccount('V3 From Drive');
        final md5V1 = md5.convert(bytesV1).toString();
        final md5V2 = md5.convert(bytesV2).toString();
        final md5V3 = md5.convert(bytesV3).toString();

        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        await repo.importBytes(
          displayName: 'DualDownload',
          bytes: bytesV1,
          driveFileId: 'drive-dl-1',
          driveMd5: md5V1,
          webdavHref: '/dav/DualDownload.portfolio',
          webdavEtag: '"etag-v1"',
        );

        final mockHttp = MockClient.streaming((req, _) async {
          if (req.method == 'HEAD') {
            return http.StreamedResponse(
              const Stream.empty(),
              200,
              headers: {'etag': '"etag-v2"'},
            );
          }
          if (req.method == 'GET') {
            return http.StreamedResponse(
              Stream.value(bytesV2),
              200,
              headers: {'etag': '"etag-v2"'},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final webDav = WebDavSyncService(httpClient: mockHttp);
        addTearDown(webDav.close);

        final drive = GoogleDriveSyncService(
          transport: _FakeDriveTransport(
            () => _FakeDriveSession(
              getMetadataFn: () => DriveFileSummary(
                id: 'drive-dl-1',
                name: 'DualDownload.portfolio',
                md5Checksum: md5V3,
                modifiedTime: DateTime.utc(2026, 6, 3),
              ),
              onUpdate: (_, bytes) async => DriveFileSummary(
                id: 'drive-dl-1',
                name: 'DualDownload.portfolio',
                md5Checksum: md5.convert(bytes).toString(),
              ),
              onDownload: (_) async => (
                DriveFileSummary(
                  id: 'drive-dl-1',
                  name: 'DualDownload.portfolio',
                  md5Checksum: md5V3,
                  modifiedTime: DateTime.utc(2026, 6, 3),
                ),
                bytesV3,
              ),
            ),
          ),
        );

        final vault = _InMemoryVault(
          webDavCreds: ('https://cloud.example.com/dav/', 'alice', 'secret'),
        );
        final ctrl = PortfolioController(storage: repo, vault: vault, autoInit: false);
        addTearDown(ctrl.dispose);
        final sync = SyncCoordinator(controller: ctrl, drive: drive, webDav: webDav);
        await ctrl.initialize();

        // 1. WebDAV downloads V2 -> webdavLastSyncedMd5 becomes M2, driveLastSyncedMd5 MUST stay M1!
        final webDavRes = await sync.syncWithWebDav();
        expect(webDavRes.status, SyncStatus.downloaded);
        final afterDl = ctrl.currentState.activeEntry!;
        expect(afterDl.localMd5, md5V2);
        expect(afterDl.webdavLastSyncedMd5, md5V2);
        expect(afterDl.driveLastSyncedMd5, md5V1);
        expect(afterDl.hasWebDavUnsyncedChanges, isFalse);
        expect(afterDl.hasDriveUnsyncedChanges, isTrue);

        // 2. Drive has V3 (M3 != M1) while local has V2 (M2 != M1) -> MUST detect conflict!
        final driveRes = await sync.syncWithGoogleDrive();
        expect(driveRes.status, SyncStatus.conflict);

        // 3. Resolving Drive conflict by keeping remote V3 updates Drive baseline to M3
        //    while preserving WebDAV baseline M2 so WebDAV now knows it's dirty!
        final resolved = await sync.resolveDriveConflictKeepRemote('drive-dl-1');
        expect(resolved.status, SyncStatus.downloaded);
        final afterResolve = ctrl.currentState.activeEntry!;
        expect(afterResolve.localMd5, md5V3);
        expect(afterResolve.driveLastSyncedMd5, md5V3);
        expect(afterResolve.webdavLastSyncedMd5, md5V2);
        expect(afterResolve.hasDriveUnsyncedChanges, isFalse);
        expect(afterResolve.hasWebDavUnsyncedChanges, isTrue);
        expect(afterResolve.hasUnsyncedChanges, isTrue);
      },
    );

    test(
      'Dual-linked SAF + Drive: clean SAF save does not trigger false SAF conflict on external SAF update, and Drive sync never clears safDirty',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_split_saf_drive_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final bytesV1 = _encodeAccount('V1 Initial');
        final bytesV3External = _encodeAccount('V3 External Syncthing');
        final md5V1 = md5.convert(bytesV1).toString();
        final md5V3 = md5.convert(bytesV3External).toString();

        Uint8List externalSafBytes = bytesV1;
        bool allowSafWrite = true;
        Uint8List driveRemoteBytes = bytesV1;

        final repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          safReaderOverride: (_) async => externalSafBytes,
          safWriterOverride: (_, bytes) async {
            if (!allowSafWrite) return false;
            externalSafBytes = bytes;
            return true;
          },
        );

        final drive = GoogleDriveSyncService(
          transport: _FakeDriveTransport(
            () => _FakeDriveSession(
              getMetadataFn: () => DriveFileSummary(
                id: 'drive-saf-1',
                name: 'SafDrive.portfolio',
                md5Checksum: md5.convert(driveRemoteBytes).toString(),
                modifiedTime: DateTime.utc(2026, 6, 1),
              ),
              onUpdate: (_, bytes) async {
                driveRemoteBytes = bytes;
                return DriveFileSummary(
                  id: 'drive-saf-1',
                  name: 'SafDrive.portfolio',
                  md5Checksum: md5.convert(bytes).toString(),
                  modifiedTime: DateTime.utc(2026, 6, 2),
                );
              },
              onDownload: (_) async => (
                DriveFileSummary(
                  id: 'drive-saf-1',
                  name: 'SafDrive.portfolio',
                  md5Checksum: md5.convert(driveRemoteBytes).toString(),
                ),
                driveRemoteBytes,
              ),
            ),
          ),
        );

        final (entry, _) = await repo.importBytes(
          displayName: 'SafDrive',
          bytes: bytesV1,
          safUri: 'content://org.syncthing/safdrive.portfolio',
          driveFileId: 'drive-saf-1',
          driveMd5: md5V1,
        );
        expect(entry.safDirty, isFalse);
        expect(entry.hasDriveUnsyncedChanges, isFalse);

        final ctrl = PortfolioController(
          storage: repo,
          vault: _InMemoryVault(),
          autoInit: false,
        );
        addTearDown(ctrl.dispose);
        final crud = PortfolioCrudService(ctrl.mutateClient);
        final sync = SyncCoordinator(controller: ctrl, drive: drive);
        await ctrl.initialize();

        // 1. Local edit V2 succeeds writing SAF -> safDirty MUST be false, Drive MUST be dirty!
        await crud.saveAccount(
          uuid: 'acc-1',
          name: 'V2 Local+SAF',
          currencyCode: 'EUR',
        );
        final afterV2 = ctrl.currentState.activeEntry!;
        expect(afterV2.safDirty, isFalse);
        expect(afterV2.hasDriveUnsyncedChanges, isTrue);
        expect(afterV2.driveLastSyncedMd5, md5V1);

        // 2. PC updates external SAF to V3 -> loadFromEntry MUST succeed without false SafConflictException
        //    AND keep Drive dirty (driveLastSyncedMd5 == md5V1 != md5V3)!
        externalSafBytes = bytesV3External;
        final decodedV3 = await repo.loadFromEntry(afterV2);
        expect(decodedV3.client.findAccountByUuid('acc-1')!.name, 'V3 External Syncthing');
        final afterSafReload = (await repo.listEntries()).single;
        expect(afterSafReload.safDirty, isFalse);
        expect(afterSafReload.localMd5, md5V3);
        expect(afterSafReload.driveLastSyncedMd5, md5V1);
        expect(afterSafReload.hasDriveUnsyncedChanges, isTrue);

        // 3. Reload controller on V3, then make a local edit V4 while SAF write returns false -> safDirty == true
        await ctrl.initialize();
        allowSafWrite = false;
        await crud.saveAccount(
          uuid: 'acc-1',
          name: 'V4 Offline SAF Fail',
          currencyCode: 'EUR',
        );
        final afterV4 = ctrl.currentState.activeEntry!;
        final md5V4 = afterV4.localMd5!;
        expect(afterV4.safDirty, isTrue);
        expect(afterV4.hasDriveUnsyncedChanges, isTrue);

        // 4. Sync Google Drive -> uploads V4 cleanly, clears Drive dirty, MUST preserve safDirty == true!
        final driveUploadRes = await sync.syncWithGoogleDrive();
        expect(driveUploadRes.status, SyncStatus.uploaded);
        final afterDriveSync = ctrl.currentState.activeEntry!;
        expect(afterDriveSync.driveLastSyncedMd5, md5V4);
        expect(afterDriveSync.hasDriveUnsyncedChanges, isFalse);
        expect(afterDriveSync.safDirty, isTrue);
        expect(afterDriveSync.hasSafUnsyncedChanges, isTrue);
        expect(afterDriveSync.hasUnsyncedChanges, isTrue);

        // 5. Because safDirty stayed true, loading against stale external SAF V3 raises SafConflictException!
        await expectLater(
          repo.loadFromEntry(afterDriveSync),
          throwsA(isA<SafConflictException>()),
        );
      },
    );

    test(
      'Legacy JSON entries with single lastSyncedMd5 + hasUnsyncedChanges migrate cleanly to per-backend fields and backfill localMd5',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('pp_split_legacy_mig_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final filesDir = Directory('${tempDir.path}/portfolio_pulse/files');
        await filesDir.create(recursive: true);

        final bytesDrive = _encodeAccount('Drive Legacy');
        final driveFile = File('${filesDir.path}/pp_drv.portfolio');
        await driveFile.writeAsBytes(bytesDrive, flush: true);
        final driveActualMd5 = md5.convert(bytesDrive).toString();

        final bytesWebdav = _encodeAccount('WebDAV Legacy');
        final webdavFile = File('${filesDir.path}/pp_dav.portfolio');
        await webdavFile.writeAsBytes(bytesWebdav, flush: true);
        final webdavActualMd5 = md5.convert(bytesWebdav).toString();

        final bytesSaf = _encodeAccount('SAF Legacy');
        final safFile = File('${filesDir.path}/pp_saf.portfolio');
        await safFile.writeAsBytes(bytesSaf, flush: true);

        final legacyEntriesJson = jsonEncode([
          {
            'id': 'legacy-drive',
            'name': 'Legacy Drive',
            'localPath': driveFile.path,
            'format': 'zip',
            'driveFileId': 'drv-123',
            'safUri': null,
            'lastKnownSafSha256': null,
            'webdavHref': null,
            'webdavEtag': null,
            'lastSyncedMd5': 'older-drive-md5',
            'lastSyncedRemoteModified': '2026-06-01T00:00:00.000Z',
            'lastModifiedLocal': '2026-06-02T00:00:00.000Z',
            'hasUnsyncedChanges': true,
          },
          {
            'id': 'legacy-webdav',
            'name': 'Legacy WebDAV',
            'localPath': webdavFile.path,
            'format': 'zip',
            'driveFileId': null,
            'safUri': null,
            'lastKnownSafSha256': null,
            'webdavHref': '/dav/legacy.portfolio',
            'webdavEtag': '"etag-old"',
            'lastSyncedMd5': webdavActualMd5,
            'lastSyncedRemoteModified': null,
            'lastModifiedLocal': '2026-06-02T00:00:00.000Z',
            'hasUnsyncedChanges': false,
          },
          {
            'id': 'legacy-saf',
            'name': 'Legacy SAF',
            'localPath': safFile.path,
            'format': 'zip',
            'driveFileId': null,
            'safUri': 'content://org.syncthing/legacy.portfolio',
            'lastKnownSafSha256': 'old-saf-sha',
            'webdavHref': null,
            'webdavEtag': null,
            'lastSyncedMd5': 'irrelevant-md5',
            'lastSyncedRemoteModified': null,
            'lastModifiedLocal': '2026-06-02T00:00:00.000Z',
            'hasUnsyncedChanges': true,
          },
        ]);

        SharedPreferences.setMockInitialValues({
          'pp_portfolio_entries_v1': legacyEntriesJson,
        });

        final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
        final migrated = await repo.listEntries();
        expect(migrated, hasLength(3));

        final drv = migrated.firstWhere((e) => e.id == 'legacy-drive');
        expect(drv.localMd5, driveActualMd5);
        expect(drv.driveLastSyncedMd5, 'older-drive-md5');
        expect(drv.webdavLastSyncedMd5, isNull);
        expect(drv.safDirty, isFalse);
        expect(drv.hasDriveUnsyncedChanges, isTrue);
        expect(drv.hasWebDavUnsyncedChanges, isFalse);
        expect(drv.hasUnsyncedChanges, isTrue);

        final dav = migrated.firstWhere((e) => e.id == 'legacy-webdav');
        expect(dav.localMd5, webdavActualMd5);
        expect(dav.webdavLastSyncedMd5, webdavActualMd5);
        expect(dav.driveLastSyncedMd5, isNull);
        expect(dav.safDirty, isFalse);
        expect(dav.hasWebDavUnsyncedChanges, isFalse);
        expect(dav.hasUnsyncedChanges, isFalse);

        final saf = migrated.firstWhere((e) => e.id == 'legacy-saf');
        expect(saf.driveLastSyncedMd5, isNull);
        expect(saf.webdavLastSyncedMd5, isNull);
        expect(saf.safDirty, isTrue);
        expect(saf.hasSafUnsyncedChanges, isTrue);
        expect(saf.hasUnsyncedChanges, isTrue);

        // Verify persisted JSON no longer writes overloaded legacy keys
        final prefs = await SharedPreferences.getInstance();
        final persistedRaw = prefs.getString('pp_portfolio_entries_v1')!;
        final persistedList = jsonDecode(persistedRaw) as List<dynamic>;
        for (final item in persistedList.cast<Map<String, dynamic>>()) {
          expect(item.containsKey('lastSyncedMd5'), isFalse);
          expect(item.containsKey('hasUnsyncedChanges'), isFalse);
          expect(item.containsKey('driveLastSyncedMd5'), isTrue);
          expect(item.containsKey('webdavLastSyncedMd5'), isTrue);
          expect(item.containsKey('safDirty'), isTrue);
          expect(item.containsKey('localMd5'), isTrue);
        }
      },
    );
  });
}
