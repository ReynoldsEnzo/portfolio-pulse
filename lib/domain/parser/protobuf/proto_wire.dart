part of '../portfolio_protobuf_codec.dart';

class _ProtoWireHelpers {
  static const int _maxEpochDay = 100000000;
  static const int _maxTimestampSeconds = 8640000000000;
  static const int _maxEpochMicros = 8640000000000000000;
  static const int _maxDecimalValueBytes = 512;

  static Uint8List _encodeDecimalValue(double value) {
    if (!value.isFinite) return Uint8List(0);
    if (value == 0.0) {
      final w = _ProtoWriter()
        ..writeVarintField(2, 1)
        ..writeBytesField(3, Uint8List.fromList([0]));
      return w.toBytes();
    }

    var str = value.toString();
    final isNeg = str.startsWith('-');
    if (isNeg) str = str.substring(1);

    int exp = 0;
    final eIdx = str.indexOf(RegExp(r'[eE]'));
    if (eIdx >= 0) {
      exp = int.parse(str.substring(eIdx + 1));
      str = str.substring(0, eIdx);
    }

    String intPart;
    String fracPart;
    final dotIdx = str.indexOf('.');
    if (dotIdx >= 0) {
      intPart = str.substring(0, dotIdx);
      fracPart = str.substring(dotIdx + 1);
    } else {
      intPart = str;
      fracPart = '';
    }

    var rawDigits = '$intPart$fracPart';
    var scale = fracPart.length - exp;

    int start = 0;
    while (start < rawDigits.length - 1 && rawDigits.codeUnitAt(start) == 0x30) {
      start++;
    }
    rawDigits = rawDigits.substring(start);

    if (scale < 0) {
      // client.proto declares `uint32 scale = 1`: keep scale >= 0 by scaling unscaled up.
      rawDigits = '$rawDigits${'0' * (-scale)}';
      scale = 0;
    } else if (scale > 0) {
      var end = rawDigits.length;
      while (scale > 0 && end > 1 && rawDigits.codeUnitAt(end - 1) == 0x30) {
        end--;
        scale--;
      }
      rawDigits = rawDigits.substring(0, end);
    }

    final scaledInt = BigInt.parse(isNeg ? '-$rawDigits' : rawDigits);
    final digits = rawDigits.length;
    final rawBytes = _bigIntToBigEndianSigned(scaledInt);
    final w = _ProtoWriter()
      ..writeVarintField(1, scale)
      ..writeVarintField(2, digits)
      ..writeBytesField(3, rawBytes);
    return w.toBytes();
  }

  static double? _decodeDecimalValue(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int scale = 0;
    Uint8List? rawVal;
    while (!r.isEof) {
      final (field, wire) = r.readTag();
      if (field == 1) {
        scale = r.readVarintField(wire, field);
      } else if (field == 3) {
        final candidate = r.readBytesField(wire, field);
        if (candidate.length > _maxDecimalValueBytes) {
          throw FormatException(
            'PDecimalValue byte length (${candidate.length}) exceeds '
            '$_maxDecimalValueBytes-byte security limit.',
          );
        }
        rawVal = candidate;
      } else {
        r.skipField(wire);
      }
    }
    if (rawVal == null || rawVal.isEmpty) return null;
    final unscaled = _bigEndianSignedToBigInt(rawVal);
    if (unscaled == BigInt.zero) return 0.0;

    // Avoid Dart VM int64 overflow in math.pow(10, scale) for scale >= 19 (Java BigDecimal
    // DECIMAL128 scale=34, scale>=64, etc.) and avoid intermediate double Infinity/Infinity
    // NaN when unscaled > 1e308 by parsing exact decimal scientific notation directly.
    final signedScale = scale.toSigned(32);
    final isNeg = unscaled.isNegative;
    final digits = unscaled.abs().toString();
    final exp = (digits.length - 1) - signedScale;
    if (exp < -325) return 0.0;
    if (exp > 308) return null;

    var end = digits.length;
    while (end > 1 && digits.codeUnitAt(end - 1) == 0x30) {
      end--;
    }
    if (end > 800) end = 800;
    final sig = digits.substring(0, end);
    final mantissa = sig.length == 1 ? sig : '${sig[0]}.${sig.substring(1)}';
    final parsed = double.tryParse('${isNeg ? '-' : ''}${mantissa}e$exp');
    if (parsed == null || !parsed.isFinite) return null;
    return parsed;
  }

