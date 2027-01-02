import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../formatting/formatters.dart';
import '../l10n/l10n_ext.dart';
import '../theme/app_theme.dart';

class FintechCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  const FintechCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final card = Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(padding: padding, child: child),
      ),
    );
    return card;
  }
}

/// Virtualization-friendly row tile that visually groups consecutive items inside a
/// `SliverList.builder` into a single hairline-divided [FintechCard]-styled sheet
/// without eagerly building every item inside a `Column`.
class FintechGroupedCardRow extends StatelessWidget {
  final int index;
  final int count;
  final Widget child;

  const FintechGroupedCardRow({
    super.key,
    required this.index,
    required this.count,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isFirst = index == 0;
    final isLast = index == count - 1;
    final radius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(12) : Radius.zero,
      bottom: isLast ? const Radius.circular(12) : Radius.zero,
    );
    final bgColor = theme.cardTheme.color ?? theme.colorScheme.surface;
    final borderColor = theme.colorScheme.outline;

    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: borderColor.withValues(alpha: 0.65), width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isFirst) const Divider(height: 1, indent: 16, endIndent: 16),
          Padding(
            padding: EdgeInsets.only(
              top: isFirst ? 3 : 0,
              bottom: isLast ? 3 : 0,
            ),
            child: child,
          ),
        ],
      ),
    );
  }
}

class GainPill extends StatelessWidget {
  final double ratio;
  final String? overrideText;
  final bool compact;

  const GainPill({
    super.key,
    required this.ratio,
    this.overrideText,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isPos = ratio >= 0;
    final color = isPos ? AppColors.gainFor(context) : AppColors.lossFor(context);
    final bg = color.withValues(alpha: 0.10);
    final text = overrideText ?? AppFormatters.percent(ratio, signed: true);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 9,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.22), width: 0.6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            isPos ? '▲' : '▼',
            style: TextStyle(
              color: color,
              fontSize: compact ? 7.5 : 8.5,
              height: 1.0,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: compact ? 11 : 12.5,
              fontFeatures: AppTypography.tabularNums,
            ),
          ),
        ],
      ),
    );
  }
}

class PeriodSelectorBar extends StatelessWidget {
  final ReportingPeriod selected;
  final ValueChanged<ReportingPeriod> onChanged;
  final DateTime? customStartDate;
  final VoidCallback? onPickCustomDate;

