import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../core/widgets/portfolio_screen_scaffold.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../state/portfolio_providers.dart';

enum _HoldingsSort { valueDesc, gainPctDesc, gainAbsDesc, nameAsc }

class HoldingsScreen extends ConsumerStatefulWidget {
  const HoldingsScreen({super.key});

  @override
  ConsumerState<HoldingsScreen> createState() => _HoldingsScreenState();
}

class _HoldingsScreenState extends ConsumerState<HoldingsScreen> {
  _HoldingsSort _sort = _HoldingsSort.valueDesc;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final stmt = ref.watch(statementOfAssetsProvider);
    final settings = ref.watch(appSettingsProvider);
    final l10n = context.l10n;
    if (stmt == null) {
      return PortfolioScreenGuard(title: l10n.holdingsTitle);
    }

    final curr = stmt.baseCurrency;
    final discreet = settings.discreetMode;
    final theme = Theme.of(context);

    final filtered = stmt.positions.where((p) {
      if (_search.isEmpty) return true;
      final q = _search.toLowerCase();
      return p.security.name.toLowerCase().contains(q) ||
          (p.security.tickerSymbol?.toLowerCase().contains(q) ?? false) ||
          (p.security.isin?.toLowerCase().contains(q) ?? false);
    }).toList();

    filtered.sort((a, b) => switch (_sort) {
          _HoldingsSort.valueDesc => b.marketValueBase.compareTo(a.marketValueBase),
          _HoldingsSort.gainPctDesc => b.unrealizedGainRatio.compareTo(a.unrealizedGainRatio),
          _HoldingsSort.gainAbsDesc => b.unrealizedGainBase.compareTo(a.unrealizedGainBase),
          _HoldingsSort.nameAsc => a.security.name.compareTo(b.security.name),
        });

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.holdingsTitle),
        actions: [
          PopupMenuButton<_HoldingsSort>(
            icon: const Icon(Icons.sort_rounded),
            initialValue: _sort,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => [
              PopupMenuItem(value: _HoldingsSort.valueDesc, child: Text(l10n.holdSortValueDesc)),
              PopupMenuItem(value: _HoldingsSort.gainPctDesc, child: Text(l10n.holdSortGainPctDesc)),
              PopupMenuItem(
                value: _HoldingsSort.gainAbsDesc,
                child: Text(l10n.holdSortGainAbsDesc(AppFormatters.currencySymbol(curr))),
              ),
              PopupMenuItem(value: _HoldingsSort.nameAsc, child: Text(l10n.dashSortNameAsc)),
            ],
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
          // Allocation Donut Summary Card
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 118,
                      height: 118,
                      child: PieChart(
                        PieChartData(
                          sectionsSpace: 2,
                          centerSpaceRadius: 34,
                          sections: _buildDonutSections(stmt),
                        ),
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.holdNetWorth, style: theme.textTheme.bodySmall),
                          const SizedBox(height: 2),
                          Text(
                            AppFormatters.currency(
                              stmt.totalWealthBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                            style: theme.textTheme.headlineMedium,
                          ),
                          const SizedBox(height: 10),
                          _LegendMiniRow(
                            color: AppColors.primary,
                            label: l10n.securities,
                            value: AppFormatters.currency(
                              stmt.totalSecuritiesBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                          ),
                          const SizedBox(height: 4),
                          _LegendMiniRow(
                            color: AppColors.gain,
                            label: l10n.cashLiquidity,
                            value: AppFormatters.currency(
                              stmt.totalCashBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                          ),
                          const SizedBox(height: 4),
                          _LegendMiniRow(
                            color: AppColors.secondary,
                            label: l10n.holdTotalFifoCost,
                            value: AppFormatters.currency(
                              stmt.totalCostBasisBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Search bar
          TextField(
            decoration: InputDecoration(
              hintText: l10n.holdSearchHint,
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
            ),
            onChanged: (v) => setState(() => _search = v.trim()),
          ),

          const SizedBox(height: 16),

          // Securities Section
          Text(
            '${l10n.securities} (${filtered.length})',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
                ],
              ),
            ),
          ),

          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.builder(
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final pos = filtered[index];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: FintechCard(
                    padding: const EdgeInsets.all(14),
                    onTap: () => context.push('/security/${pos.security.uuid}'),
                    child: Column(
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    pos.security.name,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      if (pos.security.tickerSymbol != null) pos.security.tickerSymbol!,
                                      if (pos.security.isin != null) pos.security.isin!,
                                      '${(pos.weightInPortfolio * 100).toStringAsFixed(1)} %',
                                    ].join(' • '),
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
                                    pos.marketValueBase,
                                    currencyCode: curr,
                                    discreet: discreet,
                                  ),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                ),
                                const SizedBox(height: 4),
                                GainPill(ratio: pos.unrealizedGainRatio, compact: true),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _MiniStat(
                              label: l10n.holdSharesLabel,
                              value: AppFormatters.shares(pos.shares, discreet: discreet),
                            ),
                            _MiniStat(
                              label: l10n.holdQuoteLabel,
                              value: AppFormatters.currency(
                                pos.latestPriceNative,
                                currencyCode: pos.security.currencyCode,
                              ),
                            ),
                            _MiniStat(
                              label: l10n.holdAvgCostFifo,
                              value: AppFormatters.currency(
                                pos.averageCostBase,
                                currencyCode: curr,
                                discreet: discreet,
                              ),
                            ),
                            _MiniStat(
                              label: l10n.holdGainLossShort,
                              value: AppFormatters.currency(
                                pos.unrealizedGainBase,
                                currencyCode: curr,
                                discreet: discreet,
                                signed: true,
                              ),
                              color: pos.unrealizedGainBase >= 0 ? AppColors.gain : AppColors.loss,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // Cash Accounts Section Header
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text(
                l10n.holdCashAccountsHeader(stmt.cashAccounts.length),
                style: theme.textTheme.titleLarge,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
            sliver: SliverList.builder(
              itemCount: stmt.cashAccounts.length,
              itemBuilder: (context, i) {
                final cash = stmt.cashAccounts[i];
                return FintechGroupedCardRow(
                  index: i,
                  count: stmt.cashAccounts.length,
                  child: ListTile(
                    onTap: () => context.push('/accounts'),
                    leading: CircleAvatar(
                      backgroundColor: AppColors.gain.withValues(alpha: 0.14),
                      child: const Icon(
                        Icons.account_balance_rounded,
                        color: AppColors.gain,
                        size: 18,
                      ),
                    ),
                    title: Text(
                      cash.account.name,
                      style: theme.textTheme.titleMedium,
                    ),
                    subtitle: Text(
                      '${cash.account.currencyCode} • ${(cash.weightInPortfolio * 100).toStringAsFixed(1)} %',
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          AppFormatters.currency(
                            cash.balanceBase,
                            currencyCode: curr,
                            discreet: discreet,
                          ),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        if (cash.account.currencyCode != curr)
                          Text(
                            AppFormatters.currency(
                              cash.balanceNative,
                              currencyCode: cash.account.currencyCode,
                              discreet: discreet,
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<PieChartSectionData> _buildDonutSections(StatementOfAssets stmt) {
    final sections = <PieChartSectionData>[];
    final positivePositions =
        stmt.positions.where((p) => p.marketValueBase > 1e-6).toList();
    final top = positivePositions.take(6).toList();
    double accounted = 0.0;
    for (int i = 0; i < top.length; i++) {
      accounted += top[i].marketValueBase;
      sections.add(
        PieChartSectionData(
          value: top[i].marketValueBase,
          color: AppColors.chartPalette[i % AppColors.chartPalette.length],
          radius: 18,
          showTitle: false,
        ),
      );
    }
    final totalPositiveSecurities =
        positivePositions.fold<double>(0.0, (s, p) => s + p.marketValueBase);
    final others = (totalPositiveSecurities - accounted).clamp(0.0, double.infinity);
    if (others > 1) {
      sections.add(
        PieChartSectionData(
          value: others,
          color: Colors.blueGrey,
          radius: 18,
          showTitle: false,
        ),
      );
    }
    if (stmt.totalCashBase > 1) {
      sections.add(
        PieChartSectionData(
          value: stmt.totalCashBase,
          color: AppColors.gain,
          radius: 18,
          showTitle: false,
        ),
      );
    }
    return sections;
  }
}

class _LegendMiniRow extends StatelessWidget {
  final Color color;
  final String label;
  final String value;

  const _LegendMiniRow({required this.color, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const Spacer(),
        Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ],
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _MiniStat({required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10.5)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}
