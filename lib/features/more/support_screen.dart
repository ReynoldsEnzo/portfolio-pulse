import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/fintech_widgets.dart';

class _DonationWallet {
  final String name;
  final String symbol;
  final String network;
  final String address;
  final Color color;

  const _DonationWallet({
    required this.name,
    required this.symbol,
    required this.network,
    required this.address,
    required this.color,
  });
}

class SupportScreen extends StatelessWidget {
  const SupportScreen({super.key});

  static const _wallets = <_DonationWallet>[
    _DonationWallet(
      name: 'Bitcoin',
      symbol: 'BTC',
      network: 'Bitcoin (Native SegWit)',
      address: 'bc1qtxk6pn6qwtlek0uzqqlud82hljua7g5kek3cax',
      color: Color(0xFFF7931A),
    ),
    _DonationWallet(
      name: 'Ethereum',
      symbol: 'ETH',
      network: 'Ethereum (ERC-20 / EVM)',
      address: '0x1920Ed0CB04A810A042414299045296122af4d8F',
      color: Color(0xFF627EEA),
    ),
    _DonationWallet(
      name: 'Monero',
      symbol: 'XMR',
      network: 'Monero Mainnet',
      address:
          '85aufVs1qm9Lq9xnvJDByxYoNT7Kin9TN4xmE66A58aMPPfmeKD9cAxSECwnYnHgk25jGCnBrdEDYBjBcJxgnzrkMb29HSc',
      color: Color(0xFFFF6600),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.supportAppBar)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 60),
        children: [
          FintechCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: theme.colorScheme.outline, width: 0.8),
                      ),
                      child: Icon(
                        Icons.favorite_outline_rounded,
                        color: AppColors.accentFor(context),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        l10n.supportThankYouTitle,
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  l10n.supportDescription,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.textTheme.bodySmall?.color,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ..._wallets.map(
            (w) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _WalletCard(wallet: w),
            ),
          ),
        ],
      ),
    );
  }
}

class _WalletCard extends StatelessWidget {
  final _DonationWallet wallet;

  const _WalletCard({required this.wallet});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return FintechCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: wallet.color.withValues(alpha: 0.16),
                child: Text(
                  wallet.symbol,
                  style: TextStyle(
                    color: wallet.color,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${wallet.name} (${wallet.symbol})', style: theme.textTheme.titleMedium),
                    Text(wallet.network, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: theme.colorScheme.outline),
            ),
            child: SelectableText(
              wallet.address,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: wallet.address));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(context.l10n.supportAddressCopiedClipboard(wallet.symbol)),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: Text(l10n.commonCopy),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _showQrDialog(context, wallet),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: Text(l10n.supportQrCode),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showQrDialog(BuildContext context, _DonationWallet w) {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        final l10n = ctx.l10n;
        return AlertDialog(
          title: Text('${w.name} (${w.symbol})'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: QrImageView(
                  data: w.address,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                w.network,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: w.address));
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.supportAddressCopied(w.symbol))),
                  );
                }
              },
              child: Text(l10n.commonCopy),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.commonClose),
            ),
          ],
        );
      },
    );
  }
}