  const PeriodSelectorBar({
    super.key,
    required this.selected,
    required this.onChanged,
    this.customStartDate,
    this.onPickCustomDate,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final isCustom = selected == ReportingPeriod.custom;
    final accent = AppColors.accentFor(context);
    final activeInk = theme.colorScheme.onSurface;
    final mutedInk = theme.textTheme.bodySmall?.color;
    final labels = <(ReportingPeriod, String)>[
      (ReportingPeriod.p1M, l10n.period1M),
      (ReportingPeriod.p3M, l10n.period3M),
      (ReportingPeriod.p6M, l10n.period6M),
      (ReportingPeriod.ytd, l10n.periodYTD),
      (ReportingPeriod.p1Y, l10n.period1Y),
      (ReportingPeriod.p3Y, l10n.period3Y),
      (ReportingPeriod.p5Y, l10n.period5Y),
      (ReportingPeriod.max, l10n.periodMax),
    ];
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outline.withValues(alpha: 0.55),
            width: 0.7,
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (onPickCustomDate != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  // 1-tap activates the saved custom date immediately; tapping again
                  // when already active (or long-pressing anytime) opens the date picker.
                  onTap: () {
                    if (customStartDate != null && !isCustom) {
                      onChanged(ReportingPeriod.custom);
                    } else {
                      onPickCustomDate!();
                    }
                  },
                  onLongPress: onPickCustomDate,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: isCustom ? accent : Colors.transparent,
                          width: 2.0,
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 12,
                          color: isCustom ? accent : mutedInk,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          customStartDate != null
                              ? AppFormatters.dateShort(customStartDate!)
                              : l10n.periodCustomDate,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: isCustom ? FontWeight.w700 : FontWeight.w500,
                            fontFeatures: AppTypography.tabularNums,
                            color: isCustom ? activeInk : mutedInk,
                          ),
                        ),
                        if (isCustom && customStartDate != null) ...[
                          const SizedBox(width: 4),
                          Icon(Icons.edit_outlined, size: 11, color: accent),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ...labels.map((item) {
              final isSelected = item.$1 == selected;
              return Padding(
                padding: const EdgeInsets.only(right: 4),
                child: GestureDetector(
                  onTap: () => onChanged(item.$1),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: isSelected ? accent : Colors.transparent,
                          width: 2.0,
                        ),
                      ),
                    ),
                    child: Text(
                      item.$2,
                      style: TextStyle(
                        fontSize: 12,
                        letterSpacing: 0.25,
                        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                        fontFeatures: AppTypography.tabularNums,
                        color: isSelected ? activeInk : mutedInk,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class KpiMetricTile extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final String? subtitle;
  final IconData? icon;

  const KpiMetricTile({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.subtitle,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FintechCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: theme.textTheme.bodySmall?.color),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.sectionLabel(context).copyWith(
                    fontSize: 11.5,
                    letterSpacing: 0.25,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              color: valueColor ?? theme.textTheme.titleLarge?.color,
              fontWeight: FontWeight.w600,
              fontFeatures: AppTypography.tabularNums,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 3),
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

enum PortfolioChartMode {
  ttwror,
  irr,
  value,
}

/// Interactive Fintech line chart for Cumulative TTWROR %, Annualized IRR / TRI %, or Wealth vs Invested Capital.
/// Supports 1-finger scrubbing tooltip AND 2-finger date-range comparison!
class InteractivePortfolioChart extends StatefulWidget {
  final List<DailyValuationPoint> series;
  final String baseCurrency;
  final bool discreet;
  final bool showInvestedLine;
  final PortfolioChartMode chartMode;
  final List<double>? benchmarkCumulativeReturns;
  final String? benchmarkLabel;
  final double height;

  const InteractivePortfolioChart({
    super.key,
    required this.series,
    required this.baseCurrency,
    this.discreet = false,
    this.showInvestedLine = true,
    this.chartMode = PortfolioChartMode.value,
    this.benchmarkCumulativeReturns,
    this.benchmarkLabel,
    this.height = 220,
  });

  @override
  State<InteractivePortfolioChart> createState() => _InteractivePortfolioChartState();
}

class _InteractivePortfolioChartState extends State<InteractivePortfolioChart> {
  final Map<int, Offset> _activePointers = {};

  List<DailyValuationPoint> _downsample(List<DailyValuationPoint> raw, int maxPoints) {
    if (raw.length <= maxPoints) return raw;
    final step = (raw.length - 1) / (maxPoints - 1);
    return List.generate(maxPoints, (i) => raw[(i * step).round()]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (widget.series.length < 2) {
      return SizedBox(
        height: widget.height,
        child: Center(child: Text(l10n.chartNotEnoughData)),
      );
    }

    final pts = _downsample(widget.series, 90);
    final isPctMode = widget.chartMode != PortfolioChartMode.value;
    final isIrrMode = widget.chartMode == PortfolioChartMode.irr;
    final isPositive = switch (widget.chartMode) {
      PortfolioChartMode.ttwror => pts.last.cumulativeTtwror >= 0,
      PortfolioChartMode.irr => pts.last.cumulativeIrr >= 0,
      PortfolioChartMode.value => (pts.last.totalWealth - pts.first.totalWealth) >= 0,
    };
    final lineColor = isPositive ? AppColors.gain : AppColors.loss;

    final primarySpots = <FlSpot>[];
    final investedSpots = <FlSpot>[];
    final benchmarkSpots = <FlSpot>[];
    double minY = double.infinity;
    double maxY = double.negativeInfinity;

    final hasBench = widget.chartMode == PortfolioChartMode.ttwror &&
        widget.benchmarkCumulativeReturns != null &&
        widget.benchmarkCumulativeReturns!.length == widget.series.length;

    for (int i = 0; i < pts.length; i++) {
      final y = switch (widget.chartMode) {
        PortfolioChartMode.ttwror => pts[i].cumulativeTtwror * 100.0,
        PortfolioChartMode.irr => pts[i].cumulativeIrr * 100.0,
        PortfolioChartMode.value => pts[i].totalWealth,
      };
      primarySpots.add(FlSpot(i.toDouble(), y));
      minY = min(minY, y);
      maxY = max(maxY, y);

      if (!isPctMode && widget.showInvestedLine) {
        final inv = pts[i].investedCapital;
        investedSpots.add(FlSpot(i.toDouble(), inv));
        minY = min(minY, inv);
        maxY = max(maxY, inv);
      }

      if (hasBench) {
        final origIdx = widget.series.length <= 90
            ? i
            : ((i * (widget.series.length - 1)) / (pts.length - 1))
                .round()
                .clamp(0, widget.series.length - 1);
        final by = widget.benchmarkCumulativeReturns![origIdx] * 100.0;
        benchmarkSpots.add(FlSpot(i.toDouble(), by));
        minY = min(minY, by);
        maxY = max(maxY, by);
      }
    }

    final pad = max(1.0, (maxY - minY) * 0.12);
    final theme = Theme.of(context);
    const leftAxisWidth = 56.0;
    const bottomAxisHeight = 24.0;
    final isComparing = _activePointers.length >= 2;

    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final plotWidth = max(1.0, constraints.maxWidth - leftAxisWidth);
          int? idx1;
          int? idx2;
          double? x1;
          double? x2;

          if (isComparing) {
            final xs = _activePointers.values
                .map((o) => (o.dx - leftAxisWidth).clamp(0.0, plotWidth))
                .toList()
              ..sort();
            x1 = leftAxisWidth + xs.first;
            x2 = leftAxisWidth + xs.last;
            idx1 = ((xs.first / plotWidth) * (pts.length - 1)).round().clamp(0, pts.length - 1);
            idx2 = ((xs.last / plotWidth) * (pts.length - 1)).round().clamp(0, pts.length - 1);
          }

          Widget? compareBanner;
          if (idx1 != null && idx2 != null) {
            final p1 = pts[idx1];
            final p2 = pts[idx2];
            final wealthDelta = p2.totalWealth - p1.totalWealth;
            final ttwrorRel = (1.0 + p1.cumulativeTtwror).abs() > 1e-6
                ? ((1.0 + p2.cumulativeTtwror) / (1.0 + p1.cumulativeTtwror)) - 1.0
                : (p2.cumulativeTtwror - p1.cumulativeTtwror);
            final deltaPositive = switch (widget.chartMode) {
              PortfolioChartMode.ttwror => ttwrorRel >= 0,
              PortfolioChartMode.irr => p2.cumulativeIrr >= p1.cumulativeIrr,
              PortfolioChartMode.value => wealthDelta >= 0,
            };
            final deltaColor = deltaPositive ? AppColors.gain : AppColors.loss;

            final metricText = switch (widget.chartMode) {
              PortfolioChartMode.ttwror => '${l10n.ttwror} ${AppFormatters.percent(ttwrorRel)}',
              PortfolioChartMode.irr =>
                '${l10n.dashIrrShort} ${AppFormatters.percent(p1.cumulativeIrr)} → ${AppFormatters.percent(p2.cumulativeIrr)}',
              PortfolioChartMode.value =>
                '${AppFormatters.currency(wealthDelta, currencyCode: widget.baseCurrency, discreet: widget.discreet, signed: true)} (${AppFormatters.percent(ttwrorRel)})',
            };

            compareBanner = Positioned(
              top: 0,
              left: leftAxisWidth,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface.withValues(alpha: 0.96),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: deltaColor.withValues(alpha: 0.7)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.2),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Text(
                    '${AppFormatters.dateShort(p1.date)} → ${AppFormatters.dateShort(p2.date)} : $metricText',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: deltaColor,
                    ),
                  ),
                ),
              ),
            );
          }

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) => setState(() => _activePointers[e.pointer] = e.localPosition),
            onPointerMove: (e) {
              if (_activePointers.containsKey(e.pointer)) {
                setState(() => _activePointers[e.pointer] = e.localPosition);
              }
            },
            onPointerUp: (e) => setState(() => _activePointers.remove(e.pointer)),
            onPointerCancel: (e) => setState(() => _activePointers.remove(e.pointer)),
            child: Stack(
              children: [
                if (x1 != null && x2 != null) ...[
                  Positioned(
                    left: x1,
                    width: max(2.0, x2 - x1),
                    top: 0,
                    bottom: bottomAxisHeight,
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.14),
                          border: const Border.symmetric(
                            vertical: BorderSide(color: AppColors.primaryLight, width: 1.5),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                LineChart(
                  LineChartData(
                    minY: minY - pad,
                    maxY: maxY + pad,
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: max(1.0, (maxY - minY) / 4),
                      getDrawingHorizontalLine: (_) => FlLine(
                        color: theme.colorScheme.outline.withValues(alpha: 0.35),
                        strokeWidth: 1,
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: leftAxisWidth,
                          getTitlesWidget: (val, meta) {
                            if (val == meta.min || val == meta.max) return const SizedBox.shrink();
                            final text = isPctMode
                                ? '${val.toStringAsFixed(0)}%'
                                : AppFormatters.compactCurrency(
                                    val,
                                    currencyCode: widget.baseCurrency,
                                    discreet: widget.discreet,
                                  );
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Text(
                                text,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: theme.textTheme.bodySmall?.color,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: bottomAxisHeight,
                          interval: max(1, ((pts.length - 1) / 4).ceilToDouble()),
                          getTitlesWidget: (val, meta) {
                            final idx = val.round().clamp(0, pts.length - 1);
                            final step = max(1, ((pts.length - 1) / 4).ceil());
                            if (idx == pts.length - 1 && (pts.length - 1) % step < (step * 0.55)) {
                              return const SizedBox.shrink();
                            }
                            final d = pts[idx].date;
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                '${d.month.toString().padLeft(2, '0')}/${d.year.toString().substring(2)}',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: theme.textTheme.bodySmall?.color,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    lineTouchData: LineTouchData(
                      enabled: !isComparing,
                      handleBuiltInTouches: !isComparing,
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipColor: (_) => theme.colorScheme.surface,
                        tooltipBorder: BorderSide(color: theme.colorScheme.outline),
                        tooltipRoundedRadius: 12,
                        getTooltipItems: (touchedSpots) {
                          return touchedSpots.map((spot) {
                            final idx = spot.x.round().clamp(0, pts.length - 1);
                            final pt = pts[idx];
                            if (spot.barIndex == 0) {
                              final valStr = switch (widget.chartMode) {
                                PortfolioChartMode.ttwror => AppFormatters.percent(pt.cumulativeTtwror),
                                PortfolioChartMode.irr =>
                                  '${l10n.dashIrrShort} ${AppFormatters.percent(pt.cumulativeIrr)}',
                                PortfolioChartMode.value => AppFormatters.currency(
                                    pt.totalWealth,
                                    currencyCode: widget.baseCurrency,
                                    discreet: widget.discreet,
                                  ),
                              };
                              return LineTooltipItem(
                                '${AppFormatters.dateShort(pt.date)}\n$valStr',
                                TextStyle(
                                  color: lineColor,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              );
                            } else if (hasBench) {
                              return LineTooltipItem(
                                '${widget.benchmarkLabel ?? l10n.chartBenchmark} : ${AppFormatters.percent(spot.y / 100.0)}',
                                const TextStyle(
                                  color: AppColors.warning,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11,
                                ),
                              );
                            } else {
                              return LineTooltipItem(
                                l10n.chartInvestedTooltip(
                                  AppFormatters.currency(
                                    pt.investedCapital,
                                    currencyCode: widget.baseCurrency,
                                    discreet: widget.discreet,
                                  ),
                                ),
                                const TextStyle(
                                  color: AppColors.primaryLight,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11,
                                ),
                              );
                            }
                          }).toList();
                        },
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: primarySpots,
                        isCurved: true,
                        curveSmoothness: 0.16,
                        color: lineColor,
                        barWidth: 2.0,
                        dotData: const FlDotData(show: false),
                        belowBarData: BarAreaData(
                          show: true,
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              lineColor.withValues(alpha: 0.11),
                              lineColor.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                      if (!isPctMode &&
                          !isIrrMode &&
                          widget.showInvestedLine &&
                          investedSpots.isNotEmpty)
                        LineChartBarData(
                          spots: investedSpots,
                          isCurved: false,
                          color: AppColors.secondary.withValues(alpha: 0.8),
                          barWidth: 1.5,
                          dashArray: [5, 4],
                          dotData: const FlDotData(show: false),
                        ),
                      if (hasBench && benchmarkSpots.isNotEmpty)
                        LineChartBarData(
                          spots: benchmarkSpots,
                          isCurved: true,
                          curveSmoothness: 0.16,
                          color: AppColors.secondary,
                          barWidth: 1.8,
                          dashArray: [5, 4],
                          dotData: const FlDotData(show: false),
                        ),
                    ],
                  ),
                ),
                ?compareBanner,
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Monthly Returns Heatmap (Portfolio Performance signature feature).
class MonthlyReturnsHeatmap extends StatelessWidget {
  final Map<int, Map<int, double>> heatmap;
  final Map<int, double> yearlyReturns;

  const MonthlyReturnsHeatmap({
    super.key,
    required this.heatmap,
    required this.yearlyReturns,
  });

  static const _months = ['J', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'];

  Color _cellColor(double? r, BuildContext context) {
    if (r == null) return Theme.of(context).colorScheme.surface;
    final clamped = r.clamp(-0.12, 0.12);
    final intensity = (clamped.abs() / 0.12).clamp(0.14, 0.85);
    return r >= 0
        ? AppColors.gain.withValues(alpha: intensity)
        : AppColors.loss.withValues(alpha: intensity);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final years = heatmap.keys.toList()..sort((a, b) => b.compareTo(a));
    if (years.isEmpty) {
      return Center(child: Text(l10n.chartNoMonthlyData));
    }

    final theme = Theme.of(context);
    final cardSurface = theme.cardTheme.color ?? theme.colorScheme.surface;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(width: 44),
              ..._months.map(
                (m) => SizedBox(
                  width: 46,
                  child: Center(
                    child: Text(
                      m,
                      style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 58,
                child: Center(
                  child: Text(
                    l10n.chartHeatmapTotal,
                    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...years.map((year) {
            final row = heatmap[year] ?? const {};
            final yTot = yearlyReturns[year];
            final yBg = _cellColor(yTot != null ? yTot / 2.5 : null, context);
            final yFg = yTot != null
                ? AppColors.contrastingTextOn(yBg, cardSurface)
                : theme.textTheme.bodySmall?.color;
            return Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    child: Text(
                      '$year',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ),
                  for (int m = 1; m <= 12; m++)
                    Builder(
                      builder: (_) {
                        final cellVal = row[m];
                        final cellBg = _cellColor(cellVal, context);
                        final cellFg = cellVal != null
                            ? AppColors.contrastingTextOn(cellBg, cardSurface)
                            : theme.textTheme.bodySmall?.color;
                        return Container(
                          width: 42,
                          height: 30,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: cellBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            cellVal != null ? (cellVal * 100).toStringAsFixed(1) : '·',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: cellFg,
                            ),
                          ),
                        );
                      },
                    ),
                  Container(
                    width: 54,
                    height: 30,
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: yBg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: (yTot ?? 0) >= 0 ? AppColors.gain : AppColors.loss,
                        width: 1,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      yTot != null ? '${(yTot * 100).toStringAsFixed(1)}%' : '—',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: yFg,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
