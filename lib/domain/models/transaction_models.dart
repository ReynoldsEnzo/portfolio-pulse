import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import 'portfolio_scale_and_format.dart';

const _uuid = Uuid();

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

  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  TransactionUnit({
    required this.type,
    required this.currencyCode,
    required this.amountRaw,
    this.forexCurrencyCode,
    this.forexAmountRaw,
    this.exchangeRate,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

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
    switch (raw.trim().toUpperCase()) {
      case 'GROSS_VALUE':
        return TransactionUnitType.grossValue;
      case 'TAX':
        return TransactionUnitType.tax;
      case 'FEE':
        return TransactionUnitType.fee;
      default:
        throw FormatException('Unsupported XML transaction unit type: "$raw"');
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
    final upper = raw.trim().toUpperCase();
    for (final v in AccountTransactionType.values) {
      if (v.xmlName == upper) return v;
    }
    throw FormatException('Unsupported XML account transaction type: "$raw"');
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
    final upper = raw.trim().toUpperCase();
    for (final v in PortfolioTransactionType.values) {
      if (v.xmlName == upper) return v;
    }
    throw FormatException('Unsupported XML portfolio transaction type: "$raw"');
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
  final List<String> preservedChildrenXml;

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
    List<String>? preservedChildrenXml,
  }) : preservedChildrenXml = preservedChildrenXml ?? [];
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
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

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
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        units = units ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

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
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Account({
    String? uuid,
    required this.name,
    this.currencyCode = 'EUR',
    this.isRetired = false,
    this.note,
    this.updatedAt,
    List<AccountTransaction>? transactions,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        transactions = transactions ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double balanceOn(DateTime date) {
    final targetKey = date.year * 10000 + date.month * 100 + date.day;
    int totalRaw = 0;
    for (final tx in transactions) {
      final txKey = tx.date.year * 10000 + tx.date.month * 100 + tx.date.day;
      if (txKey <= targetKey) {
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
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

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
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        units = units ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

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
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Portfolio({
    String? uuid,
    required this.name,
    this.referenceAccountUuid,
    this.isRetired = false,
    this.note,
    this.updatedAt,
    List<PortfolioTransaction>? transactions,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : uuid = uuid ?? _uuid.v4(),
        transactions = transactions ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];
}

