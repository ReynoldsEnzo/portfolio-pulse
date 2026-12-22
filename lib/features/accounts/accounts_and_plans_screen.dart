import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/generated/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../domain/models/portfolio_models.dart';
import '../../state/portfolio_providers.dart';

class AccountsAndPlansScreen extends ConsumerWidget {
  final int initialTab;

  const AccountsAndPlansScreen({super.key, this.initialTab = 0});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(portfolioProvider).client;
    final discreet = ref.watch(appSettingsProvider).discreetMode;

    if (client == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final l10n = AppLocalizations.of(context);

    return DefaultTabController(
      length: 4,
      initialIndex: initialTab.clamp(0, 3),
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n?.accountsTabTitle ?? 'Comptes, Plans & Listes'),
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: l10n?.accounts ?? 'Comptes'),
              Tab(text: l10n?.portfolios ?? 'Portefeuilles'),
              Tab(text: l10n?.investmentPlans ?? 'Plans DCA'),
              Tab(text: l10n?.watchlists ?? 'Watchlists'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _AccountsTab(client: client, discreet: discreet),
            _PortfoliosTab(client: client),
            _PlansTab(client: client, discreet: discreet),
            _WatchlistsTab(client: client),
          ],
        ),
      ),
    );
  }
}

class _AccountsTab extends ConsumerWidget {
  final PortfolioClient client;
  final bool discreet;

