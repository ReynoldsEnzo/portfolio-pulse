import 'dart:async' show unawaited;
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/l10n/generated/app_localizations.dart';
import '../../../core/l10n/l10n_ext.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/fintech_widgets.dart';
import '../../../domain/engine/portfolio_diff_engine.dart';
import '../../../state/portfolio_providers.dart';

/// User-selected conflict resolution action from [SyncConflictDiffSheet].
enum SyncConflictResolutionAction {
  keepLocal,
  keepRemote,
  saveLocalCopyAndPullRemote,
}

/// Result returned by [openSyncConflictDiffWorkflow] when the user selects a
/// resolution action inside the diff sheet, bound to the exact portfolio session
/// that was compared.
class SyncConflictDiffChoice {
  final SyncConflictResolutionAction action;
  final String entryId;
  final int sessionEpoch;
  final String? resolvedLocalPassword;
  final String? resolvedRemotePassword;

  const SyncConflictDiffChoice({
    required this.action,
    required this.entryId,
    required this.sessionEpoch,
    this.resolvedLocalPassword,
    this.resolvedRemotePassword,
  });
}

/// End-to-end conflict inspection helper shared across Google Drive, WebDAV, and
/// Android SAF conflict dialogs/banners.
///
/// 1. Captures `(expectedEpoch, expectedEntryId)` upfront and enforces session
///    continuity across password retries and modal sheet display.
/// 2. Loads and diffs local vs remote bytes off the UI thread via
///    [SyncCoordinator.prepareConflictDiff].
/// 3. Prompts for a diverging remote (or local) encryption password when needed,
///    reusing already-downloaded remote bytes without redundant network requests.
/// 4. Presents [SyncConflictDiffSheet] honoring Discreet Mode reactively.
Future<SyncConflictDiffChoice?> openSyncConflictDiffWorkflow({
  required BuildContext context,
  required WidgetRef ref,
  required SyncConflictSource source,
  required Future<String?> Function(String title) askPassword,
  String? remoteId,
}) async {
  final controller = ref.read(portfolioProvider.notifier);
  final initialEntry = controller.currentState.activeEntry;
  if (initialEntry == null) return null;
  final expectedEpoch = controller.portfolioEpoch;
  final expectedEntryId = initialEntry.id;
  final sync = ref.read(syncCoordinatorProvider);

  String? localPwd;
  String? remotePwd;
  Uint8List? cachedRemoteBytes;
  DateTime? cachedRemoteModifiedAt;
  SyncConflictDiffData? prepared;

  while (prepared == null) {
    if (!context.mounted || !controller.isSameSession(expectedEpoch, expectedEntryId)) {
      return null;
    }
    final l10n = context.l10n;

    final dialogNavigator = Navigator.of(context, rootNavigator: true);
    final loadingRoute = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              const SizedBox(width: 14),
              Expanded(child: Text(l10n.conflictDiffLoading)),
            ],
          ),
        ),
      ),
    );
    unawaited(dialogNavigator.push<void>(loadingRoute));

    void dismissLoading() {
      if (loadingRoute.isActive && dialogNavigator.mounted) {
        dialogNavigator.removeRoute(loadingRoute);
      }
    }

    try {
      prepared = await sync.prepareConflictDiff(
        source: source,
        remoteId: remoteId,
        localPassword: localPwd,
        remotePassword: remotePwd,
        cachedRemoteBytes: cachedRemoteBytes,
        cachedRemoteModifiedAt: cachedRemoteModifiedAt,
        expectedEpoch: expectedEpoch,
        expectedEntryId: expectedEntryId,
      );
      dismissLoading();
      if (prepared == null) {
        // Active portfolio or session epoch changed while loading -> abort cleanly.
        return null;
      }
    } on ConflictRemotePasswordRequiredException catch (e) {
      dismissLoading();
      if (!context.mounted || !controller.isSameSession(expectedEpoch, expectedEntryId)) {
        return null;
      }
      if (remotePwd != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLogger.sanitizeMessage(e.message))),
        );
      }
      cachedRemoteBytes = e.remoteBytes;
      cachedRemoteModifiedAt = e.remoteModifiedAt;
      final entered = await askPassword(context.l10n.conflictDiffRemotePasswordTitle);
      if (entered == null ||
          entered.isEmpty ||
          !context.mounted ||
          !controller.isSameSession(expectedEpoch, expectedEntryId)) {
        return null;
      }
      remotePwd = entered;
    } on ConflictLocalPasswordRequiredException catch (e) {
      dismissLoading();
      if (!context.mounted || !controller.isSameSession(expectedEpoch, expectedEntryId)) {
        return null;
      }
      if (localPwd != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLogger.sanitizeMessage(e.message))),
        );
      }
      if (e.remoteBytes != null) {
        cachedRemoteBytes = e.remoteBytes;
        cachedRemoteModifiedAt = e.remoteModifiedAt;
      }
      final entered = await askPassword(context.l10n.conflictDiffLocalPasswordTitle);
      if (entered == null ||
          entered.isEmpty ||
          !context.mounted ||
          !controller.isSameSession(expectedEpoch, expectedEntryId)) {
        return null;
      }
      localPwd = entered;
    } catch (e) {
      dismissLoading();
      AppLogger.warn('ConflictDiff', 'Failed to prepare conflict diff', e);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.conflictDiffLoadError(AppLogger.sanitizeMessage('$e')),
            ),
          ),
        );
      }
      return null;
    }
  }

  if (!context.mounted || !controller.isSameSession(prepared.sessionEpoch, prepared.entryId)) {
    return null;
  }
  final action = await showSyncConflictDiffSheet(
    context: context,
    diff: prepared.summary,
    source: prepared.source,
    portfolioName: prepared.portfolioName,
  );
  if (action == null || !controller.isSameSession(prepared.sessionEpoch, prepared.entryId)) {
    return null;
  }
  return SyncConflictDiffChoice(
    action: action,
    entryId: prepared.entryId,
    sessionEpoch: prepared.sessionEpoch,
    resolvedLocalPassword: prepared.resolvedLocalPassword,
    resolvedRemotePassword: prepared.resolvedRemotePassword,
  );
}