  static Uint8List _bigIntToBigEndianSigned(BigInt n) {
    if (n == BigInt.zero) return Uint8List.fromList([0]);
    final mask = BigInt.from(0xFF);
    final out = <int>[];
    if (n.isNegative) {
      // Minimal big-endian two's-complement matching Java BigInteger.toByteArray()
      final minusOne = BigInt.from(-1);
      var v = n;
      while (v != minusOne) {
        out.add((v & mask).toInt());
        v = v >> 8;
      }
      if (out.isEmpty || (out.last & 0x80) == 0) {
        out.add(0xFF);
      }
      return Uint8List.fromList(out.reversed.toList());
    }
    var v = n;
    while (v > BigInt.zero) {
      out.add((v & mask).toInt());
      v = v >> 8;
    }
    if ((out.last & 0x80) != 0) out.add(0);
    return Uint8List.fromList(out.reversed.toList());
  }

  static BigInt _bigEndianSignedToBigInt(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const FormatException('Empty byte array cannot be decoded as signed BigInt.');
    }
    if (bytes.length > _maxDecimalValueBytes) {
      throw FormatException(
        'Signed BigInt byte length (${bytes.length}) exceeds '
        '$_maxDecimalValueBytes-byte security limit.',
      );
    }
    final isNeg = (bytes[0] & 0x80) != 0;
    BigInt result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    if (isNeg) {
      result -= BigInt.one << (bytes.length * 8);
    }
    return result;
  }

  static (int secs, int nanos) _splitUtcMicrosToTimestamp(int totalMicros) {
    var secs = totalMicros ~/ 1000000;
    var remMicros = totalMicros - secs * 1000000;
    if (remMicros < 0) {
      secs -= 1;
      remMicros += 1000000;
    }
    return (secs, remMicros * 1000);
  }

  /// Encodes wall-clock LocalDateTime components as UTC epoch seconds + nanos
  /// (exact match with Portfolio Performance Desktop's `client.proto` PTransaction.date).
  static Uint8List _encodeLocalDateTime(DateTime dt) {
    final totalMicros = DateTime.utc(
      dt.year,
      dt.month,
      dt.day,
      dt.hour,
      dt.minute,
      dt.second,
      dt.millisecond,
      dt.microsecond,
    ).microsecondsSinceEpoch;
    final (secs, nanos) = _splitUtcMicrosToTimestamp(totalMicros);
    final w = _ProtoWriter()..writeVarintField(1, secs);
    if (nanos != 0) w.writeVarintField(2, nanos);
    return w.toBytes();
  }

  /// Encodes a true UTC Instant with sub-second nanos preserved
  /// (used for `updatedAt` and `otherUpdatedAt` in Portfolio Performance `client.proto`).
  static Uint8List _encodeUtcInstant(DateTime dt) {
    final (secs, nanos) = _splitUtcMicrosToTimestamp(dt.toUtc().microsecondsSinceEpoch);
    final w = _ProtoWriter()..writeVarintField(1, secs);
    if (nanos != 0) w.writeVarintField(2, nanos);
    return w.toBytes();
  }

  static (int secs, int nanos) _readTimestampParts(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int secs = 0;
    int nanos = 0;
    while (!r.isEof) {
      final (field, wire) = r.readTag();
      if (field == 1) {
        secs = r.readVarintField(wire, field);
      } else if (field == 2) {
        nanos = r.readVarintField(wire, field);
      } else {
        r.skipField(wire);
      }
    }
    if (secs < -_maxTimestampSeconds || secs > _maxTimestampSeconds) {
      throw FormatException('Protobuf timestamp seconds out of valid range: $secs');
    }
    if (nanos < 0 || nanos >= 1000000000) {
      throw FormatException('Protobuf timestamp nanos out of valid range: $nanos');
    }
    return (secs, nanos);
  }

  static DateTime _timestampPartsToUtcDateTime(int secs, int nanos) {
    final totalMicros = secs * 1000000 + (nanos ~/ 1000);
    if (totalMicros < -_maxEpochMicros || totalMicros > _maxEpochMicros) {
      throw FormatException('Protobuf timestamp out of DateTime range: $secs.$nanos');
    }
    return DateTime.fromMicrosecondsSinceEpoch(totalMicros, isUtc: true);
  }

  /// Decodes UTC epoch seconds/nanos back into wall-clock LocalDateTime components
  /// without applying any local timezone offset shift (prevents -1 day bug west of UTC).
  static DateTime _decodeLocalDateTime(Uint8List bytes) {
    final (secs, nanos) = _readTimestampParts(bytes);
    final utc = _timestampPartsToUtcDateTime(secs, nanos);
    return DateTime(
      utc.year,
      utc.month,
      utc.day,
      utc.hour,
      utc.minute,
      utc.second,
      utc.millisecond,
      utc.microsecond,
    );
  }

  /// Decodes a true UTC Instant with sub-second nanos preserved
  /// (used for `updatedAt` and `otherUpdatedAt` in Portfolio Performance `client.proto`).
  static DateTime _decodeUtcInstant(Uint8List bytes) {
    final (secs, nanos) = _readTimestampParts(bytes);
    return _timestampPartsToUtcDateTime(secs, nanos);
  }

  static int _toEpochDay(DateTime dt) =>
      DateTime.utc(dt.year, dt.month, dt.day).millisecondsSinceEpoch ~/ 86400000;

  static DateTime _fromEpochDay(int epochDay) {
    if (epochDay < -_maxEpochDay || epochDay > _maxEpochDay) {
      throw FormatException('Protobuf epochDay out of valid DateTime range: $epochDay');
    }
    final utc = DateTime.fromMillisecondsSinceEpoch(epochDay * 86400000, isUtc: true);
    return DateTime(utc.year, utc.month, utc.day);
  }
}

