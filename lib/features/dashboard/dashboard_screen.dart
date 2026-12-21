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
                          ? 'SAF Sync • $curr'
                          : pState.activeEntry?.driveFileId != null
                              ? (pState.activeEntry?.hasUnsyncedChanges == true
                                  ? 'Modifié localement • $curr'
                                  : 'Drive synchronisé • $curr')
                              : 'Local • $curr',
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
            tooltip: 'DCA Express (2 taps)',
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
                        label: const Text('Tous'),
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

                  // Period bar with custom Date Picker
                  PeriodSelectorBar(
                    selected: pState.period,
                    customStartDate: pState.customStartDate ?? perf.startDate,
                    onPickCustomDate: () =>
                        _pickStartDate(context, pState.client, perf.startDate),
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

  Future<void> _pickStartDate(
    BuildContext context,
    PortfolioClient? client,
    DateTime currentStart,
  ) async {
    final now = DateTime.now();
    final firstAllowed = client != null
        ? PortfolioAnalyticsEngine.getFirstActivityDate(client, DateTime(2000))
        : DateTime(2000);
    final initial = currentStart.isBefore(firstAllowed)
        ? firstAllowed
        : (currentStart.isAfter(now) ? now : currentStart);

    final picked = await showDatePicker(
      context: context,
      helpText: 'Date de début du graphique TTWROR',
      initialDate: initial,
      firstDate: DateTime(1990),
      lastDate: now,
    );
    if (picked != null) {
      ref.read(portfolioProvider.notifier).setCustomStartDate(picked);
    }
  }

  Future<void> _showPortfolioSwitcher(BuildContext context, PortfolioState pState) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Mes portefeuilles (.portfolio)',
                      style: Theme.of(context).textTheme.titleLarge),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      context.push('/settings');
                    },
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: const Text('Gérer'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: pState.entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final entry = pState.entries[i];
                    final isActive = entry.id == pState.activeEntry?.id;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        isActive ? Icons.check_circle_rounded : Icons.folder_outlined,
                        color: isActive ? AppColors.gain : AppColors.primaryLight,
                      ),
                      title: Text(
                        entry.name,
                        style: TextStyle(fontWeight: isActive ? FontWeight.w800 : FontWeight.w500),
                      ),
                      subtitle: Text(
                        '${entry.format.name.toUpperCase()}'
                        '${entry.driveFileId != null ? ' • Google Drive' : ' • Local'}'
                        '${entry.hasUnsyncedChanges ? ' • Modifié' : ''}',
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        if (!isActive) {
                          ref.read(portfolioProvider.notifier).switchPortfolio(entry);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showQuickDcaSheet(
    BuildContext context,
    PortfolioClient? client,
    bool discreet,
  ) async {
    if (client == null) return;
    final plans = client.plans;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.bolt_rounded, color: AppColors.warning, size: 22),
                      const SizedBox(width: 6),
                      Text('DCA Express (2 taps)',
                          style: Theme.of(context).textTheme.titleLarge),
                    ],
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      context.push('/accounts');
                    },
                    child: const Text('Gérer plans'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (plans.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    children: [
                      const Text(
                        'Aucun modèle DCA configuré. Créez un plan dans Comptes & Plans pour exécuter vos achats récurrents en 2 taps.',
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          context.push('/accounts');
                        },
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Créer mon premier plan DCA'),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: plans.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final plan = plans[i];
                      final sec = client.findSecurityByUuid(plan.securityUuid);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: AppColors.gainSoft,
                          child: const Icon(Icons.repeat_rounded, color: AppColors.gain, size: 19),
                        ),
                        title: Text(plan.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          '${sec?.name ?? 'Titre'} • ${AppFormatters.currency(plan.amount, currencyCode: client.baseCurrency, discreet: discreet)}',
                        ),
                        trailing: const Icon(Icons.play_arrow_rounded, color: AppColors.gain),
                        onTap: () {
                          Navigator.pop(ctx);
                          _confirmQuickDcaDialog(context, client, plan);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmQuickDcaDialog(
    BuildContext context,
    PortfolioClient client,
    InvestmentPlan plan,
  ) async {
    final sec = client.findSecurityByUuid(plan.securityUuid);
    if (sec == null) return;
    final amountCtrl = TextEditingController(text: plan.amount.toStringAsFixed(2));
    final priceCtrl = TextEditingController(
      text: sec.latestPrice > 0 ? sec.latestPrice.toStringAsFixed(2) : '',
    );
    final feesCtrl = TextEditingController(text: plan.fees.toStringAsFixed(2));
    try {
      final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final amt = double.tryParse(amountCtrl.text.replaceAll(',', '.')) ?? 0.0;
          final price = double.tryParse(priceCtrl.text.replaceAll(',', '.')) ?? 0.0;
          final fees = double.tryParse(feesCtrl.text.replaceAll(',', '.')) ?? 0.0;
          final estShares = price > 0 ? ((amt - fees).clamp(0.0, double.infinity) / price) : 0.0;
          return AlertDialog(
            title: Text('Exécuter : ${plan.name}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: 'Montant (${client.baseCurrency})'),
                  onChanged: (_) => setLocal(() {}),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: 'Cours (${sec.currencyCode})'),
                        onChanged: (_) => setLocal(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: feesCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Frais'),
                        onChanged: (_) => setLocal(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Parts estimées : ${AppFormatters.shares(estShares)}',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primaryLight),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Valider l\'achat'),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true) {
      final amt = double.tryParse(amountCtrl.text.replaceAll(',', '.')) ?? plan.amount;
      final price = double.tryParse(priceCtrl.text.replaceAll(',', '.'));
      final fees = double.tryParse(feesCtrl.text.replaceAll(',', '.')) ?? plan.fees;
      await ref.read(portfolioProvider.notifier).executeInvestmentPlanNow(
            plan,
            customAmount: amt,
            customUnitPrice: price,
            customFees: fees,
          );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('DCA "${plan.name}" enregistré !')),
          );
        }
      }
    } finally {
      amountCtrl.dispose();
      priceCtrl.dispose();
      feesCtrl.dispose();
    }
  }

  Future<void> _showGlobalSearch(
    BuildContext context,
    PortfolioClient? client,
    bool discreet,
  ) async {
    if (client == null) return;
    final allTxs = ref.read(unifiedTransactionsProvider);
    final queryCtrl = TextEditingController();
    try {
      await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final q = queryCtrl.text.trim().toLowerCase();
          final matchedSecs = q.isEmpty
              ? client.securities.take(6).toList()
              : client.securities
                  .where((s) =>
                      s.name.toLowerCase().contains(q) ||
                      (s.isin?.toLowerCase().contains(q) ?? false) ||
                      (s.tickerSymbol?.toLowerCase().contains(q) ?? false))
                  .take(8)
                  .toList();
          final matchedTxs = q.isEmpty
              ? const <UnifiedTransaction>[]
              : allTxs
                  .where((t) =>
                      t.title.toLowerCase().contains(q) ||
                      (t.note?.toLowerCase().contains(q) ?? false) ||
                      t.amountNative.toStringAsFixed(2).contains(q))
                  .take(6)
                  .toList();

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.72,
            builder: (_, scrollCtrl) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                children: [
                  TextField(
                    controller: queryCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: 'Chercher un ETF, ISIN, ticker, opération...',
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      controller: scrollCtrl,
                      children: [
                        if (matchedSecs.isNotEmpty) ...[
                          Text('Titres (${matchedSecs.length})',
                              style: Theme.of(context).textTheme.titleSmall),
                          for (final s in matchedSecs)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.candlestick_chart_rounded,
                                  color: AppColors.primaryLight),
                              title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                [if (s.tickerSymbol != null) s.tickerSymbol!, if (s.isin != null) s.isin!]
                                    .join(' • '),
                              ),
                              trailing: Text(
                                AppFormatters.currency(s.latestPrice, currencyCode: s.currencyCode),
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              onTap: () {
                                Navigator.pop(ctx);
                                context.push('/security/${s.uuid}');
                              },
                            ),
                        ],
                        if (matchedTxs.isNotEmpty) ...[
                          const Divider(),
                          Text('Opérations (${matchedTxs.length})',
                              style: Theme.of(context).textTheme.titleSmall),
                          for (final tx in matchedTxs)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.receipt_long_rounded, size: 19),
                              title: Text(tx.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${AppFormatters.dateShort(tx.date)} • ${tx.typeLabelKey}'),
                              trailing: Text(
                                AppFormatters.currency(
                                  tx.amountNative,
                                  currencyCode: tx.currencyCode,
                                  discreet: discreet,
                                ),
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    } finally {
      queryCtrl.dispose();
    }
  }

  Future<String?> _askPasswordPrompt(BuildContext context, String title) async {
    final pwdCtrl = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: pwdCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Mot de passe AES-256'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, pwdCtrl.text),
              child: const Text('Déchiffrer'),
            ),
          ],
        ),
      );
    } finally {
      pwdCtrl.dispose();
    }
  }

  Future<void> _resolveConflict(
    BuildContext context,
    SyncResult res,
    String action,
  ) async {
    final notifier = ref.read(portfolioProvider.notifier);
    try {
      if (action == 'local') {
        final out = await notifier.syncWithGoogleDrive(forceOverwriteRemote: true);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out.message)));
        }
      } else if (action == 'remote' && res.remoteInfo != null) {
        SyncResult out;
        try {
          out = await notifier.resolveDriveConflictKeepRemote(res.remoteInfo!.id);
        } on IncorrectPortfolioPasswordException {
          if (!context.mounted) return;
          final pwd = await _askPasswordPrompt(context, 'Fichier Drive chiffré');
          if (pwd == null || pwd.isEmpty) return;
          out = await notifier.resolveDriveConflictKeepRemote(
            res.remoteInfo!.id,
            password: pwd,
          );
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out.message)));
        }
      } else if (action == 'copy') {
        final entry = ref.read(portfolioProvider).activeEntry;
        if (entry != null) {
          final bytes = await File(entry.localPath).readAsBytes();
          final drive = ref.read(driveSyncServiceProvider);
          final ts = DateTime.now().toIso8601String().substring(0, 16).replaceAll(':', '-');
          await drive.saveAsNewCopyOnDrive('${entry.name}_mobile_$ts.portfolio', bytes);
          notifier.clearPendingConflict();
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Copie enregistrée sur Google Drive.')),
            );
          }
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur résolution conflit : $e')),
        );
      }
    }
  }
}