/// Presents [SyncConflictDiffSheet] as a full-height modal bottom sheet while
/// observing [appSettingsProvider] so Discreet Mode toggles update live.
Future<SyncConflictResolutionAction?> showSyncConflictDiffSheet({
  required BuildContext context,
  required PortfolioDiffSummary diff,
  required SyncConflictSource source,
  String? portfolioName,
}) {
  return showModalBottomSheet<SyncConflictResolutionAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) => Consumer(
      builder: (_, ref, _) {
        final discreet = ref.watch(appSettingsProvider.select((s) => s.discreetMode));
        return SizedBox(
          height: MediaQuery.sizeOf(sheetCtx).height * 0.90,
          child: SyncConflictDiffSheet(
            diff: diff,
            source: source,
            discreet: discreet,
            portfolioName: portfolioName,
            onKeepLocal: () =>
                Navigator.pop(sheetCtx, SyncConflictResolutionAction.keepLocal),
            onKeepRemote: () =>
                Navigator.pop(sheetCtx, SyncConflictResolutionAction.keepRemote),
            onSaveLocalCopyAndPullRemote: () => Navigator.pop(
              sheetCtx,
              SyncConflictResolutionAction.saveLocalCopyAndPullRemote,
            ),
            onClose: () => Navigator.pop(sheetCtx),
          ),
        );
      },
    ),
  );
}

/// Visual Sync Conflict Diff Viewer displaying structured local-only, remote-only,
/// and modified transactions and portfolio entities before conflict resolution.
class SyncConflictDiffSheet extends StatelessWidget {
  final PortfolioDiffSummary diff;
  final SyncConflictSource source;
  final bool discreet;
  final String? portfolioName;
  final VoidCallback onKeepLocal;
  final VoidCallback onKeepRemote;
  final VoidCallback? onSaveLocalCopyAndPullRemote;
  final VoidCallback? onClose;

  const SyncConflictDiffSheet({
    super.key,
    required this.diff,
    required this.source,
    required this.discreet,
    this.portfolioName,
    required this.onKeepLocal,
    required this.onKeepRemote,
    this.onSaveLocalCopyAndPullRemote,
    this.onClose,
  });

  String _sourceLabel(AppLocalizations l10n) => switch (source) {
        SyncConflictSource.googleDrive => l10n.conflictDiffSourceDrive,
        SyncConflictSource.webDav => l10n.conflictDiffSourceWebDav,
        SyncConflictSource.saf => l10n.conflictDiffSourceSaf,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final modifiedTabCount = diff.modifiedCount + (diff.baseCurrencyChanged ? 1 : 0);

    return DefaultTabController(
      length: 4,
      child: Column(
        children: [
          // Drag handle
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: theme.colorScheme.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.conflictDiffTitle,
                        style: theme.textTheme.titleLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          _SourceBadge(label: _sourceLabel(l10n)),
                          if (portfolioName != null && portfolioName!.trim().isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                portfolioName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: onClose ?? () => Navigator.maybePop(context),
                ),
              ],
            ),
          ),

          // Summary Header Card
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _DiffSummaryCard(diff: diff, discreet: discreet),
          ),

