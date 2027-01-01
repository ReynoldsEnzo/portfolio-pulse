import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portfolio_pulse/core/formatting/formatters.dart';
import 'package:portfolio_pulse/core/l10n/generated/app_localizations.dart';
import 'package:portfolio_pulse/core/theme/app_theme.dart';
import 'package:portfolio_pulse/core/widgets/fintech_widgets.dart';
import 'package:portfolio_pulse/data/storage/portfolio_storage.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart';
import 'package:portfolio_pulse/data/sync/webdav_sync_service.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/models/portfolio_models.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/portfolio_xml_codec.dart';
import 'package:portfolio_pulse/features/risk/risk_and_fees_screen.dart';
import 'package:portfolio_pulse/features/securities/security_detail_screen.dart';
import 'package:portfolio_pulse/features/transactions/transactions_screen.dart';
import 'package:portfolio_pulse/state/portfolio_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockStreamingHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;

  _MockStreamingHttpClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => handler(request);
}

PortfolioController _testPortfolioController(PortfolioState initial) =>
    PortfolioController(
      storage: PortfolioStorageRepository(),
      initialState: initial,
      autoInit: false,
    );

Widget _wrapApp(
  Widget child, {
  required PortfolioController controller,
  ThemeData? theme,
}) {
  AppFormatters.defaultLocale = 'en_US';
  return ProviderScope(
    overrides: [
      useIsolateAnalyticsProvider.overrideWithValue(false),
      portfolioProvider.overrideWith((_) => controller),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.lightTheme,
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

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_US');
    await initializeDateFormatting('fr_FR');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('1. CI, Release Hygiene & Android Manifest Hardening', () {
    test('ci.yml & release.yml enforce FOSS Gradle verification, Kotlin tests, FOSS APKs, GITHUB_REPO_NAME, and Properties escaping',
        () async {
      final ciYml = await File('.github/workflows/ci.yml').readAsString();
      expect(ciYml, contains('./gradlew -Pfoss=true verifyFossDependencies'));

      final releaseYml = await File('.github/workflows/release.yml').readAsString();
      expect(releaseYml, contains('--split-debug-info=build/app/outputs/symbols-universal'));
      expect(releaseYml, contains('--split-debug-info=build/app/outputs/symbols-split'));
      expect(releaseYml, contains('--split-debug-info=build/app/outputs/symbols-foss-universal'));
      expect(releaseYml, contains('--split-debug-info=build/app/outputs/symbols-foss-split'));
      expect(releaseYml, contains('name: portfolio-pulse-debug-symbols'));
      expect(releaseYml, contains('Verify tag matches pubspec.yaml version'));
      expect(releaseYml, contains('./gradlew :app:testDebugUnitTest'));
      expect(releaseYml, contains('./gradlew -Pfoss=true verifyFossDependencies'));
      expect(releaseYml, contains('GITHUB_REPO_OWNER'));
      expect(releaseYml, contains('GITHUB_REPO_NAME'));
      expect(releaseYml, contains('portfolio-pulse-\${VERSION_TAG}-arm64-v8a.apk'));
      expect(releaseYml, contains('portfolio-pulse-\${VERSION_TAG}-universal.apk'));
      expect(releaseYml, contains('portfolio-pulse-\${VERSION_TAG}-foss-arm64-v8a.apk'));
      expect(releaseYml, contains('portfolio-pulse-\${VERSION_TAG}-foss-universal.apk'));
      expect(releaseYml, contains('escape_java_property'));
      expect(releaseYml, isNot(contains("printf 'storePassword=%s\\n'")));
    });

    test('pubspec.yaml pins intl, analysis_options analyzes packages, keystore script fixes PKCS12 & escaping, and ProGuard has no blanket keeps',
        () async {
      final pubspec = await File('pubspec.yaml').readAsString();
      expect(pubspec, isNot(contains('intl: any')));

      final analysisOpts = await File('analysis_options.yaml').readAsString();
      expect(analysisOpts, isNot(contains('packages/**')));

      final keystoreSh = await File('scripts/generate_release_keystore.sh').readAsString();
      expect(keystoreSh, contains('-storetype PKCS12'));
      expect(keystoreSh, contains('KEY_PASS="\$STORE_PASS"'));
      expect(keystoreSh, contains('-storepass:env'));
      expect(keystoreSh, contains('-keypass:env'));
      expect(keystoreSh, contains('escape_java_property'));
      expect(keystoreSh, isNot(contains('-storepass "')));
      expect(keystoreSh, isNot(contains('-keypass "')));

      final proguard = await File('android/app/proguard-rules.pro').readAsString();
      expect(proguard, isNot(contains('-keep class io.flutter.**')));
      expect(proguard, isNot(contains('-keep class io.flutter.plugins.**')));
      expect(proguard, isNot(contains('-keep class com.portfoliopulse.portfolio_pulse.**')));
      expect(proguard, isNot(contains('-keep class com.tom_roush.pdfbox.**')));
      expect(proguard, contains('io.flutter.plugins.GeneratedPluginRegistrant'));
      expect(proguard, contains('com.tom_roush.pdfbox.pdmodel.encryption.SecurityHandler'));
      expect(proguard, contains('androidx.work.impl.WorkDatabase_Impl'));
    });

    test('GitHubUpdateService.selectBestApkAsset never confuses standard and FOSS APKs', () {
      final mixedReleaseAssets = [
        {'name': 'portfolio-pulse-v1.10.6-arm64-v8a.apk', 'browser_download_url': 'https://github.com/x/arm64.apk'},
        {'name': 'portfolio-pulse-v1.10.6-foss-arm64-v8a.apk', 'browser_download_url': 'https://github.com/x/foss-arm64.apk'},
        {'name': 'portfolio-pulse-v1.10.6-foss-universal.apk', 'browser_download_url': 'https://github.com/x/foss-u.apk'},
        {'name': 'portfolio-pulse-v1.10.6-foss-x86_64.apk', 'browser_download_url': 'https://github.com/x/foss-x86_64.apk'},
        {'name': 'portfolio-pulse-v1.10.6-universal.apk', 'browser_download_url': 'https://github.com/x/u.apk'},
        {'name': 'portfolio-pulse-v1.10.6-x86_64.apk', 'browser_download_url': 'https://github.com/x/x86_64.apk'},
      ];
      expect(
        GitHubUpdateService.selectBestApkAsset(mixedReleaseAssets, 'x86_64')?['name'],
        'portfolio-pulse-v1.10.6-x86_64.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(mixedReleaseAssets, 'riscv64')?['name'],
        'portfolio-pulse-v1.10.6-universal.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(mixedReleaseAssets, 'x86_64', foss: true)?['name'],
        'portfolio-pulse-v1.10.6-foss-x86_64.apk',
      );
      expect(
        GitHubUpdateService.selectBestApkAsset(mixedReleaseAssets, 'riscv64', foss: true)?['name'],
        'portfolio-pulse-v1.10.6-foss-universal.apk',
      );
    });

    test('AndroidManifest declares dataExtractionRules and MainActivity uses graceful shutdown()',
        () async {
      final manifest = await File('android/app/src/main/AndroidManifest.xml').readAsString();
      expect(manifest, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));

      final rulesXml =
          await File('android/app/src/main/res/xml/data_extraction_rules.xml').readAsString();
      expect(rulesXml, contains('<cloud-backup'));
      expect(rulesXml, contains('<device-transfer>'));
      expect(rulesXml, contains('<exclude domain="root"'));

      final mainActivity = await File(
        'android/app/src/main/kotlin/com/portfoliopulse/portfolio_pulse/MainActivity.kt',
      ).readAsString();
      expect(mainActivity, contains('safExecutor.shutdown()'));
      expect(mainActivity, contains('pdfExecutor.shutdown()'));
      expect(mainActivity, isNot(contains('shutdownNow()')));
    });
  });

  group('2. Sync Stream Timeouts & HTTPS-only APK Update Redirects', () {
    test('WebDavSyncService times out stalled downloadFile and listPortfolioFiles streams',
        () async {
      final downloadStall = StreamController<List<int>>();
      final propfindStall = StreamController<List<int>>();
      addTearDown(downloadStall.close);
      addTearDown(propfindStall.close);

      final client = _MockStreamingHttpClient((req) async {
        if (req.method == 'PROPFIND') {
          propfindStall.add('<D:multistatus'.codeUnits);
          return http.StreamedResponse(propfindStall.stream, 207);
        }
        downloadStall.add([1, 2, 3, 4]);
        return http.StreamedResponse(downloadStall.stream, 200);
      });

      final svc = WebDavSyncService(
        httpClient: client,
        streamChunkTimeout: const Duration(milliseconds: 60),
      );

      await expectLater(
        svc.downloadFile(
          baseUrl: 'https://dav.example.com/files/',
          fileHrefOrName: 'test.portfolio',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<TimeoutException>()),
      );

      await expectLater(
        svc.listPortfolioFiles(
          baseUrl: 'https://dav.example.com/files/',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('GoogleDriveTransport.readBoundedStream enforces chunk timeout and byte cap', () async {
      final stall = StreamController<List<int>>();
      addTearDown(stall.close);
      stall.add([1, 2, 3]);

      await expectLater(
        GoogleDriveTransport.readBoundedStream(
          stall.stream,
          chunkTimeout: const Duration(milliseconds: 60),
        ),
        throwsA(isA<TimeoutException>()),
      );

      await expectLater(
        GoogleDriveTransport.readBoundedStream(
          Stream.fromIterable([
            List<int>.filled(600, 1),
            List<int>.filled(600, 2),
          ]),
          maxBytes: 1000,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('GitHubUpdateService blocks HTTPS -> HTTP downgrade redirects and follows HTTPS redirects',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('pp_upd_redir_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final apkBytes = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]);
      final apkSha = sha256.convert(apkBytes).toString();
      final visited = <String>[];

      // 1. HTTPS -> HTTP downgrade on APK download must throw FormatException immediately
      final downgradeClient = _MockStreamingHttpClient((req) async {
        visited.add(req.url.toString());
        expect(req.followRedirects, isFalse);
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(
            Stream.value('$apkSha  portfolio-pulse-v9.9.9-arm64-v8a.apk\n'.codeUnits),
            200,
          );
        }
        return http.StreamedResponse(
          const Stream<List<int>>.empty(),
          302,
          headers: {'location': 'http://insecure.example.com/evil.apk'},
        );
      });

      final svcDowngrade = GitHubUpdateService(
        httpClient: downgradeClient,
        cacheDirOverride: tempDir,
      );
      final release = GitHubReleaseInfo(
        tagName: 'v9.9.9',
        version: '9.9.9',
        title: 'v9.9.9',
        releaseNotes: '',
        htmlUrl: 'https://github.com/test/test',
        apkAssetName: 'portfolio-pulse-v9.9.9-arm64-v8a.apk',
        apkDownloadUrl:
            'https://github.com/${GitHubUpdateService.repoOwner}/${GitHubUpdateService.repoName}/releases/download/v9.9.9/portfolio-pulse-v9.9.9-arm64-v8a.apk',
        sha256SumsUrl:
            'https://github.com/${GitHubUpdateService.repoOwner}/${GitHubUpdateService.repoName}/releases/download/v9.9.9/SHA256SUMS.txt',
        isUpdateAvailable: true,
      );

      await expectLater(
        svcDowngrade.downloadVerifyAndInstall(release, onProgress: (_, _) {}),
        throwsA(isA<FormatException>()),
      );
      expect(visited.any((u) => u.startsWith('http://')), isFalse);

      // 2. HTTPS -> HTTP downgrade on checkForUpdate must also throw FormatException
      final apiDowngradeClient = _MockStreamingHttpClient((req) async {
        return http.StreamedResponse(
          const Stream<List<int>>.empty(),
          301,
          headers: {'location': 'http://api.github.com/downgraded'},
        );
      });
      final svcApiDowngrade = GitHubUpdateService(httpClient: apiDowngradeClient);
      await expectLater(
        svcApiDowngrade.checkForUpdate(overrideCurrentVersion: '1.0.0'),
        throwsA(isA<FormatException>()),
      );

      // 3. Valid HTTPS -> HTTPS redirect on checkForUpdate succeeds
      final httpsRedirectClient = _MockStreamingHttpClient((req) async {
        if (req.url.host == 'api.github.com') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'location': 'https://redirected.github.com/release.json'},
          );
        }
        return http.StreamedResponse(
          Stream.value(
            '{"tag_name":"v2.0.0","name":"v2.0.0","body":"notes","html_url":"https://github.com/test/test","assets":[]}'
                .codeUnits,
          ),
          200,
        );
      });
      final svcHttpsOk = GitHubUpdateService(httpClient: httpsRedirectClient);
      final info = await svcHttpsOk.checkForUpdate(overrideCurrentVersion: '1.0.0');
      expect(info.version, '2.0.0');
      expect(info.isUpdateAvailable, isTrue);
    });
  });

  group('3. Analytics & Parser Edge Cases', () {
    test('Negative boundary wealth handled accurately in XIRR and TTWROR', () {
      // Case A: Negative starting wealth (-500 EUR overdraft), deposit 1500 EUR on period start
      // (net equity = +1000 EUR), grows +10% over 1 year to +1100 EUR.
      final sec = Security(
        name: 'Equity',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 110.0),
        ],
      );
      final acc = Account(
        name: 'Margin Cash',
        currencyCode: 'EUR',
        transactions: [
          // Pre-period overdraft of -500 EUR
          AccountTransaction(
            date: DateTime(2024, 12, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            type: AccountTransactionType.removal,
          ),
          // Deposit 1500 EUR on 2025-01-01 -> pays off -500 overdraft + funds 1000 EUR purchase
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1500.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            type: AccountTransactionType.buy,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final port = Portfolio(
        name: 'Depot',
        referenceAccountUuid: acc.uuid,
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.buy,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [acc],
        portfolios: [port],
      );

      final perf = PortfolioAnalyticsEngine.computePerformance(
        client,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2026, 1, 1),
      );
      expect(perf.startWealth, closeTo(-500.0, 1e-2));
      expect(perf.endWealth, closeTo(1100.0, 1e-2));
      expect(perf.absoluteGain, closeTo(100.0, 1e-2));
      // Before fix: startWealth = -500 was dropped, producing -26.7% IRR instead of +10%!
      expect(perf.irr, closeTo(0.10, 0.01));

      // Case B: Negative ending wealth (started at +1000, withdrew +1500 mid-year, ended at -400)
      final accNegEnd = Account(
        name: 'Overdraft End',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2024, 12, 15),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            type: AccountTransactionType.deposit,
          ),
          AccountTransaction(
            date: DateTime(2025, 7, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            type: AccountTransactionType.interest,
          ),
          AccountTransaction(
            date: DateTime(2025, 7, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1500.0),
            type: AccountTransactionType.removal,
          ),
        ],
      );
      final perfNegEnd = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', accounts: [accNegEnd]),
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2026, 1, 1),
      );
      expect(perfNegEnd.endWealth, closeTo(-400.0, 1e-2));
      expect(perfNegEnd.absoluteGain, closeTo(100.0, 1e-2));
      // Before fix: endWealth = -400 was dropped, inflating IRR to >100% instead of ~20%!
      expect(perfNegEnd.irr, greaterThan(0.05));
      expect(perfNegEnd.irr, lessThan(0.35));

      // Case C: TTWROR must not explode when a tiny deposit crosses from negative wealth to +1 EUR
      final secC = Security(
        name: 'Small',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 2), price: 105.0),
        ],
      );
      final accC = Account(
        name: 'Cash C',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(150.0),
            type: AccountTransactionType.removal,
          ),
          // Repay overdraft + 1 EUR on day 2 while stock moves +5 EUR
          AccountTransaction(
            date: DateTime(2025, 1, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(51.0),
            type: AccountTransactionType.deposit,
          ),
        ],
      );
      final portC = Portfolio(
        name: 'Port C',
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(100.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secC.uuid,
          ),
        ],
      );
      final perfC = PortfolioAnalyticsEngine.computePerformance(
        PortfolioClient(baseCurrency: 'EUR', securities: [secC], accounts: [accC], portfolios: [portC]),
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 1, 2),
      );
      // Must NOT explode to +500% on day 2
      expect(perfC.ttwror.abs(), lessThan(0.5));
    });

    test('FIFO handles same-day timestamps and short-sell / cover positions accurately', () {
      final secSameDay = Security(name: 'SameDay', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2025, 5, 1), 110.0);
      final secShort = Security(name: 'ShortCo', currencyCode: 'EUR')
        ..upsertPrice(DateTime(2025, 5, 1), 100.0)
        ..upsertPrice(DateTime(2025, 5, 5), 80.0)
        ..upsertPrice(DateTime(2025, 5, 10), 90.0);

      final port = Portfolio(
        name: 'Main',
        transactions: [
          // Date-only 00:00 sell + timestamped 14:30 buy on the exact same calendar day
          PortfolioTransaction(
            date: DateTime(2025, 5, 1, 0, 0),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1100.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.sell,
            securityUuid: secSameDay.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2025, 5, 1, 14, 30),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.buy,
            securityUuid: secSameDay.uuid,
          ),
          // True short sell on May 1 (10 shares @ 100 = 1000 proceeds), cover 6 shares on May 10 @ 90 = 540
          PortfolioTransaction(
            date: DateTime(2025, 5, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.sell,
            securityUuid: secShort.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2025, 5, 10),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(540.0),
            sharesRaw: PpScale.doubleToShares(6.0),
            type: PortfolioTransactionType.buy,
            securityUuid: secShort.uuid,
          ),
        ],
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secSameDay, secShort],
        portfolios: [port],
      );

      // As of May 5 (before short cover): SameDay is flat with +100 realized; ShortCo is -10 shares with 0 realized & +200 unrealized!
      final stmtMay5 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2025, 5, 5),
      );
      expect(stmtMay5.positions.where((p) => p.security.uuid == secSameDay.uuid), isEmpty);
      final shortMay5 = stmtMay5.positions.singleWhere((p) => p.security.uuid == secShort.uuid);
      expect(shortMay5.shares, closeTo(-10.0, 1e-6));
      expect(shortMay5.marketValueBase, closeTo(-800.0, 1e-2));
      expect(shortMay5.fifoCostBasisBase, closeTo(-1000.0, 1e-2));
      expect(shortMay5.unrealizedGainBase, closeTo(200.0, 1e-2));
      expect(shortMay5.realizedGainBase, closeTo(0.0, 1e-2));
      expect(stmtMay5.totalRealizedGainBase, closeTo(100.0, 1e-2));

      // As of May 10 (after covering 6 shares at 90):
      // Realized on short cover = 600 - 540 = +60; remaining short = -4 shares (proceeds -400, market -360, unrealized +40)
      final stmtMay10 = PortfolioAnalyticsEngine.computeStatementOfAssets(
        client,
        asOfDate: DateTime(2025, 5, 10),
      );
      final shortMay10 = stmtMay10.positions.singleWhere((p) => p.security.uuid == secShort.uuid);
      expect(shortMay10.shares, closeTo(-4.0, 1e-6));
      expect(shortMay10.realizedGainBase, closeTo(60.0, 1e-2));
      expect(shortMay10.unrealizedGainBase, closeTo(40.0, 1e-2));
      expect(stmtMay10.totalRealizedGainBase, closeTo(160.0, 1e-2));
    });

    test('Synthetic envelope dividend sweep does not drag investedCapital downward', () {
      final sharedAcc = Account(name: 'Shared Cash', currencyCode: 'EUR');
      final sec = Security(
        name: 'Div ETF',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2025, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2025, 12, 31), price: 100.0),
        ],
      );
      final portA = Portfolio(name: 'Port A', referenceAccountUuid: sharedAcc.uuid);
      final portB = Portfolio(name: 'Port B', referenceAccountUuid: sharedAcc.uuid);

      portA.transactions.add(
        PortfolioTransaction(
          date: DateTime(2025, 1, 1),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(2000.0),
          sharesRaw: PpScale.doubleToShares(20.0),
          type: PortfolioTransactionType.buy,
          securityUuid: sec.uuid,
          crossEntry: CrossEntryRef(
            type: CrossEntryType.buySell,
            portfolioUuid: portA.uuid,
            accountUuid: sharedAcc.uuid,
          ),
        ),
      );
      sharedAcc.transactions.add(
        AccountTransaction(
          date: DateTime(2025, 6, 15),
          currencyCode: 'EUR',
          amountRaw: PpScale.doubleToAmount(200.0),
          type: AccountTransactionType.dividends,
          securityUuid: sec.uuid,
        ),
      );

      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        accounts: [sharedAcc],
        portfolios: [portA, portB],
      );
      final scopedA = PortfolioAnalyticsEngine.createFilteredClient(
        client,
        portfolioUuid: portA.uuid,
      );
      final perfA = PortfolioAnalyticsEngine.computePerformance(
        scopedA,
        startDate: DateTime(2025, 1, 1),
        endDate: DateTime(2025, 12, 31),
      );

      expect(perfA.dividendsInPeriod, closeTo(200.0, 1e-2));
      expect(perfA.absoluteGain, closeTo(200.0, 1e-2));
      // Invested capital MUST remain 2000.0 EUR (not dragged down to 1800.0 by dividend sweep!)
      expect(perfA.series.last.investedCapital, closeTo(2000.0, 1e-2));
    });

    test('ZIP codec rejects corrupted payload via CRC-32 verification', () {
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        accounts: [Account(name: 'Cash', currencyCode: 'EUR')],
      );
      final zipBytes = PortfolioXmlCodec.encodeBytes(client, format: PortfolioFileFormat.zip);

      // Verify clean decode succeeds first
      expect(PortfolioXmlCodec.decodeBytes(zipBytes).client.accounts.single.name, 'Cash');

      // Flip a bit in the central directory's stored CRC-32 (offset +16 inside PK\x01\x02 header)
      final tampered = Uint8List.fromList(zipBytes);
      int cdOffset = -1;
      for (int i = 0; i <= tampered.length - 4; i++) {
        if (tampered[i] == 0x50 &&
            tampered[i + 1] == 0x4B &&
            tampered[i + 2] == 0x01 &&
            tampered[i + 3] == 0x02) {
          cdOffset = i;
          break;
        }
      }
      expect(cdOffset, greaterThan(0));
      tampered[cdOffset + 16] ^= 0xFF;

      expect(
        () => PortfolioXmlCodec.decodeBytes(tampered),
        throwsA(isA<FormatException>()),
      );
    });

    test('BrokerPdfImporter fixes newline bleeding, thousands separators, and multi-order statements',
        () {
      // 1. Newline bleeding: number must NOT merge with digits on the following line
      const newlineSample = '''
BoursoBank
ACHAT
AMUNDI MSCI WORLD
ISIN : LU1681043599
Quantité : 10
15/05/2026
Cours : 100,00 EUR
Frais : 2,00 EUR
Montant net : 1 002,00 EUR
''';
      final pNewline = BrokerPdfImporter.parseStatementText(newlineSample);
      expect(pNewline.shares, closeTo(10.0, 1e-6));
      expect(pNewline.date, DateTime(2026, 5, 15));
      expect(pNewline.totalAmount, closeTo(1002.0, 1e-2));

      // 2. Thousands separators (DE dot thousands + EU fractional shares; US comma thousands)
      const deThousands = '''
Trade Republic Bank GmbH
Kauf
Apple Inc.
US0378331005
Datum : 14.08.2026
Stück: 1,250
Kurs: 800,00 EUR
Gesamtbetrag: 1.000 EUR
''';
      final pDe = BrokerPdfImporter.parseStatementText(deThousands);
      expect(pDe.shares, closeTo(1.25, 1e-6));
      expect(pDe.totalAmount, closeTo(1000.0, 1e-2));

      const usThousands = '''
Interactive Brokers
Buy
Microsoft Corp
US5949181045
Date: 2026-08-14
Shares: 1,000
Price: 400.00 USD
Fees: 1.50 USD
Net Amount: 1,234,567 USD
''';
      final pUs = BrokerPdfImporter.parseStatementText(usThousands);
      expect(pUs.shares, closeTo(1000.0, 1e-6));
      expect(pUs.totalAmount, closeTo(1234567.0, 1e-2));

      // 3. Multi-order statement with SAME ISIN and NO blank lines between ACHAT and VENTE
      const multiSameIsinNoBlank = '''
FORTUNEO - RELEVÉ D'OPÉRATIONS
Ordre 1 - 01/04/2026
ACHAT
AMUNDI MSCI WORLD
ISIN : LU1681043599
Quantité : 2
Cours : 500,00 EUR
Montant net : 1 000,00 EUR
Ordre 2 - 15/04/2026
VENTE
AMUNDI MSCI WORLD
ISIN : LU1681043599
Quantité : 1
Cours : 520,00 EUR
Montant net : 520,00 EUR
''';
      final orders = BrokerPdfImporter.parseAllTransactions(multiSameIsinNoBlank);
      expect(orders.length, 2);
      expect(orders[0].mode, ParsedBrokerMode.buy);
      expect(orders[0].isin, 'LU1681043599');
      expect(orders[0].shares, closeTo(2.0, 1e-6));
      expect(orders[0].totalAmount, closeTo(1000.0, 1e-2));
      expect(orders[1].mode, ParsedBrokerMode.sell);
      expect(orders[1].isin, 'LU1681043599');
      expect(orders[1].shares, closeTo(1.0, 1e-6));
      expect(orders[1].totalAmount, closeTo(520.0, 1e-2));
    });
  });

  group('4. UI Polish Fixes', () {
    testWidgets('Light Mode heatmap uses dark contrasting text (not unreadable white)',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const Scaffold(
            body: MonthlyReturnsHeatmap(
              heatmap: {
                2026: {1: 0.01}, // +1.0% -> pale mint cell in Light Mode
              },
              yearlyReturns: {2026: 0.01},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cellText = tester.widget<Text>(find.text('1.0'));
      expect(cellText.style?.color, equals(AppColors.lightTextPrimary));
      final totalText = tester.widget<Text>(find.text('1.0%'));
      expect(totalText.style?.color, equals(AppColors.lightTextPrimary));
    });

    testWidgets(
        'RiskAndFeesScreen scopes fees/taxes to filtered envelope and uses contrasting Light Mode correlation text',
        (WidgetTester tester) async {
      final pricesA = [
        for (int i = 0; i < 60; i++)
          SecurityPrice.fromDouble(
            date: DateTime(2025, 1, 1).add(Duration(days: i * 7)),
            price: 100.0 + i * 0.5,
          ),
      ];
      final pricesB = [
        for (int i = 0; i < 60; i++)
          SecurityPrice.fromDouble(
            date: DateTime(2025, 1, 1).add(Duration(days: i * 7)),
            price: 50.0 + (i % 5) * 2.0,
          ),
      ];
      final secA = Security(name: 'Alpha ETF', tickerSymbol: 'ALPH', currencyCode: 'EUR', prices: pricesA);
      final secB = Security(name: 'Beta ETF', tickerSymbol: 'BETA', currencyCode: 'EUR', prices: pricesB);

      final accA = Account(
        name: 'Cash A',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 2, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(11.0),
            type: AccountTransactionType.fees,
          ),
        ],
      );
      final accB = Account(
        name: 'Cash B',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2025, 2, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(999.0),
            type: AccountTransactionType.fees,
          ),
        ],
      );
      final portA = Portfolio(
        name: 'Port A',
        referenceAccountUuid: accA.uuid,
        transactions: [
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(1000.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secA.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2025, 1, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(500.0),
            sharesRaw: PpScale.doubleToShares(10.0),
            type: PortfolioTransactionType.deliveryInbound,
            securityUuid: secB.uuid,
          ),
        ],
      );
      final portB = Portfolio(name: 'Port B', referenceAccountUuid: accB.uuid);
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [secA, secB],
        accounts: [accA, accB],
        portfolios: [portA, portB],
      );
      final entry = PortfolioFileEntry(
        id: 'risk-test',
        name: 'Risk Test',
        localPath: '/tmp/risk.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026, 1, 1),
      );

      final ctrl = _testPortfolioController(
        PortfolioState(
          isLoading: false,
          client: client,
          activeEntry: entry,
          entries: [entry],
          selectedPortfolioUuid: portA.uuid, // Filtered to Port A ONLY!
          revision: 1,
        ),
      );

      await tester.pumpWidget(
        _wrapApp(const RiskAndFeesScreen(), controller: ctrl, theme: AppTheme.lightTheme),
      );
      await tester.pumpAndSettle();

      // Scroll down to correlation matrix and fees section
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();

      // Correlation diagonal "1.00" in Light Mode must use dark contrasting text (NOT Colors.white)
      final diagText = tester.widget<Text>(find.text('1.00').first);
      expect(diagText.style?.color, equals(AppColors.lightTextPrimary));

      // Fees MUST reflect Port A's 11 EUR only (NOT Port B's 999 EUR!)
      expect(find.textContaining('11.00'), findsWidgets);
      expect(find.textContaining('1,010'), findsNothing);
      expect(find.textContaining('999'), findsNothing);
    });

    testWidgets('TransactionsScreen includes INTEREST_CHARGE, FEES_REFUND, and TAX_REFUND in filters',
        (WidgetTester tester) async {
      final acc = Account(
        name: 'Main Cash',
        currencyCode: 'EUR',
        transactions: [
          AccountTransaction(
            date: DateTime(2026, 5, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(15.0),
            type: AccountTransactionType.interestCharge,
            note: 'Margin interest charge',
          ),
          AccountTransaction(
            date: DateTime(2026, 5, 2),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(8.0),
            type: AccountTransactionType.feesRefund,
            note: 'Broker fee refund',
          ),
          AccountTransaction(
            date: DateTime(2026, 5, 3),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(22.0),
            type: AccountTransactionType.taxRefund,
            note: 'Withholding tax refund',
          ),
        ],
      );
      final client = PortfolioClient(baseCurrency: 'EUR', accounts: [acc]);
      final entry = PortfolioFileEntry(
        id: 'tx-filter-test',
        name: 'Tx Filter',
        localPath: '/tmp/txf.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026, 5, 10),
      );
      final ctrl = _testPortfolioController(
        PortfolioState(
          isLoading: false,
          client: client,
          activeEntry: entry,
          entries: [entry],
          revision: 1,
        ),
      );

      await tester.pumpWidget(_wrapApp(const TransactionsScreen(), controller: ctrl));
      await tester.pumpAndSettle();

      // Switch to Dividends & Interest filter -> must include INTEREST_CHARGE
      await tester.tap(find.text('Dividends & Interest'));
      await tester.pumpAndSettle();
      expect(find.text('Margin interest charge'), findsOneWidget);
      expect(find.text('Broker fee refund'), findsNothing);
      expect(find.text('Withholding tax refund'), findsNothing);

      // Switch to Cash Flows filter -> must include FEES_REFUND and TAX_REFUND
      await tester.tap(find.text('Cash Flows'));
      await tester.pumpAndSettle();
      expect(find.text('Broker fee refund'), findsOneWidget);
      expect(find.text('Withholding tax refund'), findsOneWidget);
      expect(find.text('Margin interest charge'), findsNothing);
    });

    testWidgets(
        'SecurityDetailScreen chart includes timestamped lastDate buy, excludes transfers, and strips fees from marker price',
        (WidgetTester tester) async {
      final sec = Security(
        name: 'World ETF',
        tickerSymbol: 'IWDA',
        currencyCode: 'EUR',
        prices: [
          SecurityPrice.fromDouble(date: DateTime(2026, 1, 1), price: 100.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 3, 1), price: 105.0),
          SecurityPrice.fromDouble(date: DateTime(2026, 6, 1), price: 110.0),
        ],
      );
      final port = Portfolio(
        name: 'PEA',
        transactions: [
          // Buy on exact lastDate WITH afternoon timestamp (14:30) and 10 EUR fee -> gross price = 110.0
          PortfolioTransaction(
            date: DateTime(2026, 6, 1, 14, 30),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(120.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.buy,
            securityUuid: sec.uuid,
            units: [
              TransactionUnit(
                type: TransactionUnitType.fee,
                currencyCode: 'EUR',
                amountRaw: PpScale.doubleToAmount(10.0),
              ),
            ],
          ),
          // Internal transfers must NOT be plotted as Buy/Sell markers
          PortfolioTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(105.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.transferIn,
            securityUuid: sec.uuid,
          ),
          PortfolioTransaction(
            date: DateTime(2026, 3, 1),
            currencyCode: 'EUR',
            amountRaw: PpScale.doubleToAmount(105.0),
            sharesRaw: PpScale.doubleToShares(1.0),
            type: PortfolioTransactionType.transferOut,
            securityUuid: sec.uuid,
          ),
        ],
      );
      final client = PortfolioClient(
        baseCurrency: 'EUR',
        securities: [sec],
        portfolios: [port],
      );
      final entry = PortfolioFileEntry(
        id: 'sec-chart-test',
        name: 'Sec Chart',
        localPath: '/tmp/sc.portfolio',
        format: PortfolioFileFormat.zip,
        lastModifiedLocal: DateTime(2026, 6, 1),
      );
      final ctrl = _testPortfolioController(
        PortfolioState(
          isLoading: false,
          client: client,
          activeEntry: entry,
          entries: [entry],
          revision: 1,
        ),
      );

      await tester.pumpWidget(
        _wrapApp(SecurityDetailScreen(securityUuid: sec.uuid), controller: ctrl),
      );
      await tester.pumpAndSettle();

      final chart = tester.widget<LineChart>(find.byType(LineChart));
      // 2 bars: price line + 1 buy marker bar (no sell bar because transferOut was excluded!)
      expect(chart.data.lineBarsData.length, 2);
      final buyBar = chart.data.lineBarsData[1];
      expect(buyBar.spots.length, 1);
      // Last sampled index is 2.0, and fee-stripped execution price is (120 - 10) / 1 = 110.0
      expect(buyBar.spots.single.x, closeTo(2.0, 1e-6));
      expect(buyBar.spots.single.y, closeTo(110.0, 1e-6));
    });
  });
}
