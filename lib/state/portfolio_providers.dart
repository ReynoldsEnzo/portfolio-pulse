import 'dart:io';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/formatting/formatters.dart';
import '../core/security/biometric_lock_service.dart';
import '../core/security/native_bridge.dart';
import '../core/security/secure_vault_service.dart';
import '../data/quotes/quote_service.dart';
import '../data/storage/portfolio_storage.dart';
import '../data/sync/google_drive_sync_service.dart';
import '../data/sync/webdav_sync_service.dart';
import '../data/update/github_update_service.dart';
import '../domain/engine/portfolio_analytics.dart';
import '../domain/models/portfolio_models.dart';
import '../domain/parser/portfolio_xml_codec.dart';

// =============================================================================
// APP SETTINGS (Theme, Locale, Discreet Mode)
// =============================================================================

class AppSettingsState {
  final ThemeMode themeMode;
  final Locale? locale; // null = system default
  final bool discreetMode;
  final bool biometricLockEnabled;
  final bool biometricStrictOnly;
  final bool screenshotProtectionEnabled;
  final int inactivityTimeoutMinutes; // 0 = disabled, 1, 5, 15
  final bool isLoaded;

  const AppSettingsState({
    this.themeMode = ThemeMode.dark,
    this.locale,
    this.discreetMode = false,
    this.biometricLockEnabled = false,
    this.biometricStrictOnly = false,
    this.screenshotProtectionEnabled = true,
    this.inactivityTimeoutMinutes = 5,
    this.isLoaded = false,
  });

