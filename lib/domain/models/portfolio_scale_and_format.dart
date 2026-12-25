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

/// Thrown when converting between XML and Protobuf would discard format-specific
/// desktop-only metadata unless the caller explicitly confirms the lossy conversion.
class LossyFormatConversionException implements Exception {
  final PortfolioFileFormat fromFormat;
  final PortfolioFileFormat targetFormat;
  final List<String> lostFields;

  const LossyFormatConversionException({
    required this.fromFormat,
    required this.targetFormat,
    required this.lostFields,
  });

  @override
  String toString() =>
      'Converting ${fromFormat.name} to ${targetFormat.name} would discard '
      'format-specific desktop metadata: ${lostFields.join(', ')}.';
}

/// In-memory FIFO lot carried across an internal portfolio transfer when viewing
/// a single-portfolio filtered envelope (never serialized to XML or Protobuf).
class TransferredFifoLot {
  final double shares;
  final double costBasisBase;

  const TransferredFifoLot({
    required this.shares,
    required this.costBasisBase,
  });
}

