import '../../core/l10n/generated/app_localizations.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../domain/engine/portfolio_analytics.dart';
import '../../domain/models/portfolio_models.dart';

enum TransactionFilterKind { all, trades, dividends, cash }

class _IndexedTx {
  final UnifiedTransaction tx;
  final String titleLower;
  final String? noteLower;
  final String typeKeyLower;
  final String localizedTypeLower;
  final bool isTrade;
  final bool isDividendOrInterest;
  final bool isCashFlow;
  String? _amountFixed2;

  _IndexedTx({
    required this.tx,
    required this.titleLower,
    required this.noteLower,
    required this.typeKeyLower,
    required this.localizedTypeLower,
    required this.isTrade,
    required this.isDividendOrInterest,
    required this.isCashFlow,
  });

  String get amountFixed2 => _amountFixed2 ??= tx.amountNative.toStringAsFixed(2);
}

/// Pre-lowercased, allocation-free search & filter index over a list of
/// [UnifiedTransaction] items. Rebuilt once when the underlying transaction
/// snapshot or locale changes, eliminating tens of thousands of per-keystroke
/// `.toLowerCase()` and `.toStringAsFixed(2)` allocations on 10,000+ tx lists.
class TransactionSearchIndex {
  final List<UnifiedTransaction> source;
  final String localeKey;
  final List<_IndexedTx> _entries;

  TransactionSearchIndex(
    this.source, {
    required AppLocalizations l10n,
  })  : localeKey = l10n.localeName,
        _entries = _buildEntries(source, l10n);

  static List<_IndexedTx> _buildEntries(
    List<UnifiedTransaction> source,
    AppLocalizations l10n,
  ) {
    // Cache lowercased localized & key labels per typeLabelKey (at most ~15 unique keys)
    final keyLowerCache = <String, String>{};
    final locLowerCache = <String, String>{};

    return List<_IndexedTx>.generate(source.length, (i) {
      final tx = source[i];
      final key = tx.typeLabelKey;
      final keyLower = keyLowerCache.putIfAbsent(key, () => key.toLowerCase());
      final locLower = locLowerCache.putIfAbsent(
        key,
        () => localizedTxTypeLabel(l10n, key).toLowerCase(),
      );
      final isDividendOrInterest =
          key == 'DIVIDENDS' || key == 'INTEREST' || key == 'INTEREST_CHARGE';
      final isCashFlow = key == 'DEPOSIT' ||
          key == 'REMOVAL' ||
          key == 'TRANSFER_IN' ||
          key == 'TRANSFER_OUT' ||
          key == 'FEES' ||
          key == 'FEES_REFUND' ||
          key == 'TAXES' ||
          key == 'TAX_REFUND';
      return _IndexedTx(
        tx: tx,
        titleLower: tx.title.toLowerCase(),
        noteLower: tx.note?.toLowerCase(),
        typeKeyLower: keyLower,
        localizedTypeLower: locLower,
        isTrade: tx.portfolioTx != null,
        isDividendOrInterest: isDividendOrInterest,
        isCashFlow: isCashFlow,
      );
    }, growable: false);
  }

  static bool _containsDigit(String s) {
    for (int i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x30 && c <= 0x39) return true;
    }
    return false;
  }

  /// Filters all transactions by [filter] and optional case-insensitive [query].
  List<UnifiedTransaction> filter({
    required TransactionFilterKind filter,
    String query = '',
  }) {
    final q = query.trim().toLowerCase();
    if (filter == TransactionFilterKind.all && q.isEmpty) {
      return source;
    }
    final result = <UnifiedTransaction>[];
    for (int i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      final matchesFilter = switch (filter) {
        TransactionFilterKind.all => true,
        TransactionFilterKind.trades => e.isTrade,
        TransactionFilterKind.dividends => e.isDividendOrInterest,
        TransactionFilterKind.cash => e.isCashFlow,
      };
      if (!matchesFilter) continue;
      if (q.isEmpty ||
          e.titleLower.contains(q) ||
          (e.noteLower != null && e.noteLower!.contains(q)) ||
          e.typeKeyLower.contains(q) ||
          e.localizedTypeLower.contains(q)) {
        result.add(e.tx);
      }
    }
    return result;
  }

  /// Fast bounded global search returning at most [limit] matching transactions.
  /// Skips numeric `toStringAsFixed(2)` formatting completely on non-numeric queries.
  List<UnifiedTransaction> searchGlobal({
    required String query,
    required bool discreet,
    int limit = 6,
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty || limit <= 0) return const [];
    final checkAmount = !discreet && _containsDigit(q);
    final result = <UnifiedTransaction>[];
    for (int i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.titleLower.contains(q) ||
          (e.noteLower != null && e.noteLower!.contains(q)) ||
          (checkAmount && e.amountFixed2.contains(q))) {
        result.add(e.tx);
        if (result.length >= limit) break;
      }
    }
    return result;
  }
}

class _IndexedSec {
  final Security security;
  final String nameLower;
  final String? isinLower;
  final String? tickerLower;

  _IndexedSec({
    required this.security,
    required this.nameLower,
    required this.isinLower,
    required this.tickerLower,
  });
}

/// Pre-lowercased index over [Security] metadata for instant global search.
class SecuritySearchIndex {
  final List<Security> source;
  final List<_IndexedSec> _entries;

  SecuritySearchIndex(this.source)
      : _entries = List<_IndexedSec>.generate(source.length, (i) {
          final s = source[i];
          return _IndexedSec(
            security: s,
            nameLower: s.name.toLowerCase(),
            isinLower: s.isin?.toLowerCase(),
            tickerLower: s.tickerSymbol?.toLowerCase(),
          );
        }, growable: false);

  List<Security> search(String query, {int limit = 8, int emptyLimit = 6}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return source.length <= emptyLimit ? source : source.sublist(0, emptyLimit);
    }
    final result = <Security>[];
    for (int i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.nameLower.contains(q) ||
          (e.isinLower != null && e.isinLower!.contains(q)) ||
          (e.tickerLower != null && e.tickerLower!.contains(q))) {
        result.add(e.security);
        if (result.length >= limit) break;
      }
    }
    return result;
  }
}