  AppSettingsState copyWith({
    ThemeMode? themeMode,
    Locale? locale,
    bool clearLocale = false,
    bool? discreetMode,
    bool? biometricLockEnabled,
    bool? biometricStrictOnly,
    bool? screenshotProtectionEnabled,
    int? inactivityTimeoutMinutes,
    bool? isLoaded,
  }) {
    return AppSettingsState(
      themeMode: themeMode ?? this.themeMode,
      locale: clearLocale ? null : (locale ?? this.locale),
      discreetMode: discreetMode ?? this.discreetMode,
      biometricLockEnabled: biometricLockEnabled ?? this.biometricLockEnabled,
      biometricStrictOnly: biometricStrictOnly ?? this.biometricStrictOnly,
      screenshotProtectionEnabled:
          screenshotProtectionEnabled ?? this.screenshotProtectionEnabled,
      inactivityTimeoutMinutes:
          inactivityTimeoutMinutes ?? this.inactivityTimeoutMinutes,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

class AppSettingsNotifier extends StateNotifier<AppSettingsState> {
  AppSettingsNotifier() : super(const AppSettingsState()) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final themeStr = prefs.getString('app_theme_mode') ?? 'dark';
    final localeStr = prefs.getString('app_locale');
    final discreet = prefs.getBool('app_discreet_mode') ?? false;
    final biometricLock = prefs.getBool('app_biometric_lock') ?? false;
    final biometricStrict = prefs.getBool('app_biometric_strict') ?? false;
    final screenshotProtection = prefs.getBool('app_screenshot_protection') ?? true;
    final timeoutMin = prefs.getInt('app_inactivity_timeout') ?? 5;

    final themeMode = switch (themeStr) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
    state = AppSettingsState(
      themeMode: themeMode,
      locale: localeStr != null && localeStr.isNotEmpty ? Locale(localeStr) : null,
      discreetMode: discreet,
      biometricLockEnabled: biometricLock,
      biometricStrictOnly: biometricStrict,
      screenshotProtectionEnabled: screenshotProtection,
      inactivityTimeoutMinutes: timeoutMin,
      isLoaded: true,
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_theme_mode', mode.name);
  }

  Future<void> setLocale(Locale? locale) async {
    state = state.copyWith(locale: locale, clearLocale: locale == null);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_locale', locale?.languageCode ?? '');
  }

  Future<void> toggleDiscreetMode() async {
    final next = !state.discreetMode;
    state = state.copyWith(discreetMode: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_discreet_mode', next);
  }

  Future<void> setBiometricLockEnabled(bool enabled) async {
    state = state.copyWith(biometricLockEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_biometric_lock', enabled);
  }

  Future<void> setBiometricStrictOnly(bool strict) async {
    state = state.copyWith(biometricStrictOnly: strict);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_biometric_strict', strict);
  }

  Future<void> setScreenshotProtection(bool enabled) async {
    state = state.copyWith(screenshotProtectionEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_screenshot_protection', enabled);
    await NativeBridge.setFlagSecure(enabled);
  }

  Future<void> setInactivityTimeout(int minutes) async {
    state = state.copyWith(inactivityTimeoutMinutes: minutes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('app_inactivity_timeout', minutes);
  }
}

final appSettingsProvider =
    StateNotifierProvider<AppSettingsNotifier, AppSettingsState>((ref) => AppSettingsNotifier());

// =============================================================================
// REPOSITORIES & SERVICES
// =============================================================================

final storageRepositoryProvider = Provider((ref) => PortfolioStorageRepository());
final liveQuoteServiceProvider = Provider((ref) => LiveQuoteService());
final driveSyncServiceProvider = Provider((ref) => GoogleDriveSyncService());
final webDavSyncServiceProvider = Provider((ref) => WebDavSyncService());
final githubUpdateServiceProvider = Provider((ref) => GitHubUpdateService());
final biometricLockServiceProvider = Provider((ref) => BiometricLockService());
final secureVaultProvider = Provider((ref) => SecureVaultService());

// =============================================================================
// ACTIVE PORTFOLIO STATE & CONTROLLER
// =============================================================================

class PortfolioState {
  final bool isLoading;
  final bool isUpdatingQuotes;
  final bool isSyncing;
  final PortfolioClient? client;
  final PortfolioFileEntry? activeEntry;
  final List<PortfolioFileEntry> entries;
  final ReportingPeriod period;
  final DateTime? customStartDate;
  final int revision; // incremented on every mutation to trigger derived recomputes
  final String? errorMessage;

  const PortfolioState({
    this.isLoading = true,
    this.isUpdatingQuotes = false,
    this.isSyncing = false,
    this.client,
    this.activeEntry,
    this.entries = const [],
    this.period = ReportingPeriod.p1Y,
    this.customStartDate,
    this.revision = 0,
    this.errorMessage,
  });

  PortfolioState copyWith({
    bool? isLoading,
    bool? isUpdatingQuotes,
    bool? isSyncing,
    PortfolioClient? client,
    PortfolioFileEntry? activeEntry,
    List<PortfolioFileEntry>? entries,
    ReportingPeriod? period,
    DateTime? customStartDate,
    int? revision,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PortfolioState(
      isLoading: isLoading ?? this.isLoading,
      isUpdatingQuotes: isUpdatingQuotes ?? this.isUpdatingQuotes,
      isSyncing: isSyncing ?? this.isSyncing,
      client: client ?? this.client,
      activeEntry: activeEntry ?? this.activeEntry,
      entries: entries ?? this.entries,
      period: period ?? this.period,
      customStartDate: customStartDate ?? this.customStartDate,
      revision: revision ?? this.revision,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class PortfolioController extends StateNotifier<PortfolioState> {
  final PortfolioStorageRepository _storage;
  final LiveQuoteService _quotes;
  final GoogleDriveSyncService _drive;
  final SecureVaultService _vault;
  String? _activePassword;

  PortfolioController(
    this._storage,
    this._quotes,
    this._drive, {
    SecureVaultService? vault,
    bool autoInit = true,
  })  : _vault = vault ?? SecureVaultService(),
        super(const PortfolioState()) {
    if (autoInit) {
      initialize();
    }
  }

  Future<void> initialize() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      var entries = await _storage.listEntries();
      if (entries.isEmpty) {
        final (demoEntry, demoClient) = await _storage.createDemoPortfolio();
        entries = [demoEntry];
        state = state.copyWith(
          isLoading: false,
          client: demoClient,
          activeEntry: demoEntry,
          entries: entries,
          revision: state.revision + 1,
        );
        return;
      }

      final activeId = await _storage.getActivePortfolioId();
      final selected = entries.firstWhere(
        (e) => e.id == activeId,
        orElse: () => entries.first,
      );
      final savedPwd = selected.format.isEncrypted
          ? await _vault.readPortfolioPassword(selected.id)
          : null;
      _activePassword = savedPwd;
      final decoded = await _storage.loadFromEntry(selected, password: savedPwd);
      state = state.copyWith(
        isLoading: false,
        client: decoded.client,
        activeEntry: selected,
        entries: entries,
        revision: state.revision + 1,
      );
      _syncHomeWidget(decoded.client, selected);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  void _syncHomeWidget(PortfolioClient client, PortfolioFileEntry entry) {
    try {
      final stmt = PortfolioAnalyticsEngine.computeStatementOfAssets(client);
      final now = DateTime.now();
      final start = PortfolioAnalyticsEngine.resolvePeriodStart(client, state.period, now);
      final perf = PortfolioAnalyticsEngine.computePerformance(client, startDate: start, endDate: now);
      NativeBridge.updateHomeWidget(
        name: entry.name,
        wealth: AppFormatters.currency(stmt.totalWealthBase, currencyCode: stmt.baseCurrency),
        perf: 'TTWROR ${AppFormatters.percent(perf.ttwror)}',
        updated: AppFormatters.dateShort(now),
      );
    } catch (_) {}
  }

  void setPeriod(ReportingPeriod period) {
    state = state.copyWith(period: period);
  }

  void setCustomStartDate(DateTime startDate) {
    state = state.copyWith(
      period: ReportingPeriod.custom,
      customStartDate: DateTime(startDate.year, startDate.month, startDate.day),
    );
  }

  Future<void> _persistMutation({bool markUnsynced = true}) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;
    final updatedEntry = await _storage.saveClient(
      entry,
      client,
      password: _activePassword,
      markUnsynced: markUnsynced,
    );
    final entries = await _storage.listEntries();
    state = state.copyWith(
      activeEntry: updatedEntry,
      entries: entries,
      revision: state.revision + 1,
    );
    _syncHomeWidget(client, updatedEntry);
  }

  /// Changes the storage format of the active portfolio (e.g. ZIP -> AES-256 Encrypted XML
  /// or Binary Protobuf) and saves the password in the hardware-backed Keystore/Keychain.
  Future<void> convertActivePortfolioFormat({
    required PortfolioFileFormat targetFormat,
    String? password,
  }) async {
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || entry == null) return;

    final updatedEntry = entry.copyWith(format: targetFormat);
    if (targetFormat.isEncrypted) {
      if (password == null || password.isEmpty) {
        throw ArgumentError('Password required for AES-256 encryption');
      }
      _activePassword = password;
      await _vault.savePortfolioPassword(entry.id, password);
    } else {
      _activePassword = null;
      await _vault.deletePortfolioPassword(entry.id);
    }

    final saved = await _storage.saveClient(
      updatedEntry,
      client,
      password: _activePassword,
      markUnsynced: true,
    );
    final entries = await _storage.listEntries();
    state = state.copyWith(
      activeEntry: saved,
      entries: entries,
      revision: state.revision + 1,
    );
  }

  // ---------------------------------------------------------------------------
  // PORTFOLIO FILE MANAGEMENT
  // ---------------------------------------------------------------------------

  Future<void> switchPortfolio(PortfolioFileEntry entry, {String? password}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final pwd = password ??
          (entry.format.isEncrypted ? await _vault.readPortfolioPassword(entry.id) : null);
      final decoded = await _storage.loadFromEntry(entry, password: pwd);
      _activePassword = pwd;
      if (pwd != null && entry.format.isEncrypted) {
        await _vault.savePortfolioPassword(entry.id, pwd);
      }
      await _storage.setActivePortfolioId(entry.id);
      state = state.copyWith(
        isLoading: false,
        client: decoded.client,
        activeEntry: entry,
        revision: state.revision + 1,
      );
      _syncHomeWidget(decoded.client, entry);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> importPortfolioBytes({
    required String name,
    required Uint8List bytes,
    String? password,
    String? driveFileId,
    String? driveMd5,
    DateTime? driveModifiedTime,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final (entry, client) = await _storage.importBytes(
        displayName: name,
        bytes: bytes,
        password: password,
        driveFileId: driveFileId,
        driveMd5: driveMd5,
        driveModifiedTime: driveModifiedTime,
      );
      _activePassword = password;
      if (password != null && entry.format.isEncrypted) {
        await _vault.savePortfolioPassword(entry.id, password);
      }
      final entries = await _storage.listEntries();
      state = state.copyWith(
        isLoading: false,
        client: client,
        activeEntry: entry,
        entries: entries,
        revision: state.revision + 1,
      );
      _syncHomeWidget(client, entry);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: 'Erreur d\'import : $e');
      rethrow;
    }
  }

  Future<void> createBlankPortfolio(String name, String baseCurrency) async {
    final (entry, client) = await _storage.createBlankPortfolio(name, baseCurrency: baseCurrency);
    final entries = await _storage.listEntries();
    state = state.copyWith(
      client: client,
      activeEntry: entry,
      entries: entries,
      revision: state.revision + 1,
    );
  }

  Future<void> loadNewDemoPortfolio() async {
    final (entry, client) = await _storage.createDemoPortfolio();
    final entries = await _storage.listEntries();
    state = state.copyWith(
      client: client,
      activeEntry: entry,
      entries: entries,
      revision: state.revision + 1,
    );
  }

  Future<void> renamePortfolioFile(PortfolioFileEntry entry, String newName) async {
    final updated = await _storage.renameEntry(entry, newName);
    final entries = await _storage.listEntries();
    final isActive = state.activeEntry?.id == entry.id;
    state = state.copyWith(
      activeEntry: isActive ? updated : state.activeEntry,
      entries: entries,
    );
    if (isActive && state.client != null) {
      _syncHomeWidget(state.client!, updated);
    }
  }

  Future<void> deletePortfolioFile(PortfolioFileEntry entry) async {
    await _storage.deleteEntry(entry);
    final remaining = await _storage.listEntries();
    if (remaining.isEmpty) {
      await loadNewDemoPortfolio();
      return;
    }
    if (state.activeEntry?.id == entry.id) {
      await switchPortfolio(remaining.first);
    }
    state = state.copyWith(entries: remaining);
  }

  // ---------------------------------------------------------------------------
  // TRANSACTIONS CRUD
  // ---------------------------------------------------------------------------

  Future<void> addBuyOrSell({
    required Portfolio portfolio,
    Account? account,
    required Security security,
    required DateTime date,
    required PortfolioTransactionType type,
    required double shares,
    required double totalAmount,
    required String currencyCode,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    PortfolioTransaction? existingTx,
  }) async {
    final client = state.client;
    if (client == null) return;

    // If editing an existing transaction, remove old version cleanly first
    if (existingTx != null) {
      await deletePortfolioTransaction(portfolio, existingTx, persist: false);
    }

    final units = <TransactionUnit>[];
    if (fees > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(fees),
      ));
    }
    if (taxes > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(taxes),
      ));
    }

    final pTx = PortfolioTransaction(
      uuid: existingTx?.uuid,
      date: date,
      currencyCode: currencyCode,
      amountRaw: PpScale.doubleToAmount(totalAmount),
      sharesRaw: PpScale.doubleToShares(shares),
      type: type,
      securityUuid: security.uuid,
      note: note,
      units: units,
      updatedAt: DateTime.now(),
    );

    if ((type == PortfolioTransactionType.buy || type == PortfolioTransactionType.sell) &&
        account != null) {
      final aTx = AccountTransaction(
        date: date,
        currencyCode: currencyCode,
        amountRaw: PpScale.doubleToAmount(totalAmount),
        sharesRaw: PpScale.doubleToShares(shares),
        type: type == PortfolioTransactionType.buy
            ? AccountTransactionType.buy
            : AccountTransactionType.sell,
        securityUuid: security.uuid,
        note: note,
        updatedAt: DateTime.now(),
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.buySell,
        portfolioUuid: portfolio.uuid,
        portfolioTransactionUuid: pTx.uuid,
        accountUuid: account.uuid,
        accountTransactionUuid: aTx.uuid,
      );
      pTx.crossEntry = cross;
      aTx.crossEntry = cross;
      account.transactions.add(aTx);
    }

    portfolio.transactions.add(pTx);
    await _persistMutation();
  }

  Future<void> addAccountTransaction({
    required Account account,
    required DateTime date,
    required AccountTransactionType type,
    required double amount,
    String? securityUuid,
    double shares = 0.0,
    double fees = 0.0,
    double taxes = 0.0,
    String? note,
    Account? transferTargetAccount,
    AccountTransaction? existingTx,
  }) async {
    final client = state.client;
    if (client == null) return;

    if (existingTx != null) {
      await deleteAccountTransaction(account, existingTx, persist: false);
    }

    final units = <TransactionUnit>[];
    if (fees > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.fee,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(fees),
      ));
    }
    if (taxes > 0) {
      units.add(TransactionUnit(
        type: TransactionUnitType.tax,
        currencyCode: account.currencyCode,
        amountRaw: PpScale.doubleToAmount(taxes),
      ));
    }

    final tx = AccountTransaction(
      uuid: existingTx?.uuid,
      date: date,
      currencyCode: account.currencyCode,
      amountRaw: PpScale.doubleToAmount(amount),
      sharesRaw: PpScale.doubleToShares(shares),
      type: type,
      securityUuid: securityUuid,
      note: note,
      units: units,
      updatedAt: DateTime.now(),
    );

    if (type == AccountTransactionType.transferOut && transferTargetAccount != null) {
      final targetAmt = client.convertCurrency(
        amount,
        account.currencyCode,
        transferTargetAccount.currencyCode,
        date,
      );
      final inTx = AccountTransaction(
        date: date,
        currencyCode: transferTargetAccount.currencyCode,
        amountRaw: PpScale.doubleToAmount(targetAmt),
        type: AccountTransactionType.transferIn,
        note: note,
        updatedAt: DateTime.now(),
      );
      final cross = CrossEntryRef(
        type: CrossEntryType.accountTransfer,
        accountFromUuid: account.uuid,
        accountFromTxUuid: tx.uuid,
        accountToUuid: transferTargetAccount.uuid,
        accountToTxUuid: inTx.uuid,
      );
      tx.crossEntry = cross;
      inTx.crossEntry = cross;
      transferTargetAccount.transactions.add(inTx);
    }

    account.transactions.add(tx);
    await _persistMutation();
  }

  Future<void> deletePortfolioTransaction(
    Portfolio portfolio,
    PortfolioTransaction tx, {
    bool persist = true,
  }) async {
    portfolio.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null && state.client != null) {
      if (cross.type == CrossEntryType.buySell && cross.accountUuid != null) {
        final acc = state.client!.findAccountByUuid(cross.accountUuid);
        acc?.transactions.removeWhere((t) => t.uuid == cross.accountTransactionUuid);
      } else if (cross.type == CrossEntryType.portfolioTransfer) {
        final otherPortUuid = cross.portfolioFromTxUuid == tx.uuid
            ? cross.portfolioToUuid
            : cross.portfolioFromUuid;
        final otherTxUuid = cross.portfolioFromTxUuid == tx.uuid
            ? cross.portfolioToTxUuid
            : cross.portfolioFromTxUuid;
        state.client!
            .findPortfolioByUuid(otherPortUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
    }
    if (persist) await _persistMutation();
  }

  Future<void> deleteAccountTransaction(
    Account account,
    AccountTransaction tx, {
    bool persist = true,
  }) async {
    account.transactions.removeWhere((t) => t.uuid == tx.uuid);
    final cross = tx.crossEntry;
    if (cross != null && state.client != null) {
      if (cross.type == CrossEntryType.buySell && cross.portfolioUuid != null) {
        final port = state.client!.findPortfolioByUuid(cross.portfolioUuid);
        port?.transactions.removeWhere((t) => t.uuid == cross.portfolioTransactionUuid);
      } else if (cross.type == CrossEntryType.accountTransfer) {
        final otherAccUuid =
            cross.accountFromTxUuid == tx.uuid ? cross.accountToUuid : cross.accountFromUuid;
        final otherTxUuid =
            cross.accountFromTxUuid == tx.uuid ? cross.accountToTxUuid : cross.accountFromTxUuid;
        state.client!
            .findAccountByUuid(otherAccUuid)
            ?.transactions
            .removeWhere((t) => t.uuid == otherTxUuid);
      }
    }
    if (persist) await _persistMutation();
  }

  // ---------------------------------------------------------------------------
  // SECURITIES, ACCOUNTS, PORTFOLIOS, TAXONOMIES, WATCHLISTS, PLANS CRUD
  // ---------------------------------------------------------------------------

  Future<void> saveSecurity(Security sec) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.securities.indexWhere((s) => s.uuid == sec.uuid);
    if (idx >= 0) {
      client.securities[idx] = sec;
    } else {
      client.securities.add(sec);
    }
    await _persistMutation();
  }

  Future<void> upsertSecurityPrice(Security sec, DateTime date, double price) async {
    sec.upsertPrice(date, price);
    await _persistMutation();
  }

  Future<void> saveAccount(Account acc) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.accounts.indexWhere((a) => a.uuid == acc.uuid);
    if (idx >= 0) {
      client.accounts[idx] = acc;
    } else {
      client.accounts.add(acc);
    }
    await _persistMutation();
  }

  Future<void> savePortfolio(Portfolio port) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.portfolios.indexWhere((p) => p.uuid == port.uuid);
    if (idx >= 0) {
      client.portfolios[idx] = port;
    } else {
      client.portfolios.add(port);
    }
    await _persistMutation();
  }

  Future<void> saveTaxonomy(Taxonomy tax) async {
    final client = state.client;
    if (client == null) return;
    final idx = client.taxonomies.indexWhere((t) => t.id == tax.id);
    if (idx >= 0) {
      client.taxonomies[idx] = tax;
    } else {
      client.taxonomies.add(tax);
    }
    await _persistMutation();
  }

  Future<void> updateClassificationTargetWeight(Classification cls, int weightOutOf10000) async {
    cls.weight = weightOutOf10000.clamp(0, PpScale.weightFactor);
    await _persistMutation();
  }

  Future<void> toggleVehicleAssignment(
    Classification cls,
    InvestmentVehicleType type,
    String vehicleUuid,
  ) async {
    final idx = cls.assignments.indexWhere(
      (a) => a.vehicleType == type && a.vehicleUuid == vehicleUuid,
    );
    if (idx >= 0) {
      cls.assignments.removeAt(idx);
    } else {
      cls.assignments.add(ClassificationAssignment(vehicleType: type, vehicleUuid: vehicleUuid));
    }
    await _persistMutation();
  }

  Future<void> saveWatchlist(Watchlist watchlist, {int? replaceIndex}) async {
    final client = state.client;
    if (client == null) return;
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.watchlists.length) {
      client.watchlists[replaceIndex] = watchlist;
    } else {
      client.watchlists.add(watchlist);
    }
    await _persistMutation();
  }

