import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_diff_engine.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_crypto.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/settings/widgets/sync_conflict_diff_sheet.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemVault extends SecureVaultService {
  final Map<String, String> passwords = {};

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => passwords[portfolioId];

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    passwords[portfolioId] = password;
  }

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {
    passwords.remove(portfolioId);
  }

  @override
  Future<String?> readPriceAlertsJson() async => null;

  @override
  Future<void> savePriceAlertsJson(String json) async {}
}

class _MemPrefs implements AppPreferencesStore {
  final Map<String, Object> _map = {};

  @override
  Future<bool?> getBool(String key) async => _map[key] as bool?;

  @override
  Future<int?> getInt(String key) async => _map[key] as int?;

  @override
  Future<String?> getString(String key) async => _map[key] as String?;

  @override
  Future<bool> containsKey(String key) async => _map.containsKey(key);

  @override
  Future<void> setBool(String key, bool value) async => _map[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _map[key] = value;

  @override
  Future<void> setString(String key, String value) async => _map[key] = value;

  @override
  Future<void> remove(String key) async => _map.remove(key);
}

class _FakeDriveTransport extends GoogleDriveSyncTransport {
  Uint8List remoteBytes;
  int downloadCalls = 0;
  Completer<void>? downloadGate;

  _FakeDriveTransport(this.remoteBytes) : super(GoogleDriveSyncService());