class _ProtoWriter {
  final _buf = BytesBuilder(copy: false);

  void writeVarintField(int fieldNumber, int value, {bool omitIfZero = true}) {
    if (omitIfZero && value == 0) return;
    _writeVarint((fieldNumber << 3) | 0);
    _writeVarint(value);
  }

  void writeStringField(int fieldNumber, String value) {
    if (value.isEmpty) return;
    writeBytesField(fieldNumber, Uint8List.fromList(utf8.encode(value)));
  }

  void writeBytesField(int fieldNumber, Uint8List bytes) {
    _writeVarint((fieldNumber << 3) | 2);
    _writeVarint(bytes.length);
    _buf.add(bytes);
  }

  /// Writes a `PHistoricalPrice` message (field 1: epochDay, field 2: close)
  /// directly into the parent buffer with zero intermediate allocations.
  void writeHistoricalPriceField(int fieldNumber, int epochDay, int valueRaw) {
    int payloadLen = 0;
    if (epochDay != 0) payloadLen += 1 + _varintSize(epochDay);
    if (valueRaw != 0) payloadLen += 1 + _varintSize(valueRaw);
    _writeVarint((fieldNumber << 3) | 2);
    _writeVarint(payloadLen);
    if (epochDay != 0) {
      _buf.addByte((1 << 3) | 0);
      _writeVarint(epochDay);
    }
    if (valueRaw != 0) {
      _buf.addByte((2 << 3) | 0);
      _writeVarint(valueRaw);
    }
  }

