import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Portfolio Performance integer scaling factors.
/// Amounts are stored in 10^2 (cents), shares & prices in 10^8.
class PpScale {
  static const int amountFactor = 100;
  static const int shareFactor = 100000000;
  static const int priceFactor = 100000000;
  static const int weightFactor = 10000; // 100.00% = 10000

  static double amountToDouble(int raw) => raw / amountFactor;
  static int doubleToAmount(double v) => (v * amountFactor).round();

  static double sharesToDouble(int raw) => raw / shareFactor;
  static int doubleToShares(double v) => (v * shareFactor).round();

  static double priceToDouble(int raw) => raw / priceFactor;
  static int doubleToPrice(double v) => (v * priceFactor).round();
}

enum PortfolioFileFormat {
  xml,
  zip,
  protobuf,
  encryptedXml,
  encryptedProtobuf,
}

extension PortfolioFileFormatExt on PortfolioFileFormat {
  bool get isEncrypted =>
      this == PortfolioFileFormat.encryptedXml ||
      this == PortfolioFileFormat.encryptedProtobuf;

  bool get isProtobuf =>
      this == PortfolioFileFormat.protobuf ||
      this == PortfolioFileFormat.encryptedProtobuf;
}

/// Root document corresponding to `<client>` in Portfolio Performance XML.
class PortfolioClient {
  int version;
  String baseCurrency;
  final List<Security> securities;
  final List<Watchlist> watchlists;
  final List<Account> accounts;
  final List<Portfolio> portfolios;
  final List<InvestmentPlan> plans;
  final List<Taxonomy> taxonomies;
  final Map<String, String> properties;
  final Map<String, Map<DateTime, double>> exchangeRates; // "USD/EUR" -> date -> rate

  /// Preserved raw XML snippets for desktop-only sections (dashboards, settings, etc.)
  /// to guarantee lossless round-trip compatibility with Portfolio Performance Desktop.
  final Map<String, String> preservedSections;

  PortfolioClient({
    this.version = 66,
    this.baseCurrency = 'EUR',
    List<Security>? securities,
    List<Watchlist>? watchlists,
    List<Account>? accounts,
    List<Portfolio>? portfolios,
    List<InvestmentPlan>? plans,
    List<Taxonomy>? taxonomies,
    Map<String, String>? properties,
    Map<String, Map<DateTime, double>>? exchangeRates,
    Map<String, String>? preservedSections,
  })  : securities = securities ?? [],
        watchlists = watchlists ?? [],
        accounts = accounts ?? [],
        portfolios = portfolios ?? [],
        plans = plans ?? [],
        taxonomies = taxonomies ?? [],
        properties = properties ?? {},
        exchangeRates = exchangeRates ?? {},
        preservedSections = preservedSections ?? {};

  Security? findSecurityByUuid(String? uuid) {
    if (uuid == null) return null;
    for (final s in securities) {
      if (s.uuid == uuid) return s;
    }
    return null;
  }

  Account? findAccountByUuid(String? uuid) {
    if (uuid == null) return null;
    for (final a in accounts) {
      if (a.uuid == uuid) return a;
    }
    return null;
  }

  Portfolio? findPortfolioByUuid(String? uuid) {
    if (uuid == null) return null;
    for (final p in portfolios) {
      if (p.uuid == uuid) return p;
    }
    return null;
  }

  /// Convert [amount] from [fromCurrency] to [toCurrency] on [date].
  double convertCurrency(double amount, String fromCurrency, String toCurrency, DateTime date) {
    if (fromCurrency.isEmpty ||
        toCurrency.isEmpty ||
        fromCurrency.toUpperCase() == toCurrency.toUpperCase()) {
      return amount;
    }
    final rate = getExchangeRate(fromCurrency, toCurrency, date);
    return amount * rate;
  }

  double getExchangeRate(String fromCurrency, String toCurrency, DateTime date) {
    final from = fromCurrency.toUpperCase();
    final to = toCurrency.toUpperCase();
    if (from == to) return 1.0;

    final directKey = '$from/$to';
    final direct = _lookupRate(exchangeRates[directKey], date);
    if (direct != null && direct > 0) return direct;

    final inverseKey = '$to/$from';
    final inverse = _lookupRate(exchangeRates[inverseKey], date);
    if (inverse != null && inverse > 0) return 1.0 / inverse;

    // Fallback reasonable static approximations if offline and no rate series stored
    const eurPerUnit = <String, double>{
      'EUR': 1.0,
      'USD': 0.92,
      'GBP': 1.18,
      'CHF': 1.06,
      'JPY': 0.0061,
      'CAD': 0.65,
      'AUD': 0.59,
      'SEK': 0.087,
      'NOK': 0.085,
      'DKK': 0.134,
    };
    final fromEur = eurPerUnit[from];
    final toEur = eurPerUnit[to];
    if (fromEur != null && toEur != null) {
      return fromEur / toEur;
    }
    return 1.0;
  }

