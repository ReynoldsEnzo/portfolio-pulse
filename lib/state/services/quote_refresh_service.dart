import 'dart:async' show unawaited;
import '../../core/preferences/app_preferences.dart';
import '../../data/quotes/quote_service.dart';
import '../../data/storage/portfolio_storage.dart';
import '../providers/portfolio_controller.dart';

/// Dedicated service coordinating live quote/FX updates, local cache persistence,
/// optional `.portfolio` write-back, and session state synchronization.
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
        epoch == _controller.portfolioEpoch && _controller.currentState.activeEntry?.id == entryId;

    try {
      final summary = await quotes.updateAllQuotes(client);
      if (summary.updatedFxPairs > 0) {
        await storage.saveFxRatesCache(client);
      }
      if (summary.updatedSecurities > 0) {
        await storage.saveQuotesCache(
          client,
          securityUuids: summary.updatedSecurityUuids,
        );
      }
      if (!isSameTarget()) return summary;

      if (summary.updatedSecurities > 0 || summary.updatedFxPairs > 0) {
        final persistToFile =
            summary.updatedSecurities > 0 && await shouldPersistQuotesToFile();
        if (persistToFile) {
          await _controller.persistMutation(includeCachedQuotes: true);
        } else {
          _controller.updateState((s) => s.copyWith(revision: s.revision + 1));
          if (_controller.currentState.activeEntry != null) {
            unawaited(_controller.refreshHomeWidgetNow());
          }
        }
      }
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
