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