  double? _lookupRate(Map<DateTime, double>? series, DateTime date) {
    if (series == null || series.isEmpty) return null;
    final target = DateTime(date.year, date.month, date.day);
    if (series.containsKey(target)) return series[target];

    DateTime? bestDate;
    double? bestRate;
    DateTime? earliestDate;
    double? earliestRate;

    for (final entry in series.entries) {
      final d = entry.key;
      if (earliestDate == null || d.isBefore(earliestDate)) {
        earliestDate = d;
        earliestRate = entry.value;
      }
      if (!d.isAfter(target)) {
        if (bestDate == null || d.isAfter(bestDate)) {
          bestDate = d;
          bestRate = entry.value;
        }
      }
    }
    return bestRate ?? earliestRate;
  }
}

class SecurityPrice {
  final DateTime date;
  final int valueRaw; // scaled by 10^8

  SecurityPrice({required this.date, required this.valueRaw});

  factory SecurityPrice.fromDouble({required DateTime date, required double price}) {
    return SecurityPrice(
      date: DateTime(date.year, date.month, date.day),
      valueRaw: PpScale.doubleToPrice(price),
    );
  }

  double get value => PpScale.priceToDouble(valueRaw);
}

class LatestSecurityPrice {
  final DateTime date;
  final int valueRaw;
  final int highRaw;
  final int lowRaw;
  final int volume;

  LatestSecurityPrice({
    required this.date,
    required this.valueRaw,
    this.highRaw = -1,
    this.lowRaw = -1,
    this.volume = -1,
  });

  double get value => PpScale.priceToDouble(valueRaw);
}

class Security {
  final String uuid;
  String? onlineId;
  String name;
  String currencyCode;
  String? isin;
  String? wkn;
  String? tickerSymbol;
  String? note;
  String? feed; // e.g., YAHOO, COINGECKO, MANUAL
  String? feedUrl;
  String? latestFeed;
  String? latestFeedUrl;
  bool isRetired;
  final List<SecurityPrice> prices;
  LatestSecurityPrice? latest;
  DateTime? updatedAt;
  final List<String> preservedChildrenXml;

  Security({
    String? uuid,
    this.onlineId,
    required this.name,
    this.currencyCode = 'EUR',
    this.isin,
    this.wkn,
    this.tickerSymbol,
    this.note,
    this.feed = 'YAHOO',
    this.feedUrl,
    this.latestFeed,
    this.latestFeedUrl,
    this.isRetired = false,
    List<SecurityPrice>? prices,
    this.latest,
    this.updatedAt,
    List<String>? preservedChildrenXml,
  })  : uuid = uuid ?? _uuid.v4(),
        prices = prices ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [];

  /// Returns the quote price on or immediately before [date].
  double getPriceOn(DateTime date) {
    final target = DateTime(date.year, date.month, date.day);

    // Check latest price if it is closer or exact
    SecurityPrice? best;
    for (final p in prices) {
      if (!p.date.isAfter(target)) {
        if (best == null || p.date.isAfter(best.date)) {
          best = p;
        }
      }
    }

    if (latest != null) {
      final latestDate = DateTime(latest!.date.year, latest!.date.month, latest!.date.day);
      if (!latestDate.isAfter(target)) {
        if (best == null || !latestDate.isBefore(best.date)) {
          return latest!.value;
        }
      }
    }

    if (best != null) return best.value;
    if (prices.isNotEmpty) return prices.first.value;
    if (latest != null) return latest!.value;
    return 0.0;
  }

  double get latestPrice {
    if (latest != null) {
      if (prices.isEmpty) return latest!.value;
      final lastHist = prices.last;
      if (!latest!.date.isBefore(lastHist.date)) return latest!.value;
      return lastHist.value;
    }
    if (prices.isNotEmpty) return prices.last.value;
    return 0.0;
  }

  DateTime? get latestPriceDate {
    if (latest != null && (prices.isEmpty || !latest!.date.isBefore(prices.last.date))) {
      return latest!.date;
    }
    return prices.isNotEmpty ? prices.last.date : null;
  }

