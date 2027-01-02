import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';
import '../../state/portfolio_providers.dart';
import '../transactions/transaction_editor_screen.dart';

class SecurityDetailScreen extends ConsumerWidget {
  final String securityUuid;

  /// Resolves the security-native execution unit price for a portfolio trade marker,
  /// stripping fees/taxes and honoring broker `GROSS_VALUE` forex units when present.
  /// Scales minor/major currency pairs accurately (e.g. £1.50 GBP -> 150.0 GBp)
  /// without ever conflating `GBp` (pence) with `GBP` (pounds).
  static double resolveMarkerUnitPriceForTest(
    UnifiedTransaction tx,
    String securityCurrency,
    double fallbackMarketPrice,
  ) =>
      _SecurityPriceChartState._resolveMarkerUnitPrice(
        tx,
        securityCurrency,
        fallbackMarketPrice,
      );

  const SecurityDetailScreen({super.key, required this.securityUuid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pState = ref.watch(portfolioProvider);
    final stmt = ref.watch(statementOfAssetsProvider);
    final allTxs = ref.watch(unifiedTransactionsProvider);
    final discreet = ref.watch(appSettingsProvider).discreetMode;

    final client = pState.client;
    final sec = client?.findSecurityByUuid(securityUuid);
    final l10n = context.l10n;
    if (client == null || sec == null || stmt == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.commonSecurity)),
        body: Center(child: Text(l10n.securityNotFound)),
      );
    }

    final pos = stmt.positions.where((p) => p.security.uuid == sec.uuid).firstOrNull;
    final divForecast = ref.watch(dividendForecastProvider);
    final secTxs = allTxs.where((t) => t.security?.uuid == sec.uuid).toList();
    final curr = client.baseCurrency;
    final theme = Theme.of(context);
    final pruNative = (pos != null && pos.averageCostBase > 0)
        ? client.convertCurrency(pos.averageCostBase, curr, sec.currencyCode, DateTime.now())
        : null;
    final yoc = divForecast?.yieldOnCostBySecurityUuid[sec.uuid];

    return Scaffold(
      appBar: AppBar(
        title: Text(sec.tickerSymbol ?? sec.name),
        actions: [
          IconButton(
            tooltip: l10n.secEnterQuoteTooltip,
            icon: const Icon(Icons.price_change_rounded),
            onPressed: () => _showManualPriceDialog(
              context,
              ref,
              securityUuid: sec.uuid,
              initialPrice: sec.latestPrice,
              currencyCode: sec.currencyCode,
            ),
          ),
          IconButton(
            tooltip: l10n.secEditTitle,
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => showSecurityEditorDialog(context, ref, securityUuid: sec.uuid),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TransactionEditorScreen(preselectedSecurityUuid: sec.uuid),
          ),
        ),
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.secAddTransactionFab),
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    if (sec.isin != null) l10n.secIsinPrefix(sec.isin!),
                    if (sec.tickerSymbol != null) l10n.secTickerPrefix(sec.tickerSymbol!),
                    if (sec.feed != null)
                      l10n.secFeedPrefix(sec.feed == 'MANUAL' ? l10n.secFeedManual : sec.feed!),
                  ].join(' • '),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          AppFormatters.currency(sec.latestPrice, currencyCode: sec.currencyCode),
                          style: theme.textTheme.headlineLarge,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (sec.latestPriceDate != null)
                      Text(
                        l10n.secPriceAsOfDate(AppFormatters.dateShort(sec.latestPriceDate!)),
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                _SecurityPriceChart(
                  prices: sec.prices,
                  currency: sec.currencyCode,
                  pruPrice: pruNative,
                  discreet: discreet,
                  transactions: secTxs,
                  events: sec.events,
                ),
              ],
            ),
          ),

          if (pos != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: KpiMetricTile(
                    label: l10n.secMarketValue,
                    value: AppFormatters.currency(
                      pos.marketValueBase,
                      currencyCode: curr,
                      discreet: discreet,
                    ),
                    subtitle: l10n.secSharesWeightSubtitle(
                      AppFormatters.shares(pos.shares, discreet: discreet),
                      (pos.weightInPortfolio * 100).toStringAsFixed(1),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiMetricTile(
                    label: l10n.unrealizedGain,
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
                    label: l10n.secFifoAvgCostPerShare,
                    value: AppFormatters.currency(
                      pos.averageCostBase,
                      currencyCode: curr,
                      discreet: discreet,
                    ),
                    subtitle: l10n.secCostBasisPrefix(
                      AppFormatters.currency(
                        pos.fifoCostBasisBase,
                        currencyCode: curr,
                        discreet: discreet,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KpiMetricTile(
                    label: l10n.secDividendsAndRealized,
                    value: AppFormatters.currency(
                      pos.dividendsBase + pos.realizedGainBase,
                      currencyCode: curr,
                      discreet: discreet,
                      signed: true,
                    ),
                    valueColor: (pos.dividendsBase + pos.realizedGainBase) >= 0
                        ? AppColors.gain
                        : AppColors.loss,
                    subtitle: yoc != null && yoc > 0
                        ? l10n.secYocAndDivSubtitle(
                            AppFormatters.percent(yoc, signed: false),
                            AppFormatters.currency(
                              pos.dividendsBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                          )
                        : l10n.secDivOnlySubtitle(
                            AppFormatters.currency(
                              pos.dividendsBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                          ),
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
                  Text(l10n.secNotesTitle, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(sec.note!, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ],

          const SizedBox(height: 18),
          Text(l10n.secTxHistoryHeader(secTxs.length), style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
                ],
              ),
            ),
          ),
          if (secTxs.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
              sliver: SliverToBoxAdapter(
                child: FintechCard(child: Text(l10n.secNoTransactions)),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
              sliver: SliverList.builder(
                itemCount: secTxs.length,
                itemBuilder: (context, i) {
                  final tx = secTxs[i];
                  return FintechGroupedCardRow(
                    index: i,
                    count: secTxs.length,
                    child: ListTile(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => TransactionEditorScreen(existing: tx),
                        ),
                      ),
                      title: Text(
                        localizedTxTypeLabel(l10n, tx.typeLabelKey),
                        style: theme.textTheme.titleMedium,
                      ),
                      subtitle: Text(
                        '${AppFormatters.dateShort(tx.date)}'
                        '${tx.shares > 0 ? ' • ${l10n.txSharesCount(AppFormatters.shares(tx.shares, discreet: discreet))}' : ''}',
                      ),
                      trailing: Text(
                        AppFormatters.currency(
                          tx.amountNative,
                          currencyCode: tx.currencyCode,
                          discreet: discreet,
                        ),
                        style: const TextStyle(fontWeight: FontWeight.w700),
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

  Future<void> _showManualPriceDialog(
    BuildContext context,
    WidgetRef ref, {
    required String securityUuid,
    required double initialPrice,
    required String currencyCode,
  }) async {
    final result = await showDialog<({DateTime date, double price})>(
      context: context,
      builder: (_) => _ManualPriceDialog(
        initialPrice: initialPrice,
        currencyCode: currencyCode,
      ),
    );
    if (result != null && result.price > 0 && context.mounted) {
      try {
        await ref
            .read(portfolioCrudProvider)
            .upsertSecurityPrice(securityUuid, result.date, result.price);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    }
  }
}

class _ManualPriceDialog extends StatefulWidget {
  final double initialPrice;
  final String currencyCode;

  const _ManualPriceDialog({
    required this.initialPrice,
    required this.currencyCode,
  });

  @override
  State<_ManualPriceDialog> createState() => _ManualPriceDialogState();
}

class _ManualPriceDialogState extends State<_ManualPriceDialog> {
  late final TextEditingController _priceCtrl;
  DateTime _date = DateTime.now();
  String? _priceError;

  @override
  void initState() {
    super.initState();
    _priceCtrl = TextEditingController(
      text: AppFormatters.editablePrice(widget.initialPrice),
    );
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.secManualPriceTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.commonDate),
            trailing: Text(AppFormatters.dateShort(_date)),
            onTap: () async {
              final defaultFirst = DateTime(1900);
              final firstDate = _date.isBefore(defaultFirst) ? _date : defaultFirst;
              final defaultLast = DateTime.now().add(const Duration(days: 7));
              final lastDate = _date.isAfter(defaultLast) ? _date : defaultLast;
              final picked = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: firstDate,
                lastDate: lastDate,
              );
              if (picked != null && mounted) setState(() => _date = picked);
            },
          ),
          TextField(
            controller: _priceCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: l10n.dashPriceWithCurrency(widget.currencyCode),
              errorText: _priceError,
            ),
            onChanged: (_) {
              if (_priceError != null) setState(() => _priceError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () {
            final val = AppFormatters.parseNumber(_priceCtrl.text);
            if (val == null || val <= 0) {
              setState(() => _priceError = l10n.txInvalidAmountError);
              return;
            }
            Navigator.pop(context, (date: _date, price: val));
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

enum _SecRange { m3, m6, y1, y3, max }

class _SecurityPriceChart extends StatefulWidget {
  final List<SecurityPrice> prices;
  final String currency;
  final double? pruPrice;
  final bool discreet;
  final List<UnifiedTransaction> transactions;
  final List<SecurityEvent> events;

  const _SecurityPriceChart({
    required this.prices,
    required this.currency,
    this.pruPrice,
    this.discreet = false,
    this.transactions = const [],
    this.events = const [],
  });

  @override
  State<_SecurityPriceChart> createState() => _SecurityPriceChartState();
}

class _SecurityPriceChartState extends State<_SecurityPriceChart> {
  _SecRange _range = _SecRange.y1;

  List<SecurityPrice> _filterPrices() {
    if (widget.prices.isEmpty) return const [];
    final last = widget.prices.last.date;
    final cutoff = switch (_range) {
      _SecRange.m3 => DateTime(last.year, last.month - 3, last.day),
      _SecRange.m6 => DateTime(last.year, last.month - 6, last.day),
      _SecRange.y1 => DateTime(last.year - 1, last.month, last.day),
      _SecRange.y3 => DateTime(last.year - 3, last.month, last.day),
      _SecRange.max => DateTime(1900),
    };
    final filtered = widget.prices.where((p) => !p.date.isBefore(cutoff)).toList();
    return filtered.length >= 2 ? filtered : widget.prices;
  }

  static DateTime _utcDay(DateTime dt) => DateTime.utc(dt.year, dt.month, dt.day);

  /// Linearly interpolates [day] onto the `[0, sampled.length - 1]` chart X axis.
  static double _interpolateDateX(List<SecurityPrice> sampled, DateTime day) {
    final targetMs = day.millisecondsSinceEpoch;
    for (int i = 0; i < sampled.length - 1; i++) {
      final t0 = _utcDay(sampled[i].date).millisecondsSinceEpoch;
      final t1 = _utcDay(sampled[i + 1].date).millisecondsSinceEpoch;
      if (targetMs <= t0) return i.toDouble();
      if (targetMs <= t1) {
        final span = t1 - t0;
        if (span <= 0) return i.toDouble();
        return i + ((targetMs - t0) / span);
      }
    }
    return (sampled.length - 1).toDouble();
  }

  /// Resolves the security-native execution unit price for a portfolio trade marker,
  /// stripping fees/taxes and honoring broker `GROSS_VALUE` forex units when present.
  static double _resolveMarkerUnitPrice(
    UnifiedTransaction tx,
    String securityCurrency,
    double fallbackMarketPrice,
  ) {
    final ptx = tx.portfolioTx;
    if (ptx == null || tx.shares <= 1e-8) return fallbackMarketPrice;
    final secUnit = PortfolioClient.resolveCurrencyUnit(securityCurrency);
    if (secUnit.major.isEmpty) return fallbackMarketPrice;

    for (final u in ptx.units) {
      if (u.type != TransactionUnitType.grossValue) continue;
      if (u.forexCurrencyCode != null &&
          u.forexAmount != null &&
          u.forexAmount! > 1e-9) {
        final fxUnit = PortfolioClient.resolveCurrencyUnit(u.forexCurrencyCode!);
        if (fxUnit.major == secUnit.major) {
          return (u.forexAmount! / tx.shares) * (secUnit.divisor / fxUnit.divisor);
        }
      }
      if (u.amount > 1e-9) {
        final uUnit = PortfolioClient.resolveCurrencyUnit(u.currencyCode);
        if (uUnit.major == secUnit.major) {
          return (u.amount / tx.shares) * (secUnit.divisor / uUnit.divisor);
        }
      }
    }

    final txUnit = PortfolioClient.resolveCurrencyUnit(tx.currencyCode);
    if (txUnit.major == secUnit.major) {
      final scale = secUnit.divisor / txUnit.divisor;
      final gross = ptx.type.isPurchaseOrInbound
          ? (tx.amountNative - tx.fees - tx.taxes)
          : (tx.amountNative + tx.fees + tx.taxes);
      if (gross > 1e-9) return (gross / tx.shares) * scale;
      if (tx.amountNative > 1e-9) return (tx.amountNative / tx.shares) * scale;
    }
    return fallbackMarketPrice;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final prices = _filterPrices();
    if (prices.length < 2) {
      return SizedBox(
        height: 150,
        child: Center(child: Text(l10n.secNotEnoughPriceHistory)),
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

    // Map Buy & Sell trades (excluding internal transfers) onto exact date-interpolated
    // X positions, using day-normalized bounds so same-day timestamped trades on lastDate
    // are never clipped, and sorted ascending by X for fl_chart rendering & hit-testing.
    final buyEntries = <({FlSpot spot, UnifiedTransaction tx})>[];
    final sellEntries = <({FlSpot spot, UnifiedTransaction tx})>[];
    final firstDay = _utcDay(sampled.first.date);
    final lastDay = _utcDay(sampled.last.date);
    for (final tx in widget.transactions) {
      final ptx = tx.portfolioTx;
      if (ptx == null) continue;
      if (ptx.type == PortfolioTransactionType.transferIn ||
          ptx.type == PortfolioTransactionType.transferOut) {
        continue;
      }
      final txDay = _utcDay(tx.date);
      if (txDay.isBefore(firstDay) || txDay.isAfter(lastDay)) continue;
      final x = _interpolateDateX(sampled, txDay);
      final nearestIdx = x.round().clamp(0, sampled.length - 1);
      final unitPrice = widget.discreet
          ? sampled[nearestIdx].value
          : _resolveMarkerUnitPrice(tx, widget.currency, sampled[nearestIdx].value);
      final pt = FlSpot(x, unitPrice);
      if (ptx.type.isPurchaseOrInbound) {
        buyEntries.add((spot: pt, tx: tx));
      } else {
        sellEntries.add((spot: pt, tx: tx));
      }
    }
    buyEntries.sort((a, b) => a.spot.x.compareTo(b.spot.x));
    sellEntries.sort((a, b) => a.spot.x.compareTo(b.spot.x));
    final buySpots = [for (final e in buyEntries) e.spot];
    final sellSpots = [for (final e in sellEntries) e.spot];

    // Map STOCK_SPLIT events onto vertical chart markers
    final splitLines = <VerticalLine>[];
    for (final ev in widget.events) {
      if (ev.type.toUpperCase() != 'STOCK_SPLIT') continue;
      final evDay = _utcDay(ev.date);
      if (evDay.isBefore(firstDay) || evDay.isAfter(lastDay)) continue;
      final x = _interpolateDateX(sampled, evDay);
      splitLines.add(
        VerticalLine(
          x: x,
          color: AppColors.secondary,
          strokeWidth: 1.4,
          dashArray: [4, 4],
          label: VerticalLineLabel(
            show: true,
            alignment: Alignment.topCenter,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: AppColors.secondary,
            ),
            labelResolver: (_) => l10n.secSplitMarker(ev.details ?? ''),
          ),
        ),
      );
    }

    double minY = sampled.map((e) => e.value).reduce(min);
    double maxY = sampled.map((e) => e.value).reduce(max);
    if (!widget.discreet && widget.pruPrice != null && widget.pruPrice! > 0) {
      minY = min(minY, widget.pruPrice!);
      maxY = max(maxY, widget.pruPrice!);
    }
    if (!widget.discreet) {
      for (final s in [...buySpots, ...sellSpots]) {
        minY = min(minY, s.y);
        maxY = max(maxY, s.y);
      }
    }
    final span = maxY - minY;
    final double pad;
    if (span > 1e-12) {
      pad = span * 0.12;
    } else {
      final refVal = maxY.abs();
      pad = refVal > 1e-12 ? refVal * 0.05 : 0.1;
    }
    final chartMinY = minY >= 0 ? max(0.0, minY - pad) : (minY - pad);
    final chartMaxY = maxY + pad;
    final yAxisDecimals = maxY.abs() >= 100
        ? 0
        : (maxY.abs() >= 1 ? (span >= 10 ? 1 : 2) : (maxY.abs() >= 0.01 ? 4 : 6));
    final theme = Theme.of(context);
    final dotStrokeColor = theme.cardTheme.color ?? theme.colorScheme.surface;
    final buyBarIndex = buySpots.isNotEmpty ? 1 : -1;
    final sellBarIndex = sellSpots.isNotEmpty ? (buySpots.isNotEmpty ? 2 : 1) : -1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Legend for PRU & Buy/Sell markers
        if (widget.pruPrice != null || buySpots.isNotEmpty || sellSpots.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (widget.pruPrice != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(width: 12, height: 2, color: AppColors.warning),
                      const SizedBox(width: 4),
                      Text(
                        l10n.secAvgCostLegend(
                          AppFormatters.currency(
                            widget.pruPrice!,
                            currencyCode: widget.currency,
                            discreet: widget.discreet,
                          ),
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 10.5),
                      ),
                    ],
                  ),
                if (buySpots.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(color: AppColors.gain, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        l10n.secBuysLegend(buySpots.length),
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 10.5),
                      ),
                    ],
                  ),
                if (sellSpots.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(color: AppColors.loss, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        l10n.secSellsLegend(sellSpots.length),
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 10.5),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        SizedBox(
          height: 195,
          child: LineChart(
            LineChartData(
              minY: chartMinY,
              maxY: chartMaxY,
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                getDrawingHorizontalLine: (_) => FlLine(
                  color: theme.colorScheme.outline.withValues(alpha: 0.3),
                  strokeWidth: 1,
                ),
              ),
              borderData: FlBorderData(show: false),
              extraLinesData: ExtraLinesData(
                verticalLines: splitLines,
                horizontalLines: [
                  if (!widget.discreet && widget.pruPrice != null && widget.pruPrice! > 0)
                    HorizontalLine(
                      y: widget.pruPrice!,
                      color: AppColors.warning,
                      strokeWidth: 1.5,
                      dashArray: [6, 4],
                      label: HorizontalLineLabel(
                        show: true,
                        alignment: Alignment.topRight,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.warning,
                        ),
                        labelResolver: (_) => l10n.secAvgCostShort,
                      ),
                    ),
                ],
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 22,
                    interval: max(1, ((sampled.length - 1) / 3).ceilToDouble()),
                    getTitlesWidget: (val, _) {
                      final i = val.round().clamp(0, sampled.length - 1);
                      final d = sampled[i].date;
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${d.month.toString().padLeft(2, '0')}/${d.year.toString().substring(2)}',
                          style: TextStyle(fontSize: 10, color: theme.textTheme.bodySmall?.color),
                        ),
                      );
                    },
                  ),
                ),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: yAxisDecimals >= 4 ? 62 : 52,
                    getTitlesWidget: (v, meta) {
                      if (v == meta.min || v == meta.max) return const SizedBox.shrink();
                      return Text(
                        v.toStringAsFixed(yAxisDecimals),
                        style: TextStyle(fontSize: 10, color: theme.textTheme.bodySmall?.color),
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => theme.colorScheme.surface,
                  tooltipBorder: BorderSide(color: theme.colorScheme.outline),
                  getTooltipItems: (items) => items.map((s) {
                    if (s.barIndex == 0) {
                      final p = sampled[s.x.round().clamp(0, sampled.length - 1)];
                      final priceLabel = p.value.abs() > 0 && p.value.abs() < 1.0
                          ? '${p.value.toStringAsFixed(yAxisDecimals)} ${AppFormatters.currencySymbol(widget.currency)}'
                          : AppFormatters.currency(p.value, currencyCode: widget.currency);
                      return LineTooltipItem(
                        '${AppFormatters.dateShort(p.date)}\n$priceLabel',
                        TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
                      );
                    }
                    if (s.barIndex == buyBarIndex && s.spotIndex < buyEntries.length) {
                      final entry = buyEntries[s.spotIndex];
                      return LineTooltipItem(
                        '${localizedTxTypeLabel(l10n, entry.tx.typeLabelKey)} • ${AppFormatters.dateShort(entry.tx.date)}\n'
                        '${AppFormatters.currency(entry.spot.y, currencyCode: widget.currency, discreet: widget.discreet)}',
                        const TextStyle(
                          color: AppColors.gain,
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                        ),
                      );
                    }
                    if (s.barIndex == sellBarIndex && s.spotIndex < sellEntries.length) {
                      final entry = sellEntries[s.spotIndex];
                      return LineTooltipItem(
                        '${localizedTxTypeLabel(l10n, entry.tx.typeLabelKey)} • ${AppFormatters.dateShort(entry.tx.date)}\n'
                        '${AppFormatters.currency(entry.spot.y, currencyCode: widget.currency, discreet: widget.discreet)}',
                        const TextStyle(
                          color: AppColors.loss,
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                        ),
                      );
                    }
                    return null;
                  }).toList(),
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: spots,
                  isCurved: true,
                  curveSmoothness: 0.16,
                  color: color,
                  barWidth: 2.0,
                  dotData: const FlDotData(show: false),
                  belowBarData: BarAreaData(
                    show: true,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [color.withValues(alpha: 0.10), color.withValues(alpha: 0.0)],
                    ),
                  ),
                ),
                if (buySpots.isNotEmpty)
                  LineChartBarData(
                    spots: buySpots,
                    barWidth: 0,
                    color: Colors.transparent,
                    dotData: FlDotData(
                      show: true,
                      getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                        radius: 4.5,
                        color: AppColors.gain,
                        strokeWidth: 1.5,
                        strokeColor: dotStrokeColor,
                      ),
                    ),
                  ),
                if (sellSpots.isNotEmpty)
                  LineChartBarData(
                    spots: sellSpots,
                    barWidth: 0,
                    color: Colors.transparent,
                    dotData: FlDotData(
                      show: true,
                      getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                        radius: 4.5,
                        color: AppColors.loss,
                        strokeWidth: 1.5,
                        strokeColor: dotStrokeColor,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final item in [
              (_SecRange.m3, l10n.period3M),
              (_SecRange.m6, l10n.period6M),
              (_SecRange.y1, l10n.period1Y),
              (_SecRange.y3, l10n.period3Y),
              (_SecRange.max, l10n.periodMax),
            ])
              ChoiceChip(
                label: Text(item.$2, style: const TextStyle(fontSize: 11.5)),
                selected: _range == item.$1,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _range = item.$1),
              ),
          ],
        ),
      ],
    );
  }
}

/// Reusable dialog to create or edit a Security in the `.portfolio` file.
Future<void> showSecurityEditorDialog(
  BuildContext context,
  WidgetRef ref, {
  String? securityUuid,
}) async {
  final openedEpoch = ref.read(portfolioProvider.notifier).portfolioEpoch;
  final client = ref.read(portfolioProvider).client;
  final existing = securityUuid != null ? client?.findSecurityByUuid(securityUuid) : null;
  final hasTransactions = existing != null &&
      client != null &&
      (client.portfolios.any((p) => p.transactions.any((t) => t.securityUuid == existing.uuid)) ||
          client.accounts.any((a) => a.transactions.any((t) => t.securityUuid == existing.uuid)));
  final result = await showDialog<
      ({
        String name,
        String? ticker,
        String? isin,
        String currency,
        String? feed,
        String? note,
        double? initPrice,
      })>(
    context: context,
    builder: (_) => _SecurityEditorDialog(
      isEdit: existing != null,
      initialName: existing?.name,
      initialTicker: existing?.tickerSymbol,
      initialIsin: existing?.isin,
      initialCurrency: existing?.currencyCode ?? 'EUR',
      currencyLocked: hasTransactions,
      initialNote: existing?.note,
      initialLatestPrice: existing?.latestPrice ?? 0.0,
      initialFeed: existing != null ? existing.feed : 'YAHOO',
    ),
  );

  if (result == null || !context.mounted) return;

  try {
    final crud = ref.read(portfolioCrudProvider);
    if (securityUuid != null) {
      await crud.updateSecurity(
        uuid: securityUuid,
        name: result.name,
        currencyCode: result.currency,
        tickerSymbol: result.ticker,
        clearTickerSymbol: result.ticker == null,
        isin: result.isin,
        clearIsin: result.isin == null,
        feed: result.feed,
        clearFeed: result.feed == null,
        note: result.note,
        clearNote: result.note == null,
        expectedEpoch: openedEpoch,
      );
    } else {
      await crud.createSecurity(
        name: result.name,
        currencyCode: result.currency,
        tickerSymbol: result.ticker,
        isin: result.isin,
        feed: result.feed,
        note: result.note,
        initialPrice: result.initPrice,
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}

class _SecurityEditorDialog extends StatefulWidget {
  final bool isEdit;
  final String? initialName;
  final String? initialTicker;
  final String? initialIsin;
  final String initialCurrency;
  final bool currencyLocked;
  final String? initialNote;
  final double initialLatestPrice;
  final String? initialFeed;

  const _SecurityEditorDialog({
    required this.isEdit,
    this.initialName,
    this.initialTicker,
    this.initialIsin,
    required this.initialCurrency,
    this.currencyLocked = false,
    this.initialNote,
    required this.initialLatestPrice,
    required this.initialFeed,
  });

  @override
  State<_SecurityEditorDialog> createState() => _SecurityEditorDialogState();
}

class _SecurityEditorDialogState extends State<_SecurityEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _tickerCtrl;
  late final TextEditingController _isinCtrl;
  late final TextEditingController _currCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _priceCtrl;
  String? _feed;
  String? _priceError;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    _tickerCtrl = TextEditingController(text: widget.initialTicker ?? '');
    _isinCtrl = TextEditingController(text: widget.initialIsin ?? '');
    _currCtrl = TextEditingController(text: widget.initialCurrency);
    _noteCtrl = TextEditingController(text: widget.initialNote ?? '');
    _priceCtrl = TextEditingController(
      text: widget.isEdit && widget.initialLatestPrice > 0
          ? AppFormatters.editablePrice(widget.initialLatestPrice)
          : '',
    );
    _feed = widget.initialFeed;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _tickerCtrl.dispose();
    _isinCtrl.dispose();
    _currCtrl.dispose();
    _noteCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isEdit = widget.isEdit;
    return AlertDialog(
      title: Text(isEdit ? l10n.secEditTitle : l10n.newSecurity),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(labelText: l10n.secNameRequiredLabel),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tickerCtrl,
              decoration: InputDecoration(
                labelText: l10n.secTickerFieldLabel,
                hintText: l10n.secTickerFieldHint,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _isinCtrl,
                    decoration: const InputDecoration(labelText: 'ISIN'),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 82,
                  child: TextField(
                    controller: _currCtrl,
                    enabled: !widget.currencyLocked,
                    decoration: InputDecoration(labelText: l10n.commonCurrency),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue: _feed,
              decoration: InputDecoration(labelText: l10n.secQuoteFeedLabel),
              items: [
                if (_feed == null)
                  DropdownMenuItem<String?>(value: null, child: Text(l10n.commonNone)),
                const DropdownMenuItem<String?>(value: 'YAHOO', child: Text('Yahoo Finance')),
                DropdownMenuItem<String?>(value: 'COINGECKO', child: Text(l10n.secFeedCoinGecko)),
                DropdownMenuItem<String?>(value: 'MANUAL', child: Text(l10n.secFeedManual)),
                if (_feed != null && !const {'YAHOO', 'COINGECKO', 'MANUAL'}.contains(_feed))
                  DropdownMenuItem<String?>(value: _feed, child: Text(_feed!)),
              ],
              onChanged: (v) => setState(() => _feed = v),
            ),
            if (!isEdit) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _priceCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: l10n.secInitialPriceLabel,
                  errorText: _priceError,
                ),
                onChanged: (_) {
                  if (_priceError != null) setState(() => _priceError = null);
                },
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(labelText: l10n.secNotesTitle),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) return;
            final rawPrice = _priceCtrl.text.trim();
            double? initPrice;
            if (!isEdit && rawPrice.isNotEmpty) {
              initPrice = AppFormatters.parseNumber(rawPrice);
              if (initPrice == null || initPrice <= 0) {
                setState(() => _priceError = l10n.txInvalidAmountError);
                return;
              }
            }
            Navigator.pop(context, (
              name: name,
              ticker: _tickerCtrl.text.trim().isEmpty ? null : _tickerCtrl.text.trim(),
              isin: _isinCtrl.text.trim().isEmpty ? null : _isinCtrl.text.trim().toUpperCase(),
              currency: widget.currencyLocked
                  ? widget.initialCurrency
                  : PortfolioClient.normalizeCurrencyCode(_currCtrl.text, fallback: 'EUR'),
              feed: _feed,
              note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
              initPrice: initPrice,
            ));
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