  Future<void> deleteWatchlist(int index) async {
    final client = state.client;
    if (client == null || index < 0 || index >= client.watchlists.length) return;
    client.watchlists.removeAt(index);
    await _persistMutation();
  }

  Future<void> saveInvestmentPlan(InvestmentPlan plan, {int? replaceIndex}) async {
    final client = state.client;
    if (client == null) return;
    if (replaceIndex != null && replaceIndex >= 0 && replaceIndex < client.plans.length) {
      client.plans[replaceIndex] = plan;
    } else {
      client.plans.add(plan);
    }
    await _persistMutation();
  }

  Future<void> executeInvestmentPlanNow(InvestmentPlan plan) async {
    final client = state.client;
    if (client == null) return;
    final sec = client.findSecurityByUuid(plan.securityUuid);
    final port = client.findPortfolioByUuid(plan.portfolioUuid);
    final acc = client.findAccountByUuid(plan.accountUuid);
    if (sec == null || port == null) return;

    final now = DateTime.now();
    final price = sec.latestPrice;
    final netForShares = (plan.amount - plan.fees - plan.taxes).clamp(0.0, double.infinity);
    final shares = price > 0 ? netForShares / price : 0.0;

    await addBuyOrSell(
      portfolio: port,
      account: acc,
      security: sec,
      date: now,
      type: acc != null ? PortfolioTransactionType.buy : PortfolioTransactionType.deliveryInbound,
      shares: shares,
      totalAmount: plan.amount,
      currencyCode: acc?.currencyCode ?? sec.currencyCode,
      fees: plan.fees,
      taxes: plan.taxes,
      note: 'Plan d\'épargne : ${plan.name}',
    );
    if (port.transactions.isNotEmpty) {
      plan.transactionUuids.add(port.transactions.last.uuid);
      await _persistMutation();
    }
  }

