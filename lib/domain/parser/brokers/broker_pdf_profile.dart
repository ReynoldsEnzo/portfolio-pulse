import '../broker_pdf_importer.dart';

/// Pluggable broker-specific PDF statement extractor.
///
/// Profiles are evaluated in priority order by [BrokerPdfImporter] before
/// falling back to the generic heuristic parser. Implementations must be
/// stateless, pure-Dart, and ReDoS-safe.
abstract class BrokerPdfProfile {
  /// Stable snake_case identifier (e.g. `trade_republic`, `interactive_brokers`).
  String get id;

  /// Human-readable broker name assigned to [ParsedBrokerTransaction.brokerName].
  String get displayName;

  /// Returns `true` when [text] (already space-normalized) is a statement from
  /// this broker. Must be specific enough to avoid false positives when another
  /// broker's statement merely trades this institution's stock (e.g. ING Groep).
  bool matches(String text);

  /// Extracts one or more transactions from [text]. Returning an empty list
  /// signals [BrokerPdfImporter] to fall back to the generic heuristic parser.
  List<ParsedBrokerTransaction> parse(String text);
}
