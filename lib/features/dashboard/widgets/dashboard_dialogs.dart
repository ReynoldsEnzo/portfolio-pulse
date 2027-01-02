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

    final defaultFirst = DateTime(1900);
    final firstDate = initial.isBefore(defaultFirst) ? initial : defaultFirst;
    final picked = await showDatePicker(
      context: context,
      helpText: context.l10n.dashPickStartDateHelp,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: now,
    );
    if (picked != null && mounted) {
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
                        '${entry.safUri != null ? ' • ${l10n.statusSafLinked}' : (entry.driveFileId != null ? ' • Google Drive' : (entry.webdavHref != null ? ' • WebDAV' : ' • ${l10n.statusLocal}'))}'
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
                      context.push('/accounts?tab=2');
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
                          context.push('/accounts?tab=2');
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
                      final acc = client.findAccountByUuid(plan.accountUuid);
                      final planCurrency = acc?.currencyCode ?? sec?.currencyCode ?? client.baseCurrency;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: AppColors.gainSoft,
                          child: const Icon(Icons.repeat_rounded, color: AppColors.gain, size: 19),
                        ),
                        title: Text(plan.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          '${sec?.name ?? l10n.commonSecurity} • ${AppFormatters.currency(plan.amount, currencyCode: planCurrency, discreet: discreet)}',
                        ),
                        trailing: const Icon(Icons.play_arrow_rounded, color: AppColors.gain),
                        onTap: () {
                          final planId = plan.internalId;
                          Navigator.pop(ctx);
                          _confirmQuickDcaDialog(context, planId);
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
    String planId,
  ) async {
    if (_isExecutingQuickDca) return;
    final liveClient = ref.read(portfolioProvider).client;
    final plan = liveClient?.findPlanByInternalId(planId);
    final sec = liveClient?.findSecurityByUuid(plan?.securityUuid);
    if (liveClient == null || plan == null || sec == null) return;
    final planName = plan.name;
    final result = await showDialog<({double amount, double? price, double fees})>(
      context: context,
      builder: (_) => QuickDcaConfirmDialog(
        client: liveClient,
        plan: plan,
        security: sec,
      ),
    );
    if (result == null || !mounted || _isExecutingQuickDca) return;
    _isExecutingQuickDca = true;
    try {
      await ref.read(portfolioCrudProvider).executeInvestmentPlanNow(
            planId,
            customAmount: result.amount,
            customUnitPrice: result.price,
            customFees: result.fees,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dashDcaSavedSnack(planName))),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      _isExecutingQuickDca = false;
    }
  }

  Future<void> _showGlobalSearch(
    BuildContext context,
    PortfolioClient? client,
    bool discreet,
  ) async {
    if (client == null) return;
    final allTxs = ref.read(unifiedTransactionsProvider);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _GlobalSearchSheet(
        client: client,
        allTxs: allTxs,
        discreet: discreet,
        onOpenSecurity: (uuid) {
          if (mounted) context.push('/security/$uuid');
        },
        onOpenTransaction: (tx) {
          if (!mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TransactionEditorScreen(existing: tx),
            ),
          );
        },
      ),
    );
  }

  Future<String?> _askPasswordPrompt(BuildContext context, String title) async {
    return showDialog<String>(
      context: context,
      builder: (_) => _PasswordPromptDialog(title: title),
    );
  }

  Future<void> _compareDriveConflict(
    BuildContext context,
    SyncResult res,
  ) async {
    final remoteId = res.remoteInfo?.id ?? ref.read(portfolioProvider).activeEntry?.driveFileId;
    if (remoteId == null) return;
    final choice = await openSyncConflictDiffWorkflow(
      context: context,
      ref: ref,
      source: SyncConflictSource.googleDrive,
      remoteId: remoteId,
      askPassword: (title) => _askPasswordPrompt(context, title),
    );
    if (!context.mounted || choice == null) return;
    switch (choice.action) {
      case SyncConflictResolutionAction.keepLocal:
        await _resolveConflict(
          context,
          res,
          'local',
          expectedEpoch: choice.sessionEpoch,
          expectedEntryId: choice.entryId,
        );
      case SyncConflictResolutionAction.keepRemote:
        await _resolveConflict(
          context,
          res,
          'remote',
          remotePassword: choice.resolvedRemotePassword,
          expectedEpoch: choice.sessionEpoch,
          expectedEntryId: choice.entryId,
        );
      case SyncConflictResolutionAction.saveLocalCopyAndPullRemote:
        await _resolveConflict(
          context,
          res,
          'copy_and_pull',
          localPassword: choice.resolvedLocalPassword,
          remotePassword: choice.resolvedRemotePassword,
          expectedEpoch: choice.sessionEpoch,
          expectedEntryId: choice.entryId,
        );
    }
  }

  Future<void> _compareSafConflict(BuildContext context) async {
    final choice = await openSyncConflictDiffWorkflow(
      context: context,
      ref: ref,
      source: SyncConflictSource.saf,
      askPassword: (title) => _askPasswordPrompt(context, title),
    );
    if (!context.mounted || choice == null) return;
    final sync = ref.read(syncCoordinatorProvider);
    switch (choice.action) {
      case SyncConflictResolutionAction.keepLocal:
        try {
          final committed = await sync.resolveSafConflictForceLocal(
            expectedEpoch: choice.sessionEpoch,
            expectedEntryId: choice.entryId,
          );
          if (committed && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.dashSafSavedSuccess)),
            );
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.dashSafWriteError(e.toString()))),
            );
          }
        }
      case SyncConflictResolutionAction.keepRemote:
        try {
          bool committed;
          try {
            committed = await sync.resolveSafConflictKeepExternal(
              password: choice.resolvedRemotePassword,
              expectedEpoch: choice.sessionEpoch,
              expectedEntryId: choice.entryId,
            );
          } on IncorrectPortfolioPasswordException {
            if (!context.mounted) return;
            final pwd = await _askPasswordPrompt(
              context,
              context.l10n.setEncryptedPortfolioTitle,
            );
            if (pwd == null || pwd.isEmpty || !context.mounted) return;
            committed = await sync.resolveSafConflictKeepExternal(
              password: pwd,
              expectedEpoch: choice.sessionEpoch,
              expectedEntryId: choice.entryId,
            );
          }
          if (committed && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.dashSafReloadedSuccess)),
            );
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.dashSafReloadError(e.toString()))),
            );
          }
        }
      case SyncConflictResolutionAction.saveLocalCopyAndPullRemote:
        try {
          SyncConflictSaveCopyPullResult? out;
          try {
            out = await sync.saveLocalCopyAndPullRemote(
              source: SyncConflictSource.saf,
              localPassword: choice.resolvedLocalPassword,
              remotePassword: choice.resolvedRemotePassword,
              expectedEpoch: choice.sessionEpoch,
              expectedEntryId: choice.entryId,
            );
          } on IncorrectPortfolioPasswordException {
            if (!context.mounted) return;
            final pwd = await _askPasswordPrompt(
              context,
              context.l10n.setEncryptedPortfolioTitle,
            );
            if (pwd == null || pwd.isEmpty || !context.mounted) return;
            out = await sync.saveLocalCopyAndPullRemote(
              source: SyncConflictSource.saf,
              localPassword: choice.resolvedLocalPassword,
              remotePassword: pwd,
              expectedEpoch: choice.sessionEpoch,
              expectedEntryId: choice.entryId,
            );
          }
          if (context.mounted && out != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  context.l10n.conflictDiffSavedCopyAndPulledSnack(out.savedLocalCopy.name),
                ),
              ),
            );
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.dashSafReloadError(e.toString()))),
            );
          }
        }
    }
  }

  Future<void> _resolveConflict(
    BuildContext context,
    SyncResult res,
    String action, {
    String? localPassword,
    String? remotePassword,
    int? expectedEpoch,
    String? expectedEntryId,
  }) async {
    final sync = ref.read(syncCoordinatorProvider);
    final notifier = ref.read(portfolioProvider.notifier);
    final remoteId = res.remoteInfo?.id ?? ref.read(portfolioProvider).activeEntry?.driveFileId;
    try {
      if (action == 'local') {
        final out = await sync.syncWithGoogleDrive(
          forceOverwriteRemote: true,
          expectedEpoch: expectedEpoch,
          expectedEntryId: expectedEntryId,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out.message)));
        }
      } else if (action == 'remote' && remoteId != null) {
        SyncResult out;
        try {
          out = await sync.resolveDriveConflictKeepRemote(
            remoteId,
            password: remotePassword,
            expectedEpoch: expectedEpoch,
            expectedEntryId: expectedEntryId,
          );
        } on IncorrectPortfolioPasswordException {
          if (!context.mounted) return;
          final pwd = await _askPasswordPrompt(context, context.l10n.dashEncryptedDriveFileTitle);
          if (pwd == null || pwd.isEmpty || !mounted) return;
          out = await sync.resolveDriveConflictKeepRemote(
            remoteId,
            password: pwd,
            expectedEpoch: expectedEpoch,
            expectedEntryId: expectedEntryId,
          );
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out.message)));
        }
      } else if (action == 'copy_and_pull' && remoteId != null) {
        SyncConflictSaveCopyPullResult? out;
        try {
          out = await sync.saveLocalCopyAndPullRemote(
            source: SyncConflictSource.googleDrive,
            remoteId: remoteId,
            localPassword: localPassword,
            remotePassword: remotePassword,
            expectedEpoch: expectedEpoch,
            expectedEntryId: expectedEntryId,
          );
        } on IncorrectPortfolioPasswordException {
          if (!context.mounted) return;
          final pwd = await _askPasswordPrompt(context, context.l10n.dashEncryptedDriveFileTitle);
          if (pwd == null || pwd.isEmpty || !mounted) return;
          out = await sync.saveLocalCopyAndPullRemote(
            source: SyncConflictSource.googleDrive,
            remoteId: remoteId,
            localPassword: localPassword,
            remotePassword: pwd,
            expectedEpoch: expectedEpoch,
            expectedEntryId: expectedEntryId,
          );
        }
        if (context.mounted && out != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                out.status == SyncStatus.downloaded
                    ? context.l10n.conflictDiffSavedCopyAndPulledSnack(out.savedLocalCopy.name)
                    : out.message,
              ),
            ),
          );
        }
      } else if (action == 'copy') {
        final saved = await sync.saveDriveBackupCopyForActive();
        if (saved != null) {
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

class QuickDcaConfirmDialog extends StatefulWidget {
  final PortfolioClient client;
  final InvestmentPlan plan;
  final Security security;

  const QuickDcaConfirmDialog({
    super.key,
    required this.client,
    required this.plan,
    required this.security,
  });

  @override
  State<QuickDcaConfirmDialog> createState() => _QuickDcaConfirmDialogState();
}

class _QuickDcaConfirmDialogState extends State<QuickDcaConfirmDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _feesCtrl;

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(text: widget.plan.amount.toStringAsFixed(2));
    _priceCtrl = TextEditingController(
      text: widget.security.latestPrice > 0
          ? AppFormatters.editablePrice(widget.security.latestPrice)
          : '',
    );
    _feesCtrl = TextEditingController(text: widget.plan.fees.toStringAsFixed(2));
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _priceCtrl.dispose();
    _feesCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final parsedAmount = AppFormatters.parseNumber(_amountCtrl.text);
    final rawPrice = _priceCtrl.text.trim();
    final parsedPrice = rawPrice.isEmpty ? null : AppFormatters.parseNumber(rawPrice);
    final rawFees = _feesCtrl.text.trim();
    final parsedFees = rawFees.isEmpty ? 0.0 : AppFormatters.parseNumber(rawFees);
    if (parsedAmount == null || parsedAmount <= 0) return;
    if (rawPrice.isEmpty && widget.security.latestPrice <= 0) return;
    if (rawPrice.isNotEmpty && (parsedPrice == null || parsedPrice <= 0)) return;
    if (parsedFees == null || parsedFees < 0) return;

    Navigator.pop(context, (
      amount: parsedAmount,
      price: parsedPrice,
      fees: parsedFees,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final acc = widget.client.findAccountByUuid(widget.plan.accountUuid);
    final txCurrency = acc?.currencyCode ?? widget.security.currencyCode;
    final isCrossCurrency =
        !PortfolioClient.isSameCurrencyUnit(txCurrency, widget.security.currencyCode);
    final amt = AppFormatters.parseNumber(_amountCtrl.text) ?? 0.0;
    final price = AppFormatters.parseNumber(_priceCtrl.text) ?? 0.0;
    final fees = (AppFormatters.parseNumber(_feesCtrl.text) ?? 0.0).clamp(0.0, double.infinity);
    final netAmt = (amt - fees - widget.plan.taxes).clamp(0.0, double.infinity);
    final netInSecCurrency = isCrossCurrency
        ? widget.client.convertCurrency(netAmt, txCurrency, widget.security.currencyCode, DateTime.now())
        : netAmt;
    final estShares = price > 0 ? (netInSecCurrency / price) : 0.0;
    return AlertDialog(
      title: Text(l10n.dashExecutePlanTitle(widget.plan.name)),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.security.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            TextFormField(
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: l10n.dashAmountWithCurrency(txCurrency),
              ),
              validator: (v) {
                final parsed = AppFormatters.parseNumber(v ?? '');
                return (parsed == null || parsed <= 0) ? l10n.txInvalidAmountError : null;
              },
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: l10n.dashPriceWithCurrency(widget.security.currencyCode),
                    ),
                    validator: (v) {
                      final raw = (v ?? '').trim();
                      if (raw.isEmpty) {
                        return widget.security.latestPrice <= 0 ? l10n.txInvalidAmountError : null;
                      }
                      final parsed = AppFormatters.parseNumber(raw);
                      return (parsed == null || parsed <= 0) ? l10n.txInvalidAmountError : null;
                    },
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: _feesCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: l10n.commonFees),
                    validator: (v) {
                      final raw = (v ?? '').trim();
                      if (raw.isEmpty) return null;
                      final parsed = AppFormatters.parseNumber(raw);
                      return (parsed == null || parsed < 0) ? l10n.txInvalidAmountError : null;
                    },
                    onChanged: (_) => setState(() {}),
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
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.check_rounded, size: 18),
          label: Text(l10n.dashConfirmBuy),
        ),
      ],
    );
  }
}

