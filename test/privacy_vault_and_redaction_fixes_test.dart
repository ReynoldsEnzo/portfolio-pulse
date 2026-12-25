import 'dart:io';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/logging/app_logger.dart';
import 'package:portfolio_pulse/core/security/secure_vault_service.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/alerts/alerts_screen.dart';
import 'package:portfolio_pulse/features/dashboard/dashboard_screen.dart';
import 'package:portfolio_pulse/features/dividends/dividends_screen.dart';
import 'package:portfolio_pulse/features/fire/fire_simulator_screen.dart';
import 'package:portfolio_pulse/features/holdings/holdings_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/features/transactions/pdf_import_screen.dart';
import 'package:portfolio_pulse/features/transactions/transactions_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

PortfolioController _testPortfolioController(PortfolioState initial) =>
    PortfolioController(
      storage: PortfolioStorageRepository(),
      initialState: initial,
      autoInit: false,
    );

class _FailingDeleteStorage extends FlutterSecureStorage {
  final List<String> attemptedDeleteKeys = [];
  final Set<String> failKeys;

  _FailingDeleteStorage({required this.failKeys});

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    attemptedDeleteKeys.add(key);
    if (failKeys.contains(key)) {
      throw PlatformException(code: 'KEYSTORE_ERROR', message: 'Transient keystore failure on $key');
    }
  }
}

PortfolioClient _buildRichClient() {
  final now = DateTime.now();
  final d0 = DateTime(now.year - 1, now.month, 1);
  final d1 = DateTime(now.year, now.month, 1);
  final sec = Security(
    uuid: 'sec-world',
    name: 'Global Equity ETF',
    tickerSymbol: 'GLBL',
    isin: 'IE00B4L5Y983',
    currencyCode: 'EUR',
    prices: [
      SecurityPrice.fromDouble(date: d0, price: 100.0),
      SecurityPrice.fromDouble(date: d1, price: 123.45),
    ],
  );
  final acc = Account(
    uuid: 'acc-main',
    name: 'Broker Cash',
    currencyCode: 'EUR',
    transactions: [
      AccountTransaction(
        date: d0,
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(10000.0),
        type: AccountTransactionType.deposit,
      ),
      AccountTransaction(
        date: d0,
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(4321.50),
        type: AccountTransactionType.buy,
        securityUuid: sec.uuid,
      ),
      AccountTransaction(
        date: d1,
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(256.78),
        type: AccountTransactionType.dividends,
        securityUuid: sec.uuid,
      ),
    ],
  );
  final port = Portfolio(
    uuid: 'port-main',
    name: 'Main Depot',
    referenceAccountUuid: acc.uuid,
    transactions: [
      PortfolioTransaction(
        date: d0,
        currencyCode: 'EUR',
        amountRaw: PpScale.doubleToAmount(4321.50),
        sharesRaw: PpScale.doubleToShares(43.215),
        type: PortfolioTransactionType.buy,
        securityUuid: sec.uuid,
        note: 'Initial ETF purchase',
      ),
    ],
  );
  final plan = InvestmentPlan(
    name: 'Monthly Global Plan',
    securityUuid: sec.uuid,
    portfolioUuid: port.uuid,
    accountUuid: acc.uuid,
    startDate: d0,
    intervalMonths: 1,
    amountRaw: PpScale.doubleToAmount(789.12),
  );
  return PortfolioClient(
    baseCurrency: 'EUR',
    securities: [sec],
    accounts: [acc],
    portfolios: [port],
    plans: [plan],
  );
}

