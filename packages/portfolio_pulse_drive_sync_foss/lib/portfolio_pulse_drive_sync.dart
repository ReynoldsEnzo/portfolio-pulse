import 'dart:async';
import 'dart:typed_data';

/// Compile-time flag indicating this FOSS build strips Google Drive / Play Services.
const bool kGoogleDriveSupportedBuild = false;

class DrivePreconditionFailedException implements Exception {
  final String message;

  const DrivePreconditionFailedException([
    this.message = 'Google Drive precondition failed (HTTP 412): remote file changed concurrently.',
  ]);

  @override
  String toString() => message;
}

class DriveFileNotFoundException implements Exception {
  final String fileId;
  final String message;

  const DriveFileNotFoundException(
    this.fileId, [
    this.message = 'Google Drive file was deleted or moved to trash.',
  ]);

  @override
  String toString() => message;
}

class DriveAccount {
  final String email;
  final String? displayName;

  const DriveAccount({
    required this.email,
    this.displayName,
  });
}

class DriveFileSummary {
  final String id;
  final String name;
  final String? md5Checksum;
  final DateTime? modifiedTime;
  final int? sizeBytes;
  final String? etag;
  final String? version;

  const DriveFileSummary({
    required this.id,
    required this.name,
    this.md5Checksum,
    this.modifiedTime,
    this.sizeBytes,
    this.etag,
    this.version,
  });
}

abstract interface class DriveApiSession {
  Future<List<DriveFileSummary>> listPortfolioFiles();
  Future<DriveFileSummary> getFileMetadata(String fileId, {String fallbackName = ''});
  Future<(DriveFileSummary, Uint8List)> downloadFile(
    String fileId, {
    int maxBytes = GoogleDriveTransport.maxDownloadBytes,
  });
  Future<DriveFileSummary> uploadNewFile(String fileName, Uint8List bytes);
  Future<DriveFileSummary> updateExistingFile(
    String fileId,
    Uint8List bytes, {
    String? ifMatchEtag,
    String? expectedMd5,
    String? expectedVersion,
  });
  void close();
}

/// No-op FOSS transport stub: contains zero references to Google Sign-In or Google APIs.
class GoogleDriveTransport {
  static const int maxDownloadBytes = 100 * 1024 * 1024; // 100 MB safety cap
  static const Duration defaultRequestTimeout = Duration(seconds: 25);
  static const Duration defaultStreamChunkTimeout = Duration(seconds: 30);
  static const Duration defaultTotalTransferTimeout = Duration(minutes: 3);

  /// Reads [stream] with a hard byte cap, per-chunk stall timeout, and total deadline.
  static Future<Uint8List> readBoundedStream(
    Stream<List<int>> stream, {
    int maxBytes = maxDownloadBytes,
    Duration chunkTimeout = defaultStreamChunkTimeout,
    Duration totalTimeout = defaultTotalTransferTimeout,
  }) async {
    final builder = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(totalTimeout);
    int received = 0;
    await for (final chunk in stream.timeout(chunkTimeout)) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'Téléchargement Google Drive expiré.',
          totalTimeout,
        );
      }
      received += chunk.length;
      if (received > maxBytes) {
        throw const FormatException('Sécurité : téléchargement Google Drive limité à 100 Mo.');
      }
      builder.add(chunk);
    }
    return builder.toBytes();
  }

  GoogleDriveTransport({
    Future<bool> Function()? iosConfigurationChecker,
  });

  DriveAccount? get currentUser => null;
  bool get isSignedIn => false;
  bool get isPlatformSupported => false;

  Future<bool> isConfigurationReady() async => false;

  Future<DriveAccount?> signIn({bool silent = false}) async => null;

  Future<void> signOut() async {}

  Future<DriveApiSession?> openSession() async => null;

  static bool isAllowedGoogleApisHost(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.port != 443) return false;
    final host = uri.host.toLowerCase();
    return host == 'googleapis.com' ||
        (host.endsWith('.googleapis.com') &&
            host.length > '.googleapis.com'.length &&
            !host.startsWith('.'));
  }

  static GoogleDriveTransport createForTesting({
    required Future<DriveAccount?> Function() signInHandler,
    required Future<DriveAccount?> Function() signInSilentlyHandler,
    required Future<void> Function() signOutHandler,
    required Future<Map<String, String>> Function() authHeadersHandler,
    required Future<void> Function() clearAuthCacheHandler,
    Object? httpClientFactory,
  }) {
    throw UnsupportedError('Google Drive transport is disabled in FOSS builds.');
  }

  /// Stub matching the standard package's test hook so FOSS builds compile cleanly
  /// with zero external HTTP or Google dependencies.
  static DriveApiSession createSessionForClient(
    Object client, {
    Map<String, String> initialAuthHeaders = const {},
    Future<Map<String, String>?> Function()? onRefreshAuthHeaders,
    Duration requestTimeout = defaultRequestTimeout,
    Duration streamChunkTimeout = defaultStreamChunkTimeout,
    Duration totalTransferTimeout = defaultTotalTransferTimeout,
  }) {
    throw UnsupportedError('Google Drive transport is disabled in FOSS builds.');
  }
}
