part of '../dashboard_screen.dart';

extension _DashboardDialogs on _DashboardScreenState {
  Future<void> _pickStartDate(
    BuildContext context,
    PortfolioClient? client,
    DateTime currentStart,
  ) async {
    final now = DateTime.now();
    final firstAllowed = client != null
        ? PortfolioAnalyticsEngine.getFirstActivityDate(client, DateTime(2000))
        : DateTime(2000);
    final initial = currentStart.isBefore(firstAllowed)
        ? firstAllowed
        : (currentStart.isAfter(now) ? now : currentStart);

    final picked = await showDatePicker(
      context: context,
      helpText: context.l10n.dashPickStartDateHelp,
      initialDate: initial,
      firstDate: DateTime(1990),
      lastDate: now,
    );
    if (picked != null) {
      ref.read(portfolioProvider.notifier).setCustomStartDate(picked);
    }
  }

  Future<void> _showPortfolioSwitcher(BuildContext context, PortfolioState pState) async {
    final l10n = context.l10n;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(l10n.dashMyPortfoliosTitle,
                      style: Theme.of(context).textTheme.titleLarge),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      context.push('/settings');
                    },
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: Text(l10n.commonManage),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: pState.entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final entry = pState.entries[i];
                    final isActive = entry.id == pState.activeEntry?.id;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        isActive ? Icons.check_circle_rounded : Icons.folder_outlined,
                        color: isActive ? AppColors.gain : AppColors.primaryLight,
                      ),
                      title: Text(
                        entry.name,
                        style: TextStyle(fontWeight: isActive ? FontWeight.w800 : FontWeight.w500),
                      ),
                      subtitle: Text(
                        '${entry.format.name.toUpperCase()}'
                        '${entry.driveFileId != null ? ' • Google Drive' : ' • ${l10n.statusLocal}'}'
                        '${entry.hasUnsyncedChanges ? ' • ${l10n.dashStatusModifiedShort}' : ''}',
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        if (!isActive || pState.client == null) {
                          ref.read(portfolioProvider.notifier).switchPortfolio(entry);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showQuickDcaSheet(
    BuildContext context,
    PortfolioClient? client,
    bool discreet,
  ) async {
    if (client == null) return;
    final l10n = context.l10n;
    final plans = client.plans;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.bolt_rounded, color: AppColors.warning, size: 22),
                      const SizedBox(width: 6),
                      Text(l10n.quickDcaTooltip,
                          style: Theme.of(context).textTheme.titleLarge),
                    ],
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      context.push('/accounts');
                    },
                    child: Text(l10n.dashManagePlans),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (plans.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    children: [
                      Text(l10n.dashNoDcaPlansEmpty),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          context.push('/accounts');
                        },
                        icon: const Icon(Icons.add_rounded),
                        label: Text(l10n.dashCreateFirstDcaPlan),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: plans.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final plan = plans[i];
                      final sec = client.findSecurityByUuid(plan.securityUuid);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: AppColors.gainSoft,
                          child: const Icon(Icons.repeat_rounded, color: AppColors.gain, size: 19),
                        ),
                        title: Text(plan.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          '${sec?.name ?? l10n.commonSecurity} • ${AppFormatters.currency(plan.amount, currencyCode: client.baseCurrency, discreet: discreet)}',
                        ),
                        trailing: const Icon(Icons.play_arrow_rounded, color: AppColors.gain),
                        onTap: () {
                          Navigator.pop(ctx);
                          _confirmQuickDcaDialog(context, client, plan);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmQuickDcaDialog(
    BuildContext context,
    PortfolioClient client,
    InvestmentPlan plan,
  ) async {
    final sec = client.findSecurityByUuid(plan.securityUuid);
    if (sec == null) return;
    final l10n = context.l10n;
    final amountCtrl = TextEditingController(text: plan.amount.toStringAsFixed(2));
    final priceCtrl = TextEditingController(
      text: sec.latestPrice > 0 ? sec.latestPrice.toStringAsFixed(2) : '',
    );
    final feesCtrl = TextEditingController(text: plan.fees.toStringAsFixed(2));
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) {
            final amt = double.tryParse(amountCtrl.text.replaceAll(',', '.')) ?? 0.0;
            final price = double.tryParse(priceCtrl.text.replaceAll(',', '.')) ?? 0.0;
            final fees = double.tryParse(feesCtrl.text.replaceAll(',', '.')) ?? 0.0;
            final estShares = price > 0 ? ((amt - fees).clamp(0.0, double.infinity) / price) : 0.0;
            return AlertDialog(
              title: Text(l10n.dashExecutePlanTitle(plan.name)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: l10n.dashAmountWithCurrency(client.baseCurrency),
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: priceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: l10n.dashPriceWithCurrency(sec.currencyCode),
                          ),
                          onChanged: (_) => setLocal(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: feesCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: l10n.commonFees),
                          onChanged: (_) => setLocal(() {}),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.dashEstimatedShares(AppFormatters.shares(estShares)),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryLight,
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(l10n.cancel),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text(l10n.dashConfirmBuy),
                ),
              ],
            );
          },
        ),
      );

      if (confirmed == true) {
        final amt = double.tryParse(amountCtrl.text.replaceAll(',', '.')) ?? plan.amount;
        final price = double.tryParse(priceCtrl.text.replaceAll(',', '.'));
        final fees = double.tryParse(feesCtrl.text.replaceAll(',', '.')) ?? plan.fees;
        await ref.read(portfolioProvider.notifier).executeInvestmentPlanNow(
              plan,
              customAmount: amt,
              customUnitPrice: price,
              customFees: fees,
            );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.dashDcaSavedSnack(plan.name))),
          );
        }
      }
    } finally {
      amountCtrl.dispose();
      priceCtrl.dispose();
      feesCtrl.dispose();
    }
  }

  Future<void> _showGlobalSearch(
    BuildContext context,
    PortfolioClient? client,
    bool discreet,
  ) async {
    if (client == null) return;
    final l10n = context.l10n;
    final allTxs = ref.read(unifiedTransactionsProvider);
    final queryCtrl = TextEditingController();
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) {
            final q = queryCtrl.text.trim().toLowerCase();
            final matchedSecs = q.isEmpty
                ? client.securities.take(6).toList()
                : client.securities
                    .where((s) =>
                        s.name.toLowerCase().contains(q) ||
                        (s.isin?.toLowerCase().contains(q) ?? false) ||
                        (s.tickerSymbol?.toLowerCase().contains(q) ?? false))
                    .take(8)
                    .toList();
            final matchedTxs = q.isEmpty
                ? const <UnifiedTransaction>[]
                : allTxs
                    .where((t) =>
                        t.title.toLowerCase().contains(q) ||
                        (t.note?.toLowerCase().contains(q) ?? false) ||
                        t.amountNative.toStringAsFixed(2).contains(q))
                    .take(6)
                    .toList();

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.72,
              builder: (_, scrollCtrl) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  children: [
                    TextField(
                      controller: queryCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: l10n.globalSearchHint,
                      ),
                      onChanged: (_) => setLocal(() {}),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView(
                        controller: scrollCtrl,
                        children: [
                          if (matchedSecs.isNotEmpty) ...[
                            Text(
                              '${l10n.securities} (${matchedSecs.length})',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            for (final s in matchedSecs)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.candlestick_chart_rounded,
                                    color: AppColors.primaryLight),
                                title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  [if (s.tickerSymbol != null) s.tickerSymbol!, if (s.isin != null) s.isin!]
                                      .join(' • '),
                                ),
                                trailing: Text(
                                  AppFormatters.currency(s.latestPrice, currencyCode: s.currencyCode),
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  context.push('/security/${s.uuid}');
                                },
                              ),
                          ],
                          if (matchedTxs.isNotEmpty) ...[
                            const Divider(),
                            Text(
                              '${l10n.navTransactions} (${matchedTxs.length})',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            for (final tx in matchedTxs)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.receipt_long_rounded, size: 19),
                                title: Text(tx.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  '${AppFormatters.dateShort(tx.date)} • ${localizedTxTypeLabel(l10n, tx.typeLabelKey)}',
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
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    } finally {
      queryCtrl.dispose();
    }
  }

  Future<String?> _askPasswordPrompt(BuildContext context, String title) async {
    final l10n = context.l10n;
    final pwdCtrl = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: pwdCtrl,
            obscureText: true,
            decoration: InputDecoration(labelText: l10n.dashAesPasswordLabel),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.cancel)),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, pwdCtrl.text),
              child: Text(l10n.dashDecrypt),
            ),
          ],
        ),
      );
    } finally {
      pwdCtrl.dispose();
    }
  }

  Future<void> _resolveConflict(
    BuildContext context,
    SyncResult res,
    String action,
  ) async {
    final notifier = ref.read(portfolioProvider.notifier);
    try {
      if (action == 'local') {
        final out = await notifier.syncWithGoogleDrive(forceOverwriteRemote: true);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out.message)));
        }
      } else if (action == 'remote' && res.remoteInfo != null) {
        SyncResult out;
        try {
          out = await notifier.resolveDriveConflictKeepRemote(res.remoteInfo!.id);
        } on IncorrectPortfolioPasswordException {
          if (!context.mounted) return;
          final pwd = await _askPasswordPrompt(context, context.l10n.dashEncryptedDriveFileTitle);
          if (pwd == null || pwd.isEmpty) return;
          out = await notifier.resolveDriveConflictKeepRemote(
            res.remoteInfo!.id,
            password: pwd,
          );
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out.message)));
        }
      } else if (action == 'copy') {
        final entry = ref.read(portfolioProvider).activeEntry;
        if (entry != null) {
          final bytes = await File(entry.localPath).readAsBytes();
          final drive = ref.read(driveSyncServiceProvider);
          final ts = DateTime.now().toIso8601String().substring(0, 16).replaceAll(':', '-');
          await drive.saveAsNewCopyOnDrive('${entry.name}_mobile_$ts.portfolio', bytes);
          notifier.clearPendingConflict();
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.dashDriveCopySavedSnack)),
            );
          }
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dashConflictResolveError(e.toString()))),
        );
      }
    }
  }
}
