import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/providers/portfolio_controller.dart';
import 'package:portfolio_pulse/state/services/sync_coordinator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopVault extends SecureVaultService {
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
  group('PR2 Storage: _createBackup UTC timestamps & atomic write', () {
    test('backup filenames use monotonic UTC ISO timestamps ending in Z.bak and leave no .tmp files',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_pr2_backup_utc_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final (entry, _) = await repo.importBytes(
        displayName: 'BackupTest',
        bytes: _encodePortfolio('V0'),
      );

      final createdNames = <String>[];
      for (int i = 1; i <= 6; i++) {
        final b = await repo.createManualBackup(entry);
        expect(b, isNotNull);
        createdNames.add(p.basename(b!.path));
      }

      // Every backup uses a fixed 6-digit microsecond UTC timestamp ending in Z.bak
      // so lexicographical ordering never inverts when microsecond == 0.
      final utcPattern = RegExp(r'^.+_\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{6}Z\.bak$');
      for (final name in createdNames) {
        expect(utcPattern.hasMatch(name), isTrue, reason: 'Expected UTC backup filename, got $name');
      }
      for (int i = 1; i < createdNames.length; i++) {
        expect(createdNames[i].compareTo(createdNames[i - 1]), greaterThan(0));
      }

      // Rotation kept the 5 newest backups (dropping only the oldest #0) and left zero temp files
      final backups = await repo.listBackupsFor(entry.id);
      expect(backups, hasLength(PortfolioStorageRepository.maxBackupsPerFile));
      expect(p.basename(backups.first.path), createdNames.last);
      expect(backups.any((f) => p.basename(f.path) == createdNames.first), isFalse);

      final backupsDir = Directory(p.join(tempDir.path, 'portfolio_pulse', 'backups'));
      final allDirFiles = await backupsDir.list().toList();
      expect(allDirFiles.any((e) => e.path.endsWith('.tmp')), isFalse);
    });
  });

  group('PR2 Storage: corrupt quotes_cache.json & fx_rates_cache.json quarantine', () {
    test('saveQuotesCache quarantines corrupt quotes_cache.json and succeeds writing valid JSON',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_pr2_corrupt_quotes_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final rootDir = Directory(p.join(tempDir.path, 'portfolio_pulse'));
      await rootDir.create(recursive: true);
      final cacheFile = File(p.join(rootDir.path, 'quotes_cache.json'));
      await cacheFile.writeAsString('{corrupt-json-truncated', flush: true);

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final sec = Security(
        uuid: 'sec-recover',
        name: 'Recover Co',
        currencyCode: 'EUR',
        feed: 'YAHOO',
        tickerSymbol: 'REC.DE',
      );
      sec.applyCachedPricesBatch({DateTime(2026, 6, 1): 42.5});

      await repo.saveQuotesCache(PortfolioClient(baseCurrency: 'EUR', securities: [sec]));

      // Valid JSON was written to quotes_cache.json
      final decoded = jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      expect(decoded.containsKey('sec-recover'), isTrue);

      // Corrupt original was quarantined alongside it
      final files = await rootDir.list().map((e) => p.basename(e.path)).toList();
      expect(files.any((name) => name.startsWith('quotes_cache.json.corrupt.')), isTrue);

      // Hydration works cleanly on fresh client
      final freshSec = Security(
        uuid: 'sec-recover',
        name: 'Recover Co',
        currencyCode: 'EUR',
        feed: 'YAHOO',
        tickerSymbol: 'REC.DE',
      );
      await repo.hydrateQuotesCache(PortfolioClient(baseCurrency: 'EUR', securities: [freshSec]));
      expect(freshSec.prices.single.value, closeTo(42.5, 1e-6));
    });

    test('saveFxRatesCache quarantines corrupt fx_rates_cache.json and succeeds writing valid JSON',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_pr2_corrupt_fx_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final rootDir = Directory(p.join(tempDir.path, 'portfolio_pulse'));
      await rootDir.create(recursive: true);
      final fxFile = File(p.join(rootDir.path, 'fx_rates_cache.json'));
      await fxFile.writeAsString('<<<not valid json>>>', flush: true);

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        exchangeRates: {
          'USD/EUR': {DateTime(2026, 6, 1): 0.91},
        },
      );

      await repo.saveFxRatesCache(client);

      final decoded = jsonDecode(await fxFile.readAsString()) as Map<String, dynamic>;
      expect((decoded['USD/EUR'] as Map<String, dynamic>)['2026-06-01'], closeTo(0.91, 1e-6));

      final files = await rootDir.list().map((e) => p.basename(e.path)).toList();
      expect(files.any((name) => name.startsWith('fx_rates_cache.json.corrupt.')), isTrue);

      final fresh = PortfolioClient(baseCurrency: 'EUR');
      await repo.hydrateFxRatesCache(fresh);
      expect(fresh.getExchangeRate('USD', 'EUR', DateTime(2026, 6, 1)), closeTo(0.91, 1e-6));
    });
  });

  group('PR2 Storage: loadFromEntry skip redundant localPath rewrite on identical SAF hash', () {
    test('skips rewriting localPath when SAF bytes hash matches local file on disk', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_pr2_saf_skip_rewrite_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final initialBytes = _encodePortfolio('Unchanged SAF');
      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => initialBytes,
      );

      final (entry, _) = await repo.importBytes(
        displayName: 'SkipRewrite',
        bytes: initialBytes,
        safUri: 'content://org.syncthing/skip.portfolio',
      );

      final localFile = File(entry.localPath);
      final sentinelTime = DateTime.utc(2020, 1, 1, 12, 0);
      await localFile.setLastModified(sentinelTime);
      final mtimeBefore = await localFile.lastModified();

      await repo.loadFromEntry(entry);

      final mtimeAfter = await localFile.lastModified();
      expect(mtimeAfter, mtimeBefore, reason: 'localPath must not be rewritten when SAF hash already matches disk');
      expect(await repo.listBackupsFor(entry.id), isEmpty);
    });
  });

  group('PR2 Storage: _hasExternalSafConflict fail-closed on null/empty SAF read', () {
    test('fails closed with SafConflictException when SAF read returns null or empty bytes',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_pr2_saf_fail_closed_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      Uint8List? externalBytes = _encodePortfolio('V1');
      int safWrites = 0;

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => externalBytes,
        safWriterOverride: (_, bytes) async {
          safWrites++;
          externalBytes = bytes;
          return true;
        },
      );

      final (entry, client) = await repo.importBytes(
        displayName: 'FailClosedSaf',
        bytes: externalBytes!,
        safUri: 'content://org.syncthing/failclosed.portfolio',
      );

      // Case 1: SAF read returns null -> MUST fail closed (SafConflictException) and NOT write SAF!
      externalBytes = null;
      client.accounts.add(Account(uuid: 'acc-2', name: 'New Account', currencyCode: 'EUR'));
      await expectLater(
        repo.saveClient(entry, client),
        throwsA(isA<SafConflictException>()),
      );
      expect(safWrites, 0);

      // Case 2: SAF read returns empty Uint8List(0) -> replaceFileBytesAtomic MUST also fail closed!
      externalBytes = Uint8List(0);
      await expectLater(
        repo.replaceFileBytesAtomic(
          entry,
          _encodePortfolio('Remote V2'),
          format: PortfolioFileFormat.zip,
        ),
        throwsA(isA<SafConflictException>()),
      );
      expect(safWrites, 0);
    });
  });

  group('PR2 SyncCoordinator.replaceActivePortfolioBytes SafConflictException handling', () {
    test('catches SafConflictException and surfaces pendingSafConflict consistently', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_pr2_replace_saf_conflict_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final v1Bytes = _encodePortfolio('V1 Initial');
      final externalModifiedBytes = _encodePortfolio('V2 External PC');
      final incomingRemoteBytes = _encodePortfolio('V2 Cloud');

      Uint8List safBytes = v1Bytes;
      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => safBytes,
        safWriterOverride: (_, bytes) async {
          safBytes = bytes;
          return true;
        },
      );

      await repo.importBytes(
        displayName: 'ReplaceSaf',
        bytes: v1Bytes,
        safUri: 'content://org.syncthing/replace.portfolio',
      );

      final ctrl = PortfolioController(
        storage: repo,
        vault: _NoopVault(),
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final sync = SyncCoordinator(controller: ctrl);
      await ctrl.initialize();

      // External SAF document diverges before replaceActivePortfolioBytes runs
      safBytes = externalModifiedBytes;

      await expectLater(
        sync.replaceActivePortfolioBytes(bytes: incomingRemoteBytes),
        throwsA(isA<SafConflictException>()),
      );

      expect(ctrl.currentState.isSyncing, isFalse);
      expect(ctrl.currentState.pendingSafConflict, isNotNull);
      expect(ctrl.currentState.errorMessage, isNull);
    });
  });
}