class _GlobalSearchSheet extends StatefulWidget {
  final PortfolioClient client;
  final List<UnifiedTransaction> allTxs;
  final bool discreet;
  final ValueChanged<String> onOpenSecurity;
  final ValueChanged<UnifiedTransaction> onOpenTransaction;

  const _GlobalSearchSheet({
    required this.client,
    required this.allTxs,
    required this.discreet,
    required this.onOpenSecurity,
    required this.onOpenTransaction,
  });

  @override
  State<_GlobalSearchSheet> createState() => _GlobalSearchSheetState();
}

class _GlobalSearchSheetState extends State<_GlobalSearchSheet> {
  final TextEditingController _queryCtrl = TextEditingController();
  late SecuritySearchIndex _secIndex;
  TransactionSearchIndex? _txIndex;

  @override
  void initState() {
    super.initState();
    _secIndex = SecuritySearchIndex(widget.client.securities);
  }

  @override
  void didUpdateWidget(covariant _GlobalSearchSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client.securities, widget.client.securities) ||
        !identical(oldWidget.allTxs, widget.allTxs) ||
        oldWidget.client.securities.length != widget.client.securities.length) {
      _secIndex = SecuritySearchIndex(widget.client.securities);
    }
    if (!identical(oldWidget.allTxs, widget.allTxs)) {
      _txIndex = null;
    }
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final txIndex = _txIndex;
    if (txIndex == null ||
        !identical(txIndex.source, widget.allTxs) ||
        txIndex.localeKey != l10n.localeName) {
      _txIndex = TransactionSearchIndex(widget.allTxs, l10n: l10n);
    }
    final q = _queryCtrl.text;
    final matchedSecs = _secIndex.search(q, limit: 8, emptyLimit: 6);
    final matchedTxs = _txIndex!.searchGlobal(
      query: q,
      discreet: widget.discreet,
      limit: 6,
    );

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      builder: (_, scrollCtrl) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          children: [
            TextField(
              controller: _queryCtrl,
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: l10n.globalSearchHint,
              ),
              onChanged: (_) => setState(() {}),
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
                          Navigator.pop(context);
                          widget.onOpenSecurity(s.uuid);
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
                            discreet: widget.discreet,
                          ),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        onTap: () {
                          Navigator.pop(context);
                          widget.onOpenTransaction(tx);
                        },
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PasswordPromptDialog extends StatefulWidget {
  final String title;

  const _PasswordPromptDialog({required this.title});

  @override
  State<_PasswordPromptDialog> createState() => _PasswordPromptDialogState();
}

class _PasswordPromptDialogState extends State<_PasswordPromptDialog> {
  final TextEditingController _pwdCtrl = TextEditingController();

  @override
  void dispose() {
    _pwdCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _pwdCtrl,
        obscureText: true,
        decoration: InputDecoration(labelText: l10n.dashAesPasswordLabel),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, _pwdCtrl.text),
          child: Text(l10n.dashDecrypt),
        ),
      ],
    );
  }
}
