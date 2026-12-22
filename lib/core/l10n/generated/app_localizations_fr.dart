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
}
