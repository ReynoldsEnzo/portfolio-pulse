import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('de_DE');
  });

  group('WebDAV URI Resolution & Percent-Encoding', () {
    test(
      'PROPFIND -> GET -> PUT -> HEAD preserves percent-encoded spaces and accents without %2520 double-encoding',
      () async {
        const expectedPath =
            '/remote.php/dav/files/alice/Mon%20Dossier%20%C3%A9t%C3%A9/My%20Portfolio%20%C3%A9pargne.portfolio';
        const baseUrl = 'https://cloud.example.com/remote.php/dav/files/alice/Mon%20Dossier%20%C3%A9t%C3%A9/';
        final requestedUris = <String, Uri>{};

        final mockClient = MockClient.streaming((req, _) async {
          requestedUris[req.method] = req.url;
          if (req.method == 'PROPFIND') {
            const propfindXml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>$expectedPath</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag>"etag-v1"</D:getetag>
        <D:getcontentlength>4</D:getcontentlength>
      </D:prop>
    </D:propstat>
  </D:response>
</D:multistatus>''';
            return http.StreamedResponse(
              Stream.value(utf8.encode(propfindXml)),
              207,
            );
          }
          if (req.method == 'GET') {
            expect(req.url.path, expectedPath);
            expect(req.url.toString(), isNot(contains('%25')));
            return http.StreamedResponse(
              Stream.value(Uint8List.fromList([1, 2, 3, 4])),
              200,
              headers: {'etag': '"etag-v1"'},
            );
          }
          if (req.method == 'PUT') {
            expect(req.url.path, expectedPath);
            expect(req.url.toString(), isNot(contains('%25')));
            return http.StreamedResponse(const Stream.empty(), 204);
          }
          if (req.method == 'HEAD') {
            expect(req.url.path, expectedPath);
            expect(req.url.toString(), isNot(contains('%25')));
            return http.StreamedResponse(
              const Stream.empty(),
              200,
              headers: {'etag': '"etag-v2"'},
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });

        final svc = WebDavSyncService(httpClient: mockClient);
        addTearDown(svc.close);

        final files = await svc.listPortfolioFiles(
          baseUrl: baseUrl,
          username: 'alice',
          password: 'secret',
        );
        expect(files, hasLength(1));
        expect(files.single.name, 'My Portfolio épargne.portfolio');
        expect(files.single.href, expectedPath);

        final (bytes, dlEtag) = await svc.downloadFile(
          baseUrl: baseUrl,
          fileHrefOrName: files.single.href,
          username: 'alice',
          password: 'secret',
        );
        expect(bytes, [1, 2, 3, 4]);
        expect(dlEtag, '"etag-v1"');

        final putEtag = await svc.uploadFile(
          baseUrl: baseUrl,
          fileName: files.single.href,
          bytes: Uint8List.fromList([5, 6, 7]),
          username: 'alice',
          password: 'secret',
          expectedEtag: dlEtag,
        );
        expect(putEtag, '"etag-v2"');

        expect(requestedUris['GET']!.path, expectedPath);
        expect(requestedUris['PUT']!.path, expectedPath);
        expect(requestedUris['HEAD']!.path, expectedPath);
      },
    );

    test('Encodes unencoded leading-slash paths once and still blocks scheme-relative SSRF', () async {
      Uri? captured;
      final mockClient = MockClient.streaming((req, _) async {
        captured = req.url;
        return http.StreamedResponse(Stream.value([9]), 200);
      });
      final svc = WebDavSyncService(httpClient: mockClient);
      addTearDown(svc.close);

      await svc.downloadFile(
        baseUrl: 'https://cloud.example.com/dav/',
        fileHrefOrName: '/dav/Dossier été/Mon Portefeuille.portfolio',
        username: 'u',
        password: 'p',
      );
      expect(captured!.path, '/dav/Dossier%20%C3%A9t%C3%A9/Mon%20Portefeuille.portfolio');
      expect(captured.toString(), isNot(contains('%25')));

      // Scheme-relative SSRF (`//evil.example.com/...`) must still be rejected!
      await expectLater(
        () => svc.downloadFile(
          baseUrl: 'https://cloud.example.com/dav/',
          fileHrefOrName: '//evil.example.com/steal.portfolio',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('TransactionEditorScreen Bank Transfer Editing', () {
    Widget wrapEditor({
      required PortfolioStorageRepository repo,
      required PortfolioController controller,
      required UnifiedTransaction existing,
    }) {
      AppFormatters.defaultLocale = 'en_US';
      return ProviderScope(
        overrides: [
          useIsolateAnalyticsProvider.overrideWithValue(false),
          storageRepositoryProvider.overrideWithValue(repo),
          portfolioProvider.overrideWith((_) => controller),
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
          home: TransactionEditorScreen(existing: existing),
        ),
      );
    }

    testWidgets(
      'Editing an existing transfer A -> C preserves destination Account C instead of redirecting to Account B',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late PortfolioController ctrl;

        final accA = Account(uuid: 'acc-a', name: 'Account A', currencyCode: 'EUR');
        final accB = Account(uuid: 'acc-b', name: 'Account B', currencyCode: 'EUR');
        final accC = Account(uuid: 'acc-c', name: 'Account C', currencyCode: 'EUR');
        final outTx = AccountTransaction(
          uuid: 'tx-out',
          date: DateTime(2026, 5, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          type: AccountTransactionType.transferOut,
          note: 'Initial A to C',
        );
        final inTx = AccountTransaction(
          uuid: 'tx-in',
          date: DateTime(2026, 5, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(500.0),
          type: AccountTransactionType.transferIn,
          note: 'Initial A to C',
        );
        final cross = CrossEntryRef(
          type: CrossEntryType.accountTransfer,
          accountFromUuid: accA.uuid,
          accountFromTxUuid: outTx.uuid,
          accountToUuid: accC.uuid,
          accountToTxUuid: inTx.uuid,
        );
        outTx.crossEntry = cross;
        inTx.crossEntry = cross;
        accA.transactions.add(outTx);
        accC.transactions.add(inTx);

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [accA, accB, accC],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_transfer_edit_');
          repo = PortfolioStorageRepository(baseDirOverride: tempDir);
          final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
          await repo.importBytes(displayName: 'Transfer Test', bytes: bytes);
          ctrl = PortfolioController(
            repo,
            LiveQuoteService(),
            GoogleDriveSyncService(),
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        final liveClient = ctrl.currentTestState.client!;
        final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(liveClient);
        final transferOutUnified = unified.firstWhere((u) => u.accountTx?.uuid == 'tx-out');

        await tester.pumpWidget(
          wrapEditor(
            repo: repo,
            controller: ctrl,
            existing: transferOutUnified,
          ),
        );
        await tester.pumpAndSettle();

        // Target dropdown must be initialized to Account C, NOT Account B!
        expect(find.text('Account A (EUR)'), findsOneWidget);
        expect(find.text('Account C (EUR)'), findsOneWidget);
        expect(find.text('Account B (EUR)'), findsNothing);

        // Edit the note and amount without touching the account dropdowns, then save.
        await tester.enterText(find.widgetWithText(TextFormField, '500.00'), '750.00');
        await tester.enterText(find.widgetWithText(TextFormField, 'Initial A to C'), 'Updated A to C');
        await tester.pump();

        final saveBtn = find.byType(FilledButton);
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump();

        final updatedClient = ctrl.currentTestState.client!;
        final liveA = updatedClient.findAccountByUuid('acc-a')!;
        final liveB = updatedClient.findAccountByUuid('acc-b')!;
        final liveC = updatedClient.findAccountByUuid('acc-c')!;

        expect(liveA.transactions, hasLength(1));
        expect(liveA.transactions.single.amount, closeTo(750.0, 1e-6));
        expect(liveA.transactions.single.note, 'Updated A to C');
        expect(liveA.transactions.single.crossEntry?.accountToUuid, 'acc-c');

        // Account B must remain completely untouched!
        expect(liveB.transactions, isEmpty);

        // Account C must receive the updated paired transferIn!
        expect(liveC.transactions, hasLength(1));
        expect(liveC.transactions.single.type, AccountTransactionType.transferIn);
        expect(liveC.transactions.single.amount, closeTo(750.0, 1e-6));
        expect(liveC.transactions.single.note, 'Updated A to C');
        expect(liveC.transactions.single.crossEntry?.accountFromUuid, 'acc-a');
      },
    );

    testWidgets(
      'Editing a transfer sourced from accounts[1] (B -> C) renders cleanly without dropdown assertion error and swaps target if source changes to C',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late PortfolioController ctrl;

        final accA = Account(uuid: 'acc-a', name: 'Account A', currencyCode: 'EUR');
        final accB = Account(uuid: 'acc-b', name: 'Account B', currencyCode: 'EUR');
        final accC = Account(uuid: 'acc-c', name: 'Account C', currencyCode: 'EUR');
        final outTx = AccountTransaction(
          uuid: 'tx-bc-out',
          date: DateTime(2026, 5, 11),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(200.0),
          type: AccountTransactionType.transferOut,
        );
        final inTx = AccountTransaction(
          uuid: 'tx-bc-in',
          date: DateTime(2026, 5, 11),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(200.0),
          type: AccountTransactionType.transferIn,
        );
        final cross = CrossEntryRef(
          type: CrossEntryType.accountTransfer,
          accountFromUuid: accB.uuid,
          accountFromTxUuid: outTx.uuid,
          accountToUuid: accC.uuid,
          accountToTxUuid: inTx.uuid,
        );
        outTx.crossEntry = cross;
        inTx.crossEntry = cross;
        accB.transactions.add(outTx);
        accC.transactions.add(inTx);

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [accA, accB, accC],
          portfolios: [Portfolio(uuid: 'port-1', name: 'Main')],
        );

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_transfer_bc_');
          repo = PortfolioStorageRepository(baseDirOverride: tempDir);
          final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
          await repo.importBytes(displayName: 'Transfer BC', bytes: bytes);
          ctrl = PortfolioController(
            repo,
            LiveQuoteService(),
            GoogleDriveSyncService(),
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        final liveClient = ctrl.currentTestState.client!;
        final unified = PortfolioAnalyticsEngine.buildUnifiedTransactions(liveClient);
        final transferOutUnified = unified.firstWhere((u) => u.accountTx?.uuid == 'tx-bc-out');

        await tester.pumpWidget(
          wrapEditor(
            repo: repo,
            controller: ctrl,
            existing: transferOutUnified,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Account B (EUR)'), findsOneWidget);
        expect(find.text('Account C (EUR)'), findsOneWidget);

        // Change Source Account from B to C -> target must cleanly swap to B without crashing!
        await tester.tap(find.text('Account B (EUR)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Account C (EUR)').last);
        await tester.pumpAndSettle();

        expect(find.text('Account C (EUR)'), findsOneWidget);
        expect(find.text('Account B (EUR)'), findsOneWidget);
      },
    );
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get currentTestState => state;
}
