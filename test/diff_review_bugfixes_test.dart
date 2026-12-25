import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/security/background_alerts_scheduler.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryPrefs implements AppPreferencesStore {
  final Map<String, Object?> _data;

  _InMemoryPrefs([Map<String, Object?>? initial]) : _data = Map.of(initial ?? {});

  @override
  Future<bool?> getBool(String key) async => _data[key] as bool?;

  @override
  Future<int?> getInt(String key) async => _data[key] as int?;

  @override
  Future<String?> getString(String key) async => _data[key] as String?;

  @override
  Future<bool> containsKey(String key) async => _data.containsKey(key);

  @override
  Future<void> remove(String key) async => _data.remove(key);

  @override
  Future<void> setBool(String key, bool value) async => _data[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _data[key] = value;

  @override
  Future<void> setString(String key, String value) async => _data[key] = value;
}

class _InMemoryVault extends SecureVaultService {
  String? _alerts;
  final Map<String, String> passwords = {};

  @override
  Future<void> savePortfolioPassword(String portfolioId, String password) async {
    passwords[portfolioId] = password;
  }

  @override
  Future<String?> readPortfolioPassword(String portfolioId) async => passwords[portfolioId];

  @override
  Future<void> deletePortfolioPassword(String portfolioId) async {
    passwords.remove(portfolioId);
  }

  @override
  Future<String?> readPriceAlertsJson() async => _alerts;

  @override
  Future<void> savePriceAlertsJson(String rawJson) async => _alerts = rawJson;

  @override
  Future<(String, String, String)?> readWebDavCredentials() async => null;
}

class _CapturingPlatformBridge extends MethodChannelPlatformBridge {
  String? lastAlertsJson;
  String? lastDcaJson;
  String? lastLang;
  final bool androidFeatures;

  _CapturingPlatformBridge({this.androidFeatures = false});

  @override
  bool get supportsSaf => androidFeatures;

  @override
  bool get supportsHomeWidget => androidFeatures;

  @override
  bool get shouldDispatchHomeWidgetUpdate => false;

  @override
  bool get shouldDispatchHomeWidgetClear => false;

  @override
  bool get supportsScreenshotProtection => androidFeatures;

  @override
  bool get supportsShakeToDiscreet => androidFeatures;

  @override
  bool get supportsLocalNotifications => androidFeatures;

  @override
  bool get supportsBackgroundAlerts => androidFeatures;

  @override
  bool get supportsApkInstall => androidFeatures;

  @override
  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) async {
    lastAlertsJson = alertsJson;
    lastDcaJson = dcaJson;
    lastLang = lang;
    return true;
  }

  @override
  Future<bool> requestNotificationPermission() async => false;

  @override
  Future<bool> excludeFromBackup(String path) async => true;
}

class _FakeDriveTransport extends GoogleDriveTransport {
  final bool supported;
  final bool configured;

  _FakeDriveTransport({required this.supported, required this.configured});

  @override
  bool get isPlatformSupported => supported;

  @override
  Future<bool> isConfigurationReady() async => configured;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. Localization & no hardcoded French/English leaks', () {
    test('GoogleDriveSyncService syncEntry localizes platform & iOS config errors in EN/DE/FR', () async {
      final dummyEntry = PortfolioFileEntry(
        id: 'e1',
        name: 'Test',
        localPath: '/tmp/nonexistent.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026, 6, 1),
      );

      final unsupportedSvc = GoogleDriveSyncService(
        transport: _FakeDriveTransport(supported: false, configured: false),
      );
      final unconfiguredIosSvc = GoogleDriveSyncService(
        transport: _FakeDriveTransport(supported: true, configured: false),
      );

      final prevLocale = AppFormatters.defaultLocale;
      addTearDown(() => AppFormatters.defaultLocale = prevLocale);

      // English locale must NOT contain French strings
      AppFormatters.defaultLocale = 'en_US';
      final enUnsupported = await unsupportedSvc.syncEntry(dummyEntry, localMd5: 'abc');
      expect(enUnsupported.status, SyncStatus.notConnected);
      expect(enUnsupported.message, isNot(contains('disponible')));
      expect(enUnsupported.message, isNot(contains('utilisez')));

      final enIos = await unconfiguredIosSvc.syncEntry(dummyEntry, localMd5: 'abc');
      expect(enIos.status, SyncStatus.notConnected);
      expect(enIos.message, contains('not configured'));
      expect(enIos.message, isNot(contains('configuré')));

      // German locale must use German translations
      AppFormatters.defaultLocale = 'de_DE';
      final deIos = await unconfiguredIosSvc.syncEntry(dummyEntry, localMd5: 'abc');
      expect(deIos.message, contains('nicht konfiguriert'));
    });

