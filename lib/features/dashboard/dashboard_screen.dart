import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/generated/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../data/sync/google_drive_sync_service.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/portfolio_crypto.dart';
import '../../state/portfolio_providers.dart';
import '../alerts/alerts_screen.dart';

part 'widgets/dashboard_dialogs.dart';
part 'widgets/dashboard_asset_cards.dart';

enum _AssetSort { valueDesc, dailyDesc, totalGainDesc, nameAsc }

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  bool _ttwrorChartMode = true; // Default: TTWROR % curve like original PP mobile
  _AssetSort _sort = _AssetSort.valueDesc;

  @override
  Widget build(BuildContext context) {
    final pState = ref.watch(portfolioProvider);
    final settings = ref.watch(appSettingsProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final perf = ref.watch(performanceReportProvider);

    if (pState.isLoading || stmt == null || perf == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final curr = stmt.baseCurrency;
    final discreet = settings.discreetMode;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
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

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => _showPortfolioSwitcher(context, pState),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppColors.primary, AppColors.secondary],
                  ),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.show_chart_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            pState.activeEntry?.name ?? 'Portfolio Pulse',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                      ],
                    ),
                    Text(
                      pState.activeEntry?.safUri != null
                          ? '${l10n?.statusSafLinked ?? 'SAF Sync'} • $curr'
                          : pState.activeEntry?.driveFileId != null
                              ? (pState.activeEntry?.hasUnsyncedChanges == true
                                  ? '${l10n?.statusUnsynced ?? 'Modifié localement'} • $curr'
                                  : '${l10n?.statusSynced ?? 'Drive synchronisé'} • $curr')
                              : '${l10n?.statusLocal ?? 'Local'} • $curr',
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 10.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Recherche globale',
            icon: const Icon(Icons.search_rounded, size: 21),
            onPressed: () => _showGlobalSearch(context, fullClient, discreet),
          ),
          IconButton(
            tooltip: l10n?.quickDcaTooltip ?? 'DCA Express (2 taps)',
            icon: const Icon(Icons.bolt_rounded, size: 22),
            onPressed: () => _showQuickDcaSheet(context, fullClient, discreet),
          ),
          IconButton(
            tooltip: l10n?.discreetMode ?? 'Mode discret',
            icon: Icon(
              discreet ? Icons.visibility_off_rounded : Icons.visibility_rounded,
              size: 21,
            ),
            onPressed: () => ref.read(appSettingsProvider.notifier).toggleDiscreetMode(),
          ),
          IconButton(
            tooltip: l10n?.updateQuotes ?? 'Actualiser les cours',
            icon: pState.isUpdatingQuotes
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 22),
            onPressed: pState.isUpdatingQuotes
                ? null
                : () async {
                    final summary = await ref.read(portfolioProvider.notifier).refreshLiveQuotes();
                    final updatedClient = ref.read(portfolioProvider).client;
                    if (updatedClient != null) {
                      await ref.read(priceAlertsProvider.notifier).evaluateAndNotify(updatedClient);
                    }
                    if (context.mounted && summary != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Cours mis à jour : ${summary.updatedSecurities} titres, ${summary.updatedFxPairs} devises'
                            '${summary.errors.isNotEmpty ? ' (${summary.errors.length} erreurs)' : ''}',
                          ),
                        ),
                      );
                    }
                  },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(portfolioProvider.notifier).refreshLiveQuotes(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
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
                            'Conflit Google Drive détecté',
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
                      'Ce fichier a été modifié sur PC (Drive) et sur ce téléphone.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilledButton.tonal(
                          onPressed: () => _resolveConflict(
                            context,
                            pState.pendingDriveConflict!,
                            'remote',
                          ),
                          child: const Text('Prendre Drive (PC)'),
                        ),
                        OutlinedButton(
                          onPressed: () => _resolveConflict(
                            context,
                            pState.pendingDriveConflict!,
                            'local',
                          ),
                          child: const Text('Écraser avec mobile'),
                        ),
                        TextButton(
                          onPressed: () => _resolveConflict(
                            context,
                            pState.pendingDriveConflict!,
                            'copy',
                          ),
                          child: const Text('Copie Drive'),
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
                            'Conflit fichier Android SAF',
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
                        FilledButton.tonal(
                          onPressed: () async {
                            try {
                              await ref
                                  .read(portfolioProvider.notifier)
                                  .resolveSafConflictKeepExternal();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Version PC/SAF rechargée avec succès.'),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Erreur rechargement SAF : $e')),
                                );
                              }
                            }
                          },
                          child: const Text('Recharger version PC (SAF)'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            try {
                              await ref
                                  .read(portfolioProvider.notifier)
                                  .resolveSafConflictForceLocal();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Modifications mobiles enregistrées sur le fichier SAF.'),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Erreur écriture SAF : $e')),
                                );
                              }
                            }
                          },
                          child: const Text('Écraser avec mobile'),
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
                        'Taux de change estimés (${stmt.fallbackFxCurrencies.join(', ')}) : actualisez les cours pour récupérer les taux FX réels.',
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                      ),
                    ),
                    TextButton(
                      onPressed: pState.isUpdatingQuotes
                          ? null
                          : () => ref.read(portfolioProvider.notifier).refreshLiveQuotes(),
                      child: const Text('Actualiser'),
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
                        label: Text(l10n?.allFilter ?? 'Tous'),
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

            // Hero TTWROR Card
            FintechCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n?.totalWealth ?? 'Patrimoine total', style: theme.textTheme.bodySmall),
                          const SizedBox(height: 3),
                          Text(
                            AppFormatters.currency(
                              stmt.totalWealthBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                            style: theme.textTheme.headlineLarge,
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          GainPill(ratio: perf.ttwror),
                          const SizedBox(height: 5),
                          Text(
                            'TTWROR',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // 24h & Period Gain compact summary + chart mode toggle
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          children: [
                            _InlineStat(
                              label: '24h',
                              value:
                                  '${AppFormatters.currency(total24h, currencyCode: curr, discreet: discreet, signed: true)} (${AppFormatters.percent(total24hRatio)})',
                              color: total24h >= 0 ? AppColors.gain : AppColors.loss,
                            ),
                            _InlineStat(
                              label: 'TRI',
                              value: AppFormatters.percent(perf.irr),
                              color: perf.irr >= 0 ? AppColors.gain : AppColors.loss,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => setState(() => _ttwrorChartMode = !_ttwrorChartMode),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: theme.colorScheme.outline),
                          ),
                          child: Text(
                            _ttwrorChartMode ? 'TTWROR %' : 'Valeur €',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryLight,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Start Date indicator pill (tap to pick exact start date)
                  InkWell(
                    onTap: () => _pickStartDate(context, pState.client, perf.startDate),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.date_range_rounded,
                            size: 14,
                            color: AppColors.primaryLight,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Depuis le ${AppFormatters.dateShort(perf.startDate)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppColors.primaryLight,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.edit_calendar_rounded,
                            size: 13,
                            color: AppColors.primaryLight,
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Main TTWROR (%) Graph
                  InteractivePortfolioChart(
                    series: perf.series,
                    baseCurrency: curr,
                    discreet: discreet,
                    percentageMode: _ttwrorChartMode,
                    showInvestedLine: !_ttwrorChartMode,
                    height: 210,
                  ),
                  const SizedBox(height: 14),

                  // Period bar with 1-tap saved custom Date shortcut
                  PeriodSelectorBar(
                    selected: pState.period,
                    customStartDate: pState.customStartDate,
                    onPickCustomDate: () =>
                        _pickStartDate(context, pState.client, pState.customStartDate ?? perf.startDate),
                    onChanged: (p) => ref.read(portfolioProvider.notifier).setPeriod(p),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // Risk-Based Assets Section Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Actifs à risque (${riskAssets.length})',
                      style: theme.textTheme.titleLarge,
                    ),
                    Text(
                      'Titres : ${AppFormatters.currency(stmt.totalSecuritiesBase, currencyCode: curr, discreet: discreet)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                PopupMenuButton<_AssetSort>(
                  tooltip: 'Trier les actifs',
                  icon: const Icon(Icons.sort_rounded, size: 21),
                  initialValue: _sort,
                  onSelected: (v) => setState(() => _sort = v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: _AssetSort.valueDesc, child: Text('Valeur totale')),
                    PopupMenuItem(value: _AssetSort.dailyDesc, child: Text('Gain 24h')),
                    PopupMenuItem(value: _AssetSort.totalGainDesc, child: Text('Gain total')),
                    PopupMenuItem(value: _AssetSort.nameAsc, child: Text('Nom A-Z')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (riskAssets.isEmpty)
              const FintechCard(
                child: Text('Aucun actif à risque détenu pour le moment.'),
              )
            else
              ...riskAssets.map(
                (pos) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _RiskAssetCard(
                    position: pos,
                    baseCurrency: curr,
                    discreet: discreet,
                    onTap: () => context.push('/security/${pos.security.uuid}'),
                  ),
                ),
              ),

            const SizedBox(height: 6),

            // Compact Cash / Safe Accounts footer card
            FintechCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              onTap: () => context.push('/accounts'),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppColors.gainSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.account_balance_wallet_rounded,
                      color: AppColors.gain,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Liquidités & Comptes (${stmt.cashAccounts.length})',
                            style: theme.textTheme.titleMedium),
                        Text(
                          stmt.totalWealthBase > 0
                              ? '${(stmt.totalCashBase / stmt.totalWealthBase * 100).toStringAsFixed(1)} % du patrimoine'
                              : 'Comptes espèces',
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
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

}
