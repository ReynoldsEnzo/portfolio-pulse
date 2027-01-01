part of '../settings_and_sync_screen.dart';

extension _SettingsDialogs on _SettingsAndSyncScreenState {
  Future<void> _showDiagnosticsLogDialog() async {
    final l10n = context.l10n;
    final text = AppLogger.exportAnonymizedText(
      emptyPlaceholder: l10n.diagEmptyLogPlaceholder,
    );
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
              try {
                await Clipboard.setData(ClipboardData(text: text));
                if (ctx.mounted) Navigator.pop(ctx);
                _snack(l10n.setDiagCopiedSnack);
              } catch (e) {
                _snack('$e');
              }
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

  Future<PortfolioReauthProof?> _acquireEncryptionReauthProof(
    PortfolioFileEntry targetEntry,
  ) async {
    if (!targetEntry.format.isEncrypted) return null;
    final l10n = context.l10n;
    final files = ref.read(portfolioFilesProvider);
    final bio = ref.read(biometricLockServiceProvider);
    final currentSettings = ref.read(appSettingsProvider);
    if (bio.isPlatformSupported &&
        (currentSettings.biometricLockEnabled || await bio.isBiometricAvailable())) {
      if (!mounted) return null;
      try {
        return await files.verifyBiometricForReauth(
          bio,
          reason: l10n.setBiometricRemoveEncryptionReason,
          biometricOnly:
              currentSettings.biometricLockEnabled && currentSettings.biometricStrictOnly,
        );
      } catch (_) {
        if (mounted) _snack(l10n.setVerificationCancelledEncryptionKept);
        return null;
      }
    }

    final entered = await _askPasswordDialog(
      title: l10n.setConfirmCurrentAesPasswordTitle,
    );
    if (!mounted) return null;
    if (entered == null || entered.isEmpty) {
      _snack(l10n.setVerificationCancelledEncryptionKept);
      return null;
    }
    try {
      return await files.verifyCurrentPasswordForReauth(entered);
    } on IncorrectPortfolioPasswordException {
      if (mounted) _snack(l10n.setWrongPasswordEncryptionKept);
      return null;
    } catch (_) {
      if (mounted) _snack(l10n.setVerificationCancelledEncryptionKept);
      return null;
    }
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

    PortfolioReauthProof? reauthProof;
    if (activeEntry.format.isEncrypted) {
      reauthProof = await _acquireEncryptionReauthProof(activeEntry);
      if (reauthProof == null || !mounted) return;
    }

    final pwd = await _askPasswordDialog(
      title: useProtobuf
          ? l10n.setEncryptProtobufDialogTitle
          : l10n.setEncryptXmlDialogTitle,
      confirm: true,
    );
    if (pwd == null || pwd.isEmpty || !mounted) return;

    try {
      await ref.read(portfolioFilesProvider).convertActivePortfolioFormat(
            targetFormat: targetFormat,
            password: pwd,
            allowLossyCrossFormatConversion: allowLossy,
            reauthProof: reauthProof,
          );
      if (!mounted) return;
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
    return showDialog<String>(
      context: context,
      builder: (_) => _SettingsPasswordDialog(title: title, confirm: confirm),
    );
  }

  Future<void> _configureWebDavDialog() async {
    final l10n = context.l10n;
    (String, String, String)? existing;
    try {
      existing = await ref.read(secureVaultProvider).readWebDavCredentials();
    } catch (e) {
      _snack(l10n.setWebDavErrorSnack('$e'));
      return;
    }
    if (!mounted) return;
    final result = await showDialog<({String url, String username, String password})>(
      context: context,
      builder: (_) => _WebDavConfigDialog(
        initialUrl: existing?.$1 ?? 'https://',
        initialUsername: existing?.$2 ?? '',
        initialPassword: existing?.$3 ?? '',
      ),
    );

    if (result == null || !mounted) return;
    final url = result.url.trim();
    if (!WebDavSyncService.isValidHttpsWebDavUrl(url)) {
      _snack(l10n.setWebDavHttpsRequiredSnack);
      return;
    }
    try {
      await ref.read(secureVaultProvider).saveWebDavCredentials(
            url: url,
            username: result.username.trim(),
            password: result.password,
          );
      if (!mounted) return;
      _updateUi(() => _webDavUrl = url);
      _snack(l10n.setWebDavSavedSnack);
    } catch (e) {
      _snack(l10n.setWebDavErrorSnack('$e'));
    }
  }


  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _confirmDeletePortfolio(PortfolioFileEntry entry) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.setDeletePortfolioTitle),
        content: Text(l10n.setDeletePortfolioBody(entry.name)),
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
    if (ok == true && mounted) {
      try {
        await ref.read(portfolioFilesProvider).deletePortfolioFile(entry);
        if (mounted) {
          await _loadSnapshots();
        }
      } catch (e) {
        _snack('$e');
      }
    }
  }

