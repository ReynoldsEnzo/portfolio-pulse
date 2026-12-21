import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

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
  /// **'Rendements mensuels'**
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
      <String>['en', 'fr'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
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
