import 'dart:typed_data';

/// Compile-time flag indicating this FOSS build strips Google Drive / Play Services.
const bool kGoogleDriveSupportedBuild = false;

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

  const DriveFileSummary({
    required this.id,
    required this.name,
    this.md5Checksum,
    this.modifiedTime,
    this.sizeBytes,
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
  Future<DriveFileSummary> updateExistingFile(String fileId, Uint8List bytes);
  void close();
}

/// No-op FOSS transport stub: contains zero references to Google Sign-In or Google APIs.
class GoogleDriveTransport {
  static const int maxDownloadBytes = 100 * 1024 * 1024; // 100 MB safety cap

  DriveAccount? get currentUser => null;
  bool get isSignedIn => false;
  bool get isPlatformSupported => false;

  Future<DriveAccount?> signIn({bool silent = false}) async => null;

  Future<void> signOut() async {}

  Future<DriveApiSession?> openSession() async => null;
}