  @override
  Future<(RemoteSyncFile, Uint8List)> downloadFile(String remoteId) async {
    downloadCalls++;
    if (downloadGate != null) {
      await downloadGate!.future;
    }
    return (
      RemoteSyncFile(
        kind: SyncTransportKind.googleDrive,
        remoteId: remoteId,
        name: 'portfolio.portfolio',
        versionTag: 'remote-md5-tag',
        modifiedTime: DateTime.utc(2025, 6, 15, 10, 0),
        sizeBytes: remoteBytes.length,
      ),
      remoteBytes,
    );
  }
}

PortfolioDiffSummary _buildRichDiffSummary() {
  return PortfolioDiffSummary(
    baseCurrency: 'EUR',
    remoteBaseCurrency: 'EUR',
    baseCurrencyChanged: false,
    localTotalWealthBase: 12345.67,
    remoteTotalWealthBase: 9876.54,
    netWealthDeltaBase: 2469.13,
    transactions: [
      TransactionDiffItem(
        uuid: 'tx-local-1',
        scope: TransactionDiffScope.portfolio,
        kind: DiffChangeKind.localOnly,
        local: TransactionDiffSnapshot(
          date: DateTime(2025, 6, 10),
          typeLabelKey: 'BUY',
          ownerUuid: 'p1',
          ownerName: 'Main Depot',
          securityUuid: 's1',
          securityName: 'MSCI World ETF',
          currencyCode: 'EUR',
          amount: 765.43,
          shares: 19.875,
          fees: 14.29,
          taxes: 8.76,
          note: 'Mobile DCA buy',
        ),
      ),
      TransactionDiffItem(
        uuid: 'tx-remote-1',
        scope: TransactionDiffScope.account,
        kind: DiffChangeKind.remoteOnly,
        remote: TransactionDiffSnapshot(
          date: DateTime(2025, 6, 8),
          typeLabelKey: 'DIVIDENDS',
          ownerUuid: 'a1',
          ownerName: 'EUR Cash',
          securityUuid: 's1',
          securityName: 'MSCI World ETF',
          currencyCode: 'EUR',
          amount: 321.99,
          shares: 0.0,
          fees: 0.0,
          taxes: 41.15,
          note: 'PC Dividend',
        ),
      ),
      TransactionDiffItem(
        uuid: 'tx-mod-1',
        scope: TransactionDiffScope.portfolio,
        kind: DiffChangeKind.modified,
        local: TransactionDiffSnapshot(
          date: DateTime(2025, 6, 5),
          typeLabelKey: 'BUY',
          ownerUuid: 'p1',
          ownerName: 'Main Depot',
          securityUuid: 's1',
          securityName: 'MSCI World ETF',
          currencyCode: 'EUR',
          amount: 654.32,
          shares: 6.5,
          fees: 7.11,
          taxes: 2.33,
          note: 'Mobile edited note',
        ),
        remote: TransactionDiffSnapshot(
          date: DateTime(2025, 6, 4),
          typeLabelKey: 'BUY',
          ownerUuid: 'p1',
          ownerName: 'Main Depot',
          securityUuid: 's1',
          securityName: 'MSCI World ETF',
          currencyCode: 'EUR',
          amount: 543.21,
          shares: 5.5,
          fees: 3.22,
          taxes: 1.44,
          note: 'Original PC note',
        ),
        changedFields: const [
          TransactionDiffField.date,
          TransactionDiffField.amount,
          TransactionDiffField.shares,
          TransactionDiffField.fees,
          TransactionDiffField.taxes,
          TransactionDiffField.note,
        ],
      ),
    ],
    accounts: [
      AccountDiffItem(
        uuid: 'a1',
        kind: DiffChangeKind.modified,
        localName: 'EUR Cash (Mobile)',
        remoteName: 'EUR Cash',
        localCurrency: 'EUR',
        remoteCurrency: 'EUR',
        localBalanceNative: 4321.98,
        remoteBalanceNative: 3111.11,
        balanceDeltaNative: 1210.87,
        localBalanceBase: 4321.98,
        remoteBalanceBase: 3111.11,
        balanceDeltaBase: 1210.87,
        changedFields: const [
          AccountDiffField.name,
          AccountDiffField.cashBalance,
        ],
      ),
    ],
    portfolios: [
      PortfolioDiffItem(
        uuid: 'p2',
        kind: DiffChangeKind.localOnly,
        localName: 'Crypto Envelope',
      ),
    ],
    securities: [
      SecurityDiffItem(
        uuid: 's1',
        kind: DiffChangeKind.modified,
        localName: 'MSCI World ETF',
        remoteName: 'MSCI World ETF',
        localCurrency: 'EUR',
        remoteCurrency: 'EUR',
        localTicker: 'IWDA.AS',
        remoteTicker: 'SWDA.L',
        localFeed: 'YAHOO',
        remoteFeed: 'MANUAL',
        localPersistedLatestPrice: 333.44,
        remotePersistedLatestPrice: 222.55,
        persistedPriceDiffCount: 1,
        changedFields: const [
          SecurityDiffField.ticker,
          SecurityDiffField.feed,
          SecurityDiffField.persistedPrices,
        ],
      ),
    ],
    plans: [
      InvestmentPlanDiffItem(
        id: 'plan-1',
        kind: DiffChangeKind.modified,
        localName: 'Monthly World DCA',
        remoteName: 'Monthly World DCA',
        localCurrency: 'EUR',
        remoteCurrency: 'EUR',
        localAmount: 888.88,
        remoteAmount: 777.77,
        localFees: 4.56,
        remoteFees: 1.23,
        localTaxes: 2.34,
        remoteTaxes: 0.56,
        localIntervalMonths: 1,
        remoteIntervalMonths: 2,
        changedFields: const [
          InvestmentPlanDiffField.amount,
          InvestmentPlanDiffField.fees,
          InvestmentPlanDiffField.taxes,
          InvestmentPlanDiffField.intervalMonths,
        ],
      ),
    ],
    watchlists: [
      WatchlistDiffItem(
        id: 'wl-1',
        kind: DiffChangeKind.modified,
        localName: 'Core ETFs',
        remoteName: 'Core ETFs',
        localSecurityCount: 2,
        remoteSecurityCount: 1,
        localOnlySecurityNames: const ['Apple Inc.'],
        changedFields: const [WatchlistDiffField.securities],
      ),
    ],
  );
}

Widget _wrapSheet(
  Widget child, {
  Locale locale = const Locale('en'),
}) {
  return MaterialApp(
    locale: locale,
    theme: AppTheme.lightTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

PortfolioClient _makeClientWithDeposit(double depositAmount, {String txUuid = 'tx-dep-1'}) {
  final acc = Account(
    uuid: 'acc-1',
    name: 'Cash',
    currencyCode: 'EUR',
    transactions: [
      AccountTransaction(
        uuid: txUuid,
        date: DateTime(2025, 5, 1),
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(depositAmount),
        type: AccountTransactionType.deposit,
      ),
    ],
  );
  return PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
}

void main() {
  setUp(() {
    AppFormatters.defaultLocale = 'en_US';
  });

  group('SyncConflictDiffSheet widget tests', () {
    testWidgets('renders additions, edits, wealth delta, and invokes Keep Local / Keep Remote / Save Copy safely', (tester) async {
      final diff = _buildRichDiffSummary();
      int keepLocalCount = 0;
      int keepRemoteCount = 0;
      int saveCopyPullCount = 0;

      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapSheet(
          SyncConflictDiffSheet(
            diff: diff,
            source: SyncConflictSource.googleDrive,
            discreet: false,
            portfolioName: 'My Wealth',
            onKeepLocal: () => keepLocalCount++,
            onKeepRemote: () => keepRemoteCount++,
            onSaveLocalCopyAndPullRemote: () => saveCopyPullCount++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Summary counts & source pill
      expect(find.text('Google Drive'), findsOneWidget);
      expect(find.text('Local: +1 tx, Remote: +1 tx, 1 modified'), findsOneWidget);
      expect(find.textContaining('2,469.13'), findsOneWidget);
      expect(find.textContaining('Mobile DCA buy'), findsOneWidget);

      // Invoke all 3 direct resolution actions
      await tester.tap(find.byKey(const ValueKey('conflict_diff_keep_local_btn')));
      await tester.pump();
      expect(keepLocalCount, 1);

      await tester.tap(find.byKey(const ValueKey('conflict_diff_keep_remote_btn')));
      await tester.pump();
      expect(keepRemoteCount, 1);

      await tester.tap(find.byKey(const ValueKey('conflict_diff_save_copy_pull_btn')));
      await tester.pump();
      expect(saveCopyPullCount, 1);
    });

    testWidgets('Discreet Mode masks ALL monetary amounts, deltas, balances, shares, fees, taxes, and prices with zero leaks across every tab', (tester) async {
      final diff = _buildRichDiffSummary();

      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapSheet(
          SyncConflictDiffSheet(
            diff: diff,
            source: SyncConflictSource.webDav,
            discreet: true,
            portfolioName: 'Private Portfolio',
            onKeepLocal: () {},
            onKeepRemote: () {},
            onSaveLocalCopyAndPullRemote: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      const forbiddenFragments = <String>[
        '12,345', '12345',
        '9,876', '9876',
        '2,469', '2469',
        '4,321', '4321',
        '3,111', '3111',
        '1,210', '1210',
        '765.43', '765,43',
        '19.875', '19,875',
        '14.29', '14,29',
        '8.76', '8,76',
        '321.99', '321,99',
        '41.15', '41,15',
        '654.32', '654,32',
        '543.21', '543,21',
        '7.11', '3.22',
        '2.33', '1.44',
        '333.44', '222.55',
        '888.88', '777.77',
        '4.56', '1.23',
        '2.34', '0.56',
      ];

      Future<void> verifyNoLeaksInCurrentTab() async {
        // Scroll through the active list to materialize every off-screen section too
        final scrollable = find.byType(Scrollable).last;
        for (int step = 0; step < 6; step++) {
          final allTexts = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
              .join(' | ');
          expect(allTexts, contains('••••'));
          for (final forbidden in forbiddenFragments) {
            expect(
              allTexts.contains(forbidden),
              isFalse,
              reason: 'Discreet Mode leaked "$forbidden" in: $allTexts',
            );
          }
          await tester.drag(scrollable, const Offset(0, -300), warnIfMissed: false);
          await tester.pumpAndSettle();
        }
      }

      // Check All, Local, Remote, and Modified tabs
      final tabs = find.byType(Tab);
      expect(tabs, findsNWidgets(4));
      for (int i = 0; i < 4; i++) {
        await tester.tap(tabs.at(i));
        await tester.pumpAndSettle();
        await verifyNoLeaksInCurrentTab();
      }
    });

    testWidgets('renders cleanly across EN, FR, and DE locales', (tester) async {
      final diff = _buildRichDiffSummary();
      await tester.binding.setSurfaceSize(const Size(400, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final locale in const [Locale('en'), Locale('fr'), Locale('de')]) {
        await tester.pumpWidget(
          _wrapSheet(
            SyncConflictDiffSheet(
              diff: diff,
              source: SyncConflictSource.saf,
              discreet: false,
              onKeepLocal: () {},
              onKeepRemote: () {},
              onSaveLocalCopyAndPullRemote: () {},
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('conflict_diff_keep_local_btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('conflict_diff_keep_remote_btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('conflict_diff_save_copy_pull_btn')), findsOneWidget);
      }
    });
  });

  group('SyncCoordinator conflict diff & safe copy/pull integration', () {
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('pp_conflict_diff_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('handles encrypted diverging passwords without redundant download & supports Save Local Copy & Pull Remote', () async {
      final localClient = _makeClientWithDeposit(1000.0, txUuid: 'tx-local-only');
      final remoteClient = _makeClientWithDeposit(2500.0, txUuid: 'tx-remote-only');

      final localBytes = PortfolioXmlCodec.encodeBytes(
        localClient,
        format: PortfolioFileFormat.encryptedXml,
        password: 'local-secret-password',
      );
      final remoteBytes = PortfolioXmlCodec.encodeBytes(
        remoteClient,
        format: PortfolioFileFormat.encryptedXml,
        password: 'remote-different-password',
      );

      final storage = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
      );
      final vault = _MemVault();
      final prefs = _MemPrefs();

      final (entry, importedClient) = await storage.importBytes(
        displayName: 'Encrypted Portfolio',
        bytes: localBytes,
        password: 'local-secret-password',
        driveFileId: 'drive-file-123',
      );
      await vault.savePortfolioPassword(entry.id, 'local-secret-password');

      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: prefs,
        autoInit: false,
      );
      controller.applyLoadedSession(
        client: importedClient,
        entry: entry,
        entries: [entry],
        activePassword: 'local-secret-password',
        updatePassword: true,
      );

      final fakeDrive = _FakeDriveTransport(remoteBytes);
      final coordinator = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        preferences: prefs,
        driveTransport: fakeDrive,
      );

      // First attempt with active local password must fail closed with ConflictRemotePasswordRequiredException
      ConflictRemotePasswordRequiredException? pwdErr;
      try {
        await coordinator.prepareConflictDiff(
          source: SyncConflictSource.googleDrive,
          remoteId: 'drive-file-123',
          asOfDate: DateTime(2025, 6, 15),
        );
      } on ConflictRemotePasswordRequiredException catch (e) {
        pwdErr = e;
      }
      expect(pwdErr, isNotNull);
      expect(fakeDrive.downloadCalls, 1);

      // Retry with diverging remote password + cachedRemoteBytes -> zero extra network downloads!
      final diffData = await coordinator.prepareConflictDiff(
        source: SyncConflictSource.googleDrive,
        remoteId: 'drive-file-123',
        remotePassword: 'remote-different-password',
        cachedRemoteBytes: pwdErr!.remoteBytes,
        cachedRemoteModifiedAt: pwdErr.remoteModifiedAt,
        asOfDate: DateTime(2025, 6, 15),
      );
      expect(fakeDrive.downloadCalls, 1);
      expect(diffData, isNotNull);
      expect(diffData!.summary.localOnlyTransactionCount, 1);
      expect(diffData.summary.remoteOnlyTransactionCount, 1);
      expect(diffData.summary.netWealthDeltaBase, closeTo(-1500.0, 1e-6));
      expect(diffData.resolvedRemotePassword, 'remote-different-password');

      // Now execute Save Local Copy & Pull Remote using the resolved remote password
      final initialEpoch = controller.portfolioEpoch;
      final res = await coordinator.saveLocalCopyAndPullRemote(
        source: SyncConflictSource.googleDrive,
        remoteId: 'drive-file-123',
        remotePassword: diffData.resolvedRemotePassword,
      );

      expect(res, isNotNull);
      expect(res!.status, SyncStatus.downloaded);
      // Epoch bumped by replaceSession during Keep Remote pull
      expect(controller.portfolioEpoch, greaterThan(initialEpoch));
      // Active portfolio now reflects the remote €2,500 balance
      expect(
        controller.currentState.client!.accounts.first.balanceOn(DateTime(2025, 6, 15)),
        closeTo(2500.0, 1e-6),
      );
      // Active password updated to remote password
      expect(controller.activePassword, 'remote-different-password');
      // Standalone local copy exists in registry and its original password was preserved in vault!
      final allEntries = await storage.listEntries();
      expect(allEntries, hasLength(2));
      expect(vault.passwords[res.savedLocalCopy.id], 'local-secret-password');
      final copyDecoded = await storage.loadFromEntry(
        res.savedLocalCopy,
        password: 'local-secret-password',
      );
      expect(
        copyDecoded.client.accounts.first.balanceOn(DateTime(2025, 6, 15)),
        closeTo(1000.0, 1e-6),
      );
    });

    test('prepareConflictDiff aborts cleanly (returns null) if session epoch changes mid-download', () async {
      final localClient = _makeClientWithDeposit(1000.0, txUuid: 'tx-a');
      final remoteClient = _makeClientWithDeposit(1500.0, txUuid: 'tx-b');
      final localBytes = PortfolioXmlCodec.encodeBytes(localClient, format: PortfolioFileFormat.zip);
      final remoteBytes = PortfolioXmlCodec.encodeBytes(remoteClient, format: PortfolioFileFormat.zip);

      final storage = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
      );
      final vault = _MemVault();
      final prefs = _MemPrefs();
      final (entry, importedClient) = await storage.importBytes(
        displayName: 'Portfolio A',
        bytes: localBytes,
        driveFileId: 'drive-a',
      );

      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: prefs,
        autoInit: false,
      );
      controller.applyLoadedSession(
        client: importedClient,
        entry: entry,
        entries: [entry],
      );

      final gate = Completer<void>();
      final fakeDrive = _FakeDriveTransport(remoteBytes)..downloadGate = gate;
      final coordinator = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        preferences: prefs,
        driveTransport: fakeDrive,
      );

      final future = coordinator.prepareConflictDiff(
        source: SyncConflictSource.googleDrive,
        remoteId: 'drive-a',
      );
      // Wait until download has started, then bump epoch (simulating portfolio switch)
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.beginEpoch();
      gate.complete();

      final result = await future;
      expect(result, isNull);
    });

    test('prepareConflictDiff reads SAF external bytes non-destructively', () async {
      final localClient = _makeClientWithDeposit(1000.0, txUuid: 'tx-saf-local');
      final externalClient = _makeClientWithDeposit(1800.0, txUuid: 'tx-saf-ext');
      final localBytes = PortfolioXmlCodec.encodeBytes(localClient, format: PortfolioFileFormat.zip);
      final externalBytes = PortfolioXmlCodec.encodeBytes(externalClient, format: PortfolioFileFormat.zip);

      final storage = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        safReaderOverride: (_) async => externalBytes,
        safWriterOverride: (_, _) async => true,
        backupExclusionOverride: (_) async => true,
      );
      final vault = _MemVault();
      final prefs = _MemPrefs();
      final (entry, importedClient) = await storage.importBytes(
        displayName: 'SAF Portfolio',
        bytes: localBytes,
        safUri: 'content://org.syncthing/portfolio.portfolio',
      );

      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: prefs,
        autoInit: false,
      );
      controller.applyLoadedSession(
        client: importedClient,
        entry: entry,
        entries: [entry],
      );

      final coordinator = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        preferences: prefs,
      );

      final diffData = await coordinator.prepareConflictDiff(
        source: SyncConflictSource.saf,
        asOfDate: DateTime(2025, 6, 15),
      );

      expect(diffData, isNotNull);
      expect(diffData!.source, SyncConflictSource.saf);
      expect(diffData.summary.localOnlyTransactionCount, 1);
      expect(diffData.summary.remoteOnlyTransactionCount, 1);
      expect(diffData.summary.netWealthDeltaBase, closeTo(-800.0, 1e-6));
      // Verify local disk file was untouched (no backups rotated, local bytes preserved)
      expect(await storage.listBackupsFor(entry.id), isEmpty);
      expect(await File(entry.localPath).readAsBytes(), equals(localBytes));
    });

    test('saveLocalCopyAndPullRemote creates ZERO orphaned copies on wrong remote password or stale epoch', () async {
      final localClient = _makeClientWithDeposit(1000.0, txUuid: 'tx-orig');
      final remoteClient = _makeClientWithDeposit(2000.0, txUuid: 'tx-rem');
      final localBytes = PortfolioXmlCodec.encodeBytes(
        localClient,
        format: PortfolioFileFormat.encryptedXml,
        password: 'pwd-a',
      );
      final remoteBytes = PortfolioXmlCodec.encodeBytes(
        remoteClient,
        format: PortfolioFileFormat.encryptedXml,
        password: 'pwd-b',
      );

      final storage = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
      );
      final vault = _MemVault();
      final prefs = _MemPrefs();
      final (entry, importedClient) = await storage.importBytes(
        displayName: 'Portfolio Guarded',
        bytes: localBytes,
        password: 'pwd-a',
        driveFileId: 'drive-guarded',
      );

      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: prefs,
        autoInit: false,
      );
      controller.applyLoadedSession(
        client: importedClient,
        entry: entry,
        entries: [entry],
        activePassword: 'pwd-a',
        updatePassword: true,
      );

      final fakeDrive = _FakeDriveTransport(remoteBytes);
      final coordinator = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        preferences: prefs,
        driveTransport: fakeDrive,
      );

      // 1. Wrong remote password must throw BEFORE writing any local copy
      await expectLater(
        () => coordinator.saveLocalCopyAndPullRemote(
          source: SyncConflictSource.googleDrive,
          remoteId: 'drive-guarded',
          remotePassword: 'wrong-password',
        ),
        throwsA(isA<IncorrectPortfolioPasswordException>()),
      );
      expect(await storage.listEntries(), hasLength(1));

      // 2. Stale expectedEpoch must abort cleanly without creating any copy or overwriting active portfolio
      final staleEpoch = controller.portfolioEpoch;
      controller.beginEpoch();
      final staleRes = await coordinator.saveLocalCopyAndPullRemote(
        source: SyncConflictSource.googleDrive,
        remoteId: 'drive-guarded',
        remotePassword: 'pwd-b',
        expectedEpoch: staleEpoch,
        expectedEntryId: entry.id,
      );
      expect(staleRes, isNull);
      expect(await storage.listEntries(), hasLength(1));
      expect(
        controller.currentState.client!.accounts.first.balanceOn(DateTime(2025, 6, 15)),
        closeTo(1000.0, 1e-6),
      );
    });

    test('prepareConflictDiff preserves resolvedLocalPassword and resolvedRemotePassword when decrypted via prompted localPassword', () async {
      final localClient = _makeClientWithDeposit(1000.0, txUuid: 'tx-l');
      final remoteClient = _makeClientWithDeposit(1400.0, txUuid: 'tx-r');
      final localBytes = PortfolioXmlCodec.encodeBytes(
        localClient,
        format: PortfolioFileFormat.encryptedXml,
        password: 'shared-prompt-pwd',
      );
      final remoteBytes = PortfolioXmlCodec.encodeBytes(
        remoteClient,
        format: PortfolioFileFormat.encryptedXml,
        password: 'shared-prompt-pwd',
      );

      final storage = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
      );
      final vault = _MemVault();
      final prefs = _MemPrefs();
      final (entry, importedClient) = await storage.importBytes(
        displayName: 'Prompted Encrypted',
        bytes: localBytes,
        password: 'shared-prompt-pwd',
        driveFileId: 'drive-prompted',
      );

      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: prefs,
        autoInit: false,
      );
      // Simulate null activePassword and empty vault
      controller.applyLoadedSession(
        client: importedClient,
        entry: entry,
        entries: [entry],
        activePassword: null,
        updatePassword: true,
      );

      final fakeDrive = _FakeDriveTransport(remoteBytes);
      final coordinator = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        preferences: prefs,
        driveTransport: fakeDrive,
      );

      final diffData = await coordinator.prepareConflictDiff(
        source: SyncConflictSource.googleDrive,
        remoteId: 'drive-prompted',
        localPassword: 'shared-prompt-pwd',
        asOfDate: DateTime(2025, 6, 15),
      );
      expect(diffData, isNotNull);
      expect(diffData!.resolvedLocalPassword, 'shared-prompt-pwd');
      expect(diffData.resolvedRemotePassword, 'shared-prompt-pwd');
    });

    test('saveLocalCopyAndPullRemote captures concurrent local edit in savedCopy and clears isSyncing on copy failure', () async {
      final localClient = _makeClientWithDeposit(1000.0, txUuid: 'tx-l1');
      final remoteClient = _makeClientWithDeposit(2500.0, txUuid: 'tx-r1');
      final localBytes = PortfolioXmlCodec.encodeBytes(localClient, format: PortfolioFileFormat.xml);
      final remoteBytes = PortfolioXmlCodec.encodeBytes(remoteClient, format: PortfolioFileFormat.xml);

      final storage = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
      );
      final vault = _MemVault();
      final prefs = _MemPrefs();
      final (entry, importedClient) = await storage.importBytes(
        displayName: 'Concurrent Local Edit',
        bytes: localBytes,
        driveFileId: 'drive-concurrent',
      );
      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: prefs,
        autoInit: false,
      );
      controller.applyLoadedSession(
        client: importedClient,
        entry: entry,
        entries: [entry],
      );

      // Transport triggers a concurrent local mutation while downloading remote bytes
      final concurrentDrive = _CallbackDriveTransport(
        remoteBytes,
        onDownloadStart: () async {
          await controller.mutateClient((c) {
            final tx = AccountTransaction(
              uuid: 'tx-concurrent',
              date: DateTime(2025, 6, 2),
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(777.0),
              type: AccountTransactionType.deposit,
            );
            c.accounts.first.transactions.add(tx);
            return () => c.accounts.first.transactions.remove(tx);
          });
        },
      );
      final coordinator = SyncCoordinator(
        controller: controller,
        storage: storage,
        vault: vault,
        preferences: prefs,
        driveTransport: concurrentDrive,
      );

      final res = await coordinator.saveLocalCopyAndPullRemote(
        source: SyncConflictSource.googleDrive,
        remoteId: 'drive-concurrent',
      );
      expect(res, isNotNull);
      // Saved local copy MUST include the concurrent 777 EUR edit!
      final loadedCopy = await storage.loadFromEntry(res!.savedLocalCopy);
      expect(
        loadedCopy.client.accounts.first.transactions.any((t) => t.uuid == 'tx-concurrent'),
        isTrue,
      );
      // Active portfolio now reflects the remote 2500 EUR version and isSyncing is false
      expect(controller.currentState.isSyncing, isFalse);
      expect(
        controller.currentState.client!.accounts.first.transactions.any((t) => t.uuid == 'tx-r1'),
        isTrue,
      );

      // Failing saveLocalCopyFromBytes must NEVER leave isSyncing stuck true
      final failingStorage = _FailingCopyStorage(baseDirOverride: tempDir);
      final (entry2, imported2) = await failingStorage.importBytes(
        displayName: 'Fail Copy',
        bytes: localBytes,
        driveFileId: 'drive-fail-copy',
      );
      final controller2 = PortfolioController(
        storage: failingStorage,
        vault: vault,
        preferences: prefs,
        autoInit: false,
      );
      controller2.applyLoadedSession(
        client: imported2,
        entry: entry2,
        entries: [entry2],
      );
      final coordinator2 = SyncCoordinator(
        controller: controller2,
        storage: failingStorage,
        vault: vault,
        preferences: prefs,
        driveTransport: _FakeDriveTransport(remoteBytes),
      );
      await expectLater(
        coordinator2.saveLocalCopyAndPullRemote(
          source: SyncConflictSource.googleDrive,
          remoteId: 'drive-fail-copy',
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(controller2.currentState.isSyncing, isFalse);
    });
  });
}

class _CallbackDriveTransport extends _FakeDriveTransport {
  final Future<void> Function() onDownloadStart;

  _CallbackDriveTransport(super.remoteBytes, {required this.onDownloadStart});

  @override
  Future<(RemoteSyncFile, Uint8List)> downloadFile(String remoteId) async {
    await onDownloadStart();
    return super.downloadFile(remoteId);
  }
}

class _FailingCopyStorage extends PortfolioStorageRepository {
  _FailingCopyStorage({required super.baseDirOverride})
      : super(backupExclusionOverride: (_) async => true);

  @override
  Future<PortfolioFileEntry> saveLocalCopyFromBytes({
    required String displayName,
    required Uint8List bytes,
    required PortfolioFileFormat format,
    String? zipEntryName,
  }) async {
    throw const FileSystemException('Simulated disk full during local copy');
  }
}