  /// Adds or replaces a price on the given date, keeping prices sorted ascending.
  void upsertPrice(DateTime date, double price) {
    final day = DateTime(date.year, date.month, date.day);
    final newPrice = SecurityPrice.fromDouble(date: day, price: price);
    final idx = prices.indexWhere(
      (p) => p.date.year == day.year && p.date.month == day.month && p.date.day == day.day,
    );
    if (idx >= 0) {
      prices[idx] = newPrice;
    } else {
      prices.add(newPrice);
      prices.sort((a, b) => a.date.compareTo(b.date));
    }
    if (latest == null || !day.isBefore(latest!.date)) {
      latest = LatestSecurityPrice(date: day, valueRaw: newPrice.valueRaw);
    }
    updatedAt = DateTime.now();
  }
}

class Watchlist {
  String name;
  final List<String> securityUuids;

  Watchlist({required this.name, List<String>? securityUuids})
      : securityUuids = securityUuids ?? [];
}

enum TransactionUnitType {
  grossValue,
  tax,
  fee,
}

class TransactionUnit {
  final TransactionUnitType type;
  final String currencyCode;
  final int amountRaw; // 10^2
  final String? forexCurrencyCode;
  final int? forexAmountRaw; // 10^2
  final double? exchangeRate;

  TransactionUnit({
    required this.type,
    required this.currencyCode,
    required this.amountRaw,
    this.forexCurrencyCode,
    this.forexAmountRaw,
    this.exchangeRate,
  });

  double get amount => PpScale.amountToDouble(amountRaw);
  double? get forexAmount =>
      forexAmountRaw == null ? null : PpScale.amountToDouble(forexAmountRaw!);

  String get xmlType {
    switch (type) {
      case TransactionUnitType.grossValue:
        return 'GROSS_VALUE';
      case TransactionUnitType.tax:
        return 'TAX';
      case TransactionUnitType.fee:
        return 'FEE';
    }
  }

  static TransactionUnitType fromXmlType(String raw) {
    switch (raw.toUpperCase()) {
      case 'GROSS_VALUE':
        return TransactionUnitType.grossValue;
      case 'TAX':
        return TransactionUnitType.tax;
      case 'FEE':
      default:
        return TransactionUnitType.fee;
    }
  }
}

enum AccountTransactionType {
  deposit,
  removal,
  interest,
  interestCharge,
  dividends,
  fees,
  feesRefund,
  taxes,
  taxRefund,
  buy,
  sell,
  transferIn,
  transferOut,
}

extension AccountTransactionTypeExt on AccountTransactionType {
  String get xmlName {
    switch (this) {
      case AccountTransactionType.deposit:
        return 'DEPOSIT';
      case AccountTransactionType.removal:
        return 'REMOVAL';
      case AccountTransactionType.interest:
        return 'INTEREST';
      case AccountTransactionType.interestCharge:
        return 'INTEREST_CHARGE';
      case AccountTransactionType.dividends:
        return 'DIVIDENDS';
      case AccountTransactionType.fees:
        return 'FEES';
      case AccountTransactionType.feesRefund:
        return 'FEES_REFUND';
      case AccountTransactionType.taxes:
        return 'TAXES';
      case AccountTransactionType.taxRefund:
        return 'TAX_REFUND';
      case AccountTransactionType.buy:
        return 'BUY';
      case AccountTransactionType.sell:
        return 'SELL';
      case AccountTransactionType.transferIn:
        return 'TRANSFER_IN';
      case AccountTransactionType.transferOut:
        return 'TRANSFER_OUT';
    }
  }

  bool get isCredit {
    switch (this) {
      case AccountTransactionType.deposit:
      case AccountTransactionType.interest:
      case AccountTransactionType.dividends:
      case AccountTransactionType.feesRefund:
      case AccountTransactionType.taxRefund:
      case AccountTransactionType.sell:
      case AccountTransactionType.transferIn:
        return true;
      case AccountTransactionType.removal:
      case AccountTransactionType.interestCharge:
      case AccountTransactionType.fees:
      case AccountTransactionType.taxes:
      case AccountTransactionType.buy:
      case AccountTransactionType.transferOut:
        return false;
    }
  }

  static AccountTransactionType fromXml(String raw) {
    for (final v in AccountTransactionType.values) {
      if (v.xmlName == raw.toUpperCase()) return v;
    }
    return AccountTransactionType.deposit;
  }
}

