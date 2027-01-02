import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_fr.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('de'),
    Locale('en'),
    Locale('fr'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In fr, this message translates to:
  /// **'Portfolio Pulse'**
  String get appTitle;

  /// No description provided for @navDashboard.
  ///
  /// In fr, this message translates to:
  /// **'Accueil'**
  String get navDashboard;

  /// No description provided for @navHoldings.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine'**
  String get navHoldings;

  /// No description provided for @navPerformance.
  ///
  /// In fr, this message translates to:
  /// **'Performance'**
  String get navPerformance;

  /// No description provided for @navTransactions.
  ///
  /// In fr, this message translates to:
  /// **'Opérations'**
  String get navTransactions;

  /// No description provided for @navMore.
  ///
  /// In fr, this message translates to:
  /// **'Plus'**
  String get navMore;

  /// No description provided for @totalWealth.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine total'**
  String get totalWealth;

  /// No description provided for @investedCapital.
  ///
  /// In fr, this message translates to:
  /// **'Capital investi'**
  String get investedCapital;

  /// No description provided for @unrealizedGain.
  ///
  /// In fr, this message translates to:
  /// **'Plus-value latente'**
  String get unrealizedGain;

  /// No description provided for @realizedGain.
  ///
  /// In fr, this message translates to:
  /// **'Plus-value réalisée'**
  String get realizedGain;

  /// No description provided for @totalReturn.
  ///
  /// In fr, this message translates to:
  /// **'Gain total'**
  String get totalReturn;

  /// No description provided for @dividends.
  ///
  /// In fr, this message translates to:
  /// **'Dividendes'**
  String get dividends;

  /// No description provided for @feesAndTaxes.
  ///
  /// In fr, this message translates to:
  /// **'Frais & Taxes'**
  String get feesAndTaxes;

  /// No description provided for @ttwror.
  ///
  /// In fr, this message translates to:
  /// **'TTWROR'**
  String get ttwror;

  /// No description provided for @ttwrorAnnualized.
  ///
  /// In fr, this message translates to:
  /// **'TTWROR annualisé'**
  String get ttwrorAnnualized;

  /// No description provided for @irr.
  ///
  /// In fr, this message translates to:
  /// **'TRI (IRR)'**
  String get irr;

  /// No description provided for @monthlyHeatmap.
  ///
  /// In fr, this message translates to:
  /// **'Heatmap des rendements mensuels (%)'**
  String get monthlyHeatmap;

  /// No description provided for @comparativeChart.
  ///
  /// In fr, this message translates to:
  /// **'Évolution comparée'**
  String get comparativeChart;

  /// No description provided for @wealthCurve.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine'**
  String get wealthCurve;

  /// No description provided for @investedCurve.
  ///
  /// In fr, this message translates to:
  /// **'Capital investi'**
  String get investedCurve;

  /// No description provided for @period1M.
  ///
  /// In fr, this message translates to:
  /// **'1M'**
  String get period1M;

  /// No description provided for @period3M.
  ///
  /// In fr, this message translates to:
  /// **'3M'**
  String get period3M;

  /// No description provided for @period6M.
  ///
  /// In fr, this message translates to:
  /// **'6M'**
  String get period6M;

  /// No description provided for @periodYTD.
  ///
  /// In fr, this message translates to:
  /// **'YTD'**
  String get periodYTD;

  /// No description provided for @period1Y.
  ///
  /// In fr, this message translates to:
  /// **'1A'**
  String get period1Y;

  /// No description provided for @period3Y.
  ///
  /// In fr, this message translates to:
  /// **'3A'**
  String get period3Y;

  /// No description provided for @period5Y.
  ///
  /// In fr, this message translates to:
  /// **'5A'**
  String get period5Y;

  /// No description provided for @periodMax.
  ///
  /// In fr, this message translates to:
  /// **'Max'**
  String get periodMax;

  /// No description provided for @securities.
  ///
  /// In fr, this message translates to:
  /// **'Titres'**
  String get securities;

  /// No description provided for @accounts.
  ///
  /// In fr, this message translates to:
  /// **'Comptes'**
  String get accounts;

  /// No description provided for @portfolios.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuilles'**
  String get portfolios;

  /// No description provided for @taxonomies.
  ///
  /// In fr, this message translates to:
  /// **'Taxonomies'**
  String get taxonomies;

  /// No description provided for @rebalancing.
  ///
  /// In fr, this message translates to:
  /// **'Rééquilibrage'**
  String get rebalancing;

  /// No description provided for @watchlists.
  ///
  /// In fr, this message translates to:
  /// **'Watchlists'**
  String get watchlists;

  /// No description provided for @investmentPlans.
  ///
  /// In fr, this message translates to:
  /// **'Plans d\'épargne'**
  String get investmentPlans;

  /// No description provided for @settings.
  ///
  /// In fr, this message translates to:
  /// **'Paramètres'**
  String get settings;

  /// No description provided for @syncGoogleDrive.
  ///
  /// In fr, this message translates to:
  /// **'Synchronisation Google Drive'**
  String get syncGoogleDrive;

  /// No description provided for @updateQuotes.
  ///
  /// In fr, this message translates to:
  /// **'Actualiser les cours'**
  String get updateQuotes;

  /// No description provided for @addTransaction.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle opération'**
  String get addTransaction;

  /// No description provided for @editTransaction.
  ///
  /// In fr, this message translates to:
  /// **'Modifier l\'opération'**
  String get editTransaction;

  /// No description provided for @save.
  ///
  /// In fr, this message translates to:
  /// **'Enregistrer'**
  String get save;

  /// No description provided for @cancel.
  ///
  /// In fr, this message translates to:
  /// **'Annuler'**
  String get cancel;

  /// No description provided for @delete.
  ///
  /// In fr, this message translates to:
  /// **'Supprimer'**
  String get delete;

  /// No description provided for @search.
  ///
  /// In fr, this message translates to:
  /// **'Rechercher...'**
  String get search;

  /// No description provided for @noData.
  ///
  /// In fr, this message translates to:
  /// **'Aucune donnée disponible'**
  String get noData;

  /// No description provided for @discreetMode.
  ///
  /// In fr, this message translates to:
  /// **'Mode discret'**
  String get discreetMode;

  /// No description provided for @darkMode.
  ///
  /// In fr, this message translates to:
  /// **'Mode sombre'**
  String get darkMode;

  /// No description provided for @lightMode.
  ///
  /// In fr, this message translates to:
  /// **'Mode clair'**
  String get lightMode;

  /// No description provided for @systemMode.
  ///
  /// In fr, this message translates to:
  /// **'Système'**
  String get systemMode;

  /// No description provided for @language.
  ///
  /// In fr, this message translates to:
  /// **'Langue'**
  String get language;

  /// No description provided for @importPortfolio.
  ///
  /// In fr, this message translates to:
  /// **'Importer un fichier .portfolio'**
  String get importPortfolio;

  /// No description provided for @exportPortfolio.
  ///
  /// In fr, this message translates to:
  /// **'Exporter / Partager .portfolio'**
  String get exportPortfolio;

  /// No description provided for @loadDemo.
  ///
  /// In fr, this message translates to:
  /// **'Charger le portefeuille de démo'**
  String get loadDemo;

  /// No description provided for @activePortfolios.
  ///
  /// In fr, this message translates to:
  /// **'Fichiers .portfolio'**
  String get activePortfolios;

  /// No description provided for @allFilter.
  ///
  /// In fr, this message translates to:
  /// **'Tous'**
  String get allFilter;

  /// No description provided for @statusLocal.
  ///
  /// In fr, this message translates to:
  /// **'Local'**
  String get statusLocal;

  /// No description provided for @statusSynced.
  ///
  /// In fr, this message translates to:
  /// **'Synchronisé'**
  String get statusSynced;

  /// No description provided for @statusUnsynced.
  ///
  /// In fr, this message translates to:
  /// **'Modifications locales non synchronisées'**
  String get statusUnsynced;

  /// No description provided for @statusSafLinked.
  ///
  /// In fr, this message translates to:
  /// **'Lié via Android SAF'**
  String get statusSafLinked;

  /// No description provided for @riskAssets.
  ///
  /// In fr, this message translates to:
  /// **'Actifs à risque'**
  String get riskAssets;

  /// No description provided for @cashLiquidity.
  ///
  /// In fr, this message translates to:
  /// **'Liquidités'**
  String get cashLiquidity;

  /// No description provided for @sinceDatePrefix.
  ///
  /// In fr, this message translates to:
  /// **'Depuis le'**
  String get sinceDatePrefix;

  /// No description provided for @quickDcaTooltip.
  ///
  /// In fr, this message translates to:
  /// **'DCA Express (2 taps)'**
  String get quickDcaTooltip;

  /// No description provided for @globalSearchHint.
  ///
  /// In fr, this message translates to:
  /// **'Chercher un ETF, ISIN, ticker, opération...'**
  String get globalSearchHint;

  /// No description provided for @filterAll.
  ///
  /// In fr, this message translates to:
  /// **'Toutes'**
  String get filterAll;

  /// No description provided for @filterTrades.
  ///
  /// In fr, this message translates to:
  /// **'Achats / Ventes'**
  String get filterTrades;

  /// No description provided for @filterDividendsInterest.
  ///
  /// In fr, this message translates to:
  /// **'Dividendes & Intérêts'**
  String get filterDividendsInterest;

  /// No description provided for @filterCashFlows.
  ///
  /// In fr, this message translates to:
  /// **'Flux espèces'**
  String get filterCashFlows;

  /// No description provided for @toolsAndAnalytics.
  ///
  /// In fr, this message translates to:
  /// **'Outils & Analyses'**
  String get toolsAndAnalytics;

  /// No description provided for @holdingsDetailedTitle.
  ///
  /// In fr, this message translates to:
  /// **'État du patrimoine détaillé (FIFO)'**
  String get holdingsDetailedTitle;

  /// No description provided for @holdingsDetailedSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Répartition graphique, PRU FIFO, recherche & comptes espèces'**
  String get holdingsDetailedSubtitle;

  /// No description provided for @dividendsIncomeTitle.
  ///
  /// In fr, this message translates to:
  /// **'Dividendes & Revenus'**
  String get dividendsIncomeTitle;

  /// No description provided for @dividendsIncomeSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Historique mensuel, annuel, rendement sur coût'**
  String get dividendsIncomeSubtitle;

  /// No description provided for @taxonomiesSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Allocation cible vs réel & rééquilibrage'**
  String get taxonomiesSubtitle;

  /// No description provided for @allSecuritiesTitle.
  ///
  /// In fr, this message translates to:
  /// **'Tous les titres'**
  String get allSecuritiesTitle;

  /// No description provided for @allSecuritiesSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Cours, fiches, création & notes'**
  String get allSecuritiesSubtitle;

  /// No description provided for @accountsAndPlansTitle.
  ///
  /// In fr, this message translates to:
  /// **'Comptes, Portefeuilles, Plans & Watchlists'**
  String get accountsAndPlansTitle;

  /// No description provided for @pdfImportTitle.
  ///
  /// In fr, this message translates to:
  /// **'Importer un relevé PDF courtier'**
  String get pdfImportTitle;

  /// No description provided for @pdfImportSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'BoursoBank, Fortuneo, Bourse Direct, Trade Republic, Saxo, IBKR, Degiro'**
  String get pdfImportSubtitle;

  /// No description provided for @fireSimulatorTitle.
  ///
  /// In fr, this message translates to:
  /// **'Simulateur FIRE & Intérêts composés'**
  String get fireSimulatorTitle;

  /// No description provided for @fireSimulatorSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Projection 3 scénarios basée sur votre patrimoine et épargne réelle'**
  String get fireSimulatorSubtitle;

  /// No description provided for @riskMetricsTitle.
  ///
  /// In fr, this message translates to:
  /// **'Risques, Devises & Frais cumulés'**
  String get riskMetricsTitle;

  /// No description provided for @riskMetricsSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Sharpe, Sortino, corrélation d\'actifs, exposition FX & impôts'**
  String get riskMetricsSubtitle;

  /// No description provided for @alertsTitle.
  ///
  /// In fr, this message translates to:
  /// **'Alertes de cours & Rappels DCA'**
  String get alertsTitle;

  /// No description provided for @alertsSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Notifications locales 100 % privées + vérifications en arrière-plan'**
  String get alertsSubtitle;

  /// No description provided for @settingsSecurityTitle.
  ///
  /// In fr, this message translates to:
  /// **'Sécurité AES-256, Cloud Sync & Paramètres'**
  String get settingsSecurityTitle;

  /// No description provided for @settingsSecuritySubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Chiffrement .portfolio, SAF, Google Drive, WebDAV, biométrie'**
  String get settingsSecuritySubtitle;

  /// No description provided for @supportProjectTitle.
  ///
  /// In fr, this message translates to:
  /// **'Soutenir le projet (Faire un don)'**
  String get supportProjectTitle;

  /// No description provided for @supportProjectSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Bitcoin (BTC), Ethereum (ETH) & Monero (XMR)'**
  String get supportProjectSubtitle;

  /// No description provided for @updatesGithubSection.
  ///
  /// In fr, this message translates to:
  /// **'Mises à jour (GitHub)'**
  String get updatesGithubSection;

  /// No description provided for @checkForUpdates.
  ///
  /// In fr, this message translates to:
  /// **'Vérifier les mises à jour'**
  String get checkForUpdates;

  /// No description provided for @securitySection.
  ///
  /// In fr, this message translates to:
  /// **'Sécurité & Confidentialité'**
  String get securitySection;

  /// No description provided for @biometricLockTitle.
  ///
  /// In fr, this message translates to:
  /// **'Verrouillage biométrique'**
  String get biometricLockTitle;

  /// No description provided for @screenshotProtectionTitle.
  ///
  /// In fr, this message translates to:
  /// **'Bloquer captures d\'écran'**
  String get screenshotProtectionTitle;

  /// No description provided for @appearanceSection.
  ///
  /// In fr, this message translates to:
  /// **'Apparence & Langue'**
  String get appearanceSection;

  /// No description provided for @diagnosticsLogTitle.
  ///
  /// In fr, this message translates to:
  /// **'Journal diagnostic local'**
  String get diagnosticsLogTitle;

  /// No description provided for @diagnosticsLogSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Aucun montant ni mot de passe enregistré'**
  String get diagnosticsLogSubtitle;

  /// No description provided for @openSafDocument.
  ///
  /// In fr, this message translates to:
  /// **'Lier un fichier en direct (Android SAF)'**
  String get openSafDocument;

  /// No description provided for @safConflictTitle.
  ///
  /// In fr, this message translates to:
  /// **'Conflit fichier Android SAF'**
  String get safConflictTitle;

  /// No description provided for @driveConflictTitle.
  ///
  /// In fr, this message translates to:
  /// **'Conflit Google Drive détecté'**
  String get driveConflictTitle;

  /// No description provided for @keepRemotePc.
  ///
  /// In fr, this message translates to:
  /// **'Prendre version PC'**
  String get keepRemotePc;

  /// No description provided for @overwriteWithMobile.
  ///
  /// In fr, this message translates to:
  /// **'Écraser avec mobile'**
  String get overwriteWithMobile;

  /// No description provided for @holdingsTitle.
  ///
  /// In fr, this message translates to:
  /// **'État du patrimoine'**
  String get holdingsTitle;

  /// No description provided for @volatility.
  ///
  /// In fr, this message translates to:
  /// **'Volatilité'**
  String get volatility;

  /// No description provided for @maxDrawdown.
  ///
  /// In fr, this message translates to:
  /// **'Drawdown max'**
  String get maxDrawdown;

  /// No description provided for @biometricLockedSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Accès verrouillé par empreinte digitale'**
  String get biometricLockedSubtitle;

  /// No description provided for @unlock.
  ///
  /// In fr, this message translates to:
  /// **'Déverrouiller'**
  String get unlock;

  /// No description provided for @verifying.
  ///
  /// In fr, this message translates to:
  /// **'Vérification...'**
  String get verifying;

  /// No description provided for @newSecurity.
  ///
  /// In fr, this message translates to:
  /// **'Nouveau titre'**
  String get newSecurity;

  /// No description provided for @securityNotFound.
  ///
  /// In fr, this message translates to:
  /// **'Titre introuvable'**
  String get securityNotFound;

  /// No description provided for @accountsTabTitle.
  ///
  /// In fr, this message translates to:
  /// **'Comptes, Plans & Listes'**
  String get accountsTabTitle;

  /// No description provided for @pdfImportAppBar.
  ///
  /// In fr, this message translates to:
  /// **'Import relevé PDF'**
  String get pdfImportAppBar;

  /// No description provided for @riskAppBar.
  ///
  /// In fr, this message translates to:
  /// **'Risques, Devises & Frais'**
  String get riskAppBar;

  /// No description provided for @alertsAppBar.
  ///
  /// In fr, this message translates to:
  /// **'Alertes & Rappels locaux'**
  String get alertsAppBar;

  /// No description provided for @supportAppBar.
  ///
  /// In fr, this message translates to:
  /// **'Soutenir le projet'**
  String get supportAppBar;

  /// No description provided for @buyLabel.
  ///
  /// In fr, this message translates to:
  /// **'Achat'**
  String get buyLabel;

  /// No description provided for @sellLabel.
  ///
  /// In fr, this message translates to:
  /// **'Vente'**
  String get sellLabel;

  /// No description provided for @depositLabel.
  ///
  /// In fr, this message translates to:
  /// **'Dépôt'**
  String get depositLabel;

  /// No description provided for @withdrawalLabel.
  ///
  /// In fr, this message translates to:
  /// **'Retrait'**
  String get withdrawalLabel;

  /// No description provided for @commonRefresh.
  ///
  /// In fr, this message translates to:
  /// **'Actualiser'**
  String get commonRefresh;

  /// No description provided for @commonManage.
  ///
  /// In fr, this message translates to:
  /// **'Gérer'**
  String get commonManage;

  /// No description provided for @commonSecurity.
  ///
  /// In fr, this message translates to:
  /// **'Titre'**
  String get commonSecurity;

  /// No description provided for @commonFees.
  ///
  /// In fr, this message translates to:
  /// **'Frais'**
  String get commonFees;

  /// No description provided for @commonCopy.
  ///
  /// In fr, this message translates to:
  /// **'Copier'**
  String get commonCopy;

  /// No description provided for @commonClose.
  ///
  /// In fr, this message translates to:
  /// **'Fermer'**
  String get commonClose;

  /// No description provided for @commonEdit.
  ///
  /// In fr, this message translates to:
  /// **'Modifier'**
  String get commonEdit;

  /// No description provided for @commonExecute.
  ///
  /// In fr, this message translates to:
  /// **'Exécuter'**
  String get commonExecute;

  /// No description provided for @commonCreate.
  ///
  /// In fr, this message translates to:
  /// **'Créer'**
  String get commonCreate;

  /// No description provided for @commonAdd.
  ///
  /// In fr, this message translates to:
  /// **'Ajouter'**
  String get commonAdd;

  /// No description provided for @commonConfirm.
  ///
  /// In fr, this message translates to:
  /// **'Valider'**
  String get commonConfirm;

  /// No description provided for @commonClear.
  ///
  /// In fr, this message translates to:
  /// **'Effacer'**
  String get commonClear;

  /// No description provided for @commonName.
  ///
  /// In fr, this message translates to:
  /// **'Nom'**
  String get commonName;

  /// No description provided for @commonNote.
  ///
  /// In fr, this message translates to:
  /// **'Note'**
  String get commonNote;

  /// No description provided for @commonCurrency.
  ///
  /// In fr, this message translates to:
  /// **'Devise'**
  String get commonCurrency;

  /// No description provided for @commonDate.
  ///
  /// In fr, this message translates to:
  /// **'Date'**
  String get commonDate;

  /// No description provided for @commonAmount.
  ///
  /// In fr, this message translates to:
  /// **'Montant'**
  String get commonAmount;

  /// No description provided for @commonNone.
  ///
  /// In fr, this message translates to:
  /// **'Aucun'**
  String get commonNone;

  /// No description provided for @commonRename.
  ///
  /// In fr, this message translates to:
  /// **'Renommer'**
  String get commonRename;

  /// No description provided for @commonRestore.
  ///
  /// In fr, this message translates to:
  /// **'Restaurer'**
  String get commonRestore;

  /// No description provided for @bioLockedInactivity.
  ///
  /// In fr, this message translates to:
  /// **'Verrouillé automatiquement après inactivité.'**
  String get bioLockedInactivity;

  /// No description provided for @bioAuthFailed.
  ///
  /// In fr, this message translates to:
  /// **'Authentification annulée ou échouée. Réessayez.'**
  String get bioAuthFailed;

  /// No description provided for @periodCustomDate.
  ///
  /// In fr, this message translates to:
  /// **'Date'**
  String get periodCustomDate;

  /// No description provided for @chartNotEnoughData.
  ///
  /// In fr, this message translates to:
  /// **'Pas assez de données pour afficher le graphique'**
  String get chartNotEnoughData;

  /// No description provided for @chartBenchmark.
  ///
  /// In fr, this message translates to:
  /// **'Benchmark'**
  String get chartBenchmark;

  /// No description provided for @chartInvestedTooltip.
  ///
  /// In fr, this message translates to:
  /// **'Investi : {amount}'**
  String chartInvestedTooltip(String amount);

  /// No description provided for @chartNoMonthlyData.
  ///
  /// In fr, this message translates to:
  /// **'Aucune donnée mensuelle'**
  String get chartNoMonthlyData;

  /// No description provided for @chartHeatmapTotal.
  ///
  /// In fr, this message translates to:
  /// **'Total'**
  String get chartHeatmapTotal;

  /// No description provided for @dashGlobalSearchTooltip.
  ///
  /// In fr, this message translates to:
  /// **'Recherche globale'**
  String get dashGlobalSearchTooltip;

  /// No description provided for @dashQuotesUpdated.
  ///
  /// In fr, this message translates to:
  /// **'Cours mis à jour : {securities} titres, {fxPairs} devises'**
  String dashQuotesUpdated(int securities, int fxPairs);

  /// No description provided for @dashQuotesUpdatedWithErrors.
  ///
  /// In fr, this message translates to:
  /// **'Cours mis à jour : {securities} titres, {fxPairs} devises ({errors} erreurs)'**
  String dashQuotesUpdatedWithErrors(int securities, int fxPairs, int errors);

  /// No description provided for @dashDriveConflictMessage.
  ///
  /// In fr, this message translates to:
  /// **'Ce fichier a été modifié sur PC (Drive) et sur ce téléphone.'**
  String get dashDriveConflictMessage;

  /// No description provided for @dashKeepDrivePc.
  ///
  /// In fr, this message translates to:
  /// **'Prendre Drive (PC)'**
  String get dashKeepDrivePc;

  /// No description provided for @dashSaveDriveCopy.
  ///
  /// In fr, this message translates to:
  /// **'Copie Drive'**
  String get dashSaveDriveCopy;

  /// No description provided for @dashSafReloadedSuccess.
  ///
  /// In fr, this message translates to:
  /// **'Version PC/SAF rechargée avec succès.'**
  String get dashSafReloadedSuccess;

  /// No description provided for @dashSafReloadError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur rechargement SAF : {error}'**
  String dashSafReloadError(String error);

  /// No description provided for @dashReloadSafPc.
  ///
  /// In fr, this message translates to:
  /// **'Recharger version PC (SAF)'**
  String get dashReloadSafPc;

  /// No description provided for @dashSafSavedSuccess.
  ///
  /// In fr, this message translates to:
  /// **'Modifications mobiles enregistrées sur le fichier SAF.'**
  String get dashSafSavedSuccess;

  /// No description provided for @dashSafWriteError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur écriture SAF : {error}'**
  String dashSafWriteError(String error);

  /// No description provided for @dashFxFallbackWarning.
  ///
  /// In fr, this message translates to:
  /// **'Taux de change estimés ({currencies}) : actualisez les cours pour récupérer les taux FX réels.'**
  String dashFxFallbackWarning(String currencies);

  /// No description provided for @dashLabel24h.
  ///
  /// In fr, this message translates to:
  /// **'24h'**
  String get dashLabel24h;

  /// No description provided for @dashIrrShort.
  ///
  /// In fr, this message translates to:
  /// **'TRI'**
  String get dashIrrShort;

  /// No description provided for @dashChartModeTtwror.
  ///
  /// In fr, this message translates to:
  /// **'TTWROR %'**
  String get dashChartModeTtwror;

  /// No description provided for @dashChartModeValue.
  ///
  /// In fr, this message translates to:
  /// **'Valeur ({currency})'**
  String dashChartModeValue(String currency);

  /// No description provided for @dashSecuritiesTotal.
  ///
  /// In fr, this message translates to:
  /// **'Titres : {amount}'**
  String dashSecuritiesTotal(String amount);

  /// No description provided for @dashSortAssetsTooltip.
  ///
  /// In fr, this message translates to:
  /// **'Trier les actifs'**
  String get dashSortAssetsTooltip;

  /// No description provided for @dashSortTotalValue.
  ///
  /// In fr, this message translates to:
  /// **'Valeur totale'**
  String get dashSortTotalValue;

  /// No description provided for @dashSortDailyGain.
  ///
  /// In fr, this message translates to:
  /// **'Gain 24h'**
  String get dashSortDailyGain;

  /// No description provided for @dashSortNameAsc.
  ///
  /// In fr, this message translates to:
  /// **'Nom A-Z'**
  String get dashSortNameAsc;

  /// No description provided for @dashNoRiskAssets.
  ///
  /// In fr, this message translates to:
  /// **'Aucun actif à risque détenu pour le moment.'**
  String get dashNoRiskAssets;

  /// No description provided for @dashCashAndAccountsCount.
  ///
  /// In fr, this message translates to:
  /// **'Liquidités & Comptes ({count})'**
  String dashCashAndAccountsCount(int count);

  /// No description provided for @dashPercentOfWealth.
  ///
  /// In fr, this message translates to:
  /// **'{percent} % du patrimoine'**
  String dashPercentOfWealth(String percent);

  /// No description provided for @dashCashAccounts.
  ///
  /// In fr, this message translates to:
  /// **'Comptes espèces'**
  String get dashCashAccounts;

  /// No description provided for @dashSharesAtPrice.
  ///
  /// In fr, this message translates to:
  /// **'{shares} parts • {price}'**
  String dashSharesAtPrice(String shares, String price);

  /// No description provided for @dashPickStartDateHelp.
  ///
  /// In fr, this message translates to:
  /// **'Date de début du graphique TTWROR'**
  String get dashPickStartDateHelp;

  /// No description provided for @dashMyPortfoliosTitle.
  ///
  /// In fr, this message translates to:
  /// **'Mes portefeuilles (.portfolio)'**
  String get dashMyPortfoliosTitle;

  /// No description provided for @dashStatusModifiedShort.
  ///
  /// In fr, this message translates to:
  /// **'Modifié'**
  String get dashStatusModifiedShort;

  /// No description provided for @dashManagePlans.
  ///
  /// In fr, this message translates to:
  /// **'Gérer plans'**
  String get dashManagePlans;

  /// No description provided for @dashNoDcaPlansEmpty.
  ///
  /// In fr, this message translates to:
  /// **'Aucun modèle DCA configuré. Créez un plan dans Comptes & Plans pour exécuter vos achats récurrents en 2 taps.'**
  String get dashNoDcaPlansEmpty;

  /// No description provided for @dashCreateFirstDcaPlan.
  ///
  /// In fr, this message translates to:
  /// **'Créer mon premier plan DCA'**
  String get dashCreateFirstDcaPlan;

  /// No description provided for @dashExecutePlanTitle.
  ///
  /// In fr, this message translates to:
  /// **'Exécuter : {name}'**
  String dashExecutePlanTitle(String name);

  /// No description provided for @dashAmountWithCurrency.
  ///
  /// In fr, this message translates to:
  /// **'Montant ({currency})'**
  String dashAmountWithCurrency(String currency);

  /// No description provided for @dashPriceWithCurrency.
  ///
  /// In fr, this message translates to:
  /// **'Cours ({currency})'**
  String dashPriceWithCurrency(String currency);

  /// No description provided for @dashEstimatedShares.
  ///
  /// In fr, this message translates to:
  /// **'Parts estimées : {shares}'**
  String dashEstimatedShares(String shares);

  /// No description provided for @dashConfirmBuy.
  ///
  /// In fr, this message translates to:
  /// **'Valider l\'achat'**
  String get dashConfirmBuy;

  /// No description provided for @dashDcaSavedSnack.
  ///
  /// In fr, this message translates to:
  /// **'DCA « {name} » enregistré !'**
  String dashDcaSavedSnack(String name);

  /// No description provided for @dashAesPasswordLabel.
  ///
  /// In fr, this message translates to:
  /// **'Mot de passe AES-256'**
  String get dashAesPasswordLabel;

  /// No description provided for @dashDecrypt.
  ///
  /// In fr, this message translates to:
  /// **'Déchiffrer'**
  String get dashDecrypt;

  /// No description provided for @dashEncryptedDriveFileTitle.
  ///
  /// In fr, this message translates to:
  /// **'Fichier Drive chiffré'**
  String get dashEncryptedDriveFileTitle;

  /// No description provided for @dashDriveCopySavedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Copie enregistrée sur Google Drive.'**
  String get dashDriveCopySavedSnack;

  /// No description provided for @dashConflictResolveError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur résolution conflit : {error}'**
  String dashConflictResolveError(String error);

  /// No description provided for @supportThankYouTitle.
  ///
  /// In fr, this message translates to:
  /// **'Merci pour votre soutien !'**
  String get supportThankYouTitle;

  /// No description provided for @supportDescription.
  ///
  /// In fr, this message translates to:
  /// **'Portfolio Pulse est gratuit, sans publicité et open-source. Si l\'application vous aide à suivre votre portefeuille, vous pouvez faire un don en cryptomonnaie :'**
  String get supportDescription;

  /// No description provided for @supportAddressCopiedClipboard.
  ///
  /// In fr, this message translates to:
  /// **'Adresse {symbol} copiée dans le presse-papiers !'**
  String supportAddressCopiedClipboard(String symbol);

  /// No description provided for @supportQrCode.
  ///
  /// In fr, this message translates to:
  /// **'QR Code'**
  String get supportQrCode;

  /// No description provided for @supportAddressCopied.
  ///
  /// In fr, this message translates to:
  /// **'Adresse {symbol} copiée !'**
  String supportAddressCopied(String symbol);

  /// No description provided for @perfBenchmarkLivretAShort.
  ///
  /// In fr, this message translates to:
  /// **'Livret A (3 %)'**
  String get perfBenchmarkLivretAShort;

  /// No description provided for @perfBenchmarkInflationShort.
  ///
  /// In fr, this message translates to:
  /// **'Inflation (2 %)'**
  String get perfBenchmarkInflationShort;

  /// No description provided for @perfRiskTooltip.
  ///
  /// In fr, this message translates to:
  /// **'Risques, Sharpe & Corrélation'**
  String get perfRiskTooltip;

  /// No description provided for @perfCustomStartDateHelp.
  ///
  /// In fr, this message translates to:
  /// **'Date de début de la période'**
  String get perfCustomStartDateHelp;

  /// No description provided for @perfIrrSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Rendement pondéré flux'**
  String get perfIrrSubtitle;

  /// No description provided for @perfVolatilityAnn.
  ///
  /// In fr, this message translates to:
  /// **'Volatilité (ann.)'**
  String get perfVolatilityAnn;

  /// No description provided for @perfVolatilitySubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Écart-type annualisé'**
  String get perfVolatilitySubtitle;

  /// No description provided for @perfMaxDrawdownSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Pire baisse pic-creux'**
  String get perfMaxDrawdownSubtitle;

  /// No description provided for @perfCumulativeChartTitle.
  ///
  /// In fr, this message translates to:
  /// **'Performance cumulée (%)'**
  String get perfCumulativeChartTitle;

  /// No description provided for @perfWealthVsInvestedTitle.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine vs Investi'**
  String get perfWealthVsInvestedTitle;

  /// No description provided for @perfBenchmarkLabel.
  ///
  /// In fr, this message translates to:
  /// **'Comparer avec un benchmark'**
  String get perfBenchmarkLabel;

  /// No description provided for @perfBenchmarkNone.
  ///
  /// In fr, this message translates to:
  /// **'Aucun benchmark'**
  String get perfBenchmarkNone;

  /// No description provided for @perfBenchmarkLivretA.
  ///
  /// In fr, this message translates to:
  /// **'Livret A (3,0 % / an)'**
  String get perfBenchmarkLivretA;

  /// No description provided for @perfBenchmarkInflation.
  ///
  /// In fr, this message translates to:
  /// **'Inflation (2,0 % / an)'**
  String get perfBenchmarkInflation;

  /// No description provided for @perfCalculationTitle.
  ///
  /// In fr, this message translates to:
  /// **'Calcul de la performance (période)'**
  String get perfCalculationTitle;

  /// No description provided for @perfStartWealth.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine initial ({date})'**
  String perfStartWealth(String date);

  /// No description provided for @perfNetFlows.
  ///
  /// In fr, this message translates to:
  /// **'Apports / Retraits nets'**
  String get perfNetFlows;

  /// No description provided for @perfDividendsReceived.
  ///
  /// In fr, this message translates to:
  /// **'Dividendes perçus'**
  String get perfDividendsReceived;

  /// No description provided for @perfInterest.
  ///
  /// In fr, this message translates to:
  /// **'Intérêts'**
  String get perfInterest;

  /// No description provided for @perfTaxes.
  ///
  /// In fr, this message translates to:
  /// **'Taxes & Impôts'**
  String get perfTaxes;

  /// No description provided for @perfAbsoluteGain.
  ///
  /// In fr, this message translates to:
  /// **'Gain absolu sur la période'**
  String get perfAbsoluteGain;

  /// No description provided for @perfEndWealth.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine final ({date})'**
  String perfEndWealth(String date);

  /// No description provided for @holdSortValueDesc.
  ///
  /// In fr, this message translates to:
  /// **'Valorisation décroissante'**
  String get holdSortValueDesc;

  /// No description provided for @holdSortGainPctDesc.
  ///
  /// In fr, this message translates to:
  /// **'Performance %'**
  String get holdSortGainPctDesc;

  /// No description provided for @holdSortGainAbsDesc.
  ///
  /// In fr, this message translates to:
  /// **'Plus-value ({currency})'**
  String holdSortGainAbsDesc(String currency);

  /// No description provided for @holdNetWorth.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine net'**
  String get holdNetWorth;

  /// No description provided for @holdTotalFifoCost.
  ///
  /// In fr, this message translates to:
  /// **'PRU FIFO total'**
  String get holdTotalFifoCost;

  /// No description provided for @holdSearchHint.
  ///
  /// In fr, this message translates to:
  /// **'Filtrer par nom, ticker, ISIN...'**
  String get holdSearchHint;

  /// No description provided for @holdSharesLabel.
  ///
  /// In fr, this message translates to:
  /// **'Parts'**
  String get holdSharesLabel;

  /// No description provided for @holdQuoteLabel.
  ///
  /// In fr, this message translates to:
  /// **'Cours'**
  String get holdQuoteLabel;

  /// No description provided for @holdAvgCostFifo.
  ///
  /// In fr, this message translates to:
  /// **'PRU (FIFO)'**
  String get holdAvgCostFifo;

  /// No description provided for @holdGainLossShort.
  ///
  /// In fr, this message translates to:
  /// **'+/- Value'**
  String get holdGainLossShort;

  /// No description provided for @holdCashAccountsHeader.
  ///
  /// In fr, this message translates to:
  /// **'Comptes espèces ({count})'**
  String holdCashAccountsHeader(int count);

  /// No description provided for @txEmptyState.
  ///
  /// In fr, this message translates to:
  /// **'Aucune opération trouvée'**
  String get txEmptyState;

  /// No description provided for @txTypeDeliveryInShort.
  ///
  /// In fr, this message translates to:
  /// **'Livraison +'**
  String get txTypeDeliveryInShort;

  /// No description provided for @txTypeDeliveryOutShort.
  ///
  /// In fr, this message translates to:
  /// **'Livraison -'**
  String get txTypeDeliveryOutShort;

  /// No description provided for @txTypeDividend.
  ///
  /// In fr, this message translates to:
  /// **'Dividende'**
  String get txTypeDividend;

  /// No description provided for @txTypeTaxes.
  ///
  /// In fr, this message translates to:
  /// **'Taxes'**
  String get txTypeTaxes;

  /// No description provided for @txTypeTransferIn.
  ///
  /// In fr, this message translates to:
  /// **'Transfert +'**
  String get txTypeTransferIn;

  /// No description provided for @txTypeTransferOut.
  ///
  /// In fr, this message translates to:
  /// **'Transfert -'**
  String get txTypeTransferOut;

  /// No description provided for @txSharesCount.
  ///
  /// In fr, this message translates to:
  /// **'{shares} parts'**
  String txSharesCount(String shares);

  /// No description provided for @txFeesTaxesPrefix.
  ///
  /// In fr, this message translates to:
  /// **'Frais/Tax : {amount}'**
  String txFeesTaxesPrefix(String amount);

  /// No description provided for @txPdfImportNote.
  ///
  /// In fr, this message translates to:
  /// **'Import PDF ({broker})'**
  String txPdfImportNote(String broker);

  /// No description provided for @txReadOnlyTransferTitle.
  ///
  /// In fr, this message translates to:
  /// **'Transfert apparié en lecture seule'**
  String get txReadOnlyTransferTitle;

  /// No description provided for @txReadOnlyTransferBody.
  ///
  /// In fr, this message translates to:
  /// **'Les transferts de titres ou jambes entrantes de virements sont protégés en lecture seule pour éviter toute désynchronisation avec Portfolio Performance Desktop. Vous pouvez toutefois supprimer la paire complète via l\'icône corbeille.'**
  String get txReadOnlyTransferBody;

  /// No description provided for @txTypeLabel.
  ///
  /// In fr, this message translates to:
  /// **'Type d\'opération'**
  String get txTypeLabel;

  /// No description provided for @txModeDeliveryInbound.
  ///
  /// In fr, this message translates to:
  /// **'Livraison entrante (sans compte)'**
  String get txModeDeliveryInbound;

  /// No description provided for @txModeDeliveryOutbound.
  ///
  /// In fr, this message translates to:
  /// **'Livraison sortante (sans compte)'**
  String get txModeDeliveryOutbound;

  /// No description provided for @txModeDeposit.
  ///
  /// In fr, this message translates to:
  /// **'Dépôt espèces'**
  String get txModeDeposit;

  /// No description provided for @txModeRemoval.
  ///
  /// In fr, this message translates to:
  /// **'Retrait espèces'**
  String get txModeRemoval;

  /// No description provided for @txModeInterestCharge.
  ///
  /// In fr, this message translates to:
  /// **'Intérêts débiteurs'**
  String get txModeInterestCharge;

  /// No description provided for @txModeFeesRefund.
  ///
  /// In fr, this message translates to:
  /// **'Remboursement de frais'**
  String get txModeFeesRefund;

  /// No description provided for @txModeTaxes.
  ///
  /// In fr, this message translates to:
  /// **'Taxes / Impôts'**
  String get txModeTaxes;

  /// No description provided for @txModeTaxRefund.
  ///
  /// In fr, this message translates to:
  /// **'Remboursement d\'impôts'**
  String get txModeTaxRefund;

  /// No description provided for @txModeAccountTransfer.
  ///
  /// In fr, this message translates to:
  /// **'Transfert entre comptes'**
  String get txModeAccountTransfer;

  /// No description provided for @txDateLabel.
  ///
  /// In fr, this message translates to:
  /// **'Date de l\'opération'**
  String get txDateLabel;

  /// No description provided for @txSelectSecurityError.
  ///
  /// In fr, this message translates to:
  /// **'Sélectionnez un titre'**
  String get txSelectSecurityError;

  /// No description provided for @txPortfolioLabel.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuille titres'**
  String get txPortfolioLabel;

  /// No description provided for @txSelectPortfolioError.
  ///
  /// In fr, this message translates to:
  /// **'Sélectionnez un portefeuille'**
  String get txSelectPortfolioError;

  /// No description provided for @txSourceAccountLabel.
  ///
  /// In fr, this message translates to:
  /// **'Compte source'**
  String get txSourceAccountLabel;

  /// No description provided for @txCashAccountLabel.
  ///
  /// In fr, this message translates to:
  /// **'Compte espèces'**
  String get txCashAccountLabel;

  /// No description provided for @txSelectAccountError.
  ///
  /// In fr, this message translates to:
  /// **'Sélectionnez un compte'**
  String get txSelectAccountError;

  /// No description provided for @txTargetAccountLabel.
  ///
  /// In fr, this message translates to:
  /// **'Compte destination'**
  String get txTargetAccountLabel;

  /// No description provided for @txSelectTargetAccountError.
  ///
  /// In fr, this message translates to:
  /// **'Sélectionnez le compte cible'**
  String get txSelectTargetAccountError;

  /// No description provided for @txSharesLabel.
  ///
  /// In fr, this message translates to:
  /// **'Quantité (parts)'**
  String get txSharesLabel;

  /// No description provided for @txRequiredError.
  ///
  /// In fr, this message translates to:
  /// **'Requis'**
  String get txRequiredError;

  /// No description provided for @txUnitPriceLabel.
  ///
  /// In fr, this message translates to:
  /// **'Cours unitaire'**
  String get txUnitPriceLabel;

  /// No description provided for @txTotalAmountLabel.
  ///
  /// In fr, this message translates to:
  /// **'Montant total'**
  String get txTotalAmountLabel;

  /// No description provided for @txTotalAmountHelper.
  ///
  /// In fr, this message translates to:
  /// **'Montant net débité/crédité (frais et taxes inclus)'**
  String get txTotalAmountHelper;

  /// No description provided for @txInvalidAmountError.
  ///
  /// In fr, this message translates to:
  /// **'Montant invalide'**
  String get txInvalidAmountError;

  /// No description provided for @txNoteOptionalLabel.
  ///
  /// In fr, this message translates to:
  /// **'Note (optionnelle)'**
  String get txNoteOptionalLabel;

  /// No description provided for @txSaveChanges.
  ///
  /// In fr, this message translates to:
  /// **'Enregistrer les modifications'**
  String get txSaveChanges;

  /// No description provided for @txAddToPortfolio.
  ///
  /// In fr, this message translates to:
  /// **'Ajouter dans .portfolio'**
  String get txAddToPortfolio;

  /// No description provided for @txDeleteTitle.
  ///
  /// In fr, this message translates to:
  /// **'Supprimer l\'opération ?'**
  String get txDeleteTitle;

  /// No description provided for @txDeleteContent.
  ///
  /// In fr, this message translates to:
  /// **'Cette opération sera supprimée du fichier .portfolio (un backup .bak est conservé).'**
  String get txDeleteContent;

  /// No description provided for @pdfCardTitle.
  ///
  /// In fr, this message translates to:
  /// **'Avis d\'opéré / Dividende PDF'**
  String get pdfCardTitle;

  /// No description provided for @pdfSelectFileBtn.
  ///
  /// In fr, this message translates to:
  /// **'Sélectionner un relevé PDF'**
  String get pdfSelectFileBtn;

  /// No description provided for @pdfOrderChip.
  ///
  /// In fr, this message translates to:
  /// **'Ordre #{index} ({isin})'**
  String pdfOrderChip(int index, String isin);

  /// No description provided for @pdfExtractedDataTitle.
  ///
  /// In fr, this message translates to:
  /// **'Données extraites'**
  String get pdfExtractedDataTitle;

  /// No description provided for @pdfDetectedTypeLabel.
  ///
  /// In fr, this message translates to:
  /// **'Type détecté'**
  String get pdfDetectedTypeLabel;

  /// No description provided for @pdfDateNotDetected.
  ///
  /// In fr, this message translates to:
  /// **'{date} (non détectée — à vérifier)'**
  String pdfDateNotDetected(String date);

  /// No description provided for @pdfNotDetected.
  ///
  /// In fr, this message translates to:
  /// **'Non détecté'**
  String get pdfNotDetected;

  /// No description provided for @pdfMatchedSecurityLabel.
  ///
  /// In fr, this message translates to:
  /// **'Titre associé'**
  String get pdfMatchedSecurityLabel;

  /// No description provided for @pdfNewSecuritySuffix.
  ///
  /// In fr, this message translates to:
  /// **'{name} (nouveau)'**
  String pdfNewSecuritySuffix(String name);

  /// No description provided for @pdfToSelect.
  ///
  /// In fr, this message translates to:
  /// **'À choisir'**
  String get pdfToSelect;

  /// No description provided for @pdfQuantityLabel.
  ///
  /// In fr, this message translates to:
  /// **'Quantité'**
  String get pdfQuantityLabel;

  /// No description provided for @pdfNetAmountLabel.
  ///
  /// In fr, this message translates to:
  /// **'Montant net'**
  String get pdfNetAmountLabel;

  /// No description provided for @pdfReviewAndSaveBtn.
  ///
  /// In fr, this message translates to:
  /// **'Vérifier et enregistrer l\'opération'**
  String get pdfReviewAndSaveBtn;

  /// No description provided for @pdfReadFailed.
  ///
  /// In fr, this message translates to:
  /// **'Impossible de lire le fichier PDF.'**
  String get pdfReadFailed;

  /// No description provided for @pdfReadError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur lors de la lecture du PDF : {error}'**
  String pdfReadError(String error);

  /// No description provided for @pdfFallbackSecurityName.
  ///
  /// In fr, this message translates to:
  /// **'Titre {isin}'**
  String pdfFallbackSecurityName(String isin);

  /// No description provided for @secFeedManual.
  ///
  /// In fr, this message translates to:
  /// **'Manuel'**
  String get secFeedManual;

  /// No description provided for @secEnterQuoteTooltip.
  ///
  /// In fr, this message translates to:
  /// **'Saisir un cours'**
  String get secEnterQuoteTooltip;

  /// No description provided for @secEditTitle.
  ///
  /// In fr, this message translates to:
  /// **'Modifier le titre'**
  String get secEditTitle;

  /// No description provided for @secAddTransactionFab.
  ///
  /// In fr, this message translates to:
  /// **'Opération'**
  String get secAddTransactionFab;

  /// No description provided for @secIsinPrefix.
  ///
  /// In fr, this message translates to:
  /// **'ISIN : {value}'**
  String secIsinPrefix(String value);

  /// No description provided for @secTickerPrefix.
  ///
  /// In fr, this message translates to:
  /// **'Ticker : {value}'**
  String secTickerPrefix(String value);

  /// No description provided for @secFeedPrefix.
  ///
  /// In fr, this message translates to:
  /// **'Source : {value}'**
  String secFeedPrefix(String value);

  /// No description provided for @secPriceAsOfDate.
  ///
  /// In fr, this message translates to:
  /// **'au {date}'**
  String secPriceAsOfDate(String date);

  /// No description provided for @secMarketValue.
  ///
  /// In fr, this message translates to:
  /// **'Valorisation'**
  String get secMarketValue;

  /// No description provided for @secSharesWeightSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'{shares} parts • {weight} % du portefeuille'**
  String secSharesWeightSubtitle(String shares, String weight);

  /// No description provided for @secFifoAvgCostPerShare.
  ///
  /// In fr, this message translates to:
  /// **'PRU FIFO / part'**
  String get secFifoAvgCostPerShare;

  /// No description provided for @secCostBasisPrefix.
  ///
  /// In fr, this message translates to:
  /// **'Coût : {amount}'**
  String secCostBasisPrefix(String amount);

  /// No description provided for @secDividendsAndRealized.
  ///
  /// In fr, this message translates to:
  /// **'Dividendes & Réalisé'**
  String get secDividendsAndRealized;

  /// No description provided for @secYocAndDivSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'YoC : {yoc} • Div : {div}'**
  String secYocAndDivSubtitle(String yoc, String div);

  /// No description provided for @secDivOnlySubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Div : {div}'**
  String secDivOnlySubtitle(String div);

  /// No description provided for @secNotesTitle.
  ///
  /// In fr, this message translates to:
  /// **'Notes'**
  String get secNotesTitle;

  /// No description provided for @secTxHistoryHeader.
  ///
  /// In fr, this message translates to:
  /// **'Historique des opérations ({count})'**
  String secTxHistoryHeader(int count);

  /// No description provided for @secNoTransactions.
  ///
  /// In fr, this message translates to:
  /// **'Aucune opération enregistrée sur ce titre.'**
  String get secNoTransactions;

  /// No description provided for @secManualPriceTitle.
  ///
  /// In fr, this message translates to:
  /// **'Ajouter / Modifier un cours'**
  String get secManualPriceTitle;

  /// No description provided for @secNotEnoughPriceHistory.
  ///
  /// In fr, this message translates to:
  /// **'Pas assez d\'historique de cours'**
  String get secNotEnoughPriceHistory;

  /// No description provided for @secSplitMarker.
  ///
  /// In fr, this message translates to:
  /// **'Split {details}'**
  String secSplitMarker(String details);

  /// No description provided for @secAvgCostLegend.
  ///
  /// In fr, this message translates to:
  /// **'PRU {amount}'**
  String secAvgCostLegend(String amount);

  /// No description provided for @secBuysLegend.
  ///
  /// In fr, this message translates to:
  /// **'Achats ({count})'**
  String secBuysLegend(int count);

  /// No description provided for @secSellsLegend.
  ///
  /// In fr, this message translates to:
  /// **'Ventes ({count})'**
  String secSellsLegend(int count);

  /// No description provided for @secAvgCostShort.
  ///
  /// In fr, this message translates to:
  /// **'PRU'**
  String get secAvgCostShort;

  /// No description provided for @secNameRequiredLabel.
  ///
  /// In fr, this message translates to:
  /// **'Nom du titre *'**
  String get secNameRequiredLabel;

  /// No description provided for @secTickerFieldLabel.
  ///
  /// In fr, this message translates to:
  /// **'Ticker Yahoo ou ID CoinGecko'**
  String get secTickerFieldLabel;

  /// No description provided for @secTickerFieldHint.
  ///
  /// In fr, this message translates to:
  /// **'ex : CW8.PA, AAPL, bitcoin'**
  String get secTickerFieldHint;

  /// No description provided for @secQuoteFeedLabel.
  ///
  /// In fr, this message translates to:
  /// **'Source des cours'**
  String get secQuoteFeedLabel;

  /// No description provided for @secFeedCoinGecko.
  ///
  /// In fr, this message translates to:
  /// **'CoinGecko (Crypto)'**
  String get secFeedCoinGecko;

  /// No description provided for @secInitialPriceLabel.
  ///
  /// In fr, this message translates to:
  /// **'Cours initial (optionnel)'**
  String get secInitialPriceLabel;

  /// No description provided for @accAccountSingular.
  ///
  /// In fr, this message translates to:
  /// **'Compte'**
  String get accAccountSingular;

  /// No description provided for @accCurrencyTxCount.
  ///
  /// In fr, this message translates to:
  /// **'{currency} • {count} opérations'**
  String accCurrencyTxCount(String currency, int count);

  /// No description provided for @accNewCashAccountTitle.
  ///
  /// In fr, this message translates to:
  /// **'Nouveau compte espèces'**
  String get accNewCashAccountTitle;

  /// No description provided for @accEditAccountTitle.
  ///
  /// In fr, this message translates to:
  /// **'Modifier le compte'**
  String get accEditAccountTitle;

  /// No description provided for @accPortfolioSingular.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuille'**
  String get accPortfolioSingular;

  /// No description provided for @accPortfolioSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'{count} opérations • Compte réf. : {refAccount}'**
  String accPortfolioSubtitle(int count, String refAccount);

  /// No description provided for @accNewPortfolioTitle.
  ///
  /// In fr, this message translates to:
  /// **'Nouveau portefeuille titres'**
  String get accNewPortfolioTitle;

  /// No description provided for @accEditPortfolioTitle.
  ///
  /// In fr, this message translates to:
  /// **'Modifier le portefeuille'**
  String get accEditPortfolioTitle;

  /// No description provided for @accReferenceAccountLabel.
  ///
  /// In fr, this message translates to:
  /// **'Compte espèces de référence'**
  String get accReferenceAccountLabel;

  /// No description provided for @accPlanFab.
  ///
  /// In fr, this message translates to:
  /// **'Plan DCA'**
  String get accPlanFab;

  /// No description provided for @accNoPlans.
  ///
  /// In fr, this message translates to:
  /// **'Aucun plan d\'épargne configuré'**
  String get accNoPlans;

  /// No description provided for @accPlanSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'{security} • Tous les {months} mois • {count} exécutions'**
  String accPlanSubtitle(String security, int months, int count);

  /// No description provided for @accPlanExecutedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Plan « {name} » exécuté au cours actuel.'**
  String accPlanExecutedSnack(String name);

  /// No description provided for @accNewPlanTitle.
  ///
  /// In fr, this message translates to:
  /// **'Nouveau plan d\'épargne'**
  String get accNewPlanTitle;

  /// No description provided for @accEditPlanTitle.
  ///
  /// In fr, this message translates to:
  /// **'Modifier le plan'**
  String get accEditPlanTitle;

  /// No description provided for @accWatchlistSingular.
  ///
  /// In fr, this message translates to:
  /// **'Watchlist'**
  String get accWatchlistSingular;

  /// No description provided for @accNoWatchlists.
  ///
  /// In fr, this message translates to:
  /// **'Aucune watchlist'**
  String get accNoWatchlists;

  /// No description provided for @accWatchlistEmpty.
  ///
  /// In fr, this message translates to:
  /// **'Aucun titre dans cette liste'**
  String get accWatchlistEmpty;

  /// No description provided for @accNewWatchlistTitle.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle Watchlist'**
  String get accNewWatchlistTitle;

  /// No description provided for @divForecast12m.
  ///
  /// In fr, this message translates to:
  /// **'Prévisionnel 12M'**
  String get divForecast12m;

  /// No description provided for @divTrailing12m.
  ///
  /// In fr, this message translates to:
  /// **'12 derniers mois'**
  String get divTrailing12m;

  /// No description provided for @divAvgMonthly.
  ///
  /// In fr, this message translates to:
  /// **'Moy. : {amount}/mois'**
  String divAvgMonthly(String amount);

  /// No description provided for @divYieldOnCostLabel.
  ///
  /// In fr, this message translates to:
  /// **'Yield on Cost (YoC)'**
  String get divYieldOnCostLabel;

  /// No description provided for @divTotalAllTime.
  ///
  /// In fr, this message translates to:
  /// **'Cumul : {amount}'**
  String divTotalAllTime(String amount);

  /// No description provided for @divChartMonthlyTitle.
  ///
  /// In fr, this message translates to:
  /// **'Revenus perçus (12 derniers mois)'**
  String get divChartMonthlyTitle;

  /// No description provided for @divChartYearlyTitle.
  ///
  /// In fr, this message translates to:
  /// **'Revenus annuels'**
  String get divChartYearlyTitle;

  /// No description provided for @divChartForecastTitle.
  ///
  /// In fr, this message translates to:
  /// **'Calendrier prévisionnel (12 prochains mois)'**
  String get divChartForecastTitle;

  /// No description provided for @divViewMonthly.
  ///
  /// In fr, this message translates to:
  /// **'Mois'**
  String get divViewMonthly;

  /// No description provided for @divViewYearly.
  ///
  /// In fr, this message translates to:
  /// **'Années'**
  String get divViewYearly;

  /// No description provided for @divViewForecast.
  ///
  /// In fr, this message translates to:
  /// **'Prévision'**
  String get divViewForecast;

  /// No description provided for @divForecastDisclaimer.
  ///
  /// In fr, this message translates to:
  /// **'Estimation basée sur les versements des 12 derniers mois ajustés au nombre actuel de parts détenues.'**
  String get divForecastDisclaimer;

  /// No description provided for @divNoDataChart.
  ///
  /// In fr, this message translates to:
  /// **'Aucun dividende ou intérêt enregistré'**
  String get divNoDataChart;

  /// No description provided for @divBreakdownSection.
  ///
  /// In fr, this message translates to:
  /// **'Répartition par source & Yield on Cost'**
  String get divBreakdownSection;

  /// No description provided for @divNoIncomeReceived.
  ///
  /// In fr, this message translates to:
  /// **'Aucun revenu perçu.'**
  String get divNoIncomeReceived;

  /// No description provided for @divUnknownSource.
  ///
  /// In fr, this message translates to:
  /// **'Source inconnue'**
  String get divUnknownSource;

  /// No description provided for @divAccountInterest.
  ///
  /// In fr, this message translates to:
  /// **'{name} (Intérêts)'**
  String divAccountInterest(String name);

  /// No description provided for @divYocBadge.
  ///
  /// In fr, this message translates to:
  /// **'YoC {percent} %'**
  String divYocBadge(String percent);

  /// No description provided for @fireProjectionInYears.
  ///
  /// In fr, this message translates to:
  /// **'Projection dans {years} ans'**
  String fireProjectionInYears(int years);

  /// No description provided for @fireCompoundInterestGain.
  ///
  /// In fr, this message translates to:
  /// **'Intérêts : +{amount}'**
  String fireCompoundInterestGain(String amount);

  /// No description provided for @firePassiveIncomeLabel.
  ///
  /// In fr, this message translates to:
  /// **'Revenu passif (4 %)'**
  String get firePassiveIncomeLabel;

  /// No description provided for @firePerMonthShort.
  ///
  /// In fr, this message translates to:
  /// **'{amount}/m'**
  String firePerMonthShort(String amount);

  /// No description provided for @fireReachedInYear.
  ///
  /// In fr, this message translates to:
  /// **'FIRE atteint en {year}'**
  String fireReachedInYear(int year);

  /// No description provided for @fireTargetCapitalSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Cible : {amount}'**
  String fireTargetCapitalSubtitle(String amount);

  /// No description provided for @fireTrajectoriesTitle.
  ///
  /// In fr, this message translates to:
  /// **'Trajectoires (3 scénarios)'**
  String get fireTrajectoriesTitle;

  /// No description provided for @fireLegendOptimistic.
  ///
  /// In fr, this message translates to:
  /// **'Optimiste ({rate} %)'**
  String fireLegendOptimistic(String rate);

  /// No description provided for @fireLegendMedian.
  ///
  /// In fr, this message translates to:
  /// **'Médian ({rate} %)'**
  String fireLegendMedian(String rate);

  /// No description provided for @fireLegendConservative.
  ///
  /// In fr, this message translates to:
  /// **'Prudent ({rate} %)'**
  String fireLegendConservative(String rate);

  /// No description provided for @fireLegendInvested.
  ///
  /// In fr, this message translates to:
  /// **'Versé'**
  String get fireLegendInvested;

  /// No description provided for @fireScenarioConservative.
  ///
  /// In fr, this message translates to:
  /// **'Prudent'**
  String get fireScenarioConservative;

  /// No description provided for @fireScenarioMedian.
  ///
  /// In fr, this message translates to:
  /// **'Médian'**
  String get fireScenarioMedian;

  /// No description provided for @fireScenarioOptimistic.
  ///
  /// In fr, this message translates to:
  /// **'Optimiste'**
  String get fireScenarioOptimistic;

  /// No description provided for @fireParametersTitle.
  ///
  /// In fr, this message translates to:
  /// **'Paramètres de simulation'**
  String get fireParametersTitle;

  /// No description provided for @fireInitialCapitalLabel.
  ///
  /// In fr, this message translates to:
  /// **'Patrimoine de départ'**
  String get fireInitialCapitalLabel;

  /// No description provided for @fireMonthlySavingsLabel.
  ///
  /// In fr, this message translates to:
  /// **'Épargne mensuelle (DCA)'**
  String get fireMonthlySavingsLabel;

  /// No description provided for @fireAmountPerMonth.
  ///
  /// In fr, this message translates to:
  /// **'{amount}/mois'**
  String fireAmountPerMonth(String amount);

  /// No description provided for @fireExpectedReturnLabel.
  ///
  /// In fr, this message translates to:
  /// **'Rendement annuel espéré'**
  String get fireExpectedReturnLabel;

  /// No description provided for @firePercentPerYear.
  ///
  /// In fr, this message translates to:
  /// **'{rate} % / an'**
  String firePercentPerYear(String rate);

  /// No description provided for @fireHorizonLabel.
  ///
  /// In fr, this message translates to:
  /// **'Horizon de placement'**
  String get fireHorizonLabel;

  /// No description provided for @fireYearsValue.
  ///
  /// In fr, this message translates to:
  /// **'{years} ans'**
  String fireYearsValue(int years);

  /// No description provided for @fireTargetMonthlyIncomeLabel.
  ///
  /// In fr, this message translates to:
  /// **'Objectif FIRE (revenu passif / mois)'**
  String get fireTargetMonthlyIncomeLabel;

  /// No description provided for @fireTargetLineLabel.
  ///
  /// In fr, this message translates to:
  /// **'Cible FIRE'**
  String get fireTargetLineLabel;

  /// No description provided for @fireYearPill.
  ///
  /// In fr, this message translates to:
  /// **'FIRE {year}'**
  String fireYearPill(int year);

  /// No description provided for @fireBeyondHorizon.
  ///
  /// In fr, this message translates to:
  /// **'Hors horizon'**
  String get fireBeyondHorizon;

  /// No description provided for @fireInflationLabel.
  ///
  /// In fr, this message translates to:
  /// **'Inflation annuelle'**
  String get fireInflationLabel;

  /// No description provided for @fireWithdrawalTaxLabel.
  ///
  /// In fr, this message translates to:
  /// **'Fiscalité des retraits'**
  String get fireWithdrawalTaxLabel;

  /// No description provided for @riskSharpeRatio.
  ///
  /// In fr, this message translates to:
  /// **'Ratio de Sharpe'**
  String get riskSharpeRatio;

  /// No description provided for @riskFreeRateSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Taux sans risque : 3 %'**
  String get riskFreeRateSubtitle;

  /// No description provided for @riskSortinoRatio.
  ///
  /// In fr, this message translates to:
  /// **'Ratio de Sortino'**
  String get riskSortinoRatio;

  /// No description provided for @riskDownsideOnlySubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Risque baissier seul'**
  String get riskDownsideOnlySubtitle;

  /// No description provided for @riskCurrencyExposureTitle.
  ///
  /// In fr, this message translates to:
  /// **'Exposition par devise'**
  String get riskCurrencyExposureTitle;

  /// No description provided for @riskCorrelationTitle.
  ///
  /// In fr, this message translates to:
  /// **'Corrélation entre principaux actifs (1A)'**
  String get riskCorrelationTitle;

  /// No description provided for @riskCorrelationMinSecurities.
  ///
  /// In fr, this message translates to:
  /// **'Au moins 2 titres avec historique requis.'**
  String get riskCorrelationMinSecurities;

  /// No description provided for @riskCumulativeFeesTaxesTitle.
  ///
  /// In fr, this message translates to:
  /// **'Frais & Impôts cumulés'**
  String get riskCumulativeFeesTaxesTitle;

  /// No description provided for @riskTotalFees.
  ///
  /// In fr, this message translates to:
  /// **'Total Frais'**
  String get riskTotalFees;

  /// No description provided for @riskTotalTaxes.
  ///
  /// In fr, this message translates to:
  /// **'Total Impôts'**
  String get riskTotalTaxes;

  /// No description provided for @riskNoFeesOrTaxes.
  ///
  /// In fr, this message translates to:
  /// **'Aucun frais ou impôt enregistré.'**
  String get riskNoFeesOrTaxes;

  /// No description provided for @riskYearlyFeesTaxesRow.
  ///
  /// In fr, this message translates to:
  /// **'Frais : {fees}  •  Impôts : {taxes}'**
  String riskYearlyFeesTaxesRow(String fees, String taxes);

  /// No description provided for @alertNotifTitle.
  ///
  /// In fr, this message translates to:
  /// **'Alerte cours : {name}'**
  String alertNotifTitle(String name);

  /// No description provided for @alertNotifBody.
  ///
  /// In fr, this message translates to:
  /// **'Cours actuel {current} ({operator} {target})'**
  String alertNotifBody(String current, String operator, String target);

  /// No description provided for @alertCheckNowTooltip.
  ///
  /// In fr, this message translates to:
  /// **'Vérifier les alertes maintenant'**
  String get alertCheckNowTooltip;

  /// No description provided for @alertTriggeredCount.
  ///
  /// In fr, this message translates to:
  /// **'{count} alerte(s) déclenchée(s) !'**
  String alertTriggeredCount(int count);

  /// No description provided for @alertNoneTriggered.
  ///
  /// In fr, this message translates to:
  /// **'Aucune alerte déclenchée pour le moment.'**
  String get alertNoneTriggered;

  /// No description provided for @alertNewFab.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle alerte'**
  String get alertNewFab;

  /// No description provided for @alertPriceAlertsSection.
  ///
  /// In fr, this message translates to:
  /// **'Alertes de cours ({count})'**
  String alertPriceAlertsSection(int count);

  /// No description provided for @alertEmptyPriceAlerts.
  ///
  /// In fr, this message translates to:
  /// **'Créez une alerte de prix cible (à la hausse ou à la baisse) sur n\'importe quel titre. Vérification 100 % locale sans serveur tiers.'**
  String get alertEmptyPriceAlerts;

  /// No description provided for @alertDeletedSecurity.
  ///
  /// In fr, this message translates to:
  /// **'Titre supprimé'**
  String get alertDeletedSecurity;

  /// No description provided for @alertTargetCurrentRow.
  ///
  /// In fr, this message translates to:
  /// **'Cible : {operator} {target} • Actuel : {current}'**
  String alertTargetCurrentRow(String operator, String target, String current);

  /// No description provided for @alertTriggeredChip.
  ///
  /// In fr, this message translates to:
  /// **'Atteint'**
  String get alertTriggeredChip;

  /// No description provided for @alertDcaRemindersSection.
  ///
  /// In fr, this message translates to:
  /// **'Rappels Plans DCA ({count})'**
  String alertDcaRemindersSection(int count);

  /// No description provided for @alertNoSavingsPlans.
  ///
  /// In fr, this message translates to:
  /// **'Aucun plan d\'épargne programmé.'**
  String get alertNoSavingsPlans;

  /// No description provided for @alertNextDcaDue.
  ///
  /// In fr, this message translates to:
  /// **'{security} • Prochaine échéance : {date}'**
  String alertNextDcaDue(String security, String date);

  /// No description provided for @alertPlanExecutedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Plan « {name} » exécuté.'**
  String alertPlanExecutedSnack(String name);

  /// No description provided for @alertCreateDialogTitle.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle alerte de cours'**
  String get alertCreateDialogTitle;

  /// No description provided for @alertTriggerAbove.
  ///
  /// In fr, this message translates to:
  /// **'Hausse (≥)'**
  String get alertTriggerAbove;

  /// No description provided for @alertTriggerBelow.
  ///
  /// In fr, this message translates to:
  /// **'Baisse (≤)'**
  String get alertTriggerBelow;

  /// No description provided for @alertTargetPriceLabel.
  ///
  /// In fr, this message translates to:
  /// **'Cours cible'**
  String get alertTargetPriceLabel;

  /// No description provided for @taxoNewTaxonomy.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle taxonomie'**
  String get taxoNewTaxonomy;

  /// No description provided for @taxoCreateTaxonomyButton.
  ///
  /// In fr, this message translates to:
  /// **'Créer une taxonomie'**
  String get taxoCreateTaxonomyButton;

  /// No description provided for @taxoUnassigned.
  ///
  /// In fr, this message translates to:
  /// **'Non classé : {amount}'**
  String taxoUnassigned(String amount);

  /// No description provided for @taxoRebalanceSectionTitle.
  ///
  /// In fr, this message translates to:
  /// **'Rééquilibrage (Réel vs Cible)'**
  String get taxoRebalanceSectionTitle;

  /// No description provided for @taxoAddCategoryButton.
  ///
  /// In fr, this message translates to:
  /// **'Catégorie'**
  String get taxoAddCategoryButton;

  /// No description provided for @taxoActualWeight.
  ///
  /// In fr, this message translates to:
  /// **'Réel : {percent} %'**
  String taxoActualWeight(String percent);

  /// No description provided for @taxoTargetWeight.
  ///
  /// In fr, this message translates to:
  /// **'Cible : {percent} %'**
  String taxoTargetWeight(String percent);

  /// No description provided for @taxoActionBuyAmount.
  ///
  /// In fr, this message translates to:
  /// **'Acheter {amount}'**
  String taxoActionBuyAmount(String amount);

  /// No description provided for @taxoActionSellAmount.
  ///
  /// In fr, this message translates to:
  /// **'Vendre {amount}'**
  String taxoActionSellAmount(String amount);

  /// No description provided for @taxoNameHintLabel.
  ///
  /// In fr, this message translates to:
  /// **'Nom (ex: Secteurs, Devises)'**
  String get taxoNameHintLabel;

  /// No description provided for @taxoNewCategoryTitle.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle catégorie'**
  String get taxoNewCategoryTitle;

  /// No description provided for @taxoCategoryNameLabel.
  ///
  /// In fr, this message translates to:
  /// **'Nom de la catégorie'**
  String get taxoCategoryNameLabel;

  /// No description provided for @taxoTargetWeightLabel.
  ///
  /// In fr, this message translates to:
  /// **'Poids cible (%)'**
  String get taxoTargetWeightLabel;

  /// No description provided for @taxoTargetAllocationLabel.
  ///
  /// In fr, this message translates to:
  /// **'Allocation cible (%)'**
  String get taxoTargetAllocationLabel;

  /// No description provided for @taxoApplyPercentButton.
  ///
  /// In fr, this message translates to:
  /// **'Valider %'**
  String get taxoApplyPercentButton;

  /// No description provided for @taxoAssignedSecurities.
  ///
  /// In fr, this message translates to:
  /// **'Titres assignés'**
  String get taxoAssignedSecurities;

  /// No description provided for @taxoAssignedAccounts.
  ///
  /// In fr, this message translates to:
  /// **'Comptes espèces assignés'**
  String get taxoAssignedAccounts;

  /// No description provided for @taxoBuyOnlyTitle.
  ///
  /// In fr, this message translates to:
  /// **'Rééquilibrage sans vendre (DCA / PEA)'**
  String get taxoBuyOnlyTitle;

  /// No description provided for @taxoBuyOnlyDescription.
  ///
  /// In fr, this message translates to:
  /// **'Indiquez un nouvel apport : l\'app calcule combien acheter sur chaque poche sans rien vendre.'**
  String get taxoBuyOnlyDescription;

  /// No description provided for @taxoAmountToInvestLabel.
  ///
  /// In fr, this message translates to:
  /// **'Montant à investir ({currency})'**
  String taxoAmountToInvestLabel(String currency);

  /// No description provided for @taxoWeightTransition.
  ///
  /// In fr, this message translates to:
  /// **'{current} % → {post} % (cible {target} %)'**
  String taxoWeightTransition(String current, String post, String target);

  /// No description provided for @setInstalledVersion.
  ///
  /// In fr, this message translates to:
  /// **'Version installée : v{version}'**
  String setInstalledVersion(String version);

  /// No description provided for @setCheckLatestReleaseHint.
  ///
  /// In fr, this message translates to:
  /// **'Vérifiez la dernière release sur GitHub'**
  String get setCheckLatestReleaseHint;

  /// No description provided for @setNewVersionAvailable.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle version disponible : {tag}'**
  String setNewVersionAvailable(String tag);

  /// No description provided for @setAppUpToDate.
  ///
  /// In fr, this message translates to:
  /// **'Votre application est à jour ({tag})'**
  String setAppUpToDate(String tag);

  /// No description provided for @setInstallTag.
  ///
  /// In fr, this message translates to:
  /// **'Installer {tag}'**
  String setInstallTag(String tag);

  /// No description provided for @setEncryptionSectionTitle.
  ///
  /// In fr, this message translates to:
  /// **'Chiffrement AES-256 & Format .portfolio'**
  String get setEncryptionSectionTitle;

  /// No description provided for @setEncryptedProtobufTitle.
  ///
  /// In fr, this message translates to:
  /// **'Chiffré en AES-256 + Protobuf'**
  String get setEncryptedProtobufTitle;

  /// No description provided for @setEncryptedXmlTitle.
  ///
  /// In fr, this message translates to:
  /// **'Chiffré en AES-256 (XML)'**
  String get setEncryptedXmlTitle;

  /// No description provided for @setUnencryptedFormatTitle.
  ///
  /// In fr, this message translates to:
  /// **'Non chiffré ({format})'**
  String setUnencryptedFormatTitle(String format);

  /// No description provided for @setEncryptedProtobufSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Format binaire moderne chiffré AES-256 (rapide, compact, compatible PC)'**
  String get setEncryptedProtobufSubtitle;

  /// No description provided for @setEncryptedXmlSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Format XML chiffré AES-256 (compatible Portfolio Performance PC)'**
  String get setEncryptedXmlSubtitle;

  /// No description provided for @setUnencryptedSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Non chiffré — activez AES-256 + Protobuf avant de synchroniser sur le cloud'**
  String get setUnencryptedSubtitle;

  /// No description provided for @setAesProtobufActive.
  ///
  /// In fr, this message translates to:
  /// **'AES-256 + Protobuf (actif)'**
  String get setAesProtobufActive;

  /// No description provided for @setEncryptAesProtobuf.
  ///
  /// In fr, this message translates to:
  /// **'Chiffrer AES-256 + Protobuf'**
  String get setEncryptAesProtobuf;

  /// No description provided for @setAesXmlActive.
  ///
  /// In fr, this message translates to:
  /// **'AES-256 XML (actif)'**
  String get setAesXmlActive;

  /// No description provided for @setEncryptAesXml.
  ///
  /// In fr, this message translates to:
  /// **'Chiffrer AES-256 (XML)'**
  String get setEncryptAesXml;

  /// No description provided for @setBiometricRemoveEncryptionReason.
  ///
  /// In fr, this message translates to:
  /// **'Confirmez votre identité pour retirer le chiffrement AES-256'**
  String get setBiometricRemoveEncryptionReason;

  /// No description provided for @setVerificationCancelledEncryptionKept.
  ///
  /// In fr, this message translates to:
  /// **'Vérification annulée : chiffrement conservé.'**
  String get setVerificationCancelledEncryptionKept;

  /// No description provided for @setConfirmCurrentAesPasswordTitle.
  ///
  /// In fr, this message translates to:
  /// **'Confirmer le mot de passe AES-256 actuel'**
  String get setConfirmCurrentAesPasswordTitle;

  /// No description provided for @setWrongPasswordEncryptionKept.
  ///
  /// In fr, this message translates to:
  /// **'Mot de passe incorrect : chiffrement conservé.'**
  String get setWrongPasswordEncryptionKept;

  /// No description provided for @setConvertedToZipSnack.
  ///
  /// In fr, this message translates to:
  /// **'Fichier repassé en ZIP XML standard.'**
  String get setConvertedToZipSnack;

  /// No description provided for @setConvertedToProtobufSnack.
  ///
  /// In fr, this message translates to:
  /// **'Fichier repassé en Protobuf (PPPBV1) standard.'**
  String get setConvertedToProtobufSnack;

  /// No description provided for @setDecryptToZipButton.
  ///
  /// In fr, this message translates to:
  /// **'Déchiffrer (ZIP standard)'**
  String get setDecryptToZipButton;

  /// No description provided for @setDecryptToProtobufButton.
  ///
  /// In fr, this message translates to:
  /// **'Déchiffrer (Protobuf standard)'**
  String get setDecryptToProtobufButton;

  /// No description provided for @setDriveConnectedAs.
  ///
  /// In fr, this message translates to:
  /// **'Connecté : {email}'**
  String setDriveConnectedAs(String email);

  /// No description provided for @setDriveNotConnected.
  ///
  /// In fr, this message translates to:
  /// **'Non connecté à Google Drive'**
  String get setDriveNotConnected;

  /// No description provided for @setDriveLinkedSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Fichier lié à Google Drive'**
  String get setDriveLinkedSubtitle;

  /// No description provided for @setLocalPortfolioOnly.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuille local uniquement'**
  String get setLocalPortfolioOnly;

  /// No description provided for @setSignInButton.
  ///
  /// In fr, this message translates to:
  /// **'Se connecter'**
  String get setSignInButton;

  /// No description provided for @setSyncButton.
  ///
  /// In fr, this message translates to:
  /// **'Synchroniser'**
  String get setSyncButton;

  /// No description provided for @setOpenFromDriveButton.
  ///
  /// In fr, this message translates to:
  /// **'Ouvrir depuis Drive'**
  String get setOpenFromDriveButton;

  /// No description provided for @setSignOutButton.
  ///
  /// In fr, this message translates to:
  /// **'Déconnecter'**
  String get setSignOutButton;

  /// No description provided for @setAutoSyncDriveTitle.
  ///
  /// In fr, this message translates to:
  /// **'Auto-synchro au lancement'**
  String get setAutoSyncDriveTitle;

  /// No description provided for @setAutoSyncDriveSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Vérifie automatiquement si le fichier Drive (PC) a changé à l\'ouverture'**
  String get setAutoSyncDriveSubtitle;

  /// No description provided for @setWebDavSectionTitle.
  ///
  /// In fr, this message translates to:
  /// **'Synchronisation WebDAV / Nextcloud'**
  String get setWebDavSectionTitle;

  /// No description provided for @setWebDavServerLabel.
  ///
  /// In fr, this message translates to:
  /// **'Serveur : {url}'**
  String setWebDavServerLabel(String url);

  /// No description provided for @setWebDavNotConfigured.
  ///
  /// In fr, this message translates to:
  /// **'Non configuré (Nextcloud, kDrive, NAS...)'**
  String get setWebDavNotConfigured;

  /// No description provided for @setWebDavHttpsHint.
  ///
  /// In fr, this message translates to:
  /// **'HTTPS obligatoire • Identifiants stockés dans le Keystore matériel.'**
  String get setWebDavHttpsHint;

  /// No description provided for @setConfigureWebDavButton.
  ///
  /// In fr, this message translates to:
  /// **'Configurer WebDAV'**
  String get setConfigureWebDavButton;

  /// No description provided for @setEditServerButton.
  ///
  /// In fr, this message translates to:
  /// **'Modifier serveur'**
  String get setEditServerButton;

  /// No description provided for @setWebDavUploadButton.
  ///
  /// In fr, this message translates to:
  /// **'Envoyer'**
  String get setWebDavUploadButton;

  /// No description provided for @setWebDavBrowseButton.
  ///
  /// In fr, this message translates to:
  /// **'Parcourir'**
  String get setWebDavBrowseButton;

  /// No description provided for @setPortfolioFilesSection.
  ///
  /// In fr, this message translates to:
  /// **'Fichiers .portfolio ({count})'**
  String setPortfolioFilesSection(int count);

  /// No description provided for @setNewButton.
  ///
  /// In fr, this message translates to:
  /// **'Nouveau'**
  String get setNewButton;

  /// No description provided for @setBadgeSafInPlace.
  ///
  /// In fr, this message translates to:
  /// **'SAF (In-Place)'**
  String get setBadgeSafInPlace;

  /// No description provided for @setImportPortfolioShort.
  ///
  /// In fr, this message translates to:
  /// **'Importer .portfolio'**
  String get setImportPortfolioShort;

  /// No description provided for @setExportShareShort.
  ///
  /// In fr, this message translates to:
  /// **'Exporter / Partager'**
  String get setExportShareShort;

  /// No description provided for @setOpenViaSafLongButton.
  ///
  /// In fr, this message translates to:
  /// **'Ouvrir via Android SAF (Syncthing / Nextcloud / Drive sans OAuth)'**
  String get setOpenViaSafLongButton;

  /// No description provided for @setGenerateDemoPortfolio.
  ///
  /// In fr, this message translates to:
  /// **'Générer un portefeuille de démonstration'**
  String get setGenerateDemoPortfolio;

  /// No description provided for @setLocalSnapshotsSection.
  ///
  /// In fr, this message translates to:
  /// **'Snapshots locaux ({count}/5)'**
  String setLocalSnapshotsSection(int count);

  /// No description provided for @setLocalSnapshotCreatedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Snapshot local créé.'**
  String get setLocalSnapshotCreatedSnack;

  /// No description provided for @setBackupSnapshotButton.
  ///
  /// In fr, this message translates to:
  /// **'Sauvegarder'**
  String get setBackupSnapshotButton;

  /// No description provided for @setSnapshotsEmptyInfo.
  ///
  /// In fr, this message translates to:
  /// **'Les 5 dernières versions de votre fichier .portfolio sont archivées automatiquement avant chaque modification.'**
  String get setSnapshotsEmptyInfo;

  /// No description provided for @setSnapshotDateTimeAt.
  ///
  /// In fr, this message translates to:
  /// **'{date} à {time}'**
  String setSnapshotDateTimeAt(String date, String time);

  /// No description provided for @setSnapshotItemTitle.
  ///
  /// In fr, this message translates to:
  /// **'Snapshot du {label}'**
  String setSnapshotItemTitle(String label);

  /// No description provided for @setFileSizeKb.
  ///
  /// In fr, this message translates to:
  /// **'{kb} Ko'**
  String setFileSizeKb(String kb);

  /// No description provided for @setSecurityAppearanceSection.
  ///
  /// In fr, this message translates to:
  /// **'Sécurité, Apparence & Langue'**
  String get setSecurityAppearanceSection;

  /// No description provided for @setFingerprintLockTitle.
  ///
  /// In fr, this message translates to:
  /// **'Verrouillage par empreinte digitale'**
  String get setFingerprintLockTitle;

  /// No description provided for @setFingerprintLockSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Demande votre empreinte à l\'ouverture et au retour en premier plan'**
  String get setFingerprintLockSubtitle;

  /// No description provided for @setStrictBiometricTitle.
  ///
  /// In fr, this message translates to:
  /// **'Biométrie stricte uniquement'**
  String get setStrictBiometricTitle;

  /// No description provided for @setStrictBiometricSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Refuse le repli vers le code PIN de l\'appareil'**
  String get setStrictBiometricSubtitle;

  /// No description provided for @setAutoLockInactivityLabel.
  ///
  /// In fr, this message translates to:
  /// **'Verrouillage auto (inactivité)'**
  String get setAutoLockInactivityLabel;

  /// No description provided for @setInactivityNever.
  ///
  /// In fr, this message translates to:
  /// **'Jamais'**
  String get setInactivityNever;

  /// No description provided for @setInactivityMinutes.
  ///
  /// In fr, this message translates to:
  /// **'{minutes} min'**
  String setInactivityMinutes(int minutes);

  /// No description provided for @setBlockScreenshotsTitle.
  ///
  /// In fr, this message translates to:
  /// **'Bloquer captures & aperçu récent'**
  String get setBlockScreenshotsTitle;

  /// No description provided for @setBlockScreenshotsSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Active Android FLAG_SECURE et le voile d\'arrière-plan'**
  String get setBlockScreenshotsSubtitle;

  /// No description provided for @setIosPrivacyShieldTitle.
  ///
  /// In fr, this message translates to:
  /// **'Voile d\'aperçu & enregistrement d\'écran'**
  String get setIosPrivacyShieldTitle;

  /// No description provided for @setIosPrivacyShieldSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Masque les soldes dans l\'aperçu récent et l\'enregistrement/AirPlay (iOS ne bloque pas les captures fixes)'**
  String get setIosPrivacyShieldSubtitle;

  /// No description provided for @setDiscreetModeSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Masque les montants (les % restent visibles)'**
  String get setDiscreetModeSubtitle;

  /// No description provided for @setDiscreetOnLaunchTitle.
  ///
  /// In fr, this message translates to:
  /// **'Mode discret au démarrage'**
  String get setDiscreetOnLaunchTitle;

  /// No description provided for @setDiscreetOnLaunchSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Démarre toujours l\'application avec les montants masqués'**
  String get setDiscreetOnLaunchSubtitle;

  /// No description provided for @setShakeToToggleTitle.
  ///
  /// In fr, this message translates to:
  /// **'Secouer pour masquer / afficher'**
  String get setShakeToToggleTitle;

  /// No description provided for @setShakeToToggleSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Secouez le téléphone pour basculer le mode discret'**
  String get setShakeToToggleSubtitle;

  /// No description provided for @setWidgetDiscreetTitle.
  ///
  /// In fr, this message translates to:
  /// **'Widget Android discret (% uniquement)'**
  String get setWidgetDiscreetTitle;

  /// No description provided for @setWidgetDiscreetSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Affiche la courbe sparkline et le % sans le montant'**
  String get setWidgetDiscreetSubtitle;

  /// No description provided for @setThemeLabel.
  ///
  /// In fr, this message translates to:
  /// **'Thème'**
  String get setThemeLabel;

  /// No description provided for @setLanguageAuto.
  ///
  /// In fr, this message translates to:
  /// **'Auto'**
  String get setLanguageAuto;

  /// No description provided for @setDiagDialogTitle.
  ///
  /// In fr, this message translates to:
  /// **'Journal diagnostic (anonymisé)'**
  String get setDiagDialogTitle;

  /// No description provided for @setDiagClearedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Journal effacé.'**
  String get setDiagClearedSnack;

  /// No description provided for @setDiagCopiedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Journal copié dans le presse-papiers.'**
  String get setDiagCopiedSnack;

  /// No description provided for @setFormatPlainXml.
  ///
  /// In fr, this message translates to:
  /// **'XML clair'**
  String get setFormatPlainXml;

  /// No description provided for @setEncryptProtobufDialogTitle.
  ///
  /// In fr, this message translates to:
  /// **'Chiffrer en AES-256 + Protobuf'**
  String get setEncryptProtobufDialogTitle;

  /// No description provided for @setEncryptXmlDialogTitle.
  ///
  /// In fr, this message translates to:
  /// **'Chiffrer le fichier en AES-256'**
  String get setEncryptXmlDialogTitle;

  /// No description provided for @setEncryptedKeystoreSnack.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuille chiffré en AES-256 et mot de passe protégé dans le Keystore.'**
  String get setEncryptedKeystoreSnack;

  /// No description provided for @setPasswordLabel.
  ///
  /// In fr, this message translates to:
  /// **'Mot de passe'**
  String get setPasswordLabel;

  /// No description provided for @setConfirmPasswordLabel.
  ///
  /// In fr, this message translates to:
  /// **'Confirmer le mot de passe'**
  String get setConfirmPasswordLabel;

  /// No description provided for @setPasswordMinLengthError.
  ///
  /// In fr, this message translates to:
  /// **'Minimum 4 caractères.'**
  String get setPasswordMinLengthError;

  /// No description provided for @setPasswordMismatchError.
  ///
  /// In fr, this message translates to:
  /// **'Les mots de passe ne correspondent pas.'**
  String get setPasswordMismatchError;

  /// No description provided for @setWebDavDialogTitle.
  ///
  /// In fr, this message translates to:
  /// **'Serveur WebDAV (HTTPS)'**
  String get setWebDavDialogTitle;

  /// No description provided for @setWebDavUrlLabel.
  ///
  /// In fr, this message translates to:
  /// **'URL dossier WebDAV (https://...)'**
  String get setWebDavUrlLabel;

  /// No description provided for @setWebDavUrlHint.
  ///
  /// In fr, this message translates to:
  /// **'https://cloud.exemple.fr/remote.php/dav/files/user/Portfolio/'**
  String get setWebDavUrlHint;

  /// No description provided for @setWebDavUserLabel.
  ///
  /// In fr, this message translates to:
  /// **'Utilisateur'**
  String get setWebDavUserLabel;

  /// No description provided for @setWebDavPasswordLabel.
  ///
  /// In fr, this message translates to:
  /// **'Mot de passe / App Password'**
  String get setWebDavPasswordLabel;

  /// No description provided for @setWebDavHttpsRequiredSnack.
  ///
  /// In fr, this message translates to:
  /// **'Sécurité : seule une URL HTTPS chiffrée est acceptée.'**
  String get setWebDavHttpsRequiredSnack;

  /// No description provided for @setWebDavSavedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Serveur WebDAV enregistré dans le coffre sécurisé.'**
  String get setWebDavSavedSnack;

  /// No description provided for @setRestoreSnapshotTitle.
  ///
  /// In fr, this message translates to:
  /// **'Restaurer ce snapshot ?'**
  String get setRestoreSnapshotTitle;

  /// No description provided for @setRestoreSnapshotBody.
  ///
  /// In fr, this message translates to:
  /// **'Votre portefeuille actuel sera sauvegardé automatiquement avant de restaurer la version du {label}.'**
  String setRestoreSnapshotBody(String label);

  /// No description provided for @setSnapshotRestoredSnack.
  ///
  /// In fr, this message translates to:
  /// **'Snapshot du {label} restauré avec succès.'**
  String setSnapshotRestoredSnack(String label);

  /// No description provided for @setSnapshotRestoreErrorSnack.
  ///
  /// In fr, this message translates to:
  /// **'Impossible de restaurer : {error}'**
  String setSnapshotRestoreErrorSnack(String error);

  /// No description provided for @setWebDavUploadSuccessSnack.
  ///
  /// In fr, this message translates to:
  /// **'Envoyé avec succès sur WebDAV ({fileName}).'**
  String setWebDavUploadSuccessSnack(String fileName);

  /// No description provided for @setWebDavConflictTitle.
  ///
  /// In fr, this message translates to:
  /// **'Conflit WebDAV (HTTP 412)'**
  String get setWebDavConflictTitle;

  /// No description provided for @setWebDavConflictBody.
  ///
  /// In fr, this message translates to:
  /// **'{message}\n\nSouhaitez-vous recharger la version distante ou forcer l\'envoi mobile ?'**
  String setWebDavConflictBody(String message);

  /// No description provided for @setWebDavReloadRemoteButton.
  ///
  /// In fr, this message translates to:
  /// **'Recharger WebDAV'**
  String get setWebDavReloadRemoteButton;

  /// No description provided for @setWebDavForceUploadButton.
  ///
  /// In fr, this message translates to:
  /// **'Forcer l\'envoi'**
  String get setWebDavForceUploadButton;

  /// No description provided for @setWebDavEncryptedTitle.
  ///
  /// In fr, this message translates to:
  /// **'Fichier WebDAV chiffré'**
  String get setWebDavEncryptedTitle;

  /// No description provided for @setWebDavReloadedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Version WebDAV rechargée sur ce portefeuille.'**
  String get setWebDavReloadedSnack;

  /// No description provided for @setWebDavReloadErrorSnack.
  ///
  /// In fr, this message translates to:
  /// **'Erreur rechargement WebDAV : {error}'**
  String setWebDavReloadErrorSnack(String error);

  /// No description provided for @setWebDavErrorSnack.
  ///
  /// In fr, this message translates to:
  /// **'Erreur WebDAV : {error}'**
  String setWebDavErrorSnack(String error);

  /// No description provided for @setWebDavNoFilesSnack.
  ///
  /// In fr, this message translates to:
  /// **'Aucun fichier .portfolio trouvé dans ce dossier WebDAV.'**
  String get setWebDavNoFilesSnack;

  /// No description provided for @setBiometricDisableReason.
  ///
  /// In fr, this message translates to:
  /// **'Confirmez votre identité pour désactiver le verrouillage biométrique'**
  String get setBiometricDisableReason;

  /// No description provided for @setBiometricDisableCancelledSnack.
  ///
  /// In fr, this message translates to:
  /// **'Vérification annulée : le verrouillage reste actif.'**
  String get setBiometricDisableCancelledSnack;

  /// No description provided for @setBiometricDisabledSnack.
  ///
  /// In fr, this message translates to:
  /// **'Verrouillage biométrique désactivé.'**
  String get setBiometricDisabledSnack;

  /// No description provided for @setBiometricPlatformOnlySnack.
  ///
  /// In fr, this message translates to:
  /// **'Le verrouillage par empreinte est disponible sur Android et iOS.'**
  String get setBiometricPlatformOnlySnack;

  /// No description provided for @setBiometricNotConfiguredSnack.
  ///
  /// In fr, this message translates to:
  /// **'Aucune empreinte ou sécurité biométrique configurée sur cet appareil.'**
  String get setBiometricNotConfiguredSnack;

  /// No description provided for @setBiometricEnableReason.
  ///
  /// In fr, this message translates to:
  /// **'Confirmez votre empreinte digitale pour activer le verrouillage'**
  String get setBiometricEnableReason;

  /// No description provided for @setBiometricEnabledSnack.
  ///
  /// In fr, this message translates to:
  /// **'Verrouillage par empreinte activé.'**
  String get setBiometricEnabledSnack;

  /// No description provided for @setBiometricEnableCancelledSnack.
  ///
  /// In fr, this message translates to:
  /// **'Vérification annulée : le verrouillage n\'a pas été activé.'**
  String get setBiometricEnableCancelledSnack;

  /// No description provided for @setDrivePlatformOnlySnack.
  ///
  /// In fr, this message translates to:
  /// **'Google Sign-In natif est disponible sur Android & iOS. Sur Linux, utilisez WebDAV ou Importer/Exporter.'**
  String get setDrivePlatformOnlySnack;

  /// No description provided for @setDriveConnectedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Connecté à Google Drive ({email})'**
  String setDriveConnectedSnack(String email);

  /// No description provided for @setDriveSignInCancelledSnack.
  ///
  /// In fr, this message translates to:
  /// **'Connexion annulée ou Client ID Google Cloud non encore configuré (voir docs/GOOGLE_DRIVE_SETUP.md).'**
  String get setDriveSignInCancelledSnack;

  /// No description provided for @setDriveNoFilesSnack.
  ///
  /// In fr, this message translates to:
  /// **'Aucun fichier .portfolio ou .xml trouvé sur Google Drive.'**
  String get setDriveNoFilesSnack;

  /// No description provided for @setModifiedAtLabel.
  ///
  /// In fr, this message translates to:
  /// **'Modifié : {date}'**
  String setModifiedAtLabel(String date);

  /// No description provided for @setDriveErrorSnack.
  ///
  /// In fr, this message translates to:
  /// **'Erreur Google Drive : {error}'**
  String setDriveErrorSnack(String error);

  /// No description provided for @setSyncConflictTitle.
  ///
  /// In fr, this message translates to:
  /// **'Conflit de synchronisation'**
  String get setSyncConflictTitle;

  /// No description provided for @setSyncConflictBody.
  ///
  /// In fr, this message translates to:
  /// **'{message}\n\nChoisissez comment résoudre ce conflit sans perdre de données :'**
  String setSyncConflictBody(String message);

  /// No description provided for @setSyncConflictSaveCopyButton.
  ///
  /// In fr, this message translates to:
  /// **'Enregistrer en copie Drive'**
  String get setSyncConflictSaveCopyButton;

  /// No description provided for @setSyncConflictKeepPcButton.
  ///
  /// In fr, this message translates to:
  /// **'Garder version PC (Drive)'**
  String get setSyncConflictKeepPcButton;

  /// No description provided for @setDriveBackupCopyUploadedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Copie de sauvegarde envoyée sur Google Drive.'**
  String get setDriveBackupCopyUploadedSnack;

  /// No description provided for @setImportReadErrorSnack.
  ///
  /// In fr, this message translates to:
  /// **'Impossible de lire le fichier sélectionné.'**
  String get setImportReadErrorSnack;

  /// No description provided for @setEncryptedPortfolioTitle.
  ///
  /// In fr, this message translates to:
  /// **'Fichier .portfolio chiffré'**
  String get setEncryptedPortfolioTitle;

  /// No description provided for @setPortfolioSafLinkedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuille « {name} » lié en direct via Android SAF !'**
  String setPortfolioSafLinkedSnack(String name);

  /// No description provided for @setPortfolioImportedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuille « {name} » importé avec succès.'**
  String setPortfolioImportedSnack(String name);

  /// No description provided for @setImportFailedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Échec import : {error}'**
  String setImportFailedSnack(String error);

  /// No description provided for @setRenamePortfolioTitle.
  ///
  /// In fr, this message translates to:
  /// **'Renommer le fichier .portfolio'**
  String get setRenamePortfolioTitle;

  /// No description provided for @setNewNameLabel.
  ///
  /// In fr, this message translates to:
  /// **'Nouveau nom'**
  String get setNewNameLabel;

  /// No description provided for @setNewNameHint.
  ///
  /// In fr, this message translates to:
  /// **'ex: Mon Portefeuille'**
  String get setNewNameHint;

  /// No description provided for @setRenamedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Renommé en « {name} ».'**
  String setRenamedSnack(String name);

  /// No description provided for @setNewPortfolioDialogTitle.
  ///
  /// In fr, this message translates to:
  /// **'Nouveau fichier .portfolio'**
  String get setNewPortfolioDialogTitle;

  /// No description provided for @setBaseCurrencyLabel.
  ///
  /// In fr, this message translates to:
  /// **'Devise de base'**
  String get setBaseCurrencyLabel;

  /// No description provided for @setUpdateAvailableSnack.
  ///
  /// In fr, this message translates to:
  /// **'Nouvelle version disponible : {tag} !'**
  String setUpdateAvailableSnack(String tag);

  /// No description provided for @setAlreadyUpToDateSnack.
  ///
  /// In fr, this message translates to:
  /// **'Déjà à jour (v{version}).'**
  String setAlreadyUpToDateSnack(String version);

  /// No description provided for @setUpdateCheckErrorSnack.
  ///
  /// In fr, this message translates to:
  /// **'Erreur vérification mise à jour : {error}'**
  String setUpdateCheckErrorSnack(String error);

  /// No description provided for @setPreparingDownloadStatus.
  ///
  /// In fr, this message translates to:
  /// **'Préparation du téléchargement...'**
  String get setPreparingDownloadStatus;

  /// No description provided for @ctrlWidgetDiscreetPerf.
  ///
  /// In fr, this message translates to:
  /// **'Mode discret • TTWROR'**
  String get ctrlWidgetDiscreetPerf;

  /// No description provided for @ctrlSaveFailedError.
  ///
  /// In fr, this message translates to:
  /// **'Échec d\'enregistrement : {error}'**
  String ctrlSaveFailedError(String error);

  /// No description provided for @ctrlSafError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur SAF : {error}'**
  String ctrlSafError(String error);

  /// No description provided for @ctrlReplaceError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur remplacement : {error}'**
  String ctrlReplaceError(String error);

  /// No description provided for @ctrlImportError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur d\'import : {error}'**
  String ctrlImportError(String error);

  /// No description provided for @ctrlNoActivePortfolio.
  ///
  /// In fr, this message translates to:
  /// **'Aucun portefeuille actif.'**
  String get ctrlNoActivePortfolio;

  /// No description provided for @ctrlSyncError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur sync : {error}'**
  String ctrlSyncError(String error);

  /// No description provided for @ctrlDrivePcVersionRestored.
  ///
  /// In fr, this message translates to:
  /// **'Version PC (Google Drive) restaurée sur ce portefeuille.'**
  String get ctrlDrivePcVersionRestored;

  /// No description provided for @ctrlDriveError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur Drive : {error}'**
  String ctrlDriveError(String error);

  /// No description provided for @dataSafConflictMessage.
  ///
  /// In fr, this message translates to:
  /// **'Conflit SAF détecté : le fichier lié (Syncthing/Nextcloud/PC) a été modifié depuis son ouverture. Vos modifications locales sont préservées.'**
  String get dataSafConflictMessage;

  /// No description provided for @dataDrivePleaseSignIn.
  ///
  /// In fr, this message translates to:
  /// **'Veuillez vous connecter à Google Drive.'**
  String get dataDrivePleaseSignIn;

  /// No description provided for @dataDriveUploadedFile.
  ///
  /// In fr, this message translates to:
  /// **'Fichier envoyé sur Google Drive ({name}).'**
  String dataDriveUploadedFile(String name);

  /// No description provided for @dataDriveUpToDate.
  ///
  /// In fr, this message translates to:
  /// **'Déjà à jour avec Google Drive.'**
  String get dataDriveUpToDate;

  /// No description provided for @dataDriveConflictDetected.
  ///
  /// In fr, this message translates to:
  /// **'Conflit détecté : le fichier a été modifié à la fois sur PC (Google Drive) et sur ce téléphone.'**
  String get dataDriveConflictDetected;

  /// No description provided for @dataDriveDownloadedNewer.
  ///
  /// In fr, this message translates to:
  /// **'Version plus récente téléchargée depuis Google Drive.'**
  String get dataDriveDownloadedNewer;

  /// No description provided for @dataDriveChangesSaved.
  ///
  /// In fr, this message translates to:
  /// **'Modifications enregistrées sur Google Drive.'**
  String get dataDriveChangesSaved;

  /// No description provided for @dataUpdateFetchingSha.
  ///
  /// In fr, this message translates to:
  /// **'Récupération de l\'empreinte SHA-256...'**
  String get dataUpdateFetchingSha;

  /// No description provided for @dataUpdateDownloadingFile.
  ///
  /// In fr, this message translates to:
  /// **'Téléchargement de {fileName}...'**
  String dataUpdateDownloadingFile(String fileName);

  /// No description provided for @dataUpdateDownloadingProgress.
  ///
  /// In fr, this message translates to:
  /// **'Téléchargement {percent} % ({mb} Mo)...'**
  String dataUpdateDownloadingProgress(String percent, String mb);

  /// No description provided for @dataUpdateVerifyingSha.
  ///
  /// In fr, this message translates to:
  /// **'Vérification de l\'intégrité SHA-256...'**
  String get dataUpdateVerifyingSha;

  /// No description provided for @dataUpdateLaunchingInstaller.
  ///
  /// In fr, this message translates to:
  /// **'Lancement de l\'installateur Android...'**
  String get dataUpdateLaunchingInstaller;

  /// No description provided for @dashChartModeIrr.
  ///
  /// In fr, this message translates to:
  /// **'TRI %'**
  String get dashChartModeIrr;

  /// No description provided for @perfIrrChartTitle.
  ///
  /// In fr, this message translates to:
  /// **'Évolution du TRI / IRR (%)'**
  String get perfIrrChartTitle;

  /// No description provided for @dashRecoveryPasswordTitle.
  ///
  /// In fr, this message translates to:
  /// **'Mot de passe requis'**
  String get dashRecoveryPasswordTitle;

  /// No description provided for @dashRecoveryPasswordSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Le mot de passe de ce portefeuille chiffré est manquant, invalide ou a été modifié (ex. sur PC / SAF).'**
  String get dashRecoveryPasswordSubtitle;

  /// No description provided for @dashRecoveryErrorTitle.
  ///
  /// In fr, this message translates to:
  /// **'Impossible d\'ouvrir le portefeuille'**
  String get dashRecoveryErrorTitle;

  /// No description provided for @dashRecoveryErrorSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Le fichier est peut-être corrompu, incomplet ou illisible. Vous pouvez réessayer, restaurer une sauvegarde locale ou changer de portefeuille.'**
  String get dashRecoveryErrorSubtitle;

  /// No description provided for @dashRecoveryErrorDetailsLabel.
  ///
  /// In fr, this message translates to:
  /// **'Détail de l\'erreur'**
  String get dashRecoveryErrorDetailsLabel;

  /// No description provided for @dashRecoveryRetryButton.
  ///
  /// In fr, this message translates to:
  /// **'Réessayer'**
  String get dashRecoveryRetryButton;

  /// No description provided for @dashRecoverySwitchPortfolioButton.
  ///
  /// In fr, this message translates to:
  /// **'Changer de portefeuille'**
  String get dashRecoverySwitchPortfolioButton;

  /// No description provided for @dashRecoveryRestoreBackupButton.
  ///
  /// In fr, this message translates to:
  /// **'Sauvegardes locales (.bak)'**
  String get dashRecoveryRestoreBackupButton;

  /// No description provided for @dashRecoveryNoBackupsAvailable.
  ///
  /// In fr, this message translates to:
  /// **'Aucune sauvegarde locale (.bak) disponible pour ce portefeuille.'**
  String get dashRecoveryNoBackupsAvailable;

  /// No description provided for @dashRecoveryOpenSettingsButton.
  ///
  /// In fr, this message translates to:
  /// **'Ouvrir les paramètres'**
  String get dashRecoveryOpenSettingsButton;

  /// No description provided for @setCrossFormatWarningTitle.
  ///
  /// In fr, this message translates to:
  /// **'Conversion XML ↔ Protobuf'**
  String get setCrossFormatWarningTitle;

  /// No description provided for @setCrossFormatWarningBody.
  ///
  /// In fr, this message translates to:
  /// **'Changer de format entre XML et Protobuf ne peut pas transférer certains éléments propres à Portfolio Performance PC ({fields}). Une sauvegarde (.bak) du fichier original sera créée automatiquement.\n\nPour tout conserver sans perte, choisissez le chiffrement dans le même format.'**
  String setCrossFormatWarningBody(String fields);

  /// No description provided for @setCrossFormatConvertAnywayButton.
  ///
  /// In fr, this message translates to:
  /// **'Convertir quand même'**
  String get setCrossFormatConvertAnywayButton;

  /// No description provided for @setFormatConvertErrorSnack.
  ///
  /// In fr, this message translates to:
  /// **'Échec de la conversion : {error}'**
  String setFormatConvertErrorSnack(String error);

  /// No description provided for @setPersistQuotesTitle.
  ///
  /// In fr, this message translates to:
  /// **'Écrire les cours téléchargés dans le fichier'**
  String get setPersistQuotesTitle;

  /// No description provided for @setPersistQuotesSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Désactivé par défaut (cache local uniquement) pour éviter les conflits avec Portfolio Performance PC'**
  String get setPersistQuotesSubtitle;

  /// No description provided for @setDeletePortfolioTitle.
  ///
  /// In fr, this message translates to:
  /// **'Supprimer le portefeuille ?'**
  String get setDeletePortfolioTitle;

  /// No description provided for @setDeletePortfolioBody.
  ///
  /// In fr, this message translates to:
  /// **'Cette action supprimera définitivement « {name} », ses sauvegardes locales (.bak) et son mot de passe enregistré dans le coffre sécurisé.'**
  String setDeletePortfolioBody(String name);

  /// No description provided for @accDeleteWatchlistTitle.
  ///
  /// In fr, this message translates to:
  /// **'Supprimer la liste de suivi ?'**
  String get accDeleteWatchlistTitle;

  /// No description provided for @accDeleteWatchlistBody.
  ///
  /// In fr, this message translates to:
  /// **'Retirer la liste de suivi « {name} » de ce portefeuille ?'**
  String accDeleteWatchlistBody(String name);

  /// No description provided for @alertDeleteTitle.
  ///
  /// In fr, this message translates to:
  /// **'Supprimer l\'alerte de prix ?'**
  String get alertDeleteTitle;

  /// No description provided for @alertDeleteBody.
  ///
  /// In fr, this message translates to:
  /// **'Supprimer l\'alerte de prix pour « {name} » ?'**
  String alertDeleteBody(String name);

  /// No description provided for @dataDriveDisabledInFoss.
  ///
  /// In fr, this message translates to:
  /// **'La synchronisation Google Drive est désactivée dans les versions FOSS.'**
  String get dataDriveDisabledInFoss;

  /// No description provided for @dataDriveIosNotConfigured.
  ///
  /// In fr, this message translates to:
  /// **'Google Sign-In n\'est pas configuré sur cet appareil iOS (GIDClientID / CFBundleURLTypes manquant).'**
  String get dataDriveIosNotConfigured;

  /// No description provided for @setAndroidOnlyHint.
  ///
  /// In fr, this message translates to:
  /// **'{subtitle} (Android uniquement)'**
  String setAndroidOnlyHint(String subtitle);

  /// No description provided for @alertAndroidOnlyBanner.
  ///
  /// In fr, this message translates to:
  /// **'Les notifications natives et alertes en arrière-plan sont uniquement disponibles sur Android. Les alertes restent visibles dans l\'application sur cette plateforme.'**
  String get alertAndroidOnlyBanner;

  /// No description provided for @diagEmptyLogPlaceholder.
  ///
  /// In fr, this message translates to:
  /// **'Aucun événement journalisé.'**
  String get diagEmptyLogPlaceholder;

  /// No description provided for @unknownSecurity.
  ///
  /// In fr, this message translates to:
  /// **'Titre inconnu'**
  String get unknownSecurity;

  /// No description provided for @setLocalSnapshotFailedSnack.
  ///
  /// In fr, this message translates to:
  /// **'Impossible de créer la sauvegarde locale.'**
  String get setLocalSnapshotFailedSnack;

  /// No description provided for @conflictDiffCompareButton.
  ///
  /// In fr, this message translates to:
  /// **'Comparer les modifications'**
  String get conflictDiffCompareButton;

  /// No description provided for @conflictDiffTitle.
  ///
  /// In fr, this message translates to:
  /// **'Comparer les modifications'**
  String get conflictDiffTitle;

  /// No description provided for @conflictDiffLoading.
  ///
  /// In fr, this message translates to:
  /// **'Comparaison des versions locale et distante...'**
  String get conflictDiffLoading;

  /// No description provided for @conflictDiffLoadError.
  ///
  /// In fr, this message translates to:
  /// **'Impossible de comparer : {error}'**
  String conflictDiffLoadError(String error);

  /// No description provided for @conflictDiffRemoteUnavailable.
  ///
  /// In fr, this message translates to:
  /// **'Le fichier distant est indisponible pour la comparaison.'**
  String get conflictDiffRemoteUnavailable;

  /// No description provided for @conflictDiffRemotePasswordTitle.
  ///
  /// In fr, this message translates to:
  /// **'Mot de passe du fichier distant'**
  String get conflictDiffRemotePasswordTitle;

  /// No description provided for @conflictDiffLocalPasswordTitle.
  ///
  /// In fr, this message translates to:
  /// **'Mot de passe du fichier local'**
  String get conflictDiffLocalPasswordTitle;

  /// No description provided for @conflictDiffSourceDrive.
  ///
  /// In fr, this message translates to:
  /// **'Google Drive'**
  String get conflictDiffSourceDrive;

  /// No description provided for @conflictDiffSourceWebDav.
  ///
  /// In fr, this message translates to:
  /// **'WebDAV'**
  String get conflictDiffSourceWebDav;

  /// No description provided for @conflictDiffSourceSaf.
  ///
  /// In fr, this message translates to:
  /// **'Android SAF'**
  String get conflictDiffSourceSaf;

  /// No description provided for @conflictDiffLocalCopyTag.
  ///
  /// In fr, this message translates to:
  /// **'Copie locale'**
  String get conflictDiffLocalCopyTag;

  /// No description provided for @conflictDiffSavedCopyAndPulledSnack.
  ///
  /// In fr, this message translates to:
  /// **'Copie locale « {copyName} » enregistrée et version distante restaurée.'**
  String conflictDiffSavedCopyAndPulledSnack(String copyName);

  /// No description provided for @conflictDiffSummaryCounts.
  ///
  /// In fr, this message translates to:
  /// **'Local : +{localCount} op., Distant : +{remoteCount} op., {modifiedCount} modifiée(s)'**
  String conflictDiffSummaryCounts(
    int localCount,
    int remoteCount,
    int modifiedCount,
  );

  /// No description provided for @conflictDiffSummaryEntities.
  ///
  /// In fr, this message translates to:
  /// **'{count} autre(s) élément(s) modifié(s) (comptes, titres, plans…)'**
  String conflictDiffSummaryEntities(int count);

  /// No description provided for @conflictDiffNetWealthDelta.
  ///
  /// In fr, this message translates to:
  /// **'Écart de patrimoine (Local − Distant)'**
  String get conflictDiffNetWealthDelta;

  /// No description provided for @conflictDiffLocalWealthLabel.
  ///
  /// In fr, this message translates to:
  /// **'Local : {amount}'**
  String conflictDiffLocalWealthLabel(String amount);

  /// No description provided for @conflictDiffRemoteWealthLabel.
  ///
  /// In fr, this message translates to:
  /// **'Distant : {amount}'**
  String conflictDiffRemoteWealthLabel(String amount);

  /// No description provided for @conflictDiffBaseCurrencyChanged.
  ///
  /// In fr, this message translates to:
  /// **'Devise de base : {localCurrency} (local) vs {remoteCurrency} (distant)'**
  String conflictDiffBaseCurrencyChanged(
    String localCurrency,
    String remoteCurrency,
  );

  /// No description provided for @conflictDiffNoDifferences.
  ///
  /// In fr, this message translates to:
  /// **'Aucune différence significative détectée entre les fichiers local et distant.'**
  String get conflictDiffNoDifferences;

  /// No description provided for @conflictDiffNoChangesInTab.
  ///
  /// In fr, this message translates to:
  /// **'Aucune modification dans cette catégorie.'**
  String get conflictDiffNoChangesInTab;

  /// No description provided for @conflictDiffTabAll.
  ///
  /// In fr, this message translates to:
  /// **'Tout ({count})'**
  String conflictDiffTabAll(int count);

  /// No description provided for @conflictDiffTabLocal.
  ///
  /// In fr, this message translates to:
  /// **'Local ({count})'**
  String conflictDiffTabLocal(int count);

  /// No description provided for @conflictDiffTabRemote.
  ///
  /// In fr, this message translates to:
  /// **'Distant ({count})'**
  String conflictDiffTabRemote(int count);

  /// No description provided for @conflictDiffTabModified.
  ///
  /// In fr, this message translates to:
  /// **'Modifiés ({count})'**
  String conflictDiffTabModified(int count);

  /// No description provided for @conflictDiffBadgeLocalOnly.
  ///
  /// In fr, this message translates to:
  /// **'Local seul.'**
  String get conflictDiffBadgeLocalOnly;

  /// No description provided for @conflictDiffBadgeRemoteOnly.
  ///
  /// In fr, this message translates to:
  /// **'Distant seul.'**
  String get conflictDiffBadgeRemoteOnly;

  /// No description provided for @conflictDiffBadgeModified.
  ///
  /// In fr, this message translates to:
  /// **'Modifié'**
  String get conflictDiffBadgeModified;

  /// No description provided for @conflictDiffSectionTransactions.
  ///
  /// In fr, this message translates to:
  /// **'Transactions ({count})'**
  String conflictDiffSectionTransactions(int count);

  /// No description provided for @conflictDiffSectionAccounts.
  ///
  /// In fr, this message translates to:
  /// **'Comptes ({count})'**
  String conflictDiffSectionAccounts(int count);

  /// No description provided for @conflictDiffSectionPortfolios.
  ///
  /// In fr, this message translates to:
  /// **'Portefeuilles ({count})'**
  String conflictDiffSectionPortfolios(int count);

  /// No description provided for @conflictDiffSectionSecurities.
  ///
  /// In fr, this message translates to:
  /// **'Titres ({count})'**
  String conflictDiffSectionSecurities(int count);

  /// No description provided for @conflictDiffSectionPlans.
  ///
  /// In fr, this message translates to:
  /// **'Plans d\'investissement ({count})'**
  String conflictDiffSectionPlans(int count);

  /// No description provided for @conflictDiffSectionWatchlists.
  ///
  /// In fr, this message translates to:
  /// **'Listes de suivi ({count})'**
  String conflictDiffSectionWatchlists(int count);

  /// No description provided for @conflictDiffActionKeepLocal.
  ///
  /// In fr, this message translates to:
  /// **'Garder Local'**
  String get conflictDiffActionKeepLocal;

  /// No description provided for @conflictDiffActionKeepRemote.
  ///
  /// In fr, this message translates to:
  /// **'Garder Distant'**
  String get conflictDiffActionKeepRemote;

  /// No description provided for @conflictDiffActionSaveCopyPullRemote.
  ///
  /// In fr, this message translates to:
  /// **'Sauver copie locale & Charger distant'**
  String get conflictDiffActionSaveCopyPullRemote;

  /// No description provided for @conflictDiffFieldName.
  ///
  /// In fr, this message translates to:
  /// **'Nom'**
  String get conflictDiffFieldName;

  /// No description provided for @conflictDiffFieldCurrency.
  ///
  /// In fr, this message translates to:
  /// **'Devise'**
  String get conflictDiffFieldCurrency;

  /// No description provided for @conflictDiffFieldCashBalance.
  ///
  /// In fr, this message translates to:
  /// **'Solde espèces'**
  String get conflictDiffFieldCashBalance;

  /// No description provided for @conflictDiffFieldRetired.
  ///
  /// In fr, this message translates to:
  /// **'Statut'**
  String get conflictDiffFieldRetired;

  /// No description provided for @conflictDiffFieldNote.
  ///
  /// In fr, this message translates to:
  /// **'Note'**
  String get conflictDiffFieldNote;

  /// No description provided for @conflictDiffFieldRefAccount.
  ///
  /// In fr, this message translates to:
  /// **'Compte de référence'**
  String get conflictDiffFieldRefAccount;

  /// No description provided for @conflictDiffFieldTicker.
  ///
  /// In fr, this message translates to:
  /// **'Ticker'**
  String get conflictDiffFieldTicker;

  /// No description provided for @conflictDiffFieldIsin.
  ///
  /// In fr, this message translates to:
  /// **'ISIN'**
  String get conflictDiffFieldIsin;

  /// No description provided for @conflictDiffFieldWkn.
  ///
  /// In fr, this message translates to:
  /// **'WKN'**
  String get conflictDiffFieldWkn;

  /// No description provided for @conflictDiffFieldFeed.
  ///
  /// In fr, this message translates to:
  /// **'Source des cours'**
  String get conflictDiffFieldFeed;

  /// No description provided for @conflictDiffFieldPersistedPrices.
  ///
  /// In fr, this message translates to:
  /// **'Cours enregistrés'**
  String get conflictDiffFieldPersistedPrices;

  /// No description provided for @conflictDiffFieldDate.
  ///
  /// In fr, this message translates to:
  /// **'Date'**
  String get conflictDiffFieldDate;

  /// No description provided for @conflictDiffFieldType.
  ///
  /// In fr, this message translates to:
  /// **'Type'**
  String get conflictDiffFieldType;

  /// No description provided for @conflictDiffFieldSecurity.
  ///
  /// In fr, this message translates to:
  /// **'Titre'**
  String get conflictDiffFieldSecurity;

  /// No description provided for @conflictDiffFieldShares.
  ///
  /// In fr, this message translates to:
  /// **'Parts'**
  String get conflictDiffFieldShares;

  /// No description provided for @conflictDiffFieldAmount.
  ///
  /// In fr, this message translates to:
  /// **'Montant'**
  String get conflictDiffFieldAmount;

  /// No description provided for @conflictDiffFieldFees.
  ///
  /// In fr, this message translates to:
  /// **'Frais'**
  String get conflictDiffFieldFees;

  /// No description provided for @conflictDiffFieldTaxes.
  ///
  /// In fr, this message translates to:
  /// **'Impôts'**
  String get conflictDiffFieldTaxes;

  /// No description provided for @conflictDiffFieldOwner.
  ///
  /// In fr, this message translates to:
  /// **'Compte / Portefeuille'**
  String get conflictDiffFieldOwner;

  /// No description provided for @conflictDiffFieldInterval.
  ///
  /// In fr, this message translates to:
  /// **'Fréquence'**
  String get conflictDiffFieldInterval;

  /// No description provided for @conflictDiffFieldAutoGenerate.
  ///
  /// In fr, this message translates to:
  /// **'Auto-génération'**
  String get conflictDiffFieldAutoGenerate;

  /// No description provided for @conflictDiffStatusActive.
  ///
  /// In fr, this message translates to:
  /// **'Actif'**
  String get conflictDiffStatusActive;

  /// No description provided for @conflictDiffStatusRetired.
  ///
  /// In fr, this message translates to:
  /// **'Inactif'**
  String get conflictDiffStatusRetired;

  /// No description provided for @conflictDiffIntervalMonths.
  ///
  /// In fr, this message translates to:
  /// **'Tous les {months} mois'**
  String conflictDiffIntervalMonths(int months);

  /// No description provided for @conflictDiffPersistedPriceUpdates.
  ///
  /// In fr, this message translates to:
  /// **'{count} point(s) de cours modifié(s)'**
  String conflictDiffPersistedPriceUpdates(int count);

  /// No description provided for @conflictDiffWatchlistLocalOnly.
  ///
  /// In fr, this message translates to:
  /// **'Local uniquement : {names}'**
  String conflictDiffWatchlistLocalOnly(String names);

  /// No description provided for @conflictDiffWatchlistRemoteOnly.
  ///
  /// In fr, this message translates to:
  /// **'Distant uniquement : {names}'**
  String conflictDiffWatchlistRemoteOnly(String names);

  /// No description provided for @conflictDiffWatchlistCount.
  ///
  /// In fr, this message translates to:
  /// **'{count} titre(s)'**
  String conflictDiffWatchlistCount(int count);

  /// No description provided for @conflictDiffSharesCount.
  ///
  /// In fr, this message translates to:
  /// **'{count} parts'**
  String conflictDiffSharesCount(String count);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['de', 'en', 'fr'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'fr':
      return AppLocalizationsFr();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
