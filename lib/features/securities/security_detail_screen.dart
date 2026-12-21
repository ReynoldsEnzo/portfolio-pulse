import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/models/portfolio_models.dart';
import '../../state/portfolio_providers.dart';
import '../transactions/transaction_editor_screen.dart';

class SecurityDetailScreen extends ConsumerWidget {
  final String securityUuid;

  const SecurityDetailScreen({super.key, required this.securityUuid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pState = ref.watch(portfolioProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final allTxs = ref.watch(unifiedTransactionsProvider);
    final discreet = ref.watch(appSettingsProvider).discreetMode;

    final client = pState.client;
    final sec = client?.findSecurityByUuid(securityUuid);
    if (client == null || sec == null || stmt == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Titre')),
        body: const Center(child: Text('Titre introuvable')),
      );
    }

    final pos = stmt.positions.where((p) => p.security.uuid == sec.uuid).firstOrNull;
    final secTxs = allTxs.where((t) => t.security?.uuid == sec.uuid).toList();
    final curr = client.baseCurrency;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(sec.tickerSymbol ?? sec.name),
        actions: [
          IconButton(
            tooltip: 'Saisir un cours',
            icon: const Icon(Icons.price_change_rounded),
            onPressed: () => _showManualPriceDialog(context, ref, sec),
          ),
          IconButton(
            tooltip: 'Modifier le titre',
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => showSecurityEditorDialog(context, ref, existing: sec),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TransactionEditorScreen(preselectedSecurityUuid: sec.uuid),
          ),
        ),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Opération'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          // Header Price & Chart Card
          FintechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sec.name, style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  [
                    if (sec.isin != null) 'ISIN : ${sec.isin}',
                    if (sec.tickerSymbol != null) 'Ticker : ${sec.tickerSymbol}',
                    if (sec.feed != null) 'Source : ${sec.feed}',
                  ].join(' • '),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      AppFormatters.currency(sec.latestPrice, currencyCode: sec.currencyCode),
                      style: theme.textTheme.headlineLarge,
                    ),
                    const SizedBox(width: 10),
                    if (sec.latestPriceDate != null)
                      Text(
                        'au ${AppFormatters.dateShort(sec.latestPriceDate!)}',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                _SecurityPriceChart(prices: sec.prices, currency: sec.currencyCode),
              ],
            ),
          ),

          if (pos != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: KpiMetricTile(
                    label: 'Valorisation',
                    value: AppFormatters.currency(
                      pos.marketValueBase,
                      currencyCode: curr,
                      discreet: discreet,
                    ),
                    subtitle: '${AppFormatters.shares(pos.shares)} parts',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiMetricTile(
                    label: 'Plus-value latente',
                    value: AppFormatters.currency(
                      pos.unrealizedGainBase,
                      currencyCode: curr,
                      discreet: discreet,
                      signed: true,
                    ),
                    valueColor: pos.unrealizedGainBase >= 0 ? AppColors.gain : AppColors.loss,
                    subtitle: AppFormatters.percent(pos.unrealizedGainRatio),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: KpiMetricTile(
                    label: 'PRU FIFO / part',
                    value: AppFormatters.currency(
                      pos.averageCostBase,
                      currencyCode: curr,
                      discreet: discreet,
                    ),
                    subtitle: 'Coût : ${AppFormatters.currency(pos.fifoCostBasisBase, currencyCode: curr, discreet: discreet)}',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiMetricTile(
                    label: 'Dividendes & Réalisé',
                    value: AppFormatters.currency(
                      pos.dividendsBase + pos.realizedGainBase,
                      currencyCode: curr,
                      discreet: discreet,
                      signed: true,
                    ),
                    valueColor: (pos.dividendsBase + pos.realizedGainBase) >= 0
                        ? AppColors.gain
                        : AppColors.loss,
                    subtitle: 'Div : ${AppFormatters.currency(pos.dividendsBase, currencyCode: curr, discreet: discreet)}',
                  ),
                ),
              ],
            ),
          ],

          if (sec.note != null && sec.note!.isNotEmpty) ...[
            const SizedBox(height: 14),
            FintechCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Notes', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(sec.note!, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ],

          const SizedBox(height: 18),
          Text('Historique des opérations (${secTxs.length})', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (secTxs.isEmpty)
            const FintechCard(child: Text('Aucune opération enregistrée sur ce titre.'))
          else
            FintechCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (int i = 0; i < secTxs.length; i++) ...[
                    if (i > 0) const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => TransactionEditorScreen(existing: secTxs[i]),
                        ),
                      ),
                      title: Text(secTxs[i].typeLabelKey, style: theme.textTheme.titleMedium),
                      subtitle: Text(
                        '${AppFormatters.dateShort(secTxs[i].date)}'
                        '${secTxs[i].shares > 0 ? ' • ${AppFormatters.shares(secTxs[i].shares)} parts' : ''}',
                      ),
                      trailing: Text(
                        AppFormatters.currency(
                          secTxs[i].amountNative,
                          currencyCode: secTxs[i].currencyCode,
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
    );
  }

  Future<void> _showManualPriceDialog(BuildContext context, WidgetRef ref, Security sec) async {
    final priceCtrl = TextEditingController(text: sec.latestPrice.toStringAsFixed(2));
    DateTime date = DateTime.now();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Ajouter / Modifier un cours'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Date'),
                trailing: Text(AppFormatters.dateShort(date)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: date,
                    firstDate: DateTime(1990),
                    lastDate: DateTime.now().add(const Duration(days: 7)),
                  );
                  if (picked != null) setLocal(() => date = picked);
                },
              ),
              TextField(
                controller: priceCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Cours (${sec.currencyCode})',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final val = double.tryParse(priceCtrl.text.replaceAll(',', '.').trim());
      if (val != null && val > 0) {
        await ref.read(portfolioProvider.notifier).upsertSecurityPrice(sec, date, val);
      }
    }
  }
}

