import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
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
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/quotes/quote_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_crypto.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_protobuf_codec.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/accounts/accounts_and_plans_screen.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

class _SignalingPortfolioFilesService extends PortfolioFilesService {
  final PortfolioController _ctrl;

  _SignalingPortfolioFilesService(this._ctrl) : super(_ctrl);

  final Map<String, List<Completer<void>>> _waiters = {};

  Future<void> waitForNextSnapshotLoad(String entryId) {
    final c = Completer<void>();
    _waiters.putIfAbsent(entryId, () => []).add(c);
    return c.future;
  }

  @override
  Future<List<SnapshotFileInfo>> listSnapshotInfosForActive() async {
    final entryId = _ctrl.currentState.activeEntry?.id;
    final result = await super.listSnapshotInfosForActive();
    if (entryId != null) {
      final list = _waiters.remove(entryId);
      if (list != null) {
        for (final c in list) {
          if (!c.isCompleted) c.complete();
        }
      }
    }
    return result;
  }
}

class _InMemoryVault extends SecureVaultService {
  final Map<String, String> _passwords = {};
  String? _alertsJson;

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

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => null;

  @override
  Future<void> savePriceAlertsJson(String json) async {
    _alertsJson = json;
  }

  @override
  Future<String?> readPriceAlertsJson() async => _alertsJson;
}

class _FailingSaveStorageRepository extends PortfolioStorageRepository {
  bool failNextSave = false;
  Completer<void>? saveEntered;
  Completer<void>? allowSaveToProceed;

  _FailingSaveStorageRepository({super.baseDirOverride});

  @override
  Future<PortfolioFileEntry> saveClient(
    PortfolioFileEntry entry,
    PortfolioClient client, {
    String? password,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) async {
    if (saveEntered != null && !saveEntered!.isCompleted) {
      saveEntered!.complete();
    }
    if (allowSaveToProceed != null) {
      await allowSaveToProceed!.future;
    }
    if (failNextSave) {
      failNextSave = false;
      throw const FileSystemException('Simulated disk save failure');
    }
    return super.saveClient(
      entry,
      client,
      password: password,
      forceOverwriteSaf: forceOverwriteSaf,
      includeCachedQuotes: includeCachedQuotes,
    );
  }
}

class _SlowQuoteService extends LiveQuoteService {
  final Completer<void> started = Completer<void>();
  final Completer<void> finish = Completer<void>();

  @override
  Future<QuoteUpdateSummary> updateAllQuotes(PortfolioClient client) async {
    if (!started.isCompleted) started.complete();
    await finish.future;
    return QuoteUpdateSummary(updatedSecurities: 0, updatedFxPairs: 0, errors: const []);
  }
}

class _TestDriveSession implements DriveApiSession {
  final DriveFileSummary metadata;
  final Future<(DriveFileSummary, Uint8List)> Function(String fileId)? onDownload;

  _TestDriveSession({
    required this.metadata,
    this.onDownload,
  });

  @override
  Future<List<DriveFileSummary>> listPortfolioFiles() async => [metadata];

  @override
  Future<DriveFileSummary> getFileMetadata(String fileId, {String fallbackName = ''}) async =>
      metadata;

  @override
  Future<(DriveFileSummary, Uint8List)> downloadFile(
    String fileId, {
    int maxBytes = GoogleDriveTransport.maxDownloadBytes,
  }) async {
    if (onDownload != null) return onDownload!(fileId);
    return (metadata, Uint8List(0));
  }

  @override
  Future<DriveFileSummary> uploadNewFile(String fileName, Uint8List bytes) async => metadata;

  @override
  Future<DriveFileSummary> updateExistingFile(
    String fileId,
    Uint8List bytes, {
    String? ifMatchEtag,
    String? expectedMd5,
    String? expectedVersion,
  }) async {
    return metadata;
  }

  @override
  void close() {}
}

class _TestDriveTransport implements GoogleDriveTransport {
  final DriveApiSession Function() sessionFactory;

