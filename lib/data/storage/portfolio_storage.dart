import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../core/l10n/l10n_ext.dart';
import '../../core/logging/app_logger.dart';
import '../../core/security/native_bridge.dart';
import '../../domain/models/portfolio_models.dart';
import '../../domain/parser/demo_portfolio_generator.dart';
import '../../domain/parser/portfolio_xml_codec.dart';
import '../quotes/quote_service.dart';

const _uuid = Uuid();

/// Top-level Isolate runners with zero lexical `this` capture (prevents SendPort errors
/// from capturing `PortfolioStorageRepository`'s internal `Future` queues).
Future<Uint8List> encodePortfolioInIsolate(
  PortfolioClient client,
  PortfolioFileFormat format, {
  String? password,
  String? zipEntryName,
  bool includeCachedQuotes = true,
}) =>
    Isolate.run(
      () => PortfolioXmlCodec.encodeBytes(
        client,
        format: format,
        password: password,
        zipEntryName: zipEntryName,
        includeCachedQuotes: includeCachedQuotes,
      ),
    );

Future<DecodedPortfolio> decodePortfolioInIsolate(
  Uint8List bytes, {
  String? password,
}) =>
    Isolate.run(
      () => PortfolioXmlCodec.decodeBytes(bytes, password: password),
    );

class SafConflictException implements Exception {
  final PortfolioFileEntry entry;
  final String message;

  const SafConflictException({
    required this.entry,
    required this.message,
  });

  @override
  String toString() => message;
}

class LocalFileChangedException implements Exception {
  final String message;

  const LocalFileChangedException(this.message);

  @override
  String toString() => message;
}

class PortfolioFileEntry {
  final String id;
  final String name;
  final String localPath;
  final String? relativePath;
  final PortfolioFileFormat format;
  final String? zipEntryName;
  final String? driveFileId;
  final String? safUri;
  final String? lastKnownSafSha256;
  final String? webdavHref;
  final String? webdavEtag;
  final String? localMd5;
  final String? driveLastSyncedMd5;
  final String? webdavLastSyncedMd5;
  final DateTime? lastSyncedRemoteModified;
  final DateTime lastModifiedLocal;
  final bool safDirty;

  PortfolioFileEntry({
    required this.id,
    required this.name,
    required this.localPath,
    this.relativePath,
    required this.format,
    this.zipEntryName,
    this.driveFileId,
    this.safUri,
    this.lastKnownSafSha256,
    this.webdavHref,
    this.webdavEtag,
    this.localMd5,
    this.driveLastSyncedMd5,
    this.webdavLastSyncedMd5,
    this.lastSyncedRemoteModified,
    required this.lastModifiedLocal,
    this.safDirty = false,
  });

  /// True when Google Drive is linked and the local file has not been confirmed
  /// in sync with Drive's last synced MD5.
  bool get hasDriveUnsyncedChanges =>
      driveFileId != null &&
      (driveLastSyncedMd5 == null ||
          (localMd5 != null && localMd5 != driveLastSyncedMd5));

  /// True when WebDAV is linked and the local file has not been confirmed
  /// in sync with WebDAV's last synced MD5.
  bool get hasWebDavUnsyncedChanges =>
      webdavHref != null &&
      (webdavLastSyncedMd5 == null ||
          (localMd5 != null && localMd5 != webdavLastSyncedMd5));

  /// True when Android SAF is linked and local disk holds edits not yet written
  /// to the external SAF document.
  bool get hasSafUnsyncedChanges => safUri != null && safDirty;

  /// Aggregate status across all linked remote backends (Drive, WebDAV, SAF).
  bool get hasUnsyncedChanges =>
      hasDriveUnsyncedChanges || hasWebDavUnsyncedChanges || hasSafUnsyncedChanges;

  PortfolioFileEntry copyWith({
    String? name,
    String? localPath,
    String? relativePath,
    PortfolioFileFormat? format,
    String? zipEntryName,
    bool clearZipEntryName = false,
    String? driveFileId,
    String? safUri,
    String? lastKnownSafSha256,
    String? webdavHref,
    String? webdavEtag,
    bool clearWebdavEtag = false,
    String? localMd5,
    String? driveLastSyncedMd5,
    bool clearDriveLastSyncedMd5 = false,
    String? webdavLastSyncedMd5,
    bool clearWebdavLastSyncedMd5 = false,
    DateTime? lastSyncedRemoteModified,
    DateTime? lastModifiedLocal,
    bool? safDirty,
  }) {
    return PortfolioFileEntry(
      id: id,
      name: name ?? this.name,
      localPath: localPath ?? this.localPath,
      relativePath: relativePath ?? this.relativePath,
      format: format ?? this.format,
      zipEntryName: clearZipEntryName ? null : (zipEntryName ?? this.zipEntryName),
      driveFileId: driveFileId ?? this.driveFileId,
      safUri: safUri ?? this.safUri,
      lastKnownSafSha256: lastKnownSafSha256 ?? this.lastKnownSafSha256,
      webdavHref: webdavHref ?? this.webdavHref,
      webdavEtag: clearWebdavEtag ? null : (webdavEtag ?? this.webdavEtag),
      localMd5: localMd5 ?? this.localMd5,
      driveLastSyncedMd5: clearDriveLastSyncedMd5
          ? null
          : (driveLastSyncedMd5 ?? this.driveLastSyncedMd5),
      webdavLastSyncedMd5: clearWebdavLastSyncedMd5
          ? null
          : (webdavLastSyncedMd5 ?? this.webdavLastSyncedMd5),
      lastSyncedRemoteModified: lastSyncedRemoteModified ?? this.lastSyncedRemoteModified,
      lastModifiedLocal: lastModifiedLocal ?? this.lastModifiedLocal,
      safDirty: safDirty ?? this.safDirty,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'localPath': localPath,
        if (relativePath != null) 'relativePath': relativePath,
        'format': format.name,
        if (zipEntryName != null) 'zipEntryName': zipEntryName,
        'driveFileId': driveFileId,
        'safUri': safUri,
        'lastKnownSafSha256': lastKnownSafSha256,
        'webdavHref': webdavHref,
        'webdavEtag': webdavEtag,
        'localMd5': localMd5,
        'driveLastSyncedMd5': driveLastSyncedMd5,
        'webdavLastSyncedMd5': webdavLastSyncedMd5,
        'lastSyncedRemoteModified': lastSyncedRemoteModified?.toIso8601String(),
        'lastModifiedLocal': lastModifiedLocal.toIso8601String(),
        'safDirty': safDirty,
      };

  factory PortfolioFileEntry.fromJson(Map<String, dynamic> j) {
    final driveFileId = j['driveFileId'] as String?;
    final safUri = j['safUri'] as String?;
    final webdavHref = j['webdavHref'] as String?;
    final legacyMd5 = j['lastSyncedMd5'] as String?;
    final legacyUnsynced = j['hasUnsyncedChanges'] as bool? ?? false;

    final driveLastSyncedMd5 = j.containsKey('driveLastSyncedMd5')
        ? j['driveLastSyncedMd5'] as String?
        : (driveFileId != null ? legacyMd5 : null);
    final webdavLastSyncedMd5 = j.containsKey('webdavLastSyncedMd5')
        ? j['webdavLastSyncedMd5'] as String?
        : (webdavHref != null ? legacyMd5 : null);
    final safDirty = j.containsKey('safDirty')
        ? (j['safDirty'] as bool? ?? false)
        : (safUri != null && legacyUnsynced);

    return PortfolioFileEntry(
      id: j['id'] as String,
      name: j['name'] as String,
      localPath: j['localPath'] as String,
      relativePath: j['relativePath'] as String?,
      format: PortfolioFileFormat.values.firstWhere(
        (f) => f.name == (j['format'] as String?),
        orElse: () => PortfolioFileFormat.zip,
      ),
      zipEntryName: j['zipEntryName'] as String?,
      driveFileId: driveFileId,
      safUri: safUri,
      lastKnownSafSha256: j['lastKnownSafSha256'] as String?,
      webdavHref: webdavHref,
      webdavEtag: j['webdavEtag'] as String?,
      localMd5: j['localMd5'] as String?,
      driveLastSyncedMd5: driveLastSyncedMd5,
      webdavLastSyncedMd5: webdavLastSyncedMd5,
      lastSyncedRemoteModified: j['lastSyncedRemoteModified'] != null
          ? DateTime.tryParse(j['lastSyncedRemoteModified'] as String)
          : null,
      lastModifiedLocal:
          DateTime.tryParse(j['lastModifiedLocal'] as String? ?? '') ?? DateTime.now(),
      safDirty: safDirty,
    );
  }
}

/// Manages local `.portfolio` storage, multi-portfolio registry, Android SAF in-place
/// document sync, and automatic `.bak` backups.
class PortfolioStorageRepository {
  static const _entriesKey = 'pp_portfolio_entries_v1';
  static const _activeIdKey = 'pp_active_portfolio_id_v1';
  static const int maxBackupsPerFile = 5;

  /// Optional directory override for hermetic disk integration tests.
  final Directory? baseDirOverride;

  /// Optional SAF read/write overrides for hermetic SAF conflict tests.
  final Future<Uint8List?> Function(String uri)? safReaderOverride;
  final Future<bool> Function(String uri, Uint8List bytes)? safWriterOverride;

