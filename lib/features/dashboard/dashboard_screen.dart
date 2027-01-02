import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../data/sync/google_drive_sync_service.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/portfolio_crypto.dart';
import '../../state/portfolio_providers.dart';
import '../alerts/alerts_screen.dart';
import '../settings/widgets/sync_conflict_diff_sheet.dart';
import '../transactions/transaction_editor_screen.dart';
import '../transactions/transaction_search_index.dart';

part 'widgets/dashboard_dialogs.dart';
part 'widgets/dashboard_asset_cards.dart';
part 'widgets/dashboard_recovery_view.dart';

enum _AssetSort { valueDesc, dailyDesc, totalGainDesc, nameAsc }

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  PortfolioChartMode _chartMode = PortfolioChartMode.ttwror; // Default: TTWROR % curve like original PP mobile
  _AssetSort _sort = _AssetSort.valueDesc;
  bool _isExecutingQuickDca = false;

  Future<void> _refreshQuotesWithFeedback(BuildContext context) async {
    if (ref.read(portfolioProvider).isUpdatingQuotes) return;
    final summary = await ref.read(quoteRefreshServiceProvider).refreshLiveQuotes();
    if (!mounted) return;
    final livePortfolio = ref.read(portfolioProvider);
    final updatedClient = livePortfolio.client;
    if (updatedClient != null) {
      await ref.read(priceAlertsProvider.notifier).evaluateAndNotify(
            updatedClient,
            portfolioEntryId: livePortfolio.activeEntry?.id,
            discreet: ref.read(appSettingsProvider).discreetMode,
          );
    }
    if (!mounted) return;
    if (context.mounted && summary != null) {
      final activeL10n = context.l10n;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            summary.errors.isNotEmpty
                ? activeL10n.dashQuotesUpdatedWithErrors(
                    summary.updatedSecurities,
                    summary.updatedFxPairs,
                    summary.errors.length,
                  )
                : activeL10n.dashQuotesUpdated(
                    summary.updatedSecurities,
                    summary.updatedFxPairs,
                  ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pState = ref.watch(portfolioProvider);
    final settings = ref.watch(appSettingsProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final perf = ref.watch(performanceReportProvider);
    final isComputingAnalytics = ref.watch(isComputingAnalyticsProvider);
    final analyticsError = ref.watch(analyticsErrorProvider);

    if (pState.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (pState.client == null ||
        ((stmt == null || perf == null) && !isComputingAnalytics)) {
      return _DashboardRecoveryView(
        pState: pState,
        analyticsError: analyticsError,
        onShowPortfolioSwitcher: () => _showPortfolioSwitcher(context, pState),
        onAskPassword: _askPasswordPrompt,
      );
    }

    if (stmt == null || perf == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final curr = stmt.baseCurrency;
    final discreet = settings.discreetMode;
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final fullClient = pState.client;

    // Identify standalone accounts (not dedicated reference accounts of a single portfolio)
    final dedicatedRefAccounts = <String>{};
    if (fullClient != null) {
      for (final port in fullClient.portfolios) {
        if (port.referenceAccountUuid != null) {
          final count = fullClient.portfolios
              .where((p) => p.referenceAccountUuid == port.referenceAccountUuid)
              .length;
          if (count == 1) dedicatedRefAccounts.add(port.referenceAccountUuid!);
        }
      }
    }
    final standaloneAccounts = fullClient?.accounts
            .where((a) => !a.isRetired && !dedicatedRefAccounts.contains(a.uuid))
            .toList() ??
        const <Account>[];
    final activePortfolios =
        fullClient?.portfolios.where((p) => !p.isRetired).toList() ?? const <Portfolio>[];
    final showScopeBar = (activePortfolios.length + standaloneAccounts.length) > 1;

    final riskAssets = List<SecurityPosition>.of(stmt.positions)
      ..sort((a, b) => switch (_sort) {
            _AssetSort.valueDesc => b.marketValueBase.compareTo(a.marketValueBase),
            _AssetSort.dailyDesc => b.dailyChangeBase.compareTo(a.dailyChangeBase),
            _AssetSort.totalGainDesc => b.totalGainBase.compareTo(a.totalGainBase),
            _AssetSort.nameAsc => a.security.name.compareTo(b.security.name),
          });

    final total24h = stmt.totalDailyChangeBase;
    final total24hRatio = stmt.totalDailyChangeRatio;

    final accent = AppColors.accentFor(context);
    final isUnsynced = pState.activeEntry?.safUri != null
        ? pState.activeEntry?.hasUnsyncedChanges == true
        : pState.activeEntry?.driveFileId != null
            ? pState.activeEntry?.hasUnsyncedChanges == true
            : pState.activeEntry?.webdavHref != null
                ? pState.activeEntry?.hasWebDavUnsyncedChanges == true
                : false;
    final statusDotColor = isUnsynced ? AppColors.warning : AppColors.gainFor(context);

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => _showPortfolioSwitcher(context, pState),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            pState.activeEntry?.name ?? l10n.appTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.appBarTheme.titleTextStyle?.copyWith(fontSize: 19),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: theme.textTheme.bodySmall?.color,
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: statusDotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            pState.activeEntry?.safUri != null
                                ? (pState.activeEntry?.hasUnsyncedChanges == true
                                    ? '${l10n.statusSafLinked} · ${l10n.statusUnsynced} · $curr'
                                    : '${l10n.statusSafLinked} · $curr')
                                : pState.activeEntry?.driveFileId != null
                                    ? (pState.activeEntry?.hasUnsyncedChanges == true
                                        ? '${l10n.statusUnsynced} · $curr'
                                        : '${l10n.statusSynced} · $curr')
                                    : pState.activeEntry?.webdavHref != null
                                        ? (pState.activeEntry?.hasWebDavUnsyncedChanges == true
                                            ? 'WebDAV · ${l10n.statusUnsynced} · $curr'
                                            : 'WebDAV · ${l10n.statusSynced} · $curr')
                                        : '${l10n.statusLocal} · $curr',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10.5,
                              letterSpacing: 0.15,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: l10n.dashGlobalSearchTooltip,
            icon: const Icon(Icons.search_rounded, size: 21),
            onPressed: () => _showGlobalSearch(context, fullClient, discreet),
          ),
          IconButton(
            tooltip: l10n.quickDcaTooltip,
            icon: const Icon(Icons.bolt_rounded, size: 22),
            onPressed: () => _showQuickDcaSheet(context, fullClient, discreet),
          ),
          IconButton(
            tooltip: l10n.discreetMode,
            icon: Icon(
              discreet ? Icons.visibility_off_rounded : Icons.visibility_rounded,
              size: 21,
            ),
            onPressed: () async {
              await ref.read(appSettingsProvider.notifier).toggleDiscreetMode();
              if (!mounted) return;
              final live = ref.read(portfolioProvider);
              final c = live.client;
              if (c != null) {
                await ref.read(homeWidgetSyncServiceProvider).syncBackgroundAlerts(
                      c,
                      portfolioEntryId: live.activeEntry?.id,
                    );
              }
            },
          ),
          IconButton(
            tooltip: l10n.updateQuotes,
            icon: pState.isUpdatingQuotes
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 22),
            onPressed: pState.isUpdatingQuotes
                ? null
                : () => _refreshQuotesWithFeedback(context),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refreshQuotesWithFeedback(context),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
            // Pending Google Drive Conflict Banner
            if (pState.pendingDriveConflict != null) ...[
              FintechCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.sync_problem_rounded, color: AppColors.warning, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.driveConflictTitle,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: AppColors.warning,
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () =>
                              ref.read(portfolioProvider.notifier).clearPendingConflict(),
                        ),
                      ],
                    ),
                    Text(
                      pState.pendingDriveConflict!.requiresPassword
                          ? pState.pendingDriveConflict!.message
                          : l10n.dashDriveConflictMessage,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (pState.pendingDriveConflict!.remoteInfo != null ||
                            pState.activeEntry?.driveFileId != null)
                          OutlinedButton.icon(
                            onPressed: () => _compareDriveConflict(
                              context,
                              pState.pendingDriveConflict!,
                            ),
                            icon: const Icon(Icons.compare_arrows_rounded, size: 17),
                            label: Text(l10n.conflictDiffCompareButton),
                          ),
                        FilledButton.tonal(
                          onPressed: () => _resolveConflict(
                            context,
                            pState.pendingDriveConflict!,
                            'remote',
                          ),
                          child: Text(l10n.dashKeepDrivePc),
                        ),
                        OutlinedButton(
                          onPressed: () => _resolveConflict(
                            context,
                            pState.pendingDriveConflict!,
                            'local',
                          ),
                          child: Text(l10n.overwriteWithMobile),
                        ),
                        TextButton(
                          onPressed: () => _resolveConflict(
                            context,
                            pState.pendingDriveConflict!,
                            'copy',
                          ),
                          child: Text(l10n.dashSaveDriveCopy),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Pending Android SAF Conflict Banner (protects concurrent Syncthing/Nextcloud/PC edits)
            if (pState.pendingSafConflict != null) ...[
              FintechCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.folder_off_rounded, color: AppColors.warning, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.safConflictTitle,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: AppColors.warning,
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () =>
                              ref.read(portfolioProvider.notifier).clearSafConflict(),
                        ),
                      ],
                    ),
                    Text(
                      pState.pendingSafConflict!,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (pState.activeEntry?.safUri != null)
                          OutlinedButton.icon(
                            onPressed: () => _compareSafConflict(context),
                            icon: const Icon(Icons.compare_arrows_rounded, size: 17),
                            label: Text(l10n.conflictDiffCompareButton),
                          ),
                        FilledButton.tonal(
                          onPressed: () async {
                            final sync = ref.read(syncCoordinatorProvider);
                            try {
                              try {
                                await sync.resolveSafConflictKeepExternal();
                              } on IncorrectPortfolioPasswordException {
                                if (!context.mounted) return;
                                final pwd = await _askPasswordPrompt(
                                  context,
                                  context.l10n.setEncryptedPortfolioTitle,
                                );
                                if (pwd == null || pwd.isEmpty || !context.mounted) return;
                                await sync.resolveSafConflictKeepExternal(password: pwd);
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(context.l10n.dashSafReloadedSuccess),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(context.l10n.dashSafReloadError(e.toString())),
                                  ),
                                );
                              }
                            }
                          },
                          child: Text(l10n.dashReloadSafPc),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            try {
                              await ref
                                  .read(syncCoordinatorProvider)
                                  .resolveSafConflictForceLocal();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(context.l10n.dashSafSavedSuccess),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(context.l10n.dashSafWriteError(e.toString())),
                                  ),
                                );
                              }
                            }
                          },
                          child: Text(l10n.overwriteWithMobile),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Static FX Fallback Warning Banner (never silently show estimated FX rates)
            if (stmt.usedStaticFxFallback) ...[
              FintechCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Icons.currency_exchange_rounded, color: AppColors.warning, size: 19),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l10n.dashFxFallbackWarning(stmt.fallbackFxCurrencies.join(', ')),
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                      ),
                    ),
                    TextButton(
                      onPressed: pState.isUpdatingQuotes
                          ? null
                          : () => ref.read(quoteRefreshServiceProvider).refreshLiveQuotes(),
                      child: Text(l10n.commonRefresh),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Envelope / Account Scope Filter Chips (Tous, PEA, CTO, Livrets...)
            if (showScopeBar) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(l10n.allFilter),
                        selected: !pState.hasScopeFilter,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => ref.read(portfolioProvider.notifier).setScopeFilter(),
                      ),
                    ),
                    for (final port in activePortfolios)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          avatar: const Icon(Icons.work_outline_rounded, size: 15),
                          label: Text(port.name),
                          selected: pState.selectedPortfolioUuid == port.uuid,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => ref
                              .read(portfolioProvider.notifier)
                              .setScopeFilter(portfolioUuid: port.uuid),
                        ),
                      ),
                    for (final acc in standaloneAccounts)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          avatar: const Icon(Icons.account_balance_rounded, size: 15),
                          label: Text(acc.name),
                          selected: pState.selectedAccountUuid == acc.uuid,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => ref
                              .read(portfolioProvider.notifier)
                              .setScopeFilter(accountUuid: acc.uuid),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Un-boxed Editorial Hero Balance & Performance Section
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.totalWealth,
                              style: AppTypography.sectionLabel(context).copyWith(
                                fontSize: 12,
                                letterSpacing: 0.3,
                              ),
                            ),
                            const SizedBox(height: 5),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                AppFormatters.currency(
                                  stmt.totalWealthBase,
                                  currencyCode: curr,
                                  discreet: discreet,
                                ),
                                style: AppTypography.heroNumber(context).copyWith(fontSize: 36),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          GainPill(
                            ratio: _chartMode == PortfolioChartMode.irr ? perf.irr : perf.ttwror,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _chartMode == PortfolioChartMode.irr ? l10n.dashIrrShort : l10n.ttwror,
                            style: AppTypography.sectionLabel(context).copyWith(fontSize: 10),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // 24h & Period Gain compact editorial strip
                  Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      _InlineStat(
                        label: l10n.dashLabel24h,
                        value:
                            '${AppFormatters.currency(total24h, currencyCode: curr, discreet: discreet, signed: true)} (${AppFormatters.percent(total24hRatio)})',
                        color: total24h >= 0
                            ? AppColors.gainFor(context)
                            : AppColors.lossFor(context),
                      ),
                      _InlineStat(
                        label: _chartMode == PortfolioChartMode.irr
                            ? l10n.ttwror
                            : l10n.dashIrrShort,
                        value: AppFormatters.percent(
                          _chartMode == PortfolioChartMode.irr ? perf.ttwror : perf.irr,
                        ),
                        color: (_chartMode == PortfolioChartMode.irr ? perf.ttwror : perf.irr) >= 0
                            ? AppColors.gainFor(context)
                            : AppColors.lossFor(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 3-mode chart switcher + start date link
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<PortfolioChartMode>(
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          segments: [
                            ButtonSegment(
                              value: PortfolioChartMode.ttwror,
                              label: Text(l10n.dashChartModeTtwror),
                            ),
                            ButtonSegment(
                              value: PortfolioChartMode.irr,
                              label: Text(l10n.dashChartModeIrr),
                            ),
                            ButtonSegment(
                              value: PortfolioChartMode.value,
                              label: Text(
                                l10n.dashChartModeValue(AppFormatters.currencySymbol(curr)),
                              ),
                            ),
                          ],
                          selected: {_chartMode},
                          onSelectionChanged: (v) => setState(() => _chartMode = v.first),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Quiet Start Date link (tap to pick exact start date)
                  InkWell(
                    onTap: () => _pickStartDate(context, pState.client, perf.startDate),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 12.5,
                            color: accent,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '${l10n.sinceDatePrefix} ${AppFormatters.dateShort(perf.startDate)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.edit_outlined,
                            size: 12,
                            color: accent,
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Main TTWROR / IRR / Value Graph directly on canvas
                  InteractivePortfolioChart(
                    series: perf.series,
                    baseCurrency: curr,
                    discreet: discreet,
                    chartMode: _chartMode,
                    showInvestedLine: _chartMode == PortfolioChartMode.value,
                    height: 205,
                  ),
                  const SizedBox(height: 10),

                  // Editorial borderless period bar
                  PeriodSelectorBar(
                    selected: pState.period,
                    customStartDate: pState.customStartDate,
                    onPickCustomDate: () => _pickStartDate(
                      context,
                      pState.client,
                      pState.customStartDate ?? perf.startDate,
                    ),
                    onChanged: (p) => ref.read(portfolioProvider.notifier).setPeriod(p),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            // Risk-Based Assets Section Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${l10n.riskAssets} (${riskAssets.length})',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.dashSecuritiesTotal(
                        AppFormatters.currency(
                          stmt.totalSecuritiesBase,
                          currencyCode: curr,
                          discreet: discreet,
                        ),
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                PopupMenuButton<_AssetSort>(
                  tooltip: l10n.dashSortAssetsTooltip,
                  icon: Icon(
                    Icons.sort_rounded,
                    size: 20,
                    color: theme.textTheme.bodySmall?.color,
                  ),
                  initialValue: _sort,
                  onSelected: (v) => setState(() => _sort = v),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: _AssetSort.valueDesc, child: Text(l10n.dashSortTotalValue)),
                    PopupMenuItem(value: _AssetSort.dailyDesc, child: Text(l10n.dashSortDailyGain)),
                    PopupMenuItem(value: _AssetSort.totalGainDesc, child: Text(l10n.totalReturn)),
                    PopupMenuItem(value: _AssetSort.nameAsc, child: Text(l10n.dashSortNameAsc)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
                  ],
                ),
              ),
            ),

            if (riskAssets.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: FintechCard(
                    child: Text(l10n.dashNoRiskAssets),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: riskAssets.length,
                  itemBuilder: (context, index) {
                    final pos = riskAssets[index];
                    return FintechGroupedCardRow(
                      index: index,
                      count: riskAssets.length,
                      child: _RiskAssetCard(
                        position: pos,
                        baseCurrency: curr,
                        discreet: discreet,
                        onTap: () => context.push('/security/${pos.security.uuid}'),
                      ),
                    );
                  },
                ),
              ),

            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              sliver: SliverToBoxAdapter(
                child: FintechCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  onTap: () => context.push('/accounts'),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: theme.colorScheme.outline,
                            width: 0.8,
                          ),
                        ),
                        child: Icon(
                          Icons.account_balance_outlined,
                          color: accent,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.dashCashAndAccountsCount(stmt.cashAccounts.length),
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(
                              stmt.totalWealthBase > 0
                                  ? l10n.dashPercentOfWealth(
                                      (stmt.totalCashBase / stmt.totalWealthBase * 100)
                                          .toStringAsFixed(1),
                                    )
                                  : l10n.dashCashAccounts,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      Text(
                        AppFormatters.currency(
                          stmt.totalCashBase,
                          currencyCode: curr,
                          discreet: discreet,
                        ),
                        style: AppTypography.tabular(
                          theme.textTheme.titleMedium,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

}
