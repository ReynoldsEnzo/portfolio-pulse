import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:pointycastle/export.dart';

class IncorrectPortfolioPasswordException implements Exception {
  final String message;
  const IncorrectPortfolioPasswordException([this.message = 'Incorrect password.']);
  @override
  String toString() => message;
}

class DecryptedPortfolioPayload {
  final int contentType; // 1 = XML, 2 = Protobuf
  final int version;
  final Uint8List zipBytes;
  final bool isAes256;

  DecryptedPortfolioPayload({
    required this.contentType,
    required this.version,
    required this.zipBytes,
    required this.isAes256,
  });
}

/// Exact byte-for-byte implementation of Portfolio Performance Desktop's
/// AES-256 / AES-128 encrypted `.portfolio` container (`ClientFactory.Decryptor`).
class PortfolioCrypto {
  static final Uint8List signature = Uint8List.fromList(utf8.encode('PORTFOLIO'));

  /// Exact salt from `name.abuchen.portfolio.model.ClientFactory.Decryptor.SALT`
  static final Uint8List ppSalt = Uint8List.fromList([
    112, 67, 103, 107, 164, 131, 144, 161,
    159, 142, 117, 200, 203, 187, 231, 228,
  ]);

  static const int iterationCount = 65536;
  static const int ivLength = 16;
  static const int minSupportedVersion = 1;
  static const int maxSupportedVersion = 120;

  static bool isEncryptedBytes(Uint8List bytes) {
    if (bytes.length < signature.length + 1 + ivLength + 16) return false;
    for (int i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    return true;
  }

  /// Encrypts a ZIP payload into the official Portfolio Performance AES-256 format.
  static Uint8List encryptZipPayload({
    required Uint8List zipBytes,
    required String password,
    required int contentType, // 1 = XML, 2 = Protobuf
    int version = 66,
  }) {
    if (contentType < 1 || contentType > 2) {
      throw ArgumentError.value(
        contentType,
        'contentType',
        'Encrypted portfolio contentType must be 1 (XML) or 2 (Protobuf).',
      );
    }
    if (version < minSupportedVersion || version > maxSupportedVersion) {
      throw ArgumentError.value(
        version,
        'version',
        'Encrypted portfolio version must be in '
            '$minSupportedVersion..$maxSupportedVersion to prevent reload lockout.',
      );
    }
    final key = _deriveKey(password, keyLengthBits: 256);
    final iv = _randomBytes(ivLength);

    // Plaintext = [4B contentType BE][4B version BE][zipBytes]
    final plain = BytesBuilder(copy: false);
    final header = ByteData(8)
      ..setInt32(0, contentType, Endian.big)
      ..setInt32(4, version, Endian.big);
    plain.add(header.buffer.asUint8List());
    plain.add(zipBytes);

    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    );
    cipher.init(
      true,
      PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
        ParametersWithIV<KeyParameter>(KeyParameter(key), iv),
        null,
      ),
    );
    final ciphertext = cipher.process(plain.toBytes());

    final out = BytesBuilder(copy: false);
    out.add(signature);
    out.addByte(1); // 1 = AES-256
    out.add(iv);
    out.add(ciphertext);
    return out.toBytes();
  }

  /// Decrypts an official Portfolio Performance AES-128 or AES-256 `.portfolio` file.
  static DecryptedPortfolioPayload decryptPortfolioBytes({
    required Uint8List encryptedBytes,
    required String password,
  }) {
    if (!isEncryptedBytes(encryptedBytes)) {
      throw const FormatException('Not an encrypted Portfolio Performance file.');
    }

    final method = encryptedBytes[signature.length];
    final int keyBits;
    if (method == 0) {
      keyBits = 128;
    } else if (method == 1) {
      keyBits = 256;
    } else {
      throw FormatException('Unsupported portfolio encryption method: $method');
    }
    final ivStart = signature.length + 1;
    final iv = Uint8List.sublistView(encryptedBytes, ivStart, ivStart + ivLength);
    final ciphertext = Uint8List.sublistView(encryptedBytes, ivStart + ivLength);

    if (ciphertext.isEmpty || ciphertext.length % 16 != 0) {
      throw const FormatException('Corrupted encrypted portfolio stream.');
    }

    final key = _deriveKey(password, keyLengthBits: keyBits);
    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    );
    cipher.init(
      false,
      PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
        ParametersWithIV<KeyParameter>(KeyParameter(key), iv),
        null,
      ),
    );

    Uint8List plain;
    try {
      plain = cipher.process(ciphertext);
    } catch (_) {
      throw const IncorrectPortfolioPasswordException();
    }

    if (plain.length < 12) {
      throw const IncorrectPortfolioPasswordException();
    }

    final bd = ByteData.sublistView(plain, 0, 8);
    final contentType = bd.getInt32(0, Endian.big);
    final version = bd.getInt32(4, Endian.big);

    // Same sanity check as Portfolio Performance Desktop ClientFactory.Decryptor
    if (contentType < 1 || contentType > 2 || version < 1 || version > 120) {
      throw const IncorrectPortfolioPasswordException();
    }

    final zipBytes = Uint8List.sublistView(plain, 8);
    return DecryptedPortfolioPayload(
      contentType: contentType,
      version: version,
      zipBytes: zipBytes,
      isAes256: method == 1,
    );
  }

  static Uint8List _deriveKey(String password, {required int keyLengthBits}) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA1Digest(), 64));
    derivator.init(Pbkdf2Parameters(ppSalt, iterationCount, keyLengthBits ~/ 8));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => rng.nextInt(256)));
  }
}