class _SecurityPriceChart extends StatelessWidget {
  final List<SecurityPrice> prices;
  final String currency;

  const _SecurityPriceChart({required this.prices, required this.currency});

  @override
  Widget build(BuildContext context) {
    if (prices.length < 2) {
      return const SizedBox(
        height: 150,
        child: Center(child: Text('Pas assez d\'historique de cours')),
      );
    }

    final step = max(1, (prices.length / 80).ceil());
    final sampled = <SecurityPrice>[
      for (int i = 0; i < prices.length; i += step) prices[i],
      if ((prices.length - 1) % step != 0) prices.last,
    ];

    final isUp = sampled.last.value >= sampled.first.value;
    final color = isUp ? AppColors.gain : AppColors.loss;
    final spots = [
      for (int i = 0; i < sampled.length; i++) FlSpot(i.toDouble(), sampled[i].value),
    ];

    final minY = sampled.map((e) => e.value).reduce(min);
    final maxY = sampled.map((e) => e.value).reduce(max);
    final pad = max(0.5, (maxY - minY) * 0.1);

    return SizedBox(
      height: 185,
      child: LineChart(
        LineChartData(
          minY: minY - pad,
          maxY: maxY + pad,
          gridData: const FlGridData(show: true, drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          titlesData: const FlTitlesData(
            topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 52)),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipItems: (items) => items.map((s) {
                final p = sampled[s.x.round().clamp(0, sampled.length - 1)];
                return LineTooltipItem(
                  '${AppFormatters.dateShort(p.date)}\n${AppFormatters.currency(p.value, currencyCode: currency)}',
                  TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
                );
              }).toList(),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              color: color,
              barWidth: 2.3,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [color.withValues(alpha: 0.25), color.withValues(alpha: 0.0)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Reusable dialog to create or edit a Security in the `.portfolio` file.
Future<void> showSecurityEditorDialog(
  BuildContext context,
  WidgetRef ref, {
  Security? existing,
}) async {
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  final tickerCtrl = TextEditingController(text: existing?.tickerSymbol ?? '');
  final isinCtrl = TextEditingController(text: existing?.isin ?? '');
  final currCtrl = TextEditingController(text: existing?.currencyCode ?? 'EUR');
  final noteCtrl = TextEditingController(text: existing?.note ?? '');
  final priceCtrl = TextEditingController(
    text: existing != null && existing.latestPrice > 0 ? existing.latestPrice.toStringAsFixed(2) : '',
  );
  String feed = existing?.feed ?? 'YAHOO';

  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(existing == null ? 'Nouveau titre' : 'Modifier le titre'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Nom du titre *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: tickerCtrl,
                decoration: const InputDecoration(
                  labelText: 'Ticker Yahoo ou ID CoinGecko',
                  hintText: 'ex: CW8.PA, AAPL, bitcoin',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: isinCtrl,
                      decoration: const InputDecoration(labelText: 'ISIN'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 82,
                    child: TextField(
                      controller: currCtrl,
                      decoration: const InputDecoration(labelText: 'Devise'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: ['YAHOO', 'COINGECKO', 'MANUAL'].contains(feed) ? feed : 'YAHOO',
                decoration: const InputDecoration(labelText: 'Source des cours'),
                items: const [
                  DropdownMenuItem(value: 'YAHOO', child: Text('Yahoo Finance')),
                  DropdownMenuItem(value: 'COINGECKO', child: Text('CoinGecko (Crypto)')),
                  DropdownMenuItem(value: 'MANUAL', child: Text('Manuel')),
                ],
                onChanged: (v) => setLocal(() => feed = v ?? 'YAHOO'),
              ),
              if (existing == null) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: priceCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Cours initial (optionnel)'),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Notes'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    ),
  );

  if (saved == true) {
    final sec = existing ?? Security(name: nameCtrl.text.trim());
    sec.name = nameCtrl.text.trim();
    sec.tickerSymbol = tickerCtrl.text.trim().isEmpty ? null : tickerCtrl.text.trim();
    sec.isin = isinCtrl.text.trim().isEmpty ? null : isinCtrl.text.trim().toUpperCase();
    sec.currencyCode = currCtrl.text.trim().isEmpty ? 'EUR' : currCtrl.text.trim().toUpperCase();
    sec.feed = feed;
    sec.note = noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim();
    sec.updatedAt = DateTime.now();

    final initPrice = double.tryParse(priceCtrl.text.replaceAll(',', '.').trim());
    if (existing == null && initPrice != null && initPrice > 0) {
      sec.upsertPrice(DateTime.now(), initPrice);
    }
    await ref.read(portfolioProvider.notifier).saveSecurity(sec);
  }
}
