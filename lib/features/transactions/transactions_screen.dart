import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../state/portfolio_providers.dart';
import 'transaction_editor_screen.dart';

enum _TxFilter { all, trades, dividends, cash }

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  _TxFilter _filter = _TxFilter.all;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final allTxs = ref.watch(unifiedTransactionsProvider);
    final settings = ref.watch(appSettingsProvider);
    final discreet = settings.discreetMode;
    final theme = Theme.of(context);
    final l10n = context.l10n;

    final filtered = allTxs.where((tx) {
      final matchesFilter = switch (_filter) {
        _TxFilter.all => true,
        _TxFilter.trades => tx.portfolioTx != null,
        _TxFilter.dividends => tx.typeLabelKey == 'DIVIDENDS' ||
            tx.typeLabelKey == 'INTEREST' ||
            tx.typeLabelKey == 'INTEREST_CHARGE',
        _TxFilter.cash => tx.typeLabelKey == 'DEPOSIT' ||
            tx.typeLabelKey == 'REMOVAL' ||
            tx.typeLabelKey == 'TRANSFER_IN' ||
            tx.typeLabelKey == 'TRANSFER_OUT' ||
            tx.typeLabelKey == 'FEES' ||
            tx.typeLabelKey == 'FEES_REFUND' ||
            tx.typeLabelKey == 'TAXES' ||
            tx.typeLabelKey == 'TAX_REFUND',
      };
      if (!matchesFilter) return false;
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return tx.title.toLowerCase().contains(q) ||
          (tx.note?.toLowerCase().contains(q) ?? false) ||
          tx.typeLabelKey.toLowerCase().contains(q) ||
          localizedTxTypeLabel(l10n, tx.typeLabelKey).toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('${l10n.navTransactions} (${filtered.length})'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: l10n.search,
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  ),
                  onChanged: (v) => setState(() => _query = v.trim()),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _FilterChipBtn(
                        label: l10n.filterAll,
                        selected: _filter == _TxFilter.all,
                        onTap: () => setState(() => _filter = _TxFilter.all),
                      ),
                      const SizedBox(width: 6),
                      _FilterChipBtn(
                        label: l10n.filterTrades,
                        selected: _filter == _TxFilter.trades,
                        onTap: () => setState(() => _filter = _TxFilter.trades),
                      ),
                      const SizedBox(width: 6),
                      _FilterChipBtn(
                        label: l10n.filterDividendsInterest,
                        selected: _filter == _TxFilter.dividends,
                        onTap: () => setState(() => _filter = _TxFilter.dividends),
                      ),
                      const SizedBox(width: 6),
                      _FilterChipBtn(
                        label: l10n.filterCashFlows,
                        selected: _filter == _TxFilter.cash,
                        onTap: () => setState(() => _filter = _TxFilter.cash),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(child: Text(l10n.txEmptyState))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final tx = filtered[index];
                      return _TransactionCard(
                        tx: tx,
                        discreet: discreet,
                        theme: theme,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TransactionEditorScreen(existing: tx),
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
}

class _FilterChipBtn extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChipBtn({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}

class _TransactionCard extends StatelessWidget {
  final UnifiedTransaction tx;
  final bool discreet;
  final ThemeData theme;
  final VoidCallback onTap;

  const _TransactionCard({
    required this.tx,
    required this.discreet,
    required this.theme,
    required this.onTap,
  });

  (IconData, Color) _meta() {
    switch (tx.typeLabelKey) {
      case 'BUY':
        return (Icons.add_shopping_cart_rounded, AppColors.primaryLight);
      case 'SELL':
        return (Icons.sell_rounded, AppColors.warning);
      case 'DELIVERY_INBOUND':
        return (Icons.move_to_inbox_rounded, AppColors.primaryLight);
      case 'DELIVERY_OUTBOUND':
        return (Icons.outbox_rounded, AppColors.warning);
      case 'DIVIDENDS':
        return (Icons.payments_rounded, AppColors.gain);
      case 'INTEREST':
        return (Icons.savings_rounded, AppColors.gain);
      case 'INTEREST_CHARGE':
        return (Icons.money_off_rounded, AppColors.loss);
      case 'DEPOSIT':
        return (Icons.arrow_downward_rounded, AppColors.secondary);
      case 'REMOVAL':
        return (Icons.arrow_upward_rounded, AppColors.loss);
      case 'FEES':
        return (Icons.receipt_long_rounded, AppColors.loss);
      case 'FEES_REFUND':
        return (Icons.receipt_long_rounded, AppColors.gain);
      case 'TAXES':
        return (Icons.account_balance_rounded, AppColors.loss);
      case 'TAX_REFUND':
        return (Icons.account_balance_rounded, AppColors.gain);
      default:
        return (Icons.swap_horiz_rounded, AppColors.secondary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = localizedTxTypeLabel(l10n, tx.typeLabelKey);
    final (icon, color) = _meta();
    return FintechCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    label,
                    AppFormatters.dateShort(tx.date),
                    if (tx.shares > 0)
                      l10n.txSharesCount(AppFormatters.shares(tx.shares, discreet: discreet)),
                  ].join(' • '),
                  style: theme.textTheme.bodySmall,
                ),
                if (tx.note != null && tx.note!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    tx.note!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                AppFormatters.currency(
                  tx.isPositiveCashflow ? tx.amountNative : -tx.amountNative,
                  currencyCode: tx.currencyCode,
                  discreet: discreet,
                  signed: true,
                ),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                  color: tx.isPositiveCashflow ? AppColors.gain : null,
                ),
              ),
              if (tx.fees > 0 || tx.taxes > 0)
                Text(
                  l10n.txFeesTaxesPrefix(
                    AppFormatters.currency(
                      tx.fees + tx.taxes,
                      currencyCode: tx.currencyCode,
                      discreet: discreet,
                    ),
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 10),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
