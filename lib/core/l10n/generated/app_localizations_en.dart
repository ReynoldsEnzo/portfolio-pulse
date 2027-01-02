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

  @override
  String get commonRefresh => 'Refresh';

  @override
  String get commonManage => 'Manage';

  @override
  String get commonSecurity => 'Security';

  @override
  String get commonFees => 'Fees';

  @override
  String get commonCopy => 'Copy';

  @override
  String get commonClose => 'Close';

  @override
  String get commonEdit => 'Edit';

  @override
  String get commonExecute => 'Execute';

  @override
  String get commonCreate => 'Create';

  @override
  String get commonAdd => 'Add';

  @override
  String get commonConfirm => 'Confirm';

  @override
  String get commonClear => 'Clear';

  @override
  String get commonName => 'Name';

  @override
  String get commonNote => 'Note';

  @override
  String get commonCurrency => 'Currency';

  @override
  String get commonDate => 'Date';

  @override
  String get commonAmount => 'Amount';

  @override
  String get commonNone => 'None';

  @override
  String get commonRename => 'Rename';

  @override
  String get commonRestore => 'Restore';

  @override
  String get bioLockedInactivity => 'Automatically locked due to inactivity.';

  @override
  String get bioAuthFailed =>
      'Authentication cancelled or failed. Please try again.';

  @override
  String get periodCustomDate => 'Date';

  @override
  String get chartNotEnoughData => 'Not enough data to display the chart';

  @override
  String get chartBenchmark => 'Benchmark';

  @override
  String chartInvestedTooltip(String amount) {
    return 'Invested: $amount';
  }

  @override
  String get chartNoMonthlyData => 'No monthly data';

  @override
  String get chartHeatmapTotal => 'Total';

  @override
  String get dashGlobalSearchTooltip => 'Global Search';

  @override
  String dashQuotesUpdated(int securities, int fxPairs) {
    return 'Quotes updated: $securities securities, $fxPairs FX pairs';
  }

  @override
  String dashQuotesUpdatedWithErrors(int securities, int fxPairs, int errors) {
    return 'Quotes updated: $securities securities, $fxPairs FX pairs ($errors errors)';
  }

  @override
  String get dashDriveConflictMessage =>
      'This file was modified on both PC (Drive) and this phone.';

  @override
  String get dashKeepDrivePc => 'Keep Drive (PC)';

  @override
  String get dashSaveDriveCopy => 'Save Drive Copy';

  @override
  String get dashSafReloadedSuccess => 'PC/SAF version reloaded successfully.';

  @override
  String dashSafReloadError(String error) {
    return 'SAF reload error: $error';
  }

  @override
  String get dashReloadSafPc => 'Reload PC Version (SAF)';

  @override
  String get dashSafSavedSuccess => 'Mobile changes saved to SAF file.';

  @override
  String dashSafWriteError(String error) {
    return 'SAF write error: $error';
  }

  @override
  String dashFxFallbackWarning(String currencies) {
    return 'Estimated FX rates ($currencies): update quotes to fetch live exchange rates.';
  }

  @override
  String get dashLabel24h => '24h';

  @override
  String get dashIrrShort => 'IRR';

  @override
  String get dashChartModeTtwror => 'TTWROR %';

  @override
  String dashChartModeValue(String currency) {
    return 'Value ($currency)';
  }

  @override
  String dashSecuritiesTotal(String amount) {
    return 'Securities: $amount';
  }

  @override
  String get dashSortAssetsTooltip => 'Sort assets';

  @override
  String get dashSortTotalValue => 'Total value';

  @override
  String get dashSortDailyGain => '24h gain';

  @override
  String get dashSortNameAsc => 'Name A–Z';

  @override
  String get dashNoRiskAssets => 'No risk assets held at the moment.';

  @override
  String dashCashAndAccountsCount(int count) {
    return 'Cash & Accounts ($count)';
  }

  @override
  String dashPercentOfWealth(String percent) {
    return '$percent% of wealth';
  }

  @override
  String get dashCashAccounts => 'Cash accounts';

  @override
  String dashSharesAtPrice(String shares, String price) {
    return '$shares shares • $price';
  }

  @override
  String get dashPickStartDateHelp => 'TTWROR chart start date';

  @override
  String get dashMyPortfoliosTitle => 'My Portfolios (.portfolio)';

  @override
  String get dashStatusModifiedShort => 'Modified';

  @override
  String get dashManagePlans => 'Manage plans';

  @override
  String get dashNoDcaPlansEmpty =>
      'No DCA template configured. Create a savings plan in Accounts & Plans to execute recurring buys in 2 taps.';

  @override
  String get dashCreateFirstDcaPlan => 'Create my first savings plan';

  @override
  String dashExecutePlanTitle(String name) {
    return 'Execute: $name';
  }

  @override
  String dashAmountWithCurrency(String currency) {
    return 'Amount ($currency)';
  }

  @override
  String dashPriceWithCurrency(String currency) {
    return 'Price ($currency)';
  }

  @override
  String dashEstimatedShares(String shares) {
    return 'Estimated shares: $shares';
  }

  @override
  String get dashConfirmBuy => 'Confirm purchase';

  @override
  String dashDcaSavedSnack(String name) {
    return 'DCA \"$name\" recorded!';
  }

  @override
  String get dashAesPasswordLabel => 'AES-256 Password';

  @override
  String get dashDecrypt => 'Decrypt';

  @override
  String get dashEncryptedDriveFileTitle => 'Encrypted Drive File';

  @override
  String get dashDriveCopySavedSnack => 'Copy saved to Google Drive.';

  @override
  String dashConflictResolveError(String error) {
    return 'Conflict resolution error: $error';
  }

  @override
  String get supportThankYouTitle => 'Thank you for your support!';

  @override
  String get supportDescription =>
      'Portfolio Pulse is free, ad-free, and open-source. If the app helps you track your portfolio, you can donate via cryptocurrency:';

  @override
  String supportAddressCopiedClipboard(String symbol) {
    return '$symbol address copied to clipboard!';
  }

  @override
  String get supportQrCode => 'QR Code';

  @override
  String supportAddressCopied(String symbol) {
    return '$symbol address copied!';
  }

  @override
  String get perfBenchmarkLivretAShort => 'Savings (3%)';

  @override
  String get perfBenchmarkInflationShort => 'Inflation (2%)';

  @override
  String get perfRiskTooltip => 'Risk, Sharpe & Correlation';

  @override
  String get perfCustomStartDateHelp => 'Period start date';

  @override
  String get perfIrrSubtitle => 'Money-weighted return';

  @override
  String get perfVolatilityAnn => 'Volatility (ann.)';

  @override
  String get perfVolatilitySubtitle => 'Annualized std. deviation';

  @override
  String get perfMaxDrawdownSubtitle => 'Worst peak-to-trough drop';

  @override
  String get perfCumulativeChartTitle => 'Cumulative Performance (%)';

  @override
  String get perfWealthVsInvestedTitle => 'Wealth vs. Invested';

  @override
  String get perfBenchmarkLabel => 'Compare with a benchmark';

  @override
  String get perfBenchmarkNone => 'No benchmark';

  @override
  String get perfBenchmarkLivretA => 'Savings (3.0% / yr)';

  @override
  String get perfBenchmarkInflation => 'Inflation (2.0% / yr)';

  @override
  String get perfCalculationTitle => 'Performance Calculation (Period)';

  @override
  String perfStartWealth(String date) {
    return 'Initial Wealth ($date)';
  }

  @override
  String get perfNetFlows => 'Net Deposits / Withdrawals';

  @override
  String get perfDividendsReceived => 'Dividends Received';

  @override
  String get perfInterest => 'Interest';

  @override
  String get perfTaxes => 'Taxes';

  @override
  String get perfAbsoluteGain => 'Absolute Gain (Period)';

  @override
  String perfEndWealth(String date) {
    return 'Ending Wealth ($date)';
  }

  @override
  String get holdSortValueDesc => 'Market value (high to low)';

  @override
  String get holdSortGainPctDesc => 'Performance %';

  @override
  String holdSortGainAbsDesc(String currency) {
    return 'Unrealized gain ($currency)';
  }

  @override
  String get holdNetWorth => 'Net Worth';

  @override
  String get holdTotalFifoCost => 'Total FIFO Cost';

  @override
  String get holdSearchHint => 'Filter by name, ticker, ISIN...';

  @override
  String get holdSharesLabel => 'Shares';

  @override
  String get holdQuoteLabel => 'Quote';

  @override
  String get holdAvgCostFifo => 'Avg. Cost (FIFO)';

  @override
  String get holdGainLossShort => 'Gain / Loss';

  @override
  String holdCashAccountsHeader(int count) {
    return 'Cash Accounts ($count)';
  }

  @override
  String get txEmptyState => 'No transactions found';

  @override
  String get txTypeDeliveryInShort => 'Delivery In';

  @override
  String get txTypeDeliveryOutShort => 'Delivery Out';

  @override
  String get txTypeDividend => 'Dividend';

  @override
  String get txTypeTaxes => 'Taxes';

  @override
  String get txTypeTransferIn => 'Transfer In';

  @override
  String get txTypeTransferOut => 'Transfer Out';

  @override
  String txSharesCount(String shares) {
    return '$shares shares';
  }

  @override
  String txFeesTaxesPrefix(String amount) {
    return 'Fees/Tax: $amount';
  }

  @override
  String txPdfImportNote(String broker) {
    return 'PDF Import ($broker)';
  }

  @override
  String get txReadOnlyTransferTitle => 'Read-only paired transfer';

  @override
  String get txReadOnlyTransferBody =>
      'Security transfers and inbound transfer legs are read-only to prevent desynchronization with Portfolio Performance Desktop. You can still delete the complete pair using the trash icon.';

  @override
  String get txTypeLabel => 'Transaction Type';

  @override
  String get txModeDeliveryInbound => 'Inbound Delivery (no cash account)';

  @override
  String get txModeDeliveryOutbound => 'Outbound Delivery (no cash account)';

  @override
  String get txModeDeposit => 'Cash Deposit';

  @override
  String get txModeRemoval => 'Cash Withdrawal';

  @override
  String get txModeInterestCharge => 'Interest Charge';

  @override
  String get txModeFeesRefund => 'Fee Refund';

  @override
  String get txModeTaxes => 'Taxes';

  @override
  String get txModeTaxRefund => 'Tax Refund';

  @override
  String get txModeAccountTransfer => 'Account Transfer';

  @override
  String get txDateLabel => 'Transaction Date';

  @override
  String get txSelectSecurityError => 'Select a security';

  @override
  String get txPortfolioLabel => 'Securities Portfolio';

  @override
  String get txSelectPortfolioError => 'Select a portfolio';

  @override
  String get txSourceAccountLabel => 'Source Account';

  @override
  String get txCashAccountLabel => 'Cash Account';

  @override
  String get txSelectAccountError => 'Select an account';

  @override
  String get txTargetAccountLabel => 'Destination Account';

  @override
  String get txSelectTargetAccountError => 'Select target account';

  @override
  String get txSharesLabel => 'Quantity (shares)';

  @override
  String get txRequiredError => 'Required';

  @override
  String get txUnitPriceLabel => 'Unit Price';

  @override
  String get txTotalAmountLabel => 'Total Amount';

  @override
  String get txTotalAmountHelper =>
      'Net amount debited/credited (incl. fees & taxes)';

  @override
  String get txInvalidAmountError => 'Invalid amount';

  @override
  String get txNoteOptionalLabel => 'Note (optional)';

  @override
  String get txSaveChanges => 'Save Changes';

  @override
  String get txAddToPortfolio => 'Add to .portfolio';

  @override
  String get txDeleteTitle => 'Delete transaction?';

  @override
  String get txDeleteContent =>
      'This transaction will be removed from the .portfolio file (a .bak backup is kept).';

  @override
  String get pdfCardTitle => 'Broker Statement / Dividend PDF';

  @override
  String get pdfSelectFileBtn => 'Select a PDF Statement';

  @override
  String pdfOrderChip(int index, String isin) {
    return 'Order #$index ($isin)';
  }

  @override
  String get pdfExtractedDataTitle => 'Extracted Data';

  @override
  String get pdfDetectedTypeLabel => 'Detected Type';

  @override
  String pdfDateNotDetected(String date) {
    return '$date (not detected — verify)';
  }

  @override
  String get pdfNotDetected => 'Not detected';

  @override
  String get pdfMatchedSecurityLabel => 'Matched Security';

  @override
  String pdfNewSecuritySuffix(String name) {
    return '$name (new)';
  }

  @override
  String get pdfToSelect => 'To select';

  @override
  String get pdfQuantityLabel => 'Quantity';

  @override
  String get pdfNetAmountLabel => 'Net Amount';

  @override
  String get pdfReviewAndSaveBtn => 'Review & Save Transaction';

  @override
  String get pdfReadFailed => 'Unable to read the PDF file.';

  @override
  String pdfReadError(String error) {
    return 'Error reading PDF: $error';
  }

  @override
  String pdfFallbackSecurityName(String isin) {
    return 'Security $isin';
  }

  @override
  String get secFeedManual => 'Manual';

  @override
  String get secEnterQuoteTooltip => 'Enter quote';

  @override
  String get secEditTitle => 'Edit Security';

  @override
  String get secAddTransactionFab => 'Transaction';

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
    return 'Feed: $value';
  }

  @override
  String secPriceAsOfDate(String date) {
    return 'as of $date';
  }

  @override
  String get secMarketValue => 'Market Value';

  @override
  String secSharesWeightSubtitle(String shares, String weight) {
    return '$shares shares • $weight% of portfolio';
  }

  @override
  String get secFifoAvgCostPerShare => 'FIFO Avg. Cost / Share';

  @override
  String secCostBasisPrefix(String amount) {
    return 'Cost: $amount';
  }

  @override
  String get secDividendsAndRealized => 'Dividends & Realized';

  @override
  String secYocAndDivSubtitle(String yoc, String div) {
    return 'YoC: $yoc • Div: $div';
  }

  @override
  String secDivOnlySubtitle(String div) {
    return 'Div: $div';
  }

  @override
  String get secNotesTitle => 'Notes';

  @override
  String secTxHistoryHeader(int count) {
    return 'Transaction History ($count)';
  }

  @override
  String get secNoTransactions => 'No transactions recorded for this security.';

  @override
  String get secManualPriceTitle => 'Add / Edit Quote';

  @override
  String get secNotEnoughPriceHistory => 'Not enough price history';

  @override
  String secSplitMarker(String details) {
    return 'Split $details';
  }

  @override
  String secAvgCostLegend(String amount) {
    return 'Avg. Cost $amount';
  }

  @override
  String secBuysLegend(int count) {
    return 'Buys ($count)';
  }

  @override
  String secSellsLegend(int count) {
    return 'Sells ($count)';
  }

  @override
  String get secAvgCostShort => 'Avg.';

  @override
  String get secNameRequiredLabel => 'Security Name *';

  @override
  String get secTickerFieldLabel => 'Yahoo Ticker or CoinGecko ID';

  @override
  String get secTickerFieldHint => 'e.g. VWCE.DE, AAPL, bitcoin';

  @override
  String get secQuoteFeedLabel => 'Quote Feed';

  @override
  String get secFeedCoinGecko => 'CoinGecko (Crypto)';

  @override
  String get secInitialPriceLabel => 'Initial Quote (optional)';

  @override
  String get accAccountSingular => 'Account';

  @override
  String accCurrencyTxCount(String currency, int count) {
    return '$currency • $count transactions';
  }

  @override
  String get accNewCashAccountTitle => 'New Cash Account';

  @override
  String get accEditAccountTitle => 'Edit Account';

  @override
  String get accPortfolioSingular => 'Portfolio';

  @override
  String accPortfolioSubtitle(int count, String refAccount) {
    return '$count transactions • Ref. account: $refAccount';
  }

  @override
  String get accNewPortfolioTitle => 'New Securities Portfolio';

  @override
  String get accEditPortfolioTitle => 'Edit Portfolio';

  @override
  String get accReferenceAccountLabel => 'Reference Cash Account';

  @override
  String get accPlanFab => 'Savings Plan';

  @override
  String get accNoPlans => 'No savings plans configured';

  @override
  String accPlanSubtitle(String security, int months, int count) {
    return '$security • Every $months mo. • $count executions';
  }

  @override
  String accPlanExecutedSnack(String name) {
    return 'Plan \"$name\" executed at current quote.';
  }

  @override
  String get accNewPlanTitle => 'New Savings Plan';

  @override
  String get accEditPlanTitle => 'Edit Savings Plan';

  @override
  String get accWatchlistSingular => 'Watchlist';

  @override
  String get accNoWatchlists => 'No watchlists';

  @override
  String get accWatchlistEmpty => 'No securities in this list';

  @override
  String get accNewWatchlistTitle => 'New Watchlist';

  @override
  String get divForecast12m => '12M Forecast';

  @override
  String get divTrailing12m => 'Trailing 12M';

  @override
  String divAvgMonthly(String amount) {
    return 'Avg: $amount/mo';
  }

  @override
  String get divYieldOnCostLabel => 'Yield on Cost (YoC)';

  @override
  String divTotalAllTime(String amount) {
    return 'Total: $amount';
  }

  @override
  String get divChartMonthlyTitle => 'Income received (last 12 months)';

  @override
  String get divChartYearlyTitle => 'Annual income';

  @override
  String get divChartForecastTitle => 'Forecast calendar (next 12 months)';

  @override
  String get divViewMonthly => 'Months';

  @override
  String get divViewYearly => 'Years';

  @override
  String get divViewForecast => 'Forecast';

  @override
  String get divForecastDisclaimer =>
      'Estimate based on payouts over the last 12 months adjusted for current share count.';

  @override
  String get divNoDataChart => 'No dividends or interest recorded';

  @override
  String get divBreakdownSection => 'Breakdown by source & Yield on Cost';

  @override
  String get divNoIncomeReceived => 'No income received.';

  @override
  String get divUnknownSource => 'Unknown source';

  @override
  String divAccountInterest(String name) {
    return '$name (Interest)';
  }

  @override
  String divYocBadge(String percent) {
    return 'YoC $percent%';
  }

  @override
  String fireProjectionInYears(int years) {
    return 'Projection in $years yrs';
  }

  @override
  String fireCompoundInterestGain(String amount) {
    return 'Interest: +$amount';
  }

  @override
  String get firePassiveIncomeLabel => 'Passive income (4%)';

  @override
  String firePerMonthShort(String amount) {
    return '$amount/mo';
  }

  @override
  String fireReachedInYear(int year) {
    return 'FIRE reached in $year';
  }

  @override
  String fireTargetCapitalSubtitle(String amount) {
    return 'Target: $amount';
  }

  @override
  String get fireTrajectoriesTitle => 'Trajectories (3 scenarios)';

  @override
  String fireLegendOptimistic(String rate) {
    return 'Optimistic ($rate%)';
  }

  @override
  String fireLegendMedian(String rate) {
    return 'Median ($rate%)';
  }

  @override
  String fireLegendConservative(String rate) {
    return 'Conservative ($rate%)';
  }

  @override
  String get fireLegendInvested => 'Contributed';

  @override
  String get fireScenarioConservative => 'Conservative';

  @override
  String get fireScenarioMedian => 'Median';

  @override
  String get fireScenarioOptimistic => 'Optimistic';

  @override
  String get fireParametersTitle => 'Simulation parameters';

  @override
  String get fireInitialCapitalLabel => 'Starting capital';

  @override
  String get fireMonthlySavingsLabel => 'Monthly savings (DCA)';

  @override
  String fireAmountPerMonth(String amount) {
    return '$amount/mo';
  }

  @override
  String get fireExpectedReturnLabel => 'Expected annual return';

  @override
  String firePercentPerYear(String rate) {
    return '$rate% / yr';
  }

  @override
  String get fireHorizonLabel => 'Investment horizon';

  @override
  String fireYearsValue(int years) {
    return '$years yrs';
  }

  @override
  String get fireTargetMonthlyIncomeLabel => 'FIRE goal (passive income / mo)';

  @override
  String get fireTargetLineLabel => 'FIRE Target';

  @override
  String fireYearPill(int year) {
    return 'FIRE $year';
  }

  @override
  String get fireBeyondHorizon => 'Beyond horizon';

  @override
  String get fireInflationLabel => 'Annual inflation';

  @override
  String get fireWithdrawalTaxLabel => 'Withdrawal tax rate';

  @override
  String get riskSharpeRatio => 'Sharpe Ratio';

  @override
  String get riskFreeRateSubtitle => 'Risk-free rate: 3%';

  @override
  String get riskSortinoRatio => 'Sortino Ratio';

  @override
  String get riskDownsideOnlySubtitle => 'Downside risk only';

  @override
  String get riskCurrencyExposureTitle => 'Currency exposure';

  @override
  String get riskCorrelationTitle => 'Top assets correlation (1Y)';

  @override
  String get riskCorrelationMinSecurities =>
      'At least 2 securities with price history required.';

  @override
  String get riskCumulativeFeesTaxesTitle => 'Cumulative fees & taxes';

  @override
  String get riskTotalFees => 'Total Fees';

  @override
  String get riskTotalTaxes => 'Total Taxes';

  @override
  String get riskNoFeesOrTaxes => 'No fees or taxes recorded.';

  @override
  String riskYearlyFeesTaxesRow(String fees, String taxes) {
    return 'Fees: $fees  •  Taxes: $taxes';
  }

  @override
  String alertNotifTitle(String name) {
    return 'Price alert: $name';
  }

  @override
  String alertNotifBody(String current, String operator, String target) {
    return 'Current price $current ($operator $target)';
  }

  @override
  String get alertCheckNowTooltip => 'Check alerts now';

  @override
  String alertTriggeredCount(int count) {
    return '$count alert(s) triggered!';
  }

  @override
  String get alertNoneTriggered => 'No alerts triggered yet.';

  @override
  String get alertNewFab => 'New alert';

  @override
  String alertPriceAlertsSection(int count) {
    return 'Price alerts ($count)';
  }

  @override
  String get alertEmptyPriceAlerts =>
      'Create a target price alert (above or below) on any security. 100% local check with no third-party server.';

  @override
  String get alertDeletedSecurity => 'Deleted security';

  @override
  String alertTargetCurrentRow(String operator, String target, String current) {
    return 'Target: $operator $target • Current: $current';
  }

  @override
  String get alertTriggeredChip => 'Triggered';

  @override
  String alertDcaRemindersSection(int count) {
    return 'DCA plan reminders ($count)';
  }

  @override
  String get alertNoSavingsPlans => 'No scheduled savings plans.';

  @override
  String alertNextDcaDue(String security, String date) {
    return '$security • Next due: $date';
  }

  @override
  String alertPlanExecutedSnack(String name) {
    return 'Plan \"$name\" executed.';
  }

  @override
  String get alertCreateDialogTitle => 'New price alert';

  @override
  String get alertTriggerAbove => 'Above (≥)';

  @override
  String get alertTriggerBelow => 'Below (≤)';

  @override
  String get alertTargetPriceLabel => 'Target price';

  @override
  String get taxoNewTaxonomy => 'New taxonomy';

  @override
  String get taxoCreateTaxonomyButton => 'Create a taxonomy';

  @override
  String taxoUnassigned(String amount) {
    return 'Unassigned: $amount';
  }

  @override
  String get taxoRebalanceSectionTitle => 'Rebalancing (Actual vs Target)';

  @override
  String get taxoAddCategoryButton => 'Category';

  @override
  String taxoActualWeight(String percent) {
    return 'Actual: $percent%';
  }

  @override
  String taxoTargetWeight(String percent) {
    return 'Target: $percent%';
  }

  @override
  String taxoActionBuyAmount(String amount) {
    return 'Buy $amount';
  }

  @override
  String taxoActionSellAmount(String amount) {
    return 'Sell $amount';
  }

  @override
  String get taxoNameHintLabel => 'Name (e.g. Sectors, Currencies)';

  @override
  String get taxoNewCategoryTitle => 'New category';

  @override
  String get taxoCategoryNameLabel => 'Category name';

  @override
  String get taxoTargetWeightLabel => 'Target weight (%)';

  @override
  String get taxoTargetAllocationLabel => 'Target allocation (%)';

  @override
  String get taxoApplyPercentButton => 'Apply %';

  @override
  String get taxoAssignedSecurities => 'Assigned securities';

  @override
  String get taxoAssignedAccounts => 'Assigned cash accounts';

  @override
  String get taxoBuyOnlyTitle => 'Buy-only rebalancing (DCA)';

  @override
  String get taxoBuyOnlyDescription =>
      'Enter a new cash contribution: the app calculates how much to buy per category without selling.';

  @override
  String taxoAmountToInvestLabel(String currency) {
    return 'Amount to invest ($currency)';
  }

  @override
  String taxoWeightTransition(String current, String post, String target) {
    return '$current% → $post% (target $target%)';
  }

  @override
  String setInstalledVersion(String version) {
    return 'Installed version: v$version';
  }

  @override
  String get setCheckLatestReleaseHint =>
      'Check for the latest release on GitHub';

  @override
  String setNewVersionAvailable(String tag) {
    return 'New version available: $tag';
  }

  @override
  String setAppUpToDate(String tag) {
    return 'Your app is up to date ($tag)';
  }

  @override
  String setInstallTag(String tag) {
    return 'Install $tag';
  }

  @override
  String get setEncryptionSectionTitle =>
      'AES-256 Encryption & .portfolio Format';

  @override
  String get setEncryptedProtobufTitle => 'Encrypted with AES-256 + Protobuf';

  @override
  String get setEncryptedXmlTitle => 'Encrypted with AES-256 (XML)';

  @override
  String setUnencryptedFormatTitle(String format) {
    return 'Unencrypted ($format)';
  }

  @override
  String get setEncryptedProtobufSubtitle =>
      'Modern AES-256 encrypted binary format (fast, compact, PC compatible)';

  @override
  String get setEncryptedXmlSubtitle =>
      'AES-256 encrypted XML format (Portfolio Performance PC compatible)';

  @override
  String get setUnencryptedSubtitle =>
      'Unencrypted — enable AES-256 + Protobuf before syncing to the cloud';

  @override
  String get setAesProtobufActive => 'AES-256 + Protobuf (active)';

  @override
  String get setEncryptAesProtobuf => 'Encrypt AES-256 + Protobuf';

  @override
  String get setAesXmlActive => 'AES-256 XML (active)';

  @override
  String get setEncryptAesXml => 'Encrypt AES-256 (XML)';

  @override
  String get setBiometricRemoveEncryptionReason =>
      'Confirm your identity to remove AES-256 encryption';

  @override
  String get setVerificationCancelledEncryptionKept =>
      'Verification cancelled: encryption kept.';

  @override
  String get setConfirmCurrentAesPasswordTitle =>
      'Confirm current AES-256 password';

  @override
  String get setWrongPasswordEncryptionKept =>
      'Incorrect password: encryption kept.';

  @override
  String get setConvertedToZipSnack =>
      'File converted back to standard ZIP XML.';

  @override
  String get setConvertedToProtobufSnack =>
      'File converted back to standard Protobuf (PPPBV1).';

  @override
  String get setDecryptToZipButton => 'Decrypt (standard ZIP)';

  @override
  String get setDecryptToProtobufButton => 'Decrypt (standard Protobuf)';

  @override
  String setDriveConnectedAs(String email) {
    return 'Signed in: $email';
  }

  @override
  String get setDriveNotConnected => 'Not signed in to Google Drive';

  @override
  String get setDriveLinkedSubtitle => 'File linked to Google Drive';

  @override
  String get setLocalPortfolioOnly => 'Local portfolio only';

  @override
  String get setSignInButton => 'Sign in';

  @override
  String get setSyncButton => 'Sync';

  @override
  String get setOpenFromDriveButton => 'Open from Drive';

  @override
  String get setSignOutButton => 'Sign out';

  @override
  String get setAutoSyncDriveTitle => 'Auto-sync on launch';

  @override
  String get setAutoSyncDriveSubtitle =>
      'Automatically checks if the Drive (PC) file changed on launch';

  @override
  String get setWebDavSectionTitle => 'WebDAV / Nextcloud Sync';

  @override
  String setWebDavServerLabel(String url) {
    return 'Server: $url';
  }

  @override
  String get setWebDavNotConfigured =>
      'Not configured (Nextcloud, kDrive, NAS...)';

  @override
  String get setWebDavHttpsHint =>
      'HTTPS required • Credentials stored in hardware Keystore.';

  @override
  String get setConfigureWebDavButton => 'Configure WebDAV';

  @override
  String get setEditServerButton => 'Edit server';

  @override
  String get setWebDavUploadButton => 'Upload';

  @override
  String get setWebDavBrowseButton => 'Browse';

  @override
  String setPortfolioFilesSection(int count) {
    return '.portfolio Files ($count)';
  }

  @override
  String get setNewButton => 'New';

  @override
  String get setBadgeSafInPlace => 'SAF (In-Place)';

  @override
  String get setImportPortfolioShort => 'Import .portfolio';

  @override
  String get setExportShareShort => 'Export / Share';

  @override
  String get setOpenViaSafLongButton =>
      'Open via Android SAF (Syncthing / Nextcloud / Drive without OAuth)';

  @override
  String get setGenerateDemoPortfolio => 'Generate demo portfolio';

  @override
  String setLocalSnapshotsSection(int count) {
    return 'Local snapshots ($count/5)';
  }

  @override
  String get setLocalSnapshotCreatedSnack => 'Local snapshot created.';

  @override
  String get setBackupSnapshotButton => 'Back up';

  @override
  String get setSnapshotsEmptyInfo =>
      'The last 5 versions of your .portfolio file are archived automatically before each change.';

  @override
  String setSnapshotDateTimeAt(String date, String time) {
    return '$date at $time';
  }

  @override
  String setSnapshotItemTitle(String label) {
    return 'Snapshot from $label';
  }

  @override
  String setFileSizeKb(String kb) {
    return '$kb KB';
  }

  @override
  String get setSecurityAppearanceSection => 'Security, Appearance & Language';

  @override
  String get setFingerprintLockTitle => 'Fingerprint lock';

  @override
  String get setFingerprintLockSubtitle =>
      'Requires your fingerprint on launch and when returning to foreground';

  @override
  String get setStrictBiometricTitle => 'Strict biometrics only';

  @override
  String get setStrictBiometricSubtitle => 'Disables fallback to device PIN';

  @override
  String get setAutoLockInactivityLabel => 'Auto-lock (inactivity)';

  @override
  String get setInactivityNever => 'Never';

  @override
  String setInactivityMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get setBlockScreenshotsTitle =>
      'Block screenshots & app switcher preview';

  @override
  String get setBlockScreenshotsSubtitle =>
      'Enables Android FLAG_SECURE and background privacy screen';

  @override
  String get setIosPrivacyShieldTitle =>
      'App switcher & screen recording shield';

  @override
  String get setIosPrivacyShieldSubtitle =>
      'Hides balances in the app switcher and during screen recording/AirPlay (iOS does not block still screenshots)';

  @override
  String get setDiscreetModeSubtitle =>
      'Hides currency amounts (% remain visible)';

  @override
  String get setDiscreetOnLaunchTitle => 'Discreet mode on launch';

  @override
  String get setDiscreetOnLaunchSubtitle =>
      'Always starts the app with amounts hidden';

  @override
  String get setShakeToToggleTitle => 'Shake to hide / show';

  @override
  String get setShakeToToggleSubtitle =>
      'Shake your phone to toggle discreet mode';

  @override
  String get setWidgetDiscreetTitle => 'Discreet Android widget (% only)';

  @override
  String get setWidgetDiscreetSubtitle =>
      'Shows sparkline chart and % without currency amount';

  @override
  String get setThemeLabel => 'Theme';

  @override
  String get setLanguageAuto => 'Auto';

  @override
  String get setDiagDialogTitle => 'Diagnostics log (anonymized)';

  @override
  String get setDiagClearedSnack => 'Log cleared.';

  @override
  String get setDiagCopiedSnack => 'Log copied to clipboard.';

  @override
  String get setFormatPlainXml => 'Plain XML';

  @override
  String get setEncryptProtobufDialogTitle => 'Encrypt with AES-256 + Protobuf';

  @override
  String get setEncryptXmlDialogTitle => 'Encrypt file with AES-256';

  @override
  String get setEncryptedKeystoreSnack =>
      'Portfolio encrypted with AES-256 and password secured in Keystore.';

  @override
  String get setPasswordLabel => 'Password';

  @override
  String get setConfirmPasswordLabel => 'Confirm password';

  @override
  String get setPasswordMinLengthError => 'Minimum 4 characters.';

  @override
  String get setPasswordMismatchError => 'Passwords do not match.';

  @override
  String get setWebDavDialogTitle => 'WebDAV Server (HTTPS)';

  @override
  String get setWebDavUrlLabel => 'WebDAV folder URL (https://...)';

  @override
  String get setWebDavUrlHint =>
      'https://cloud.example.com/remote.php/dav/files/user/Portfolio/';

  @override
  String get setWebDavUserLabel => 'Username';

  @override
  String get setWebDavPasswordLabel => 'Password / App Password';

  @override
  String get setWebDavHttpsRequiredSnack =>
      'Security: only an encrypted HTTPS URL is allowed.';

  @override
  String get setWebDavSavedSnack => 'WebDAV server saved to secure vault.';

  @override
  String get setRestoreSnapshotTitle => 'Restore this snapshot?';

  @override
  String setRestoreSnapshotBody(String label) {
    return 'Your current portfolio will be backed up automatically before restoring the version from $label.';
  }

  @override
  String setSnapshotRestoredSnack(String label) {
    return 'Snapshot from $label restored successfully.';
  }

  @override
  String setSnapshotRestoreErrorSnack(String error) {
    return 'Unable to restore: $error';
  }

  @override
  String setWebDavUploadSuccessSnack(String fileName) {
    return 'Uploaded successfully to WebDAV ($fileName).';
  }

  @override
  String get setWebDavConflictTitle => 'WebDAV Conflict (HTTP 412)';

  @override
  String setWebDavConflictBody(String message) {
    return '$message\n\nWould you like to reload the remote version or force upload from mobile?';
  }

  @override
  String get setWebDavReloadRemoteButton => 'Reload WebDAV';

  @override
  String get setWebDavForceUploadButton => 'Force upload';

  @override
  String get setWebDavEncryptedTitle => 'Encrypted WebDAV file';

  @override
  String get setWebDavReloadedSnack =>
      'WebDAV version reloaded into this portfolio.';

  @override
  String setWebDavReloadErrorSnack(String error) {
    return 'WebDAV reload error: $error';
  }

  @override
  String setWebDavErrorSnack(String error) {
    return 'WebDAV error: $error';
  }

  @override
  String get setWebDavNoFilesSnack =>
      'No .portfolio files found in this WebDAV folder.';

  @override
  String get setBiometricDisableReason =>
      'Confirm your identity to disable biometric lock';

  @override
  String get setBiometricDisableCancelledSnack =>
      'Verification cancelled: lock remains active.';

  @override
  String get setBiometricDisabledSnack => 'Biometric lock disabled.';

  @override
  String get setBiometricPlatformOnlySnack =>
      'Fingerprint lock is available on Android and iOS.';

  @override
  String get setBiometricNotConfiguredSnack =>
      'No fingerprint or biometric security configured on this device.';

  @override
  String get setBiometricEnableReason =>
      'Confirm your fingerprint to enable lock';

  @override
  String get setBiometricEnabledSnack => 'Fingerprint lock enabled.';

  @override
  String get setBiometricEnableCancelledSnack =>
      'Verification cancelled: lock was not enabled.';

  @override
  String get setDrivePlatformOnlySnack =>
      'Native Google Sign-In is available on Android & iOS. On Linux, use WebDAV or Import/Export.';

  @override
  String setDriveConnectedSnack(String email) {
    return 'Signed in to Google Drive ($email)';
  }

  @override
  String get setDriveSignInCancelledSnack =>
      'Sign-in cancelled or Google Cloud Client ID not configured yet (see docs/GOOGLE_DRIVE_SETUP.md).';

  @override
  String get setDriveNoFilesSnack =>
      'No .portfolio or .xml files found on Google Drive.';

  @override
  String setModifiedAtLabel(String date) {
    return 'Modified: $date';
  }

  @override
  String setDriveErrorSnack(String error) {
    return 'Google Drive error: $error';
  }

  @override
  String get setSyncConflictTitle => 'Sync conflict';

  @override
  String setSyncConflictBody(String message) {
    return '$message\n\nChoose how to resolve this conflict without losing data:';
  }

  @override
  String get setSyncConflictSaveCopyButton => 'Save as Drive copy';

  @override
  String get setSyncConflictKeepPcButton => 'Keep PC version (Drive)';

  @override
  String get setDriveBackupCopyUploadedSnack =>
      'Backup copy uploaded to Google Drive.';

  @override
  String get setImportReadErrorSnack => 'Unable to read the selected file.';

  @override
  String get setEncryptedPortfolioTitle => 'Encrypted .portfolio file';

  @override
  String setPortfolioSafLinkedSnack(String name) {
    return 'Portfolio \"$name\" linked live via Android SAF!';
  }

  @override
  String setPortfolioImportedSnack(String name) {
    return 'Portfolio \"$name\" imported successfully.';
  }

  @override
  String setImportFailedSnack(String error) {
    return 'Import failed: $error';
  }

  @override
  String get setRenamePortfolioTitle => 'Rename .portfolio file';

  @override
  String get setNewNameLabel => 'New name';

  @override
  String get setNewNameHint => 'e.g. My Portfolio';

  @override
  String setRenamedSnack(String name) {
    return 'Renamed to \"$name\".';
  }

  @override
  String get setNewPortfolioDialogTitle => 'New .portfolio file';

  @override
  String get setBaseCurrencyLabel => 'Base currency';

  @override
  String setUpdateAvailableSnack(String tag) {
    return 'New version available: $tag!';
  }

  @override
  String setAlreadyUpToDateSnack(String version) {
    return 'Already up to date (v$version).';
  }

  @override
  String setUpdateCheckErrorSnack(String error) {
    return 'Update check error: $error';
  }

  @override
  String get setPreparingDownloadStatus => 'Preparing download...';

  @override
  String get ctrlWidgetDiscreetPerf => 'Discreet Mode • TTWROR';

  @override
  String ctrlSaveFailedError(String error) {
    return 'Save failed: $error';
  }

  @override
  String ctrlSafError(String error) {
    return 'SAF error: $error';
  }

  @override
  String ctrlReplaceError(String error) {
    return 'Replace error: $error';
  }

  @override
  String ctrlImportError(String error) {
    return 'Import error: $error';
  }

  @override
  String get ctrlNoActivePortfolio => 'No active portfolio.';

  @override
  String ctrlSyncError(String error) {
    return 'Sync error: $error';
  }

  @override
  String get ctrlDrivePcVersionRestored =>
      'PC version (Google Drive) restored to this portfolio.';

  @override
  String ctrlDriveError(String error) {
    return 'Drive error: $error';
  }

  @override
  String get dataSafConflictMessage =>
      'SAF conflict detected: the linked file (Syncthing/Nextcloud/PC) was modified since it was opened. Your local changes are preserved.';

  @override
  String get dataDrivePleaseSignIn => 'Please sign in to Google Drive.';

  @override
  String dataDriveUploadedFile(String name) {
    return 'File uploaded to Google Drive ($name).';
  }

  @override
  String get dataDriveUpToDate => 'Already up to date with Google Drive.';

  @override
  String get dataDriveConflictDetected =>
      'Conflict detected: the file was modified on both PC (Google Drive) and this phone.';

  @override
  String get dataDriveDownloadedNewer =>
      'Newer version downloaded from Google Drive.';

  @override
  String get dataDriveChangesSaved => 'Changes saved to Google Drive.';

  @override
  String get dataUpdateFetchingSha => 'Fetching SHA-256 checksum...';

  @override
  String dataUpdateDownloadingFile(String fileName) {
    return 'Downloading $fileName...';
  }

  @override
  String dataUpdateDownloadingProgress(String percent, String mb) {
    return 'Downloading $percent% ($mb MB)...';
  }

  @override
  String get dataUpdateVerifyingSha => 'Verifying SHA-256 integrity...';

  @override
  String get dataUpdateLaunchingInstaller => 'Launching Android installer...';

  @override
  String get dashChartModeIrr => 'IRR %';

  @override
  String get perfIrrChartTitle => 'IRR Evolution (%)';

  @override
  String get dashRecoveryPasswordTitle => 'Password Required';

  @override
  String get dashRecoveryPasswordSubtitle =>
      'The password for this encrypted portfolio is missing, invalid, or was changed (e.g., on Desktop / SAF).';

  @override
  String get dashRecoveryErrorTitle => 'Unable to Open Portfolio';

  @override
  String get dashRecoveryErrorSubtitle =>
      'The file may be corrupted, incomplete, or unreadable. You can retry, restore a local backup snapshot, or switch portfolios.';

  @override
  String get dashRecoveryErrorDetailsLabel => 'Error details';

  @override
  String get dashRecoveryRetryButton => 'Retry';

  @override
  String get dashRecoverySwitchPortfolioButton => 'Switch Portfolio';

  @override
  String get dashRecoveryRestoreBackupButton => 'Local backups (.bak)';

  @override
  String get dashRecoveryNoBackupsAvailable =>
      'No local backup snapshots (.bak) available for this portfolio.';

  @override
  String get dashRecoveryOpenSettingsButton => 'Open Settings';

  @override
  String get setCrossFormatWarningTitle => 'XML ↔ Protobuf Conversion';

  @override
  String setCrossFormatWarningBody(String fields) {
    return 'Converting between XML and Protobuf cannot preserve format-specific Portfolio Performance Desktop data ($fields). A local backup (.bak) of the original file will be created automatically.\n\nTo keep all desktop metadata losslessly, encrypt using the same format family.';
  }

  @override
  String get setCrossFormatConvertAnywayButton => 'Convert Anyway';

  @override
  String setFormatConvertErrorSnack(String error) {
    return 'Format conversion failed: $error';
  }

  @override
  String get setPersistQuotesTitle => 'Write fetched quotes to portfolio file';

  @override
  String get setPersistQuotesSubtitle =>
      'Off by default (stored in local cache only) to avoid sync conflicts with Portfolio Performance Desktop';

  @override
  String get setDeletePortfolioTitle => 'Delete portfolio?';

  @override
  String setDeletePortfolioBody(String name) {
    return 'This will permanently delete \"$name\", its local backup snapshots, and its stored encryption password from this device.';
  }

  @override
  String get accDeleteWatchlistTitle => 'Delete watchlist?';

  @override
  String accDeleteWatchlistBody(String name) {
    return 'Remove watchlist \"$name\" from this portfolio?';
  }

  @override
  String get alertDeleteTitle => 'Delete price alert?';

  @override
  String alertDeleteBody(String name) {
    return 'Remove the price alert for \"$name\"?';
  }

  @override
  String get dataDriveDisabledInFoss =>
      'Google Drive sync is disabled in FOSS builds.';

  @override
  String get dataDriveIosNotConfigured =>
      'Google Sign-In is not configured on this iOS device (missing GIDClientID / CFBundleURLTypes).';

  @override
  String setAndroidOnlyHint(String subtitle) {
    return '$subtitle (Android only)';
  }

  @override
  String get alertAndroidOnlyBanner =>
      'Native push & background alerts are only supported on Android. Alerts remain visible in-app on this platform.';

  @override
  String get diagEmptyLogPlaceholder => 'No events logged.';

  @override
  String get unknownSecurity => 'Unknown security';

  @override
  String get setLocalSnapshotFailedSnack => 'Unable to create local snapshot.';

  @override
  String get conflictDiffCompareButton => 'Compare changes';

  @override
  String get conflictDiffTitle => 'Compare Sync Changes';

  @override
  String get conflictDiffLoading => 'Comparing local and remote portfolios...';

  @override
  String conflictDiffLoadError(String error) {
    return 'Unable to compare changes: $error';
  }

  @override
  String get conflictDiffRemoteUnavailable =>
      'The remote file is unavailable for comparison.';

  @override
  String get conflictDiffRemotePasswordTitle => 'Remote file password';

  @override
  String get conflictDiffLocalPasswordTitle => 'Local file password';

  @override
  String get conflictDiffSourceDrive => 'Google Drive';

  @override
  String get conflictDiffSourceWebDav => 'WebDAV';

  @override
  String get conflictDiffSourceSaf => 'Android SAF';

  @override
  String get conflictDiffLocalCopyTag => 'Local Copy';

  @override
  String conflictDiffSavedCopyAndPulledSnack(String copyName) {
    return 'Saved local copy \"$copyName\" and pulled remote version.';
  }

  @override
  String conflictDiffSummaryCounts(
    int localCount,
    int remoteCount,
    int modifiedCount,
  ) {
    return 'Local: +$localCount tx, Remote: +$remoteCount tx, $modifiedCount modified';
  }

  @override
  String conflictDiffSummaryEntities(int count) {
    return '$count other portfolio item change(s) (accounts, securities, plans…)';
  }

  @override
  String get conflictDiffNetWealthDelta => 'Net Wealth Delta (Local − Remote)';

  @override
  String conflictDiffLocalWealthLabel(String amount) {
    return 'Local: $amount';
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
    return 'Base currency: $localCurrency (local) vs $remoteCurrency (remote)';
  }

  @override
  String get conflictDiffNoDifferences =>
      'No material differences detected between local and remote files.';

  @override
  String get conflictDiffNoChangesInTab => 'No changes in this category.';

  @override
  String conflictDiffTabAll(int count) {
    return 'All ($count)';
  }

  @override
  String conflictDiffTabLocal(int count) {
    return 'Local ($count)';
  }

  @override
  String conflictDiffTabRemote(int count) {
    return 'Remote ($count)';
  }

  @override
  String conflictDiffTabModified(int count) {
    return 'Modified ($count)';
  }

  @override
  String get conflictDiffBadgeLocalOnly => 'Local only';

  @override
  String get conflictDiffBadgeRemoteOnly => 'Remote only';

  @override
  String get conflictDiffBadgeModified => 'Modified';

  @override
  String conflictDiffSectionTransactions(int count) {
    return 'Transactions ($count)';
  }

  @override
  String conflictDiffSectionAccounts(int count) {
    return 'Accounts ($count)';
  }

  @override
  String conflictDiffSectionPortfolios(int count) {
    return 'Portfolios ($count)';
  }

  @override
  String conflictDiffSectionSecurities(int count) {
    return 'Securities ($count)';
  }

  @override
  String conflictDiffSectionPlans(int count) {
    return 'Investment Plans ($count)';
  }

  @override
  String conflictDiffSectionWatchlists(int count) {
    return 'Watchlists ($count)';
  }

  @override
  String get conflictDiffActionKeepLocal => 'Keep Local';

  @override
  String get conflictDiffActionKeepRemote => 'Keep Remote';

  @override
  String get conflictDiffActionSaveCopyPullRemote =>
      'Save Local Copy & Pull Remote';

  @override
  String get conflictDiffFieldName => 'Name';

  @override
  String get conflictDiffFieldCurrency => 'Currency';

  @override
  String get conflictDiffFieldCashBalance => 'Cash balance';

  @override
  String get conflictDiffFieldRetired => 'Status';

  @override
  String get conflictDiffFieldNote => 'Note';

  @override
  String get conflictDiffFieldRefAccount => 'Reference account';

  @override
  String get conflictDiffFieldTicker => 'Ticker';

  @override
  String get conflictDiffFieldIsin => 'ISIN';

  @override
  String get conflictDiffFieldWkn => 'WKN';

  @override
  String get conflictDiffFieldFeed => 'Quote feed';

  @override
  String get conflictDiffFieldPersistedPrices => 'Persisted prices';

  @override
  String get conflictDiffFieldDate => 'Date';

  @override
  String get conflictDiffFieldType => 'Type';

  @override
  String get conflictDiffFieldSecurity => 'Security';

  @override
  String get conflictDiffFieldShares => 'Shares';

  @override
  String get conflictDiffFieldAmount => 'Amount';

  @override
  String get conflictDiffFieldFees => 'Fees';

  @override
  String get conflictDiffFieldTaxes => 'Taxes';

  @override
  String get conflictDiffFieldOwner => 'Account / Portfolio';

  @override
  String get conflictDiffFieldInterval => 'Interval';

  @override
  String get conflictDiffFieldAutoGenerate => 'Auto-generate';

  @override
  String get conflictDiffStatusActive => 'Active';

  @override
  String get conflictDiffStatusRetired => 'Retired';

  @override
  String conflictDiffIntervalMonths(int months) {
    return 'Every $months mo.';
  }

  @override
  String conflictDiffPersistedPriceUpdates(int count) {
    return '$count price point(s) changed';
  }

  @override
  String conflictDiffWatchlistLocalOnly(String names) {
    return 'Local only: $names';
  }

  @override
  String conflictDiffWatchlistRemoteOnly(String names) {
    return 'Remote only: $names';
  }

  @override
  String conflictDiffWatchlistCount(int count) {
    return '$count security(ies)';
  }

  @override
  String conflictDiffSharesCount(String count) {
    return '$count shares';
  }
}