          // Filter Tabs (All / Local / Remote / Modified)
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            dividerColor: theme.colorScheme.outline.withValues(alpha: 0.6),
            labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            unselectedLabelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
            tabs: [
              Tab(text: l10n.conflictDiffTabAll(diff.totalChanges)),
              Tab(text: l10n.conflictDiffTabLocal(diff.localOnlyCount)),
              Tab(text: l10n.conflictDiffTabRemote(diff.remoteOnlyCount)),
              Tab(text: l10n.conflictDiffTabModified(modifiedTabCount)),
            ],
          ),

          // Tabbed Diff Lists
          Expanded(
            child: TabBarView(
              children: [
                _DiffCategoryListView(diff: diff, filter: null, discreet: discreet),
                _DiffCategoryListView(
                  diff: diff,
                  filter: DiffChangeKind.localOnly,
                  discreet: discreet,
                ),
                _DiffCategoryListView(
                  diff: diff,
                  filter: DiffChangeKind.remoteOnly,
                  discreet: discreet,
                ),
                _DiffCategoryListView(
                  diff: diff,
                  filter: DiffChangeKind.modified,
                  discreet: discreet,
                ),
              ],
            ),
          ),

          // Bottom Action Bar
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(
                top: BorderSide(color: theme.colorScheme.outline, width: 0.8),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('conflict_diff_keep_local_btn'),
                            onPressed: onKeepLocal,
                            child: Text(
                              l10n.conflictDiffActionKeepLocal,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.tonal(
                            key: const ValueKey('conflict_diff_keep_remote_btn'),
                            onPressed: onKeepRemote,
                            child: Text(
                              l10n.conflictDiffActionKeepRemote,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (onSaveLocalCopyAndPullRemote != null) ...[
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        key: const ValueKey('conflict_diff_save_copy_pull_btn'),
                        onPressed: onSaveLocalCopyAndPullRemote,
                        icon: const Icon(Icons.file_copy_outlined, size: 17),
                        label: Text(
                          l10n.conflictDiffActionSaveCopyPullRemote,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final String label;

  const _SourceBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentFor(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: accent.withValues(alpha: 0.30), width: 0.6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: accent,
        ),
      ),
    );
  }
}

class _DiffSummaryCard extends StatelessWidget {
  final PortfolioDiffSummary diff;
  final bool discreet;

  const _DiffSummaryCard({
    required this.diff,
    required this.discreet,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final curr = diff.baseCurrency;
    final delta = diff.netWealthDeltaBase;
    final deltaColor = discreet
        ? theme.textTheme.titleMedium?.color
        : (delta > 1e-6
            ? AppColors.gainFor(context)
            : (delta < -1e-6 ? AppColors.lossFor(context) : theme.textTheme.bodySmall?.color));
    final entityChangeCount =
        diff.localOnlyEntityCount + diff.remoteOnlyEntityCount + diff.modifiedEntityCount;

    return FintechCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Transaction summary counts
          Text(
            l10n.conflictDiffSummaryCounts(
              diff.localOnlyTransactionCount,
              diff.remoteOnlyTransactionCount,
              diff.modifiedTransactionCount,
            ),
            style: theme.textTheme.titleMedium?.copyWith(fontSize: 13.5),
          ),
          if (entityChangeCount > 0) ...[
            const SizedBox(height: 2),
            Text(
              l10n.conflictDiffSummaryEntities(entityChangeCount),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (diff.baseCurrencyChanged) ...[
            const SizedBox(height: 4),
            Text(
              l10n.conflictDiffBaseCurrencyChanged(
                diff.baseCurrency,
                diff.remoteBaseCurrency,
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.warning,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 10),
          // Net wealth delta row (strictly masked in Discreet Mode)
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.conflictDiffNetWealthDelta,
                      style: AppTypography.sectionLabel(context).copyWith(fontSize: 10.5),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 12,
                      runSpacing: 2,
                      children: [
                        Text(
                          l10n.conflictDiffLocalWealthLabel(
                            AppFormatters.currency(
                              diff.localTotalWealthBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                        Text(
                          l10n.conflictDiffRemoteWealthLabel(
                            AppFormatters.currency(
                              diff.remoteTotalWealthBase,
                              currencyCode: curr,
                              discreet: discreet,
                            ),
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                AppFormatters.currency(
                  delta,
                  currencyCode: curr,
                  discreet: discreet,
                  signed: true,
                ),
                style: AppTypography.tabular(
                  theme.textTheme.titleMedium,
                  fontWeight: FontWeight.w700,
                  color: deltaColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DiffCategoryListView extends StatelessWidget {
  final PortfolioDiffSummary diff;
  final DiffChangeKind? filter;
  final bool discreet;

  const _DiffCategoryListView({
    required this.diff,
    required this.filter,
    required this.discreet,
  });

  List<T> _applyFilter<T>(List<T> items, DiffChangeKind Function(T) kindOf) {
    if (filter == null) return items;
    return [for (final item in items) if (kindOf(item) == filter) item];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final txs = _applyFilter(diff.transactions, (t) => t.kind);
    final accs = _applyFilter(diff.accounts, (a) => a.kind);
    final ports = _applyFilter(diff.portfolios, (p) => p.kind);
    final secs = _applyFilter(diff.securities, (s) => s.kind);
    final plans = _applyFilter(diff.plans, (p) => p.kind);
    final watchlists = _applyFilter(diff.watchlists, (w) => w.kind);

    final showBaseCurrencyCard = diff.baseCurrencyChanged &&
        (filter == null || filter == DiffChangeKind.modified);

    final isEmpty = !showBaseCurrencyCard &&
        txs.isEmpty &&
        accs.isEmpty &&
        ports.isEmpty &&
        secs.isEmpty &&
        plans.isEmpty &&
        watchlists.isEmpty;

    if (isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            diff.isEmpty ? l10n.conflictDiffNoDifferences : l10n.conflictDiffNoChangesInTab,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      children: [
        if (showBaseCurrencyCard)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FintechCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const _ChangeKindBadge(kind: DiffChangeKind.modified),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.conflictDiffBaseCurrencyChanged(
                        diff.baseCurrency,
                        diff.remoteBaseCurrency,
                      ),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (txs.isNotEmpty)
          _ExpandableDiffSection(
            title: l10n.conflictDiffSectionTransactions(txs.length),
            icon: Icons.receipt_long_outlined,
            children: [
              for (final tx in txs)
                _TransactionDiffTile(item: tx, discreet: discreet),
            ],
          ),
        if (accs.isNotEmpty)
          _ExpandableDiffSection(
            title: l10n.conflictDiffSectionAccounts(accs.length),
            icon: Icons.account_balance_outlined,
            children: [
              for (final acc in accs)
                _AccountDiffTile(
                  item: acc,
                  baseCurrency: diff.baseCurrency,
                  discreet: discreet,
                ),
            ],
          ),
        if (ports.isNotEmpty)
          _ExpandableDiffSection(
            title: l10n.conflictDiffSectionPortfolios(ports.length),
            icon: Icons.work_outline_rounded,
            children: [
              for (final port in ports) _PortfolioDiffTile(item: port),
            ],
          ),
        if (secs.isNotEmpty)
          _ExpandableDiffSection(
            title: l10n.conflictDiffSectionSecurities(secs.length),
            icon: Icons.candlestick_chart_outlined,
            children: [
              for (final sec in secs)
                _SecurityDiffTile(item: sec, discreet: discreet),
            ],
          ),
        if (plans.isNotEmpty)
          _ExpandableDiffSection(
            title: l10n.conflictDiffSectionPlans(plans.length),
            icon: Icons.repeat_rounded,
            children: [
              for (final plan in plans)
                _InvestmentPlanDiffTile(item: plan, discreet: discreet),
            ],
          ),
        if (watchlists.isNotEmpty)
          _ExpandableDiffSection(
            title: l10n.conflictDiffSectionWatchlists(watchlists.length),
            icon: Icons.visibility_outlined,
            children: [
              for (final wl in watchlists) _WatchlistDiffTile(item: wl),
            ],
          ),
      ],
    );
  }
}

class _ExpandableDiffSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;

  const _ExpandableDiffSection({
    required this.title,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: true,
            tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            leading: Icon(icon, size: 19, color: AppColors.accentFor(context)),
            title: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(fontSize: 14),
            ),
            children: [
              const Divider(height: 1),
              for (int i = 0; i < children.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 14, endIndent: 14),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChangeKindBadge extends StatelessWidget {
  final DiffChangeKind kind;

  const _ChangeKindBadge({required this.kind});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (label, color) = switch (kind) {
      DiffChangeKind.localOnly => (
          l10n.conflictDiffBadgeLocalOnly,
          AppColors.gainFor(context),
        ),
      DiffChangeKind.remoteOnly => (
          l10n.conflictDiffBadgeRemoteOnly,
          AppColors.secondary,
        ),
      DiffChangeKind.modified => (
          l10n.conflictDiffBadgeModified,
          AppColors.warning,
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.30), width: 0.6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _FieldChangeRow extends StatelessWidget {
  final String label;
  final String remoteValue;
  final String localValue;

  const _FieldChangeRow({
    required this.label,
    required this.remoteValue,
    required this.localValue,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Text(
              '$remoteValue → $localValue',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionDiffTile extends StatelessWidget {
  final TransactionDiffItem item;
  final bool discreet;

  const _TransactionDiffTile({
    required this.item,
    required this.discreet,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final snap = item.primary;
    final typeLabel = localizedTxTypeLabel(l10n, snap.typeLabelKey);
    final title = snap.securityName != null && snap.securityName!.isNotEmpty
        ? '$typeLabel · ${snap.securityName}'
        : '$typeLabel · ${snap.ownerName}';

    final subtitleParts = <String>[
      AppFormatters.dateShort(snap.date),
      snap.ownerName,
      if (snap.shares > 1e-8)
        l10n.conflictDiffSharesCount(
          AppFormatters.shares(snap.shares, discreet: discreet),
        ),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _ChangeKindBadge(kind: item.kind),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitleParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                AppFormatters.currency(
                  snap.amount,
                  currencyCode: snap.currencyCode,
                  discreet: discreet,
                ),
                style: AppTypography.tabular(
                  theme.textTheme.bodyMedium,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (item.kind != DiffChangeKind.modified) ...[
            if (snap.fees > 1e-6 || snap.taxes > 1e-6) ...[
              const SizedBox(height: 3),
              Text(
                [
                  if (snap.fees > 1e-6)
                    '${l10n.conflictDiffFieldFees}: ${AppFormatters.currency(snap.fees, currencyCode: snap.currencyCode, discreet: discreet)}',
                  if (snap.taxes > 1e-6)
                    '${l10n.conflictDiffFieldTaxes}: ${AppFormatters.currency(snap.taxes, currencyCode: snap.currencyCode, discreet: discreet)}',
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (snap.note != null && snap.note!.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                snap.note!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ] else if (item.local != null && item.remote != null) ...[
            const SizedBox(height: 4),
            ..._buildModifiedRows(l10n, item.local!, item.remote!),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildModifiedRows(
    AppLocalizations l10n,
    TransactionDiffSnapshot local,
    TransactionDiffSnapshot remote,
  ) {
    final rows = <Widget>[];
    for (final field in item.changedFields) {
      switch (field) {
        case TransactionDiffField.date:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldDate,
              remoteValue: AppFormatters.dateShort(remote.date),
              localValue: AppFormatters.dateShort(local.date),
            ),
          );
        case TransactionDiffField.type:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldType,
              remoteValue: localizedTxTypeLabel(l10n, remote.typeLabelKey),
              localValue: localizedTxTypeLabel(l10n, local.typeLabelKey),
            ),
          );
        case TransactionDiffField.security:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldSecurity,
              remoteValue: remote.securityName ?? '—',
              localValue: local.securityName ?? '—',
            ),
          );
        case TransactionDiffField.shares:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldShares,
              remoteValue: AppFormatters.shares(remote.shares, discreet: discreet),
              localValue: AppFormatters.shares(local.shares, discreet: discreet),
            ),
          );
        case TransactionDiffField.amount:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldAmount,
              remoteValue: AppFormatters.currency(
                remote.amount,
                currencyCode: remote.currencyCode,
                discreet: discreet,
              ),
              localValue: AppFormatters.currency(
                local.amount,
                currencyCode: local.currencyCode,
                discreet: discreet,
              ),
            ),
          );
        case TransactionDiffField.currency:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldCurrency,
              remoteValue: remote.currencyCode,
              localValue: local.currencyCode,
            ),
          );
        case TransactionDiffField.fees:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldFees,
              remoteValue: AppFormatters.currency(
                remote.fees,
                currencyCode: remote.currencyCode,
                discreet: discreet,
              ),
              localValue: AppFormatters.currency(
                local.fees,
                currencyCode: local.currencyCode,
                discreet: discreet,
              ),
            ),
          );
        case TransactionDiffField.taxes:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldTaxes,
              remoteValue: AppFormatters.currency(
                remote.taxes,
                currencyCode: remote.currencyCode,
                discreet: discreet,
              ),
              localValue: AppFormatters.currency(
                local.taxes,
                currencyCode: local.currencyCode,
                discreet: discreet,
              ),
            ),
          );
        case TransactionDiffField.note:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldNote,
              remoteValue: remote.note ?? '—',
              localValue: local.note ?? '—',
            ),
          );
        case TransactionDiffField.owner:
          rows.add(
            _FieldChangeRow(
              label: l10n.conflictDiffFieldOwner,
              remoteValue: remote.ownerName,
              localValue: local.ownerName,
            ),
          );
      }
    }
    return rows;
  }
}

class _AccountDiffTile extends StatelessWidget {
  final AccountDiffItem item;
  final String baseCurrency;
  final bool discreet;

  const _AccountDiffTile({
    required this.item,
    required this.baseCurrency,
    required this.discreet,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final deltaNative = item.balanceDeltaNative;
    final deltaValue = deltaNative ?? item.balanceDeltaBase;
    final deltaCurr = deltaNative != null ? item.displayCurrency : baseCurrency;
    final deltaColor = discreet
        ? theme.textTheme.bodyMedium?.color
        : (deltaValue > 1e-6
            ? AppColors.gainFor(context)
            : (deltaValue < -1e-6 ? AppColors.lossFor(context) : theme.textTheme.bodySmall?.color));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ChangeKindBadge(kind: item.kind),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                AppFormatters.currency(
                  deltaValue,
                  currencyCode: deltaCurr,
                  discreet: discreet,
                  signed: true,
                ),
                style: AppTypography.tabular(
                  theme.textTheme.bodyMedium,
                  fontWeight: FontWeight.w700,
                  color: deltaColor,
                ),
              ),
            ],
          ),
          if (item.kind == DiffChangeKind.modified) ...[
            const SizedBox(height: 4),
            for (final field in item.changedFields)
              switch (field) {
                AccountDiffField.name => _FieldChangeRow(
                    label: l10n.conflictDiffFieldName,
                    remoteValue: item.remoteName ?? '—',
                    localValue: item.localName ?? '—',
                  ),
                AccountDiffField.currency => _FieldChangeRow(
                    label: l10n.conflictDiffFieldCurrency,
                    remoteValue: item.remoteCurrency ?? '—',
                    localValue: item.localCurrency ?? '—',
                  ),
                AccountDiffField.cashBalance => _FieldChangeRow(
                    label: l10n.conflictDiffFieldCashBalance,
                    remoteValue: AppFormatters.currency(
                      item.remoteBalanceNative,
                      currencyCode: item.remoteCurrency ?? baseCurrency,
                      discreet: discreet,
                    ),
                    localValue: AppFormatters.currency(
                      item.localBalanceNative,
                      currencyCode: item.localCurrency ?? baseCurrency,
                      discreet: discreet,
                    ),
                  ),
                AccountDiffField.retired => _FieldChangeRow(
                    label: l10n.conflictDiffFieldRetired,
                    remoteValue: (item.remoteRetired ?? false)
                        ? l10n.conflictDiffStatusRetired
                        : l10n.conflictDiffStatusActive,
                    localValue: (item.localRetired ?? false)
                        ? l10n.conflictDiffStatusRetired
                        : l10n.conflictDiffStatusActive,
                  ),
                AccountDiffField.note => _FieldChangeRow(
                    label: l10n.conflictDiffFieldNote,
                    remoteValue: item.remoteNote ?? '—',
                    localValue: item.localNote ?? '—',
                  ),
              },
          ],
        ],
      ),
    );
  }
}

class _PortfolioDiffTile extends StatelessWidget {
  final PortfolioDiffItem item;

  const _PortfolioDiffTile({required this.item});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ChangeKindBadge(kind: item.kind),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (item.kind == DiffChangeKind.modified) ...[
            const SizedBox(height: 4),
            for (final field in item.changedFields)
              switch (field) {
                PortfolioDiffField.name => _FieldChangeRow(
                    label: l10n.conflictDiffFieldName,
                    remoteValue: item.remoteName ?? '—',
                    localValue: item.localName ?? '—',
                  ),
                PortfolioDiffField.referenceAccount => _FieldChangeRow(
                    label: l10n.conflictDiffFieldRefAccount,
                    remoteValue: item.remoteReferenceAccountName ?? '—',
                    localValue: item.localReferenceAccountName ?? '—',
                  ),
                PortfolioDiffField.retired => _FieldChangeRow(
                    label: l10n.conflictDiffFieldRetired,
                    remoteValue: (item.remoteRetired ?? false)
                        ? l10n.conflictDiffStatusRetired
                        : l10n.conflictDiffStatusActive,
                    localValue: (item.localRetired ?? false)
                        ? l10n.conflictDiffStatusRetired
                        : l10n.conflictDiffStatusActive,
                  ),
                PortfolioDiffField.note => _FieldChangeRow(
                    label: l10n.conflictDiffFieldNote,
                    remoteValue: item.remoteNote ?? '—',
                    localValue: item.localNote ?? '—',
                  ),
              },
          ],
        ],
      ),
    );
  }
}

class _SecurityDiffTile extends StatelessWidget {
  final SecurityDiffItem item;
  final bool discreet;

  const _SecurityDiffTile({
    required this.item,
    required this.discreet,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final meta = <String>[
      if ((item.localTicker ?? item.remoteTicker) != null)
        (item.localTicker ?? item.remoteTicker)!,
      if ((item.localIsin ?? item.remoteIsin) != null) (item.localIsin ?? item.remoteIsin)!,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ChangeKindBadge(kind: item.kind),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(meta.join(' · '), style: theme.textTheme.bodySmall),
          ],
          if (item.kind == DiffChangeKind.modified) ...[
            const SizedBox(height: 4),
            for (final field in item.changedFields)
              switch (field) {
                SecurityDiffField.name => _FieldChangeRow(
                    label: l10n.conflictDiffFieldName,
                    remoteValue: item.remoteName ?? '—',
                    localValue: item.localName ?? '—',
                  ),
                SecurityDiffField.currency => _FieldChangeRow(
                    label: l10n.conflictDiffFieldCurrency,
                    remoteValue: item.remoteCurrency ?? '—',
                    localValue: item.localCurrency ?? '—',
                  ),
                SecurityDiffField.ticker => _FieldChangeRow(
                    label: l10n.conflictDiffFieldTicker,
                    remoteValue: item.remoteTicker ?? '—',
                    localValue: item.localTicker ?? '—',
                  ),
                SecurityDiffField.isin => _FieldChangeRow(
                    label: l10n.conflictDiffFieldIsin,
                    remoteValue: item.remoteIsin ?? '—',
                    localValue: item.localIsin ?? '—',
                  ),
                SecurityDiffField.wkn => _FieldChangeRow(
                    label: l10n.conflictDiffFieldWkn,
                    remoteValue: item.remoteWkn ?? '—',
                    localValue: item.localWkn ?? '—',
                  ),
                SecurityDiffField.feed => _FieldChangeRow(
                    label: l10n.conflictDiffFieldFeed,
                    remoteValue: _formatFeedLabel(item.remoteFeed, item.remoteLatestFeed),
                    localValue: _formatFeedLabel(item.localFeed, item.localLatestFeed),
                  ),
                SecurityDiffField.retired => _FieldChangeRow(
                    label: l10n.conflictDiffFieldRetired,
                    remoteValue: (item.remoteRetired ?? false)
                        ? l10n.conflictDiffStatusRetired
                        : l10n.conflictDiffStatusActive,
                    localValue: (item.localRetired ?? false)
                        ? l10n.conflictDiffStatusRetired
                        : l10n.conflictDiffStatusActive,
                  ),
                SecurityDiffField.note => _FieldChangeRow(
                    label: l10n.conflictDiffFieldNote,
                    remoteValue: item.remoteNote ?? '—',
                    localValue: item.localNote ?? '—',
                  ),
                SecurityDiffField.persistedPrices => _buildPersistedPricesRow(context, l10n),
              },
          ],
        ],
      ),
    );
  }

  String _formatFeedLabel(String? feed, String? latestFeed) {
    final f = feed ?? '—';
    if (latestFeed != null && latestFeed != feed) {
      return '$f / $latestFeed';
    }
    return f;
  }

  Widget _buildPersistedPricesRow(BuildContext context, AppLocalizations l10n) {
    final rPrice = item.remotePersistedLatestPrice;
    final lPrice = item.localPersistedLatestPrice;
    final latestChanged = (rPrice == null) != (lPrice == null) ||
        (rPrice != null && lPrice != null && (rPrice - lPrice).abs() > 1e-6);

    if (!latestChanged) {
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 96,
              child: Text(
                l10n.conflictDiffFieldPersistedPrices,
                style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(
              child: Text(
                l10n.conflictDiffPersistedPriceUpdates(item.persistedPriceDiffCount),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final remoteStr = rPrice != null
        ? AppFormatters.currency(
            rPrice,
            currencyCode: item.remoteCurrency ?? item.displayCurrency,
            discreet: discreet,
          )
        : '—';
    final localStr = lPrice != null
        ? AppFormatters.currency(
            lPrice,
            currencyCode: item.localCurrency ?? item.displayCurrency,
            discreet: discreet,
          )
        : '—';
    final countSuffix = item.persistedPriceDiffCount > 1
        ? ' (${l10n.conflictDiffPersistedPriceUpdates(item.persistedPriceDiffCount)})'
        : '';

    return _FieldChangeRow(
      label: l10n.conflictDiffFieldPersistedPrices,
      remoteValue: remoteStr,
      localValue: '$localStr$countSuffix',
    );
  }
}

class _InvestmentPlanDiffTile extends StatelessWidget {
  final InvestmentPlanDiffItem item;
  final bool discreet;

  const _InvestmentPlanDiffTile({
    required this.item,
    required this.discreet,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final amount = item.localAmount ?? item.remoteAmount ?? 0.0;
    final curr = item.displayCurrency;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ChangeKindBadge(kind: item.kind),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                AppFormatters.currency(amount, currencyCode: curr, discreet: discreet),
                style: AppTypography.tabular(
                  theme.textTheme.bodyMedium,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (item.kind != DiffChangeKind.modified) ...[
            if ((item.localSecurityName ?? item.remoteSecurityName) != null) ...[
              const SizedBox(height: 2),
              Text(
                [
                  item.localSecurityName ?? item.remoteSecurityName!,
                  if ((item.localIntervalMonths ?? item.remoteIntervalMonths) != null)
                    l10n.conflictDiffIntervalMonths(
                      (item.localIntervalMonths ?? item.remoteIntervalMonths)!,
                    ),
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ] else ...[
            const SizedBox(height: 4),
            for (final field in item.changedFields)
              switch (field) {
                InvestmentPlanDiffField.name => _FieldChangeRow(
                    label: l10n.conflictDiffFieldName,
                    remoteValue: item.remoteName ?? '—',
                    localValue: item.localName ?? '—',
                  ),
                InvestmentPlanDiffField.security => _FieldChangeRow(
                    label: l10n.conflictDiffFieldSecurity,
                    remoteValue: item.remoteSecurityName ?? '—',
                    localValue: item.localSecurityName ?? '—',
                  ),
                InvestmentPlanDiffField.portfolio => _FieldChangeRow(
                    label: l10n.conflictDiffFieldOwner,
                    remoteValue: item.remotePortfolioName ?? '—',
                    localValue: item.localPortfolioName ?? '—',
                  ),
                InvestmentPlanDiffField.account => _FieldChangeRow(
                    label: l10n.conflictDiffFieldRefAccount,
                    remoteValue: item.remoteAccountName ?? '—',
                    localValue: item.localAccountName ?? '—',
                  ),
                InvestmentPlanDiffField.autoGenerate => _FieldChangeRow(
                    label: l10n.conflictDiffFieldAutoGenerate,
                    remoteValue: (item.remoteAutoGenerate ?? false) ? '✓' : '—',
                    localValue: (item.localAutoGenerate ?? false) ? '✓' : '—',
                  ),
                InvestmentPlanDiffField.startDate => _FieldChangeRow(
                    label: l10n.conflictDiffFieldDate,
                    remoteValue: item.remoteStartDate != null
                        ? AppFormatters.dateShort(item.remoteStartDate!)
                        : '—',
                    localValue: item.localStartDate != null
                        ? AppFormatters.dateShort(item.localStartDate!)
                        : '—',
                  ),
                InvestmentPlanDiffField.intervalMonths => _FieldChangeRow(
                    label: l10n.conflictDiffFieldInterval,
                    remoteValue: l10n.conflictDiffIntervalMonths(item.remoteIntervalMonths ?? 1),
                    localValue: l10n.conflictDiffIntervalMonths(item.localIntervalMonths ?? 1),
                  ),
                InvestmentPlanDiffField.amount => _FieldChangeRow(
                    label: l10n.conflictDiffFieldAmount,
                    remoteValue: AppFormatters.currency(
                      item.remoteAmount ?? 0.0,
                      currencyCode: item.remoteCurrency ?? curr,
                      discreet: discreet,
                    ),
                    localValue: AppFormatters.currency(
                      item.localAmount ?? 0.0,
                      currencyCode: item.localCurrency ?? curr,
                      discreet: discreet,
                    ),
                  ),
                InvestmentPlanDiffField.fees => _FieldChangeRow(
                    label: l10n.conflictDiffFieldFees,
                    remoteValue: AppFormatters.currency(
                      item.remoteFees ?? 0.0,
                      currencyCode: item.remoteCurrency ?? curr,
                      discreet: discreet,
                    ),
                    localValue: AppFormatters.currency(
                      item.localFees ?? 0.0,
                      currencyCode: item.localCurrency ?? curr,
                      discreet: discreet,
                    ),
                  ),
                InvestmentPlanDiffField.taxes => _FieldChangeRow(
                    label: l10n.conflictDiffFieldTaxes,
                    remoteValue: AppFormatters.currency(
                      item.remoteTaxes ?? 0.0,
                      currencyCode: item.remoteCurrency ?? curr,
                      discreet: discreet,
                    ),
                    localValue: AppFormatters.currency(
                      item.localTaxes ?? 0.0,
                      currencyCode: item.localCurrency ?? curr,
                      discreet: discreet,
                    ),
                  ),
                InvestmentPlanDiffField.note => _FieldChangeRow(
                    label: l10n.conflictDiffFieldNote,
                    remoteValue: item.remoteNote ?? '—',
                    localValue: item.localNote ?? '—',
                  ),
              },
          ],
        ],
      ),
    );
  }
}

class _WatchlistDiffTile extends StatelessWidget {
  final WatchlistDiffItem item;

  const _WatchlistDiffTile({required this.item});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final count =
        item.kind == DiffChangeKind.remoteOnly ? item.remoteSecurityCount : item.localSecurityCount;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ChangeKindBadge(kind: item.kind),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                l10n.conflictDiffWatchlistCount(count),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          if (item.changedFields.contains(WatchlistDiffField.name))
            _FieldChangeRow(
              label: l10n.conflictDiffFieldName,
              remoteValue: item.remoteName ?? '—',
              localValue: item.localName ?? '—',
            ),
          if (item.localOnlySecurityNames.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              l10n.conflictDiffWatchlistLocalOnly(item.localOnlySecurityNames.join(', ')),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.gainFor(context)),
            ),
          ],
          if (item.remoteOnlySecurityNames.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              l10n.conflictDiffWatchlistRemoteOnly(item.remoteOnlySecurityNames.join(', ')),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.secondary),
            ),
          ],
        ],
      ),
    );
  }
}