  const _AccountsTab({required this.client, required this.discreet});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editAccount(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Compte'),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        itemCount: client.accounts.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final acc = client.accounts[i];
          final bal = acc.balanceOn(now);
          return FintechCard(
            onTap: () => _editAccount(context, ref, existing: acc),
            child: Row(
              children: [
                const CircleAvatar(
                  backgroundColor: AppColors.gainSoft,
                  child: Icon(Icons.account_balance_rounded, color: AppColors.gain, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(acc.name, style: Theme.of(context).textTheme.titleMedium),
                      Text(
                        '${acc.currencyCode} • ${acc.transactions.length} opérations',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (acc.note != null && acc.note!.isNotEmpty)
                        Text(acc.note!, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                Text(
                  AppFormatters.currency(bal, currencyCode: acc.currencyCode, discreet: discreet),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _editAccount(BuildContext context, WidgetRef ref, {Account? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final currCtrl = TextEditingController(text: existing?.currencyCode ?? client.baseCurrency);
    final noteCtrl = TextEditingController(text: existing?.note ?? '');
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Nouveau compte espèces' : 'Modifier le compte'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nom')),
            const SizedBox(height: 10),
            TextField(controller: currCtrl, decoration: const InputDecoration(labelText: 'Devise')),
            const SizedBox(height: 10),
            TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Note')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
      if (ok == true && nameCtrl.text.trim().isNotEmpty) {
        final acc = existing ?? Account(name: nameCtrl.text.trim());
        acc.name = nameCtrl.text.trim();
        acc.currencyCode = currCtrl.text.trim().toUpperCase();
        acc.note = noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim();
        acc.updatedAt = DateTime.now();
        await ref.read(portfolioProvider.notifier).saveAccount(acc);
      }
    } finally {
      nameCtrl.dispose();
      currCtrl.dispose();
      noteCtrl.dispose();
    }
  }
}

class _PortfoliosTab extends ConsumerWidget {
  final PortfolioClient client;

  const _PortfoliosTab({required this.client});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editPortfolio(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Portefeuille'),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        itemCount: client.portfolios.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final p = client.portfolios[i];
          final refAcc = client.findAccountByUuid(p.referenceAccountUuid);
          return FintechCard(
            onTap: () => _editPortfolio(context, ref, existing: p),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppColors.primary.withValues(alpha: 0.14),
                child: const Icon(Icons.work_outline_rounded, color: AppColors.primaryLight),
              ),
              title: Text(p.name, style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(
                '${p.transactions.length} opérations • Compte réf: ${refAcc?.name ?? 'Aucun'}',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          );
        },
      ),
    );
  }

  Future<void> _editPortfolio(BuildContext context, WidgetRef ref, {Portfolio? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final noteCtrl = TextEditingController(text: existing?.note ?? '');
    String? refAccUuid = existing?.referenceAccountUuid ?? client.accounts.firstOrNull?.uuid;
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null ? 'Nouveau portefeuille titres' : 'Modifier le portefeuille'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nom')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: client.accounts.any((a) => a.uuid == refAccUuid) ? refAccUuid : null,
                decoration: const InputDecoration(labelText: 'Compte espèces de référence'),
                items: client.accounts
                    .map((a) => DropdownMenuItem(value: a.uuid, child: Text(a.name)))
                    .toList(),
                onChanged: (v) => setLocal(() => refAccUuid = v),
              ),
              const SizedBox(height: 10),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Note')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
      if (ok == true && nameCtrl.text.trim().isNotEmpty) {
        final p = existing ?? Portfolio(name: nameCtrl.text.trim());
        p.name = nameCtrl.text.trim();
        p.referenceAccountUuid = refAccUuid;
        p.note = noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim();
        p.updatedAt = DateTime.now();
        await ref.read(portfolioProvider.notifier).savePortfolio(p);
      }
    } finally {
      nameCtrl.dispose();
      noteCtrl.dispose();
    }
  }
}

class _PlansTab extends ConsumerWidget {
  final PortfolioClient client;
  final bool discreet;

  const _PlansTab({required this.client, required this.discreet});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editPlan(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Plan DCA'),
      ),
      body: client.plans.isEmpty
          ? const Center(child: Text('Aucun plan d\'épargne configuré'))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: client.plans.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final plan = client.plans[i];
                final sec = client.findSecurityByUuid(plan.securityUuid);
                return FintechCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(plan.name, style: Theme.of(context).textTheme.titleMedium),
                          ),
                          Text(
                            AppFormatters.currency(
                              plan.amount,
                              currencyCode: client.baseCurrency,
                              discreet: discreet,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primaryLight),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${sec?.name ?? 'Titre'} • Tous les ${plan.intervalMonths} mois • ${plan.transactionUuids.length} exécutions',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _editPlan(context, ref, existing: plan, index: i),
                            icon: const Icon(Icons.edit_rounded, size: 16),
                            label: const Text('Modifier'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: () async {
                              await ref.read(portfolioProvider.notifier).executeInvestmentPlanNow(plan);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Plan "${plan.name}" exécuté au cours actuel.')),
                                );
                              }
                            },
                            icon: const Icon(Icons.play_arrow_rounded, size: 18),
                            label: const Text('Exécuter'),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Future<void> _editPlan(
    BuildContext context,
    WidgetRef ref, {
    InvestmentPlan? existing,
    int? index,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final amtCtrl = TextEditingController(
      text: existing != null ? existing.amount.toStringAsFixed(2) : '200',
    );
    final feesCtrl = TextEditingController(
      text: existing != null ? existing.fees.toStringAsFixed(2) : '0',
    );
    String? secUuid = existing?.securityUuid ?? client.securities.firstOrNull?.uuid;
    String? portUuid = existing?.portfolioUuid ?? client.portfolios.firstOrNull?.uuid;
    String? accUuid = existing?.accountUuid ?? client.accounts.firstOrNull?.uuid;
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null ? 'Nouveau plan d\'épargne' : 'Modifier le plan'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nom')),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: client.securities.any((s) => s.uuid == secUuid) ? secUuid : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Titre'),
                  items: client.securities
                      .map((s) => DropdownMenuItem(value: s.uuid, child: Text(s.name, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) => setLocal(() => secUuid = v),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: client.portfolios.any((p) => p.uuid == portUuid) ? portUuid : null,
                  decoration: const InputDecoration(labelText: 'Portefeuille'),
                  items: client.portfolios
                      .map((p) => DropdownMenuItem(value: p.uuid, child: Text(p.name)))
                      .toList(),
                  onChanged: (v) => setLocal(() => portUuid = v),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: client.accounts.any((a) => a.uuid == accUuid) ? accUuid : null,
                  decoration: const InputDecoration(labelText: 'Compte'),
                  items: client.accounts
                      .map((a) => DropdownMenuItem(value: a.uuid, child: Text(a.name)))
                      .toList(),
                  onChanged: (v) => setLocal(() => accUuid = v),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: amtCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Montant'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: feesCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Frais'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
      if (ok == true && nameCtrl.text.trim().isNotEmpty) {
        final plan = InvestmentPlan(
          name: nameCtrl.text.trim(),
          securityUuid: secUuid,
          portfolioUuid: portUuid,
          accountUuid: accUuid,
          startDate: existing?.startDate ?? DateTime.now(),
          intervalMonths: existing?.intervalMonths ?? 1,
          amountRaw: PpScale.doubleToAmount(double.tryParse(amtCtrl.text.replaceAll(',', '.')) ?? 0),
          feesRaw: PpScale.doubleToAmount(double.tryParse(feesCtrl.text.replaceAll(',', '.')) ?? 0),
          transactionUuids: existing?.transactionUuids,
        );
        await ref.read(portfolioProvider.notifier).saveInvestmentPlan(plan, replaceIndex: index);
      }
    } finally {
      nameCtrl.dispose();
      amtCtrl.dispose();
      feesCtrl.dispose();
    }
  }
}

class _WatchlistsTab extends ConsumerWidget {
  final PortfolioClient client;

  const _WatchlistsTab({required this.client});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _createWatchlist(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Watchlist'),
      ),
      body: client.watchlists.isEmpty
          ? const Center(child: Text('Aucune watchlist'))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: client.watchlists.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, i) {
                final wl = client.watchlists[i];
                final secs = wl.securityUuids
                    .map((id) => client.findSecurityByUuid(id))
                    .whereType<Security>()
                    .toList();
                return FintechCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(wl.name, style: Theme.of(context).textTheme.titleMedium),
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, size: 19),
                            onPressed: () =>
                                ref.read(portfolioProvider.notifier).deleteWatchlist(i),
                          ),
                        ],
                      ),
                      const Divider(),
                      if (secs.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text('Aucun titre dans cette liste'),
                        )
                      else
                        ...secs.map(
                          (s) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            onTap: () => context.push('/security/${s.uuid}'),
                            title: Text(s.name),
                            subtitle: Text(s.tickerSymbol ?? s.isin ?? ''),
                            trailing: Text(
                              AppFormatters.currency(s.latestPrice, currencyCode: s.currencyCode),
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Future<void> _createWatchlist(BuildContext context, WidgetRef ref) async {
    final nameCtrl = TextEditingController();
    final selected = <String>{};
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Nouvelle Watchlist'),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nom')),
                const SizedBox(height: 10),
                SizedBox(
                  height: 200,
                  child: ListView(
                    children: client.securities
                        .map(
                          (s) => CheckboxListTile(
                            dense: true,
                            value: selected.contains(s.uuid),
                            title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            onChanged: (v) => setLocal(() {
                              if (v == true) {
                                selected.add(s.uuid);
                              } else {
                                selected.remove(s.uuid);
                              }
                            }),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Créer')),
          ],
        ),
      ),
    );
      if (ok == true && nameCtrl.text.trim().isNotEmpty) {
        await ref
            .read(portfolioProvider.notifier)
            .saveWatchlist(Watchlist(name: nameCtrl.text.trim(), securityUuids: selected.toList()));
      }
    } finally {
      nameCtrl.dispose();
    }
  }
}
