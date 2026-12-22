// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Portfolio Pulse';

  @override
  String get navDashboard => 'Home';

  @override
  String get navHoldings => 'Holdings';

  @override
  String get navPerformance => 'Performance';

  @override
  String get navTransactions => 'Transactions';

  @override
  String get navMore => 'More';

  @override
  String get totalWealth => 'Total Wealth';

  @override
  String get investedCapital => 'Invested Capital';

  @override
  String get unrealizedGain => 'Unrealized Gain';

  @override
  String get realizedGain => 'Realized Gain';

  @override
  String get totalReturn => 'Total Return';

  @override
  String get dividends => 'Dividends';

  @override
  String get feesAndTaxes => 'Fees & Taxes';

  @override
  String get ttwror => 'TTWROR';

  @override
  String get ttwrorAnnualized => 'Annualized TTWROR';

  @override
  String get irr => 'IRR';

  @override
  String get monthlyHeatmap => 'Monthly Returns Heatmap (%)';

  @override
  String get comparativeChart => 'Comparative Chart';

  @override
  String get wealthCurve => 'Total Wealth';

  @override
  String get investedCurve => 'Invested Capital';

  @override
  String get period1M => '1M';

  @override
  String get period3M => '3M';

  @override
  String get period6M => '6M';

  @override
  String get periodYTD => 'YTD';

  @override
  String get period1Y => '1Y';

  @override
  String get period3Y => '3Y';

  @override
  String get period5Y => '5Y';

  @override
  String get periodMax => 'Max';

  @override
  String get securities => 'Securities';

  @override
  String get accounts => 'Accounts';

  @override
  String get portfolios => 'Portfolios';

  @override
  String get taxonomies => 'Taxonomies';

  @override
  String get rebalancing => 'Rebalancing';

  @override
  String get watchlists => 'Watchlists';

  @override
  String get investmentPlans => 'Savings Plans';

  @override
  String get settings => 'Settings';

  @override
  String get syncGoogleDrive => 'Google Drive Sync';

  @override
  String get updateQuotes => 'Update Quotes';

  @override
  String get addTransaction => 'New Transaction';

  @override
  String get editTransaction => 'Edit Transaction';

  @override
  String get save => 'Save';

  @override
  String get cancel => 'Cancel';

  @override
  String get delete => 'Delete';

  @override
  String get search => 'Search...';

  @override
  String get noData => 'No data available';

  @override
  String get discreetMode => 'Discreet Mode';

  @override
  String get darkMode => 'Dark Mode';

  @override
  String get lightMode => 'Light Mode';

  @override
  String get systemMode => 'System';

  @override
  String get language => 'Language';

  @override
  String get importPortfolio => 'Import .portfolio file';

  @override
  String get exportPortfolio => 'Export / Share .portfolio';

  @override
  String get loadDemo => 'Load Demo Portfolio';

  @override
  String get activePortfolios => '.portfolio Files';

  @override
  String get allFilter => 'All';

  @override
  String get statusLocal => 'Local';

  @override
  String get statusSynced => 'Synced';

  @override
  String get statusUnsynced => 'Unsynced local changes';

  @override
  String get statusSafLinked => 'Linked via Android SAF';

  @override
  String get riskAssets => 'Risk Assets';

  @override
  String get cashLiquidity => 'Cash & Liquidity';

  @override
  String get sinceDatePrefix => 'Since';

  @override
  String get quickDcaTooltip => 'Quick DCA (2 taps)';

  @override
  String get globalSearchHint => 'Search ETF, ISIN, ticker, transaction...';

  @override
  String get filterAll => 'All';

  @override
  String get filterTrades => 'Buys / Sells';

  @override
  String get filterDividendsInterest => 'Dividends & Interest';

  @override
  String get filterCashFlows => 'Cash Flows';

  @override
  String get toolsAndAnalytics => 'Tools & Analytics';

  @override
  String get holdingsDetailedTitle => 'Statement of Assets (FIFO)';

  @override
  String get holdingsDetailedSubtitle =>
      'Allocation chart, FIFO cost basis, search & cash accounts';

  @override
  String get dividendsIncomeTitle => 'Dividends & Income';

  @override
  String get dividendsIncomeSubtitle =>
      'Monthly & yearly history, yield on cost';

  @override
  String get taxonomiesSubtitle => 'Target vs actual allocation & rebalancing';

  @override
  String get allSecuritiesTitle => 'All Securities';

  @override
  String get allSecuritiesSubtitle => 'Quotes, detail sheets, creation & notes';

  @override
  String get accountsAndPlansTitle =>
      'Accounts, Portfolios, Plans & Watchlists';

  @override
  String get pdfImportTitle => 'Import Broker PDF Statement';

  @override
  String get pdfImportSubtitle =>
      'BoursoBank, Fortuneo, Bourse Direct, Trade Republic, Saxo, IBKR, Degiro';

  @override
  String get fireSimulatorTitle => 'FIRE & Compound Interest Simulator';

  @override
  String get fireSimulatorSubtitle =>
      '3-scenario projection based on your real wealth and savings';

  @override
  String get riskMetricsTitle => 'Risk, Currencies & Cumulative Fees';

  @override
  String get riskMetricsSubtitle =>
      'Sharpe, Sortino, asset correlation, FX exposure & taxes';

  @override
  String get alertsTitle => 'Price Alerts & DCA Reminders';

  @override
  String get alertsSubtitle =>
      '100% private local notifications + background checks';

  @override
  String get settingsSecurityTitle => 'AES-256 Security, Cloud Sync & Settings';

  @override
  String get settingsSecuritySubtitle =>
      '.portfolio encryption, SAF, Google Drive, WebDAV, biometrics';

  @override
  String get supportProjectTitle => 'Support the Project (Donate)';

  @override
  String get supportProjectSubtitle =>
      'Bitcoin (BTC), Ethereum (ETH) & Monero (XMR)';

  @override
  String get updatesGithubSection => 'Updates (GitHub)';

  @override
  String get checkForUpdates => 'Check for Updates';

  @override
  String get securitySection => 'Security & Privacy';

  @override
  String get biometricLockTitle => 'Biometric Lock';

  @override
  String get screenshotProtectionTitle => 'Block Screenshots';

  @override
  String get appearanceSection => 'Appearance & Language';

  @override
  String get diagnosticsLogTitle => 'Local Diagnostics Log';

  @override
  String get diagnosticsLogSubtitle => 'No amounts or passwords ever recorded';

  @override
  String get openSafDocument => 'Link Live File (Android SAF)';

  @override
  String get safConflictTitle => 'Android SAF File Conflict';

  @override
  String get driveConflictTitle => 'Google Drive Sync Conflict';

  @override
  String get keepRemotePc => 'Keep PC Version';

  @override
  String get overwriteWithMobile => 'Overwrite with Mobile';

  @override
  String get holdingsTitle => 'Statement of Assets';

  @override
  String get volatility => 'Volatility';

  @override
  String get maxDrawdown => 'Max Drawdown';

  @override
  String get biometricLockedSubtitle => 'Locked with biometric authentication';

  @override
  String get unlock => 'Unlock';

  @override
  String get verifying => 'Verifying...';

  @override
  String get newSecurity => 'New Security';

  @override
  String get securityNotFound => 'Security not found';

  @override
  String get accountsTabTitle => 'Accounts, Plans & Lists';

  @override
  String get pdfImportAppBar => 'Import PDF Statement';

  @override
  String get riskAppBar => 'Risk, Currencies & Fees';

  @override
  String get alertsAppBar => 'Local Alerts & Reminders';

  @override
  String get supportAppBar => 'Support the Project';

  @override
  String get buyLabel => 'Buy';

  @override
  String get sellLabel => 'Sell';

  @override
  String get depositLabel => 'Deposit';

  @override
  String get withdrawalLabel => 'Withdrawal';
}
