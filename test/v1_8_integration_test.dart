import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('v1.8.0 Regression & Integration Suite', () {
    test('de_DE, en_US and fr_FR date formatting initialize and format without LocaleDataException', () async {
      await initializeDateFormatting('fr_FR');
      await initializeDateFormatting('en_US');
      await initializeDateFormatting('de_DE');

      final sampleDate = DateTime(2026, 6, 15);
      for (final loc in ['de_DE', 'en_US', 'fr_FR']) {
        AppFormatters.defaultLocale = loc;
        expect(AppFormatters.date(sampleDate), isNotEmpty);
        expect(AppFormatters.dateShort(sampleDate), isNotEmpty);
        expect(AppFormatters.currency(1234.56, currencyCode: 'EUR'), isNotEmpty);
      }
      AppFormatters.defaultLocale = 'fr_FR';
    });

    test('Protobuf preserves LocalDateTime for transaction date AND UTC Instant for updatedAt', () {
      final acc = Account(
        uuid: 'acc-tz',
        name: 'Girokonto',
        currencyCode: 'EUR',
        updatedAt: DateTime.utc(2025, 6, 15, 18, 30, 45),
      );
      acc.transactions.add(
        AccountTransaction(
          uuid: 'tx-tz',
          date: DateTime(2025, 6, 15, 0, 0, 0),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(250.0),
          type: AccountTransactionType.deposit,
          updatedAt: DateTime.utc(2025, 6, 15, 22, 15, 0),
        ),
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final decoded = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));

      final dAcc = decoded.accounts.single;
      final dTx = dAcc.transactions.single;
      // LocalDateTime stays 2025-06-15 00:00:00 wall-clock in any timezone
      expect(dTx.date, DateTime(2025, 6, 15, 0, 0, 0));
      // updatedAt preserves exact UTC Instant
      expect(dAcc.updatedAt!.isUtc, isTrue);
      expect(dAcc.updatedAt, DateTime.utc(2025, 6, 15, 18, 30, 45));
      expect(dTx.updatedAt!.isUtc, isTrue);
      expect(dTx.updatedAt, DateTime.utc(2025, 6, 15, 22, 15, 0));
    });

    test('WebDAV PROPFIND blocks HTTP 302 redirects and normalizeRemoteFileName avoids double extensions', () async {
      final mockClient = MockClient.streaming((req, _) async {
        return http.StreamedResponse(const Stream.empty(), 302, headers: {
          'location': 'http://evil.example.com/steal',
        });
      });
      final svc = WebDavSyncService(httpClient: mockClient);
      addTearDown(svc.close);

      await expectLater(
        svc.listPortfolioFiles(
          baseUrl: 'https://cloud.example.com/dav/',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<FormatException>()),
      );

      expect(
        WebDavSyncService.normalizeRemoteFileName('Mon Portefeuille.portfolio', extension: '.portfolio'),
        'Mon%20Portefeuille.portfolio',
      );
      expect(
        WebDavSyncService.normalizeRemoteFileName('backup.XML', extension: '.xml'),
        'backup.xml',
      );
    });

    test('PortfolioStorageRepository full disk lifecycle: import -> save -> backup -> restore -> delete cleanup', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_storage_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final initialBytes = PortfolioXmlCodec.encodeBytes(demo, format: PortfolioFileFormat.zip);

      // 1. Import
      final (entry, importedClient) = await repo.importBytes(
        displayName: 'Mon PEA',
        bytes: initialBytes,
      );
      expect(await File(entry.localPath).exists(), isTrue);
      expect((await repo.listEntries()).length, 1);

      // 2. Mutate & save -> must create rotating .bak snapshot
      importedClient.accounts.first.name = 'Compte Modifié';
      final savedEntry = await repo.saveClient(entry, importedClient);
      final backupsAfterSave = await repo.listBackupsFor(entry.id);
      expect(backupsAfterSave, isNotEmpty);

      // 3. Restore backup -> must recover original account name
      final (restoredEntry, restoredDecoded) = await repo.restoreBackup(
        savedEntry,
        backupsAfterSave.first,
      );
      expect(restoredDecoded.client.accounts.first.name, isNot('Compte Modifié'));

      // 4. Delete entry -> must delete active file AND all orphaned .bak snapshots
      await repo.deleteEntry(restoredEntry);
      expect(await File(restoredEntry.localPath).exists(), isFalse);
      expect(await repo.listBackupsFor(entry.id), isEmpty);
      expect(await repo.listEntries(), isEmpty);
    });

    test('AsyncAnalyticsNotifier computes StatementOfAssets & PerformanceReport on background Isolate', () async {
      final demo = DemoPortfolioGenerator.generate(referenceDate: DateTime(2026, 6, 15));
      final notifier = AsyncAnalyticsNotifier(useIsolate: true);
      addTearDown(notifier.dispose);

      notifier.compute(
        client: demo,
        entryId: 'demo-1',
        statementKey: ('demo-1', 1, null, null),
        period: ReportingPeriod.p1Y,
        customStartDate: null,
      );
      // ignore: invalid_use_of_protected_member
      expect(notifier.state.isComputing, isTrue);

      // Wait for background Isolate completion
      // ignore: invalid_use_of_protected_member
      for (int i = 0; i < 60 && notifier.state.isComputing; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      // ignore: invalid_use_of_protected_member
      final s = notifier.state;
      expect(s.isComputing, isFalse);
      expect(s.statement, isNotNull);
      expect(s.performance, isNotNull);
      expect(s.statement!.totalWealthBase, greaterThan(0));
    });
  });
}