    testWidgets('AlertsScreen and SettingsAndSyncScreen localize Android-only notices in FR and DE',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      late Directory tempDir;
      late PortfolioStorageRepository repo;
      late PortfolioClient client;
      late PortfolioFileEntry entry;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('pp_l10n_ui_');
        repo = PortfolioStorageRepository(
          baseDirOverride: tempDir,
          backupExclusionOverride: (_) async => true,
        );
        client = PortfolioClient(
          baseCurrency: 'EUR',
          accounts: [Account(name: 'Cash', currencyCode: 'EUR')],
          portfolios: [Portfolio(name: 'Main')],
        );
        final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
        (entry, _) = await repo.importBytes(displayName: 'L10n', bytes: bytes);
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });
      final bridge = _CapturingPlatformBridge(androidFeatures: false);
      final prefs = _InMemoryPrefs({'pp_locale_v1': 'fr'});
      final vault = _InMemoryVault();

      final ctrl = PortfolioController(
        storage: repo,
        vault: vault,
        preferences: prefs,
        platform: bridge,
        initialState: PortfolioState(client: client, activeEntry: entry, entries: [entry]),
        autoInit: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformBridgeProvider.overrideWithValue(bridge),
            appPreferencesProvider.overrideWithValue(prefs),
            secureVaultProvider.overrideWithValue(vault),
            storageRepositoryProvider.overrideWithValue(repo),
            portfolioProvider.overrideWith((_) => ctrl),
          ],
          child: const MaterialApp(
            locale: Locale('fr'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AlertsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Native push & background alerts'), findsNothing);
      expect(find.textContaining('uniquement disponibles sur Android'), findsOneWidget);

      // Now check SettingsAndSyncScreen in German for localized "(nur Android)"
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformBridgeProvider.overrideWithValue(bridge),
            appPreferencesProvider.overrideWithValue(prefs),
            secureVaultProvider.overrideWithValue(vault),
            storageRepositoryProvider.overrideWithValue(repo),
            portfolioProvider.overrideWith((_) => ctrl),
          ],
          child: const MaterialApp(
            locale: Locale('de'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SettingsAndSyncScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Screenshots & App-Vorschau blockieren'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('(Android only)'), findsNothing);
      expect(find.textContaining('(nur Android)'), findsAtLeastNWidgets(1));
    });
  });

  group('2. Discreet Mode respected in background DCA payloads', () {
    test('BackgroundAlertsScheduler masks DCA amountLabel when discreetMode or discreetOnLaunch is active',
        () async {
      final acc = Account(name: 'Cash', currencyCode: 'EUR');
      final sec = Security(name: 'ETF World', currencyCode: 'EUR');
      final port = Portfolio(name: 'PEA', referenceAccountUuid: acc.uuid);
      final plan = InvestmentPlan(
        name: 'Monthly ETF',
        accountUuid: acc.uuid,
        portfolioUuid: port.uuid,
        securityUuid: sec.uuid,
        startDate: DateTime(2026, 1, 15),
        intervalMonths: 1,
        amountRaw: PpScale.doubleToAmount(750.0),
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [acc],
        portfolios: [port],
        securities: [sec],
        plans: [plan],
      );

      final vault = _InMemoryVault();
      final bridge = _CapturingPlatformBridge(androidFeatures: true);

      // Discreet mode ON -> amountLabel must be masked (no exact 750 leakage)
      await BackgroundAlertsScheduler.syncForClient(
        client,
        vault: vault,
        platform: bridge,
        preferences: _InMemoryPrefs({AppPrefKeys.discreetMode: true}),
      );
      final discreetPayload = jsonDecode(bridge.lastDcaJson!) as List<dynamic>;
      final discreetLabel = discreetPayload.single['amountLabel'] as String;
      expect(discreetLabel, '•••••');
      expect(discreetLabel, isNot(contains('750')));

      // discreetOnLaunch ON (even if discreetMode key is false/absent) -> masked
      await BackgroundAlertsScheduler.syncForClient(
        client,
        vault: vault,
        platform: bridge,
        preferences: _InMemoryPrefs({
          AppPrefKeys.discreetMode: false,
          AppPrefKeys.discreetOnLaunch: true,
        }),
      );
      final onLaunchPayload = jsonDecode(bridge.lastDcaJson!) as List<dynamic>;
      expect(onLaunchPayload.single['amountLabel'], '•••••');

      // Discreet mode OFF -> formatted amount is included
      await BackgroundAlertsScheduler.syncForClient(
        client,
        vault: vault,
        platform: bridge,
        preferences: _InMemoryPrefs({
          AppPrefKeys.discreetMode: false,
          AppPrefKeys.discreetOnLaunch: false,
        }),
      );
      final normalPayload = jsonDecode(bridge.lastDcaJson!) as List<dynamic>;
      expect(normalPayload.single['amountLabel'], contains('750'));
    });
  });

  group('3. TransactionEditorScreen security switch clears stale price & _preservedFx', () {
    testWidgets(
      'Switching from edited cross-currency security to zero-price security clears price, total, and historical FX',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        late Directory tempDir;
        late PortfolioStorageRepository repo;
        late PortfolioFileEntry entry;
        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('pp_tx_switch_');
        });
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          });
        });

        final secA = Security(
          name: 'Alpha USD',
          currencyCode: 'USD',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 10), price: 200.0)],
        );
        final secBZeroPrice = Security(
          name: 'Beta ZeroPrice USD',
          currencyCode: 'USD',
        );
        final secCPriced = Security(
          name: 'Gamma Priced USD',
          currencyCode: 'USD',
          prices: [SecurityPrice.fromDouble(date: DateTime(2026, 6, 10), price: 100.0)],
        );
        final eurAcc = Account(name: 'EUR Cash', currencyCode: 'EUR');
        final port = Portfolio(name: 'Broker', referenceAccountUuid: eurAcc.uuid);

        // Historical trade on secA with custom broker FX 0.50 EUR/USD (100 EUR for 200 USD)
        // while market FX in client is 0.90 EUR/USD!
        final ptx = PortfolioTransaction(
          date: DateTime(2026, 6, 10),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(100.0),
          sharesRaw: PpScale.doubleToShares(1.0),
          type: PortfolioTransactionType.buy,
          securityUuid: secA.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'EUR',
              amountRaw: PpScale.doubleToAmount(100.0),
              forexCurrencyCode: 'USD',
              forexAmountRaw: PpScale.doubleToAmount(200.0),
              exchangeRate: 0.50,
            ),
          ],
        );
        port.transactions.add(ptx);

        final client = PortfolioClient(
          baseCurrency: 'EUR',
          securities: [secA, secBZeroPrice, secCPriced],
          accounts: [eurAcc],
          portfolios: [port],
          exchangeRates: {
            'USD/EUR': {DateTime(2026, 6, 10): 0.90},
          },
        );

        await tester.runAsync(() async {
          repo = PortfolioStorageRepository(
            baseDirOverride: tempDir,
            backupExclusionOverride: (_) async => true,
          );
          final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
          (entry, _) = await repo.importBytes(displayName: 'TxSwitch', bytes: bytes);
        });

        final ctrl = PortfolioController(
          storage: repo,
          initialState: PortfolioState(client: client, activeEntry: entry, entries: [entry]),
          autoInit: false,
        );

        final existing = PortfolioAnalyticsEngine.buildUnifiedTransactions(client).single;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              storageRepositoryProvider.overrideWithValue(repo),
              portfolioProvider.overrideWith((_) => ctrl),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: TransactionEditorScreen(existing: existing),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially shows secA's preserved historical FX (0.5000) and price 200.00
        expect(find.textContaining('0.5000'), findsOneWidget);
        expect(find.text('200.00'), findsOneWidget);

        // Switch security to secBZeroPrice (latestPrice == 0)
        await tester.tap(find.text('Alpha USD (USD)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Beta ZeroPrice USD (USD)').last);
        await tester.pumpAndSettle();

        // Price and total must be cleared (no leftover 200.00 or 100.00), and FX must switch to market 0.9000!
        expect(find.text('200.00'), findsNothing);
        expect(find.text('100.00'), findsNothing);
        expect(find.textContaining('0.5000'), findsNothing);
        expect(find.textContaining('0.9000'), findsOneWidget);

        // Switch security to secCPriced (latestPrice == 100.0): total must use market FX 0.90 -> 90.00 EUR (not 50.00!)
        await tester.tap(find.text('Beta ZeroPrice USD (USD)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gamma Priced USD (USD)').last);
        await tester.pumpAndSettle();

        expect(find.text('100.00'), findsOneWidget); // unit price
        expect(find.text('90.00'), findsOneWidget); // recalculated total = 1 * 100 * 0.90
        expect(find.textContaining('0.9000'), findsOneWidget);
      },
    );
  });

  group('4. replaceFileBytesAtomic handles writeSafUri == false without clearing unsynced flag', () {
    test('Failed SAF write keeps hasUnsyncedChanges=true and triggers SafConflictException on reload',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('pp_saf_replace_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final initialClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(name: 'Initial', currencyCode: 'EUR')],
      );
      final initialBytes =
          PortfolioXmlCodec.encodeBytes(initialClient, format: PortfolioFileFormat.zip);
      final initialHash = sha256.convert(initialBytes).toString();

      final remoteClient = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(name: 'Remote Update', currencyCode: 'EUR')],
      );
      final remoteBytes =
          PortfolioXmlCodec.encodeBytes(remoteClient, format: PortfolioFileFormat.zip);

      var safBytes = initialBytes;
      var allowSafWrites = false;

      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (_) async => true,
        safReaderOverride: (_) async => safBytes,
        safWriterOverride: (_, bytes) async {
          if (!allowSafWrites) return false;
          safBytes = bytes;
          return true;
        },
      );

      final (entry, _) = await repo.importBytes(
        displayName: 'SafReplace',
        bytes: initialBytes,
        safUri: 'content://org.syncthing.documents/document/test.portfolio',
      );
      expect(entry.lastKnownSafSha256, initialHash);
      expect(entry.hasUnsyncedChanges, isFalse);

      // Simulate Drive download replacing local bytes while SAF write returns false
      final updated = await repo.replaceFileBytesAtomic(
        entry,
        remoteBytes,
        format: PortfolioFileFormat.zip,
        hasUnsyncedChanges: false,
      );

      expect(updated.hasUnsyncedChanges, isTrue);
      expect(updated.lastKnownSafSha256, initialHash);

      // Next loadFromEntry MUST detect localPath != stale SAF and raise SafConflictException
      await expectLater(
        repo.loadFromEntry(updated),
        throwsA(isA<SafConflictException>()),
      );

      // Once SAF write succeeds, replaceFileBytesAtomic clears hasUnsyncedChanges and updates hash
      allowSafWrites = true;
      final synced = await repo.replaceFileBytesAtomic(
        updated,
        remoteBytes,
        format: PortfolioFileFormat.zip,
        hasUnsyncedChanges: false,
      );
      expect(synced.hasUnsyncedChanges, isFalse);
      expect(synced.lastKnownSafSha256, sha256.convert(remoteBytes).toString());
    });
  });

  group('5. Analytics & PortfolioClient edge cases', () {
    test('performance_engine honors GROSS_VALUE FX units for fees/taxes and includes interest fees', () {
      final sec = Security(
        name: 'US Equity',
        currencyCode: 'USD',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 5, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 5, 10), price: 100.0),
        ],
      );
      final usdAcc = Account(name: 'USD Cash', currencyCode: 'USD');
      final port = Portfolio(name: 'Broker', referenceAccountUuid: usdAcc.uuid);

      // Market FX is 0.90 EUR/USD, but broker GROSS_VALUE embedded FX is 0.80 EUR/USD!
      port.transactions.add(
        PortfolioTransaction(
          date: DateTime(2026, 5, 1),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(1015.0),
          sharesRaw: PpScale.doubleToShares(10.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(1000.0),
              forexCurrencyCode: 'EUR',
              forexAmountRaw: PpScale.doubleToAmount(800.0),
              exchangeRate: 1.25,
            ),
            TransactionUnit(
              type: TransactionUnitType.fee,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(10.0),
            ),
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(5.0),
            ),
          ],
        ),
      );
      // Interest with BOTH tax and fee units + GROSS_VALUE FX = 0.80 EUR/USD
      usdAcc.transactions.addAll([
        AccountTransaction(
          date: DateTime(2026, 5, 1),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(1015.0),
          type: AccountTransactionType.deposit,
        ),
        AccountTransaction(
          date: DateTime(2026, 5, 1),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(1015.0),
          type: AccountTransactionType.buy,
          securityUuid: sec.uuid,
        ),
        AccountTransaction(
          date: DateTime(2026, 5, 5),
          currencyCode: 'USD',
          amountRaw: PpScale.doubleToAmount(85.0),
          type: AccountTransactionType.interest,
          units: [
            TransactionUnit(
              type: TransactionUnitType.grossValue,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(100.0),
              forexCurrencyCode: 'EUR',
              forexAmountRaw: PpScale.doubleToAmount(80.0),
              exchangeRate: 1.25,
            ),
            TransactionUnit(
              type: TransactionUnitType.tax,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(10.0),
            ),
            TransactionUnit(
              type: TransactionUnitType.fee,
              currencyCode: 'USD',
              amountRaw: PpScale.doubleToAmount(5.0),
            ),
          ],
        ),
      ]);

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [usdAcc],
        portfolios: [port],
        exchangeRates: {
          'USD/EUR': {DateTime(2026, 5, 1): 0.90},
        },
      );

      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 5, 1),
        endDate: DateTime(2026, 5, 10),
      );

      // Broker FX = 0.80 EUR/USD (NOT 0.90):
      // Fees = (10 USD buy fee + 5 USD interest fee) * 0.80 = 12.00 EUR
      // Taxes = (5 USD buy tax + 10 USD interest tax) * 0.80 = 12.00 EUR
      expect(perf.feesInPeriod, closeTo(12.0, 1e-6));
      expect(perf.taxesInPeriod, closeTo(12.0, 1e-6));
    });

    test('performance_engine keeps zero-return weekend days when scaling 24/7 crypto by 365.25', () {
      // 14 calendar days: Mon 2026-06-01 .. Sun 2026-06-14 (2 full weekends = 4 weekend days).
      // 2 weekend days move (Sat Jun 6 & Sun Jun 7 -> 2/4 = 50% > 35% -> classified as 24/7 crypto),
      // while Sat Jun 13 & Sun Jun 14 are flat (0.0% return).
      // Under 365.25 scaling, flat weekend days MUST stay in the sample!
      final dailyPrices = <double>[
        100.0, // Mon Jun 1
        102.0, // Tue Jun 2
        101.0, // Wed Jun 3
        104.0, // Thu Jun 4
        103.0, // Fri Jun 5
        106.0, // Sat Jun 6 (active weekend #1)
        105.0, // Sun Jun 7 (active weekend #2)
        107.0, // Mon Jun 8
        106.0, // Tue Jun 9
        108.0, // Wed Jun 10
        107.0, // Thu Jun 11
        110.0, // Fri Jun 12
        110.0, // Sat Jun 13 (flat weekend: 0% return)
        110.0, // Sun Jun 14 (flat weekend: 0% return)
      ];
      final prices = <SecurityPrice>[];
      for (int i = 0; i < dailyPrices.length; i++) {
        prices.add(
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1 + i), price: dailyPrices[i]),
        );
      }

      final btc = Security(name: 'Bitcoin', currencyCode: 'EUR', prices: prices);
      final port = Portfolio(
        name: 'Crypto',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2026, 6, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: btc.uuid,
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', securities: [btc], portfolios: [port]);

      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2026, 6, 1),
        endDate: DateTime(2026, 6, 14),
      );

      final expectedAllCalendarReturns = <double>[
        0.0, // Day 1 buy at close
        for (int i = 1; i < dailyPrices.length; i++) dailyPrices[i] / dailyPrices[i - 1] - 1.0,
      ];
      final mean =
          expectedAllCalendarReturns.reduce((a, b) => a + b) / expectedAllCalendarReturns.length;
      final variance = expectedAllCalendarReturns
              .map((r) => (r - mean) * (r - mean))
              .reduce((a, b) => a + b) /
          (expectedAllCalendarReturns.length - 1);
      final expectedVol365 = sqrt(variance) * sqrt(365.25);

      expect(perf.volatilityAnnualized, closeTo(expectedVol365, 1e-6));
    });

    test('computeCorrelationMatrix honors asOfDate (DST-safe) and converts prices to baseCurrency', () {
      // Historical anchor in 2022 (far from DateTime.now() so ignoring asOfDate fails immediately!)
      final asOf = DateTime(2022, 12, 31);
      final eurPrices = <SecurityPrice>[];
      final usdPrices = <SecurityPrice>[];
      final usdEurFx = <DateTime, double>{};

      // Generate 52 weekly dates going back from 2022-12-31.
      // USD asset is FLAT at $100 in USD, while USD/EUR FX oscillates cleanly.
      // EUR asset moves proportionally to USD/EUR FX (100 * fx).
      // In native currencies, USD asset has 0 variance (correlation = 0.0).
      // In baseCurrency (EUR), both assets have IDENTICAL EUR returns -> correlation = +1.0!
      for (int i = 0; i < 52; i++) {
        final d = DateTime(asOf.year, asOf.month, asOf.day - (51 - i) * 7);
        final fx = 0.90 + 0.08 * sin(i / 4.0);
        usdEurFx[d] = fx;
        usdPrices.add(SecurityPrice.fromDouble(date: d, price: 100.0));
        eurPrices.add(SecurityPrice.fromDouble(date: d, price: 100.0 * fx));
      }

      final usdSec = Security(name: 'Flat USD Bond', currencyCode: 'USD', prices: usdPrices);
      final eurSec = Security(name: 'FX-Linked EUR', currencyCode: 'EUR', prices: eurPrices);
      final port = Portfolio(
        name: 'Main',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2022, 1, 1),
            currencyCode: 'USD',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: usdSec.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2022, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(900.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: eurSec.uuid,
          ),
        ],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [usdSec, eurSec],
        portfolios: [port],
        exchangeRates: {'USD/EUR': usdEurFx},
      );

      final corr = PortfolioAnalyticsEngine.computeCorrelationMatrix(
        client,
        asOfDate: asOf,
      );
      expect(corr.securities.length, 2);
      expect(corr.matrix[0][1], closeTo(1.0, 1e-6));
      expect(corr.matrix[1][0], closeTo(1.0, 1e-6));
    });

    test('computeFeesAndTaxesByYear does not double-count uFee/uTax on FEES/TAXES transactions', () {
      final acc = Account(
        name: 'Main Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 3, 10),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(12.0),
            type: AccountTransactionType.fees,
            units: [
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(12.0),
              ),
            ],
          ),
          AccountTransaction(
            date: DateTime(2026, 3, 15),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(25.0),
            type: AccountTransactionType.taxes,
            units: [
              TransactionUnit(
                type: TransactionUnitType.tax,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(25.0),
              ),
            ],
          ),
          AccountTransaction(
            date: DateTime(2026, 3, 20),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.dividends,
            units: [
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(3.0),
              ),
              TransactionUnit(
                type: TransactionUnitType.tax,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(15.0),
              ),
            ],
          ),
        ],
      );

      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final res = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(client);

      // Must be 12 + 3 = 15 (NOT 12 + 12 + 3 = 27) and 25 + 15 = 40 (NOT 25 + 25 + 15 = 65)!
      expect(res.totalFees, closeTo(15.0, 1e-6));
      expect(res.feesByYear[2026], closeTo(15.0, 1e-6));
      expect(res.totalTaxes, closeTo(40.0, 1e-6));
      expect(res.taxesByYear[2026], closeTo(40.0, 1e-6));
    });

    test('PortfolioClient.exchangeRates is unmodifiable and interior updates immediately invalidate cache',
        () {
      final externalInner = {
        DateTime(2026, 1, 1): 0.80,
        DateTime(2026, 1, 10): 0.85,
        DateTime(2026, 1, 20): 0.90,
      };
      final externalOuter = {'USD/EUR': externalInner};
      final client = PortfolioClient(baseCurrency: 'EUR', exchangeRates: externalOuter);

      // 1. Public exchangeRates view rejects direct outer and inner mutations
      expect(
        () => client.exchangeRates['GBP/EUR'] = {DateTime(2026, 1, 1): 1.15},
        throwsUnsupportedError,
      );
      expect(
        () => client.exchangeRates['USD/EUR']![DateTime(2026, 1, 10)] = 0.99,
        throwsUnsupportedError,
      );

      // 2. Warm sorted FX cache via non-exact date lookup (Jan 15 -> Jan 10 = 0.85)
      expect(client.getExchangeRate('USD', 'EUR', DateTime(2026, 1, 15)), closeTo(0.85, 1e-9));

      // 3. Mutating the original map passed into constructor must NOT affect client
      externalInner[DateTime(2026, 1, 10)] = 0.50;
      expect(client.getExchangeRate('USD', 'EUR', DateTime(2026, 1, 15)), closeTo(0.85, 1e-9));

      // 4. Updating interior date (same length=3, same firstVal=0.80, same lastVal=0.90!)
      // via setExchangeRate MUST immediately invalidate cache for non-exact lookup on Jan 15!
      client.setExchangeRate('USD/EUR', DateTime(2026, 1, 10), 0.95);
      expect(client.getExchangeRate('USD', 'EUR', DateTime(2026, 1, 15)), closeTo(0.95, 1e-9));
    });
  });

  group('SyncCoordinator stale password cleanup on decrypted reloads', () {
    test('resolveSafConflictKeepExternal clears activePassword and Keystore when external SAF file is decrypted',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tmpDir = await Directory.systemTemp.createTemp('pp_saf_decrypt_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final client = PortfolioClient(baseCurrency: 'EUR');
      const secret = 'SuperSecret123!';
      final encryptedBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.encryptedProtobuf,
        password: secret,
      );
      final decryptedBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.protobuf,
      );

      var externalSafBytes = encryptedBytes;
      final storage = PortfolioStorageRepository(
        baseDirOverride: tmpDir,
        safReaderOverride: (_) async => externalSafBytes,
        safWriterOverride: (_, bytes) async {
          externalSafBytes = bytes;
          return true;
        },
      );
      final (entry, _) = await storage.importBytes(
        displayName: 'Test.portfolio',
        bytes: encryptedBytes,
        password: secret,
        safUri: 'content://org.nextcloud.documents/document/decrypted-test',
      );

      final vault = _InMemoryVault();
      await vault.savePortfolioPassword(entry.id, secret);
      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: _InMemoryPrefs(),
        platform: _CapturingPlatformBridge(),
        autoInit: false,
      );
      addTearDown(controller.dispose);
      final sync = SyncCoordinator(controller: controller);

      await controller.initialize();
      expect(controller.activePassword, secret);
      expect(vault.passwords[entry.id], secret);

      // Desktop decrypts the SAF file externally -> reload via resolveSafConflictKeepExternal
      externalSafBytes = decryptedBytes;
      await sync.resolveSafConflictKeepExternal();

      expect(controller.currentState.activeEntry?.format, PortfolioFileFormat.protobuf);
      expect(controller.activePassword, isNull);
      expect(vault.passwords.containsKey(entry.id), isFalse);
    });

    test('replaceActivePortfolioBytes clears activePassword and Keystore when remote file is decrypted',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tmpDir = await Directory.systemTemp.createTemp('pp_replace_decrypt_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final client = PortfolioClient(baseCurrency: 'EUR');
      const secret = 'RemoteSecret456!';
      final encryptedBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.encryptedProtobuf,
        password: secret,
      );
      final decryptedBytes = PortfolioXmlCodec.encodeBytes(
        client,
        format: PortfolioFileFormat.protobuf,
      );

      final storage = PortfolioStorageRepository(baseDirOverride: tmpDir);
      final (entry, _) = await storage.importBytes(
        displayName: 'Remote.portfolio',
        bytes: encryptedBytes,
        password: secret,
      );

      final vault = _InMemoryVault();
      await vault.savePortfolioPassword(entry.id, secret);
      final controller = PortfolioController(
        storage: storage,
        vault: vault,
        preferences: _InMemoryPrefs(),
        platform: _CapturingPlatformBridge(),
        autoInit: false,
      );
      addTearDown(controller.dispose);
      final sync = SyncCoordinator(controller: controller);

      await controller.initialize();
      expect(controller.activePassword, secret);
      expect(vault.passwords[entry.id], secret);

      await sync.replaceActivePortfolioBytes(bytes: decryptedBytes);

      expect(controller.currentState.activeEntry?.format, PortfolioFileFormat.protobuf);
      expect(controller.activePassword, isNull);
      expect(vault.passwords.containsKey(entry.id), isFalse);
    });
  });
}