  /// Optional iCloud / cloud backup exclusion hook (`NSURLIsExcludedFromBackupKey` on iOS)
  /// for hermetic storage tests.
  final Future<bool> Function(String path)? backupExclusionOverride;

  PortfolioStorageRepository({
    this.baseDirOverride,
    this.safReaderOverride,
    this.safWriterOverride,
    this.backupExclusionOverride,
  });

  final Set<String> _excludedDirs = {};

  Future<void> _excludeFromBackup(String path, {bool cacheDirectory = false}) async {
    if (cacheDirectory && _excludedDirs.contains(path)) return;
    try {
      final ok = backupExclusionOverride != null
          ? await backupExclusionOverride!(path)
          : await NativeBridge.excludeFromBackup(path);
      if (ok && cacheDirectory) {
        _excludedDirs.add(path);
      }
    } catch (e) {
      AppLogger.warn('Storage', 'Failed to exclude path from cloud backup', e);
    }
  }

  Future<Uint8List?> _readSafUri(String uri) =>
      safReaderOverride != null ? safReaderOverride!(uri) : NativeBridge.readSafUri(uri);

  Future<bool> _writeSafUri(String uri, Uint8List bytes) =>
      safWriterOverride != null
          ? safWriterOverride!(uri, bytes)
          : NativeBridge.writeSafUri(uri, bytes);

  /// Per-portfolio write serialization queue to prevent concurrent `.tmp` races.
  final Map<String, Future<void>> _writeQueues = {};

  /// Global registry & FX cache queue to prevent cross-portfolio SharedPreferences races.
  Future<void> _registryQueue = Future<void>.value();

  /// Entry IDs deleted during this repository's lifetime so concurrent or late queued
  /// writes can never resurrect a deleted portfolio on disk or in the registry.
  final Set<String> _deletedEntryIds = {};

  /// Monotonic microsecond floor for UTC backup timestamps so rapid consecutive
  /// backups never collide or invert sort order.
  int _lastBackupEpochMicros = 0;

  Future<T> _enqueueWrite<T>(String entryId, Future<T> Function() action) {
    final prev = _writeQueues[entryId] ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) => action());
    _writeQueues[entryId] = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<T> _enqueueRegistry<T>(Future<T> Function() action) {
    final prev = _registryQueue;
    final next = prev.catchError((_) {}).then((_) => action());
    _registryQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<Directory> _appRootDir() async {
    return baseDirOverride ?? await getApplicationDocumentsDirectory();
  }

  Future<Directory> _storageRootDir() async {
    final appDir = await _appRootDir();
    final dir = Directory(p.join(appDir.path, 'portfolio_pulse'));
    if (!await dir.exists()) await dir.create(recursive: true);
    await _excludeFromBackup(dir.path, cacheDirectory: true);
    return dir;
  }

  Future<Directory> _portfoliosDir() async {
    final rootDir = await _storageRootDir();
    final dir = Directory(p.join(rootDir.path, 'files'));
    if (!await dir.exists()) await dir.create(recursive: true);
    await _excludeFromBackup(dir.path, cacheDirectory: true);
    return dir;
  }

  Future<Directory> _backupsDir() async {
    final rootDir = await _storageRootDir();
    final dir = Directory(p.join(rootDir.path, 'backups'));
    if (!await dir.exists()) await dir.create(recursive: true);
    await _excludeFromBackup(dir.path, cacheDirectory: true);
    return dir;
  }

  static List<String>? _safeRelativeSegments(String rawRelative) {
    final normalized = rawRelative.replaceAll('\\', '/').trim();
    if (normalized.isEmpty) return null;
    final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;
    for (final seg in segments) {
      if (seg == '.' || seg == '..') return null;
    }
    return segments;
  }

  static String? _computeRelativePath(String localPath, Directory appRootDir) {
    try {
      if (!p.isWithin(appRootDir.path, localPath)) return null;
      final rel = p.relative(localPath, from: appRootDir.path);
      final segs = _safeRelativeSegments(rel);
      if (segs == null) return null;
      return p.posix.joinAll(segs);
    } catch (_) {
      return null;
    }
  }

  static List<String>? _extractLegacyManagedSegments(String rawPath) {
    final normalized = rawPath.replaceAll('\\', '/');
    const marker = '/portfolio_pulse/';
    final idx = normalized.lastIndexOf(marker);
    if (idx < 0) return null;
    return _safeRelativeSegments(normalized.substring(idx + 1));
  }

  /// Rebases [entry.localPath] against the current application container directory
  /// (critical on iOS where app updates/reinstalls rotate the sandbox container UUID).
  /// Never drops entries whose file is temporarily missing so user sync bindings are preserved.
  Future<(PortfolioFileEntry, bool)> _rebaseEntry(
    PortfolioFileEntry entry,
    Directory appRootDir,
    Directory portfoliosDir,
  ) async {
    // 1. Prefer stored relativePath when it resolves to an existing file in the current container.
    final storedRelSegs =
        entry.relativePath != null ? _safeRelativeSegments(entry.relativePath!) : null;
    if (storedRelSegs != null) {
      final relCandidate = p.joinAll([appRootDir.path, ...storedRelSegs]);
      if (await File(relCandidate).exists()) {
        final canonicalRel = p.posix.joinAll(storedRelSegs);
        if (relCandidate != entry.localPath || canonicalRel != entry.relativePath) {
          return (
            entry.copyWith(localPath: relCandidate, relativePath: canonicalRel),
            true,
          );
        }
        return (entry, false);
      }
    }

    // 2. If the stored absolute localPath exists as-is, backfill relativePath if inside container.
    if (await File(entry.localPath).exists()) {
      final computedRel = entry.relativePath ?? _computeRelativePath(entry.localPath, appRootDir);
      if (computedRel != entry.relativePath) {
        return (entry.copyWith(relativePath: computedRel), true);
      }
      return (entry, false);
    }

    // 3. Stored absolute path does not exist (e.g. iOS container UUID changed):
    //    try rebasing via legacy `/portfolio_pulse/...` suffix or managed filename.
    final legacySegs = _extractLegacyManagedSegments(entry.localPath);
    if (legacySegs != null) {
      final legacyCandidate = p.joinAll([appRootDir.path, ...legacySegs]);
      if (await File(legacyCandidate).exists()) {
        return (
          entry.copyWith(
            localPath: legacyCandidate,
            relativePath: p.posix.joinAll(legacySegs),
          ),
          true,
        );
      }
    }

    final baseName = p.basename(entry.localPath.replaceAll('\\', '/'));
    if (baseName.isNotEmpty && baseName != '.' && baseName != '..') {
      final managedCandidate = p.join(portfoliosDir.path, baseName);
      if (await File(managedCandidate).exists()) {
        final rel = _computeRelativePath(managedCandidate, appRootDir);
        return (
          entry.copyWith(localPath: managedCandidate, relativePath: rel),
          true,
        );
      }
    }

    // 4. Even if the file is currently missing on disk, rebase managed container paths
    //    to the current container without dropping the entry or its cloud/SAF bindings.
    final fallbackSegs = storedRelSegs ?? legacySegs;
    if (fallbackSegs != null) {
      final rebased = p.joinAll([appRootDir.path, ...fallbackSegs]);
      final canonicalRel = p.posix.joinAll(fallbackSegs);
      if (rebased != entry.localPath || canonicalRel != entry.relativePath) {
        return (
          entry.copyWith(localPath: rebased, relativePath: canonicalRel),
          true,
        );
      }
    }
    return (entry, false);
  }

  Future<(PortfolioFileEntry, bool)> _backfillLocalMd5IfNeeded(
    PortfolioFileEntry entry,
    bool alreadyChanged,
  ) async {
    if (entry.localMd5 != null) return (entry, alreadyChanged);
    final file = File(entry.localPath);
    if (!await file.exists()) return (entry, alreadyChanged);
    try {
      final bytes = await file.readAsBytes();
      final digest = md5.convert(bytes).toString();
      return (entry.copyWith(localMd5: digest), true);
    } catch (e) {
      AppLogger.warn('Storage', 'Failed to backfill localMd5 during entry rebase', e);
      return (entry, alreadyChanged);
    }
  }

  Future<(List<PortfolioFileEntry>, bool)> _readRebasedEntriesUnlocked() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_entriesKey);
    if (raw == null) return (<PortfolioFileEntry>[], false);
    final decoded = jsonDecode(raw) as List<dynamic>;
    final list = <PortfolioFileEntry>[];
    bool changed = false;
    for (final rawItem in decoded) {
      final map = rawItem as Map<String, dynamic>;
      if (map.containsKey('lastSyncedMd5') ||
          map.containsKey('hasUnsyncedChanges') ||
          !map.containsKey('driveLastSyncedMd5') ||
          !map.containsKey('webdavLastSyncedMd5') ||
          !map.containsKey('safDirty')) {
        changed = true;
      }
      list.add(PortfolioFileEntry.fromJson(map));
    }
    if (list.isEmpty) return (list, false);

