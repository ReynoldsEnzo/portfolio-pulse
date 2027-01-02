// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appTitle => 'Portfolio Pulse';

  @override
  String get navDashboard => 'Accueil';

  @override
  String get navHoldings => 'Patrimoine';

  @override
  String get navPerformance => 'Performance';

  @override
  String get navTransactions => 'Opérations';

  @override
  String get navMore => 'Plus';

  @override
  String get totalWealth => 'Patrimoine total';

  @override
  String get investedCapital => 'Capital investi';

  @override
  String get unrealizedGain => 'Plus-value latente';

  @override
  String get realizedGain => 'Plus-value réalisée';

  @override
  String get totalReturn => 'Gain total';

  @override
  String get dividends => 'Dividendes';

  @override
  String get feesAndTaxes => 'Frais & Taxes';

  @override
  String get ttwror => 'TTWROR';

  @override
  String get ttwrorAnnualized => 'TTWROR annualisé';

  @override
  String get irr => 'TRI (IRR)';

  @override
  String get monthlyHeatmap => 'Heatmap des rendements mensuels (%)';

  @override
  String get comparativeChart => 'Évolution comparée';

  @override
  String get wealthCurve => 'Patrimoine';

  @override
  String get investedCurve => 'Capital investi';

  @override
  String get period1M => '1M';

  @override
  String get period3M => '3M';

  @override
  String get period6M => '6M';

  @override
  String get periodYTD => 'YTD';

  @override
  String get period1Y => '1A';

  @override
  String get period3Y => '3A';

  @override
  String get period5Y => '5A';

  @override
  String get periodMax => 'Max';

  @override
  String get securities => 'Titres';

  @override
  String get accounts => 'Comptes';

  @override
  String get portfolios => 'Portefeuilles';

  @override
  String get taxonomies => 'Taxonomies';

  @override
  String get rebalancing => 'Rééquilibrage';

  @override
  String get watchlists => 'Watchlists';

  @override
  String get investmentPlans => 'Plans d\'épargne';

  @override
  String get settings => 'Paramètres';

  @override
  String get syncGoogleDrive => 'Synchronisation Google Drive';

  @override
  String get updateQuotes => 'Actualiser les cours';

  @override
  String get addTransaction => 'Nouvelle opération';

  @override
  String get editTransaction => 'Modifier l\'opération';

  @override
  String get save => 'Enregistrer';

  @override
  String get cancel => 'Annuler';

  @override
  String get delete => 'Supprimer';

  @override
  String get search => 'Rechercher...';

  @override
  String get noData => 'Aucune donnée disponible';

  @override
  String get discreetMode => 'Mode discret';

  @override
  String get darkMode => 'Mode sombre';

  @override
  String get lightMode => 'Mode clair';

  @override
  String get systemMode => 'Système';

  @override
  String get language => 'Langue';

  @override
  String get importPortfolio => 'Importer un fichier .portfolio';

  @override
  String get exportPortfolio => 'Exporter / Partager .portfolio';

  @override
  String get loadDemo => 'Charger le portefeuille de démo';

  @override
  String get activePortfolios => 'Fichiers .portfolio';

  @override
  String get allFilter => 'Tous';

  @override
  String get statusLocal => 'Local';

  @override
  String get statusSynced => 'Synchronisé';

  @override
  String get statusUnsynced => 'Modifications locales non synchronisées';

  @override
  String get statusSafLinked => 'Lié via Android SAF';

  @override
  String get riskAssets => 'Actifs à risque';

  @override
  String get cashLiquidity => 'Liquidités';

  @override
  String get sinceDatePrefix => 'Depuis le';

  @override
  String get quickDcaTooltip => 'DCA Express (2 taps)';

  @override
  String get globalSearchHint => 'Chercher un ETF, ISIN, ticker, opération...';

  @override
  String get filterAll => 'Toutes';

  @override
  String get filterTrades => 'Achats / Ventes';

  @override
  String get filterDividendsInterest => 'Dividendes & Intérêts';

  @override
  String get filterCashFlows => 'Flux espèces';

  @override
  String get toolsAndAnalytics => 'Outils & Analyses';

  @override
  String get holdingsDetailedTitle => 'État du patrimoine détaillé (FIFO)';

  @override
  String get holdingsDetailedSubtitle =>
      'Répartition graphique, PRU FIFO, recherche & comptes espèces';

  @override
  String get dividendsIncomeTitle => 'Dividendes & Revenus';

  @override
  String get dividendsIncomeSubtitle =>
      'Historique mensuel, annuel, rendement sur coût';

  @override
  String get taxonomiesSubtitle => 'Allocation cible vs réel & rééquilibrage';

  @override
  String get allSecuritiesTitle => 'Tous les titres';

  @override
  String get allSecuritiesSubtitle => 'Cours, fiches, création & notes';

  @override
  String get accountsAndPlansTitle =>
      'Comptes, Portefeuilles, Plans & Watchlists';

  @override
  String get pdfImportTitle => 'Importer un relevé PDF courtier';

  @override
  String get pdfImportSubtitle =>
      'BoursoBank, Fortuneo, Bourse Direct, Trade Republic, Saxo, IBKR, Degiro';

  @override
  String get fireSimulatorTitle => 'Simulateur FIRE & Intérêts composés';

  @override
  String get fireSimulatorSubtitle =>
      'Projection 3 scénarios basée sur votre patrimoine et épargne réelle';

  @override
  String get riskMetricsTitle => 'Risques, Devises & Frais cumulés';

  @override
  String get riskMetricsSubtitle =>
      'Sharpe, Sortino, corrélation d\'actifs, exposition FX & impôts';

  @override
  String get alertsTitle => 'Alertes de cours & Rappels DCA';

  @override
  String get alertsSubtitle =>
      'Notifications locales 100 % privées + vérifications en arrière-plan';

  @override
  String get settingsSecurityTitle =>
      'Sécurité AES-256, Cloud Sync & Paramètres';

  @override
  String get settingsSecuritySubtitle =>
      'Chiffrement .portfolio, SAF, Google Drive, WebDAV, biométrie';

  @override
  String get supportProjectTitle => 'Soutenir le projet (Faire un don)';

  @override
  String get supportProjectSubtitle =>
      'Bitcoin (BTC), Ethereum (ETH) & Monero (XMR)';

  @override
  String get updatesGithubSection => 'Mises à jour (GitHub)';

  @override
  String get checkForUpdates => 'Vérifier les mises à jour';

  @override
  String get securitySection => 'Sécurité & Confidentialité';

  @override
  String get biometricLockTitle => 'Verrouillage biométrique';

  @override
  String get screenshotProtectionTitle => 'Bloquer captures d\'écran';

  @override
  String get appearanceSection => 'Apparence & Langue';

  @override
  String get diagnosticsLogTitle => 'Journal diagnostic local';

  @override
  String get diagnosticsLogSubtitle =>
      'Aucun montant ni mot de passe enregistré';

  @override
  String get openSafDocument => 'Lier un fichier en direct (Android SAF)';

  @override
  String get safConflictTitle => 'Conflit fichier Android SAF';

  @override
  String get driveConflictTitle => 'Conflit Google Drive détecté';

  @override
  String get keepRemotePc => 'Prendre version PC';

  @override
  String get overwriteWithMobile => 'Écraser avec mobile';

  @override
  String get holdingsTitle => 'État du patrimoine';

  @override
  String get volatility => 'Volatilité';

  @override
  String get maxDrawdown => 'Drawdown max';

  @override
  String get biometricLockedSubtitle =>
      'Accès verrouillé par empreinte digitale';

  @override
  String get unlock => 'Déverrouiller';

  @override
  String get verifying => 'Vérification...';

  @override
  String get newSecurity => 'Nouveau titre';

  @override
  String get securityNotFound => 'Titre introuvable';

  @override
  String get accountsTabTitle => 'Comptes, Plans & Listes';

  @override
  String get pdfImportAppBar => 'Import relevé PDF';

  @override
  String get riskAppBar => 'Risques, Devises & Frais';

  @override
  String get alertsAppBar => 'Alertes & Rappels locaux';

  @override
  String get supportAppBar => 'Soutenir le projet';

  @override
  String get buyLabel => 'Achat';

  @override
  String get sellLabel => 'Vente';

  @override
  String get depositLabel => 'Dépôt';

  @override
  String get withdrawalLabel => 'Retrait';

  @override
  String get commonRefresh => 'Actualiser';

  @override
  String get commonManage => 'Gérer';

  @override
  String get commonSecurity => 'Titre';

  @override
  String get commonFees => 'Frais';

  @override
  String get commonCopy => 'Copier';

  @override
  String get commonClose => 'Fermer';

  @override
  String get commonEdit => 'Modifier';

  @override
  String get commonExecute => 'Exécuter';

  @override
  String get commonCreate => 'Créer';

  @override
  String get commonAdd => 'Ajouter';

  @override
  String get commonConfirm => 'Valider';

  @override
  String get commonClear => 'Effacer';

  @override
  String get commonName => 'Nom';

  @override
  String get commonNote => 'Note';

  @override
  String get commonCurrency => 'Devise';

  @override
  String get commonDate => 'Date';

  @override
  String get commonAmount => 'Montant';

  @override
  String get commonNone => 'Aucun';

  @override
  String get commonRename => 'Renommer';

  @override
  String get commonRestore => 'Restaurer';

  @override
  String get bioLockedInactivity =>
      'Verrouillé automatiquement après inactivité.';

  @override
  String get bioAuthFailed => 'Authentification annulée ou échouée. Réessayez.';

  @override
  String get periodCustomDate => 'Date';

  @override
  String get chartNotEnoughData =>
      'Pas assez de données pour afficher le graphique';

  @override
  String get chartBenchmark => 'Benchmark';

  @override
  String chartInvestedTooltip(String amount) {
    return 'Investi : $amount';
  }

  @override
  String get chartNoMonthlyData => 'Aucune donnée mensuelle';

  @override
  String get chartHeatmapTotal => 'Total';

  @override
  String get dashGlobalSearchTooltip => 'Recherche globale';

  @override
  String dashQuotesUpdated(int securities, int fxPairs) {
    return 'Cours mis à jour : $securities titres, $fxPairs devises';
  }

  @override
  String dashQuotesUpdatedWithErrors(int securities, int fxPairs, int errors) {
    return 'Cours mis à jour : $securities titres, $fxPairs devises ($errors erreurs)';
  }

  @override
  String get dashDriveConflictMessage =>
      'Ce fichier a été modifié sur PC (Drive) et sur ce téléphone.';

  @override
  String get dashKeepDrivePc => 'Prendre Drive (PC)';

  @override
  String get dashSaveDriveCopy => 'Copie Drive';

  @override
  String get dashSafReloadedSuccess => 'Version PC/SAF rechargée avec succès.';

  @override
  String dashSafReloadError(String error) {
    return 'Erreur rechargement SAF : $error';
  }

  @override
  String get dashReloadSafPc => 'Recharger version PC (SAF)';

  @override
  String get dashSafSavedSuccess =>
      'Modifications mobiles enregistrées sur le fichier SAF.';

  @override
  String dashSafWriteError(String error) {
    return 'Erreur écriture SAF : $error';
  }

  @override
  String dashFxFallbackWarning(String currencies) {
    return 'Taux de change estimés ($currencies) : actualisez les cours pour récupérer les taux FX réels.';
  }

  @override
  String get dashLabel24h => '24h';

  @override
  String get dashIrrShort => 'TRI';

  @override
  String get dashChartModeTtwror => 'TTWROR %';

  @override
  String dashChartModeValue(String currency) {
    return 'Valeur ($currency)';
  }

  @override
  String dashSecuritiesTotal(String amount) {
    return 'Titres : $amount';
  }

  @override
  String get dashSortAssetsTooltip => 'Trier les actifs';

  @override
  String get dashSortTotalValue => 'Valeur totale';

  @override
  String get dashSortDailyGain => 'Gain 24h';

  @override
  String get dashSortNameAsc => 'Nom A-Z';

  @override
  String get dashNoRiskAssets => 'Aucun actif à risque détenu pour le moment.';

  @override
  String dashCashAndAccountsCount(int count) {
    return 'Liquidités & Comptes ($count)';
  }

  @override
  String dashPercentOfWealth(String percent) {
    return '$percent % du patrimoine';
  }

  @override
  String get dashCashAccounts => 'Comptes espèces';

  @override
  String dashSharesAtPrice(String shares, String price) {
    return '$shares parts • $price';
  }

  @override
  String get dashPickStartDateHelp => 'Date de début du graphique TTWROR';

  @override
  String get dashMyPortfoliosTitle => 'Mes portefeuilles (.portfolio)';

  @override
  String get dashStatusModifiedShort => 'Modifié';

  @override
  String get dashManagePlans => 'Gérer plans';

  @override
  String get dashNoDcaPlansEmpty =>
      'Aucun modèle DCA configuré. Créez un plan dans Comptes & Plans pour exécuter vos achats récurrents en 2 taps.';

  @override
  String get dashCreateFirstDcaPlan => 'Créer mon premier plan DCA';

  @override
  String dashExecutePlanTitle(String name) {
    return 'Exécuter : $name';
  }

  @override
  String dashAmountWithCurrency(String currency) {
    return 'Montant ($currency)';
  }

  @override
  String dashPriceWithCurrency(String currency) {
    return 'Cours ($currency)';
  }

  @override
  String dashEstimatedShares(String shares) {
    return 'Parts estimées : $shares';
  }

  @override
  String get dashConfirmBuy => 'Valider l\'achat';

  @override
  String dashDcaSavedSnack(String name) {
    return 'DCA « $name » enregistré !';
  }

  @override
  String get dashAesPasswordLabel => 'Mot de passe AES-256';

  @override
  String get dashDecrypt => 'Déchiffrer';

  @override
  String get dashEncryptedDriveFileTitle => 'Fichier Drive chiffré';

  @override
  String get dashDriveCopySavedSnack => 'Copie enregistrée sur Google Drive.';

  @override
  String dashConflictResolveError(String error) {
    return 'Erreur résolution conflit : $error';
  }

  @override
  String get supportThankYouTitle => 'Merci pour votre soutien !';

  @override
  String get supportDescription =>
      'Portfolio Pulse est gratuit, sans publicité et open-source. Si l\'application vous aide à suivre votre portefeuille, vous pouvez faire un don en cryptomonnaie :';

  @override
  String supportAddressCopiedClipboard(String symbol) {
    return 'Adresse $symbol copiée dans le presse-papiers !';
  }

  @override
  String get supportQrCode => 'QR Code';

  @override
  String supportAddressCopied(String symbol) {
    return 'Adresse $symbol copiée !';
  }

  @override
  String get perfBenchmarkLivretAShort => 'Livret A (3 %)';

  @override
  String get perfBenchmarkInflationShort => 'Inflation (2 %)';

  @override
  String get perfRiskTooltip => 'Risques, Sharpe & Corrélation';

  @override
  String get perfCustomStartDateHelp => 'Date de début de la période';

  @override
  String get perfIrrSubtitle => 'Rendement pondéré flux';

  @override
  String get perfVolatilityAnn => 'Volatilité (ann.)';

  @override
  String get perfVolatilitySubtitle => 'Écart-type annualisé';

  @override
  String get perfMaxDrawdownSubtitle => 'Pire baisse pic-creux';

  @override
  String get perfCumulativeChartTitle => 'Performance cumulée (%)';

  @override
  String get perfWealthVsInvestedTitle => 'Patrimoine vs Investi';

  @override
  String get perfBenchmarkLabel => 'Comparer avec un benchmark';

  @override
  String get perfBenchmarkNone => 'Aucun benchmark';

  @override
  String get perfBenchmarkLivretA => 'Livret A (3,0 % / an)';

  @override
  String get perfBenchmarkInflation => 'Inflation (2,0 % / an)';

  @override
  String get perfCalculationTitle => 'Calcul de la performance (période)';

  @override
  String perfStartWealth(String date) {
    return 'Patrimoine initial ($date)';
  }

  @override
  String get perfNetFlows => 'Apports / Retraits nets';

  @override
  String get perfDividendsReceived => 'Dividendes perçus';

  @override
  String get perfInterest => 'Intérêts';

  @override
  String get perfTaxes => 'Taxes & Impôts';

  @override
  String get perfAbsoluteGain => 'Gain absolu sur la période';

  @override
  String perfEndWealth(String date) {
    return 'Patrimoine final ($date)';
  }

  @override
  String get holdSortValueDesc => 'Valorisation décroissante';

  @override
  String get holdSortGainPctDesc => 'Performance %';

  @override
  String holdSortGainAbsDesc(String currency) {
    return 'Plus-value ($currency)';
  }

  @override
  String get holdNetWorth => 'Patrimoine net';

  @override
  String get holdTotalFifoCost => 'PRU FIFO total';

  @override
  String get holdSearchHint => 'Filtrer par nom, ticker, ISIN...';

  @override
  String get holdSharesLabel => 'Parts';

  @override
  String get holdQuoteLabel => 'Cours';

  @override
  String get holdAvgCostFifo => 'PRU (FIFO)';

  @override
  String get holdGainLossShort => '+/- Value';

  @override
  String holdCashAccountsHeader(int count) {
    return 'Comptes espèces ($count)';
  }

  @override
  String get txEmptyState => 'Aucune opération trouvée';

  @override
  String get txTypeDeliveryInShort => 'Livraison +';

  @override
  String get txTypeDeliveryOutShort => 'Livraison -';

  @override
  String get txTypeDividend => 'Dividende';

  @override
  String get txTypeTaxes => 'Taxes';

  @override
  String get txTypeTransferIn => 'Transfert +';

  @override
  String get txTypeTransferOut => 'Transfert -';

  @override
  String txSharesCount(String shares) {
    return '$shares parts';
  }

  @override
  String txFeesTaxesPrefix(String amount) {
    return 'Frais/Tax : $amount';
  }

  @override
  String txPdfImportNote(String broker) {
    return 'Import PDF ($broker)';
  }

  @override
  String get txReadOnlyTransferTitle => 'Transfert apparié en lecture seule';

  @override
  String get txReadOnlyTransferBody =>
      'Les transferts de titres ou jambes entrantes de virements sont protégés en lecture seule pour éviter toute désynchronisation avec Portfolio Performance Desktop. Vous pouvez toutefois supprimer la paire complète via l\'icône corbeille.';

  @override
  String get txTypeLabel => 'Type d\'opération';

  @override
  String get txModeDeliveryInbound => 'Livraison entrante (sans compte)';

  @override
  String get txModeDeliveryOutbound => 'Livraison sortante (sans compte)';

  @override
  String get txModeDeposit => 'Dépôt espèces';

  @override
  String get txModeRemoval => 'Retrait espèces';

  @override
  String get txModeInterestCharge => 'Intérêts débiteurs';

  @override
  String get txModeFeesRefund => 'Remboursement de frais';

  @override
  String get txModeTaxes => 'Taxes / Impôts';

  @override
  String get txModeTaxRefund => 'Remboursement d\'impôts';

  @override
  String get txModeAccountTransfer => 'Transfert entre comptes';

  @override
  String get txDateLabel => 'Date de l\'opération';

  @override
  String get txSelectSecurityError => 'Sélectionnez un titre';

  @override
  String get txPortfolioLabel => 'Portefeuille titres';

  @override
  String get txSelectPortfolioError => 'Sélectionnez un portefeuille';

  @override
  String get txSourceAccountLabel => 'Compte source';

  @override
  String get txCashAccountLabel => 'Compte espèces';

  @override
  String get txSelectAccountError => 'Sélectionnez un compte';

  @override
  String get txTargetAccountLabel => 'Compte destination';

  @override
  String get txSelectTargetAccountError => 'Sélectionnez le compte cible';

  @override
  String get txSharesLabel => 'Quantité (parts)';

  @override
  String get txRequiredError => 'Requis';

  @override
  String get txUnitPriceLabel => 'Cours unitaire';

  @override
  String get txTotalAmountLabel => 'Montant total';

  @override
  String get txTotalAmountHelper =>
      'Montant net débité/crédité (frais et taxes inclus)';

  @override
  String get txInvalidAmountError => 'Montant invalide';

  @override
  String get txNoteOptionalLabel => 'Note (optionnelle)';

  @override
  String get txSaveChanges => 'Enregistrer les modifications';

  @override
  String get txAddToPortfolio => 'Ajouter dans .portfolio';

  @override
  String get txDeleteTitle => 'Supprimer l\'opération ?';

  @override
  String get txDeleteContent =>
      'Cette opération sera supprimée du fichier .portfolio (un backup .bak est conservé).';

  @override
  String get pdfCardTitle => 'Avis d\'opéré / Dividende PDF';

  @override
  String get pdfSelectFileBtn => 'Sélectionner un relevé PDF';

  @override
  String pdfOrderChip(int index, String isin) {
    return 'Ordre #$index ($isin)';
  }

  @override
  String get pdfExtractedDataTitle => 'Données extraites';

  @override
  String get pdfDetectedTypeLabel => 'Type détecté';

  @override
  String pdfDateNotDetected(String date) {
    return '$date (non détectée — à vérifier)';
  }

  @override
  String get pdfNotDetected => 'Non détecté';

  @override
  String get pdfMatchedSecurityLabel => 'Titre associé';

  @override
  String pdfNewSecuritySuffix(String name) {
    return '$name (nouveau)';
  }

  @override
  String get pdfToSelect => 'À choisir';

  @override
  String get pdfQuantityLabel => 'Quantité';

  @override
  String get pdfNetAmountLabel => 'Montant net';

  @override
  String get pdfReviewAndSaveBtn => 'Vérifier et enregistrer l\'opération';

  @override
  String get pdfReadFailed => 'Impossible de lire le fichier PDF.';

  @override
  String pdfReadError(String error) {
    return 'Erreur lors de la lecture du PDF : $error';
  }

  @override
  String pdfFallbackSecurityName(String isin) {
    return 'Titre $isin';
  }

  @override
  String get secFeedManual => 'Manuel';

  @override
  String get secEnterQuoteTooltip => 'Saisir un cours';

  @override
  String get secEditTitle => 'Modifier le titre';

  @override
  String get secAddTransactionFab => 'Opération';

  @override
  String secIsinPrefix(String value) {
    return 'ISIN : $value';
  }

  @override
  String secTickerPrefix(String value) {
    return 'Ticker : $value';
  }

  @override
  String secFeedPrefix(String value) {
    return 'Source : $value';
  }

  @override
  String secPriceAsOfDate(String date) {
    return 'au $date';
  }

  @override
  String get secMarketValue => 'Valorisation';

  @override
  String secSharesWeightSubtitle(String shares, String weight) {
    return '$shares parts • $weight % du portefeuille';
  }

  @override
  String get secFifoAvgCostPerShare => 'PRU FIFO / part';

  @override
  String secCostBasisPrefix(String amount) {
    return 'Coût : $amount';
  }

  @override
  String get secDividendsAndRealized => 'Dividendes & Réalisé';

  @override
  String secYocAndDivSubtitle(String yoc, String div) {
    return 'YoC : $yoc • Div : $div';
  }

  @override
  String secDivOnlySubtitle(String div) {
    return 'Div : $div';
  }

  @override
  String get secNotesTitle => 'Notes';

  @override
  String secTxHistoryHeader(int count) {
    return 'Historique des opérations ($count)';
  }

  @override
  String get secNoTransactions => 'Aucune opération enregistrée sur ce titre.';

  @override
  String get secManualPriceTitle => 'Ajouter / Modifier un cours';

  @override
  String get secNotEnoughPriceHistory => 'Pas assez d\'historique de cours';

  @override
  String secSplitMarker(String details) {
    return 'Split $details';
  }

  @override
  String secAvgCostLegend(String amount) {
    return 'PRU $amount';
  }

  @override
  String secBuysLegend(int count) {
    return 'Achats ($count)';
  }

  @override
  String secSellsLegend(int count) {
    return 'Ventes ($count)';
  }

  @override
  String get secAvgCostShort => 'PRU';

  @override
  String get secNameRequiredLabel => 'Nom du titre *';

  @override
  String get secTickerFieldLabel => 'Ticker Yahoo ou ID CoinGecko';

  @override
  String get secTickerFieldHint => 'ex : CW8.PA, AAPL, bitcoin';

  @override
  String get secQuoteFeedLabel => 'Source des cours';

  @override
  String get secFeedCoinGecko => 'CoinGecko (Crypto)';

  @override
  String get secInitialPriceLabel => 'Cours initial (optionnel)';

  @override
  String get accAccountSingular => 'Compte';

  @override
  String accCurrencyTxCount(String currency, int count) {
    return '$currency • $count opérations';
  }

  @override
  String get accNewCashAccountTitle => 'Nouveau compte espèces';

  @override
  String get accEditAccountTitle => 'Modifier le compte';

  @override
  String get accPortfolioSingular => 'Portefeuille';

  @override
  String accPortfolioSubtitle(int count, String refAccount) {
    return '$count opérations • Compte réf. : $refAccount';
  }

  @override
  String get accNewPortfolioTitle => 'Nouveau portefeuille titres';

  @override
  String get accEditPortfolioTitle => 'Modifier le portefeuille';

  @override
  String get accReferenceAccountLabel => 'Compte espèces de référence';

  @override
  String get accPlanFab => 'Plan DCA';

  @override
  String get accNoPlans => 'Aucun plan d\'épargne configuré';

  @override
  String accPlanSubtitle(String security, int months, int count) {
    return '$security • Tous les $months mois • $count exécutions';
  }

  @override
  String accPlanExecutedSnack(String name) {
    return 'Plan « $name » exécuté au cours actuel.';
  }

  @override
  String get accNewPlanTitle => 'Nouveau plan d\'épargne';

  @override
  String get accEditPlanTitle => 'Modifier le plan';

  @override
  String get accWatchlistSingular => 'Watchlist';

  @override
  String get accNoWatchlists => 'Aucune watchlist';

  @override
  String get accWatchlistEmpty => 'Aucun titre dans cette liste';

  @override
  String get accNewWatchlistTitle => 'Nouvelle Watchlist';

  @override
  String get divForecast12m => 'Prévisionnel 12M';

  @override
  String get divTrailing12m => '12 derniers mois';

  @override
  String divAvgMonthly(String amount) {
    return 'Moy. : $amount/mois';
  }

  @override
  String get divYieldOnCostLabel => 'Yield on Cost (YoC)';

  @override
  String divTotalAllTime(String amount) {
    return 'Cumul : $amount';
  }

  @override
  String get divChartMonthlyTitle => 'Revenus perçus (12 derniers mois)';

  @override
  String get divChartYearlyTitle => 'Revenus annuels';

  @override
  String get divChartForecastTitle =>
      'Calendrier prévisionnel (12 prochains mois)';

  @override
  String get divViewMonthly => 'Mois';

  @override
  String get divViewYearly => 'Années';

  @override
  String get divViewForecast => 'Prévision';

  @override
  String get divForecastDisclaimer =>
      'Estimation basée sur les versements des 12 derniers mois ajustés au nombre actuel de parts détenues.';

  @override
  String get divNoDataChart => 'Aucun dividende ou intérêt enregistré';

  @override
  String get divBreakdownSection => 'Répartition par source & Yield on Cost';

  @override
  String get divNoIncomeReceived => 'Aucun revenu perçu.';

  @override
  String get divUnknownSource => 'Source inconnue';

  @override
  String divAccountInterest(String name) {
    return '$name (Intérêts)';
  }

  @override
  String divYocBadge(String percent) {
    return 'YoC $percent %';
  }

  @override
  String fireProjectionInYears(int years) {
    return 'Projection dans $years ans';
  }

  @override
  String fireCompoundInterestGain(String amount) {
    return 'Intérêts : +$amount';
  }

  @override
  String get firePassiveIncomeLabel => 'Revenu passif (4 %)';

  @override
  String firePerMonthShort(String amount) {
    return '$amount/m';
  }

  @override
  String fireReachedInYear(int year) {
    return 'FIRE atteint en $year';
  }

  @override
  String fireTargetCapitalSubtitle(String amount) {
    return 'Cible : $amount';
  }

  @override
  String get fireTrajectoriesTitle => 'Trajectoires (3 scénarios)';

  @override
  String fireLegendOptimistic(String rate) {
    return 'Optimiste ($rate %)';
  }

  @override
  String fireLegendMedian(String rate) {
    return 'Médian ($rate %)';
  }

  @override
  String fireLegendConservative(String rate) {
    return 'Prudent ($rate %)';
  }

  @override
  String get fireLegendInvested => 'Versé';

  @override
  String get fireScenarioConservative => 'Prudent';

  @override
  String get fireScenarioMedian => 'Médian';

  @override
  String get fireScenarioOptimistic => 'Optimiste';

  @override
  String get fireParametersTitle => 'Paramètres de simulation';

  @override
  String get fireInitialCapitalLabel => 'Patrimoine de départ';

  @override
  String get fireMonthlySavingsLabel => 'Épargne mensuelle (DCA)';

  @override
  String fireAmountPerMonth(String amount) {
    return '$amount/mois';
  }

  @override
  String get fireExpectedReturnLabel => 'Rendement annuel espéré';

  @override
  String firePercentPerYear(String rate) {
    return '$rate % / an';
  }

  @override
  String get fireHorizonLabel => 'Horizon de placement';

  @override
  String fireYearsValue(int years) {
    return '$years ans';
  }

  @override
  String get fireTargetMonthlyIncomeLabel =>
      'Objectif FIRE (revenu passif / mois)';

  @override
  String get fireTargetLineLabel => 'Cible FIRE';

  @override
  String fireYearPill(int year) {
    return 'FIRE $year';
  }

  @override
  String get fireBeyondHorizon => 'Hors horizon';

  @override
  String get fireInflationLabel => 'Inflation annuelle';

  @override
  String get fireWithdrawalTaxLabel => 'Fiscalité des retraits';

  @override
  String get riskSharpeRatio => 'Ratio de Sharpe';

  @override
  String get riskFreeRateSubtitle => 'Taux sans risque : 3 %';

  @override
  String get riskSortinoRatio => 'Ratio de Sortino';

  @override
  String get riskDownsideOnlySubtitle => 'Risque baissier seul';

  @override
  String get riskCurrencyExposureTitle => 'Exposition par devise';

  @override
  String get riskCorrelationTitle => 'Corrélation entre principaux actifs (1A)';

  @override
  String get riskCorrelationMinSecurities =>
      'Au moins 2 titres avec historique requis.';

  @override
  String get riskCumulativeFeesTaxesTitle => 'Frais & Impôts cumulés';

  @override
  String get riskTotalFees => 'Total Frais';

  @override
  String get riskTotalTaxes => 'Total Impôts';

  @override
  String get riskNoFeesOrTaxes => 'Aucun frais ou impôt enregistré.';

  @override
  String riskYearlyFeesTaxesRow(String fees, String taxes) {
    return 'Frais : $fees  •  Impôts : $taxes';
  }

  @override
  String alertNotifTitle(String name) {
    return 'Alerte cours : $name';
  }

  @override
  String alertNotifBody(String current, String operator, String target) {
    return 'Cours actuel $current ($operator $target)';
  }

  @override
  String get alertCheckNowTooltip => 'Vérifier les alertes maintenant';

  @override
  String alertTriggeredCount(int count) {
    return '$count alerte(s) déclenchée(s) !';
  }

  @override
  String get alertNoneTriggered => 'Aucune alerte déclenchée pour le moment.';

  @override
  String get alertNewFab => 'Nouvelle alerte';

  @override
  String alertPriceAlertsSection(int count) {
    return 'Alertes de cours ($count)';
  }

  @override
  String get alertEmptyPriceAlerts =>
      'Créez une alerte de prix cible (à la hausse ou à la baisse) sur n\'importe quel titre. Vérification 100 % locale sans serveur tiers.';

  @override
  String get alertDeletedSecurity => 'Titre supprimé';

  @override
  String alertTargetCurrentRow(String operator, String target, String current) {
    return 'Cible : $operator $target • Actuel : $current';
  }

  @override
  String get alertTriggeredChip => 'Atteint';

  @override
  String alertDcaRemindersSection(int count) {
    return 'Rappels Plans DCA ($count)';
  }

  @override
  String get alertNoSavingsPlans => 'Aucun plan d\'épargne programmé.';

  @override
  String alertNextDcaDue(String security, String date) {
    return '$security • Prochaine échéance : $date';
  }

  @override
  String alertPlanExecutedSnack(String name) {
    return 'Plan « $name » exécuté.';
  }

  @override
  String get alertCreateDialogTitle => 'Nouvelle alerte de cours';

  @override
  String get alertTriggerAbove => 'Hausse (≥)';

  @override
  String get alertTriggerBelow => 'Baisse (≤)';

  @override
  String get alertTargetPriceLabel => 'Cours cible';

  @override
  String get taxoNewTaxonomy => 'Nouvelle taxonomie';

  @override
  String get taxoCreateTaxonomyButton => 'Créer une taxonomie';

  @override
  String taxoUnassigned(String amount) {
    return 'Non classé : $amount';
  }

  @override
  String get taxoRebalanceSectionTitle => 'Rééquilibrage (Réel vs Cible)';

  @override
  String get taxoAddCategoryButton => 'Catégorie';

  @override
  String taxoActualWeight(String percent) {
    return 'Réel : $percent %';
  }

  @override
  String taxoTargetWeight(String percent) {
    return 'Cible : $percent %';
  }

  @override
  String taxoActionBuyAmount(String amount) {
    return 'Acheter $amount';
  }

  @override
  String taxoActionSellAmount(String amount) {
    return 'Vendre $amount';
  }

  @override
  String get taxoNameHintLabel => 'Nom (ex: Secteurs, Devises)';

  @override
  String get taxoNewCategoryTitle => 'Nouvelle catégorie';

  @override
  String get taxoCategoryNameLabel => 'Nom de la catégorie';

  @override
  String get taxoTargetWeightLabel => 'Poids cible (%)';

  @override
  String get taxoTargetAllocationLabel => 'Allocation cible (%)';

  @override
  String get taxoApplyPercentButton => 'Valider %';

  @override
  String get taxoAssignedSecurities => 'Titres assignés';

  @override
  String get taxoAssignedAccounts => 'Comptes espèces assignés';

  @override
  String get taxoBuyOnlyTitle => 'Rééquilibrage sans vendre (DCA / PEA)';

  @override
  String get taxoBuyOnlyDescription =>
      'Indiquez un nouvel apport : l\'app calcule combien acheter sur chaque poche sans rien vendre.';

  @override
  String taxoAmountToInvestLabel(String currency) {
    return 'Montant à investir ($currency)';
  }

  @override
  String taxoWeightTransition(String current, String post, String target) {
    return '$current % → $post % (cible $target %)';
  }

  @override
  String setInstalledVersion(String version) {
    return 'Version installée : v$version';
  }

  @override
  String get setCheckLatestReleaseHint =>
      'Vérifiez la dernière release sur GitHub';

  @override
  String setNewVersionAvailable(String tag) {
    return 'Nouvelle version disponible : $tag';
  }

  @override
  String setAppUpToDate(String tag) {
    return 'Votre application est à jour ($tag)';
  }

  @override
  String setInstallTag(String tag) {
    return 'Installer $tag';
  }

  @override
  String get setEncryptionSectionTitle =>
      'Chiffrement AES-256 & Format .portfolio';

  @override
  String get setEncryptedProtobufTitle => 'Chiffré en AES-256 + Protobuf';

  @override
  String get setEncryptedXmlTitle => 'Chiffré en AES-256 (XML)';

  @override
  String setUnencryptedFormatTitle(String format) {
    return 'Non chiffré ($format)';
  }

  @override
  String get setEncryptedProtobufSubtitle =>
      'Format binaire moderne chiffré AES-256 (rapide, compact, compatible PC)';

  @override
  String get setEncryptedXmlSubtitle =>
      'Format XML chiffré AES-256 (compatible Portfolio Performance PC)';

  @override
  String get setUnencryptedSubtitle =>
      'Non chiffré — activez AES-256 + Protobuf avant de synchroniser sur le cloud';

  @override
  String get setAesProtobufActive => 'AES-256 + Protobuf (actif)';

  @override
  String get setEncryptAesProtobuf => 'Chiffrer AES-256 + Protobuf';

  @override
  String get setAesXmlActive => 'AES-256 XML (actif)';

  @override
  String get setEncryptAesXml => 'Chiffrer AES-256 (XML)';

  @override
  String get setBiometricRemoveEncryptionReason =>
      'Confirmez votre identité pour retirer le chiffrement AES-256';

  @override
  String get setVerificationCancelledEncryptionKept =>
      'Vérification annulée : chiffrement conservé.';

  @override
  String get setConfirmCurrentAesPasswordTitle =>
      'Confirmer le mot de passe AES-256 actuel';

  @override
  String get setWrongPasswordEncryptionKept =>
      'Mot de passe incorrect : chiffrement conservé.';

  @override
  String get setConvertedToZipSnack => 'Fichier repassé en ZIP XML standard.';

  @override
  String get setConvertedToProtobufSnack =>
      'Fichier repassé en Protobuf (PPPBV1) standard.';

  @override
  String get setDecryptToZipButton => 'Déchiffrer (ZIP standard)';

  @override
  String get setDecryptToProtobufButton => 'Déchiffrer (Protobuf standard)';

  @override
  String setDriveConnectedAs(String email) {
    return 'Connecté : $email';
  }

  @override
  String get setDriveNotConnected => 'Non connecté à Google Drive';

  @override
  String get setDriveLinkedSubtitle => 'Fichier lié à Google Drive';

  @override
  String get setLocalPortfolioOnly => 'Portefeuille local uniquement';

  @override
  String get setSignInButton => 'Se connecter';

  @override
  String get setSyncButton => 'Synchroniser';

  @override
  String get setOpenFromDriveButton => 'Ouvrir depuis Drive';

  @override
  String get setSignOutButton => 'Déconnecter';

  @override
  String get setAutoSyncDriveTitle => 'Auto-synchro au lancement';

  @override
  String get setAutoSyncDriveSubtitle =>
      'Vérifie automatiquement si le fichier Drive (PC) a changé à l\'ouverture';

  @override
  String get setWebDavSectionTitle => 'Synchronisation WebDAV / Nextcloud';

  @override
  String setWebDavServerLabel(String url) {
    return 'Serveur : $url';
  }

  @override
  String get setWebDavNotConfigured =>
      'Non configuré (Nextcloud, kDrive, NAS...)';

  @override
  String get setWebDavHttpsHint =>
      'HTTPS obligatoire • Identifiants stockés dans le Keystore matériel.';

  @override
  String get setConfigureWebDavButton => 'Configurer WebDAV';

  @override
  String get setEditServerButton => 'Modifier serveur';

  @override
  String get setWebDavUploadButton => 'Envoyer';

  @override
  String get setWebDavBrowseButton => 'Parcourir';

  @override
  String setPortfolioFilesSection(int count) {
    return 'Fichiers .portfolio ($count)';
  }

  @override
  String get setNewButton => 'Nouveau';

  @override
  String get setBadgeSafInPlace => 'SAF (In-Place)';

  @override
  String get setImportPortfolioShort => 'Importer .portfolio';

  @override
  String get setExportShareShort => 'Exporter / Partager';

  @override
  String get setOpenViaSafLongButton =>
      'Ouvrir via Android SAF (Syncthing / Nextcloud / Drive sans OAuth)';

  @override
  String get setGenerateDemoPortfolio =>
      'Générer un portefeuille de démonstration';

  @override
  String setLocalSnapshotsSection(int count) {
    return 'Snapshots locaux ($count/5)';
  }

  @override
  String get setLocalSnapshotCreatedSnack => 'Snapshot local créé.';

  @override
  String get setBackupSnapshotButton => 'Sauvegarder';

  @override
  String get setSnapshotsEmptyInfo =>
      'Les 5 dernières versions de votre fichier .portfolio sont archivées automatiquement avant chaque modification.';

  @override
  String setSnapshotDateTimeAt(String date, String time) {
    return '$date à $time';
  }

  @override
  String setSnapshotItemTitle(String label) {
    return 'Snapshot du $label';
  }

  @override
  String setFileSizeKb(String kb) {
    return '$kb Ko';
  }

  @override
  String get setSecurityAppearanceSection => 'Sécurité, Apparence & Langue';

  @override
  String get setFingerprintLockTitle => 'Verrouillage par empreinte digitale';

  @override
  String get setFingerprintLockSubtitle =>
      'Demande votre empreinte à l\'ouverture et au retour en premier plan';

  @override
  String get setStrictBiometricTitle => 'Biométrie stricte uniquement';

  @override
  String get setStrictBiometricSubtitle =>
      'Refuse le repli vers le code PIN de l\'appareil';

  @override
  String get setAutoLockInactivityLabel => 'Verrouillage auto (inactivité)';

  @override
  String get setInactivityNever => 'Jamais';

  @override
  String setInactivityMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get setBlockScreenshotsTitle => 'Bloquer captures & aperçu récent';

  @override
  String get setBlockScreenshotsSubtitle =>
      'Active Android FLAG_SECURE et le voile d\'arrière-plan';

  @override
  String get setIosPrivacyShieldTitle =>
      'Voile d\'aperçu & enregistrement d\'écran';

  @override
  String get setIosPrivacyShieldSubtitle =>
      'Masque les soldes dans l\'aperçu récent et l\'enregistrement/AirPlay (iOS ne bloque pas les captures fixes)';

  @override
  String get setDiscreetModeSubtitle =>
      'Masque les montants (les % restent visibles)';

  @override
  String get setDiscreetOnLaunchTitle => 'Mode discret au démarrage';

  @override
  String get setDiscreetOnLaunchSubtitle =>
      'Démarre toujours l\'application avec les montants masqués';

  @override
  String get setShakeToToggleTitle => 'Secouer pour masquer / afficher';

  @override
  String get setShakeToToggleSubtitle =>
      'Secouez le téléphone pour basculer le mode discret';

  @override
  String get setWidgetDiscreetTitle => 'Widget Android discret (% uniquement)';

  @override
  String get setWidgetDiscreetSubtitle =>
      'Affiche la courbe sparkline et le % sans le montant';

  @override
  String get setThemeLabel => 'Thème';

  @override
  String get setLanguageAuto => 'Auto';

  @override
  String get setDiagDialogTitle => 'Journal diagnostic (anonymisé)';

  @override
  String get setDiagClearedSnack => 'Journal effacé.';

  @override
  String get setDiagCopiedSnack => 'Journal copié dans le presse-papiers.';

  @override
  String get setFormatPlainXml => 'XML clair';

  @override
  String get setEncryptProtobufDialogTitle => 'Chiffrer en AES-256 + Protobuf';

  @override
  String get setEncryptXmlDialogTitle => 'Chiffrer le fichier en AES-256';

  @override
  String get setEncryptedKeystoreSnack =>
      'Portefeuille chiffré en AES-256 et mot de passe protégé dans le Keystore.';

  @override
  String get setPasswordLabel => 'Mot de passe';

  @override
  String get setConfirmPasswordLabel => 'Confirmer le mot de passe';

  @override
  String get setPasswordMinLengthError => 'Minimum 4 caractères.';

  @override
  String get setPasswordMismatchError =>
      'Les mots de passe ne correspondent pas.';

  @override
  String get setWebDavDialogTitle => 'Serveur WebDAV (HTTPS)';

  @override
  String get setWebDavUrlLabel => 'URL dossier WebDAV (https://...)';

  @override
  String get setWebDavUrlHint =>
      'https://cloud.exemple.fr/remote.php/dav/files/user/Portfolio/';

  @override
  String get setWebDavUserLabel => 'Utilisateur';

  @override
  String get setWebDavPasswordLabel => 'Mot de passe / App Password';

  @override
  String get setWebDavHttpsRequiredSnack =>
      'Sécurité : seule une URL HTTPS chiffrée est acceptée.';

  @override
  String get setWebDavSavedSnack =>
      'Serveur WebDAV enregistré dans le coffre sécurisé.';

  @override
  String get setRestoreSnapshotTitle => 'Restaurer ce snapshot ?';

  @override
  String setRestoreSnapshotBody(String label) {
    return 'Votre portefeuille actuel sera sauvegardé automatiquement avant de restaurer la version du $label.';
  }

  @override
  String setSnapshotRestoredSnack(String label) {
    return 'Snapshot du $label restauré avec succès.';
  }

  @override
  String setSnapshotRestoreErrorSnack(String error) {
    return 'Impossible de restaurer : $error';
  }

  @override
  String setWebDavUploadSuccessSnack(String fileName) {
    return 'Envoyé avec succès sur WebDAV ($fileName).';
  }

  @override
  String get setWebDavConflictTitle => 'Conflit WebDAV (HTTP 412)';

  @override
  String setWebDavConflictBody(String message) {
    return '$message\n\nSouhaitez-vous recharger la version distante ou forcer l\'envoi mobile ?';
  }

  @override
  String get setWebDavReloadRemoteButton => 'Recharger WebDAV';

  @override
  String get setWebDavForceUploadButton => 'Forcer l\'envoi';

  @override
  String get setWebDavEncryptedTitle => 'Fichier WebDAV chiffré';

  @override
  String get setWebDavReloadedSnack =>
      'Version WebDAV rechargée sur ce portefeuille.';

  @override
  String setWebDavReloadErrorSnack(String error) {
    return 'Erreur rechargement WebDAV : $error';
  }

  @override
  String setWebDavErrorSnack(String error) {
    return 'Erreur WebDAV : $error';
  }

  @override
  String get setWebDavNoFilesSnack =>
      'Aucun fichier .portfolio trouvé dans ce dossier WebDAV.';

  @override
  String get setBiometricDisableReason =>
      'Confirmez votre identité pour désactiver le verrouillage biométrique';

  @override
  String get setBiometricDisableCancelledSnack =>
      'Vérification annulée : le verrouillage reste actif.';

  @override
  String get setBiometricDisabledSnack => 'Verrouillage biométrique désactivé.';

  @override
  String get setBiometricPlatformOnlySnack =>
      'Le verrouillage par empreinte est disponible sur Android et iOS.';

  @override
  String get setBiometricNotConfiguredSnack =>
      'Aucune empreinte ou sécurité biométrique configurée sur cet appareil.';

  @override
  String get setBiometricEnableReason =>
      'Confirmez votre empreinte digitale pour activer le verrouillage';

  @override
  String get setBiometricEnabledSnack => 'Verrouillage par empreinte activé.';

  @override
  String get setBiometricEnableCancelledSnack =>
      'Vérification annulée : le verrouillage n\'a pas été activé.';

  @override
  String get setDrivePlatformOnlySnack =>
      'Google Sign-In natif est disponible sur Android & iOS. Sur Linux, utilisez WebDAV ou Importer/Exporter.';

  @override
  String setDriveConnectedSnack(String email) {
    return 'Connecté à Google Drive ($email)';
  }

  @override
  String get setDriveSignInCancelledSnack =>
      'Connexion annulée ou Client ID Google Cloud non encore configuré (voir docs/GOOGLE_DRIVE_SETUP.md).';

  @override
  String get setDriveNoFilesSnack =>
      'Aucun fichier .portfolio ou .xml trouvé sur Google Drive.';

  @override
  String setModifiedAtLabel(String date) {
    return 'Modifié : $date';
  }

  @override
  String setDriveErrorSnack(String error) {
    return 'Erreur Google Drive : $error';
  }

  @override
  String get setSyncConflictTitle => 'Conflit de synchronisation';

  @override
  String setSyncConflictBody(String message) {
    return '$message\n\nChoisissez comment résoudre ce conflit sans perdre de données :';
  }

  @override
  String get setSyncConflictSaveCopyButton => 'Enregistrer en copie Drive';

  @override
  String get setSyncConflictKeepPcButton => 'Garder version PC (Drive)';

  @override
  String get setDriveBackupCopyUploadedSnack =>
      'Copie de sauvegarde envoyée sur Google Drive.';

  @override
  String get setImportReadErrorSnack =>
      'Impossible de lire le fichier sélectionné.';

  @override
  String get setEncryptedPortfolioTitle => 'Fichier .portfolio chiffré';

  @override
  String setPortfolioSafLinkedSnack(String name) {
    return 'Portefeuille « $name » lié en direct via Android SAF !';
  }

  @override
  String setPortfolioImportedSnack(String name) {
    return 'Portefeuille « $name » importé avec succès.';
  }

  @override
  String setImportFailedSnack(String error) {
    return 'Échec import : $error';
  }

  @override
  String get setRenamePortfolioTitle => 'Renommer le fichier .portfolio';

  @override
  String get setNewNameLabel => 'Nouveau nom';

  @override
  String get setNewNameHint => 'ex: Mon Portefeuille';

  @override
  String setRenamedSnack(String name) {
    return 'Renommé en « $name ».';
  }

  @override
  String get setNewPortfolioDialogTitle => 'Nouveau fichier .portfolio';

  @override
  String get setBaseCurrencyLabel => 'Devise de base';

  @override
  String setUpdateAvailableSnack(String tag) {
    return 'Nouvelle version disponible : $tag !';
  }

  @override
  String setAlreadyUpToDateSnack(String version) {
    return 'Déjà à jour (v$version).';
  }

  @override
  String setUpdateCheckErrorSnack(String error) {
    return 'Erreur vérification mise à jour : $error';
  }

  @override
  String get setPreparingDownloadStatus => 'Préparation du téléchargement...';

  @override
  String get ctrlWidgetDiscreetPerf => 'Mode discret • TTWROR';

  @override
  String ctrlSaveFailedError(String error) {
    return 'Échec d\'enregistrement : $error';
  }

  @override
  String ctrlSafError(String error) {
    return 'Erreur SAF : $error';
  }

  @override
  String ctrlReplaceError(String error) {
    return 'Erreur remplacement : $error';
  }

  @override
  String ctrlImportError(String error) {
    return 'Erreur d\'import : $error';
  }

  @override
  String get ctrlNoActivePortfolio => 'Aucun portefeuille actif.';

  @override
  String ctrlSyncError(String error) {
    return 'Erreur sync : $error';
  }

  @override
  String get ctrlDrivePcVersionRestored =>
      'Version PC (Google Drive) restaurée sur ce portefeuille.';

  @override
  String ctrlDriveError(String error) {
    return 'Erreur Drive : $error';
  }

  @override
  String get dataSafConflictMessage =>
      'Conflit SAF détecté : le fichier lié (Syncthing/Nextcloud/PC) a été modifié depuis son ouverture. Vos modifications locales sont préservées.';

  @override
  String get dataDrivePleaseSignIn => 'Veuillez vous connecter à Google Drive.';

  @override
  String dataDriveUploadedFile(String name) {
    return 'Fichier envoyé sur Google Drive ($name).';
  }

  @override
  String get dataDriveUpToDate => 'Déjà à jour avec Google Drive.';

  @override
  String get dataDriveConflictDetected =>
      'Conflit détecté : le fichier a été modifié à la fois sur PC (Google Drive) et sur ce téléphone.';

  @override
  String get dataDriveDownloadedNewer =>
      'Version plus récente téléchargée depuis Google Drive.';

  @override
  String get dataDriveChangesSaved =>
      'Modifications enregistrées sur Google Drive.';

  @override
  String get dataUpdateFetchingSha => 'Récupération de l\'empreinte SHA-256...';

  @override
  String dataUpdateDownloadingFile(String fileName) {
    return 'Téléchargement de $fileName...';
  }

  @override
  String dataUpdateDownloadingProgress(String percent, String mb) {
    return 'Téléchargement $percent % ($mb Mo)...';
  }

  @override
  String get dataUpdateVerifyingSha =>
      'Vérification de l\'intégrité SHA-256...';

  @override
  String get dataUpdateLaunchingInstaller =>
      'Lancement de l\'installateur Android...';

  @override
  String get dashChartModeIrr => 'TRI %';

  @override
  String get perfIrrChartTitle => 'Évolution du TRI / IRR (%)';

  @override
  String get dashRecoveryPasswordTitle => 'Mot de passe requis';

  @override
  String get dashRecoveryPasswordSubtitle =>
      'Le mot de passe de ce portefeuille chiffré est manquant, invalide ou a été modifié (ex. sur PC / SAF).';

  @override
  String get dashRecoveryErrorTitle => 'Impossible d\'ouvrir le portefeuille';

  @override
  String get dashRecoveryErrorSubtitle =>
      'Le fichier est peut-être corrompu, incomplet ou illisible. Vous pouvez réessayer, restaurer une sauvegarde locale ou changer de portefeuille.';

  @override
  String get dashRecoveryErrorDetailsLabel => 'Détail de l\'erreur';

  @override
  String get dashRecoveryRetryButton => 'Réessayer';

  @override
  String get dashRecoverySwitchPortfolioButton => 'Changer de portefeuille';

  @override
  String get dashRecoveryRestoreBackupButton => 'Sauvegardes locales (.bak)';

  @override
  String get dashRecoveryNoBackupsAvailable =>
      'Aucune sauvegarde locale (.bak) disponible pour ce portefeuille.';

  @override
  String get dashRecoveryOpenSettingsButton => 'Ouvrir les paramètres';

  @override
  String get setCrossFormatWarningTitle => 'Conversion XML ↔ Protobuf';

  @override
  String setCrossFormatWarningBody(String fields) {
    return 'Changer de format entre XML et Protobuf ne peut pas transférer certains éléments propres à Portfolio Performance PC ($fields). Une sauvegarde (.bak) du fichier original sera créée automatiquement.\n\nPour tout conserver sans perte, choisissez le chiffrement dans le même format.';
  }

  @override
  String get setCrossFormatConvertAnywayButton => 'Convertir quand même';

  @override
  String setFormatConvertErrorSnack(String error) {
    return 'Échec de la conversion : $error';
  }

  @override
  String get setPersistQuotesTitle =>
      'Écrire les cours téléchargés dans le fichier';

  @override
  String get setPersistQuotesSubtitle =>
      'Désactivé par défaut (cache local uniquement) pour éviter les conflits avec Portfolio Performance PC';

  @override
  String get setDeletePortfolioTitle => 'Supprimer le portefeuille ?';

  @override
  String setDeletePortfolioBody(String name) {
    return 'Cette action supprimera définitivement « $name », ses sauvegardes locales (.bak) et son mot de passe enregistré dans le coffre sécurisé.';
  }

  @override
  String get accDeleteWatchlistTitle => 'Supprimer la liste de suivi ?';

  @override
  String accDeleteWatchlistBody(String name) {
    return 'Retirer la liste de suivi « $name » de ce portefeuille ?';
  }

  @override
  String get alertDeleteTitle => 'Supprimer l\'alerte de prix ?';

  @override
  String alertDeleteBody(String name) {
    return 'Supprimer l\'alerte de prix pour « $name » ?';
  }

  @override
  String get dataDriveDisabledInFoss =>
      'La synchronisation Google Drive est désactivée dans les versions FOSS.';

  @override
  String get dataDriveIosNotConfigured =>
      'Google Sign-In n\'est pas configuré sur cet appareil iOS (GIDClientID / CFBundleURLTypes manquant).';

  @override
  String setAndroidOnlyHint(String subtitle) {
    return '$subtitle (Android uniquement)';
  }

  @override
  String get alertAndroidOnlyBanner =>
      'Les notifications natives et alertes en arrière-plan sont uniquement disponibles sur Android. Les alertes restent visibles dans l\'application sur cette plateforme.';

  @override
  String get diagEmptyLogPlaceholder => 'Aucun événement journalisé.';

  @override
  String get unknownSecurity => 'Titre inconnu';

  @override
  String get setLocalSnapshotFailedSnack =>
      'Impossible de créer la sauvegarde locale.';

  @override
  String get conflictDiffCompareButton => 'Comparer les modifications';

  @override
  String get conflictDiffTitle => 'Comparer les modifications';

  @override
  String get conflictDiffLoading =>
      'Comparaison des versions locale et distante...';

  @override
  String conflictDiffLoadError(String error) {
    return 'Impossible de comparer : $error';
  }

  @override
  String get conflictDiffRemoteUnavailable =>
      'Le fichier distant est indisponible pour la comparaison.';

  @override
  String get conflictDiffRemotePasswordTitle =>
      'Mot de passe du fichier distant';

  @override
  String get conflictDiffLocalPasswordTitle => 'Mot de passe du fichier local';

  @override
  String get conflictDiffSourceDrive => 'Google Drive';

  @override
  String get conflictDiffSourceWebDav => 'WebDAV';

  @override
  String get conflictDiffSourceSaf => 'Android SAF';

  @override
  String get conflictDiffLocalCopyTag => 'Copie locale';

  @override
  String conflictDiffSavedCopyAndPulledSnack(String copyName) {
    return 'Copie locale « $copyName » enregistrée et version distante restaurée.';
  }

  @override
  String conflictDiffSummaryCounts(
    int localCount,
    int remoteCount,
    int modifiedCount,
  ) {
    return 'Local : +$localCount op., Distant : +$remoteCount op., $modifiedCount modifiée(s)';
  }

  @override
  String conflictDiffSummaryEntities(int count) {
    return '$count autre(s) élément(s) modifié(s) (comptes, titres, plans…)';
  }

  @override
  String get conflictDiffNetWealthDelta =>
      'Écart de patrimoine (Local − Distant)';

  @override
  String conflictDiffLocalWealthLabel(String amount) {
    return 'Local : $amount';
  }

  @override
  String conflictDiffRemoteWealthLabel(String amount) {
    return 'Distant : $amount';
  }

  @override
  String conflictDiffBaseCurrencyChanged(
    String localCurrency,
    String remoteCurrency,
  ) {
    return 'Devise de base : $localCurrency (local) vs $remoteCurrency (distant)';
  }

  @override
  String get conflictDiffNoDifferences =>
      'Aucune différence significative détectée entre les fichiers local et distant.';

  @override
  String get conflictDiffNoChangesInTab =>
      'Aucune modification dans cette catégorie.';

  @override
  String conflictDiffTabAll(int count) {
    return 'Tout ($count)';
  }

  @override
  String conflictDiffTabLocal(int count) {
    return 'Local ($count)';
  }

  @override
  String conflictDiffTabRemote(int count) {
    return 'Distant ($count)';
  }

  @override
  String conflictDiffTabModified(int count) {
    return 'Modifiés ($count)';
  }

  @override
  String get conflictDiffBadgeLocalOnly => 'Local seul.';

  @override
  String get conflictDiffBadgeRemoteOnly => 'Distant seul.';

  @override
  String get conflictDiffBadgeModified => 'Modifié';

  @override
  String conflictDiffSectionTransactions(int count) {
    return 'Transactions ($count)';
  }

  @override
  String conflictDiffSectionAccounts(int count) {
    return 'Comptes ($count)';
  }

  @override
  String conflictDiffSectionPortfolios(int count) {
    return 'Portefeuilles ($count)';
  }

  @override
  String conflictDiffSectionSecurities(int count) {
    return 'Titres ($count)';
  }

  @override
  String conflictDiffSectionPlans(int count) {
    return 'Plans d\'investissement ($count)';
  }

  @override
  String conflictDiffSectionWatchlists(int count) {
    return 'Listes de suivi ($count)';
  }

  @override
  String get conflictDiffActionKeepLocal => 'Garder Local';

  @override
  String get conflictDiffActionKeepRemote => 'Garder Distant';

  @override
  String get conflictDiffActionSaveCopyPullRemote =>
      'Sauver copie locale & Charger distant';

  @override
  String get conflictDiffFieldName => 'Nom';

  @override
  String get conflictDiffFieldCurrency => 'Devise';

  @override
  String get conflictDiffFieldCashBalance => 'Solde espèces';

  @override
  String get conflictDiffFieldRetired => 'Statut';

  @override
  String get conflictDiffFieldNote => 'Note';

  @override
  String get conflictDiffFieldRefAccount => 'Compte de référence';

  @override
  String get conflictDiffFieldTicker => 'Ticker';

  @override
  String get conflictDiffFieldIsin => 'ISIN';

  @override
  String get conflictDiffFieldWkn => 'WKN';

  @override
  String get conflictDiffFieldFeed => 'Source des cours';

  @override
  String get conflictDiffFieldPersistedPrices => 'Cours enregistrés';

  @override
  String get conflictDiffFieldDate => 'Date';

  @override
  String get conflictDiffFieldType => 'Type';

  @override
  String get conflictDiffFieldSecurity => 'Titre';

  @override
  String get conflictDiffFieldShares => 'Parts';

  @override
  String get conflictDiffFieldAmount => 'Montant';

  @override
  String get conflictDiffFieldFees => 'Frais';

  @override
  String get conflictDiffFieldTaxes => 'Impôts';

  @override
  String get conflictDiffFieldOwner => 'Compte / Portefeuille';

  @override
  String get conflictDiffFieldInterval => 'Fréquence';

  @override
  String get conflictDiffFieldAutoGenerate => 'Auto-génération';

  @override
  String get conflictDiffStatusActive => 'Actif';

  @override
  String get conflictDiffStatusRetired => 'Inactif';

  @override
  String conflictDiffIntervalMonths(int months) {
    return 'Tous les $months mois';
  }

  @override
  String conflictDiffPersistedPriceUpdates(int count) {
    return '$count point(s) de cours modifié(s)';
  }

  @override
  String conflictDiffWatchlistLocalOnly(String names) {
    return 'Local uniquement : $names';
  }

  @override
  String conflictDiffWatchlistRemoteOnly(String names) {
    return 'Distant uniquement : $names';
  }

  @override
  String conflictDiffWatchlistCount(int count) {
    return '$count titre(s)';
  }

  @override
  String conflictDiffSharesCount(String count) {
    return '$count parts';
  }
}
