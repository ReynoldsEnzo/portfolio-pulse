import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../core/widgets/portfolio_screen_scaffold.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';
import '../../state/portfolio_providers.dart';

class TaxonomiesScreen extends ConsumerStatefulWidget {
  const TaxonomiesScreen({super.key});

  @override
  ConsumerState<TaxonomiesScreen> createState() => _TaxonomiesScreenState();
}

class _TaxonomiesScreenState extends ConsumerState<TaxonomiesScreen> {
  int _selectedIdx = 0;
  final _cashCtrl = TextEditingController(text: '500');

  @override
  void dispose() {
    _cashCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider.select((s) => s.client));
    final stmt = ref.watch(statementOfAssetsProvider);
    final discreet = ref.watch(appSettingsProvider.select((s) => s.discreetMode));
    final l10n = context.l10n;

    if (client == null || stmt == null) {
      return PortfolioScreenGuard(title: '${l10n.taxonomies} & ${l10n.rebalancing}');
    }

    final curr = client.baseCurrency;
    final theme = Theme.of(context);
    final taxonomies = client.taxonomies;

    if (_selectedIdx >= taxonomies.length) _selectedIdx = 0;
    final activeTax = taxonomies.isNotEmpty ? taxonomies[_selectedIdx] : null;
    final report = activeTax != null ? ref.watch(taxonomyReportProvider(activeTax.id)) : null;

