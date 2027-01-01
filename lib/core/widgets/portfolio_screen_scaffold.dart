import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../state/portfolio_providers.dart';
import '../l10n/l10n_ext.dart';

/// Unified fallback scaffold for portfolio-dependent screens whenever the active
/// portfolio is loading, locked, errored, or its derived analytics are still
/// computing.
///
/// Guarantees every pushed screen always renders an [AppBar] (preventing
/// navigation deadlocks without a back button) and handles loading / computing /
/// locked / error / empty states identically across the entire app.
class PortfolioScreenGuard extends ConsumerWidget {
  final String title;
  final bool isComputing;
  final String? emptyMessage;

  const PortfolioScreenGuard({
    super.key,
    required this.title,
    this.isComputing = false,
    this.emptyMessage,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pState = ref.watch(portfolioProvider);
    final analyticsComputing = ref.watch(isComputingAnalyticsProvider);
    final l10n = context.l10n;

    final showSpinner = pState.isLoading ||
        (pState.client != null && (isComputing || analyticsComputing));

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: showSpinner
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  pState.errorMessage ?? emptyMessage ?? l10n.noData,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
    );
  }
}
