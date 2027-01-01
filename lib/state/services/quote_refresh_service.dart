import 'dart:async' show unawaited;
import '../../core/preferences/app_preferences.dart';
import '../../data/quotes/quote_service.dart';
import '../../data/storage/portfolio_storage.dart';
import '../providers/portfolio_controller.dart';

/// Dedicated service coordinating live quote/FX updates, local cache persistence,
/// optional `.portfolio` write-back, and session state synchronization through
/// [PortfolioController]'s single-writer actor queue.
class QuoteRefreshService {
  final PortfolioController _controller;
  final LiveQuoteService quotes;
  final PortfolioStorageRepository storage;
  final AppPreferencesStore preferences;

  QuoteRefreshService(
    this._controller, {
    required this.quotes,
    PortfolioStorageRepository? storage,
    AppPreferencesStore? preferences,
  })  : storage = storage ?? _controller.storage,
        preferences = preferences ?? _controller.preferences;

  Future<bool> shouldPersistQuotesToFile() async {
    try {
      return await preferences.getBool(AppPrefKeys.persistQuotesToFile) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<QuoteUpdateSummary?> refreshLiveQuotes() async {
    final state = _controller.currentState;
    final client = state.client;
    final entry = state.activeEntry;
    if (client == null || state.isUpdatingQuotes) return null;
    final epoch = _controller.portfolioEpoch;
    final entryId = entry?.id;
    _controller.updateState((s) => s.copyWith(isUpdatingQuotes: true));

    bool isSameTarget() =>
        epoch == _controller.portfolioEpoch &&
        _controller.currentState.activeEntry?.id == entryId &&
        identical(_controller.currentState.client, client);

    try {
      final summary = await quotes.updateAllQuotes(client);
      if (!isSameTarget()) return summary;

      // Persist caches and optional master `.portfolio` write-back inside the
      // single-writer actor so quote persistence never races with format
      // conversions, snapshot restores, sync downloads, or portfolio switches.
      final persistToFile =
          summary.updatedSecurities > 0 && await shouldPersistQuotesToFile();
      if (!isSameTarget()) return summary;

      await _controller.runActorCommandIfCurrent(
        (ctx) async {
          if (!identical(ctx.client, client)) return;
          if (summary.updatedFxPairs > 0) {
            await storage.saveFxRatesCache(client);
          }
          if (summary.updatedSecurities > 0) {
            await storage.saveQuotesCache(
              client,
              securityUuids: summary.updatedSecurityUuids,
            );
          }
          if (!ctx.isSameSession(epoch, entryId) || !identical(ctx.client, client)) {
            return;
          }

          if (summary.updatedSecurities > 0 || summary.updatedFxPairs > 0) {
            if (persistToFile && ctx.activeEntry != null) {
              await ctx.persistCurrentClient(includeCachedQuotes: true);
            } else {
              ctx.updateState((s) => s.copyWith(revision: s.revision + 1));
              if (ctx.activeEntry != null) {
                unawaited(_controller.refreshHomeWidgetNow(forceImmediate: false));
              }
            }
          }
        },
        expectedEpoch: epoch,
        expectedEntryId: entryId,
        trackAsLocalMutation: persistToFile,
      );
      return summary;
    } catch (e) {
      if (isSameTarget()) {
        _controller.updateState(
          (s) => s.copyWith(isUpdatingQuotes: false, errorMessage: e.toString()),
        );
      }
      return QuoteUpdateSummary(
        updatedSecurities: 0,
        updatedFxPairs: 0,
        errors: [e.toString()],
      );
    } finally {
      if (isSameTarget() && _controller.currentState.isUpdatingQuotes) {
        _controller.updateState((s) => s.copyWith(isUpdatingQuotes: false));
      }
    }
  }
}
