import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Protobuf Signed BigInt & Negative PDecimalValue Encoding', () {
    test('Encodes minimal big-endian two\'s-complement bytes matching Java BigInteger.toByteArray()', () {
      final expectedBytes = <BigInt, List<int>>{
        BigInt.zero: [0x00],
        BigInt.from(1): [0x01],
        BigInt.from(127): [0x7F],
        BigInt.from(128): [0x00, 0x80],
        BigInt.from(255): [0x00, 0xFF],
        BigInt.from(256): [0x01, 0x00],
        BigInt.from(-1): [0xFF],
        BigInt.from(-2): [0xFE],
        BigInt.from(-128): [0x80],
        BigInt.from(-129): [0xFF, 0x7F],
        BigInt.from(-256): [0xFF, 0x00],
        BigInt.from(-32768): [0x80, 0x00],
        BigInt.from(-32769): [0xFF, 0x7F, 0xFF],
      };

      for (final entry in expectedBytes.entries) {
        final encoded = PortfolioProtobufCodec.encodeSignedBigInt(entry.key);
        expect(
          encoded,
          entry.value,
          reason: 'Unexpected two\'s-complement bytes for ${entry.key}',
        );
        expect(
          PortfolioProtobufCodec.decodeSignedBigInt(encoded),
          entry.key,
          reason: 'Round-trip mismatch for ${entry.key}',
        );
      }

      // Large 128-bit negative and positive BigInts round-trip cleanly.
      final hugeNeg = BigInt.parse('-123456789012345678901234567890123456');
      final hugePos = BigInt.parse('123456789012345678901234567890123456');
      expect(
        PortfolioProtobufCodec.decodeSignedBigInt(
          PortfolioProtobufCodec.encodeSignedBigInt(hugeNeg),
        ),
        hugeNeg,
      );
      expect(
        PortfolioProtobufCodec.decodeSignedBigInt(
          PortfolioProtobufCodec.encodeSignedBigInt(hugePos),
        ),
        hugePos,
      );
    });

    test('PDecimalValue encodes and decodes negative, zero, and positive decimals without crashing', () {
      const values = [
        -99999.12345678,
        -128.5,
        -1.23456789,
        -1.0,
        -0.00000001,
        0.0,
        0.00000001,
        1.08754321,
        12345.6789,
      ];
      for (final v in values) {
        final wire = PortfolioProtobufCodec.encodeDecimalValue(v);
        final decoded = PortfolioProtobufCodec.decodeDecimalValue(wire);
        expect(decoded, isNotNull);
        expect(decoded!, closeTo(v, 1e-8), reason: 'Decimal round-trip failed for $v');
      }
    });
  });

  group('SAF-Linked Unsynced Local Edits Protection on Launch', () {
    test(
      'loadFromEntry throws SafConflictException instead of overwriting unsynced offline edits, and controller preserves local data with conflict banner & resolution paths',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_saf_unsynced_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final initialClient = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-1', name: 'Main Cash', currencyCode: 'EUR')],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        Uint8List externalSafBytes = PortfolioXmlCodec.encodeBytes(
          initialClient,
          format: PortfolioFileFormat.zip,
        );
        bool safWriteShouldFail = false;

        final repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          safReaderOverride: (_) async => externalSafBytes,
          safWriterOverride: (_, bytes) async {
            if (safWriteShouldFail) {
              throw const FileSystemException('SAF provider offline');
            }
            externalSafBytes = Uint8List.fromList(bytes);
            return true;
          },
        );

        final (entry, _) = await repo.importBytes(
          displayName: 'SAF Portfolio',
          bytes: externalSafBytes,
          safUri: 'content://org.syncthing/portfolio.portfolio',
        );

        // 1. User goes offline and adds a transaction -> saved locally with hasUnsyncedChanges = true.
        final ctrl1 = PortfolioController(
          repo,
          LiveQuoteService(),
          GoogleDriveSyncService(),
          autoInit: false,
        );
        addTearDown(ctrl1.dispose);
        await ctrl1.initialize();

        safWriteShouldFail = true;
        final acc1 = ctrl1.currentTestState.client!.findAccountByUuid('acc-1')!;
        await expectLater(
          ctrl1.addAccountTransaction(
            account: acc1,
            date: DateTime(2026, 6, 1),
            type: AccountTransactionType.deposit,
            amount: 1234.56,
            note: 'Offline Deposit',
          ),
          throwsA(isA<FileSystemException>()),
        );

        final entriesAfterOfflineEdit = await repo.listEntries();
        final unsyncedEntry = entriesAfterOfflineEdit.single;
        expect(unsyncedEntry.hasUnsyncedChanges, isTrue);

        // 2. Direct loadFromEntry MUST detect divergence and throw SafConflictException
        //    WITHOUT overwriting the local file!
        final localBytesBefore = await File(unsyncedEntry.localPath).readAsBytes();
        await expectLater(
          repo.loadFromEntry(unsyncedEntry),
          throwsA(isA<SafConflictException>()),
        );
        final localBytesAfter = await File(unsyncedEntry.localPath).readAsBytes();
        expect(localBytesAfter, localBytesBefore);

        // 3. On next app launch, PortfolioController.initialize() MUST keep the offline
        //    local edits intact and surface pendingSafConflict (never silently overwrite!).
        safWriteShouldFail = false;
        final ctrl2 = PortfolioController(
          repo,
          LiveQuoteService(),
          GoogleDriveSyncService(),
          autoInit: false,
        );
        addTearDown(ctrl2.dispose);
        await ctrl2.initialize();

        expect(ctrl2.currentTestState.pendingSafConflict, isNotNull);
        final loadedAcc = ctrl2.currentTestState.client!.findAccountByUuid('acc-1')!;
        expect(loadedAcc.transactions, hasLength(1));
        expect(loadedAcc.transactions.single.note, 'Offline Deposit');
        expect(loadedAcc.transactions.single.amount, closeTo(1234.56, 1e-6));

        // 4. Choosing "Overwrite with mobile" pushes the offline edits to SAF and clears conflict.
        await ctrl2.resolveSafConflictForceLocal();
        expect(ctrl2.currentTestState.pendingSafConflict, isNull);
        expect(ctrl2.currentTestState.activeEntry!.hasUnsyncedChanges, isFalse);

        // Verify external SAF bytes now contain the offline deposit!
        final decodedExternal = PortfolioXmlCodec.decodeBytes(externalSafBytes);
        expect(
          decodedExternal.client.findAccountByUuid('acc-1')!.transactions.single.note,
          'Offline Deposit',
        );

        // 5. Simulate another divergence and verify "Reload PC/SAF" explicitly reloads external
        //    while creating a .bak backup of the local edits.
        final pcEditedClient = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [
            Account(
              uuid: 'acc-1',
              name: 'Main Cash',
              currencyCode: 'EUR',
              transactions: [
                AccountTransaction(
                  date: DateTime(2026, 6, 2),
                  currencyCode: 'EUR',
                  amountRaw: PpScale.doubleToAmount(9999.0),
                  type: AccountTransactionType.deposit,
                  note: 'PC Version',
                ),
              ],
            ),
          ],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        externalSafBytes = PortfolioXmlCodec.encodeBytes(
          pcEditedClient,
          format: PortfolioFileFormat.zip,
        );
        await repo.updateEntryMetadata(
          entry.id,
          (e) => e.copyWith(hasUnsyncedChanges: true),
        );

        await ctrl2.initialize();
        expect(ctrl2.currentTestState.pendingSafConflict, isNotNull);
        expect(
          ctrl2.currentTestState.client!.findAccountByUuid('acc-1')!.transactions.single.note,
          'Offline Deposit',
        );

        await ctrl2.resolveSafConflictKeepExternal();
        expect(ctrl2.currentTestState.pendingSafConflict, isNull);
        expect(ctrl2.currentTestState.activeEntry!.hasUnsyncedChanges, isFalse);
        expect(
          ctrl2.currentTestState.client!.findAccountByUuid('acc-1')!.transactions.single.note,
          'PC Version',
        );
      },
    );

    test(
      'loadFromEntry succeeds and clears hasUnsyncedChanges when local and SAF bytes are identical',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('pp_saf_identical_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );
        final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);

        final repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          safReaderOverride: (_) async => bytes,
          safWriterOverride: (_, _) async => true,
        );
        final (entry, _) = await repo.importBytes(
          displayName: 'Identical SAF',
          bytes: bytes,
          safUri: 'content://org.syncthing/same.portfolio',
        );
        final markedUnsynced = (await repo.updateEntryMetadata(
          entry.id,
          (e) => e.copyWith(hasUnsyncedChanges: true),
        ))!;

        final decoded = await repo.loadFromEntry(markedUnsynced);
        expect(decoded.client.accounts, hasLength(1));
        final refreshed = (await repo.listEntries()).single;
        expect(refreshed.hasUnsyncedChanges, isFalse);
      },
    );
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get currentTestState => state;
}
