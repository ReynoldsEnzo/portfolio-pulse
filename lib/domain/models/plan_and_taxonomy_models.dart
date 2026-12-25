import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import 'portfolio_scale_and_format.dart';

const _uuid = Uuid();

class InvestmentPlan {
  /// Stable in-memory identity token used to preserve XStream references
  /// across list deletions/reordering (never serialized to XML or Protobuf).
  String internalId;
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
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  InvestmentPlan({
    String? internalId,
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
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : internalId = internalId ?? _uuid.v4(),
        transactionUuids = transactionUuids ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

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
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  ClassificationAssignment({
    required this.vehicleType,
    required this.vehicleUuid,
    this.weight = PpScale.weightFactor,
    this.rank = 0,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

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
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Classification({
    String? id,
    required this.name,
    this.colorHex,
    this.weight = 0,
    this.rank = 0,
    this.note,
    List<Classification>? children,
    List<ClassificationAssignment>? assignments,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : id = id ?? _uuid.v4(),
        children = children ?? [],
        assignments = assignments ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];

  double get targetWeightRatio => weight / PpScale.weightFactor;
}

class Taxonomy {
  final String id;
  String name;
  String? source;
  final List<String> dimensions;
  Classification root;
  final List<String> preservedChildrenXml;
  final List<Uint8List> preservedProtobufFields;

  Taxonomy({
    String? id,
    required this.name,
    this.source,
    List<String>? dimensions,
    required this.root,
    List<String>? preservedChildrenXml,
    List<Uint8List>? preservedProtobufFields,
  })  : id = id ?? _uuid.v4(),
        dimensions = dimensions ?? [],
        preservedChildrenXml = preservedChildrenXml ?? [],
        preservedProtobufFields = preservedProtobufFields ?? [];
}
