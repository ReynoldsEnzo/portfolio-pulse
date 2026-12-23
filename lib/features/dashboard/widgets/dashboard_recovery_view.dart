part of '../dashboard_screen.dart';

class _DashboardRecoveryView extends ConsumerStatefulWidget {
  final PortfolioState pState;
  final String? analyticsError;
  final VoidCallback onShowPortfolioSwitcher;
  final Future<String?> Function(BuildContext context, String title) onAskPassword;

  const _DashboardRecoveryView({
    required this.pState,
    required this.analyticsError,
    required this.onShowPortfolioSwitcher,
    required this.onAskPassword,
  });

  @override
  ConsumerState<_DashboardRecoveryView> createState() => _DashboardRecoveryViewState();
}

class _DashboardRecoveryViewState extends ConsumerState<_DashboardRecoveryView> {
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  bool _isBusy = false;
  bool _loadingSnapshots = false;
  List<File> _snapshots = const [];
  String? _loadedSnapshotsForEntryId;

  @override
  void initState() {
    super.initState();
    _loadSnapshotsIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _DashboardRecoveryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pState.activeEntry?.id != _loadedSnapshotsForEntryId) {
      _loadSnapshotsIfNeeded();
    }
  }

  @override
  void dispose() {
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSnapshotsIfNeeded() async {
    final entryId = widget.pState.activeEntry?.id;
    _loadedSnapshotsForEntryId = entryId;
    if (entryId == null) {
      if (mounted) {
        setState(() {
          _snapshots = const [];
          _loadingSnapshots = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _loadingSnapshots = true);
    try {
      final snaps = await ref.read(portfolioProvider.notifier).listSnapshotsForActive();
      if (mounted && _loadedSnapshotsForEntryId == entryId) {
        setState(() {
          _snapshots = snaps;
          _loadingSnapshots = false;
        });
      }
    } catch (_) {
      if (mounted && _loadedSnapshotsForEntryId == entryId) {
        setState(() {
          _snapshots = const [];
          _loadingSnapshots = false;
        });
      }
    }
  }

  Future<void> _submitPassword() async {
    final pwd = _passwordCtrl.text;
    if (pwd.isEmpty || _isBusy) return;
    setState(() => _isBusy = true);
    try {
      await ref.read(portfolioProvider.notifier).unlockActivePortfolio(pwd);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _retryLoad() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final entry = widget.pState.activeEntry;
      if (entry != null) {
        await ref.read(portfolioProvider.notifier).switchPortfolio(entry);
      } else {
        await ref.read(portfolioProvider.notifier).initialize();
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _restoreSnapshot(File snap, String label) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.setRestoreSnapshotTitle),
        content: Text(l10n.setRestoreSnapshotBody(label)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.commonRestore)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isBusy = true);
    try {
      final notifier = ref.read(portfolioProvider.notifier);
      try {
        await notifier.restoreSnapshot(snap);
      } on IncorrectPortfolioPasswordException {
        if (!mounted) return;
        final pwd = await widget.onAskPassword(context, context.l10n.setEncryptedPortfolioTitle);
        if (pwd == null || pwd.isEmpty || !mounted) return;
        await notifier.restoreSnapshot(snap, password: pwd);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.setSnapshotRestoredSnack(label))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.setSnapshotRestoreErrorSnack('$e'))),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pState = widget.pState;
    final activeEntry = pState.activeEntry;
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final isPasswordError = pState.requiresPassword;
    final showPasswordCard =
        isPasswordError || (activeEntry?.format.isEncrypted ?? false);
    final effectiveError = pState.errorMessage ?? widget.analyticsError;
    final hasMultiplePortfolios = pState.entries.length > 1;
    final router = GoRouter.maybeOf(context);

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: hasMultiplePortfolios ? widget.onShowPortfolioSwitcher : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  activeEntry?.name ?? l10n.appTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (hasMultiplePortfolios) ...[
                const SizedBox(width: 2),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
              ],
            ],
          ),
        ),
        actions: [
          if (router != null)
            IconButton(
              tooltip: l10n.settings,
              icon: const Icon(Icons.settings_rounded, size: 22),
              onPressed: () => router.push('/settings'),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          children: [
            // Hero status card
            FintechCard(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: (isPasswordError ? AppColors.warning : AppColors.loss)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          isPasswordError
                              ? Icons.lock_outline_rounded
                              : Icons.error_outline_rounded,
                          color: isPasswordError ? AppColors.warning : AppColors.loss,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isPasswordError
                                  ? l10n.dashRecoveryPasswordTitle
                                  : l10n.dashRecoveryErrorTitle,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (activeEntry != null)
                              Text(
                                '${activeEntry.name} • ${activeEntry.format.name.toUpperCase()}'
                                '${activeEntry.safUri != null ? ' • ${l10n.statusSafLinked}' : ''}',
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    isPasswordError
                        ? l10n.dashRecoveryPasswordSubtitle
                        : l10n.dashRecoveryErrorSubtitle,
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (effectiveError != null && effectiveError.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: (isPasswordError ? AppColors.warning : AppColors.loss)
                              .withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.dashRecoveryErrorDetailsLabel,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: isPasswordError ? AppColors.warning : AppColors.loss,
                            ),
                          ),
                          const SizedBox(height: 4),
                          SelectableText(
                            effectiveError,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Password unlock card (shown when password is missing/changed or entry is encrypted)
            if (showPasswordCard) ...[
              const SizedBox(height: 14),
              FintechCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _passwordCtrl,
                      obscureText: _obscurePassword,
                      enabled: !_isBusy,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submitPassword(),
                      decoration: InputDecoration(
                        labelText: l10n.dashAesPasswordLabel,
                        prefixIcon: const Icon(Icons.key_rounded, size: 20),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_rounded,
                            size: 20,
                          ),
                          onPressed: () =>
                              setState(() => _obscurePassword = !_obscurePassword),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _isBusy ? null : _submitPassword,
                      icon: _isBusy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.lock_open_rounded, size: 18),
                      label: Text(l10n.dashDecrypt),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),

            // Quick recovery actions (Retry, Switch Portfolio, Open Settings)
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (showPasswordCard)
                  FilledButton.tonalIcon(
                    onPressed: _isBusy ? null : _retryLoad,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(l10n.dashRecoveryRetryButton),
                  )
                else
                  FilledButton.icon(
                    onPressed: _isBusy ? null : _retryLoad,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(l10n.dashRecoveryRetryButton),
                  ),
                if (hasMultiplePortfolios)
                  OutlinedButton.icon(
                    onPressed: _isBusy ? null : widget.onShowPortfolioSwitcher,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: Text(l10n.dashRecoverySwitchPortfolioButton),
                  ),
                if (router != null)
                  OutlinedButton.icon(
                    onPressed: _isBusy ? null : () => router.push('/settings'),
                    icon: const Icon(Icons.settings_rounded, size: 18),
                    label: Text(l10n.dashRecoveryOpenSettingsButton),
                  ),
              ],
            ),

            // Local .bak snapshots restore section
            if (activeEntry != null) ...[
              const SizedBox(height: 20),
              Text(
                '${l10n.dashRecoveryRestoreBackupButton} (${_snapshots.length})',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              FintechCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _loadingSnapshots
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: LinearProgressIndicator(),
                      )
                    : _snapshots.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(14),
                            child: Text(
                              l10n.dashRecoveryNoBackupsAvailable,
                              style: theme.textTheme.bodySmall,
                            ),
                          )
                        : Column(
                            children: [
                              for (int i = 0; i < _snapshots.length; i++) ...[
                                if (i > 0) const Divider(indent: 16, endIndent: 16),
                                Builder(builder: (_) {
                                  final snap = _snapshots[i];
                                  final stat = snap.statSync();
                                  final kb = (stat.size / 1024).toStringAsFixed(1);
                                  final mod = stat.modified;
                                  final dateStr =
                                      '${mod.day.toString().padLeft(2, '0')}/${mod.month.toString().padLeft(2, '0')}/${mod.year}';
                                  final timeStr =
                                      '${mod.hour.toString().padLeft(2, '0')}:${mod.minute.toString().padLeft(2, '0')}';
                                  final label = l10n.setSnapshotDateTimeAt(dateStr, timeStr);
                                  return ListTile(
                                    leading: const Icon(
                                      Icons.history_rounded,
                                      color: AppColors.primaryLight,
                                    ),
                                    title: Text(l10n.setSnapshotItemTitle(label)),
                                    subtitle: Text(l10n.setFileSizeKb(kb)),
                                    trailing: OutlinedButton(
                                      onPressed:
                                          _isBusy ? null : () => _restoreSnapshot(snap, label),
                                      child: Text(l10n.commonRestore),
                                    ),
                                  );
                                }),
                              ],
                            ],
                          ),
              ),
            ],

            const SizedBox(height: 16),
            Center(
              child: TextButton.icon(
                onPressed: _isBusy
                    ? null
                    : () => ref.read(portfolioProvider.notifier).loadNewDemoPortfolio(),
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(l10n.loadDemo),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