Widget _wrapTestApp(
  Widget home, {
  required PortfolioClient client,
  required bool discreetMode,
  List<PriceAlertRule> alerts = const [],
}) {
  SharedPreferences.setMockInitialValues({'app_discreet_mode': discreetMode});
  AppFormatters.defaultLocale = 'en_US';
  final ctrl = _testPortfolioController(
    PortfolioState(
      client: client,
      isLoading: false,
      period: ReportingPeriod.max,
      revision: 1,
    ),
  );
  return ProviderScope(
    key: ValueKey('scope_${home.runtimeType}_$discreetMode'),
    overrides: [
      useIsolateAnalyticsProvider.overrideWithValue(false),
      portfolioProvider.overrideWith((_) => ctrl),
      appSettingsProvider.overrideWith((_) {
        final notifier = AppSettingsNotifier();
        // ignore: invalid_use_of_protected_member
        notifier.state = AppSettingsState(
          discreetMode: discreetMode,
          isLoaded: true,
        );
        return notifier;
      }),
      if (alerts.isNotEmpty)
        priceAlertsProvider.overrideWith((_) {
          final notifier = PriceAlertsNotifier();
          // ignore: invalid_use_of_protected_member
          notifier.state = alerts;
          return notifier;
        }),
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
      home: home,
    ),
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('fr_FR');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLogger.clear();
  });

  group('1. Discreet Mode Leaks Fixed', () {
    testWidgets('DividendsScreen BarChart touch tooltip masks currency when discreetMode is on',
        (WidgetTester tester) async {
      final client = _buildRichClient();

      await tester.pumpWidget(_wrapTestApp(
        const DividendsScreen(),
        client: client,
        discreetMode: true,
      ));
      await tester.pumpAndSettle();

      final barChart = tester.widget<BarChart>(find.byType(BarChart));
      final groups = barChart.data.barGroups;
      final nonZeroIdx = groups.indexWhere((g) => g.barRods.first.toY > 0);
      expect(nonZeroIdx, greaterThanOrEqualTo(0));

      final group = groups[nonZeroIdx];
      final rod = group.barRods.first;
      final tooltip = barChart.data.barTouchData.touchTooltipData.getTooltipItem(
        group,
        nonZeroIdx,
        rod,
        0,
      );
      expect(tooltip, isNotNull);
      expect(tooltip!.text, contains('•••••'));
      expect(tooltip.text, isNot(contains('256')));

      // When discreetMode is false, the real formatted currency is returned.
      await tester.pumpWidget(_wrapTestApp(
        const DividendsScreen(),
        client: client,
        discreetMode: false,
      ));
      await tester.pumpAndSettle();

      final barChartVisible = tester.widget<BarChart>(find.byType(BarChart));
      final tooltipVisible = barChartVisible.data.barTouchData.touchTooltipData.getTooltipItem(
        group,
        nonZeroIdx,
        rod,
        0,
      );
      expect(tooltipVisible, isNotNull);
      expect(tooltipVisible!.text, contains('256.78'));
    });

    testWidgets('FireSimulatorScreen LineChart touch tooltip masks currency when discreetMode is on',
        (WidgetTester tester) async {
      final client = _buildRichClient();

      await tester.pumpWidget(_wrapTestApp(
        const FireSimulatorScreen(),
        client: client,
        discreetMode: true,
      ));
      await tester.pumpAndSettle();

      final lineChart = tester.widget<LineChart>(find.byType(LineChart));
      final bars = lineChart.data.lineBarsData;
      expect(bars.length, 4);

      final touchedSpots = [
        for (int i = 0; i < bars.length; i++)
          LineBarSpot(bars[i], i, bars[i].spots.last),
      ];
      final tooltips = lineChart.data.lineTouchData.touchTooltipData.getTooltipItems(touchedSpots);
      expect(tooltips.length, 4);
      for (final item in tooltips) {
        expect(item, isNotNull);
        expect(item!.text, contains('••••'));
        expect(item.text, isNot(contains('€')));
      }
    });

    testWidgets('AlertsScreen masks price alert values and DCA confirmation dialog amount in discreet mode',
        (WidgetTester tester) async {
      final client = _buildRichClient();
      final rule = PriceAlertRule(
        securityUuid: 'sec-world',
        targetPrice: 111.11,
        triggerAbove: true,
      );

      await tester.pumpWidget(_wrapTestApp(
        const AlertsScreen(),
        client: client,
        discreetMode: true,
        alerts: [rule],
      ));
      await tester.pumpAndSettle();

      // Target and current prices must be masked (not 111.11 or 123.45).
      expect(find.textContaining('111.11'), findsNothing);
      expect(find.textContaining('123.45'), findsNothing);
      expect(find.textContaining('•••••'), findsWidgets);

      // Tap Execute on the DCA plan -> confirmation dialog must mask 789.12.
      await tester.tap(find.text('Execute'));
      await tester.pumpAndSettle();
      expect(find.textContaining('789.12'), findsNothing);
      expect(find.textContaining('•••••'), findsWidgets);
    });

    testWidgets('PdfImportScreen masks shares, unit price, fees, taxes and net amount in discreet mode',
        (WidgetTester tester) async {
      final client = _buildRichClient();
      final parsed = ParsedBrokerTransaction(
        brokerName: 'TestBroker',
        mode: ParsedBrokerMode.buy,
        date: DateTime(2026, 5, 15),
        dateDetected: true,
        isin: 'IE00B4L5Y983',
        securityNameHint: 'Global Equity ETF',
        shares: 43.215,
        unitPrice: 123.45,
        totalAmount: 5334.89,
        fees: 9.87,
        taxes: 4.56,
        currencyCode: 'EUR',
        rawExcerpt: 'TestBroker Buy 43.215',
      );

      await tester.pumpWidget(_wrapTestApp(
        PdfImportScreen(initialParsedTransactions: [parsed]),
        client: client,
        discreetMode: true,
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('43.215'), findsNothing);
      expect(find.textContaining('123.45'), findsNothing);
      expect(find.textContaining('5,334.89'), findsNothing);
      expect(find.textContaining('9.87'), findsNothing);
      expect(find.textContaining('4.56'), findsNothing);
      expect(find.text('••••'), findsOneWidget);
      expect(find.text('•••••'), findsNWidgets(2));
      expect(find.text('••••• / •••••'), findsOneWidget);
    });

    testWidgets(
        'DashboardScreen hides share count on asset cards and disables amount-digit transaction search in discreet mode',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = _buildRichClient();

      await tester.pumpWidget(_wrapTestApp(
        const DashboardScreen(),
        client: client,
        discreetMode: true,
      ));
      await tester.pumpAndSettle();

      // Asset card must mask share count so shares * unitPrice cannot reveal position value.
      expect(find.textContaining('43.215'), findsNothing);
      expect(find.textContaining('•••• shares'), findsOneWidget);

      // Open Global Search and type exact transaction amount digits ("4321.50").
      await tester.tap(find.byTooltip('Global Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '4321');
      await tester.pumpAndSettle();

      // Must NOT match transactions by raw amount digits when discreetMode is on.
      expect(find.textContaining('Transactions ('), findsNothing);

      // Searching by note/title still works, with amount masked.
      await tester.enterText(find.byType(TextField), 'Initial ETF purchase');
      await tester.pumpAndSettle();
      expect(find.textContaining('Transactions (1)'), findsOneWidget);
      expect(find.textContaining('4,321.50'), findsNothing);
    });

    testWidgets('Dashboard Global Search allows amount-digit search when discreetMode is off',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = _buildRichClient();

      await tester.pumpWidget(_wrapTestApp(
        const DashboardScreen(),
        client: client,
        discreetMode: false,
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('43.2150 shares'), findsOneWidget);

      await tester.tap(find.byTooltip('Global Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '4321.50');
      await tester.pumpAndSettle();

      expect(find.textContaining('Transactions ('), findsOneWidget);
    });

    testWidgets('HoldingsScreen, SecurityDetailScreen, and TransactionsScreen mask share counts in discreet mode',
        (WidgetTester tester) async {
      final client = _buildRichClient();

      // HoldingsScreen
      await tester.pumpWidget(_wrapTestApp(
        const HoldingsScreen(),
        client: client,
        discreetMode: true,
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('43.215'), findsNothing);

      // SecurityDetailScreen
      await tester.pumpWidget(_wrapTestApp(
        const SecurityDetailScreen(securityUuid: 'sec-world'),
        client: client,
        discreetMode: true,
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('43.215'), findsNothing);
      // Avg cost legend must also be masked (100.00 cost basis not leaked in chart legend).
      expect(find.text('Avg. Cost •••••'), findsOneWidget);

      // TransactionsScreen
      await tester.pumpWidget(_wrapTestApp(
        const TransactionsScreen(),
        client: client,
        discreetMode: true,
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('43.215'), findsNothing);
    });
  });

  group('2. SecureVaultService Hardening & iCloud Backup Exclusion', () {
    test('SecureVaultService default storage disables Android resetOnError and locks iOS Keychain to this device',
        () {
      final vault = SecureVaultService();
      final androidOpts = vault.storage.aOptions.toMap();
      final iosOpts = vault.storage.iOptions.toMap();

      expect(androidOpts['resetOnError'], 'false');
      expect(iosOpts['accessibility'], 'unlocked_this_device');
      expect(iosOpts['synchronizable'], 'false');
    });

    test('deletePortfolioPassword and clearWebDavCredentials log and rethrow failures instead of swallowing',
        () async {
      final failing = _FailingDeleteStorage(failKeys: {'pp_pwd_p1', 'webdav_url'});
      final vault = SecureVaultService(storage: failing);

      await expectLater(
        vault.deletePortfolioPassword('p1'),
        throwsA(isA<PlatformException>()),
      );

      // clearWebDavCredentials must still attempt to delete ALL 3 keys even if the first fails,
      // and then rethrow the failure.
      await expectLater(
        vault.clearWebDavCredentials(),
        throwsA(isA<PlatformException>()),
      );
      expect(
        failing.attemptedDeleteKeys,
        containsAllInOrder(['pp_pwd_p1', 'webdav_url', 'webdav_user', 'webdav_pass']),
      );

      final logs = AppLogger.exportAnonymizedText();
      expect(logs, contains('[SecureVault]'));
      expect(logs, contains('Failed to delete portfolio password'));
      expect(logs, contains('Failed to delete WebDAV credential'));
    });

    test('PortfolioStorageRepository excludes storage directories, .portfolio files, and .bak backups from cloud backup',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_icloud_excl_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final excludedPaths = <String>[];
      final repo = PortfolioStorageRepository(
        baseDirOverride: tempDir,
        backupExclusionOverride: (path) async {
          excludedPaths.add(path);
          return true;
        },
      );

      final client = _buildRichClient();
      final bytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);
      final (entry, _) = await repo.importBytes(displayName: 'Private', bytes: bytes);
      await repo.saveClient(entry, client);

      expect(excludedPaths, contains(p.join(tempDir.path, 'portfolio_pulse')));
      expect(excludedPaths, contains(p.join(tempDir.path, 'portfolio_pulse', 'files')));
      expect(excludedPaths, contains(p.join(tempDir.path, 'portfolio_pulse', 'backups')));
      expect(excludedPaths, contains(entry.localPath));
      expect(excludedPaths.any((path) => path.endsWith('.bak')), isTrue);
    });

    test('iOS AppDelegate registers excludeFromBackup handler using isExcludedFromBackup (NSURLIsExcludedFromBackupKey)',
        () async {
      final appDelegate = await File('ios/Runner/AppDelegate.swift').readAsString();
      expect(appDelegate, contains('com.portfoliopulse/native'));
      expect(appDelegate, contains('"excludeFromBackup"'));
      expect(appDelegate, contains('isExcludedFromBackup'));
      expect(appDelegate, contains('setResourceValues'));
    });
  });

  group('3. AppLogger Diagnostic Redaction Bypasses', () {
    test('Redacts Android SAF content:// URIs, file:// URIs, spaced paths, /sdcard/ paths, and SocketException hostnames',
        () {
      const cases = <String, List<String>>{
        'readSafUri failed (PlatformException: content://com.nextcloud.client.documents/document/primary%3ADocuments%2FMy%20Secret.portfolio)': [
          'nextcloud',
          'Documents',
          'Secret.portfolio',
          'content://',
        ],
        'SAF error on content://com.android.externalstorage.documents/document/primary:Documents/My RealName.portfolio during sync': [
          'externalstorage',
          'RealName',
          'content://',
        ],
        "FileSystemException: Cannot open file, path = '/storage/emulated/0/Documents/My RealName.portfolio' (OS Error: Permission denied)": [
          'storage',
          'RealName',
          '.portfolio',
        ],
        'Failed to read /storage/emulated/0/Documents/My RealName.portfolio during backup': [
          'storage',
          'RealName',
          '.portfolio',
        ],
        'Failed to read /storage/emulated/0/My Secret Folder/John Doe/Main Portfolio.portfolio.bak': [
          'Secret',
          'John',
          'Doe',
          'Portfolio',
        ],
        'Failed to read /sdcard/Download/John Doe Portfolio.xml (errno = 2)': [
          'sdcard',
          'John',
          'Doe',
          'Portfolio.xml',
        ],
        'Opened file:///sdcard/My Folder/Private RealName.portfolio': [
          'file://',
          'sdcard',
          'Private',
          'RealName',
        ],
        "SocketException: Failed host lookup: 'nextcloud.myhomelab.fr' (OS Error: No address associated with hostname, errno = 7)": [
          'nextcloud.myhomelab.fr',
          'myhomelab',
        ],
        'SocketException: Connection refused (OS Error: Connection refused, errno = 111), address = my.nas.local, port = 443': [
          'my.nas.local',
        ],
        'SocketException: Connection timed out (OS Error: Connection timed out, errno = 110), address = 192.168.1.42, port = 8443': [
          '192.168.1.42',
        ],
        'SocketException: Cannot connect to private-dav.mydomain.de:8443': [
          'private-dav.mydomain.de',
        ],
        'SocketException: Unable to reach home-nas.duckdns.org': [
          'home-nas.duckdns.org',
        ],
      };

      for (final entry in cases.entries) {
        final sanitized = AppLogger.sanitizeMessage(entry.key);
        for (final forbidden in entry.value) {
          expect(
            sanitized,
            isNot(contains(forbidden)),
            reason: 'Expected "$forbidden" to be redacted from: $sanitized',
          );
        }
        // Sanitization must be strictly idempotent (since AppLogger._add & format() both run it).
        expect(AppLogger.sanitizeMessage(sanitized), sanitized);
      }
    });

    test('Preserves surrounding non-sensitive log text and redaction tags without over-eating', () {
      const sample =
          'Failed https://nextcloud.myserver.fr/dav/test.portfolio for alice@example.org '
          'at /storage/emulated/0/Documents/My RealName.portfolio '
          'Authorization: Bearer secretToken123 ISIN IE00B4L5Y983';
      final out = AppLogger.sanitizeMessage(sample);
      expect(
        out,
        'Failed [URL_REDACTED] for [EMAIL_REDACTED] at [PATH_REDACTED] '
        'Authorization: [REDACTED] ISIN [ISIN_REDACTED]',
      );
      expect(AppLogger.sanitizeMessage(out), out);

      // Exporting through AppLogger ring buffer produces identical sanitized payload.
      AppLogger.clear();
      AppLogger.error('Sync', sample);
      final exported = AppLogger.exportAnonymizedText();
      expect(exported, contains(out));
      expect(exported, isNot(contains('RealName')));
      expect(exported, isNot(contains('myserver')));
    });
  });
}