  // ---------------------------------------------------------------------------
  // LIVE QUOTES & GOOGLE DRIVE SYNC
  // ---------------------------------------------------------------------------

  Future<QuoteUpdateSummary?> refreshLiveQuotes() async {
    final client = state.client;
    if (client == null) return null;
    state = state.copyWith(isUpdatingQuotes: true);
    try {
      final summary = await _quotes.updateAllQuotes(client);
      if (summary.updatedSecurities > 0 || summary.updatedFxPairs > 0) {
        await _persistMutation();
      }
      state = state.copyWith(isUpdatingQuotes: false);
      return summary;
    } catch (e) {
      state = state.copyWith(isUpdatingQuotes: false, errorMessage: e.toString());
      return null;
    }
  }

  Future<SyncResult> syncWithGoogleDrive({bool forceOverwriteRemote = false}) async {
    final entry = state.activeEntry;
    if (entry == null) {
      return SyncResult(status: SyncStatus.error, message: 'Aucun portefeuille actif.');
    }
    state = state.copyWith(isSyncing: true);
    try {
      final localMd5 = await _storage.computeLocalMd5(entry);
      final res = await _drive.syncEntry(
        entry,
        localMd5: localMd5,
        forceOverwriteRemote: forceOverwriteRemote,
      );

      if (res.status == SyncStatus.downloaded && res.downloadedBytes != null) {
        final decoded = PortfolioXmlCodec.decodeBytes(res.downloadedBytes!);
        await File(entry.localPath).writeAsBytes(res.downloadedBytes!, flush: true);
        final updated = entry.copyWith(
          driveFileId: res.remoteInfo?.id ?? entry.driveFileId,
          lastSyncedMd5: res.remoteInfo?.md5Checksum,
          lastSyncedRemoteModified: res.remoteInfo?.modifiedTime,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: false,
        );
        final entries = await _storage.listEntries();
        final idx = entries.indexWhere((e) => e.id == entry.id);
        if (idx >= 0) entries[idx] = updated;
        await _storage.saveEntries(entries);
        state = state.copyWith(
          isSyncing: false,
          client: decoded.client,
          activeEntry: updated,
          entries: entries,
          revision: state.revision + 1,
        );
      } else if (res.status == SyncStatus.uploaded && res.remoteInfo != null) {
        final updated = entry.copyWith(
          driveFileId: res.remoteInfo!.id,
          lastSyncedMd5: res.remoteInfo!.md5Checksum,
          lastSyncedRemoteModified: res.remoteInfo!.modifiedTime,
          hasUnsyncedChanges: false,
        );
        final entries = await _storage.listEntries();
        final idx = entries.indexWhere((e) => e.id == entry.id);
        if (idx >= 0) entries[idx] = updated;
        await _storage.saveEntries(entries);
        state = state.copyWith(isSyncing: false, activeEntry: updated, entries: entries);
      } else {
        state = state.copyWith(isSyncing: false);
      }
      return res;
    } catch (e) {
      state = state.copyWith(isSyncing: false);
      return SyncResult(status: SyncStatus.error, message: 'Erreur sync : $e');
    }
  }
}