    return Scaffold(
      appBar: AppBar(
        title: Text('${l10n.taxonomies} & ${l10n.rebalancing}'),
        actions: [
          IconButton(
            tooltip: l10n.taxoNewTaxonomy,
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _showCreateTaxonomyDialog(context, ref),
          ),
        ],
      ),
      body: activeTax == null
          ? Center(
              child: FilledButton.icon(
                onPressed: () => _showCreateTaxonomyDialog(context, ref),
                icon: const Icon(Icons.add_rounded),
                label: Text(l10n.taxoCreateTaxonomyButton),
              ),
            )
          : report == null
              ? const Center(child: CircularProgressIndicator())
              : CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Taxonomy switcher chips
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (int i = 0; i < taxonomies.length; i++)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: ChoiceChip(
                                        label: Text(taxonomies[i].name),
                                        selected: i == _selectedIdx,
                                        onSelected: (_) => setState(() => _selectedIdx = i),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),

                            // Donut Chart Card (clamp/filter negative sections so fl_chart never breaks)
                            Builder(
                              builder: (context) {
                                final positiveSections = <PieChartSectionData>[
                                  for (int i = 0; i < report.root.children.length; i++)
                                    if (report.root.children[i].actualValueBase > 1e-6)
                                      PieChartSectionData(
                                        value: report.root.children[i].actualValueBase,
                                        color: _parseColor(
                                          report.root.children[i].classification.colorHex,
                                          i,
                                        ),
                                        radius: 30,
                                        title:
                                            '${(report.root.children[i].actualWeightRatio.clamp(0.0, 1.0) * 100).toStringAsFixed(0)}%',
                                        titleStyle: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 11,
                                        ),
                                      ),
                                ];
                                return FintechCard(
                                  child: Column(
                                    children: [
                                      if (positiveSections.isNotEmpty)
                                        SizedBox(
                                          height: 200,
                                          child: PieChart(
                                            PieChartData(
                                              sectionsSpace: 3,
                                              centerSpaceRadius: 48,
                                              sections: positiveSections,
                                            ),
                                          ),
                                        )
                                      else
                                        Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 28),
                                          child: Text(
                                            l10n.noData,
                                            style: theme.textTheme.bodySmall,
                                          ),
                                        ),
                                      if (report.unassignedBase > 1.0) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          l10n.taxoUnassigned(
                                            AppFormatters.currency(
                                              report.unassignedBase,
                                              currencyCode: curr,
                                              discreet: discreet,
                                            ),
                                          ),
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),

                            const SizedBox(height: 16),

                            // Buy-Only Cash-Flow Rebalancing Calculator (Ideal for PEA / DCA)
                            // Rebuilds strictly inside itself via ValueListenableBuilder so
                            // keystrokes never trigger full-screen rebuilds or taxonomy recomputation.
                            _BuyOnlyRebalanceCard(
                              client: client,
                              report: report,
                              cashCtrl: _cashCtrl,
                              baseCurrency: curr,
                              discreet: discreet,
                            ),

                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.taxoRebalanceSectionTitle,
                                    style: theme.textTheme.titleLarge,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () => _showAddCategoryDialog(
                                    context,
                                    ref,
                                    taxonomyId: activeTax.id,
                                    parentClassificationId: activeTax.root.id,
                                  ),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: Text(l10n.taxoAddCategoryButton),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                    Builder(
                      builder: (_) {
                        final flatNodes = _flattenReportNodes(report.root.children);
                        return SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 80),
                          sliver: SliverList.builder(
                            itemCount: flatNodes.length,
                            itemBuilder: (context, idx) {
                              final entry = flatNodes[idx];
                              final node = entry.node;
                              final depth = entry.depth;
                              final color = _parseColor(
                                node.classification.colorHex,
                                entry.colorIndex,
                              );
                              final delta = node.rebalanceDeltaBase;
                              final isBuy = delta >= 0;
                              final indent = (depth > 4 ? 4 : depth) * 16.0;

                              return Padding(
                                padding: EdgeInsets.only(left: indent, bottom: 10),
                                child: FintechCard(
                                  padding: const EdgeInsets.all(14),
                                  onTap: () => _showEditCategorySheet(
                                    context,
                                    ref,
                                    taxonomyId: activeTax.id,
                                    classificationId: node.classification.id,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          if (depth > 0) ...[
                                            Icon(
                                              Icons.subdirectory_arrow_right_rounded,
                                              size: 16,
                                              color: theme.textTheme.bodySmall?.color,
                                            ),
                                            const SizedBox(width: 4),
                                          ],
                                          Container(
                                            width: 12,
                                            height: 12,
                                            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              node.classification.name,
                                              style: depth == 0
                                                  ? theme.textTheme.titleMedium
                                                  : theme.textTheme.titleSmall,
                                            ),
                                          ),
                                          Text(
                                            AppFormatters.currency(
                                              node.actualValueBase,
                                              currencyCode: curr,
                                              discreet: discreet,
                                            ),
                                            style: const TextStyle(fontWeight: FontWeight.w800),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            l10n.taxoActualWeight(
                                              (node.actualWeightRatio * 100).toStringAsFixed(1),
                                            ),
                                            style: theme.textTheme.bodySmall,
                                          ),
                                          Text(
                                            l10n.taxoTargetWeight(
                                              (node.targetWeightRatio * 100).toStringAsFixed(1),
                                            ),
                                            style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: isBuy ? AppColors.gainSoft : AppColors.lossSoft,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              isBuy
                                                  ? l10n.taxoActionBuyAmount(
                                                      AppFormatters.currency(
                                                        delta.abs(),
                                                        currencyCode: curr,
                                                        discreet: discreet,
                                                      ),
                                                    )
                                                  : l10n.taxoActionSellAmount(
                                                      AppFormatters.currency(
                                                        delta.abs(),
                                                        currencyCode: curr,
                                                        discreet: discreet,
                                                      ),
                                                    ),
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: isBuy ? AppColors.gain : AppColors.loss,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(6),
                                        child: LinearProgressIndicator(
                                          value: node.actualWeightRatio.clamp(0.0, 1.0),
                                          minHeight: 7,
                                          color: color,
                                          backgroundColor:
                                              theme.colorScheme.outline.withValues(alpha: 0.25),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ],
                ),
    );
  }

  List<({ClassificationReportNode node, int depth, int colorIndex})> _flattenReportNodes(
    List<ClassificationReportNode> roots,
  ) {
    final out = <({ClassificationReportNode node, int depth, int colorIndex})>[];
    final visited = Set<Classification>.identity();
    void walk(List<ClassificationReportNode> nodes, int depth, int? inheritedColorIdx) {
      for (int i = 0; i < nodes.length; i++) {
        final node = nodes[i];
        if (!visited.add(node.classification)) continue;
        final colorIdx = inheritedColorIdx ?? i;
        out.add((node: node, depth: depth, colorIndex: colorIdx));
        if (node.children.isNotEmpty) {
          walk(node.children, depth + 1, colorIdx);
        }
      }
    }

    walk(roots, 0, null);
    return out;
  }

  Color _parseColor(String? hex, int fallbackIndex) {
    if (hex != null && hex.startsWith('#') && (hex.length == 7 || hex.length == 9)) {
      final parsed = int.tryParse(hex.substring(1), radix: 16);
      if (parsed != null) {
        return Color(hex.length == 7 ? (0xFF000000 | parsed) : parsed);
      }
    }
    return AppColors.chartPalette[fallbackIndex % AppColors.chartPalette.length];
  }

  Future<void> _showCreateTaxonomyDialog(BuildContext context, WidgetRef ref) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _CreateTaxonomyDialog(),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    try {
      await ref.read(portfolioCrudProvider).createTaxonomy(
            name: name,
            dimensions: [name],
            rootName: name,
            rootWeight: PpScale.weightFactor,
          );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _showAddCategoryDialog(
    BuildContext context,
    WidgetRef ref, {
    required String taxonomyId,
    required String parentClassificationId,
  }) async {
    final result = await showDialog<({String name, double targetPct})>(
      context: context,
      builder: (_) => const _AddCategoryDialog(),
    );
    if (result == null || result.name.isEmpty || !context.mounted) return;
    try {
      await ref.read(portfolioCrudProvider).addClassification(
            taxonomyId: taxonomyId,
            parentClassificationId: parentClassificationId,
            name: result.name,
            weight: (result.targetPct * 100).round().clamp(0, PpScale.weightFactor),
          );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _showEditCategorySheet(
    BuildContext context,
    WidgetRef ref, {
    required String taxonomyId,
    required String classificationId,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditCategorySheet(
        taxonomyId: taxonomyId,
        classificationId: classificationId,
      ),
    );
  }
}

class _CreateTaxonomyDialog extends StatefulWidget {
  const _CreateTaxonomyDialog();

  @override
  State<_CreateTaxonomyDialog> createState() => _CreateTaxonomyDialogState();
}

class _CreateTaxonomyDialogState extends State<_CreateTaxonomyDialog> {
  final TextEditingController _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.taxoNewTaxonomy),
      content: TextField(
        controller: _nameCtrl,
        decoration: InputDecoration(labelText: l10n.taxoNameHintLabel),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, _nameCtrl.text.trim()),
          child: Text(l10n.commonCreate),
        ),
      ],
    );
  }
}

class _AddCategoryDialog extends StatefulWidget {
  const _AddCategoryDialog();

  @override
  State<_AddCategoryDialog> createState() => _AddCategoryDialogState();
}

class _AddCategoryDialogState extends State<_AddCategoryDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _targetCtrl = TextEditingController(text: '20');
  String? _targetError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _targetCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.taxoNewCategoryTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(labelText: l10n.taxoCategoryNameLabel),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _targetCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: l10n.taxoTargetWeightLabel,
              errorText: _targetError,
            ),
            onChanged: (_) {
              if (_targetError != null) setState(() => _targetError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () {
            final rawTarget = _targetCtrl.text.trim();
            final targetPct = rawTarget.isEmpty ? 0.0 : AppFormatters.parseNumber(rawTarget);
            if (targetPct == null || targetPct < 0 || targetPct > 100) {
              setState(() => _targetError = l10n.txInvalidAmountError);
              return;
            }
            Navigator.pop(context, (
              name: _nameCtrl.text.trim(),
              targetPct: targetPct,
            ));
          },
          child: Text(l10n.commonAdd),
        ),
      ],
    );
  }
}

