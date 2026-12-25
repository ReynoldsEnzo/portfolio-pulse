part of '../portfolio_protobuf_codec.dart';

class _ProtoWireHelpers {
  static Uint8List _encodeDecimalValue(double value) {
    const scale = 8;
    final scaledInt = BigInt.from((value * 100000000).round());
    final digits = scaledInt.abs().toString().length;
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
        rawVal = r.readBytesField(wire, field);
      } else {
        r.skipField(wire);
      }
    }
    if (rawVal == null || rawVal.isEmpty) return null;
    final unscaled = _bigEndianSignedToBigInt(rawVal);
    return unscaled.toDouble() / math.pow(10, scale);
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


  /// Encodes wall-clock LocalDateTime components as UTC epoch seconds
  /// (exact match with Portfolio Performance Desktop's `client.proto` PTransaction.date).
  static Uint8List _encodeLocalDateTime(DateTime dt) {
    final secs = DateTime.utc(
      dt.year,
      dt.month,
      dt.day,
      dt.hour,
      dt.minute,
      dt.second,
    ).millisecondsSinceEpoch ~/ 1000;
    final w = _ProtoWriter()..writeVarintField(1, secs);
    return w.toBytes();
  }

  /// Encodes a true UTC Instant (used for `updatedAt` in Portfolio Performance `client.proto`).
  static Uint8List _encodeUtcInstant(DateTime dt) {
    final secs = dt.toUtc().millisecondsSinceEpoch ~/ 1000;
    final w = _ProtoWriter()..writeVarintField(1, secs);
    return w.toBytes();
  }


  static int _readTimestampSeconds(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    int secs = 0;
    while (!r.isEof) {
      final (field, wire) = r.readTag();
      if (field == 1) {
        secs = r.readVarintField(wire, field);
      } else {
        r.skipField(wire);
      }
    }
    return secs;
  }

  /// Decodes UTC epoch seconds back into wall-clock LocalDateTime components
  /// without applying any local timezone offset shift (prevents -1 day bug west of UTC).
  static DateTime _decodeLocalDateTime(Uint8List bytes) {
    final secs = _readTimestampSeconds(bytes);
    final utc = DateTime.fromMillisecondsSinceEpoch(secs * 1000, isUtc: true);
    return DateTime(utc.year, utc.month, utc.day, utc.hour, utc.minute, utc.second);
  }

  /// Decodes a true UTC Instant (used for `updatedAt` in Portfolio Performance `client.proto`).
  static DateTime _decodeUtcInstant(Uint8List bytes) {
    final secs = _readTimestampSeconds(bytes);
    return DateTime.fromMillisecondsSinceEpoch(secs * 1000, isUtc: true);
  }

  static int _toEpochDay(DateTime dt) =>
      DateTime.utc(dt.year, dt.month, dt.day).millisecondsSinceEpoch ~/ 86400000;

  static DateTime _fromEpochDay(int epochDay) {
    final utc = DateTime.fromMillisecondsSinceEpoch(epochDay * 86400000, isUtc: true);
    return DateTime(utc.year, utc.month, utc.day);
  }
}

class _ProtoWriter {
  final _buf = BytesBuilder(copy: false);

  void writeVarintField(int fieldNumber, int value) {
    if (value == 0) return;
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
    if (len < 0 || _pos + len > _data.length) {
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
        if (_pos + 8 > _data.length) {
          throw const FormatException('Truncated protobuf 64-bit fixed field');
        }
        _pos += 8;
      case 2:
        final len = readVarint();
        if (len < 0 || _pos + len > _data.length) {
          throw const FormatException('Truncated or invalid protobuf length-delimited field');
        }
        _pos += len;
      case 5:
        if (_pos + 4 > _data.length) {
          throw const FormatException('Truncated protobuf 32-bit fixed field');
        }
        _pos += 4;
      default:
        throw FormatException('Unsupported protobuf wire type $wireType');
    }
  }
}
