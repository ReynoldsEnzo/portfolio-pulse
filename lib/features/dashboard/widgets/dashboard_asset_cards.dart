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
    final l10n = context.l10n;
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
                      l10n.dashSharesAtPrice(
                        AppFormatters.shares(position.shares, discreet: discreet),
                        AppFormatters.currency(
                          position.latestPriceNative,
                          currencyCode: position.security.currencyCode,
                        ),
                      ),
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
                        l10n.dashLabel24h,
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
                        l10n.totalReturn,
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