class _EditCategorySheet extends ConsumerStatefulWidget {
  final String taxonomyId;
  final String classificationId;

  const _EditCategorySheet({
    required this.taxonomyId,
    required this.classificationId,
  });

  @override
  ConsumerState<_EditCategorySheet> createState() => _EditCategorySheetState();
}

class _EditCategorySheetState extends ConsumerState<_EditCategorySheet> {
  late final TextEditingController _targetCtrl;
  String? _targetError;

  @override
  void initState() {
    super.initState();
    final initialCls = ref.read(portfolioProvider).client?.findClassificationById(
          widget.classificationId,
          taxonomyId: widget.taxonomyId,
        );
    _targetCtrl = TextEditingController(
      text: ((initialCls?.targetWeightRatio ?? 0.0) * 100).toStringAsFixed(1),
    );
  }

  @override
  void dispose() {
    _targetCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pState = ref.watch(portfolioProvider);
    final client = pState.client;
    final cls = client?.findClassificationById(
      widget.classificationId,
      taxonomyId: widget.taxonomyId,
    );
    if (client == null || cls == null) {
      return const SizedBox.shrink();
    }
    final assignedSecurityUuids = <String>{
      for (final a in cls.assignments)
        if (a.vehicleType == InvestmentVehicleType.security) a.vehicleUuid,
    };
    final assignedAccountUuids = <String>{
      for (final a in cls.assignments)
        if (a.vehicleType == InvestmentVehicleType.account) a.vehicleUuid,
    };
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (_, scrollCtrl) => Padding(
        padding: const EdgeInsets.all(16),
        child: CustomScrollView(
          controller: scrollCtrl,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(cls.name, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _targetCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: l10n.taxoTargetAllocationLabel,
                            errorText: _targetError,
                          ),
                          onChanged: (_) {
                            if (_targetError != null) setState(() => _targetError = null);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton(
                        onPressed: () async {
                          final pct = AppFormatters.parseNumber(_targetCtrl.text);
                          if (pct == null || pct < 0 || pct > 100) {
                            setState(() => _targetError = l10n.txInvalidAmountError);
                            return;
                          }
                          try {
                            await ref.read(portfolioCrudProvider).updateClassificationTargetWeight(
                                  widget.classificationId,
                                  (pct * 100).round(),
                                  taxonomyId: widget.taxonomyId,
                                );
                            if (context.mounted) Navigator.pop(context);
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(SnackBar(content: Text('$e')));
                            }
                          }
                        },
                        child: Text(l10n.taxoApplyPercentButton),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(l10n.taxoAssignedSecurities, style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
            ),
            SliverList.builder(
              itemCount: client.securities.length,
              itemBuilder: (_, idx) {
                final s = client.securities[idx];
                final assigned = assignedSecurityUuids.contains(s.uuid);
                return CheckboxListTile(
                  value: assigned,
                  title: Text(s.name),
                  onChanged: (_) async {
                    try {
                      await ref.read(portfolioCrudProvider).toggleVehicleAssignment(
                            widget.classificationId,
                            InvestmentVehicleType.security,
                            s.uuid,
                            taxonomyId: widget.taxonomyId,
                          );
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                      }
                    }
                    if (mounted) setState(() {});
                  },
                );
              },
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(l10n.taxoAssignedAccounts, style: Theme.of(context).textTheme.titleMedium),
              ),
            ),
            SliverList.builder(
              itemCount: client.accounts.length,
              itemBuilder: (_, idx) {
                final a = client.accounts[idx];
                final assigned = assignedAccountUuids.contains(a.uuid);
                return CheckboxListTile(
                  value: assigned,
                  title: Text(a.name),
                  onChanged: (_) async {
                    try {
                      await ref.read(portfolioCrudProvider).toggleVehicleAssignment(
                            widget.classificationId,
                            InvestmentVehicleType.account,
                            a.uuid,
                            taxonomyId: widget.taxonomyId,
                          );
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                      }
                    }
                    if (mounted) setState(() {});
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _BuyOnlyRebalanceCard extends StatelessWidget {
  final PortfolioClient client;
  final TaxonomyReport report;
  final TextEditingController cashCtrl;
  final String baseCurrency;
  final bool discreet;

  const _BuyOnlyRebalanceCard({
    required this.client,
    required this.report,
    required this.cashCtrl,
    required this.baseCurrency,
    required this.discreet,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: cashCtrl,
      builder: (context, value, _) {
        final rawCash = value.text.trim();
        final parsedCash = rawCash.isEmpty ? 0.0 : AppFormatters.parseNumber(rawCash);
        final cashError = rawCash.isNotEmpty && (parsedCash == null || parsedCash < 0)
            ? l10n.txInvalidAmountError
            : null;
        final cash = (parsedCash != null && parsedCash > 0) ? parsedCash : 0.0;
        final plan = PortfolioAnalyticsEngine.computeCashFlowRebalance(report, cash);

        return FintechCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.savings_rounded, color: AppColors.gain, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.taxoBuyOnlyTitle,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                l10n.taxoBuyOnlyDescription,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: cashCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: l10n.taxoAmountToInvestLabel(baseCurrency),
                  errorText: cashError,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  for (final preset in const [100, 250, 500, 1000])
                    ActionChip(
                      label: Text('$preset $baseCurrency', style: const TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        cashCtrl.text = '$preset';
                      },
                    ),
                ],
              ),
              if (plan.items.isNotEmpty && cash > 0) ...[
                const SizedBox(height: 12),
                const Divider(),
                for (final item in plan.items) ...[
                  Builder(builder: (_) {
                    final secNames = item.classification.assignments
                        .where((a) => a.vehicleType == InvestmentVehicleType.security)
                        .map((a) => client.findSecurityByUuid(a.vehicleUuid)?.tickerSymbol ??
                            client.findSecurityByUuid(a.vehicleUuid)?.name)
                        .whereType<String>()
                        .take(3)
                        .join(', ');
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.classification.name,
                                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  '${l10n.taxoWeightTransition(
                                    (item.currentWeightRatio * 100).toStringAsFixed(1),
                                    discreet
                                        ? '••'
                                        : (item.postWeightRatio * 100).toStringAsFixed(1),
                                    (item.targetWeightRatio * 100).toStringAsFixed(0),
                                  )}${secNames.isNotEmpty ? '\n$secNames' : ''}',
                                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: (!discreet && item.buyAmountBase > 0.5)
                                  ? AppColors.gainSoft
                                  : theme.colorScheme.surface,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              discreet
                                  ? AppFormatters.currency(
                                      item.buyAmountBase,
                                      currencyCode: baseCurrency,
                                      discreet: true,
                                    )
                                  : (item.buyAmountBase > 0.5
                                      ? AppFormatters.currency(
                                          item.buyAmountBase,
                                          currencyCode: baseCurrency,
                                          signed: true,
                                        )
                                      : '0 $baseCurrency'),
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                                color: (!discreet && item.buyAmountBase > 0.5)
                                    ? AppColors.gain
                                    : theme.textTheme.bodySmall?.color,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}
