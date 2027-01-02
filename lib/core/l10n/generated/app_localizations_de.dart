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

  @override
  String get commonRefresh => 'Aktualisieren';

  @override
  String get commonManage => 'Verwalten';

  @override
  String get commonSecurity => 'Wertpapier';

  @override
  String get commonFees => 'Gebühren';

  @override
  String get commonCopy => 'Kopieren';

  @override
  String get commonClose => 'Schließen';

  @override
  String get commonEdit => 'Bearbeiten';

  @override
  String get commonExecute => 'Ausführen';

  @override
  String get commonCreate => 'Erstellen';

  @override
  String get commonAdd => 'Hinzufügen';

  @override
  String get commonConfirm => 'Bestätigen';

  @override
  String get commonClear => 'Leeren';

  @override
  String get commonName => 'Name';

  @override
  String get commonNote => 'Notiz';

  @override
  String get commonCurrency => 'Währung';

  @override
  String get commonDate => 'Datum';

  @override
  String get commonAmount => 'Betrag';

  @override
  String get commonNone => 'Keines';

  @override
  String get commonRename => 'Umbenennen';

  @override
  String get commonRestore => 'Wiederherstellen';

  @override
  String get bioLockedInactivity => 'Automatisch nach Inaktivität gesperrt.';

  @override
  String get bioAuthFailed =>
      'Authentifizierung abgebrochen oder fehlgeschlagen. Bitte erneut versuchen.';

  @override
  String get periodCustomDate => 'Datum';

  @override
  String get chartNotEnoughData => 'Nicht genügend Daten für das Diagramm';

  @override
  String get chartBenchmark => 'Benchmark';

  @override
  String chartInvestedTooltip(String amount) {
    return 'Investiert: $amount';
  }

  @override
  String get chartNoMonthlyData => 'Keine monatlichen Daten';

  @override
  String get chartHeatmapTotal => 'Gesamt';

  @override
  String get dashGlobalSearchTooltip => 'Globale Suche';

  @override
  String dashQuotesUpdated(int securities, int fxPairs) {
    return 'Kurse aktualisiert: $securities Wertpapiere, $fxPairs Devisen';
  }

  @override
  String dashQuotesUpdatedWithErrors(int securities, int fxPairs, int errors) {
    return 'Kurse aktualisiert: $securities Wertpapiere, $fxPairs Devisen ($errors Fehler)';
  }

  @override
  String get dashDriveConflictMessage =>
      'Diese Datei wurde sowohl auf dem PC (Drive) als auch auf diesem Gerät geändert.';

  @override
  String get dashKeepDrivePc => 'Drive-Version (PC)';

  @override
  String get dashSaveDriveCopy => 'Drive-Kopie';

  @override
  String get dashSafReloadedSuccess =>
      'PC/SAF-Version erfolgreich neu geladen.';

  @override
  String dashSafReloadError(String error) {
    return 'Fehler beim Neuladen (SAF): $error';
  }

  @override
  String get dashReloadSafPc => 'PC-Version neu laden (SAF)';

  @override
  String get dashSafSavedSuccess =>
      'Mobile Änderungen in SAF-Datei gespeichert.';

  @override
  String dashSafWriteError(String error) {
    return 'SAF-Schreibfehler: $error';
  }

  @override
  String dashFxFallbackWarning(String currencies) {
    return 'Geschätzte Wechselkurse ($currencies): Kurse aktualisieren, um echte FX-Kurse abzurufen.';
  }

  @override
  String get dashLabel24h => '24h';

  @override
  String get dashIrrShort => 'IZF';

  @override
  String get dashChartModeTtwror => 'TTWROR %';

  @override
  String dashChartModeValue(String currency) {
    return 'Wert ($currency)';
  }

  @override
  String dashSecuritiesTotal(String amount) {
    return 'Wertpapiere: $amount';
  }

  @override
  String get dashSortAssetsTooltip => 'Positionen sortieren';

  @override
  String get dashSortTotalValue => 'Gesamtwert';

  @override
  String get dashSortDailyGain => '24h-Gewinn';

  @override
  String get dashSortNameAsc => 'Name A–Z';

  @override
  String get dashNoRiskAssets => 'Derzeit keine Wertpapiere im Depot.';

  @override
  String dashCashAndAccountsCount(int count) {
    return 'Konten & Liquidität ($count)';
  }

  @override
  String dashPercentOfWealth(String percent) {
    return '$percent % des Vermögens';
  }

  @override
  String get dashCashAccounts => 'Verrechnungskonten';

  @override
  String dashSharesAtPrice(String shares, String price) {
    return '$shares Stück • $price';
  }

  @override
  String get dashPickStartDateHelp => 'Startdatum für TTWROR-Diagramm';

  @override
  String get dashMyPortfoliosTitle => 'Meine Portfolios (.portfolio)';

  @override
  String get dashStatusModifiedShort => 'Geändert';

  @override
  String get dashManagePlans => 'Pläne verwalten';

  @override
  String get dashNoDcaPlansEmpty =>
      'Kein Sparplan konfiguriert. Erstelle einen Sparplan unter Konten & Pläne, um wiederkehrende Käufe mit 2 Taps auszuführen.';

  @override
  String get dashCreateFirstDcaPlan => 'Ersten Sparplan erstellen';

  @override
  String dashExecutePlanTitle(String name) {
    return 'Ausführen: $name';
  }

  @override
  String dashAmountWithCurrency(String currency) {
    return 'Betrag ($currency)';
  }

  @override
  String dashPriceWithCurrency(String currency) {
    return 'Kurs ($currency)';
  }

  @override
  String dashEstimatedShares(String shares) {
    return 'Geschätzte Anteile: $shares';
  }

  @override
  String get dashConfirmBuy => 'Kauf bestätigen';

  @override
  String dashDcaSavedSnack(String name) {
    return 'Sparplan „$name“ verbucht!';
  }

  @override
  String get dashAesPasswordLabel => 'AES-256-Passwort';

  @override
  String get dashDecrypt => 'Entschlüsseln';

  @override
  String get dashEncryptedDriveFileTitle => 'Verschlüsselte Drive-Datei';

  @override
  String get dashDriveCopySavedSnack => 'Kopie auf Google Drive gespeichert.';

  @override
  String dashConflictResolveError(String error) {
    return 'Fehler bei Konfliktlösung: $error';
  }

  @override
  String get supportThankYouTitle => 'Vielen Dank für deine Unterstützung!';

  @override
  String get supportDescription =>
      'Portfolio Pulse ist kostenlos, werbefrei und Open-Source. Wenn dir die App beim Verfolgen deines Portfolios hilft, kannst du per Kryptowährung spenden:';

  @override
  String supportAddressCopiedClipboard(String symbol) {
    return '$symbol-Adresse in die Zwischenablage kopiert!';
  }

  @override
  String get supportQrCode => 'QR-Code';

  @override
  String supportAddressCopied(String symbol) {
    return '$symbol-Adresse kopiert!';
  }

  @override
  String get perfBenchmarkLivretAShort => 'Tagesgeld (3 %)';

  @override
  String get perfBenchmarkInflationShort => 'Inflation (2 %)';

  @override
  String get perfRiskTooltip => 'Risiko, Sharpe & Korrelation';

  @override
  String get perfCustomStartDateHelp => 'Startdatum des Zeitraums';

  @override
  String get perfIrrSubtitle => 'Kapitalgewichtete Rendite';

  @override
  String get perfVolatilityAnn => 'Volatilität (p.a.)';

  @override
  String get perfVolatilitySubtitle => 'Annualisierte Standardabw.';

  @override
  String get perfMaxDrawdownSubtitle => 'Größter Verlust (Hoch–Tief)';

  @override
  String get perfCumulativeChartTitle => 'Kumulierte Performance (%)';

  @override
  String get perfWealthVsInvestedTitle => 'Vermögen vs. Investiert';

  @override
  String get perfBenchmarkLabel => 'Mit Benchmark vergleichen';

  @override
  String get perfBenchmarkNone => 'Kein Benchmark';

  @override
  String get perfBenchmarkLivretA => 'Tagesgeld (3,0 % / Jahr)';

  @override
  String get perfBenchmarkInflation => 'Inflation (2,0 % / Jahr)';

  @override
  String get perfCalculationTitle => 'Performance-Berechnung (Zeitraum)';

  @override
  String perfStartWealth(String date) {
    return 'Anfangsvermögen ($date)';
  }

  @override
  String get perfNetFlows => 'Netto Ein-/Auszahlungen';

  @override
  String get perfDividendsReceived => 'Erhaltene Dividenden';

  @override
  String get perfInterest => 'Zinsen';

  @override
  String get perfTaxes => 'Steuern';

  @override
  String get perfAbsoluteGain => 'Absoluter Gewinn (Zeitraum)';

  @override
  String perfEndWealth(String date) {
    return 'Endvermögen ($date)';
  }

  @override
  String get holdSortValueDesc => 'Marktwert (absteigend)';

  @override
  String get holdSortGainPctDesc => 'Performance %';

  @override
  String holdSortGainAbsDesc(String currency) {
    return 'Buchgewinn ($currency)';
  }

  @override
  String get holdNetWorth => 'Nettovermögen';

  @override
  String get holdTotalFifoCost => 'Einstandswert (FIFO)';

  @override
  String get holdSearchHint => 'Nach Name, Ticker, ISIN filtern...';

  @override
  String get holdSharesLabel => 'Anteile';

  @override
  String get holdQuoteLabel => 'Kurs';

  @override
  String get holdAvgCostFifo => 'Ø-Einstand (FIFO)';

  @override
  String get holdGainLossShort => 'Gewinn / Verlust';

  @override
  String holdCashAccountsHeader(int count) {
    return 'Verrechnungskonten ($count)';
  }

  @override
  String get txEmptyState => 'Keine Buchungen gefunden';

  @override
  String get txTypeDeliveryInShort => 'Einlieferung';

  @override
  String get txTypeDeliveryOutShort => 'Auslieferung';

  @override
  String get txTypeDividend => 'Dividende';

  @override
  String get txTypeTaxes => 'Steuern';

  @override
  String get txTypeTransferIn => 'Umbuchung +';

  @override
  String get txTypeTransferOut => 'Umbuchung -';

  @override
  String txSharesCount(String shares) {
    return '$shares Anteile';
  }

  @override
  String txFeesTaxesPrefix(String amount) {
    return 'Geb./St.: $amount';
  }

  @override
  String txPdfImportNote(String broker) {
    return 'PDF-Import ($broker)';
  }

  @override
  String get txReadOnlyTransferTitle =>
      'Gekoppelte Umbuchung (schreibgeschützt)';

  @override
  String get txReadOnlyTransferBody =>
      'Depotüberträge und eingehende Umbuchungsseiten sind schreibgeschützt, um Inkonsistenzen mit Portfolio Performance Desktop zu vermeiden. Du kannst das gesamte Paar jedoch über das Papierkorb-Symbol löschen.';

  @override
  String get txTypeLabel => 'Buchungstyp';

  @override
  String get txModeDeliveryInbound => 'Einlieferung (ohne Konto)';

  @override
  String get txModeDeliveryOutbound => 'Auslieferung (ohne Konto)';

  @override
  String get txModeDeposit => 'Einlage';

  @override
  String get txModeRemoval => 'Entnahme';

  @override
  String get txModeInterestCharge => 'Zinsbelastung';

  @override
  String get txModeFeesRefund => 'Gebührenerstattung';

  @override
  String get txModeTaxes => 'Steuern';

  @override
  String get txModeTaxRefund => 'Steuererstattung';

  @override
  String get txModeAccountTransfer => 'Konto-Umbuchung';

  @override
  String get txDateLabel => 'Buchungsdatum';

  @override
  String get txSelectSecurityError => 'Wertpapier auswählen';

  @override
  String get txPortfolioLabel => 'Depot';

  @override
  String get txSelectPortfolioError => 'Depot auswählen';

  @override
  String get txSourceAccountLabel => 'Quellkonto';

  @override
  String get txCashAccountLabel => 'Verrechnungskonto';

  @override
  String get txSelectAccountError => 'Konto auswählen';

  @override
  String get txTargetAccountLabel => 'Zielkonto';

  @override
  String get txSelectTargetAccountError => 'Zielkonto auswählen';

  @override
  String get txSharesLabel => 'Stückzahl (Anteile)';

  @override
  String get txRequiredError => 'Erforderlich';

  @override
  String get txUnitPriceLabel => 'Kurs';

  @override
  String get txTotalAmountLabel => 'Gesamtbetrag';

  @override
  String get txTotalAmountHelper => 'Nettobetrag inkl. Gebühren & Steuern';

  @override
  String get txInvalidAmountError => 'Ungültiger Betrag';

  @override
  String get txNoteOptionalLabel => 'Notiz (optional)';

  @override
  String get txSaveChanges => 'Änderungen speichern';

  @override
  String get txAddToPortfolio => 'Zu .portfolio hinzufügen';

  @override
  String get txDeleteTitle => 'Buchung löschen?';

  @override
  String get txDeleteContent =>
      'Diese Buchung wird aus der .portfolio-Datei entfernt (ein .bak-Backup bleibt erhalten).';

  @override
  String get pdfCardTitle => 'Wertpapierabrechnung / Dividenden-PDF';

  @override
  String get pdfSelectFileBtn => 'PDF-Abrechnung auswählen';

  @override
  String pdfOrderChip(int index, String isin) {
    return 'Order #$index ($isin)';
  }

  @override
  String get pdfExtractedDataTitle => 'Extrahierte Daten';

  @override
  String get pdfDetectedTypeLabel => 'Erkannter Typ';

  @override
  String pdfDateNotDetected(String date) {
    return '$date (nicht erkannt — prüfen)';
  }

  @override
  String get pdfNotDetected => 'Nicht erkannt';

  @override
  String get pdfMatchedSecurityLabel => 'Zugeordnetes Wertpapier';

  @override
  String pdfNewSecuritySuffix(String name) {
    return '$name (neu)';
  }

  @override
  String get pdfToSelect => 'Auswählen';

  @override
  String get pdfQuantityLabel => 'Stückzahl';

  @override
  String get pdfNetAmountLabel => 'Nettobetrag';

  @override
  String get pdfReviewAndSaveBtn => 'Buchung prüfen & speichern';

  @override
  String get pdfReadFailed => 'PDF-Datei konnte nicht gelesen werden.';

  @override
  String pdfReadError(String error) {
    return 'Fehler beim Lesen der PDF-Datei: $error';
  }

  @override
  String pdfFallbackSecurityName(String isin) {
    return 'Wertpapier $isin';
  }

  @override
  String get secFeedManual => 'Manuell';

  @override
  String get secEnterQuoteTooltip => 'Kurs eingeben';

  @override
  String get secEditTitle => 'Wertpapier bearbeiten';

  @override
  String get secAddTransactionFab => 'Buchung';

  @override
  String secIsinPrefix(String value) {
    return 'ISIN: $value';
  }

  @override
  String secTickerPrefix(String value) {
    return 'Ticker: $value';
  }

  @override
  String secFeedPrefix(String value) {
    return 'Quelle: $value';
  }

  @override
  String secPriceAsOfDate(String date) {
    return 'vom $date';
  }

  @override
  String get secMarketValue => 'Marktwert';

  @override
  String secSharesWeightSubtitle(String shares, String weight) {
    return '$shares Anteile • $weight % des Portfolios';
  }

  @override
  String get secFifoAvgCostPerShare => 'Ø-Einstand (FIFO) / Stk.';

  @override
  String secCostBasisPrefix(String amount) {
    return 'Einstand: $amount';
  }

  @override
  String get secDividendsAndRealized => 'Dividenden & Realisiert';

  @override
  String secYocAndDivSubtitle(String yoc, String div) {
    return 'YoC: $yoc • Div.: $div';
  }

  @override
  String secDivOnlySubtitle(String div) {
    return 'Div.: $div';
  }

  @override
  String get secNotesTitle => 'Notizen';

  @override
  String secTxHistoryHeader(int count) {
    return 'Buchungshistorie ($count)';
  }

  @override
  String get secNoTransactions =>
      'Keine Buchungen für dieses Wertpapier vorhanden.';

  @override
  String get secManualPriceTitle => 'Kurs hinzufügen / bearbeiten';

  @override
  String get secNotEnoughPriceHistory => 'Nicht genügend Kurshistorie';

  @override
  String secSplitMarker(String details) {
    return 'Split $details';
  }

  @override
  String secAvgCostLegend(String amount) {
    return 'Ø-Kurs $amount';
  }

  @override
  String secBuysLegend(int count) {
    return 'Käufe ($count)';
  }

  @override
  String secSellsLegend(int count) {
    return 'Verkäufe ($count)';
  }

  @override
  String get secAvgCostShort => 'Ø-Kurs';

  @override
  String get secNameRequiredLabel => 'Wertpapiername *';

  @override
  String get secTickerFieldLabel => 'Yahoo-Ticker oder CoinGecko-ID';

  @override
  String get secTickerFieldHint => 'z. B. VWCE.DE, AAPL, bitcoin';

  @override
  String get secQuoteFeedLabel => 'Kurslieferant';

  @override
  String get secFeedCoinGecko => 'CoinGecko (Krypto)';

  @override
  String get secInitialPriceLabel => 'Anfangskurs (optional)';

  @override
  String get accAccountSingular => 'Konto';

  @override
  String accCurrencyTxCount(String currency, int count) {
    return '$currency • $count Buchungen';
  }

  @override
  String get accNewCashAccountTitle => 'Neues Verrechnungskonto';

  @override
  String get accEditAccountTitle => 'Konto bearbeiten';

  @override
  String get accPortfolioSingular => 'Depot';

  @override
  String accPortfolioSubtitle(int count, String refAccount) {
    return '$count Buchungen • Referenzkonto: $refAccount';
  }

  @override
  String get accNewPortfolioTitle => 'Neues Depot';

  @override
  String get accEditPortfolioTitle => 'Depot bearbeiten';

  @override
  String get accReferenceAccountLabel => 'Referenzkonto';

  @override
  String get accPlanFab => 'Sparplan';

  @override
  String get accNoPlans => 'Keine Sparpläne eingerichtet';

  @override
  String accPlanSubtitle(String security, int months, int count) {
    return '$security • Alle $months Monate • $count Ausführungen';
  }

  @override
  String accPlanExecutedSnack(String name) {
    return 'Sparplan „$name“ zum aktuellen Kurs ausgeführt.';
  }

  @override
  String get accNewPlanTitle => 'Neuer Sparplan';

  @override
  String get accEditPlanTitle => 'Sparplan bearbeiten';

  @override
  String get accWatchlistSingular => 'Watchlist';

  @override
  String get accNoWatchlists => 'Keine Watchlists';

  @override
  String get accWatchlistEmpty => 'Keine Wertpapiere in dieser Liste';

  @override
  String get accNewWatchlistTitle => 'Neue Watchlist';

  @override
  String get divForecast12m => '12M-Prognose';

  @override
  String get divTrailing12m => 'Letzte 12 Monate';

  @override
  String divAvgMonthly(String amount) {
    return 'Ø: $amount/Mon.';
  }

  @override
  String get divYieldOnCostLabel => 'Einstandsrendite (YoC)';

  @override
  String divTotalAllTime(String amount) {
    return 'Gesamt: $amount';
  }

  @override
  String get divChartMonthlyTitle => 'Erhaltene Erträge (letzte 12 Monate)';

  @override
  String get divChartYearlyTitle => 'Jährliche Erträge';

  @override
  String get divChartForecastTitle => 'Prognosekalender (nächste 12 Monate)';

  @override
  String get divViewMonthly => 'Monate';

  @override
  String get divViewYearly => 'Jahre';

  @override
  String get divViewForecast => 'Prognose';

  @override
  String get divForecastDisclaimer =>
      'Schätzung basierend auf den Ausschüttungen der letzten 12 Monate, angepasst an den aktuellen Bestand.';

  @override
  String get divNoDataChart => 'Keine Dividenden oder Zinsen erfasst';

  @override
  String get divBreakdownSection => 'Aufteilung nach Quelle & YoC';

  @override
  String get divNoIncomeReceived => 'Keine Erträge erhalten.';

  @override
  String get divUnknownSource => 'Unbekannte Quelle';

  @override
  String divAccountInterest(String name) {
    return '$name (Zinsen)';
  }

  @override
  String divYocBadge(String percent) {
    return 'YoC $percent %';
  }

  @override
  String fireProjectionInYears(int years) {
    return 'Prognose in $years Jahren';
  }

  @override
  String fireCompoundInterestGain(String amount) {
    return 'Zinsen: +$amount';
  }

  @override
  String get firePassiveIncomeLabel => 'Passives Einkommen (4 %)';

  @override
  String firePerMonthShort(String amount) {
    return '$amount/M.';
  }

  @override
  String fireReachedInYear(int year) {
    return 'FIRE erreicht in $year';
  }

  @override
  String fireTargetCapitalSubtitle(String amount) {
    return 'Ziel: $amount';
  }

  @override
  String get fireTrajectoriesTitle => 'Verläufe (3 Szenarien)';

  @override
  String fireLegendOptimistic(String rate) {
    return 'Optimistisch ($rate %)';
  }

  @override
  String fireLegendMedian(String rate) {
    return 'Median ($rate %)';
  }

  @override
  String fireLegendConservative(String rate) {
    return 'Konservativ ($rate %)';
  }

  @override
  String get fireLegendInvested => 'Eingezahlt';

  @override
  String get fireScenarioConservative => 'Konservativ';

  @override
  String get fireScenarioMedian => 'Median';

  @override
  String get fireScenarioOptimistic => 'Optimistisch';

  @override
  String get fireParametersTitle => 'Simulationsparameter';

  @override
  String get fireInitialCapitalLabel => 'Startkapital';

  @override
  String get fireMonthlySavingsLabel => 'Monatliche Sparrate';

  @override
  String fireAmountPerMonth(String amount) {
    return '$amount/Monat';
  }

  @override
  String get fireExpectedReturnLabel => 'Erwartete Jahresrendite';

  @override
  String firePercentPerYear(String rate) {
    return '$rate % p.a.';
  }

  @override
  String get fireHorizonLabel => 'Anlagehorizont';

  @override
  String fireYearsValue(int years) {
    return '$years Jahre';
  }

  @override
  String get fireTargetMonthlyIncomeLabel =>
      'FIRE-Ziel (passives Einkommen / Mon.)';

  @override
  String get fireTargetLineLabel => 'FIRE-Ziel';

  @override
  String fireYearPill(int year) {
    return 'FIRE $year';
  }

  @override
  String get fireBeyondHorizon => 'Außerhalb Horizont';

  @override
  String get fireInflationLabel => 'Jährliche Inflation';

  @override
  String get fireWithdrawalTaxLabel => 'Entnahmesteuer';

  @override
  String get riskSharpeRatio => 'Sharpe Ratio';

  @override
  String get riskFreeRateSubtitle => 'Risikofreier Zins: 3 %';

  @override
  String get riskSortinoRatio => 'Sortino Ratio';

  @override
  String get riskDownsideOnlySubtitle => 'Nur Abwärtsrisiko';

  @override
  String get riskCurrencyExposureTitle => 'Währungsallokation';

  @override
  String get riskCorrelationTitle => 'Korrelation der Top-Wertpapiere (1J)';

  @override
  String get riskCorrelationMinSecurities =>
      'Mindestens 2 Wertpapiere mit Kurshistorie erforderlich.';

  @override
  String get riskCumulativeFeesTaxesTitle => 'Kumulierte Gebühren & Steuern';

  @override
  String get riskTotalFees => 'Gesamtgebühren';

  @override
  String get riskTotalTaxes => 'Gesamtsteuern';

  @override
  String get riskNoFeesOrTaxes => 'Keine Gebühren oder Steuern erfasst.';

  @override
  String riskYearlyFeesTaxesRow(String fees, String taxes) {
    return 'Gebühren: $fees  •  Steuern: $taxes';
  }

  @override
  String alertNotifTitle(String name) {
    return 'Kursalarm: $name';
  }

  @override
  String alertNotifBody(String current, String operator, String target) {
    return 'Aktueller Kurs $current ($operator $target)';
  }

  @override
  String get alertCheckNowTooltip => 'Alarme jetzt prüfen';

  @override
  String alertTriggeredCount(int count) {
    return '$count Alarm(e) ausgelöst!';
  }

  @override
  String get alertNoneTriggered => 'Derzeit kein Alarm ausgelöst.';

  @override
  String get alertNewFab => 'Neuer Alarm';

  @override
  String alertPriceAlertsSection(int count) {
    return 'Kursalarme ($count)';
  }

  @override
  String get alertEmptyPriceAlerts =>
      'Erstelle einen Kursalarm (steigend oder fallend) für beliebige Wertpapiere. 100 % lokale Prüfung ohne Drittserver.';

  @override
  String get alertDeletedSecurity => 'Gelöschtes Wertpapier';

  @override
  String alertTargetCurrentRow(String operator, String target, String current) {
    return 'Ziel: $operator $target • Aktuell: $current';
  }

  @override
  String get alertTriggeredChip => 'Erreicht';

  @override
  String alertDcaRemindersSection(int count) {
    return 'Sparplan-Erinnerungen ($count)';
  }

  @override
  String get alertNoSavingsPlans => 'Keine Sparpläne eingerichtet.';

  @override
  String alertNextDcaDue(String security, String date) {
    return '$security • Nächste Ausführung: $date';
  }

  @override
  String alertPlanExecutedSnack(String name) {
    return 'Sparplan „$name“ ausgeführt.';
  }

  @override
  String get alertCreateDialogTitle => 'Neuer Kursalarm';

  @override
  String get alertTriggerAbove => 'Steigend (≥)';

  @override
  String get alertTriggerBelow => 'Fallend (≤)';

  @override
  String get alertTargetPriceLabel => 'Zielkurs';

  @override
  String get taxoNewTaxonomy => 'Neue Klassifizierung';

  @override
  String get taxoCreateTaxonomyButton => 'Klassifizierung erstellen';

  @override
  String taxoUnassigned(String amount) {
    return 'Nicht zugeordnet: $amount';
  }

  @override
  String get taxoRebalanceSectionTitle => 'Rebalancing (Ist vs. Soll)';

  @override
  String get taxoAddCategoryButton => 'Kategorie';

  @override
  String taxoActualWeight(String percent) {
    return 'Ist: $percent %';
  }

  @override
  String taxoTargetWeight(String percent) {
    return 'Soll: $percent %';
  }

  @override
  String taxoActionBuyAmount(String amount) {
    return 'Kaufen $amount';
  }

  @override
  String taxoActionSellAmount(String amount) {
    return 'Verkaufen $amount';
  }

  @override
  String get taxoNameHintLabel => 'Name (z. B. Branchen, Währungen)';

  @override
  String get taxoNewCategoryTitle => 'Neue Kategorie';

  @override
  String get taxoCategoryNameLabel => 'Kategoriename';

  @override
  String get taxoTargetWeightLabel => 'Sollgewichtung (%)';

  @override
  String get taxoTargetAllocationLabel => 'Soll-Allokation (%)';

  @override
  String get taxoApplyPercentButton => '% übernehmen';

  @override
  String get taxoAssignedSecurities => 'Zugeordnete Wertpapiere';

  @override
  String get taxoAssignedAccounts => 'Zugeordnete Verrechnungskonten';

  @override
  String get taxoBuyOnlyTitle => 'Rebalancing ohne Verkauf (Sparplan)';

  @override
  String get taxoBuyOnlyDescription =>
      'Gib eine neue Einzahlung ein: Die App berechnet die Kaufbeträge pro Kategorie ohne Verkauf.';

  @override
  String taxoAmountToInvestLabel(String currency) {
    return 'Anlagebetrag ($currency)';
  }

  @override
  String taxoWeightTransition(String current, String post, String target) {
    return '$current % → $post % (Soll $target %)';
  }

  @override
  String setInstalledVersion(String version) {
    return 'Installierte Version: v$version';
  }

  @override
  String get setCheckLatestReleaseHint =>
      'Prüfe auf das neueste GitHub-Release';

  @override
  String setNewVersionAvailable(String tag) {
    return 'Neue Version verfügbar: $tag';
  }

  @override
  String setAppUpToDate(String tag) {
    return 'Deine App ist aktuell ($tag)';
  }

  @override
  String setInstallTag(String tag) {
    return '$tag installieren';
  }

  @override
  String get setEncryptionSectionTitle =>
      'AES-256-Verschlüsselung & .portfolio-Format';

  @override
  String get setEncryptedProtobufTitle =>
      'Verschlüsselt mit AES-256 + Protobuf';

  @override
  String get setEncryptedXmlTitle => 'Verschlüsselt mit AES-256 (XML)';

  @override
  String setUnencryptedFormatTitle(String format) {
    return 'Unverschlüsselt ($format)';
  }

  @override
  String get setEncryptedProtobufSubtitle =>
      'Modernes AES-256-verschlüsseltes Binärformat (schnell, kompakt, PC-kompatibel)';

  @override
  String get setEncryptedXmlSubtitle =>
      'AES-256-verschlüsseltes XML-Format (Portfolio Performance PC-kompatibel)';

  @override
  String get setUnencryptedSubtitle =>
      'Unverschlüsselt — aktiviere AES-256 + Protobuf vor der Cloud-Synchronisierung';

  @override
  String get setAesProtobufActive => 'AES-256 + Protobuf (aktiv)';

  @override
  String get setEncryptAesProtobuf => 'AES-256 + Protobuf verschlüsseln';

  @override
  String get setAesXmlActive => 'AES-256 XML (aktiv)';

  @override
  String get setEncryptAesXml => 'AES-256 (XML) verschlüsseln';

  @override
  String get setBiometricRemoveEncryptionReason =>
      'Bestätige deine Identität, um die AES-256-Verschlüsselung zu entfernen';

  @override
  String get setVerificationCancelledEncryptionKept =>
      'Prüfung abgebrochen: Verschlüsselung beibehalten.';

  @override
  String get setConfirmCurrentAesPasswordTitle =>
      'Aktuelles AES-256-Passwort bestätigen';

  @override
  String get setWrongPasswordEncryptionKept =>
      'Falsches Passwort: Verschlüsselung beibehalten.';

  @override
  String get setConvertedToZipSnack =>
      'Datei wieder in Standard-ZIP-XML umgewandelt.';

  @override
  String get setConvertedToProtobufSnack =>
      'Datei wieder in Standard-Protobuf (PPPBV1) umgewandelt.';

  @override
  String get setDecryptToZipButton => 'Entschlüsseln (Standard-ZIP)';

  @override
  String get setDecryptToProtobufButton => 'Entschlüsseln (Standard-Protobuf)';

  @override
  String setDriveConnectedAs(String email) {
    return 'Angemeldet: $email';
  }

  @override
  String get setDriveNotConnected => 'Nicht mit Google Drive verbunden';

  @override
  String get setDriveLinkedSubtitle => 'Datei mit Google Drive verknüpft';

  @override
  String get setLocalPortfolioOnly => 'Nur lokales Portfolio';

  @override
  String get setSignInButton => 'Anmelden';

  @override
  String get setSyncButton => 'Synchronisieren';

  @override
  String get setOpenFromDriveButton => 'Aus Drive öffnen';

  @override
  String get setSignOutButton => 'Abmelden';

  @override
  String get setAutoSyncDriveTitle => 'Auto-Sync beim Start';

  @override
  String get setAutoSyncDriveSubtitle =>
      'Prüft beim Start automatisch, ob sich die Drive-Datei (PC) geändert hat';

  @override
  String get setWebDavSectionTitle => 'WebDAV / Nextcloud Sync';

  @override
  String setWebDavServerLabel(String url) {
    return 'Server: $url';
  }

  @override
  String get setWebDavNotConfigured =>
      'Nicht konfiguriert (Nextcloud, kDrive, NAS...)';

  @override
  String get setWebDavHttpsHint =>
      'HTTPS erforderlich • Zugangsdaten im Hardware-Keystore gespeichert.';

  @override
  String get setConfigureWebDavButton => 'WebDAV konfigurieren';

  @override
  String get setEditServerButton => 'Server bearbeiten';

  @override
  String get setWebDavUploadButton => 'Hochladen';

  @override
  String get setWebDavBrowseButton => 'Durchsuchen';

  @override
  String setPortfolioFilesSection(int count) {
    return '.portfolio-Dateien ($count)';
  }

  @override
  String get setNewButton => 'Neu';

  @override
  String get setBadgeSafInPlace => 'SAF (Direkt)';

  @override
  String get setImportPortfolioShort => '.portfolio importieren';

  @override
  String get setExportShareShort => 'Exportieren / Teilen';

  @override
  String get setOpenViaSafLongButton =>
      'Über Android SAF öffnen (Syncthing / Nextcloud / Drive ohne OAuth)';

  @override
  String get setGenerateDemoPortfolio => 'Demo-Portfolio erstellen';

  @override
  String setLocalSnapshotsSection(int count) {
    return 'Lokale Snapshots ($count/5)';
  }

  @override
  String get setLocalSnapshotCreatedSnack => 'Lokaler Snapshot erstellt.';

  @override
  String get setBackupSnapshotButton => 'Sichern';

  @override
  String get setSnapshotsEmptyInfo =>
      'Die letzten 5 Versionen deiner .portfolio-Datei werden vor jeder Änderung automatisch archiviert.';

  @override
  String setSnapshotDateTimeAt(String date, String time) {
    return '$date um $time';
  }

  @override
  String setSnapshotItemTitle(String label) {
    return 'Snapshot vom $label';
  }

  @override
  String setFileSizeKb(String kb) {
    return '$kb KB';
  }

  @override
  String get setSecurityAppearanceSection =>
      'Sicherheit, Darstellung & Sprache';

  @override
  String get setFingerprintLockTitle => 'Fingerabdrucksperre';

  @override
  String get setFingerprintLockSubtitle =>
      'Erfordert Fingerabdruck beim Start und bei Rückkehr in den Vordergrund';

  @override
  String get setStrictBiometricTitle => 'Nur strikte Biometrie';

  @override
  String get setStrictBiometricSubtitle => 'Verweigert Fallback auf Geräte-PIN';

  @override
  String get setAutoLockInactivityLabel => 'Auto-Sperre (Inaktivität)';

  @override
  String get setInactivityNever => 'Nie';

  @override
  String setInactivityMinutes(int minutes) {
    return '$minutes Min.';
  }

  @override
  String get setBlockScreenshotsTitle =>
      'Screenshots & App-Vorschau blockieren';

  @override
  String get setBlockScreenshotsSubtitle =>
      'Aktiviert Android FLAG_SECURE und Datenschutz-Überlagerung';

  @override
  String get setIosPrivacyShieldTitle =>
      'App-Vorschau & Bildschirmaufnahme-Schutz';

  @override
  String get setIosPrivacyShieldSubtitle =>
      'Verbirgt Salden in der App-Vorschau und bei Bildschirmaufnahme/AirPlay (iOS blockiert keine Standbild-Screenshots)';

  @override
  String get setDiscreetModeSubtitle =>
      'Blendet Geldbeträge aus (% bleiben sichtbar)';

  @override
  String get setDiscreetOnLaunchTitle => 'Diskreter Modus beim Start';

  @override
  String get setDiscreetOnLaunchSubtitle =>
      'Startet die App immer mit ausgeblendeten Beträgen';

  @override
  String get setShakeToToggleTitle => 'Schütteln zum Ein-/Ausblenden';

  @override
  String get setShakeToToggleSubtitle =>
      'Schüttle das Smartphone, um den diskreten Modus umzuschalten';

  @override
  String get setWidgetDiscreetTitle => 'Diskretes Android-Widget (nur %)';

  @override
  String get setWidgetDiscreetSubtitle =>
      'Zeigt Sparkline-Kurve und % ohne Geldbetrag';

  @override
  String get setThemeLabel => 'Design';

  @override
  String get setLanguageAuto => 'Auto';

  @override
  String get setDiagDialogTitle => 'Diagnoseprotokoll (anonymisiert)';

  @override
  String get setDiagClearedSnack => 'Protokoll gelöscht.';

  @override
  String get setDiagCopiedSnack => 'Protokoll in die Zwischenablage kopiert.';

  @override
  String get setFormatPlainXml => 'XML (Klartext)';

  @override
  String get setEncryptProtobufDialogTitle =>
      'Mit AES-256 + Protobuf verschlüsseln';

  @override
  String get setEncryptXmlDialogTitle => 'Datei mit AES-256 verschlüsseln';

  @override
  String get setEncryptedKeystoreSnack =>
      'Portfolio mit AES-256 verschlüsselt und Passwort im Keystore gesichert.';

  @override
  String get setPasswordLabel => 'Passwort';

  @override
  String get setConfirmPasswordLabel => 'Passwort bestätigen';

  @override
  String get setPasswordMinLengthError => 'Mindestens 4 Zeichen.';

  @override
  String get setPasswordMismatchError => 'Passwörter stimmen nicht überein.';

  @override
  String get setWebDavDialogTitle => 'WebDAV-Server (HTTPS)';

  @override
  String get setWebDavUrlLabel => 'WebDAV-Ordner-URL (https://...)';

  @override
  String get setWebDavUrlHint =>
      'https://cloud.beispiel.de/remote.php/dav/files/user/Portfolio/';

  @override
  String get setWebDavUserLabel => 'Benutzername';

  @override
  String get setWebDavPasswordLabel => 'Passwort / App-Passwort';

  @override
  String get setWebDavHttpsRequiredSnack =>
      'Sicherheit: Nur eine verschlüsselte HTTPS-URL ist zulässig.';

  @override
  String get setWebDavSavedSnack =>
      'WebDAV-Server im sicheren Tresor gespeichert.';

  @override
  String get setRestoreSnapshotTitle => 'Diesen Snapshot wiederherstellen?';

  @override
  String setRestoreSnapshotBody(String label) {
    return 'Dein aktuelles Portfolio wird automatisch gesichert, bevor die Version vom $label wiederhergestellt wird.';
  }

  @override
  String setSnapshotRestoredSnack(String label) {
    return 'Snapshot vom $label erfolgreich wiederhergestellt.';
  }

  @override
  String setSnapshotRestoreErrorSnack(String error) {
    return 'Wiederherstellung fehlgeschlagen: $error';
  }

  @override
  String setWebDavUploadSuccessSnack(String fileName) {
    return 'Erfolgreich auf WebDAV hochgeladen ($fileName).';
  }

  @override
  String get setWebDavConflictTitle => 'WebDAV-Konflikt (HTTP 412)';

  @override
  String setWebDavConflictBody(String message) {
    return '$message\n\nMöchtest du die entfernte Version laden oder das Hochladen vom Mobilgerät erzwingen?';
  }

  @override
  String get setWebDavReloadRemoteButton => 'WebDAV neu laden';

  @override
  String get setWebDavForceUploadButton => 'Upload erzwingen';

  @override
  String get setWebDavEncryptedTitle => 'Verschlüsselte WebDAV-Datei';

  @override
  String get setWebDavReloadedSnack =>
      'WebDAV-Version in dieses Portfolio geladen.';

  @override
  String setWebDavReloadErrorSnack(String error) {
    return 'WebDAV-Ladefehler: $error';
  }

  @override
  String setWebDavErrorSnack(String error) {
    return 'WebDAV-Fehler: $error';
  }

  @override
  String get setWebDavNoFilesSnack =>
      'Keine .portfolio-Dateien in diesem WebDAV-Ordner gefunden.';

  @override
  String get setBiometricDisableReason =>
      'Bestätige deine Identität, um die biometrische Sperre zu deaktivieren';

  @override
  String get setBiometricDisableCancelledSnack =>
      'Prüfung abgebrochen: Sperre bleibt aktiv.';

  @override
  String get setBiometricDisabledSnack => 'Biometrische Sperre deaktiviert.';

  @override
  String get setBiometricPlatformOnlySnack =>
      'Die Fingerabdrucksperre ist auf Android und iOS verfügbar.';

  @override
  String get setBiometricNotConfiguredSnack =>
      'Kein Fingerabdruck oder biometrische Sicherheit auf diesem Gerät eingerichtet.';

  @override
  String get setBiometricEnableReason =>
      'Bestätige deinen Fingerabdruck, um die Sperre zu aktivieren';

  @override
  String get setBiometricEnabledSnack => 'Fingerabdrucksperre aktiviert.';

  @override
  String get setBiometricEnableCancelledSnack =>
      'Prüfung abgebrochen: Sperre wurde nicht aktiviert.';

  @override
  String get setDrivePlatformOnlySnack =>
      'Natives Google Sign-In ist auf Android & iOS verfügbar. Nutze unter Linux WebDAV oder Import/Export.';

  @override
  String setDriveConnectedSnack(String email) {
    return 'Mit Google Drive verbunden ($email)';
  }

  @override
  String get setDriveSignInCancelledSnack =>
      'Anmeldung abgebrochen oder Google Cloud Client-ID noch nicht konfiguriert (siehe docs/GOOGLE_DRIVE_SETUP.md).';

  @override
  String get setDriveNoFilesSnack =>
      'Keine .portfolio- oder .xml-Dateien auf Google Drive gefunden.';

  @override
  String setModifiedAtLabel(String date) {
    return 'Geändert: $date';
  }

  @override
  String setDriveErrorSnack(String error) {
    return 'Google Drive-Fehler: $error';
  }

  @override
  String get setSyncConflictTitle => 'Synchronisierungskonflikt';

  @override
  String setSyncConflictBody(String message) {
    return '$message\n\nWähle, wie dieser Konflikt ohne Datenverlust gelöst werden soll:';
  }

  @override
  String get setSyncConflictSaveCopyButton => 'Als Drive-Kopie speichern';

  @override
  String get setSyncConflictKeepPcButton => 'PC-Version behalten (Drive)';

  @override
  String get setDriveBackupCopyUploadedSnack =>
      'Sicherungskopie auf Google Drive hochgeladen.';

  @override
  String get setImportReadErrorSnack =>
      'Die ausgewählte Datei konnte nicht gelesen werden.';

  @override
  String get setEncryptedPortfolioTitle => 'Verschlüsselte .portfolio-Datei';

  @override
  String setPortfolioSafLinkedSnack(String name) {
    return 'Portfolio „$name“ live per Android SAF verknüpft!';
  }

  @override
  String setPortfolioImportedSnack(String name) {
    return 'Portfolio „$name“ erfolgreich importiert.';
  }

  @override
  String setImportFailedSnack(String error) {
    return 'Import fehlgeschlagen: $error';
  }

  @override
  String get setRenamePortfolioTitle => '.portfolio-Datei umbenennen';

  @override
  String get setNewNameLabel => 'Neuer Name';

  @override
  String get setNewNameHint => 'z. B. Mein Depot';

  @override
  String setRenamedSnack(String name) {
    return 'Umbenannt in „$name“.';
  }

  @override
  String get setNewPortfolioDialogTitle => 'Neue .portfolio-Datei';

  @override
  String get setBaseCurrencyLabel => 'Basiswährung';

  @override
  String setUpdateAvailableSnack(String tag) {
    return 'Neue Version verfügbar: $tag!';
  }

  @override
  String setAlreadyUpToDateSnack(String version) {
    return 'Bereits aktuell (v$version).';
  }

  @override
  String setUpdateCheckErrorSnack(String error) {
    return 'Fehler bei der Update-Prüfung: $error';
  }

  @override
  String get setPreparingDownloadStatus => 'Download wird vorbereitet...';

  @override
  String get ctrlWidgetDiscreetPerf => 'Diskreter Modus • TTWROR';

  @override
  String ctrlSaveFailedError(String error) {
    return 'Speichern fehlgeschlagen: $error';
  }

  @override
  String ctrlSafError(String error) {
    return 'SAF-Fehler: $error';
  }

  @override
  String ctrlReplaceError(String error) {
    return 'Ersetzungsfehler: $error';
  }

  @override
  String ctrlImportError(String error) {
    return 'Importfehler: $error';
  }

  @override
  String get ctrlNoActivePortfolio => 'Kein aktives Portfolio.';

  @override
  String ctrlSyncError(String error) {
    return 'Sync-Fehler: $error';
  }

  @override
  String get ctrlDrivePcVersionRestored =>
      'PC-Version (Google Drive) auf diesem Portfolio wiederhergestellt.';

  @override
  String ctrlDriveError(String error) {
    return 'Drive-Fehler: $error';
  }

  @override
  String get dataSafConflictMessage =>
      'SAF-Konflikt erkannt: Die verknüpfte Datei (Syncthing/Nextcloud/PC) wurde seit dem Öffnen geändert. Deine lokalen Änderungen bleiben erhalten.';

  @override
  String get dataDrivePleaseSignIn => 'Bitte bei Google Drive anmelden.';

  @override
  String dataDriveUploadedFile(String name) {
    return 'Datei auf Google Drive hochgeladen ($name).';
  }

  @override
  String get dataDriveUpToDate => 'Bereits aktuell mit Google Drive.';

  @override
  String get dataDriveConflictDetected =>
      'Konflikt erkannt: Die Datei wurde sowohl auf dem PC (Google Drive) als auch auf diesem Gerät geändert.';

  @override
  String get dataDriveDownloadedNewer =>
      'Neuere Version von Google Drive heruntergeladen.';

  @override
  String get dataDriveChangesSaved =>
      'Änderungen auf Google Drive gespeichert.';

  @override
  String get dataUpdateFetchingSha => 'SHA-256-Prüfsumme wird abgerufen...';

  @override
  String dataUpdateDownloadingFile(String fileName) {
    return '$fileName wird heruntergeladen...';
  }

  @override
  String dataUpdateDownloadingProgress(String percent, String mb) {
    return 'Download $percent % ($mb MB)...';
  }

  @override
  String get dataUpdateVerifyingSha => 'SHA-256-Integrität wird geprüft...';

  @override
  String get dataUpdateLaunchingInstaller =>
      'Android-Installer wird gestartet...';

  @override
  String get dashChartModeIrr => 'IZF %';

  @override
  String get perfIrrChartTitle => 'IZF-Verlauf (%)';

  @override
  String get dashRecoveryPasswordTitle => 'Passwort erforderlich';

  @override
  String get dashRecoveryPasswordSubtitle =>
      'Das Passwort für dieses verschlüsselte Portfolio fehlt, ist ungültig oder wurde geändert (z. B. am PC / SAF).';

  @override
  String get dashRecoveryErrorTitle => 'Portfolio konnte nicht geöffnet werden';

  @override
  String get dashRecoveryErrorSubtitle =>
      'Die Datei ist möglicherweise beschädigt, unvollständig oder unlesbar. Du kannst es erneut versuchen, eine lokale Sicherung wiederherstellen oder das Portfolio wechseln.';

  @override
  String get dashRecoveryErrorDetailsLabel => 'Fehlerdetails';

  @override
  String get dashRecoveryRetryButton => 'Erneut versuchen';

  @override
  String get dashRecoverySwitchPortfolioButton => 'Portfolio wechseln';

  @override
  String get dashRecoveryRestoreBackupButton => 'Lokale Sicherungen (.bak)';

  @override
  String get dashRecoveryNoBackupsAvailable =>
      'Keine lokalen Sicherungen (.bak) für dieses Portfolio verfügbar.';

  @override
  String get dashRecoveryOpenSettingsButton => 'Einstellungen öffnen';

  @override
  String get setCrossFormatWarningTitle => 'XML ↔ Protobuf Konvertierung';

  @override
  String setCrossFormatWarningBody(String fields) {
    return 'Beim Wechsel zwischen XML und Protobuf können formatspezifische Portfolio Performance Desktop-Daten ($fields) nicht übernommen werden. Eine lokale Sicherung (.bak) der Originaldatei wird automatisch erstellt.\n\nUm alle Desktop-Metadaten verlustfrei zu behalten, wähle die Verschlüsselung im selben Format.';
  }

  @override
  String get setCrossFormatConvertAnywayButton => 'Trotzdem konvertieren';

  @override
  String setFormatConvertErrorSnack(String error) {
    return 'Formatkonvertierung fehlgeschlagen: $error';
  }

  @override
  String get setPersistQuotesTitle =>
      'Abgerufene Kurse in Portfoliodatei schreiben';

  @override
  String get setPersistQuotesSubtitle =>
      'Standardmäßig aus (nur lokaler Cache), um Sync-Konflikte mit Portfolio Performance Desktop zu vermeiden';

  @override
  String get setDeletePortfolioTitle => 'Portfolio löschen?';

  @override
  String setDeletePortfolioBody(String name) {
    return 'Dadurch werden „$name“, alle lokalen Sicherungen (.bak) und das gespeicherte Verschlüsselungspasswort dauerhaft von diesem Gerät gelöscht.';
  }

  @override
  String get accDeleteWatchlistTitle => 'Watchlist löschen?';

  @override
  String accDeleteWatchlistBody(String name) {
    return 'Watchlist „$name“ aus diesem Portfolio entfernen?';
  }

  @override
  String get alertDeleteTitle => 'Preisalarm löschen?';

  @override
  String alertDeleteBody(String name) {
    return 'Den Preisalarm für „$name“ entfernen?';
  }

  @override
  String get dataDriveDisabledInFoss =>
      'Die Google Drive-Synchronisierung ist in FOSS-Builds deaktiviert.';

  @override
  String get dataDriveIosNotConfigured =>
      'Google Sign-In ist auf diesem iOS-Gerät nicht konfiguriert (GIDClientID / CFBundleURLTypes fehlt).';

  @override
  String setAndroidOnlyHint(String subtitle) {
    return '$subtitle (nur Android)';
  }

  @override
  String get alertAndroidOnlyBanner =>
      'Native Push- und Hintergrund-Benachrichtigungen werden nur unter Android unterstützt. Alarme bleiben auf dieser Plattform in der App sichtbar.';

  @override
  String get diagEmptyLogPlaceholder => 'Keine protokollierten Ereignisse.';

  @override
  String get unknownSecurity => 'Unbekanntes Wertpapier';

  @override
  String get setLocalSnapshotFailedSnack =>
      'Lokale Sicherung konnte nicht erstellt werden.';

  @override
  String get conflictDiffCompareButton => 'Änderungen vergleichen';

  @override
  String get conflictDiffTitle => 'Sync-Änderungen vergleichen';

  @override
  String get conflictDiffLoading =>
      'Lokales und entferntes Portfolio werden verglichen...';

  @override
  String conflictDiffLoadError(String error) {
    return 'Vergleich fehlgeschlagen: $error';
  }

  @override
  String get conflictDiffRemoteUnavailable =>
      'Die entfernte Datei ist für den Vergleich nicht verfügbar.';

  @override
  String get conflictDiffRemotePasswordTitle => 'Passwort der entfernten Datei';

  @override
  String get conflictDiffLocalPasswordTitle => 'Passwort der lokalen Datei';

  @override
  String get conflictDiffSourceDrive => 'Google Drive';

  @override
  String get conflictDiffSourceWebDav => 'WebDAV';

  @override
  String get conflictDiffSourceSaf => 'Android SAF';

  @override
  String get conflictDiffLocalCopyTag => 'Lokale Kopie';

  @override
  String conflictDiffSavedCopyAndPulledSnack(String copyName) {
    return 'Lokale Kopie „$copyName“ gespeichert und entfernte Version geladen.';
  }

  @override
  String conflictDiffSummaryCounts(
    int localCount,
    int remoteCount,
    int modifiedCount,
  ) {
    return 'Lokal: +$localCount Buch., Remote: +$remoteCount Buch., $modifiedCount geändert';
  }

  @override
  String conflictDiffSummaryEntities(int count) {
    return '$count weitere Elementänderung(en) (Konten, Wertpapiere, Sparpläne…)';
  }

  @override
  String get conflictDiffNetWealthDelta =>
      'Vermögensdifferenz (Lokal − Remote)';

  @override
  String conflictDiffLocalWealthLabel(String amount) {
    return 'Lokal: $amount';
  }

  @override
  String conflictDiffRemoteWealthLabel(String amount) {
    return 'Remote: $amount';
  }

  @override
  String conflictDiffBaseCurrencyChanged(
    String localCurrency,
    String remoteCurrency,
  ) {
    return 'Basiswährung: $localCurrency (lokal) vs. $remoteCurrency (remote)';
  }

  @override
  String get conflictDiffNoDifferences =>
      'Keine wesentlichen Unterschiede zwischen lokaler und entfernter Datei erkannt.';

  @override
  String get conflictDiffNoChangesInTab =>
      'Keine Änderungen in dieser Kategorie.';

  @override
  String conflictDiffTabAll(int count) {
    return 'Alle ($count)';
  }

  @override
  String conflictDiffTabLocal(int count) {
    return 'Lokal ($count)';
  }

  @override
  String conflictDiffTabRemote(int count) {
    return 'Remote ($count)';
  }

  @override
  String conflictDiffTabModified(int count) {
    return 'Geändert ($count)';
  }

  @override
  String get conflictDiffBadgeLocalOnly => 'Nur lokal';

  @override
  String get conflictDiffBadgeRemoteOnly => 'Nur remote';

  @override
  String get conflictDiffBadgeModified => 'Geändert';

  @override
  String conflictDiffSectionTransactions(int count) {
    return 'Buchungen ($count)';
  }

  @override
  String conflictDiffSectionAccounts(int count) {
    return 'Konten ($count)';
  }

  @override
  String conflictDiffSectionPortfolios(int count) {
    return 'Depots ($count)';
  }

  @override
  String conflictDiffSectionSecurities(int count) {
    return 'Wertpapiere ($count)';
  }

  @override
  String conflictDiffSectionPlans(int count) {
    return 'Sparpläne ($count)';
  }

  @override
  String conflictDiffSectionWatchlists(int count) {
    return 'Watchlists ($count)';
  }

  @override
  String get conflictDiffActionKeepLocal => 'Lokal behalten';

  @override
  String get conflictDiffActionKeepRemote => 'Remote behalten';

  @override
  String get conflictDiffActionSaveCopyPullRemote =>
      'Lokale Kopie speichern & Remote laden';

  @override
  String get conflictDiffFieldName => 'Name';

  @override
  String get conflictDiffFieldCurrency => 'Währung';

  @override
  String get conflictDiffFieldCashBalance => 'Kontostand';

  @override
  String get conflictDiffFieldRetired => 'Status';

  @override
  String get conflictDiffFieldNote => 'Notiz';

  @override
  String get conflictDiffFieldRefAccount => 'Referenzkonto';

  @override
  String get conflictDiffFieldTicker => 'Ticker';

  @override
  String get conflictDiffFieldIsin => 'ISIN';

  @override
  String get conflictDiffFieldWkn => 'WKN';

  @override
  String get conflictDiffFieldFeed => 'Kursquelle';

  @override
  String get conflictDiffFieldPersistedPrices => 'Gespeicherte Kurse';

  @override
  String get conflictDiffFieldDate => 'Datum';

  @override
  String get conflictDiffFieldType => 'Typ';

  @override
  String get conflictDiffFieldSecurity => 'Wertpapier';

  @override
  String get conflictDiffFieldShares => 'Stück';

  @override
  String get conflictDiffFieldAmount => 'Betrag';

  @override
  String get conflictDiffFieldFees => 'Gebühren';

  @override
  String get conflictDiffFieldTaxes => 'Steuern';

  @override
  String get conflictDiffFieldOwner => 'Konto / Depot';

  @override
  String get conflictDiffFieldInterval => 'Intervall';

  @override
  String get conflictDiffFieldAutoGenerate => 'Automatisch';

  @override
  String get conflictDiffStatusActive => 'Aktiv';

  @override
  String get conflictDiffStatusRetired => 'Inaktiv';

  @override
  String conflictDiffIntervalMonths(int months) {
    return 'Alle $months Mon.';
  }

  @override
  String conflictDiffPersistedPriceUpdates(int count) {
    return '$count Kurspunkt(e) geändert';
  }

  @override
  String conflictDiffWatchlistLocalOnly(String names) {
    return 'Nur lokal: $names';
  }

  @override
  String conflictDiffWatchlistRemoteOnly(String names) {
    return 'Nur remote: $names';
  }

  @override
  String conflictDiffWatchlistCount(int count) {
    return '$count Wertpapier(e)';
  }

  @override
  String conflictDiffSharesCount(String count) {
    return '$count Stück';
  }
}