class _InlineStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _InlineStat({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label : ',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

/// Risk-based asset card showing Name, Shares, Total Value, 24h Gain, and Total Gain.
class _RiskAssetCard extends StatelessWidget {
  final SecurityPosition position;
  final String baseCurrency;
  final bool discreet;
  final VoidCallback onTap;

  const _RiskAssetCard({
    required this.position,
    required this.baseCurrency,
    required this.discreet,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rawCode = (position.security.tickerSymbol ?? position.security.name).trim();
    final badgeText = rawCode.length >= 2 ? rawCode.substring(0, 2).toUpperCase() : rawCode.toUpperCase();

    final is24hPos = position.dailyChangeBase >= 0;
    final color24h = is24hPos ? AppColors.gain : AppColors.loss;
    final bg24h = is24hPos ? AppColors.gainSoft : AppColors.lossSoft;

    final isTotPos = position.totalGainBase >= 0;
    final colorTot = isTotPos ? AppColors.gain : AppColors.loss;
    final bgTot = isTotPos ? AppColors.gainSoft : AppColors.lossSoft;

    return FintechCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        children: [
          // Top row: Avatar + Name + Shares/Unit price | Total Value
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 19,
                backgroundColor: AppColors.primary.withValues(alpha: 0.14),
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    color: AppColors.primaryLight,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      position.security.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${AppFormatters.shares(position.shares)} pièces • ${AppFormatters.currency(position.latestPriceNative, currencyCode: position.security.currencyCode)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    AppFormatters.currency(
                      position.marketValueBase,
                      currencyCode: baseCurrency,
                      discreet: discreet,
                    ),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15.5,
                    ),
                  ),
                  Text(
                    '${(position.weightInPortfolio * 100).toStringAsFixed(1)} %',
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 11),

          // Bottom row: 24h Gain vs Total Gain side-by-side pills
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: bg24h,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '24h',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${AppFormatters.currency(position.dailyChangeBase, currencyCode: baseCurrency, discreet: discreet, signed: true)} (${AppFormatters.percent(position.dailyChangeRatio)})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: color24h,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: bgTot,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Gain total',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${AppFormatters.currency(position.totalGainBase, currencyCode: baseCurrency, discreet: discreet, signed: true)} (${AppFormatters.percent(position.totalGainRatio)})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: colorTot,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
