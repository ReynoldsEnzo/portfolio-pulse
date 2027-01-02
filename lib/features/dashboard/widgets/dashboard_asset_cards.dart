part of '../dashboard_screen.dart';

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
          '$label ',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
            fontFeatures: AppTypography.tabularNums,
          ),
        ),
      ],
    );
  }
}

/// Editorial Swiss ledger holding row showing Monogram, Name, Shares @ Price,
/// Market Value, Weight, and inline 24h / Total Return figures without heavy nested boxes.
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
    final l10n = context.l10n;
    final rawCode = (position.security.tickerSymbol ?? position.security.name).trim();
    final badgeText = rawCode.length >= 2
        ? rawCode.substring(0, 2).toUpperCase()
        : rawCode.toUpperCase();

    final color24h =
        position.dailyChangeBase >= 0 ? AppColors.gainFor(context) : AppColors.lossFor(context);
    final colorTot =
        position.totalGainBase >= 0 ? AppColors.gainFor(context) : AppColors.lossFor(context);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: theme.colorScheme.outline,
                      width: 0.8,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                      fontSize: 11.5,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        position.security.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontSize: 14.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.dashSharesAtPrice(
                          AppFormatters.shares(position.shares, discreet: discreet),
                          AppFormatters.currency(
                            position.latestPriceNative,
                            currencyCode: position.security.currencyCode,
                          ),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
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
                      style: AppTypography.tabular(
                        theme.textTheme.titleMedium,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${(position.weightInPortfolio * 100).toStringAsFixed(1)}%',
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 9),
            Row(
              children: [
                const SizedBox(width: 48),
                Expanded(
                  child: Row(
                    children: [
                      Text(
                        '${l10n.dashLabel24h} ',
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                      ),
                      Flexible(
                        child: Text(
                          '${AppFormatters.currency(position.dailyChangeBase, currencyCode: baseCurrency, discreet: discreet, signed: true)} (${AppFormatters.percent(position.dailyChangeRatio)})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: color24h,
                            fontFeatures: AppTypography.tabularNums,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${l10n.totalReturn} ',
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                      ),
                      Flexible(
                        child: Text(
                          AppFormatters.percent(position.totalGainRatio, signed: true),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colorTot,
                            fontFeatures: AppTypography.tabularNums,
                          ),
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
    );
  }
}
