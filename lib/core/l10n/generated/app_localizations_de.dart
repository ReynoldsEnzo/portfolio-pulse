// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class AppLocalizationsDe extends AppLocalizations {
  AppLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get appTitle => 'Portfolio Pulse';

  @override
  String get navDashboard => 'Übersicht';

  @override
  String get navHoldings => 'Vermögen';

  @override
  String get navPerformance => 'Performance';

  @override
  String get navTransactions => 'Buchungen';

  @override
  String get navMore => 'Mehr';

  @override
  String get totalWealth => 'Gesamtvermögen';

  @override
  String get investedCapital => 'Investiertes Kapital';

  @override
  String get unrealizedGain => 'Buchgewinn';

  @override
  String get realizedGain => 'Realisierter Gewinn';

  @override
  String get totalReturn => 'Gesamtertrag';

  @override
  String get dividends => 'Dividenden';

  @override
  String get feesAndTaxes => 'Gebühren & Steuern';

  @override
  String get ttwror => 'TTWROR';

  @override
  String get ttwrorAnnualized => 'TTWROR p.a.';

  @override
  String get irr => 'IZF (IRR)';

  @override
  String get monthlyHeatmap => 'Monatliche Renditen (%)';

  @override
  String get comparativeChart => 'Vermögensentwicklung';

  @override
  String get wealthCurve => 'Vermögen';

  @override
  String get investedCurve => 'Investiert';

  @override
  String get period1M => '1M';

  @override
  String get period3M => '3M';

  @override
  String get period6M => '6M';

  @override
  String get periodYTD => 'YTD';

  @override
  String get period1Y => '1J';

  @override
  String get period3Y => '3J';

  @override
  String get period5Y => '5J';

  @override
  String get periodMax => 'Max';

  @override
  String get securities => 'Wertpapiere';

  @override
  String get accounts => 'Konten';

  @override
  String get portfolios => 'Depots';

  @override
  String get taxonomies => 'Klassifizierungen';

  @override
  String get rebalancing => 'Rebalancing';

  @override
  String get watchlists => 'Watchlists';

  @override
  String get investmentPlans => 'Sparpläne';

  @override
  String get settings => 'Einstellungen';

  @override
  String get syncGoogleDrive => 'Google Drive Sync';

  @override
  String get updateQuotes => 'Kurse aktualisieren';

  @override
  String get addTransaction => 'Neue Buchung';

  @override
  String get editTransaction => 'Buchung bearbeiten';

  @override
  String get save => 'Speichern';

  @override
  String get cancel => 'Abbrechen';

  @override
  String get delete => 'Löschen';

  @override
  String get search => 'Suchen...';

  @override
  String get noData => 'Keine Daten verfügbar';

  @override
  String get discreetMode => 'Diskreter Modus';

  @override
  String get darkMode => 'Dunkel';

  @override
  String get lightMode => 'Hell';

  @override
  String get systemMode => 'System';

  @override
  String get language => 'Sprache';

  @override
  String get importPortfolio => '.portfolio-Datei importieren';

  @override
  String get exportPortfolio => '.portfolio exportieren / teilen';

  @override
  String get loadDemo => 'Demo-Portfolio laden';

  @override
  String get activePortfolios => '.portfolio-Dateien';

  @override
  String get allFilter => 'Alle';

  @override
  String get statusLocal => 'Lokal';

  @override
  String get statusSynced => 'Synchronisiert';

  @override
  String get statusUnsynced => 'Nicht synchronisierte Änderungen';

  @override
  String get statusSafLinked => 'Per Android SAF verknüpft';

  @override
  String get riskAssets => 'Wertpapiere';

  @override
  String get cashLiquidity => 'Verrechnungskonten';

  @override
  String get sinceDatePrefix => 'Seit';

  @override
  String get quickDcaTooltip => 'Schnell-Sparplan (2 Taps)';

  @override
  String get globalSearchHint => 'ETF, ISIN, Ticker, Buchung suchen...';

  @override
  String get filterAll => 'Alle';

  @override
  String get filterTrades => 'Käufe / Verkäufe';

  @override
  String get filterDividendsInterest => 'Dividenden & Zinsen';

  @override
  String get filterCashFlows => 'Ein-/Auszahlungen';

  @override
  String get toolsAndAnalytics => 'Werkzeuge & Analysen';

  @override
  String get holdingsDetailedTitle => 'Vermögensaufstellung (FIFO)';

  @override
  String get holdingsDetailedSubtitle =>
      'Allokation, FIFO-Einstandskurs, Suche & Konten';

  @override
  String get dividendsIncomeTitle => 'Dividenden & Erträge';

  @override
  String get dividendsIncomeSubtitle =>
      'Monats- & Jahreshistorie, Dividendenrendite';

  @override
  String get taxonomiesSubtitle => 'Soll-/Ist-Allokation & Rebalancing';

  @override
  String get allSecuritiesTitle => 'Alle Wertpapiere';

  @override
  String get allSecuritiesSubtitle => 'Kurse, Details, Anlage & Notizen';

  @override
  String get accountsAndPlansTitle => 'Konten, Depots, Sparpläne & Watchlists';

  @override
  String get pdfImportTitle => 'Broker-PDF importieren';

  @override
  String get pdfImportSubtitle =>
      'Trade Republic, IBKR, Degiro, Saxo, BoursoBank, Fortuneo';

  @override
  String get fireSimulatorTitle => 'FIRE- & Zinseszins-Simulator';

  @override
  String get fireSimulatorSubtitle =>
      '3-Szenarien-Prognose auf Basis deines echten Vermögens';

  @override
  String get riskMetricsTitle => 'Risiko, Währungen & Gebühren';

  @override
  String get riskMetricsSubtitle =>
      'Sharpe, Sortino, Korrelation, FX-Exposure & Steuern';

  @override
  String get alertsTitle => 'Kursalarme & Sparplan-Erinnerungen';

  @override
  String get alertsSubtitle =>
      '100 % private lokale Benachrichtigungen + Hintergrund-Check';

  @override
  String get settingsSecurityTitle =>
      'AES-256 Sicherheit, Cloud-Sync & Einstellungen';

  @override
  String get settingsSecuritySubtitle =>
      '.portfolio-Verschlüsselung, SAF, Google Drive, WebDAV, Biometrie';

  @override
  String get supportProjectTitle => 'Projekt unterstützen (Spenden)';

  @override
  String get supportProjectSubtitle =>
      'Bitcoin (BTC), Ethereum (ETH) & Monero (XMR)';

  @override
  String get updatesGithubSection => 'Updates (GitHub)';

  @override
  String get checkForUpdates => 'Nach Updates suchen';

  @override
  String get securitySection => 'Sicherheit & Datenschutz';

  @override
  String get biometricLockTitle => 'Biometrische Sperre';

  @override
  String get screenshotProtectionTitle => 'Screenshots blockieren';

  @override
  String get appearanceSection => 'Erscheinungsbild & Sprache';

  @override
  String get diagnosticsLogTitle => 'Lokales Diagnoseprotokoll';

  @override
  String get diagnosticsLogSubtitle =>
      'Keine Beträge oder Passwörter gespeichert';

  @override
  String get openSafDocument => 'Datei live verknüpfen (Android SAF)';

  @override
  String get safConflictTitle => 'Android SAF Dateikonflikt';

  @override
  String get driveConflictTitle => 'Google Drive Sync-Konflikt';

  @override
  String get keepRemotePc => 'PC-Version behalten';

  @override
  String get overwriteWithMobile => 'Mit Mobil-Version überschreiben';

  @override
  String get holdingsTitle => 'Vermögensaufstellung';

  @override
  String get volatility => 'Volatilität';

  @override
  String get maxDrawdown => 'Max. Drawdown';

  @override
  String get biometricLockedSubtitle => 'Zugriff per Biometrie gesperrt';

  @override
  String get unlock => 'Entsperren';

  @override
  String get verifying => 'Prüfung...';

  @override
  String get newSecurity => 'Neues Wertpapier';

  @override
  String get securityNotFound => 'Wertpapier nicht gefunden';

  @override
  String get accountsTabTitle => 'Konten, Sparpläne & Listen';

  @override
  String get pdfImportAppBar => 'PDF-Abrechnung importieren';

  @override
  String get riskAppBar => 'Risiko, Währungen & Gebühren';

  @override
  String get alertsAppBar => 'Lokale Alarme & Erinnerungen';

  @override
  String get supportAppBar => 'Projekt unterstützen';

  @override
  String get buyLabel => 'Kauf';

  @override
  String get sellLabel => 'Verkauf';

  @override
  String get depositLabel => 'Einlage';

  @override
  String get withdrawalLabel => 'Entnahme';
}