enum PortfolioTransactionType {
  buy,
  sell,
  deliveryInbound,
  deliveryOutbound,
  transferIn,
  transferOut,
}

extension PortfolioTransactionTypeExt on PortfolioTransactionType {
  String get xmlName {
    switch (this) {
      case PortfolioTransactionType.buy:
        return 'BUY';
      case PortfolioTransactionType.sell:
        return 'SELL';
      case PortfolioTransactionType.deliveryInbound:
        return 'DELIVERY_INBOUND';
      case PortfolioTransactionType.deliveryOutbound:
        return 'DELIVERY_OUTBOUND';
      case PortfolioTransactionType.transferIn:
        return 'TRANSFER_IN';
      case PortfolioTransactionType.transferOut:
        return 'TRANSFER_OUT';
    }
  }

  bool get isPurchaseOrInbound {
    return this == PortfolioTransactionType.buy ||
        this == PortfolioTransactionType.deliveryInbound ||
        this == PortfolioTransactionType.transferIn;
  }

  static PortfolioTransactionType fromXml(String raw) {
    for (final v in PortfolioTransactionType.values) {
      if (v.xmlName == raw.toUpperCase()) return v;
    }
    return PortfolioTransactionType.buy;
  }
}

enum CrossEntryType {
  buySell,
  accountTransfer,
  portfolioTransfer,
}

/// Links two paired transactions (e.g., Portfolio BUY <-> Account BUY, or Transfer Out <-> Transfer In).
class CrossEntryRef {
  final CrossEntryType type;
  final String? portfolioUuid;
  final String? portfolioTransactionUuid;
  final String? accountUuid;
  final String? accountTransactionUuid;
  final String? accountFromUuid;
  final String? accountFromTxUuid;
  final String? accountToUuid;
  final String? accountToTxUuid;
  final String? portfolioFromUuid;
  final String? portfolioFromTxUuid;
  final String? portfolioToUuid;
  final String? portfolioToTxUuid;

  CrossEntryRef({
    required this.type,
    this.portfolioUuid,
    this.portfolioTransactionUuid,
    this.accountUuid,
    this.accountTransactionUuid,
    this.accountFromUuid,
    this.accountFromTxUuid,
    this.accountToUuid,
    this.accountToTxUuid,
    this.portfolioFromUuid,
    this.portfolioFromTxUuid,
    this.portfolioToUuid,
    this.portfolioToTxUuid,
  });
}

class AccountTransaction {
  final String uuid;
  DateTime date;
  String currencyCode;
  int amountRaw; // 10^2
  int sharesRaw; // 10^8 (optional, used e.g. on dividends)
  AccountTransactionType type;
  String? securityUuid;
  String? note;
  String? source;
  final List<TransactionUnit> units;
  CrossEntryRef? crossEntry;
  DateTime? updatedAt;

  AccountTransaction({
    String? uuid,
    required this.date,
    required this.currencyCode,
    required this.amountRaw,
    this.sharesRaw = 0,
    required this.type,
    this.securityUuid,
    this.note,
    this.source,
    List<TransactionUnit>? units,
    this.crossEntry,
    this.updatedAt,
  })  : uuid = uuid ?? _uuid.v4(),
        units = units ?? [];

  double get amount => PpScale.amountToDouble(amountRaw);
  double get shares => PpScale.sharesToDouble(sharesRaw);

  double get fees => units
      .where((u) => u.type == TransactionUnitType.fee)
      .fold(0.0, (sum, u) => sum + u.amount);

  double get taxes => units
      .where((u) => u.type == TransactionUnitType.tax)
      .fold(0.0, (sum, u) => sum + u.amount);
}

class Account {
  final String uuid;
  String name;
  String currencyCode;
  bool isRetired;
  String? note;
  DateTime? updatedAt;
  final List<AccountTransaction> transactions;

  Account({
    String? uuid,
    required this.name,
    this.currencyCode = 'EUR',
    this.isRetired = false,
    this.note,
    this.updatedAt,
    List<AccountTransaction>? transactions,
  })  : uuid = uuid ?? _uuid.v4(),
        transactions = transactions ?? [];

  double balanceOn(DateTime date) {
    final endOfDay = DateTime(date.year, date.month, date.day, 23, 59, 59);
    int totalRaw = 0;
    for (final tx in transactions) {
      if (!tx.date.isAfter(endOfDay)) {
        totalRaw += tx.type.isCredit ? tx.amountRaw : -tx.amountRaw;
      }
    }
    return PpScale.amountToDouble(totalRaw);
  }
}

