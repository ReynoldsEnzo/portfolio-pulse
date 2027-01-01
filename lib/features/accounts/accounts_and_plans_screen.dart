import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatting/formatters.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';
import '../../core/widgets/portfolio_screen_scaffold.dart';
import '../../domain/models/portfolio_models.dart';
import '../../state/portfolio_providers.dart';

class AccountsAndPlansScreen extends ConsumerWidget {
  final int initialTab;

  const AccountsAndPlansScreen({super.key, this.initialTab = 0});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(portfolioProvider).client;
    final discreet = ref.watch(appSettingsProvider).discreetMode;
    final l10n = context.l10n;

    if (client == null) {
      return PortfolioScreenGuard(title: l10n.accountsTabTitle);
    }

    return DefaultTabController(
      length: 4,
      initialIndex: initialTab.clamp(0, 3),
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.accountsTabTitle),
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: l10n.accounts),
              Tab(text: l10n.portfolios),
              Tab(text: l10n.investmentPlans),
              Tab(text: l10n.watchlists),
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
    final l10n = context.l10n;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editAccount(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.accAccountSingular),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        itemCount: client.accounts.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final acc = client.accounts[i];
          final bal = acc.balanceOn(now);
          return FintechCard(
            onTap: () => _editAccount(context, ref, existingUuid: acc.uuid),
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
                        l10n.accCurrencyTxCount(acc.currencyCode, acc.transactions.length),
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

  Future<void> _editAccount(BuildContext context, WidgetRef ref, {String? existingUuid}) async {
    final openedEpoch = ref.read(portfolioProvider.notifier).portfolioEpoch;
    final existing = existingUuid != null ? client.findAccountByUuid(existingUuid) : null;
    final result = await showDialog<({String name, String currency, String? note})>(
      context: context,
      builder: (_) => _AccountEditorDialog(
        isEdit: existing != null,
        initialName: existing?.name,
        initialCurrency: existing?.currencyCode ?? client.baseCurrency,
        initialNote: existing?.note,
        currencyLocked: existing != null && existing.transactions.isNotEmpty,
        defaultCurrency: client.baseCurrency,
      ),
    );
    if (result == null || result.name.isEmpty || !context.mounted) return;
    try {
      final crud = ref.read(portfolioCrudProvider);
      if (existingUuid != null) {
        await crud.updateAccount(
          uuid: existingUuid,
          name: result.name,
          currencyCode: result.currency,
          note: result.note,
          clearNote: result.note == null,
          expectedEpoch: openedEpoch,
        );
      } else {
        await crud.createAccount(
          name: result.name,
          currencyCode: result.currency,
          note: result.note,
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

class _PortfoliosTab extends ConsumerWidget {
  final PortfolioClient client;

  const _PortfoliosTab({required this.client});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editPortfolio(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.accPortfolioSingular),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
        itemCount: client.portfolios.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final p = client.portfolios[i];
          final refAcc = client.findAccountByUuid(p.referenceAccountUuid);
          return FintechCard(
            onTap: () => _editPortfolio(context, ref, existingUuid: p.uuid),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppColors.primary.withValues(alpha: 0.14),
                child: const Icon(Icons.work_outline_rounded, color: AppColors.primaryLight),
              ),
              title: Text(p.name, style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(
                l10n.accPortfolioSubtitle(p.transactions.length, refAcc?.name ?? l10n.commonNone),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          );
        },
      ),
    );
  }

  Future<void> _editPortfolio(BuildContext context, WidgetRef ref, {String? existingUuid}) async {
    final openedEpoch = ref.read(portfolioProvider.notifier).portfolioEpoch;
    final existing = existingUuid != null ? client.findPortfolioByUuid(existingUuid) : null;
    final accountOptions = [
      for (final a in client.accounts) (uuid: a.uuid, name: a.name),
    ];
    final result = await showDialog<({String name, String? refAccUuid, String? note})>(
      context: context,
      builder: (_) => _PortfolioEditorDialog(
        isEdit: existing != null,
        initialName: existing?.name,
        initialNote: existing?.note,
        // Never silently rebind an existing portfolio's null referenceAccountUuid to accounts.first.
        initialRefAccUuid: existing != null
            ? existing.referenceAccountUuid
            : accountOptions.firstOrNull?.uuid,
        accountOptions: accountOptions,
      ),
    );
    if (result == null || result.name.isEmpty || !context.mounted) return;
    try {
      final crud = ref.read(portfolioCrudProvider);
      if (existingUuid != null) {
        await crud.updatePortfolio(
          uuid: existingUuid,
          name: result.name,
          referenceAccountUuid: result.refAccUuid,
          clearReferenceAccount: result.refAccUuid == null,
          note: result.note,
          clearNote: result.note == null,
          expectedEpoch: openedEpoch,
        );
      } else {
        await crud.createPortfolio(
          name: result.name,
          referenceAccountUuid: result.refAccUuid,
          note: result.note,
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

class _PlansTab extends ConsumerStatefulWidget {
  final PortfolioClient client;
  final bool discreet;

  const _PlansTab({required this.client, required this.discreet});

  @override
  ConsumerState<_PlansTab> createState() => _PlansTabState();
}

class _PlansTabState extends ConsumerState<_PlansTab> {
  final Set<String> _executingPlanIds = <String>{};

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final client = widget.client;
    final discreet = widget.discreet;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editPlan(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.accPlanFab),
      ),
      body: client.plans.isEmpty
          ? Center(child: Text(l10n.accNoPlans))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: client.plans.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final plan = client.plans[i];
                final sec = client.findSecurityByUuid(plan.securityUuid);
                final acc = client.findAccountByUuid(plan.accountUuid);
                final planCurrency =
                    acc?.currencyCode ?? sec?.currencyCode ?? client.baseCurrency;
                final isBusy = _executingPlanIds.contains(plan.internalId);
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
                              currencyCode: planCurrency,
                              discreet: discreet,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primaryLight),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.accPlanSubtitle(
                          sec?.name ?? l10n.commonSecurity,
                          plan.intervalMonths,
                          plan.transactionUuids.length,
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton.icon(
                            onPressed: isBusy
                                ? null
                                : () => _editPlan(context, ref, existingPlanId: plan.internalId),
                            icon: const Icon(Icons.edit_rounded, size: 16),
                            label: Text(l10n.commonEdit),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: isBusy
                                ? null
                                : () => _confirmAndExecutePlan(
                                      planId: plan.internalId,
                                      planName: plan.name,
                                      securityName: sec?.name ?? l10n.commonSecurity,
                                      amount: plan.amount,
                                      currencyCode: planCurrency,
                                    ),
                            icon: isBusy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.play_arrow_rounded, size: 18),
                            label: Text(l10n.commonExecute),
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

  Future<void> _confirmAndExecutePlan({
    required String planId,
    required String planName,
    required String securityName,
    required double amount,
    required String currencyCode,
  }) async {
    if (_executingPlanIds.contains(planId)) return;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.dashExecutePlanTitle(planName)),
        content: Text(
          '$securityName • '
          '${AppFormatters.currency(amount, currencyCode: currencyCode, discreet: widget.discreet)}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.dashConfirmBuy),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_executingPlanIds.contains(planId)) return;

    setState(() => _executingPlanIds.add(planId));
    try {
      await ref.read(portfolioCrudProvider).executeInvestmentPlanNow(planId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.accPlanExecutedSnack(planName))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _executingPlanIds.remove(planId));
      }
    }
  }

  Future<void> _editPlan(
    BuildContext context,
    WidgetRef ref, {
    String? existingPlanId,
  }) async {
    final openedEpoch = ref.read(portfolioProvider.notifier).portfolioEpoch;
    final client = widget.client;
    final existing =
        existingPlanId != null ? client.findPlanByInternalId(existingPlanId) : null;
    final securityOptions = [
      for (final s in client.securities) (uuid: s.uuid, name: s.name),
    ];
    final portfolioOptions = [
      for (final p in client.portfolios) (uuid: p.uuid, name: p.name),
    ];
    final accountOptions = [
      for (final a in client.accounts) (uuid: a.uuid, name: a.name),
    ];
    final result = await showDialog<
        ({
          String name,
          String? secUuid,
          String? portUuid,
          String? accUuid,
          double amount,
          double fees,
        })>(
      context: context,
      builder: (_) => _InvestmentPlanEditorDialog(
        isEdit: existing != null,
        initialName: existing?.name,
        initialAmount: existing?.amount ?? 200.0,
        initialFees: existing?.fees ?? 0.0,
        // Never silently rebind null links on an existing plan to `.first`.
        initialSecUuid:
            existing != null ? existing.securityUuid : securityOptions.firstOrNull?.uuid,
        initialPortUuid:
            existing != null ? existing.portfolioUuid : portfolioOptions.firstOrNull?.uuid,
        initialAccUuid:
            existing != null ? existing.accountUuid : accountOptions.firstOrNull?.uuid,
        securityOptions: securityOptions,
        portfolioOptions: portfolioOptions,
        accountOptions: accountOptions,
      ),
    );
    if (result == null || result.name.isEmpty || !context.mounted) return;
    try {
      final crud = ref.read(portfolioCrudProvider);
      if (existingPlanId != null) {
        await crud.updateInvestmentPlan(
          internalId: existingPlanId,
          name: result.name,
          securityUuid: result.secUuid,
          clearSecurity: result.secUuid == null,
          portfolioUuid: result.portUuid,
          clearPortfolio: result.portUuid == null,
          accountUuid: result.accUuid,
          clearAccount: result.accUuid == null,
          amount: result.amount,
          fees: result.fees,
          expectedEpoch: openedEpoch,
        );
      } else {
        await crud.createInvestmentPlan(
          name: result.name,
          securityUuid: result.secUuid,
          portfolioUuid: result.portUuid,
          accountUuid: result.accUuid,
          amount: result.amount,
          fees: result.fees,
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

class _WatchlistsTab extends ConsumerWidget {
  final PortfolioClient client;

  const _WatchlistsTab({required this.client});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _createWatchlist(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.accWatchlistSingular),
      ),
      body: client.watchlists.isEmpty
          ? Center(child: Text(l10n.accNoWatchlists))
          : CustomScrollView(
              slivers: [
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                for (int i = 0; i < client.watchlists.length; i++) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    sliver: _buildWatchlistSliver(context, ref, client.watchlists[i], i),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 78)),
              ],
            ),
    );
  }

  Widget _buildWatchlistSliver(
    BuildContext context,
    WidgetRef ref,
    Watchlist wl,
    int wlIndex,
  ) {
    final l10n = context.l10n;
    final secs = wl.securityUuids
        .map((id) => client.findSecurityByUuid(id))
        .whereType<Security>()
        .toList();
    final itemCount = 1 + (secs.isEmpty ? 1 : secs.length);
    return SliverList.builder(
      itemCount: itemCount,
      itemBuilder: (context, idx) {
        if (idx == 0) {
          return FintechGroupedCardRow(
            index: 0,
            count: itemCount,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(wl.name, style: Theme.of(context).textTheme.titleMedium),
                  ),
                  IconButton(
                    tooltip: l10n.delete,
                    icon: const Icon(Icons.delete_outline_rounded, size: 19),
                    onPressed: () => _confirmDeleteWatchlist(
                      context,
                      ref,
                      watchlistId: wl.internalId,
                      watchlistName: wl.name,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        if (secs.isEmpty) {
          return FintechGroupedCardRow(
            index: 1,
            count: itemCount,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(l10n.accWatchlistEmpty),
              ),
            ),
          );
        }
        final s = secs[idx - 1];
        return FintechGroupedCardRow(
          index: idx,
          count: itemCount,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            dense: true,
            onTap: () => context.push('/security/${s.uuid}'),
            title: Text(s.name),
            subtitle: Text(s.tickerSymbol ?? s.isin ?? ''),
            trailing: Text(
              AppFormatters.currency(s.latestPrice, currencyCode: s.currencyCode),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmDeleteWatchlist(
    BuildContext context,
    WidgetRef ref, {
    required String watchlistId,
    required String watchlistName,
  }) async {
    final openedEpoch = ref.read(portfolioProvider.notifier).portfolioEpoch;
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.accDeleteWatchlistTitle),
        content: Text(l10n.accDeleteWatchlistBody(watchlistName)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.loss),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref.read(portfolioCrudProvider).deleteWatchlist(
            watchlistId,
            expectedEpoch: openedEpoch,
          );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _createWatchlist(BuildContext context, WidgetRef ref) async {
    final securityOptions = [
      for (final s in client.securities) (uuid: s.uuid, name: s.name),
    ];
    final result = await showDialog<({String name, List<String> securityUuids})>(
      context: context,
      builder: (_) => _CreateWatchlistDialog(securityOptions: securityOptions),
    );
    if (result == null || result.name.isEmpty || !context.mounted) return;
    try {
      await ref.read(portfolioCrudProvider).createWatchlist(
            name: result.name,
            securityUuids: result.securityUuids,
          );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

class _AccountEditorDialog extends StatefulWidget {
  final bool isEdit;
  final String? initialName;
  final String initialCurrency;
  final String? initialNote;
  final bool currencyLocked;
  final String defaultCurrency;

  const _AccountEditorDialog({
    required this.isEdit,
    this.initialName,
    required this.initialCurrency,
    this.initialNote,
    required this.currencyLocked,
    required this.defaultCurrency,
  });

  @override
  State<_AccountEditorDialog> createState() => _AccountEditorDialogState();
}

class _AccountEditorDialogState extends State<_AccountEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _currCtrl;
  late final TextEditingController _noteCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    _currCtrl = TextEditingController(text: widget.initialCurrency);
    _noteCtrl = TextEditingController(text: widget.initialNote ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _currCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final currencyLocked = widget.currencyLocked;
    return AlertDialog(
      title: Text(widget.isEdit ? l10n.accEditAccountTitle : l10n.accNewCashAccountTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: _nameCtrl, decoration: InputDecoration(labelText: l10n.commonName)),
          const SizedBox(height: 10),
          TextField(
            controller: _currCtrl,
            enabled: !currencyLocked,
            decoration: InputDecoration(labelText: l10n.commonCurrency),
          ),
          const SizedBox(height: 10),
          TextField(controller: _noteCtrl, decoration: InputDecoration(labelText: l10n.commonNote)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            name: _nameCtrl.text.trim(),
            currency: currencyLocked
                ? widget.initialCurrency
                : PortfolioClient.normalizeCurrencyCode(
                    _currCtrl.text,
                    fallback: widget.defaultCurrency,
                  ),
            note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
          )),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _PortfolioEditorDialog extends StatefulWidget {
  final bool isEdit;
  final String? initialName;
  final String? initialNote;
  final String? initialRefAccUuid;
  final List<({String uuid, String name})> accountOptions;

  const _PortfolioEditorDialog({
    required this.isEdit,
    this.initialName,
    this.initialNote,
    this.initialRefAccUuid,
    required this.accountOptions,
  });

  @override
  State<_PortfolioEditorDialog> createState() => _PortfolioEditorDialogState();
}

class _PortfolioEditorDialogState extends State<_PortfolioEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _noteCtrl;
  String? _refAccUuid;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    _noteCtrl = TextEditingController(text: widget.initialNote ?? '');
    _refAccUuid = widget.initialRefAccUuid;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.isEdit ? l10n.accEditPortfolioTitle : l10n.accNewPortfolioTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: _nameCtrl, decoration: InputDecoration(labelText: l10n.commonName)),
          const SizedBox(height: 10),
          DropdownButtonFormField<String?>(
            initialValue:
                widget.accountOptions.any((a) => a.uuid == _refAccUuid) ? _refAccUuid : null,
            decoration: InputDecoration(labelText: l10n.accReferenceAccountLabel),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(l10n.commonNone)),
              ...widget.accountOptions
                  .map((a) => DropdownMenuItem<String?>(value: a.uuid, child: Text(a.name))),
            ],
            onChanged: (v) => setState(() => _refAccUuid = v),
          ),
          const SizedBox(height: 10),
          TextField(controller: _noteCtrl, decoration: InputDecoration(labelText: l10n.commonNote)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            name: _nameCtrl.text.trim(),
            refAccUuid: _refAccUuid,
            note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
          )),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _InvestmentPlanEditorDialog extends StatefulWidget {
  final bool isEdit;
  final String? initialName;
  final double initialAmount;
  final double initialFees;
  final String? initialSecUuid;
  final String? initialPortUuid;
  final String? initialAccUuid;
  final List<({String uuid, String name})> securityOptions;
  final List<({String uuid, String name})> portfolioOptions;
  final List<({String uuid, String name})> accountOptions;

  const _InvestmentPlanEditorDialog({
    required this.isEdit,
    this.initialName,
    required this.initialAmount,
    required this.initialFees,
    this.initialSecUuid,
    this.initialPortUuid,
    this.initialAccUuid,
    required this.securityOptions,
    required this.portfolioOptions,
    required this.accountOptions,
  });

  @override
  State<_InvestmentPlanEditorDialog> createState() => _InvestmentPlanEditorDialogState();
}

class _InvestmentPlanEditorDialogState extends State<_InvestmentPlanEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _amtCtrl;
  late final TextEditingController _feesCtrl;
  String? _secUuid;
  String? _portUuid;
  String? _accUuid;
  String? _secError;
  String? _portError;
  String? _amtError;
  String? _feesError;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    _amtCtrl = TextEditingController(text: widget.initialAmount.toStringAsFixed(2));
    _feesCtrl = TextEditingController(text: widget.initialFees.toStringAsFixed(2));
    _secUuid = widget.initialSecUuid;
    _portUuid = widget.initialPortUuid;
    _accUuid = widget.initialAccUuid;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _amtCtrl.dispose();
    _feesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.isEdit ? l10n.accEditPlanTitle : l10n.accNewPlanTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _nameCtrl, decoration: InputDecoration(labelText: l10n.commonName)),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue: widget.securityOptions.any((s) => s.uuid == _secUuid) ? _secUuid : null,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l10n.commonSecurity,
                errorText: _secError,
              ),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(l10n.commonNone)),
                ...widget.securityOptions.map(
                  (s) => DropdownMenuItem<String?>(
                    value: s.uuid,
                    child: Text(s.name, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (v) => setState(() {
                _secUuid = v;
                if (_secError != null && v != null) _secError = null;
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue:
                  widget.portfolioOptions.any((p) => p.uuid == _portUuid) ? _portUuid : null,
              decoration: InputDecoration(
                labelText: l10n.accPortfolioSingular,
                errorText: _portError,
              ),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(l10n.commonNone)),
                ...widget.portfolioOptions
                    .map((p) => DropdownMenuItem<String?>(value: p.uuid, child: Text(p.name))),
              ],
              onChanged: (v) => setState(() {
                _portUuid = v;
                if (_portError != null && v != null) _portError = null;
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue: widget.accountOptions.any((a) => a.uuid == _accUuid) ? _accUuid : null,
              decoration: InputDecoration(labelText: l10n.accAccountSingular),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(l10n.commonNone)),
                ...widget.accountOptions
                    .map((a) => DropdownMenuItem<String?>(value: a.uuid, child: Text(a.name))),
              ],
              onChanged: (v) => setState(() => _accUuid = v),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _amtCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: l10n.commonAmount,
                      errorText: _amtError,
                    ),
                    onChanged: (_) {
                      if (_amtError != null) setState(() => _amtError = null);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _feesCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: l10n.commonFees,
                      errorText: _feesError,
                    ),
                    onChanged: (_) {
                      if (_feesError != null) setState(() => _feesError = null);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () {
            final parsedAmt = AppFormatters.parseNumber(_amtCtrl.text);
            final rawFees = _feesCtrl.text.trim();
            final parsedFees = rawFees.isEmpty ? 0.0 : AppFormatters.parseNumber(rawFees);
            final secErr =
                (!widget.isEdit && _secUuid == null) ? l10n.txSelectSecurityError : null;
            final portErr =
                (!widget.isEdit && _portUuid == null) ? l10n.txSelectPortfolioError : null;
            final amtErr =
                (parsedAmt == null || parsedAmt <= 0) ? l10n.txInvalidAmountError : null;
            final feesErr =
                (parsedFees == null || parsedFees < 0) ? l10n.txInvalidAmountError : null;
            if (secErr != null || portErr != null || amtErr != null || feesErr != null) {
              setState(() {
                _secError = secErr;
                _portError = portErr;
                _amtError = amtErr;
                _feesError = feesErr;
              });
              return;
            }
            Navigator.pop(context, (
              name: _nameCtrl.text.trim(),
              secUuid: _secUuid,
              portUuid: _portUuid,
              accUuid: _accUuid,
              amount: parsedAmt!,
              fees: parsedFees!,
            ));
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _CreateWatchlistDialog extends StatefulWidget {
  final List<({String uuid, String name})> securityOptions;

  const _CreateWatchlistDialog({required this.securityOptions});

  @override
  State<_CreateWatchlistDialog> createState() => _CreateWatchlistDialogState();
}

class _CreateWatchlistDialogState extends State<_CreateWatchlistDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final Set<String> _selected = <String>{};

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.accNewWatchlistTitle),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _nameCtrl, decoration: InputDecoration(labelText: l10n.commonName)),
            const SizedBox(height: 10),
            SizedBox(
              height: 200,
              child: ListView.builder(
                itemCount: widget.securityOptions.length,
                itemBuilder: (_, idx) {
                  final s = widget.securityOptions[idx];
                  return CheckboxListTile(
                    dense: true,
                    value: _selected.contains(s.uuid),
                    title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        _selected.add(s.uuid);
                      } else {
                        _selected.remove(s.uuid);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            name: _nameCtrl.text.trim(),
            securityUuids: _selected.toList(),
          )),
          child: Text(l10n.commonCreate),
        ),
      ],
    );
  }
}