  _TestDriveTransport(this.sessionFactory);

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
  Future<DriveApiSession?> openSession() async => sessionFactory();
}

// Minimal raw protobuf writer helpers for crafting wire-level test payloads.
void _writeVarint(BytesBuilder b, int value) {
  var v = value;
  while (true) {
    if ((v & ~0x7F) == 0) {
      b.addByte(v & 0x7F);
      return;
    }
    b.addByte((v & 0x7F) | 0x80);
    v = v >>> 7;
  }
}

void _writeVarintField(BytesBuilder b, int field, int value) {
  _writeVarint(b, (field << 3) | 0);
  _writeVarint(b, value);
}

void _writeBytesField(BytesBuilder b, int field, Uint8List bytes) {
  _writeVarint(b, (field << 3) | 2);
  _writeVarint(b, bytes.length);
  b.add(bytes);
}

void _writeStringField(BytesBuilder b, int field, String value) {
  _writeBytesField(b, field, Uint8List.fromList(utf8.encode(value)));
}

Uint8List _wrapPClient(Uint8List body) {
  final out = BytesBuilder(copy: false)
    ..add(PortfolioProtobufCodec.magicHeader)
    ..add(body);
  return out.toBytes();
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('fr_FR');
    await initializeDateFormatting('de_DE');
  });

  group('1. Settings Stale Snapshots & 1-Tap Delete Confirmation Guards', () {
    Widget wrapScreen({
      required Widget child,
      required PortfolioStorageRepository repo,
      required PortfolioController controller,
      required SecureVaultService vault,
      PriceAlertsNotifier? alertsNotifier,
      PortfolioFilesService? filesService,
    }) {
      AppFormatters.defaultLocale = 'en_US';
      return ProviderScope(
        overrides: [
          useIsolateAnalyticsProvider.overrideWithValue(false),
          storageRepositoryProvider.overrideWithValue(repo),
          secureVaultProvider.overrideWithValue(vault),
          portfolioProvider.overrideWith((_) => controller),
          if (filesService != null)
            portfolioFilesProvider.overrideWithValue(filesService),
          if (alertsNotifier != null)
            priceAlertsProvider.overrideWith((_) => alertsNotifier),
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
          home: child,
        ),
      );
    }

    testWidgets(
      'Switching portfolios in Settings reloads snapshots (never shows A snapshots on B) and deleting portfolio requires confirmation',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late PortfolioController ctrl;
        final vault = _InMemoryVault();
        late PortfolioFileEntry entryA;
        late PortfolioFileEntry entryB;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_settings_snap_');
          repo = PortfolioStorageRepository(
            baseDirOverride: tempDir,
            backupExclusionOverride: (_) async => true,
          );
          final clientA = PortfolioClient(
            baseCurrency: 'EUR',
            accounts: [Account(uuid: 'acc-a', name: 'Cash A', currencyCode: 'EUR')],
          );
          final clientB = PortfolioClient(
            baseCurrency: 'USD',
            accounts: [Account(uuid: 'acc-b', name: 'Cash B', currencyCode: 'USD')],
          );
          (entryA, _) = await repo.importBytes(
            displayName: 'Portfolio Alpha',
            bytes: PortfolioXmlCodec.encodeBytes(clientA, format: PortfolioFileFormat.zip),
          );
          await repo.createManualBackup(entryA);
          (entryB, _) = await repo.importBytes(
            displayName: 'Portfolio Beta',
            bytes: PortfolioXmlCodec.encodeBytes(clientB, format: PortfolioFileFormat.zip),
          );
          await repo.setActivePortfolioId(entryA.id);
          ctrl = PortfolioController(
            storage: repo,
            vault: vault,
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        Future<void> pumpUntilSignal(Future<void> signal) async {
          var done = false;
          Object? err;
          StackTrace? st;
          unawaited(
            signal.then(
              (_) => done = true,
              onError: (Object e, StackTrace s) {
                err = e;
                st = s;
                done = true;
              },
            ),
          );
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (!done) {
            if (DateTime.now().isAfter(deadline)) {
              throw TimeoutException('Timed out waiting for async UI signal');
            }
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump();
          }
          if (err != null) {
            Error.throwWithStackTrace(err!, st ?? StackTrace.current);
          }
        }

        final filesService = _SignalingPortfolioFilesService(ctrl);
        final alphaSnapshotsLoaded = filesService.waitForNextSnapshotLoad(entryA.id);

        await tester.pumpWidget(
          wrapScreen(
            child: const SettingsAndSyncScreen(),
            repo: repo,
            controller: ctrl,
            vault: vault,
            filesService: filesService,
          ),
        );
        await pumpUntilSignal(alphaSnapshotsLoaded);
        await tester.pumpAndSettle();

        // Scroll to Local Snapshots: Portfolio Alpha has 1 snapshot -> Restore button visible.
        await tester.scrollUntilVisible(
          find.text('Restore'),
          300,
          maxScrolls: 100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Local snapshots (1/5)'), findsOneWidget);
        expect(find.text('Restore'), findsOneWidget);

        // Scroll back to Portfolio Beta and switch to it.
        await tester.scrollUntilVisible(
          find.text('Portfolio Beta'),
          -300,
          maxScrolls: 100,
          scrollable: find.byType(Scrollable).first,
        );
        final switchedToBeta = Completer<void>();
        final removeSwitchListener = ctrl.addListener(
          (s) {
            if (s.activeEntry?.id == entryB.id && !s.isLoading && !switchedToBeta.isCompleted) {
              switchedToBeta.complete();
            }
          },
          fireImmediately: false,
        );
        final betaSnapshotsLoaded = filesService.waitForNextSnapshotLoad(entryB.id);
        try {
          await tester.tap(find.text('Portfolio Beta'));
          await pumpUntilSignal(switchedToBeta.future);
          await pumpUntilSignal(betaSnapshotsLoaded);
        } finally {
          removeSwitchListener();
        }
        await tester.pumpAndSettle();

        expect(ctrl.testState.activeEntry?.id, entryB.id);

        // Scroll to Local Snapshots: Portfolio Beta has 0 snapshots -> Restore button MUST be gone!
        await tester.scrollUntilVisible(
          find.textContaining('Local snapshots'),
          300,
          maxScrolls: 100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Restore'), findsNothing);

        // Defense-in-depth: storage refuses restoring Alpha's .bak onto Beta directly!
        final alphaBackups = await tester.runAsync(() => repo.listBackupsFor(entryA.id));
        expect(alphaBackups, hasLength(1));
        Object? restoreError;
        await pumpUntilSignal(
          repo.restoreBackup(entryB, alphaBackups!.first).then<void>(
            (_) {},
            onError: (Object e, StackTrace _) {
              restoreError = e;
            },
          ),
        );
        expect(restoreError, isA<ArgumentError>());

        // 1-tap delete guard: tapping trash icon opens confirmation dialog, Cancel keeps file intact.
        await tester.scrollUntilVisible(
          find.text('Portfolio Alpha'),
          -300,
          maxScrolls: 100,
          scrollable: find.byType(Scrollable).first,
        );
        final deleteIcons = find.byIcon(Icons.delete_outline_rounded);
        expect(deleteIcons, findsWidgets);
        await tester.ensureVisible(deleteIcons.first);
        await tester.pumpAndSettle();
        await tester.tap(deleteIcons.first);
        await tester.pumpAndSettle();

        expect(find.text('Delete portfolio?'), findsOneWidget);
        expect(ctrl.testState.entries, hasLength(2));

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(ctrl.testState.entries, hasLength(2));
      },
    );

    testWidgets(
      'Deleting a watchlist requires confirmation dialog',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late PortfolioController ctrl;
        final vault = _InMemoryVault();

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_del_wl_confirm_');
          repo = PortfolioStorageRepository(baseDirOverride: tempDir);
          final sec = Security(uuid: 'sec-1', name: 'Apple Inc', currencyCode: 'USD');
          final client = PortfolioClient(
            baseCurrency: 'EUR',
            securities: [sec],
            watchlists: [Watchlist(name: 'Tech Watchlist', securityUuids: [sec.uuid])],
            accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
          );
          await repo.importBytes(
            displayName: 'Confirm Test',
            bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip),
          );
          ctrl = PortfolioController(
            storage: repo,
            vault: vault,
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        await tester.pumpWidget(
          wrapScreen(
            child: const AccountsAndPlansScreen(initialTab: 3),
            repo: repo,
            controller: ctrl,
            vault: vault,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Tech Watchlist'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.delete_outline_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Delete watchlist?'), findsOneWidget);
        expect(ctrl.testState.client!.watchlists, hasLength(1));

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(ctrl.testState.client!.watchlists, hasLength(1));
      },
    );

    testWidgets(
      'Deleting a price alert requires confirmation dialog',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late PortfolioController ctrl;
        final vault = _InMemoryVault();

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_del_alert_confirm_');
          repo = PortfolioStorageRepository(baseDirOverride: tempDir);
          final sec = Security(uuid: 'sec-1', name: 'Apple Inc', currencyCode: 'USD');
          final client = PortfolioClient(
            baseCurrency: 'EUR',
            securities: [sec],
            accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
          );
          await repo.importBytes(
            displayName: 'Alert Confirm Test',
            bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip),
          );
          ctrl = PortfolioController(
            storage: repo,
            vault: vault,
            autoInit: false,
          );
          await ctrl.initialize();
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        final alertsNotifier = PriceAlertsNotifier(vault: vault);
        await tester.runAsync(
          () => alertsNotifier.addRule(
            PriceAlertRule(
              id: 'alert-1',
              securityUuid: 'sec-1',
              targetPrice: 250.0,
              triggerAbove: true,
            ),
          ),
        );
        await tester.pumpWidget(
          wrapScreen(
            child: const AlertsScreen(),
            repo: repo,
            controller: ctrl,
            vault: vault,
            alertsNotifier: alertsNotifier,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Apple Inc'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.delete_outline_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Delete price alert?'), findsOneWidget);
        expect(alertsNotifier.debugRules, hasLength(1));

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(alertsNotifier.debugRules, hasLength(1));
      },
    );
  });

  group('2-4. Protobuf Integrity, Wire Validation, Metadata & Taxonomy Cycles', () {
    test('Unpaired account BUY=0 / SELL=1 round-trip accurately and future typeInt >= 15 throws FormatException', () {
      final acc = Account(
        uuid: 'acc-1',
        name: 'Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            uuid: 'tx-unpaired-buy',
            date: DateTime(2025, 4, 1, 9, 30),
            currencyCode: 'EUR',
            amountRaw: 50000,
            type: AccountTransactionType.buy,
          ),
          AccountTransaction(
            uuid: 'tx-unpaired-sell',
            date: DateTime(2025, 4, 2, 10, 0),
            currencyCode: 'EUR',
            amountRaw: 25000,
            type: AccountTransactionType.sell,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final decoded = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));

      final txs = decoded.findAccountByUuid('acc-1')!.transactions;
      expect(txs, hasLength(2));
      expect(txs[0].type, AccountTransactionType.buy);
      expect(txs[0].type.isCredit, isFalse);
      expect(txs[1].type, AccountTransactionType.sell);
      expect(txs[1].type.isCredit, isTrue);

      // Craft PClient with a transaction having future typeInt = 15 -> must fail closed!
      final accMsg = BytesBuilder();
      _writeStringField(accMsg, 1, 'acc-future');
      _writeStringField(accMsg, 2, 'Cash');
      _writeStringField(accMsg, 3, 'EUR');

      final txMsg = BytesBuilder();
      _writeStringField(txMsg, 1, 'tx-future');
      _writeVarintField(txMsg, 2, 15); // unknown future PP Desktop tx type
      _writeStringField(txMsg, 3, 'acc-future');
      _writeStringField(txMsg, 10, 'EUR');
      _writeVarintField(txMsg, 11, 10000);

      final pClient = BytesBuilder();
      _writeBytesField(pClient, 3, accMsg.toBytes());
      _writeBytesField(pClient, 5, txMsg.toBytes());

      expect(
        () => PortfolioProtobufCodec.decode(_wrapPClient(pClient.toBytes())),
        throwsA(isA<FormatException>()),
      );
    });

    test('Account ClassificationAssignment preserves unknown protobuf fields across round-trip', () {
      final unknownField = BytesBuilder();
      _writeStringField(unknownField, 14, 'desktop-account-assign-meta');
      final rawUnknown = unknownField.toBytes();

      final acc = Account(uuid: 'acc-meta', name: 'Broker Cash', currencyCode: 'EUR');
      final tax = Taxonomy(
        id: 'tax-meta',
        name: 'Cash Taxonomy',
        root: Classification(
          id: 'cls-root',
          name: 'Root',
          weight: 10000,
          assignments: [
            ClassificationAssignment(
              vehicleType: InvestmentVehicleType.account,
              vehicleUuid: acc.uuid,
              weight: 10000,
              rank: 1,
              preservedProtobufFields: [rawUnknown],
            ),
          ],
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        taxonomies: [tax],
      );

      final rt1 = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(client));
      final assign1 = rt1.taxonomies.single.root.assignments.single;
      expect(assign1.vehicleType, InvestmentVehicleType.account);
      expect(assign1.preservedProtobufFields, hasLength(1));
      expect(assign1.preservedProtobufFields.single, equals(rawUnknown));

      final rt2 = PortfolioProtobufCodec.decode(PortfolioProtobufCodec.encode(rt1));
      expect(
        rt2.taxonomies.single.root.assignments.single.preservedProtobufFields.single,
        equals(rawUnknown),
      );
    });

    test('Protobuf decoder rejects wire-type mismatches with FormatException', () {
      // Field 12 on PClient is baseCurrency (string -> wire type 2), send wire type 0 (varint)
      final badClient = BytesBuilder();
      _writeVarintField(badClient, 12, 42);
      expect(
        () => PortfolioProtobufCodec.decode(_wrapPClient(badClient.toBytes())),
        throwsA(isA<FormatException>()),
      );

      // Field 1 on PSecurity is uuid (string -> wire type 2), send wire type 0 (varint)
      final badSec = BytesBuilder();
      _writeVarintField(badSec, 1, 99);
      final pClientWithBadSec = BytesBuilder();
      _writeBytesField(pClientWithBadSec, 2, badSec.toBytes());
      expect(
        () => PortfolioProtobufCodec.decode(_wrapPClient(pClientWithBadSec.toBytes())),
        throwsA(isA<FormatException>()),
      );
    });

    test('Taxonomy decoder preserves multi-root & orphan classifications and handles cycles without StackOverflow', () {
      Uint8List buildCls(String id, String? parentId, String name) {
        final b = BytesBuilder();
        _writeStringField(b, 1, id);
        if (parentId != null) _writeStringField(b, 2, parentId);
        _writeStringField(b, 3, name);
        return b.toBytes();
      }

      // Case A: multi-root + orphan
      final taxMulti = BytesBuilder();
      _writeStringField(taxMulti, 1, 'tax-multi');
      _writeStringField(taxMulti, 2, 'Multi');
      _writeBytesField(taxMulti, 5, buildCls('r1', null, 'Root 1'));
      _writeBytesField(taxMulti, 5, buildCls('r2', null, 'Root 2'));
      _writeBytesField(taxMulti, 5, buildCls('orph', 'missing-parent', 'Orphan'));

      // Case B: pure cycle (A -> B -> A) + self-cycle (C -> C)
      final taxCycle = BytesBuilder();
      _writeStringField(taxCycle, 1, 'tax-cycle');
      _writeStringField(taxCycle, 2, 'Cyclic');
      _writeBytesField(taxCycle, 5, buildCls('a', 'b', 'Node A'));
      _writeBytesField(taxCycle, 5, buildCls('b', 'a', 'Node B'));
      _writeBytesField(taxCycle, 5, buildCls('c', 'c', 'Self Cycle C'));

      final pClient = BytesBuilder();
      _writeBytesField(pClient, 8, taxMulti.toBytes());
      _writeBytesField(pClient, 8, taxCycle.toBytes());

      final decoded = PortfolioProtobufCodec.decode(_wrapPClient(pClient.toBytes()));
      expect(decoded.taxonomies, hasLength(2));

      Set<String> collectNames(Classification root) {
        final names = <String>{root.name};
        for (final child in root.children) {
          names.addAll(collectNames(child));
        }
        return names;
      }

      expect(collectNames(decoded.taxonomies[0].root), containsAll(['Root 1', 'Root 2', 'Orphan']));
      expect(
        collectNames(decoded.taxonomies[1].root),
        containsAll(['Node A', 'Node B', 'Self Cycle C']),
      );

      // Re-encoding must also succeed without StackOverflow!
      final reEncoded = PortfolioProtobufCodec.encode(decoded);
      expect(PortfolioProtobufCodec.isProtobufPayload(reEncoded), isTrue);
    });
  });

  group('5-7. XML Dates, CDATA, Whitespace, Unresolved Refs, Watchlist/Plan Tokens, Zip-Slip & Crypto', () {
    test('XML preserves transaction seconds and parses legacy XStream UTC dates instead of DateTime.now()', () {
      const legacyXml = '''<?xml version="1.0" encoding="UTF-8"?>
<client>
  <version>38</version>
  <baseCurrency>EUR</baseCurrency>
  <securities/>
  <watchlists/>
  <accounts>
    <account>
      <uuid>acc-legacy</uuid>
      <name>Legacy Cash</name>
      <currencyCode>EUR</currencyCode>
      <isRetired>false</isRetired>
      <transactions>
        <account-transaction>
          <uuid>tx-legacy-utc</uuid>
          <date>2018-05-01 00:00:00.0 UTC</date>
          <currencyCode>EUR</currencyCode>
          <amount>10000</amount>
          <shares>0</shares>
          <type>DEPOSIT</type>
        </account-transaction>
        <account-transaction>
          <uuid>tx-with-seconds</uuid>
          <date>2024-11-15T14:22:37</date>
          <currencyCode>EUR</currencyCode>
          <amount>20000</amount>
          <shares>0</shares>
          <type>DEPOSIT</type>
        </account-transaction>
      </transactions>
    </account>
  </accounts>
  <portfolios/>
  <plans/>
  <taxonomies/>
  <properties/>
</client>''';

      final decoded = PortfolioXmlCodec.decodeXml(legacyXml);
      final txs = decoded.accounts.single.transactions;
      expect(txs[0].date.year, 2018);
      expect(txs[0].date.month, 5);
      expect(txs[0].date.day, 1);
      expect(txs[1].date, DateTime(2024, 11, 15, 14, 22, 37));

      final encoded = PortfolioXmlCodec.encodeXml(decoded);
      expect(encoded, contains('<date>2024-11-15T14:22:37</date>'));
      final reparsed = PortfolioXmlCodec.decodeXml(encoded);
      expect(reparsed.accounts.single.transactions[1].date.second, 37);

      // Unparseable non-empty <date> must throw FormatException, NEVER DateTime.now().
      final badDateXml = legacyXml.replaceFirst('2018-05-01 00:00:00.0 UTC', 'not-a-valid-date');
      expect(() => PortfolioXmlCodec.decodeXml(badDateXml), throwsA(isA<FormatException>()));
    });

    test('XML preserves CDATA, whitespace-only <string> </string>, fails on unresolved nested ref, and keeps Watchlist/Plan refs stable after deleting item 0', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<client id="1">
  <version>69</version>
  <baseCurrency>EUR</baseCurrency>
  <securities id="2">
    <security id="3">
      <uuid>sec-1</uuid>
      <name>MSCI World</name>
      <currencyCode>EUR</currencyCode>
      <prices id="4"/>
      <isRetired>false</isRetired>
    </security>
  </securities>
  <watchlists id="5">
    <watchlist id="6">
      <name>Watchlist Zero</name>
      <securities id="7"/>
    </watchlist>
    <watchlist id="8">
      <name>Watchlist One</name>
      <securities id="9">
        <security reference="3"/>
      </securities>
    </watchlist>
  </watchlists>
  <accounts id="10"/>
  <portfolios id="11"/>
  <plans id="12">
    <plan id="13">
      <name>Plan Zero</name>
      <autoGenerate>false</autoGenerate>
      <date>2024-01-01</date>
      <interval>1</interval>
      <amount>10000</amount>
      <fees>0</fees>
      <taxes>0</taxes>
      <transactions id="14"/>
    </plan>
    <plan id="15">
      <name>Plan One</name>
      <autoGenerate>false</autoGenerate>
      <date>2024-02-01</date>
      <interval>1</interval>
      <amount>20000</amount>
      <fees>0</fees>
      <taxes>0</taxes>
      <transactions id="16"/>
    </plan>
  </plans>
  <taxonomies id="17"/>
  <dashboards id="18">
    <dashboard id="19">
      <name>Main</name>
      <delimiter><string> </string></delimiter>
      <rawScript><![CDATA[if (a < b && c > 0) return "ok";]]></rawScript>
      <deletedWatchlistRef reference="6"/>
      <keptWatchlistRef reference="8"/>
      <deletedPlanRef reference="13"/>
      <keptPlanRef reference="15"/>
    </dashboard>
  </dashboards>
  <properties id="20"/>
</client>''';

      final client = PortfolioXmlCodec.decodeXml(xml);
      // Delete Watchlist Zero and Plan Zero!
      client.watchlists.removeAt(0);
      client.plans.removeAt(0);

      final encoded = PortfolioXmlCodec.encodeXml(client);
      expect(encoded, contains('<string> </string>'));
      expect(encoded, contains('<![CDATA[if (a < b && c > 0) return "ok";]]>'));

      final doc = XmlDocument.parse(encoded);
      final dash = doc.rootElement.getElement('dashboards')!.getElement('dashboard')!;
      // Deleted item 0 references MUST be omitted (NEVER repointed to item 1)!
      expect(dash.getElement('deletedWatchlistRef'), isNull);
      expect(dash.getElement('deletedPlanRef'), isNull);
      // Surviving item 1 references MUST still resolve to Watchlist One / Plan One!
      expect(
        dash.getElement('keptWatchlistRef')?.getAttribute('reference'),
        '../../../watchlists/watchlist',
      );
      expect(
        dash.getElement('keptPlanRef')?.getAttribute('reference'),
        '../../../plans/plan',
      );

      // Second round-trip still preserves CDATA and whitespace-only <string> </string>
      final encoded2 = PortfolioXmlCodec.encodeXml(PortfolioXmlCodec.decodeXml(encoded));
      expect(encoded2, equals(encoded));

      // Unresolved nested XStream reference in <dashboards> must throw FormatException
      final brokenNestedRefXml = xml.replaceFirst(
        '<deletedWatchlistRef reference="6"/>',
        '<brokenNestedRef reference="9999"/>',
      );
      expect(() => PortfolioXmlCodec.decodeXml(brokenNestedRefXml), throwsA(isA<FormatException>()));
    });

    test('Zip-Slip entry names are rejected on both decode and encode, and unknown crypto method byte fails closed', () {
      final dummyClient = PortfolioClient(baseCurrency: 'EUR');
      final xmlBytes = utf8.encode(PortfolioXmlCodec.encodeXml(dummyClient));

      // Encode rejections
      expect(
        () => PortfolioXmlCodec.encodeBytes(dummyClient, zipEntryName: '../escape.xml'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => PortfolioXmlCodec.encodeBytes(dummyClient, zipEntryName: '/etc/data.xml'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => PortfolioXmlCodec.encodeBytes(dummyClient, zipEntryName: r'dir\..\evil.xml'),
        throwsA(isA<FormatException>()),
      );

      // Decode rejection: craft malicious ZIP containing ../evil.xml
      final badArchive = Archive()..addFile(ArchiveFile('../evil.xml', xmlBytes.length, xmlBytes));
      final badZipBytes = Uint8List.fromList(ZipEncoder().encode(badArchive));
      expect(
        () => PortfolioXmlCodec.decodeBytes(badZipBytes),
        throwsA(isA<FormatException>()),
      );

      // Unknown encryption method byte (e.g. 2) must throw FormatException instead of AES-128 fallback
      final validZip = PortfolioXmlCodec.encodeBytes(dummyClient, format: PortfolioFileFormat.zip);
      final encrypted = PortfolioCrypto.encryptZipPayload(
        zipBytes: validZip,
        password: 'secret-password',
        contentType: 1,
      );
      final tampered = Uint8List.fromList(encrypted);
      tampered[PortfolioCrypto.signature.length] = 2; // unknown cipher method
      expect(
        () => PortfolioCrypto.decryptPortfolioBytes(
          encryptedBytes: tampered,
          password: 'secret-password',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('8-11. Storage SAF Atomicity, WebDAV, Google Drive, CRUD Rollback & Quote Flag', () {
    test('SAF write exception leaves localPath and in-memory state rolled back in sync (no split-brain)', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_saf_atomic_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final baseClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR')],
      );
      final initialBytes = PortfolioXmlCodec.encodeBytes(baseClient, format: PortfolioFileFormat.zip);

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => initialBytes,
        safWriterOverride: (_, _) async => throw const FileSystemException('SAF revoked'),
      );
      final (entry, _) = await repo.importBytes(
        displayName: 'SAF Atomic',
        bytes: initialBytes,
        safUri: 'content://provider/doc.portfolio',
      );
      final ctrl = PortfolioController(
        storage: repo,
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final crud = PortfolioCrudService(ctrl.mutateClient);
      await ctrl.initialize();

      final acc = ctrl.testState.client!.findAccountByUuid('acc-1')!;
      await expectLater(
        crud.addAccountTransaction(
          accountUuid: acc.uuid,
          date: DateTime(2026, 6, 1),
          type: AccountTransactionType.deposit,
          amount: 500.0,
          note: 'Must Roll Back Everywhere',
        ),
        throwsA(isA<FileSystemException>()),
      );

      // In-memory state rolled back
      expect(ctrl.testState.client!.findAccountByUuid('acc-1')!.transactions, isEmpty);
      // On-disk localPath ALSO untouched (no split-brain!)
      final diskBytes = await File(entry.localPath).readAsBytes();
      final decodedDisk = PortfolioXmlCodec.decodeBytes(diskBytes);
      expect(decodedDisk.client.findAccountByUuid('acc-1')!.transactions, isEmpty);
      expect((await repo.listEntries()).single.hasUnsyncedChanges, isFalse);
    });

    test('WebDAV avoids weak ETag 412 loops, uses If-None-Match: * on first upload, and filters <D:collection/>', () async {
      final recordedRequests = <(String method, Map<String, String> headers)>[];
      String remoteWeakEtag = 'W/"v1"';
      bool fileExistsOnFirstUpload = false;

      final mockClient = MockClient.streaming((req, _) async {
        recordedRequests.add((req.method, Map<String, String>.from(req.headers)));
        if (req.method == 'PROPFIND') {
          const propfindXml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/folder.portfolio</D:href>
    <D:propstat>
      <D:prop>
        <D:resourcetype><D:collection/></D:resourcetype>
      </D:prop>
    </D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/slash_dir.portfolio/</D:href>
    <D:propstat>
      <D:prop/>
    </D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/real.portfolio</D:href>
    <D:propstat>
      <D:prop>
        <D:getetag>W/"v1"</D:getetag>
        <D:getcontentlength>12</D:getcontentlength>
        <D:resourcetype/>
      </D:prop>
    </D:propstat>
  </D:response>
</D:multistatus>''';
          return http.StreamedResponse(Stream.value(utf8.encode(propfindXml)), 207);
        }
        if (req.method == 'HEAD') {
          return http.StreamedResponse(const Stream.empty(), 200, headers: {'etag': remoteWeakEtag});
        }
        if (req.method == 'PUT') {
          if (req.headers['If-Match']?.startsWith('W/') == true) {
            return http.StreamedResponse(const Stream.empty(), 412);
          }
          if (req.headers['If-None-Match'] == '*' && fileExistsOnFirstUpload) {
            return http.StreamedResponse(const Stream.empty(), 412);
          }
          remoteWeakEtag = 'W/"v2"';
          return http.StreamedResponse(const Stream.empty(), 204, headers: {'etag': remoteWeakEtag});
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final svc = WebDavSyncService(httpClient: mockClient);
      addTearDown(svc.close);

      // 1. PROPFIND filters out <D:collection/> and trailing-slash directories
      final listed = await svc.listPortfolioFiles(
        baseUrl: 'https://nas.example.com/dav/',
        username: 'u',
        password: 'p',
      );
      expect(listed.map((e) => e.name).toList(), ['real.portfolio']);

      // 2. Weak ETag upload must NOT send If-Match, uses HEAD check, and succeeds when unchanged
      recordedRequests.clear();
      final newEtag = await svc.uploadFile(
        baseUrl: 'https://nas.example.com/dav/',
        fileName: 'real.portfolio',
        bytes: Uint8List.fromList([1, 2, 3]),
        username: 'u',
        password: 'p',
        expectedEtag: 'W/"v1"',
      );
      expect(newEtag, 'W/"v2"');
      expect(recordedRequests.map((r) => r.$1).toList(), ['HEAD', 'PUT']);
      expect(recordedRequests[1].$2.containsKey('If-Match'), isFalse);

      // 3. Weak ETag conflict detected via HEAD when remote changed (W/"v2" != W/"v1")
      await expectLater(
        svc.uploadFile(
          baseUrl: 'https://nas.example.com/dav/',
          fileName: 'real.portfolio',
          bytes: Uint8List.fromList([4, 5]),
          username: 'u',
          password: 'p',
          expectedEtag: 'W/"v1"',
        ),
        throwsA(isA<WebDavConflictException>()),
      );

      // 4. First upload (expectedEtag: null, forceOverwrite: false) sends If-None-Match: *
      recordedRequests.clear();
      fileExistsOnFirstUpload = true;
      await expectLater(
        svc.uploadFile(
          baseUrl: 'https://nas.example.com/dav/',
          fileName: 'brand_new.portfolio',
          bytes: Uint8List.fromList([9]),
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<WebDavConflictException>()),
      );
      expect(recordedRequests.single.$2['If-None-Match'], '*');
    });

    test('Google Drive v3 downloadFile relies on MD5 integrity (never cross-representation ETag/If-Match) and updateExistingFile enforces strong & weak ETag preconditions', () async {
      final bytesV1 = Uint8List.fromList(utf8.encode('payload-v1'));
      final bytesV2 = Uint8List.fromList(utf8.encode('payload-v2'));
      final md5V1 = md5.convert(bytesV1).toString();
      final md5V2 = md5.convert(bytesV2).toString();

      int downloadMediaCalls = 0;
      bool sawIfMatchOnMedia = false;
      String? capturedUpdateIfMatch;
      int patchCalls = 0;
      bool rejectUpdate412 = true;
      String currentRemoteMetaEtag = 'W/"meta-etag-v1"';
      String currentRemoteMd5 = md5V1;
      String currentRemoteVersion = '1';
      String? mediaResponseEtag = '"unrelated-media-etag"';

      final mockHttp = MockClient.streaming((req, _) async {
        final isMedia = req.url.queryParameters['alt'] == 'media';
        if (req.method == 'GET' && !isMedia) {
          final body = jsonEncode({
            'id': 'drive-1',
            'name': 'my.portfolio',
            'md5Checksum': currentRemoteMd5,
            'modifiedTime': '2026-06-01T10:00:00.000Z',
            'size': '${(currentRemoteMd5 == md5V2 ? bytesV2 : bytesV1).length}',
            'version': currentRemoteVersion,
          });
          return http.StreamedResponse(
            Stream.value(utf8.encode(body)),
            200,
            headers: {
              'content-type': 'application/json',
              'etag': currentRemoteMetaEtag,
            },
          );
        }
        if (req.method == 'GET' && isMedia) {
          downloadMediaCalls++;
          if (req.headers.keys.any((k) => k.toLowerCase() == 'if-match')) {
            sawIfMatchOnMedia = true;
          }
          // Real Drive v3 ?alt=media may emit a distinct ETag or omit it entirely.
          final headers = <String, String>{
            'content-type': 'application/octet-stream',
            'etag': ?mediaResponseEtag,
          };
          // For test 1 (steady state v1) return bytesV1; for test 2 (skew retry) return bytesV2.
          final payload = currentRemoteMd5 == md5V1 && downloadMediaCalls == 1
              ? bytesV1
              : bytesV2;
          if (downloadMediaCalls == 2) {
            // Simulate concurrent modification completing before retry attempt 2
            currentRemoteMd5 = md5V2;
            currentRemoteMetaEtag = 'W/"meta-etag-v2"';
            currentRemoteVersion = '2';
          }
          return http.StreamedResponse(
            Stream.value(payload),
            200,
            headers: headers,
          );
        }
        if (req.method == 'PATCH') {
          patchCalls++;
          capturedUpdateIfMatch = req.headers['If-Match'];
          if (capturedUpdateIfMatch?.startsWith('W/') == true) {
            // Spec-compliant servers reject weak ETags in If-Match with 412.
            return http.StreamedResponse(
              Stream.value(utf8.encode('{"error":{"code":412,"message":"Weak ETag in If-Match"}}')),
              412,
              headers: {'content-type': 'application/json'},
            );
          }
          if (rejectUpdate412) {
            return http.StreamedResponse(
              Stream.value(utf8.encode('{"error":{"code":412,"message":"Precondition Failed"}}')),
              412,
              headers: {'content-type': 'application/json'},
            );
          }
          final body = jsonEncode({
            'id': 'drive-1',
            'name': 'my.portfolio',
            'md5Checksum': md5V2,
            'version': '3',
          });
          return http.StreamedResponse(
            Stream.value(utf8.encode(body)),
            200,
            headers: {'content-type': 'application/json', 'etag': '"etag-v3"'},
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final session = GoogleDriveTransport.createSessionForClient(mockHttp);
      addTearDown(session.close);

      // 1. Real Drive v3: distinct weak meta ETag vs different media ETag (and no If-Match on ?alt=media)
      // succeeds on attempt 1 because md5Checksum matches!
      final (summaryV1, downloadedV1) = await session.downloadFile('drive-1');
      expect(downloadMediaCalls, 1);
      expect(sawIfMatchOnMedia, isFalse);
      expect(downloadedV1, equals(bytesV1));
      expect(summaryV1.md5Checksum, md5V1);
      expect(summaryV1.etag, 'W/"meta-etag-v1"');

      // 2. Media omitted ETag + concurrent MD5 skew on attempt 1 -> retries and succeeds with v2
      mediaResponseEtag = null;
      final (summaryV2, downloadedV2) = await session.downloadFile('drive-1');
      expect(downloadMediaCalls, 3); // 1 from above + 2 for skew retry
      expect(sawIfMatchOnMedia, isFalse);
      expect(downloadedV2, equals(bytesV2));
      expect(summaryV2.md5Checksum, md5V2);
      expect(summaryV2.etag, 'W/"meta-etag-v2"');

      // 3. Strong ETag: updateExistingFile sends If-Match and throws DrivePreconditionFailedException on 412
      await expectLater(
        session.updateExistingFile('drive-1', bytesV2, ifMatchEtag: '"etag-v1"'),
        throwsA(isA<DrivePreconditionFailedException>()),
      );
      expect(capturedUpdateIfMatch, '"etag-v1"');

      // 4. Strong ETag matching succeeds and returns new ETag
      rejectUpdate412 = false;
      final updatedSummary = await session.updateExistingFile(
        'drive-1',
        bytesV2,
        ifMatchEtag: '"etag-v2"',
      );
      expect(capturedUpdateIfMatch, '"etag-v2"');
      expect(updatedSummary.etag, '"etag-v3"');

      // 5. Weak ETag conflict: MUST NOT silently drop precondition check; preflight detects stale weak ETag
      // without issuing PATCH!
      final patchesBeforeWeakConflict = patchCalls;
      currentRemoteMetaEtag = 'W/"meta-etag-v2"';
      await expectLater(
        session.updateExistingFile(
          'drive-1',
          bytesV2,
          ifMatchEtag: 'W/"meta-etag-v1"',
          expectedMd5: md5V1,
        ),
        throwsA(isA<DrivePreconditionFailedException>()),
      );
      expect(patchCalls, patchesBeforeWeakConflict);

      // 6. Weak ETag unchanged: preflight confirms match and PATCH succeeds without sending weak If-Match
      capturedUpdateIfMatch = 'sentinel';
      final weakUpdated = await session.updateExistingFile(
        'drive-1',
        bytesV2,
        ifMatchEtag: 'W/"meta-etag-v2"',
        expectedMd5: md5V2,
        expectedVersion: '2',
      );
      expect(patchCalls, patchesBeforeWeakConflict + 1);
      expect(capturedUpdateIfMatch, isNull);
      expect(weakUpdated.etag, '"etag-v3"');
    }, skip: !kGoogleDriveSupportedBuild ? 'Google Drive transport is disabled in FOSS builds' : false);

    test('GoogleDriveSyncService maps downloadFile skew and weak-ETag upload conflict to SyncStatus.conflict (not error)', () async {
      final localBytes = Uint8List.fromList(utf8.encode('local-v1'));
      final remoteBytes = Uint8List.fromList(utf8.encode('remote-v2'));
      final skewedBytes = Uint8List.fromList(utf8.encode('skewed-v3'));
      final localMd5 = md5.convert(localBytes).toString();
      final remoteMd5 = md5.convert(remoteBytes).toString();

      // Case A: persistent MD5 skew during downloadFile -> SyncStatus.conflict (never throws / SyncStatus.error)
      final skewHttp = MockClient.streaming((req, _) async {
        if (req.url.queryParameters['alt'] == 'media') {
          return http.StreamedResponse(
            Stream.value(skewedBytes),
            200,
            headers: {'content-type': 'application/octet-stream'},
          );
        }
        final body = jsonEncode({
          'id': 'drive-skew',
          'name': 'skew.portfolio',
          'md5Checksum': remoteMd5,
          'modifiedTime': '2026-06-01T10:00:00.000Z',
          'size': '${remoteBytes.length}',
          'version': '2',
        });
        return http.StreamedResponse(
          Stream.value(utf8.encode(body)),
          200,
          headers: {'content-type': 'application/json', 'etag': 'W/"v2"'},
        );
      });
      final skewDrive = GoogleDriveSyncService(
        transport: _TestDriveTransport(() => GoogleDriveTransport.createSessionForClient(skewHttp)),
      );
      final entryRemoteChanged = PortfolioFileEntry(
        id: 'e-skew',
        name: 'skew',
        localPath: '/tmp/unused.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime.utc(2026, 6, 1),
        driveFileId: 'drive-skew',
        driveLastSyncedMd5: localMd5,
      );
      final skewRes = await skewDrive.syncEntry(
        entryRemoteChanged,
        localMd5: localMd5,
        localBytes: localBytes,
      );
      expect(skewRes.status, SyncStatus.conflict);
      expect(skewRes.remoteInfo?.id, 'drive-skew');

      // Case B: Drive returns weak ETag on initial metadata, then remote changes before upload -> SyncStatus.conflict
      int metaCalls = 0;
      int patchCalls = 0;
      final weakUploadHttp = MockClient.streaming((req, _) async {
        if (req.method == 'GET') {
          metaCalls++;
          final changed = metaCalls >= 2;
          final body = jsonEncode({
            'id': 'drive-weak',
            'name': 'weak.portfolio',
            'md5Checksum': changed ? remoteMd5 : localMd5,
            'modifiedTime': '2026-06-01T10:00:00.000Z',
            'size': '${(changed ? remoteBytes : localBytes).length}',
            'version': changed ? '2' : '1',
          });
          return http.StreamedResponse(
            Stream.value(utf8.encode(body)),
            200,
            headers: {
              'content-type': 'application/json',
              'etag': changed ? 'W/"weak-v2"' : 'W/"weak-v1"',
            },
          );
        }
        if (req.method == 'PATCH') {
          patchCalls++;
          return http.StreamedResponse(const Stream.empty(), 200);
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });
      final weakUploadDrive = GoogleDriveSyncService(
        transport: _TestDriveTransport(
          () => GoogleDriveTransport.createSessionForClient(weakUploadHttp),
        ),
      );
      final entryLocalChanged = PortfolioFileEntry(
        id: 'e-weak',
        name: 'weak',
        localPath: '/tmp/unused.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime.utc(2026, 6, 1),
        driveFileId: 'drive-weak',
        driveLastSyncedMd5: localMd5,
      );
      final weakUploadRes = await weakUploadDrive.syncEntry(
        entryLocalChanged,
        localMd5: md5.convert(utf8.encode('local-edited')).toString(),
        localBytes: Uint8List.fromList(utf8.encode('local-edited')),
      );
      expect(weakUploadRes.status, SyncStatus.conflict);
      expect(patchCalls, 0);
      expect(weakUploadRes.remoteInfo?.md5Checksum, remoteMd5);
    }, skip: !kGoogleDriveSupportedBuild ? 'Google Drive transport is disabled in FOSS builds' : false);

    test('Google Drive sync drains in-flight _persistMutation so remote download never clobbers local edit (TOCTOU)', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_drive_toctou_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = _FailingSaveStorageRepository(baseDirOverride: tempDir);
      final initialClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-1', name: 'Initial Cash', currencyCode: 'EUR')],
      );
      final initialBytes = PortfolioXmlCodec.encodeBytes(initialClient, format: PortfolioFileFormat.zip);
      final initialMd5 = md5.convert(initialBytes).toString();

      final remoteClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(uuid: 'acc-r', name: 'Remote Cash', currencyCode: 'EUR')],
      );
      final remoteBytes = PortfolioXmlCodec.encodeBytes(remoteClient, format: PortfolioFileFormat.zip);
      final remoteMd5 = md5.convert(remoteBytes).toString();

      await repo.importBytes(
        displayName: 'Drive TOCTOU',
        bytes: initialBytes,
        driveFileId: 'drive-toctou',
        driveMd5: initialMd5,
      );

      final drive = GoogleDriveSyncService(
        transport: _TestDriveTransport(
          () => _TestDriveSession(
            metadata: DriveFileSummary(
              id: 'drive-toctou',
              name: 'Drive TOCTOU.portfolio',
              md5Checksum: remoteMd5,
              etag: '"etag-r"',
            ),
            onDownload: (_) async => (
              DriveFileSummary(
                id: 'drive-toctou',
                name: 'Drive TOCTOU.portfolio',
                md5Checksum: remoteMd5,
                etag: '"etag-r"',
              ),
              remoteBytes,
            ),
          ),
        ),
      );

      final ctrl = PortfolioController(
        storage: repo,
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final crud = PortfolioCrudService(ctrl.mutateClient);
      final sync = SyncCoordinator(controller: ctrl, drive: drive);
      await ctrl.initialize();

      // Pause local save mid-flight AFTER _mutationSeq was incremented but BEFORE disk write
      repo.saveEntered = Completer<void>();
      repo.allowSaveToProceed = Completer<void>();

      final editFuture = crud.saveAccount(
        uuid: 'acc-local-edit',
        name: 'In-Flight Local Edit',
        currencyCode: 'EUR',
      );
      await repo.saveEntered!.future;

      // Start Drive sync while the local save is in-flight!
      final syncFuture = sync.syncWithGoogleDrive();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Allow the in-flight local edit to finish committing to disk
      repo.allowSaveToProceed!.complete();
      await editFuture;

      final syncRes = await syncFuture;
      // MUST detect conflict and NEVER clobber the freshly committed local edit!
      expect(syncRes.status, SyncStatus.conflict);
      expect(
        ctrl.testState.client!.accounts.any((a) => a.uuid == 'acc-local-edit'),
        isTrue,
      );
    });

    test('All 11 CRUD methods roll back completely on persistence failure', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_crud_rollback_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = _FailingSaveStorageRepository(baseDirOverride: tempDir);
      final sec = Security(
        uuid: 'sec-1',
        name: 'MSCI World',
        currencyCode: 'EUR',
        prices: [SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0)],
      );
      final acc = Account(uuid: 'acc-1', name: 'Cash', currencyCode: 'EUR');
      final port = Portfolio(uuid: 'port-1', name: 'Depot', referenceAccountUuid: acc.uuid);
      final cls = Classification(id: 'cls-1', name: 'Equities', weight: 6000);
      final tax = Taxonomy(
        id: 'tax-1',
        name: 'Asset Classes',
        root: Classification(id: 'cls-root', name: 'Root', weight: 10000, children: [cls]),
      );
      final wl = Watchlist(name: 'Core', securityUuids: [sec.uuid]);
      final plan = InvestmentPlan(
        name: 'Monthly DCA',
        securityUuid: sec.uuid,
        portfolioUuid: port.uuid,
        accountUuid: acc.uuid,
        startDate: DateTime(2026, 1, 1),
        amountRaw: 10000,
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
        taxonomies: [tax],
        watchlists: [wl],
        plans: [plan],
      );
      await repo.importBytes(
        displayName: 'Rollback Test',
        bytes: PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip),
      );

      final ctrl = PortfolioController(
        storage: repo,
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final crud = PortfolioCrudService(ctrl.mutateClient);
      await ctrl.initialize();

      final c = ctrl.testState.client!;

      // 1. saveSecurity
      repo.failNextSave = true;
      await expectLater(
        crud.saveSecurity(uuid: 'sec-new', name: 'New ETF'),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.securities, hasLength(1));

      // 2. upsertSecurityPrice
      repo.failNextSave = true;
      final liveSec = c.securities.single;
      await expectLater(
        crud.upsertSecurityPrice(liveSec.uuid, DateTime(2026, 2, 1), 150.0),
        throwsA(isA<FileSystemException>()),
      );
      expect(liveSec.prices, hasLength(1));
      expect(liveSec.latestPrice, closeTo(100.0, 1e-6));

      // 3. saveAccount
      repo.failNextSave = true;
      await expectLater(
        crud.saveAccount(uuid: 'acc-new', name: 'Fail Acc'),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.accounts, hasLength(1));

      // 4. savePortfolio
      repo.failNextSave = true;
      await expectLater(
        crud.savePortfolio(uuid: 'port-new', name: 'Fail Port'),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.portfolios, hasLength(1));

      // 5. saveTaxonomy
      repo.failNextSave = true;
      await expectLater(
        crud.saveTaxonomy(id: 'tax-new', name: 'Fail Tax', rootName: 'R'),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.taxonomies, hasLength(1));

      // 6. updateClassificationTargetWeight
      final liveTax = c.taxonomies.single;
      final liveCls = liveTax.root.children.single;
      repo.failNextSave = true;
      await expectLater(
        crud.updateClassificationTargetWeight(liveCls.id, 9000, taxonomyId: liveTax.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(liveCls.weight, 6000);

      // 7. toggleVehicleAssignment
      repo.failNextSave = true;
      await expectLater(
        crud.toggleVehicleAssignment(
          liveCls.id,
          InvestmentVehicleType.security,
          liveSec.uuid,
          taxonomyId: liveTax.id,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(liveCls.assignments, isEmpty);

      // 8. saveWatchlist
      repo.failNextSave = true;
      await expectLater(
        crud.saveWatchlist(name: 'Fail WL'),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.watchlists, hasLength(1));

      // 9. deleteWatchlist
      repo.failNextSave = true;
      await expectLater(
        crud.deleteWatchlist(c.watchlists.single.internalId),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.watchlists, hasLength(1));

      // 10. saveInvestmentPlan
      repo.failNextSave = true;
      await expectLater(
        crud.saveInvestmentPlan(
          name: 'Fail Plan',
          securityUuid: liveSec.uuid,
          portfolioUuid: c.portfolios.single.uuid,
          startDate: DateTime(2026, 3, 1),
          amount: 50.0,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.plans, hasLength(1));

      // 11. executeInvestmentPlanNow (including customUnitPrice rollback!)
      final livePlan = c.plans.single;
      repo.failNextSave = true;
      await expectLater(
        crud.executeInvestmentPlanNow(
          livePlan.internalId,
          customUnitPrice: 222.0,
          customDate: DateTime(2026, 3, 1),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(c.portfolios.single.transactions, isEmpty);
      expect(c.accounts.single.transactions, isEmpty);
      expect(livePlan.transactionUuids, isEmpty);
      expect(liveSec.prices, hasLength(1));
      expect(liveSec.latestPrice, closeTo(100.0, 1e-6));
    });

    test('Switching portfolios during refreshLiveQuotes clears isUpdatingQuotes instead of sticking true', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_quote_flag_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final repo = PortfolioStorageRepository(baseDirOverride: tempDir);
      final (entryA, _) = await repo.createBlankPortfolio('Alpha');
      final (entryB, _) = await repo.createBlankPortfolio('Beta');
      await repo.setActivePortfolioId(entryA.id);

      final slowQuotes = _SlowQuoteService();
      final ctrl = PortfolioController(
        storage: repo,
        autoInit: false,
      );
      addTearDown(ctrl.dispose);
      final quoteRefresh = QuoteRefreshService(ctrl, quotes: slowQuotes);
      await ctrl.initialize();

      final refreshFuture = quoteRefresh.refreshLiveQuotes();
      await slowQuotes.started.future;
      expect(ctrl.testState.isUpdatingQuotes, isTrue);

      // Switch portfolio while refreshLiveQuotes is still in flight
      await ctrl.switchPortfolio(entryB);
      expect(ctrl.testState.isUpdatingQuotes, isFalse);
      expect(ctrl.testState.activeEntry?.id, entryB.id);

      // Let old quote refresh finish -> flag must stay false
      slowQuotes.finish.complete();
      await refreshFuture;
      expect(ctrl.testState.isUpdatingQuotes, isFalse);
    });
  });
}

extension on PortfolioController {
  // ignore: invalid_use_of_protected_member
  PortfolioState get testState => state;
}

extension on PriceAlertsNotifier {
  // ignore: invalid_use_of_protected_member
  List<PriceAlertRule> get debugRules => state;
}
