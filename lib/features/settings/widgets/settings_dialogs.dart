part of '../settings_and_sync_screen.dart';

extension _SettingsDialogs on _SettingsAndSyncScreenState {
  Future<void> _showDiagnosticsLogDialog() async {
    final l10n = context.l10n;
    final text = AppLogger.exportAnonymizedText();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.setDiagDialogTitle),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              AppLogger.clear();
              Navigator.pop(ctx);
              _updateUi(() {});
              _snack(l10n.setDiagClearedSnack);
            },
            child: Text(l10n.commonClear),
          ),
          FilledButton.tonal(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (ctx.mounted) Navigator.pop(ctx);
              _snack(l10n.setDiagCopiedSnack);
            },
            child: Text(l10n.commonCopy),
          ),
        ],
      ),
    );
  }

  String _formatLabel(PortfolioFileFormat? f) {
    return switch (f) {
      PortfolioFileFormat.encryptedXml => 'AES-256 XML',
      PortfolioFileFormat.encryptedProtobuf => 'AES-256 Protobuf',
      PortfolioFileFormat.protobuf => 'Protobuf (PPPBV1)',
      PortfolioFileFormat.xml => context.l10n.setFormatPlainXml,
      _ => 'ZIP XML',
    };
  }

  Future<void> _configureEncryption({required bool useProtobuf}) async {
    final l10n = context.l10n;
    final pState = ref.read(portfolioProvider);
    final activeEntry = pState.activeEntry;
    final client = pState.client;
    if (activeEntry == null || client == null) return;

    final targetFormat = useProtobuf
        ? PortfolioFileFormat.encryptedProtobuf
        : PortfolioFileFormat.encryptedXml;

    final lostFields = client.getCrossFormatLossyFields(
      fromFormat: activeEntry.format,
      targetFormat: targetFormat,
    );
    bool allowLossy = false;
    if (lostFields.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.setCrossFormatWarningTitle),
          content: Text(l10n.setCrossFormatWarningBody(lostFields.join(', '))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.setCrossFormatConvertAnywayButton),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      allowLossy = true;
    }

    final pwd = await _askPasswordDialog(
      title: useProtobuf
          ? l10n.setEncryptProtobufDialogTitle
          : l10n.setEncryptXmlDialogTitle,
      confirm: true,
    );
    if (pwd == null || pwd.isEmpty) return;

    try {
      await ref.read(portfolioProvider.notifier).convertActivePortfolioFormat(
            targetFormat: targetFormat,
            password: pwd,
            allowLossyCrossFormatConversion: allowLossy,
          );
      await _loadSnapshots();
      _snack(l10n.setEncryptedKeystoreSnack);
    } catch (e) {
      _snack(l10n.setFormatConvertErrorSnack('$e'));
    }
  }

  Future<String?> _askPasswordDialog({
    required String title,
    bool confirm = false,
  }) async {
    final l10n = context.l10n;
    final pwdCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? err;
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: pwdCtrl,
                  obscureText: true,
                  decoration: InputDecoration(labelText: l10n.setPasswordLabel),
                ),
                if (confirm) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: confirmCtrl,
                    obscureText: true,
                    decoration: InputDecoration(labelText: l10n.setConfirmPasswordLabel),
                  ),
                ],
                if (err != null) ...[
                  const SizedBox(height: 8),
                  Text(err!, style: const TextStyle(color: AppColors.loss, fontSize: 12)),
                ],
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.cancel)),
              FilledButton(
                onPressed: () {
                  final p1 = pwdCtrl.text;
                  if (p1.length < 4) {
                    setLocal(() => err = l10n.setPasswordMinLengthError);
                    return;
                  }
                  if (confirm && p1 != confirmCtrl.text) {
                    setLocal(() => err = l10n.setPasswordMismatchError);
                    return;
                  }
                  Navigator.pop(ctx, p1);
                },
                child: Text(l10n.commonConfirm),
              ),
            ],
          ),
        ),
      );
    } finally {
      pwdCtrl.dispose();
      confirmCtrl.dispose();
    }
  }

  Future<void> _configureWebDavDialog() async {
    final existing = await ref.read(secureVaultProvider).readWebDavCredentials();
    if (!mounted) return;
    final l10n = context.l10n;
    final urlCtrl = TextEditingController(text: existing?.$1 ?? 'https://');
    final userCtrl = TextEditingController(text: existing?.$2 ?? '');
    final passCtrl = TextEditingController(text: existing?.$3 ?? '');
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.setWebDavDialogTitle),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(
                    labelText: l10n.setWebDavUrlLabel,
                    hintText: l10n.setWebDavUrlHint,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: userCtrl,
                  decoration: InputDecoration(labelText: l10n.setWebDavUserLabel),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: InputDecoration(labelText: l10n.setWebDavPasswordLabel),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.save)),
          ],
        ),
      );

      if (ok == true) {
        final url = urlCtrl.text.trim();
        if (!url.toLowerCase().startsWith('https://')) {
          _snack(l10n.setWebDavHttpsRequiredSnack);
          return;
        }
        await ref.read(secureVaultProvider).saveWebDavCredentials(
              url: url,
              username: userCtrl.text.trim(),
              password: passCtrl.text,
            );
        _updateUi(() => _webDavUrl = url);
        _snack(l10n.setWebDavSavedSnack);
      }
    } finally {
      urlCtrl.dispose();
      userCtrl.dispose();
      passCtrl.dispose();
    }
  }


  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _confirmRestoreSnapshot(File snap, String label) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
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
    if (ok == true) {
      try {
        final notifier = ref.read(portfolioProvider.notifier);
        try {
          await notifier.restoreSnapshot(snap);
        } on IncorrectPortfolioPasswordException {
          if (!mounted) return;
          final pwd = await _askPasswordDialog(title: l10n.setEncryptedPortfolioTitle);
          if (pwd == null || pwd.isEmpty || !mounted) return;
          await notifier.restoreSnapshot(snap, password: pwd);
        }
        await _loadSnapshots();
        _snack(l10n.setSnapshotRestoredSnack(label));
      } catch (e) {
        _snack(l10n.setSnapshotRestoreErrorSnack('$e'));
      }
    }
  }
}