    final appRootDir = await _appRootDir();
    final portfoliosDir = await _portfoliosDir();
    final rebased = <PortfolioFileEntry>[];
    for (final e in list) {
      final (resolved, didChange) = await _rebaseEntry(e, appRootDir, portfoliosDir);
      final (withMd5, finalChanged) = await _backfillLocalMd5IfNeeded(resolved, didChange);
      rebased.add(withMd5);
      if (finalChanged) changed = true;
    }
    return (rebased, changed);
  }

  Future<List<PortfolioFileEntry>> listEntries() async {
    final (entries, changed) = await _readRebasedEntriesUnlocked();
    if (changed) {
      await _enqueueRegistry(() async {
        final (latestEntries, stillChanged) = await _readRebasedEntriesUnlocked();
        if (stillChanged) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            _entriesKey,
            jsonEncode(latestEntries.map((e) => e.toJson()).toList()),
          );
        }
      });
    }
    return entries;
  }

  Future<void> saveEntries(List<PortfolioFileEntry> entries) {
    return _enqueueRegistry(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _entriesKey,
        jsonEncode(entries.map((e) => e.toJson()).toList()),
      );
    });
  }

  Future<List<PortfolioFileEntry>> _mutateRegistry(
    List<PortfolioFileEntry> Function(List<PortfolioFileEntry> current) updater,
  ) {
    return _enqueueRegistry(() async {
      final (current, _) = await _readRebasedEntriesUnlocked();
      final updated = updater(List<PortfolioFileEntry>.of(current));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _entriesKey,
        jsonEncode(updated.map((e) => e.toJson()).toList()),
      );
      return updated;
    });
  }

  /// Reads the freshest [PortfolioFileEntry] for [fallback.id] from the serialized
  /// registry queue so queued write operations never operate on stale SAF hashes,
  /// local paths, formats, or WebDAV/Drive metadata captured before earlier writes ran.
  Future<PortfolioFileEntry> _readLatestEntry(PortfolioFileEntry fallback) {
    return _enqueueRegistry(() async {
      final (entries, _) = await _readRebasedEntriesUnlocked();
      for (final e in entries) {
        if (e.id == fallback.id) return e;
      }
      final appRootDir = await _appRootDir();
      final portfoliosDir = await _portfoliosDir();
      return (await _rebaseEntry(fallback, appRootDir, portfoliosDir)).$1;
    });
  }

  Future<PortfolioFileEntry?> _findRawEntryInRegistry(String entryId) {
    return _enqueueRegistry(() async {
      final (entries, _) = await _readRebasedEntriesUnlocked();
      for (final e in entries) {
        if (e.id == entryId) return e;
      }
      return null;
    });
  }

  void _ensureNotDeleted(String entryId) {
    if (_deletedEntryIds.contains(entryId)) {
      throw StateError('Portfolio entry "$entryId" has been deleted.');
    }
  }

  Future<String?> getActivePortfolioId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_activeIdKey);
  }

  Future<void> setActivePortfolioId(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_activeIdKey, id);
  }

  Future<(PortfolioFileEntry, PortfolioClient)> createDemoPortfolio() async {
    final appRoot = await _appRootDir();
    final dir = await _portfoliosDir();
    final id = _uuid.v4();
    final filePath = p.join(dir.path, 'demo_$id.portfolio');
    final client = DemoPortfolioGenerator.generate();
    final bytes = await encodePortfolioInIsolate(client, PortfolioFileFormat.zip);
    await File(filePath).writeAsBytes(bytes, flush: true);
    await _excludeFromBackup(filePath);

    final entry = PortfolioFileEntry(
      id: id,
      name: 'Portefeuille Démo',
      localPath: filePath,
      relativePath: _computeRelativePath(filePath, appRoot),
      format: PortfolioFileFormat.zip,
      localMd5: md5.convert(bytes).toString(),
      lastModifiedLocal: DateTime.now(),
    );

    await _mutateRegistry((entries) => [...entries, entry]);
    await setActivePortfolioId(entry.id);
    return (entry, client);
  }

  Future<(PortfolioFileEntry, PortfolioClient)> createBlankPortfolio(
    String name, {
    String baseCurrency = 'EUR',
  }) async {
    final appRoot = await _appRootDir();
    final dir = await _portfoliosDir();
    final id = _uuid.v4();
    final safeName = name.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final filePath = p.join(dir.path, '${safeName}_$id.portfolio');

    final defaultAcc = Account(name: 'Compte Espèces', currencyCode: baseCurrency);
    final defaultPort = Portfolio(
      name: 'Portefeuille Principal',
      referenceAccountUuid: defaultAcc.uuid,
    );
    final client = PortfolioClient(
      baseCurrency: baseCurrency,
      accounts: [defaultAcc],
      portfolios: [defaultPort],
    );

    final bytes = await encodePortfolioInIsolate(client, PortfolioFileFormat.zip);
    await File(filePath).writeAsBytes(bytes, flush: true);
    await _excludeFromBackup(filePath);

    final entry = PortfolioFileEntry(
      id: id,
      name: name,
      localPath: filePath,
      relativePath: _computeRelativePath(filePath, appRoot),
      format: PortfolioFileFormat.zip,
      localMd5: md5.convert(bytes).toString(),
      lastModifiedLocal: DateTime.now(),
    );
    await _mutateRegistry((entries) => [...entries, entry]);
    await setActivePortfolioId(entry.id);
    return (entry, client);
  }

  Future<File> _fxCacheFile() async {
    final dir = await _storageRootDir();
    return File(p.join(dir.path, 'fx_rates_cache.json'));
  }

  Future<File> _quotesCacheFile() async {
    final dir = await _storageRootDir();
    return File(p.join(dir.path, 'quotes_cache.json'));
  }

  /// Loads locally cached live quotes (`quotes_cache.json`) into [client.securities]
  /// without mutating the master `.portfolio` file. Desktop-persisted historical closes
  /// always take precedence over cached historical closes; cached `<latest>` is applied
  /// only when newer than the security's persisted `<latest>`.
  Future<void> hydrateQuotesCache(PortfolioClient client) async {
    try {
      final f = await _quotesCacheFile();
      if (!await f.exists()) return;
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map<String, dynamic>) return;

      final staleSplitUuids = <String>{};

      for (final sec in client.securities) {
        final canHydrateYahooHist = LiveQuoteService.isYahooFeed(sec.feed);
        final canHydrateCoinGeckoHist = LiveQuoteService.isCoinGeckoFeed(sec.feed);
        final canHydrateHist = canHydrateYahooHist || canHydrateCoinGeckoHist;
        final canHydrateLatest = LiveQuoteService.canUpdateLatestFromYahoo(sec) ||
            LiveQuoteService.canUpdateLatestFromCoinGecko(sec);
        if (sec.isRetired || (!canHydrateHist && !canHydrateLatest)) continue;
        final secData = decoded[sec.uuid];
        if (secData is! Map<String, dynamic>) continue;

        final rawPrices = secData['prices'];
        final rawLatest = secData['latest'];
        final cacheLatestFetchedAt = rawLatest is Map<String, dynamic> &&
                rawLatest['fetchedAt'] is String
            ? DateTime.tryParse(rawLatest['fetchedAt'] as String)
            : null;
        final isSplitAdjustedCache = secData['splitAdjusted'] == true;
        bool overwriteLatestForSplit = false;
        bool staleSplitCacheSkipped = false;
        if (rawPrices is Map<String, dynamic> && canHydrateHist) {
          final batch = <DateTime, double>{};
          DateTime? earliestCacheDate;
          DateTime? newestCacheDate;
          rawPrices.forEach((dateStr, priceVal) {
            final dt = DateTime.tryParse(dateStr);
            if (dt != null && priceVal is num && priceVal.isFinite && priceVal > 0) {
              final day = DateTime(dt.year, dt.month, dt.day);
              batch[day] = priceVal.toDouble();
              if (earliestCacheDate == null || day.isBefore(earliestCacheDate!)) {
                earliestCacheDate = day;
              }
              if (newestCacheDate == null || day.isAfter(newestCacheDate!)) {
                newestCacheDate = day;
              }
            }
          });
          if (batch.isNotEmpty) {
            bool overwriteForSplit = false;
            final persistedPrices = sec.persistedPrices;
            if (canHydrateYahooHist && persistedPrices.isNotEmpty) {
              final existingByKey = <int, double>{
                for (final sp in persistedPrices)
                  sp.date.year * 10000 + sp.date.month * 100 + sp.date.day: sp.value,
              };
              final overlapByDate = <(DateTime date, double ratio)>[];
              for (final entry in batch.entries) {
                final k = entry.key.year * 10000 + entry.key.month * 100 + entry.key.day;
                final oldVal = existingByKey[k];
                if (oldVal != null && oldVal > 1e-9) {
                  overlapByDate.add((entry.key, entry.value / oldVal));
                }
              }
              overlapByDate.sort((a, b) => a.$1.compareTo(b.$1));
              final overlapRatios = [for (final e in overlapByDate) e.$2]..sort();
              final double? medianRatio =
                  overlapRatios.isNotEmpty ? overlapRatios[overlapRatios.length ~/ 2] : null;
              final double? boundaryRatio =
                  overlapByDate.isNotEmpty ? overlapByDate.first.$2 : null;
              final ratioThreshold =
                  LiveQuoteService.isYahooAdjustedCloseFeed(sec.feed) ? 0.001 : 0.15;
              final bool medianShifted =
                  medianRatio != null && (medianRatio - 1.0).abs() > ratioThreshold;
              final bool boundaryShifted =
                  boundaryRatio != null && (boundaryRatio - 1.0).abs() > ratioThreshold;
              final bool splitRatioDetected = medianShifted || boundaryShifted;

              if (splitRatioDetected) {
                final lastPersistedDate = persistedPrices.last.date;
                final cacheHasNewerDates =
                    newestCacheDate != null && newestCacheDate!.isAfter(lastPersistedDate);
                final cacheNotOlderThanPersisted =
                    newestCacheDate != null && !newestCacheDate!.isBefore(lastPersistedDate);
                final persistedIsNewerByTimestamp = sec.persistedUpdatedAt != null &&
                    cacheLatestFetchedAt != null &&
                    sec.persistedUpdatedAt!.isAfter(cacheLatestFetchedAt);
                if (!persistedIsNewerByTimestamp &&
                    (cacheHasNewerDates ||
                        (isSplitAdjustedCache && cacheNotOlderThanPersisted))) {
                  overwriteForSplit = true;
                  overwriteLatestForSplit = true;
                  // Rescale any even-older persisted points predating the cached history
                  // when the pre-split boundary ratio is consistent, preventing any cliff.
                  final rescaleRatio = boundaryShifted ? boundaryRatio : medianRatio;
                  if (earliestCacheDate != null &&
                      rescaleRatio != null &&
                      (rescaleRatio - 1.0).abs() > ratioThreshold) {
                    final preSplitPrefixRatios = <double>[];
                    for (final item in overlapByDate) {
                      if ((item.$2 / rescaleRatio - 1.0).abs() <= 0.10) {
                        preSplitPrefixRatios.add(item.$2);
                      } else {
                        break;
                      }
                    }
                    if (preSplitPrefixRatios.isNotEmpty) {
                      for (final sp in persistedPrices) {
                        if (sp.date.isBefore(earliestCacheDate!)) {
                          final day = DateTime(sp.date.year, sp.date.month, sp.date.day);
                          batch.putIfAbsent(day, () => sp.value * rescaleRatio);
                        }
                      }
                    }
                  }
                } else {
                  // Desktop already updated `.portfolio` to newer post-split prices while
                  // the sidecar cache is stale pre-split — skip mixing mismatched cached quotes.
                  staleSplitCacheSkipped = true;
                }
              }
            }

            if (!staleSplitCacheSkipped) {
              sec.applyCachedPricesBatch(
                batch,
                overwriteExisting: overwriteForSplit,
                updateLatestFromNewest: false,
                isSplitAdjusted: canHydrateYahooHist && overwriteForSplit,
              );
            } else {
              staleSplitUuids.add(sec.uuid);
            }
          }
        }

        if (!staleSplitCacheSkipped && rawLatest is Map<String, dynamic> && canHydrateLatest) {
          final dateStr = rawLatest['date'] as String?;
          final dt = dateStr != null ? DateTime.tryParse(dateStr) : null;
          final val = rawLatest['value'];
          if (dt != null && val is num && val.isFinite && val > 0) {
            final day = DateTime(dt.year, dt.month, dt.day);
            final allowSameDay = overwriteLatestForSplit ||
                (cacheLatestFetchedAt != null &&
                    (sec.persistedUpdatedAt == null ||
                        cacheLatestFetchedAt.isAfter(sec.persistedUpdatedAt!)));
            sec.applyCachedLatestPrice(
              day,
              val.toDouble(),
              high: (rawLatest['high'] as num?)?.toDouble(),
              low: (rawLatest['low'] as num?)?.toDouble(),
              volume: (rawLatest['volume'] as num?)?.toInt(),
              fetchedAt: cacheLatestFetchedAt,
              allowSameDayOverwrite: allowSameDay,
              forceOverwrite: overwriteLatestForSplit,
            );
          }
        } else if (!staleSplitCacheSkipped &&
            overwriteLatestForSplit &&
            canHydrateLatest &&
            sec.persistedLatest != null &&
            sec.cachedPrices.isNotEmpty) {
          // Historical split-adjusted cache lacked a separate `<latest>` entry:
          // override the stale pre-split persisted `<latest>` with the newest
          // post-split cached close so `latestPrice` never stays 10x inflated.
          final newestPostSplit = sec.cachedPrices.last;
          sec.applyCachedLatestPrice(
            newestPostSplit.date,
            newestPostSplit.value,
            fetchedAt: cacheLatestFetchedAt,
            allowSameDayOverwrite: true,
            forceOverwrite: true,
          );
        }
      }

      if (staleSplitUuids.isNotEmpty) {
        await _pruneQuotesCacheUuids(staleSplitUuids);
      }
    } catch (e) {
      AppLogger.warn('Storage', 'Failed to hydrate quotes cache', e);
    }
  }

  Future<void> _quarantineCorruptFile(File file) async {
    if (!await file.exists()) return;
    final ts = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    final quarantinePath = '${file.path}.corrupt.$ts.${_uuid.v4().substring(0, 8)}';
    try {
      await file.rename(quarantinePath);
      await _excludeFromBackup(quarantinePath);
    } catch (e) {
      AppLogger.warn('Storage', 'Failed to rename corrupt cache file; deleting instead', e);
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  Future<({Map<String, dynamic>? data, bool wasCorrupt})> _readJsonMapOrQuarantine(
    File file,
    String label,
  ) async {
    if (!await file.exists()) return (data: null, wasCorrupt: false);
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        return (data: decoded, wasCorrupt: false);
      }
      AppLogger.warn('Storage', '$label contained non-map JSON root; quarantining file');
    } catch (e) {
      AppLogger.warn('Storage', '$label is corrupt; quarantining file', e);
    }
    await _quarantineCorruptFile(file);
    return (data: null, wasCorrupt: true);
  }

  Future<void> _pruneQuotesCacheUuids(Set<String> uuidsToRemove) async {
    if (uuidsToRemove.isEmpty) return;
    await _enqueueRegistry(() async {
      try {
        final f = await _quotesCacheFile();
        final read = await _readJsonMapOrQuarantine(f, 'quotes_cache.json');
        final existing = read.data;
        if (existing == null) return;
        final next = Map<String, dynamic>.from(existing);
        bool removedAny = false;
        for (final uuid in uuidsToRemove) {
          if (next.remove(uuid) != null) removedAny = true;
        }
        if (!removedAny) return;
        final tmp = File('${f.path}.${_uuid.v4()}.tmp');
        try {
          await tmp.writeAsString(jsonEncode(next), flush: true);
          await tmp.rename(f.path);
          await _excludeFromBackup(f.path);
        } catch (e) {
          AppLogger.warn('Storage', 'Failed to prune stale quotes cache entries', e);
          if (await tmp.exists()) await tmp.delete();
        }
      } catch (e) {
        AppLogger.warn('Storage', 'Failed to prune quotes cache', e);
      }
    });
  }

  /// Replaces (or deletes when empty) each targeted security's sidecar entry in
  /// `quotes_cache.json` atomically via a unique temp file.
  ///
  /// Never merges onto arbitrary pre-existing disk prices for an active security:
  /// `sec.exportCachedQuotesJson()` already represents the complete sidecar overlay
  /// for that security, while entries belonging to other portfolios are preserved.
  Future<void> saveQuotesCache(
    PortfolioClient client, {
    Set<String>? securityUuids,
  }) async {
    final updates = <String, Map<String, dynamic>?>{};
    for (final sec in client.securities) {
      if (securityUuids != null && !securityUuids.contains(sec.uuid)) continue;
      updates[sec.uuid] = sec.exportCachedQuotesJson();
    }
    if (updates.isEmpty) return;

    await _enqueueRegistry(() async {
      try {
        final f = await _quotesCacheFile();
        final fileExists = await f.exists();
        final merged = <String, Map<String, dynamic>>{};
        final read = await _readJsonMapOrQuarantine(f, 'quotes_cache.json');
        final existing = read.data;
        if (existing != null) {
          existing.forEach((uuid, val) {
            if (val is Map<String, dynamic>) {
              merged[uuid] = Map<String, dynamic>.from(val);
            }
          });
        }

        bool changed = false;
        updates.forEach((uuid, snapshot) {
          if (snapshot == null) {
            if (merged.remove(uuid) != null) {
              changed = true;
            }
          } else {
            merged[uuid] = Map<String, dynamic>.from(snapshot);
            changed = true;
          }
        });
        if (!changed && fileExists && !read.wasCorrupt) return;
        if ((!fileExists || read.wasCorrupt) && merged.isEmpty) return;

        final tmp = File('${f.path}.${_uuid.v4()}.tmp');
        try {
          await tmp.writeAsString(jsonEncode(merged), flush: true);
          await tmp.rename(f.path);
          await _excludeFromBackup(f.path);
        } catch (e) {
          AppLogger.warn('Storage', 'Failed to write quotes cache temp file', e);
          if (await tmp.exists()) await tmp.delete();
        }
      } catch (e) {
        AppLogger.warn('Storage', 'Failed to save quotes cache', e);
      }
    });
  }

  /// Loads locally cached FX rates into [client.exchangeRates] (kept outside the
  /// `.portfolio` XML file to preserve 100% Portfolio Performance Desktop schema compatibility).
  Future<void> hydrateFxRatesCache(PortfolioClient client) async {
    try {
      final f = await _fxCacheFile();
      if (!await f.exists()) return;
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      raw.forEach((pair, seriesVal) {
        if (seriesVal is Map<String, dynamic>) {
          final batch = <DateTime, double>{};
          seriesVal.forEach((dateStr, rateVal) {
            final dt = DateTime.tryParse(dateStr);
            if (dt != null && rateVal is num && rateVal.isFinite && rateVal > 0) {
              batch[DateTime(dt.year, dt.month, dt.day)] = rateVal.toDouble();
            }
          });
          if (batch.isNotEmpty) {
            client.setExchangeRateSeries(pair, batch, overwriteExisting: false);
          }
        }
      });
    } catch (e) {
      AppLogger.warn('Storage', 'Failed to hydrate FX cache', e);
    }
  }

  /// Merges fetched FX rates into the separate local cache file (`fx_rates_cache.json`)
  /// atomically via a unique temp file so other portfolios' pairs are never overwritten.
  Future<void> saveFxRatesCache(PortfolioClient client) async {
    if (client.exchangeRates.isEmpty) return;
    await _enqueueRegistry(() async {
      try {
        final f = await _fxCacheFile();
        final merged = <String, Map<String, double>>{};
        final read = await _readJsonMapOrQuarantine(f, 'fx_rates_cache.json');
        final existing = read.data;
        if (existing != null) {
          existing.forEach((pair, val) {
            if (val is Map<String, dynamic>) {
              final normPair = PortfolioClient.normalizeFxPairKey(pair);
              final target = merged.putIfAbsent(normPair, () => {});
              for (final e in val.entries) {
                if (e.value is num) {
                  final d = (e.value as num).toDouble();
                  if (d.isFinite && d > 0) {
                    target[e.key] = d;
                  }
                }
              }
            }
          });
        }
        final clientRates = client.exchangeRates;
        clientRates.forEach((pair, map) {
          final normPair = PortfolioClient.normalizeFxPairKey(pair);
          final target = merged.putIfAbsent(normPair, () => {});
          final invPair = PortfolioClient.inverseFxPairKey(normPair);
          final mergedInv = invPair != null ? merged[invPair] : null;
          final clientInv = invPair != null ? clientRates[invPair] : null;
          map.forEach((dt, rate) {
            if (!rate.isFinite || rate <= 0) return;
            final iso =
                '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
            target[iso] = rate;
            if (mergedInv != null &&
                mergedInv.containsKey(iso) &&
                (clientInv == null || !clientInv.containsKey(dt))) {
              mergedInv[iso] = 1.0 / rate;
            }
          });
        });
        final tmp = File('${f.path}.${_uuid.v4()}.tmp');
        try {
          await tmp.writeAsString(jsonEncode(merged), flush: true);
          await tmp.rename(f.path);
        } catch (e) {
          AppLogger.warn('Storage', 'Failed to write FX cache temp file', e);
          if (await tmp.exists()) await tmp.delete();
        }
      } catch (e) {
        AppLogger.warn('Storage', 'Failed to save FX cache', e);
      }
    });
  }

  Future<(PortfolioFileEntry, PortfolioClient)> importBytes({
    required String displayName,
    required Uint8List bytes,
    String? password,
    String? driveFileId,
    String? safUri,
    String? webdavHref,
    String? webdavEtag,
    String? driveMd5,
    String? webdavMd5,
    DateTime? driveModifiedTime,
  }) async {
    final decoded = await decodePortfolioInIsolate(bytes, password: password);
    await hydrateFxRatesCache(decoded.client);
    await hydrateQuotesCache(decoded.client);
    final appRoot = await _appRootDir();
    final dir = await _portfoliosDir();
    final id = _uuid.v4();
    final ext = decoded.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
    final filePath = p.join(dir.path, 'pp_$id$ext');
    await File(filePath).writeAsBytes(bytes, flush: true);
    await _excludeFromBackup(filePath);
    final contentMd5 = md5.convert(bytes).toString();

    final entry = PortfolioFileEntry(
      id: id,
      name: displayName,
      localPath: filePath,
      relativePath: _computeRelativePath(filePath, appRoot),
      format: decoded.format,
      zipEntryName: decoded.zipEntryName,
      driveFileId: driveFileId,
      safUri: safUri,
      lastKnownSafSha256: safUri != null ? sha256.convert(bytes).toString() : null,
      webdavHref: webdavHref,
      webdavEtag: webdavEtag,
      localMd5: contentMd5,
      driveLastSyncedMd5: driveFileId != null ? (driveMd5 ?? contentMd5) : null,
      webdavLastSyncedMd5: webdavHref != null ? (webdavMd5 ?? contentMd5) : null,
      lastSyncedRemoteModified: driveModifiedTime,
      lastModifiedLocal: DateTime.now(),
      safDirty: false,
    );

    await _mutateRegistry((entries) => [...entries, entry]);
    await setActivePortfolioId(entry.id);
    return (entry, decoded.client);
  }

  Future<bool> _hasExternalSafConflict(PortfolioFileEntry current) async {
    if (current.safUri == null || current.lastKnownSafSha256 == null) return false;
    final currentExternal = await _readSafUri(current.safUri!);
    if (currentExternal == null || currentExternal.isEmpty) {
      AppLogger.warn(
        'Storage',
        'SAF preflight read returned null/empty for ${current.id}; failing closed as conflict',
      );
      return true;
    }
    final currentHash = sha256.convert(currentExternal).toString();
    return currentHash != current.lastKnownSafSha256;
  }

  Future<void> _restoreLocalFromBackup(File? backupFile, String targetPath) async {
    if (backupFile == null || !await backupFile.exists()) return;
    final rollbackTmp = File('$targetPath.${_uuid.v4()}.rollback.tmp');
    try {
      await backupFile.copy(rollbackTmp.path);
      await rollbackTmp.rename(targetPath);
      await _excludeFromBackup(targetPath);
    } catch (e) {
      AppLogger.error('Storage', 'Failed to restore local file from backup after SAF error', e);
      if (await rollbackTmp.exists()) {
        try {
          await rollbackTmp.delete();
        } catch (_) {}
      }
    }
  }

  /// Updates metadata fields of [entryId] atomically inside the serialized registry queue.
  Future<PortfolioFileEntry?> updateEntryMetadata(
    String entryId,
    PortfolioFileEntry Function(PortfolioFileEntry current) updater,
  ) async {
    PortfolioFileEntry? result;
    await _mutateRegistry((entries) {
      final idx = entries.indexWhere((e) => e.id == entryId);
      if (idx >= 0) {
        result = updater(entries[idx]);
        entries[idx] = result!;
      }
      return entries;
    });
    return result;
  }

  Future<DecodedPortfolio> loadFromEntry(
    PortfolioFileEntry entry, {
    String? password,
    bool createBackupBeforeSafOverwrite = false,
    bool resetUnsyncedOnSafReload = false,
    bool skipSafRead = false,
  }) async {
    final initialEntry = await _readLatestEntry(entry);
    Uint8List bytes;
    // If linked to an Android SAF document URI (Syncthing, Nextcloud, Drive app, etc.),
    // read the latest bytes directly from the SAF URI and keep local cache + baseline hash in sync.
    // When `safDirty` is true (e.g., after an offline edit or failed SAF write) and the external SAF
    // document diverges from the local cache, NEVER silently overwrite local edits — raise a
    // SafConflictException unless the caller explicitly requested a reload (`resetUnsyncedOnSafReload`).
    String? updatedSafHash;
    bool clearSafDirtyBecauseIdentical = false;
    if (initialEntry.safUri != null && !skipSafRead) {
      Uint8List? safBytes;
      try {
        safBytes = await _readSafUri(initialEntry.safUri!);
      } catch (e) {
        AppLogger.warn('Storage', 'SAF read failed on load; falling back to local cache', e);
      }
      if (safBytes != null && safBytes.isNotEmpty) {
        final safHash = sha256.convert(safBytes).toString();
        if (initialEntry.safDirty && !resetUnsyncedOnSafReload) {
          final localFile = File(initialEntry.localPath);
          if (await localFile.exists()) {
            final localBytes = await localFile.readAsBytes();
            final localHash = sha256.convert(localBytes).toString();
            if (safHash != localHash) {
              throw SafConflictException(
                entry: initialEntry,
                message: currentAppL10n.dataSafConflictMessage,
              );
            }
            clearSafDirtyBecauseIdentical = true;
          }
        }
        bytes = safBytes;
        updatedSafHash = safHash;
      } else {
        bytes = await File(initialEntry.localPath).readAsBytes();
      }
    } else {
      bytes = await File(initialEntry.localPath).readAsBytes();
    }
    // Decode & validate off the UI thread BEFORE overwriting localPath or rotating
    // `.bak` snapshots, so a corrupted SAF file or wrong password never clobbers
    // the local cache or rotates out the last known-good backup!
    final decoded = await decodePortfolioInIsolate(bytes, password: password);
    await hydrateFxRatesCache(decoded.client);
    await hydrateQuotesCache(decoded.client);

    if (updatedSafHash != null) {
      // Serialize local cache overwrite AND TOCTOU re-verification through _enqueueWrite
      // so loadFromEntry can never race with a concurrent saveClient or deleteEntry.
      await _enqueueWrite(entry.id, () async {
        if (_deletedEntryIds.contains(entry.id)) return;
        final current = await _findRawEntryInRegistry(entry.id);
        if (current == null) return;

        bool identicalUnderLock = clearSafDirtyBecauseIdentical;
        if (!resetUnsyncedOnSafReload) {
          final localFile = File(current.localPath);
          if (current.safDirty) {
            if (await localFile.exists()) {
              final localBytes = await localFile.readAsBytes();
              final localHash = sha256.convert(localBytes).toString();
              if (updatedSafHash != localHash) {
                throw SafConflictException(
                  entry: current,
                  message: currentAppL10n.dataSafConflictMessage,
                );
              }
              identicalUnderLock = true;
            }
          } else if (current.lastKnownSafSha256 != initialEntry.lastKnownSafSha256 &&
              updatedSafHash != current.lastKnownSafSha256) {
            // A concurrent write updated both localPath and SAF while we were decoding stale SAF bytes.
            throw SafConflictException(
              entry: current,
              message: currentAppL10n.dataSafConflictMessage,
            );
          }
        }

        final desiredExt = decoded.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
        final newLocalPath = p.extension(current.localPath).toLowerCase() == desiredExt
            ? current.localPath
            : p.setExtension(current.localPath, desiredExt);
        final appRoot = await _appRootDir();
        final newRelativePath = _computeRelativePath(newLocalPath, appRoot);
        final oldFile = File(current.localPath);

        bool diskMatchesSaf = identicalUnderLock;
        if (!diskMatchesSaf &&
            newLocalPath == current.localPath &&
            await oldFile.exists()) {
          final localBytes = await oldFile.readAsBytes();
          diskMatchesSaf = sha256.convert(localBytes).toString() == updatedSafHash;
        }

        bool localCacheRefreshed = diskMatchesSaf && newLocalPath == current.localPath;
        if (!localCacheRefreshed) {
          if ((createBackupBeforeSafOverwrite || updatedSafHash != current.lastKnownSafSha256) &&
              await oldFile.exists()) {
            await _createBackup(current.id, oldFile);
          }
          final tmp = File('$newLocalPath.${_uuid.v4()}.tmp');
          try {
            await tmp.writeAsBytes(bytes, flush: true);
            await tmp.rename(newLocalPath);
            await _excludeFromBackup(newLocalPath);
            localCacheRefreshed = true;
          } catch (e) {
            AppLogger.warn('Storage', 'Failed to refresh local cache from SAF', e);
            if (await tmp.exists()) {
              try {
                await tmp.delete();
              } catch (_) {}
            }
            if (resetUnsyncedOnSafReload) rethrow;
          }
        }

        if (!localCacheRefreshed) return;

        final newLocalMd5 = md5.convert(bytes).toString();
        if (updatedSafHash != current.lastKnownSafSha256 ||
            resetUnsyncedOnSafReload ||
            identicalUnderLock ||
            newLocalMd5 != current.localMd5 ||
            decoded.format != current.format ||
            decoded.zipEntryName != current.zipEntryName ||
            newLocalPath != current.localPath) {
          await updateEntryMetadata(
            current.id,
            (curr) => curr.copyWith(
              format: decoded.format,
              zipEntryName: decoded.zipEntryName,
              clearZipEntryName: decoded.zipEntryName == null,
              localPath: newLocalPath,
              relativePath: newRelativePath,
              localMd5: newLocalMd5,
              lastKnownSafSha256: updatedSafHash,
              safDirty: (resetUnsyncedOnSafReload || identicalUnderLock) ? false : curr.safDirty,
              lastModifiedLocal:
                  resetUnsyncedOnSafReload ? DateTime.now() : curr.lastModifiedLocal,
            ),
          );
          if (newLocalPath != current.localPath && await oldFile.exists()) {
            try {
              await oldFile.delete();
            } catch (e) {
              AppLogger.warn('Storage', 'Failed to remove old cache file after SAF format change', e);
            }
          }
        }
      });
    } else if ((decoded.format != initialEntry.format ||
            decoded.zipEntryName != initialEntry.zipEntryName ||
            initialEntry.localMd5 == null) &&
        !_deletedEntryIds.contains(entry.id)) {
      final loadedMd5 = md5.convert(bytes).toString();
      await updateEntryMetadata(
        entry.id,
        (curr) => curr.copyWith(
          format: decoded.format,
          zipEntryName: decoded.zipEntryName,
          clearZipEntryName: decoded.zipEntryName == null,
          localMd5: curr.localMd5 ?? loadedMd5,
        ),
      );
    }
    return decoded;
  }

  /// Atomically replaces the local file bytes (e.g., on Google Drive/WebDAV download) through
  /// the serialized per-entry write queue after creating a local `.bak` snapshot.
  /// If [expectedLocalMd5] is provided, verifies the on-disk file still matches that MD5
  /// under the write lock before overwriting (prevents TOCTOU clobbering of concurrent edits).
  Future<PortfolioFileEntry> replaceFileBytesAtomic(
    PortfolioFileEntry entry,
    Uint8List bytes, {
    required PortfolioFileFormat format,
    String? zipEntryName,
    bool clearZipEntryName = false,
    String? driveFileId,
    String? webdavHref,
    String? webdavEtag,
    bool clearWebdavEtag = false,
    String? driveLastSyncedMd5,
    String? webdavLastSyncedMd5,
    DateTime? lastSyncedRemoteModified,
    String? expectedLocalMd5,
    bool forceOverwriteSaf = false,
  }) {
    return _enqueueWrite(entry.id, () async {
      _ensureNotDeleted(entry.id);
      final current = await _readLatestEntry(entry);
      final oldFile = File(current.localPath);
      if (expectedLocalMd5 != null && await oldFile.exists()) {
        final existingBytes = await oldFile.readAsBytes();
        final actualMd5 = md5.convert(existingBytes).toString();
        if (actualMd5 != expectedLocalMd5) {
          throw const LocalFileChangedException(
            'Local portfolio file changed concurrently before remote replace.',
          );
        }
      }

      if (current.safUri != null && !forceOverwriteSaf && await _hasExternalSafConflict(current)) {
        throw SafConflictException(
          entry: current,
          message: currentAppL10n.dataSafConflictMessage,
        );
      }

      final desiredExt = format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
      final newLocalPath = p.extension(current.localPath).toLowerCase() == desiredExt
          ? current.localPath
          : p.setExtension(current.localPath, desiredExt);
      final appRoot = await _appRootDir();
      final newRelativePath = _computeRelativePath(newLocalPath, appRoot);

      final tmpFile = File('$newLocalPath.${_uuid.v4()}.tmp');
      File? backupFile;
      bool localRenamed = false;
      String? newSafHash = current.lastKnownSafSha256;
      bool safSyncFailed = false;
      try {
        await tmpFile.writeAsBytes(bytes, flush: true);
        if (await oldFile.exists()) {
          backupFile = await _createBackup(current.id, oldFile);
        }
        await tmpFile.rename(newLocalPath);
        localRenamed = true;
        await _excludeFromBackup(newLocalPath);

        if (current.safUri != null) {
          final synced = await _writeSafUri(current.safUri!, bytes);
          if (synced) {
            newSafHash = sha256.convert(bytes).toString();
          } else {
            safSyncFailed = true;
            AppLogger.warn(
              'Storage',
              'SAF write returned false during atomic replace; marking SAF dirty',
            );
          }
        }
      } catch (_) {
        if (await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
        if (localRenamed) {
          if (newLocalPath != current.localPath) {
            final newFile = File(newLocalPath);
            if (await newFile.exists()) {
              try {
                await newFile.delete();
              } catch (_) {}
            }
          } else {
            await _restoreLocalFromBackup(backupFile, current.localPath);
          }
        }
        rethrow;
      }

      final newLocalMd5 = md5.convert(bytes).toString();
      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        updated = base.copyWith(
          format: format,
          zipEntryName: clearZipEntryName ? null : (zipEntryName ?? base.zipEntryName),
          clearZipEntryName: clearZipEntryName,
          localPath: newLocalPath,
          relativePath: newRelativePath,
          localMd5: newLocalMd5,
          driveFileId: driveFileId ?? base.driveFileId,
          lastKnownSafSha256: newSafHash ?? base.lastKnownSafSha256,
          webdavHref: webdavHref ?? base.webdavHref,
          webdavEtag: clearWebdavEtag ? null : (webdavEtag ?? base.webdavEtag),
          clearWebdavEtag: clearWebdavEtag,
          driveLastSyncedMd5: driveLastSyncedMd5 ?? base.driveLastSyncedMd5,
          webdavLastSyncedMd5: webdavLastSyncedMd5 ?? base.webdavLastSyncedMd5,
          lastSyncedRemoteModified: lastSyncedRemoteModified ?? base.lastSyncedRemoteModified,
          lastModifiedLocal: DateTime.now(),
          safDirty: base.safUri != null ? safSyncFailed : false,
        );
        if (idx >= 0) {
          entries[idx] = updated;
        } else {
          entries.add(updated);
        }
        return entries;
      });

      if (newLocalPath != current.localPath && await oldFile.exists()) {
        try {
          await oldFile.delete();
        } catch (e) {
          AppLogger.warn('Storage', 'Failed to remove old file after atomic replace rename', e);
        }
      }
      return updated;
    });
  }

  /// Writes the updated [PortfolioClient] to disk after creating a rotating `.bak` backup.
  /// Serialized per portfolio ID with unique temp filenames so concurrent saves/syncs
  /// can never race on `.tmp`. Heavy XML/Protobuf + PBKDF2/AES-256 runs in Isolate.run.
  /// Commits local backup & rename BEFORE writing external SAF (rolling back local disk
  /// on thrown SAF errors) so local I/O errors can never leave SAF mutated ahead of disk.
  Future<PortfolioFileEntry> saveClient(
    PortfolioFileEntry entry,
    PortfolioClient client, {
    String? password,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) {
    return _enqueueWrite(entry.id, () async {
      _ensureNotDeleted(entry.id);
      final current = await _readLatestEntry(entry);
      final targetFile = File(current.localPath);

      final format = current.format;
      final sidecarSnapshots = includeCachedQuotes
          ? [
              for (final sec in client.securities)
                (sec: sec, snap: sec.captureSidecarPersistenceSnapshot()),
            ]
          : null;
      final bytes = await encodePortfolioInIsolate(
        client,
        format,
        password: password,
        zipEntryName: current.zipEntryName,
        includeCachedQuotes: includeCachedQuotes,
      );
      _ensureNotDeleted(current.id);
      final newLocalMd5 = md5.convert(bytes).toString();

      final tmpFile = File('${current.localPath}.${_uuid.v4()}.tmp');
      File? backupFile;
      bool localRenamed = false;
      bool syncedViaSaf = false;
      String? newSafHash = current.lastKnownSafSha256;
      try {
        await tmpFile.writeAsBytes(bytes, flush: true);

        if (current.safUri != null &&
            !forceOverwriteSaf &&
            await _hasExternalSafConflict(current)) {
          // External SAF conflict: commit local copy cleanly so both memory and disk
          // hold the user's edit while the conflict resolution dialog is presented.
          if (await targetFile.exists()) {
            await _createBackup(current.id, targetFile);
          }
          await saveFxRatesCache(client);
          await tmpFile.rename(current.localPath);
          await _excludeFromBackup(current.localPath);
          if (sidecarSnapshots != null) {
            for (final item in sidecarSnapshots) {
              item.sec.markSidecarSnapshotPersisted(item.snap);
            }
          }
          late PortfolioFileEntry conflictEntry;
          await _mutateRegistry((entries) {
            final idx = entries.indexWhere((e) => e.id == current.id);
            final base = idx >= 0 ? entries[idx] : current;
            conflictEntry = base.copyWith(
              localMd5: newLocalMd5,
              lastModifiedLocal: DateTime.now(),
              safDirty: true,
            );
            if (idx >= 0) entries[idx] = conflictEntry;
            return entries;
          });
          throw SafConflictException(
            entry: conflictEntry,
            message: currentAppL10n.dataSafConflictMessage,
          );
        }

        if (await targetFile.exists()) {
          backupFile = await _createBackup(current.id, targetFile);
        }
        await saveFxRatesCache(client);
        await tmpFile.rename(current.localPath);
        localRenamed = true;
        await _excludeFromBackup(current.localPath);

        if (current.safUri != null) {
          syncedViaSaf = await _writeSafUri(current.safUri!, bytes);
          if (syncedViaSaf) {
            newSafHash = sha256.convert(bytes).toString();
          }
        }
      } catch (e) {
        if (await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
        if (localRenamed && e is! SafConflictException) {
          await _restoreLocalFromBackup(backupFile, current.localPath);
        }
        rethrow;
      }

      if (sidecarSnapshots != null) {
        for (final item in sidecarSnapshots) {
          item.sec.markSidecarSnapshotPersisted(item.snap);
        }
      }

      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        updated = base.copyWith(
          localMd5: newLocalMd5,
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          safDirty: base.safUri != null ? !syncedViaSaf : false,
        );
        if (idx >= 0) {
          entries[idx] = updated;
        } else {
          entries.add(updated);
        }
        return entries;
      });
      return updated;
    });
  }

  /// Atomically converts [entry] to [targetFormat], updating the local filename
  /// extension (`.xml` vs `.portfolio`) to match the payload format.
  ///
  /// Verifies external SAF conflict and completes local backup + rename BEFORE
  /// writing to SAF (rolling back local disk if SAF fails), so neither local I/O
  /// errors nor SAF errors leave disk, SAF, and registry out of sync.
  Future<PortfolioFileEntry> convertEntryFormat(
    PortfolioFileEntry entry,
    PortfolioClient client, {
    required PortfolioFileFormat targetFormat,
    String? password,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) {
    return _enqueueWrite(entry.id, () async {
      _ensureNotDeleted(entry.id);
      final current = await _readLatestEntry(entry);
      final samePayloadFamily =
          current.format.isProtobuf == targetFormat.isProtobuf &&
          current.format != PortfolioFileFormat.xml &&
          targetFormat != PortfolioFileFormat.xml;
      final nextZipEntryName = samePayloadFamily ? current.zipEntryName : null;
      final sidecarSnapshots = includeCachedQuotes
          ? [
              for (final sec in client.securities)
                (sec: sec, snap: sec.captureSidecarPersistenceSnapshot()),
            ]
          : null;
      final bytes = await encodePortfolioInIsolate(
        client,
        targetFormat,
        password: password,
        zipEntryName: nextZipEntryName,
        includeCachedQuotes: includeCachedQuotes,
      );
      _ensureNotDeleted(current.id);

      final desiredExt = targetFormat == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
      final newLocalPath = p.extension(current.localPath).toLowerCase() == desiredExt
          ? current.localPath
          : p.setExtension(current.localPath, desiredExt);
      final appRoot = await _appRootDir();
      final newRelativePath = _computeRelativePath(newLocalPath, appRoot);

      final tmpFile = File('$newLocalPath.${_uuid.v4()}.tmp');
      File? backupFile;
      bool localRenamed = false;
      bool syncedViaSaf = false;
      String? newSafHash = current.lastKnownSafSha256;
      final oldFile = File(current.localPath);

      try {
        await tmpFile.writeAsBytes(bytes, flush: true);

        if (current.safUri != null &&
            !forceOverwriteSaf &&
            await _hasExternalSafConflict(current)) {
          throw SafConflictException(
            entry: current,
            message: currentAppL10n.dataSafConflictMessage,
          );
        }

        if (await oldFile.exists()) {
          backupFile = await _createBackup(current.id, oldFile);
        }

        await saveFxRatesCache(client);
        await tmpFile.rename(newLocalPath);
        localRenamed = true;
        await _excludeFromBackup(newLocalPath);

        if (current.safUri != null) {
          syncedViaSaf = await _writeSafUri(current.safUri!, bytes);
          if (!syncedViaSaf) {
            throw FileSystemException(
              'Failed to write converted portfolio to SAF URI',
              current.safUri,
            );
          }
          newSafHash = sha256.convert(bytes).toString();
        }
      } catch (_) {
        if (await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
        }
        if (localRenamed) {
          if (newLocalPath != current.localPath) {
            final newFile = File(newLocalPath);
            if (await newFile.exists()) {
              try {
                await newFile.delete();
              } catch (_) {}
            }
          } else {
            await _restoreLocalFromBackup(backupFile, current.localPath);
          }
        }
        rethrow;
      }

      if (sidecarSnapshots != null) {
        for (final item in sidecarSnapshots) {
          item.sec.markSidecarSnapshotPersisted(item.snap);
        }
      }

      final newLocalMd5 = md5.convert(bytes).toString();
      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        updated = base.copyWith(
          format: targetFormat,
          zipEntryName: nextZipEntryName,
          clearZipEntryName: nextZipEntryName == null,
          localPath: newLocalPath,
          relativePath: newRelativePath,
          localMd5: newLocalMd5,
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          safDirty: base.safUri != null ? !syncedViaSaf : false,
        );
        if (idx >= 0) {
          entries[idx] = updated;
        } else {
          entries.add(updated);
        }
        return entries;
      });

      if (newLocalPath != current.localPath && await oldFile.exists()) {
        try {
          await oldFile.delete();
        } catch (e) {
          AppLogger.warn('Storage', 'Failed to remove old file after extension rename', e);
        }
      }

      return updated;
    });
  }

  Future<PortfolioFileEntry> renameEntry(
    PortfolioFileEntry entry,
    String newName,
  ) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return entry;
    PortfolioFileEntry updated = entry.copyWith(name: trimmed);
    await _mutateRegistry((entries) {
      final idx = entries.indexWhere((e) => e.id == entry.id);
      if (idx >= 0) {
        updated = entries[idx].copyWith(name: trimmed);
        entries[idx] = updated;
      }
      return entries;
    });
    return updated;
  }

  Future<void> deleteEntry(PortfolioFileEntry entry) {
    _deletedEntryIds.add(entry.id);
    return _enqueueWrite(entry.id, () async {
      PortfolioFileEntry? latest;
      await _mutateRegistry((entries) {
        for (final e in entries) {
          if (e.id == entry.id) {
            latest = e;
            break;
          }
        }
        entries.removeWhere((e) => e.id == entry.id);
        return entries;
      });
      final pathsToDelete = <String>{
        entry.localPath,
        if (latest != null) latest!.localPath,
      };
      for (final path in pathsToDelete) {
        final f = File(path);
        if (await f.exists()) await f.delete();
      }
      // Clean up orphaned rotating `.bak` backups for this portfolio
      final backups = await listBackupsFor(entry.id);
      for (final b in backups) {
        if (await b.exists()) await b.delete();
      }
    });
  }

  Future<String> computeLocalMd5(PortfolioFileEntry entry) async {
    final bytes = await File(entry.localPath).readAsBytes();
    return md5.convert(bytes).toString();
  }

  /// Reads the freshest [PortfolioFileEntry], file bytes, and MD5 strictly serialized
  /// through the per-entry write queue so sync never hashes pre-save disk bytes while
  /// a local save is in flight.
  Future<(PortfolioFileEntry, Uint8List, String)> readLatestEntryAndBytesMd5(
    PortfolioFileEntry fallback,
  ) {
    return _enqueueWrite(fallback.id, () async {
      _ensureNotDeleted(fallback.id);
      final current = await _readLatestEntry(fallback);
      final bytes = await File(current.localPath).readAsBytes();
      final digest = md5.convert(bytes).toString();
      return (current, bytes, digest);
    });
  }

  /// Reads the external bytes of a SAF-linked [PortfolioFileEntry] non-destructively
  /// (never modifies local disk state, metadata, or backups).
  Future<Uint8List?> readExternalSafBytes(PortfolioFileEntry entry) async {
    final latest = await _readLatestEntry(entry);
    final uri = latest.safUri;
    if (uri == null) return null;
    return _readSafUri(uri);
  }

  /// Saves [bytes] as a standalone unlinked local portfolio entry in the registry
  /// without switching the active portfolio or modifying cloud/SAF links.
  Future<PortfolioFileEntry> saveLocalCopyFromBytes({
    required String displayName,
    required Uint8List bytes,
    required PortfolioFileFormat format,
    String? zipEntryName,
  }) async {
    final appRoot = await _appRootDir();
    final dir = await _portfoliosDir();
    final id = _uuid.v4();
    final ext = format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
    final filePath = p.join(dir.path, 'pp_$id$ext');
    final tmpPath = '$filePath.${_uuid.v4()}.tmp';
    final tmpFile = File(tmpPath);
    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      await tmpFile.rename(filePath);
      await _excludeFromBackup(filePath);
    } catch (_) {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
      rethrow;
    }

    final entry = PortfolioFileEntry(
      id: id,
      name: displayName,
      localPath: filePath,
      relativePath: _computeRelativePath(filePath, appRoot),
      format: format,
      zipEntryName: zipEntryName,
      localMd5: md5.convert(bytes).toString(),
      lastModifiedLocal: DateTime.now(),
    );
    await _mutateRegistry((entries) => [...entries, entry]);
    return entry;
  }

  Future<List<File>> listBackupsFor(String entryId) async {
    final bDir = await _backupsDir();
    final files = await bDir
        .list()
        .where(
          (e) =>
              e is File &&
              p.basename(e.path).startsWith('${entryId}_') &&
              p.basename(e.path).endsWith('.bak'),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Creates an explicit local snapshot backup of [entry] (same rotating pool of 5),
  /// serialized through `_enqueueWrite` so it can never race with saves, renames, or deletes.
  Future<File?> createManualBackup(PortfolioFileEntry entry) {
    return _enqueueWrite(entry.id, () async {
      _ensureNotDeleted(entry.id);
      final current = await _readLatestEntry(entry);
      final target = File(current.localPath);
      if (!await target.exists()) return null;
      return _createBackup(current.id, target);
    });
  }

  /// Restores [backupFile] onto [entry.localPath] after safely backing up the current file first.
  Future<(PortfolioFileEntry, DecodedPortfolio)> restoreBackup(
    PortfolioFileEntry entry,
    File backupFile, {
    String? password,
    bool forceOverwriteSaf = false,
  }) {
    return _enqueueWrite(entry.id, () async {
      _ensureNotDeleted(entry.id);
      final current = await _readLatestEntry(entry);
      final bDir = await _backupsDir();
      final backupParent = p.canonicalize(p.dirname(backupFile.path));
      final backupsRoot = p.canonicalize(bDir.path);
      if (backupParent == backupsRoot &&
          !p.basename(backupFile.path).startsWith('${current.id}_')) {
        throw ArgumentError(
          'Refusing to restore snapshot "${p.basename(backupFile.path)}" '
          'belonging to another portfolio onto "${current.name}".',
        );
      }
      final backupBytes = await backupFile.readAsBytes();
      // Validate backup decodes cleanly off the UI thread before touching active file
      final decoded = await decodePortfolioInIsolate(backupBytes, password: password);
      _ensureNotDeleted(current.id);
      await hydrateFxRatesCache(decoded.client);
      await hydrateQuotesCache(decoded.client);

      if (current.safUri != null && !forceOverwriteSaf && await _hasExternalSafConflict(current)) {
        throw SafConflictException(
          entry: current,
          message: currentAppL10n.dataSafConflictMessage,
        );
      }

      final desiredExt = decoded.format == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
      final newLocalPath = p.extension(current.localPath).toLowerCase() == desiredExt
          ? current.localPath
          : p.setExtension(current.localPath, desiredExt);
      final appRoot = await _appRootDir();
      final newRelativePath = _computeRelativePath(newLocalPath, appRoot);

      final oldFile = File(current.localPath);
      if (await oldFile.exists()) {
        await _createBackup(current.id, oldFile);
      }

      final tmpFile = File('$newLocalPath.${_uuid.v4()}.tmp');
      try {
        await tmpFile.writeAsBytes(backupBytes, flush: true);
        await tmpFile.rename(newLocalPath);
        await _excludeFromBackup(newLocalPath);
      } catch (_) {
        if (await tmpFile.exists()) await tmpFile.delete();
        rethrow;
      }

      String? newSafHash = current.lastKnownSafSha256;
      bool syncedViaSaf = false;
      if (current.safUri != null) {
        try {
          syncedViaSaf = await _writeSafUri(current.safUri!, backupBytes);
          if (syncedViaSaf) {
            newSafHash = sha256.convert(backupBytes).toString();
          }
        } catch (e) {
          AppLogger.warn('Storage', 'SAF write failed during backup restore; local file restored', e);
        }
      }

      final newLocalMd5 = md5.convert(backupBytes).toString();
      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        updated = base.copyWith(
          format: decoded.format,
          zipEntryName: decoded.zipEntryName,
          clearZipEntryName: decoded.zipEntryName == null,
          localPath: newLocalPath,
          relativePath: newRelativePath,
          localMd5: newLocalMd5,
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          safDirty: base.safUri != null ? !syncedViaSaf : false,
        );
        if (idx >= 0) {
          entries[idx] = updated;
        } else {
          entries.add(updated);
        }
        return entries;
      });
      if (newLocalPath != current.localPath && await oldFile.exists()) {
        try {
          await oldFile.delete();
        } catch (e) {
          AppLogger.warn('Storage', 'Failed to remove old file after backup restore rename', e);
        }
      }
      return (updated, decoded);
    });
  }

  Future<File> _createBackup(String entryId, File source) async {
    final bDir = await _backupsDir();
    final nowMicros = DateTime.now().toUtc().microsecondsSinceEpoch;
    final effectiveMicros =
        nowMicros > _lastBackupEpochMicros ? nowMicros : _lastBackupEpochMicros + 1;
    _lastBackupEpochMicros = effectiveMicros;
    final utc = DateTime.fromMicrosecondsSinceEpoch(effectiveMicros, isUtc: true);
    final fractionalMicros =
        (utc.millisecond * 1000 + utc.microsecond).toString().padLeft(6, '0');
    final ts = '${utc.year.toString().padLeft(4, '0')}-'
        '${utc.month.toString().padLeft(2, '0')}-'
        '${utc.day.toString().padLeft(2, '0')}T'
        '${utc.hour.toString().padLeft(2, '0')}-'
        '${utc.minute.toString().padLeft(2, '0')}-'
        '${utc.second.toString().padLeft(2, '0')}-'
        '${fractionalMicros}Z';
    final backupPath = p.join(bDir.path, '${entryId}_$ts.bak');
    final tmpFile = File(p.join(bDir.path, '.${_uuid.v4()}.bak.tmp'));
    final File created;
    try {
      final bytes = await source.readAsBytes();
      await tmpFile.writeAsBytes(bytes, flush: true);
      created = await tmpFile.rename(backupPath);
      await _excludeFromBackup(created.path);
    } catch (_) {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
      rethrow;
    }

    // Rotate old backups
    final existing = await listBackupsFor(entryId);
    if (existing.length > maxBackupsPerFile) {
      for (final old in existing.sublist(maxBackupsPerFile)) {
        if (await old.exists()) await old.delete();
      }
    }
    return created;
  }
}
