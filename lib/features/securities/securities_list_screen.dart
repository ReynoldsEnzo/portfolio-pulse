import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../core/widgets/portfolio_screen_scaffold.dart';
import '../../state/portfolio_providers.dart';
import 'security_detail_screen.dart';

class SecuritiesListScreen extends ConsumerStatefulWidget {
  const SecuritiesListScreen({super.key});

  @override
  ConsumerState<SecuritiesListScreen> createState() => _SecuritiesListScreenState();
}

class _SecuritiesListScreenState extends ConsumerState<SecuritiesListScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(portfolioProvider).client;
    final l10n = context.l10n;
    if (client == null) {
      return PortfolioScreenGuard(title: l10n.allSecuritiesTitle);
    }

    final secs = client.securities.where((s) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return s.name.toLowerCase().contains(q) ||
          (s.tickerSymbol?.toLowerCase().contains(q) ?? false) ||
          (s.isin?.toLowerCase().contains(q) ?? false);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('${l10n.allSecuritiesTitle} (${secs.length})'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showSecurityEditorDialog(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.newSecurity),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              decoration: InputDecoration(
                hintText: l10n.search,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
              itemCount: secs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final sec = secs[idx];
                return FintechCard(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  onTap: () => context.push('/security/${sec.uuid}'),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(sec.name, style: Theme.of(context).textTheme.titleMedium),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (sec.tickerSymbol != null) sec.tickerSymbol!,
                                if (sec.isin != null) sec.isin!,
                                (sec.feed == null || sec.feed == 'MANUAL')
                                    ? l10n.secFeedManual
                                    : sec.feed!,
                              ].join(' • '),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            AppFormatters.currency(sec.latestPrice, currencyCode: sec.currencyCode),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                          if (sec.latestPriceDate != null)
                            Text(
                              AppFormatters.dateShort(sec.latestPriceDate!),
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10.5),
                            ),
                        ],
                      ),
                    ],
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
