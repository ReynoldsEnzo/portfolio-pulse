import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/data/update/github_update_service.dart';
import 'package:portfolio_pulse/domain/engine/portfolio_analytics.dart';
import 'package:portfolio_pulse/domain/parser/broker_pdf_importer.dart';
import 'package:portfolio_pulse/domain/parser/demo_portfolio_generator.dart';
import 'package:portfolio_pulse/features/transactions/transaction_editor_screen.dart';

void main() {
  group('v1.1.0 Features — Broker PDF Importer & Advanced Risk Analytics', () {
    test('parses BoursoBank buy statement text accurately', () {
      const sample = '''
BoursoBank - Avis d'opéré
ACHAT AU COMPTANT
AMUNDI MSCI WORLD UCITS ETF
ISIN: LU1681043599
Date d'exécution : 15/05/2026
Quantité : 12
Cours d'exécution : 510,50 EUR
Frais : 4,90 EUR
Montant net à votre débit : 6 130,90 EUR
''';
      final parsed = BrokerPdfImporter.parseStatementText(sample);
      expect(parsed.brokerName, 'BoursoBank');
      expect(parsed.mode, TransactionEditorMode.buy);
      expect(parsed.isin, 'LU1681043599');
      expect(parsed.date, DateTime(2026, 5, 15));
      expect(parsed.shares, closeTo(12.0, 1e-6));
      expect(parsed.unitPrice, closeTo(510.50, 1e-2));
      expect(parsed.fees, closeTo(4.90, 1e-2));
      expect(parsed.totalAmount, closeTo(6130.90, 1e-2));
      expect(parsed.currencyCode, 'EUR');
    });

    test('parses Trade Republic dividend notice accurately', () {
      const sample = '''
Trade Republic Bank GmbH
Dividende - Ausschüttung
Apple Inc.
US0378331005
Date : 14.08.2026
Stück: 25
Steuer: 3,75 USD
Gesamtbetrag: 21,25 USD
''';
      final parsed = BrokerPdfImporter.parseStatementText(sample);
      expect(parsed.brokerName, 'Trade Republic');
      expect(parsed.mode, TransactionEditorMode.dividend);
      expect(parsed.isin, 'US0378331005');
      expect(parsed.date, DateTime(2026, 8, 14));
      expect(parsed.taxes, closeTo(3.75, 1e-2));
      expect(parsed.totalAmount, closeTo(21.25, 1e-2));
      expect(parsed.currencyCode, 'USD');
    });

    test('computes Sharpe, Sortino, Benchmarks, Currency Exposure, Correlation, and Fees', () {
      final refDate = DateTime(2026, 6, 15);
      final client = DemoPortfolioGenerator.generate(referenceDate: refDate);
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client, asOfDate: refDate);
      final start = PortfolioAnalyticsEngine.resolvePeriodStart(client, ReportingPeriod.p1Y, refDate);
      final perf = PortfolioAnalyticsEngine.computePerformance(client, startDate: start, endDate: refDate);

      expect(perf.sharpeRatio.isFinite, isTrue);
      expect(perf.sortinoRatio.isFinite, isTrue);

      final bench = PortfolioAnalyticsEngine.computeBenchmarkCumulativeReturns(
        dates: perf.series.map((e) => e.date).toList(),
        constantAnnualRate: 0.03,
      );
      expect(bench.length, perf.series.length);
      expect(bench.last, closeTo(0.03, 0.005));

      final fx = PortfolioAnalyticsEngine.computeCurrencyExposure(client, statement: stmt);
      expect(fx.containsKey('EUR'), isTrue);
      expect(fx.containsKey('USD'), isTrue);

      final corr = PortfolioAnalyticsEngine.computeCorrelationMatrix(client, statement: stmt);
      expect(corr.securities.length, greaterThanOrEqualTo(2));
      expect(corr.matrix[0][0], closeTo(1.0, 1e-9));

      final fees = PortfolioAnalyticsEngine.computeFeesAndTaxesByYear(client);
      expect(fees.totalFees, greaterThan(0));
      expect(fees.totalTaxes, greaterThan(0));
    });

    test('GitHubUpdateService compares semver, selects ABI APK, and parses SHA256SUMS', () {
      expect(GitHubUpdateService.compareVersions('v1.2.0', '1.1.4'), greaterThan(0));
      expect(GitHubUpdateService.compareVersions('v1.1.4', '1.1.4'), 0);
      expect(GitHubUpdateService.compareVersions('v1.1.3', '1.1.4'), lessThan(0));

      final assets = [
        {'name': 'portfolio-pulse-v1.2.0-universal.apk', 'browser_download_url': 'https://x/u.apk'},
        {'name': 'portfolio-pulse-v1.2.0-arm64-v8a.apk', 'browser_download_url': 'https://x/arm64.apk'},
        {'name': 'SHA256SUMS.txt', 'browser_download_url': 'https://x/sums.txt'},
      ];
      final pickedArm64 = GitHubUpdateService.selectBestApkAsset(assets, 'arm64-v8a');
      expect(pickedArm64?['name'], 'portfolio-pulse-v1.2.0-arm64-v8a.apk');

      final pickedFallback = GitHubUpdateService.selectBestApkAsset(assets, 'riscv64');
      expect(pickedFallback?['name'], 'portfolio-pulse-v1.2.0-universal.apk');

      const sumsTxt =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  portfolio-pulse-v1.2.0-arm64-v8a.apk\n';
      final parsedSums = GitHubUpdateService.parseSha256Sums(sumsTxt);
      expect(
        parsedSums['portfolio-pulse-v1.2.0-arm64-v8a.apk'],
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      );
    });
  });
}
