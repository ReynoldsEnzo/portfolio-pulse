import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/formatting/formatters.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../state/portfolio_providers.dart';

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
          onTap: () => context.push('/settings'),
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
                    Text(
                      pState.activeEntry?.name ?? 'Portfolio Pulse',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      pState.activeEntry?.hasUnsyncedChanges == true
                          ? 'Modifications locales non synchronisées'
                          : 'Synchronisé • $curr',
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
            tooltip: 'Mode discret',
            icon: Icon(
              discreet ? Icons.visibility_off_rounded : Icons.visibility_rounded,
              size: 21,
            ),
            onPressed: () => ref.read(appSettingsProvider.notifier).toggleDiscreetMode(),
          ),
          IconButton(
            tooltip: 'Actualiser les cours',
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
                          Text('Patrimoine total', style: theme.textTheme.bodySmall),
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
    dynamic client,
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