class PortfolioTransaction {
  final String uuid;
  DateTime date;
  String currencyCode;
  int amountRaw; // 10^2 (gross + fees + taxes for BUY, gross - fees - taxes for SELL)
  int sharesRaw; // 10^8
  PortfolioTransactionType type;
  String securityUuid;
  String? note;
  String? source;
  final List<TransactionUnit> units;
  CrossEntryRef? crossEntry;
  DateTime? updatedAt;

  PortfolioTransaction({
    String? uuid,
    required this.date,
    required this.currencyCode,
    required this.amountRaw,
    required this.sharesRaw,
    required this.type,
    required this.securityUuid,
    this.note,
    this.source,
    List<TransactionUnit>? units,
    this.crossEntry,
    this.updatedAt,
  })  : uuid = uuid ?? _uuid.v4(),
        units = units ?? [];

  double get amount => PpScale.amountToDouble(amountRaw);
  double get shares => PpScale.sharesToDouble(sharesRaw);

  double get fees => units
      .where((u) => u.type == TransactionUnitType.fee)
      .fold(0.0, (sum, u) => sum + u.amount);

  double get taxes => units
      .where((u) => u.type == TransactionUnitType.tax)
      .fold(0.0, (sum, u) => sum + u.amount);

  /// Net amount excluding fees and taxes.
  double get grossValue {
    if (type.isPurchaseOrInbound) {
      return (amount - fees - taxes).clamp(0.0, double.infinity);
    } else {
      return amount + fees + taxes;
    }
  }
}

class Portfolio {
  final String uuid;
  String name;
  String? referenceAccountUuid;
  bool isRetired;
  String? note;
  DateTime? updatedAt;
  final List<PortfolioTransaction> transactions;

  Portfolio({
    String? uuid,
    required this.name,
    this.referenceAccountUuid,
    this.isRetired = false,
    this.note,
    this.updatedAt,
    List<PortfolioTransaction>? transactions,
  })  : uuid = uuid ?? _uuid.v4(),
        transactions = transactions ?? [];
}

class InvestmentPlan {
  String name;
  String? note;
  String? securityUuid;
  String? portfolioUuid;
  String? accountUuid;
  bool autoGenerate;
  DateTime startDate;
  int intervalMonths;
  int amountRaw; // 10^2
  int feesRaw; // 10^2
  int taxesRaw; // 10^2
  final List<String> transactionUuids;

  InvestmentPlan({
    required this.name,
    this.note,
    this.securityUuid,
    this.portfolioUuid,
    this.accountUuid,
    this.autoGenerate = false,
    required this.startDate,
    this.intervalMonths = 1,
    required this.amountRaw,
    this.feesRaw = 0,
    this.taxesRaw = 0,
    List<String>? transactionUuids,
  }) : transactionUuids = transactionUuids ?? [];

  double get amount => PpScale.amountToDouble(amountRaw);
  double get fees => PpScale.amountToDouble(feesRaw);
  double get taxes => PpScale.amountToDouble(taxesRaw);
}

enum InvestmentVehicleType {
  security,
  account,
}

class ClassificationAssignment {
  final InvestmentVehicleType vehicleType;
  final String vehicleUuid;
  int weight; // out of 10000
  int rank;

  ClassificationAssignment({
    required this.vehicleType,
    required this.vehicleUuid,
    this.weight = PpScale.weightFactor,
    this.rank = 0,
  });

  double get weightRatio => weight / PpScale.weightFactor;
}

class Classification {
  final String id;
  String name;
  String? colorHex; // e.g., "#6366F1"
  int weight; // target weight out of 10000
  int rank;
  String? note;
  final List<Classification> children;
  final List<ClassificationAssignment> assignments;

  Classification({
    String? id,
    required this.name,
    this.colorHex,
    this.weight = 0,
    this.rank = 0,
    this.note,
    List<Classification>? children,
    List<ClassificationAssignment>? assignments,
  })  : id = id ?? _uuid.v4(),
        children = children ?? [],
        assignments = assignments ?? [];

  double get targetWeightRatio => weight / PpScale.weightFactor;
}

class Taxonomy {
  final String id;
  String name;
  String? source;
  final List<String> dimensions;
  Classification root;

  Taxonomy({
    String? id,
    required this.name,
    this.source,
    List<String>? dimensions,
    required this.root,
  })  : id = id ?? _uuid.v4(),
        dimensions = dimensions ?? [];
}
