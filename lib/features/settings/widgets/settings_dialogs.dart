part of '../settings_and_sync_screen.dart';

extension _SettingsDialogs on _SettingsAndSyncScreenState {
  Future<void> _showDiagnosticsLogDialog() async {
    final text = AppLogger.exportAnonymizedText();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Journal diagnostic (anonymisé)'),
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
              _snack('Journal effacé.');
            },
            child: const Text('Effacer'),
          ),
          FilledButton.tonal(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (ctx.mounted) Navigator.pop(ctx);
              _snack('Journal copié dans le presse-papiers.');
            },
            child: const Text('Copier'),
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
      PortfolioFileFormat.xml => 'XML clair',
      _ => 'ZIP XML',
    };
  }

  Future<void> _configureEncryption({required bool useProtobuf}) async {
    final pwd = await _askPasswordDialog(
      title: useProtobuf
          ? 'Chiffrer en AES-256 + Protobuf'
          : 'Chiffrer le fichier en AES-256',
      confirm: true,
    );
    if (pwd == null || pwd.isEmpty) return;

    await ref.read(portfolioProvider.notifier).convertActivePortfolioFormat(
          targetFormat: useProtobuf
              ? PortfolioFileFormat.encryptedProtobuf
              : PortfolioFileFormat.encryptedXml,
          password: pwd,
        );
    _snack('Portefeuille chiffré en AES-256 et mot de passe protégé dans le Keystore.');
  }

  Future<String?> _askPasswordDialog({
    required String title,
    bool confirm = false,
  }) async {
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
                decoration: const InputDecoration(labelText: 'Mot de passe'),
              ),
              if (confirm) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Confirmer le mot de passe'),
                ),
              ],
              if (err != null) ...[
                const SizedBox(height: 8),
                Text(err!, style: const TextStyle(color: AppColors.loss, fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final p1 = pwdCtrl.text;
                if (p1.length < 4) {
                  setLocal(() => err = 'Minimum 4 caractères.');
                  return;
                }
                if (confirm && p1 != confirmCtrl.text) {
                  setLocal(() => err = 'Les mots de passe ne correspondent pas.');
                  return;
                }
                Navigator.pop(ctx, p1);
              },
              child: const Text('Valider'),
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
    final urlCtrl = TextEditingController(text: existing?.$1 ?? 'https://');
    final userCtrl = TextEditingController(text: existing?.$2 ?? '');
    final passCtrl = TextEditingController(text: existing?.$3 ?? '');
    try {
      final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Serveur WebDAV (HTTPS)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'URL dossier WebDAV (https://...)',
                  hintText: 'https://cloud.exemple.fr/remote.php/dav/files/user/Portfolio/',
                ),
              ),
              const SizedBox(height: 10),
              TextField(controller: userCtrl, decoration: const InputDecoration(labelText: 'Utilisateur')),
              const SizedBox(height: 10),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Mot de passe / App Password'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );

      if (ok == true) {
        final url = urlCtrl.text.trim();
        if (!url.toLowerCase().startsWith('https://')) {
          _snack('Sécurité : seule une URL HTTPS chiffrée est acceptée.');
          return;
        }
        await ref.read(secureVaultProvider).saveWebDavCredentials(
              url: url,
              username: userCtrl.text.trim(),
              password: passCtrl.text,
            );
        _updateUi(() => _webDavUrl = url);
        _snack('Serveur WebDAV enregistré dans le coffre sécurisé.');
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restaurer ce snapshot ?'),
        content: Text(
          'Votre portefeuille actuel sera sauvegardé automatiquement avant de restaurer la version du $label.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restaurer')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await ref.read(portfolioProvider.notifier).restoreSnapshot(snap);
        await _loadSnapshots();
        _snack('Snapshot du $label restauré avec succès.');
      } catch (e) {
        _snack('Impossible de restaurer : $e');
      }
    }
  }
}