final portfolioProvider = StateNotifierProvider<PortfolioController, PortfolioState>((ref) {
  return PortfolioController(
    ref.read(storageRepositoryProvider),
    ref.read(liveQuoteServiceProvider),
    ref.read(driveSyncServiceProvider),
  );
});

// =============================================================================
// DERIVED ANALYTICS PROVIDERS (automatically recomputed on revision/period)
// =============================================================================

final statementOfAssetsProvider = Provider<StatementOfAssets?>((ref) {
  final st = ref.watch(portfolioProvider);
  if (st.client == null) return null;
  // Depend on revision so edits trigger recompute
  final _ = st.revision;
  return PortfolioAnalyticsEngine.computeStatementOfAssets(st.client!);
});

final performanceReportProvider = Provider<PerformanceReport?>((ref) {
  final st = ref.watch(portfolioProvider);
  if (st.client == null) return null;
  final _ = st.revision;
  final now = DateTime.now();
  final start = PortfolioAnalyticsEngine.resolvePeriodStart(
    st.client!,
    st.period,
    now,
    customStartDate: st.customStartDate,
  );
  return PortfolioAnalyticsEngine.computePerformance(st.client!, startDate: start, endDate: now);
});

final dividendAnalyticsProvider = Provider<DividendAnalytics?>((ref) {
  final st = ref.watch(portfolioProvider);
  final stmt = ref.watch(statementOfAssetsProvider);
  if (st.client == null) return null;
  final _ = st.revision;
  return PortfolioAnalyticsEngine.computeDividends(st.client!, statement: stmt);
});

final unifiedTransactionsProvider = Provider<List<UnifiedTransaction>>((ref) {
  final st = ref.watch(portfolioProvider);
  if (st.client == null) return const [];
  final _ = st.revision;
  return PortfolioAnalyticsEngine.buildUnifiedTransactions(st.client!);
});