  static int _varintSize(int value) {
    var v = value;
    int size = 1;
    while ((v & ~0x7F) != 0) {
      size++;
      v = v >>> 7;
    }
    return size;
  }

  /// Appends a verbatim raw Protobuf field (tag + payload) captured on decode.
  void writeRawBytes(Uint8List rawField) {
    _buf.add(rawField);
  }

  void _writeVarint(int value) {
    var v = value;
    while (true) {
      if ((v & ~0x7F) == 0) {
        _buf.addByte(v & 0x7F);
        return;
      }
      _buf.addByte((v & 0x7F) | 0x80);
      v = v >>> 7;
    }
  }

  Uint8List toBytes() => _buf.toBytes();
}

class _ProtoReader {
  static const int wireVarint = 0;
  static const int wireFixed64 = 1;
  static const int wireLengthDelimited = 2;
  static const int wireFixed32 = 5;

  final Uint8List _data;
  int _pos = 0;

  _ProtoReader(this._data);

  bool get isEof => _pos >= _data.length;
  int get position => _pos;

  (int field, int wire) readTag() {
    final tag = readVarint();
    final field = tag >> 3;
    final wire = tag & 0x7;
    if (field <= 0) {
      throw FormatException('Invalid protobuf field number: $field');
    }
    if (wire != wireVarint &&
        wire != wireFixed64 &&
        wire != wireLengthDelimited &&
        wire != wireFixed32) {
      throw FormatException('Unsupported protobuf wire type $wire for field $field');
    }
    return (field, wire);
  }

  void expectWireType(int actualWire, int expectedWire, int fieldNumber) {
    if (actualWire != expectedWire) {
      throw FormatException(
        'Protobuf wire type mismatch for field $fieldNumber: '
        'expected wire type $expectedWire, got $actualWire.',
      );
    }
  }

  int readVarintField(int wire, int fieldNumber) {
    expectWireType(wire, wireVarint, fieldNumber);
    return readVarint();
  }

  Uint8List readBytesField(int wire, int fieldNumber) {
    expectWireType(wire, wireLengthDelimited, fieldNumber);
    return readBytes();
  }

  String readStringField(int wire, int fieldNumber) {
    expectWireType(wire, wireLengthDelimited, fieldNumber);
    return readString();
  }

  Uint8List captureUnknownField(int fieldStartPos, int wireType) {
    skipField(wireType);
    return Uint8List.fromList(Uint8List.sublistView(_data, fieldStartPos, _pos));
  }

  int readVarint() {
    int result = 0;
    int shift = 0;
    int bytesRead = 0;
    while (_pos < _data.length) {
      if (bytesRead >= 10) {
        throw const FormatException('Corrupted protobuf varint (exceeds 10 bytes)');
      }
      final b = _data[_pos++];
      bytesRead++;
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) return result;
      shift += 7;
    }
    throw const FormatException('Truncated protobuf varint');
  }

  Uint8List readBytes() {
    final len = readVarint();
    if (len < 0 || len > _data.length - _pos) {
      throw const FormatException('Truncated protobuf length-delimited field');
    }
    final slice = Uint8List.sublistView(_data, _pos, _pos + len);
    _pos += len;
    return slice;
  }

  String readString() => utf8.decode(readBytes());

  void skipField(int wireType) {
    switch (wireType) {
      case 0:
        readVarint();
      case 1:
        if (8 > _data.length - _pos) {
          throw const FormatException('Truncated protobuf 64-bit fixed field');
        }
        _pos += 8;
      case 2:
        final len = readVarint();
        if (len < 0 || len > _data.length - _pos) {
          throw const FormatException('Truncated or invalid protobuf length-delimited field');
        }
        _pos += len;
      case 5:
        if (4 > _data.length - _pos) {
          throw const FormatException('Truncated protobuf 32-bit fixed field');
        }
        _pos += 4;
      default:
        throw FormatException('Unsupported protobuf wire type $wireType');
    }
  }
}