  Future<void> _confirmRestoreSnapshot(File snap, String label) async {
    final expectedEntryId = ref.read(portfolioProvider).activeEntry?.id;
    if (expectedEntryId == null || _snapshotsEntryId != expectedEntryId) return;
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
    if (ok == true && mounted) {
      if (ref.read(portfolioProvider).activeEntry?.id != expectedEntryId) return;
      try {
        final files = ref.read(portfolioFilesProvider);
        try {
          await files.restoreSnapshot(snap);
        } on IncorrectPortfolioPasswordException {
          if (!mounted) return;
          final pwd = await _askPasswordDialog(title: l10n.setEncryptedPortfolioTitle);
          if (pwd == null || pwd.isEmpty || !mounted) return;
          if (ref.read(portfolioProvider).activeEntry?.id != expectedEntryId) return;
          await files.restoreSnapshot(snap, password: pwd);
        }
        if (!mounted) return;
        await _loadSnapshots();
        _snack(l10n.setSnapshotRestoredSnack(label));
      } catch (e) {
        _snack(l10n.setSnapshotRestoreErrorSnack('$e'));
      }
    }
  }
}

class _SettingsPasswordDialog extends StatefulWidget {
  final String title;
  final bool confirm;

  const _SettingsPasswordDialog({required this.title, required this.confirm});

  @override
  State<_SettingsPasswordDialog> createState() => _SettingsPasswordDialogState();
}

class _SettingsPasswordDialogState extends State<_SettingsPasswordDialog> {
  final TextEditingController _pwdCtrl = TextEditingController();
  final TextEditingController _confirmCtrl = TextEditingController();
  String? _err;

  @override
  void dispose() {
    _pwdCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _pwdCtrl,
            obscureText: true,
            decoration: InputDecoration(labelText: l10n.setPasswordLabel),
          ),
          if (widget.confirm) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _confirmCtrl,
              obscureText: true,
              decoration: InputDecoration(labelText: l10n.setConfirmPasswordLabel),
            ),
          ],
          if (_err != null) ...[
            const SizedBox(height: 8),
            Text(_err!, style: const TextStyle(color: AppColors.loss, fontSize: 12)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () {
            final p1 = _pwdCtrl.text;
            if (widget.confirm) {
              if (p1.length < 4) {
                setState(() => _err = l10n.setPasswordMinLengthError);
                return;
              }
              if (p1 != _confirmCtrl.text) {
                setState(() => _err = l10n.setPasswordMismatchError);
                return;
              }
            } else if (p1.isEmpty) {
              return;
            }
            Navigator.pop(context, p1);
          },
          child: Text(l10n.commonConfirm),
        ),
      ],
    );
  }
}

class _WebDavConfigDialog extends StatefulWidget {
  final String initialUrl;
  final String initialUsername;
  final String initialPassword;

  const _WebDavConfigDialog({
    required this.initialUrl,
    required this.initialUsername,
    required this.initialPassword,
  });

  @override
  State<_WebDavConfigDialog> createState() => _WebDavConfigDialogState();
}

class _WebDavConfigDialogState extends State<_WebDavConfigDialog> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.initialUrl);
    _userCtrl = TextEditingController(text: widget.initialUsername);
    _passCtrl = TextEditingController(text: widget.initialPassword);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.setWebDavDialogTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _urlCtrl,
              decoration: InputDecoration(
                labelText: l10n.setWebDavUrlLabel,
                hintText: l10n.setWebDavUrlHint,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _userCtrl,
              decoration: InputDecoration(labelText: l10n.setWebDavUserLabel),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passCtrl,
              obscureText: true,
              decoration: InputDecoration(labelText: l10n.setWebDavPasswordLabel),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            url: _urlCtrl.text,
            username: _userCtrl.text,
            password: _passCtrl.text,
          )),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
