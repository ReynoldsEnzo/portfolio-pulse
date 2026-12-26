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
  final String? lastSyncedMd5;
  final DateTime? lastSyncedRemoteModified;
  final DateTime lastModifiedLocal;
  final bool hasUnsyncedChanges;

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
    this.lastSyncedMd5,
    this.lastSyncedRemoteModified,
    required this.lastModifiedLocal,
    this.hasUnsyncedChanges = false,
  });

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
    String? lastSyncedMd5,
    DateTime? lastSyncedRemoteModified,
    DateTime? lastModifiedLocal,
    bool? hasUnsyncedChanges,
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
      lastSyncedMd5: lastSyncedMd5 ?? this.lastSyncedMd5,
      lastSyncedRemoteModified: lastSyncedRemoteModified ?? this.lastSyncedRemoteModified,
      lastModifiedLocal: lastModifiedLocal ?? this.lastModifiedLocal,
      hasUnsyncedChanges: hasUnsyncedChanges ?? this.hasUnsyncedChanges,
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
        'lastSyncedMd5': lastSyncedMd5,
        'lastSyncedRemoteModified': lastSyncedRemoteModified?.toIso8601String(),
        'lastModifiedLocal': lastModifiedLocal.toIso8601String(),
        'hasUnsyncedChanges': hasUnsyncedChanges,
      };

  factory PortfolioFileEntry.fromJson(Map<String, dynamic> j) => PortfolioFileEntry(
        id: j['id'] as String,
        name: j['name'] as String,
        localPath: j['localPath'] as String,
        relativePath: j['relativePath'] as String?,
        format: PortfolioFileFormat.values.firstWhere(
          (f) => f.name == (j['format'] as String?),
          orElse: () => PortfolioFileFormat.zip,
        ),
        zipEntryName: j['zipEntryName'] as String?,
        driveFileId: j['driveFileId'] as String?,
        safUri: j['safUri'] as String?,
        lastKnownSafSha256: j['lastKnownSafSha256'] as String?,
        webdavHref: j['webdavHref'] as String?,
        webdavEtag: j['webdavEtag'] as String?,
        lastSyncedMd5: j['lastSyncedMd5'] as String?,
        lastSyncedRemoteModified: j['lastSyncedRemoteModified'] != null
            ? DateTime.tryParse(j['lastSyncedRemoteModified'] as String)
            : null,
        lastModifiedLocal:
            DateTime.tryParse(j['lastModifiedLocal'] as String? ?? '') ?? DateTime.now(),
        hasUnsyncedChanges: j['hasUnsyncedChanges'] as bool? ?? false,
      );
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

  Future<(List<PortfolioFileEntry>, bool)> _readRebasedEntriesUnlocked() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_entriesKey);
    if (raw == null) return (<PortfolioFileEntry>[], false);
    final list = (jsonDecode(raw) as List<dynamic>)
        .map((e) => PortfolioFileEntry.fromJson(e as Map<String, dynamic>))
        .toList();
    if (list.isEmpty) return (list, false);

    final appRootDir = await _appRootDir();
    final portfoliosDir = await _portfoliosDir();
    final rebased = <PortfolioFileEntry>[];
    bool changed = false;
    for (final e in list) {
      final (resolved, didChange) = await _rebaseEntry(e, appRootDir, portfoliosDir);
      rebased.add(resolved);
      if (didChange) changed = true;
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
        final isSplitAdjustedCache = secData['splitAdjusted'] == true;
        bool overwriteLatestForSplit = false;
        bool staleSplitCacheSkipped = false;
        if (rawPrices is Map<String, dynamic> && canHydrateHist) {
          final batch = <DateTime, double>{};
          DateTime? earliestCacheDate;
          DateTime? newestCacheDate;
          rawPrices.forEach((dateStr, priceVal) {
            final dt = DateTime.tryParse(dateStr);
            if (dt != null && priceVal is num && priceVal > 0) {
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
            if (canHydrateYahooHist && sec.prices.isNotEmpty) {
              final existingByKey = <int, double>{
                for (final sp in sec.prices)
                  sp.date.year * 10000 + sp.date.month * 100 + sp.date.day: sp.value,
              };
              final overlapRatios = <double>[];
              for (final entry in batch.entries) {
                final k = entry.key.year * 10000 + entry.key.month * 100 + entry.key.day;
                final oldVal = existingByKey[k];
                if (oldVal != null && oldVal > 1e-9) {
                  overlapRatios.add(entry.value / oldVal);
                }
              }
              overlapRatios.sort();
              final double? medianRatio =
                  overlapRatios.isNotEmpty ? overlapRatios[overlapRatios.length ~/ 2] : null;
              final ratioThreshold =
                  LiveQuoteService.isYahooAdjustedCloseFeed(sec.feed) ? 0.001 : 0.15;
              final bool splitRatioDetected =
                  medianRatio != null && (medianRatio - 1.0).abs() > ratioThreshold;

              if (splitRatioDetected) {
                final cacheHasNewerDates =
                    newestCacheDate != null && newestCacheDate!.isAfter(sec.prices.last.date);
                if (isSplitAdjustedCache || cacheHasNewerDates) {
                  overwriteForSplit = true;
                  overwriteLatestForSplit = true;
                  // Rescale any even-older persisted points predating the cached history
                  // when overlapping ratios are consistent, preventing any residual cliff.
                  if (earliestCacheDate != null &&
                      overlapRatios.every((r) => (r / medianRatio - 1.0).abs() <= 0.10)) {
                    for (final sp in sec.prices) {
                      if (sp.date.isBefore(earliestCacheDate!)) {
                        final day = DateTime(sp.date.year, sp.date.month, sp.date.day);
                        batch.putIfAbsent(day, () => sp.value * medianRatio);
                      }
                    }
                  }
                } else {
                  // Desktop already updated `.portfolio` to post-split prices while the
                  // sidecar cache is stale pre-split — skip mixing mismatched cached quotes.
                  staleSplitCacheSkipped = true;
                }
              }
            }

            if (!staleSplitCacheSkipped) {
              sec.applyCachedPricesBatch(
                batch,
                overwriteExisting: overwriteForSplit,
                updateLatestFromNewest: false,
                isSplitAdjusted:
                    canHydrateYahooHist && (overwriteForSplit || isSplitAdjustedCache),
              );
            }
          }
        }

        final rawLatest = secData['latest'];
        if (!staleSplitCacheSkipped && rawLatest is Map<String, dynamic> && canHydrateLatest) {
          final dateStr = rawLatest['date'] as String?;
          final dt = dateStr != null ? DateTime.tryParse(dateStr) : null;
          final val = rawLatest['value'];
          if (dt != null && val is num && val > 0) {
            final day = DateTime(dt.year, dt.month, dt.day);
            final fetchedAtStr = rawLatest['fetchedAt'] as String?;
            final fetchedAt = fetchedAtStr != null ? DateTime.tryParse(fetchedAtStr) : null;
            final allowSameDay = overwriteLatestForSplit ||
                (fetchedAt != null &&
                    (sec.updatedAt == null || fetchedAt.isAfter(sec.updatedAt!)));
            sec.applyCachedLatestPrice(
              day,
              val.toDouble(),
              high: (rawLatest['high'] as num?)?.toDouble(),
              low: (rawLatest['low'] as num?)?.toDouble(),
              volume: (rawLatest['volume'] as num?)?.toInt(),
              fetchedAt: fetchedAt,
              allowSameDayOverwrite: allowSameDay,
            );
          }
        }
      }
    } catch (e) {
      AppLogger.warn('Storage', 'Failed to hydrate quotes cache', e);
    }
  }

  /// Merges sidecar-cached security quotes into `quotes_cache.json` atomically via a
  /// unique temp file so other portfolios' cached quotes are preserved and the master
  /// `.portfolio` file is not touched.
  Future<void> saveQuotesCache(
    PortfolioClient client, {
    Set<String>? securityUuids,
  }) async {
    final updates = <String, Map<String, dynamic>>{};
    for (final sec in client.securities) {
      if (securityUuids != null && !securityUuids.contains(sec.uuid)) continue;
      final exported = sec.exportCachedQuotesJson();
      if (exported != null) {
        updates[sec.uuid] = exported;
      }
    }
    if (updates.isEmpty) return;

    await _enqueueRegistry(() async {
      try {
        final f = await _quotesCacheFile();
        final merged = <String, Map<String, dynamic>>{};
        if (await f.exists()) {
          final existing = jsonDecode(await f.readAsString());
          if (existing is Map<String, dynamic>) {
            existing.forEach((uuid, val) {
              if (val is Map<String, dynamic>) {
                merged[uuid] = Map<String, dynamic>.from(val);
              }
            });
          }
        }

        updates.forEach((uuid, snapshot) {
          final target = merged.putIfAbsent(uuid, () => <String, dynamic>{});
          final newPrices = snapshot['prices'];
          final isSplitAdjusted = snapshot['splitAdjusted'] == true;
          if (newPrices is Map<String, dynamic>) {
            if (isSplitAdjusted) {
              // Replace any older pre-split cached points cleanly so stale 10x values
              // never remain mixed into `quotes_cache.json`.
              target['prices'] = Map<String, dynamic>.from(newPrices);
              target['splitAdjusted'] = true;
            } else {
              final existingPrices = target['prices'] is Map<String, dynamic>
                  ? Map<String, dynamic>.from(target['prices'] as Map<String, dynamic>)
                  : <String, dynamic>{};
              existingPrices.addAll(newPrices);
              target['prices'] = existingPrices;
            }
          }
          if (snapshot['latest'] != null) {
            target['latest'] = snapshot['latest'];
          }
        });

        final tmp = File('${f.path}.${_uuid.v4()}.tmp');
        try {
          await tmp.writeAsString(jsonEncode(merged), flush: true);
          await tmp.rename(f.path);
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
            if (dt != null && rateVal is num && rateVal > 0) {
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
        if (await f.exists()) {
          final existing = jsonDecode(await f.readAsString());
          if (existing is Map<String, dynamic>) {
            existing.forEach((pair, val) {
              if (val is Map<String, dynamic>) {
                merged[pair] = {
                  for (final e in val.entries)
                    if (e.value is num) e.key: (e.value as num).toDouble(),
                };
              }
            });
          }
        }
        client.exchangeRates.forEach((pair, map) {
          final target = merged.putIfAbsent(pair, () => {});
          map.forEach((dt, rate) {
            final iso =
                '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
            target[iso] = rate;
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
      lastSyncedMd5: driveMd5 ?? md5.convert(bytes).toString(),
      lastSyncedRemoteModified: driveModifiedTime,
      lastModifiedLocal: DateTime.now(),
      hasUnsyncedChanges: false,
    );

    await _mutateRegistry((entries) => [...entries, entry]);
    await setActivePortfolioId(entry.id);
    return (entry, decoded.client);
  }

  Future<bool> _hasExternalSafConflict(PortfolioFileEntry current) async {
    if (current.safUri == null || current.lastKnownSafSha256 == null) return false;
    final currentExternal = await _readSafUri(current.safUri!);
    if (currentExternal == null || currentExternal.isEmpty) return false;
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
    // When `hasUnsyncedChanges` is true (e.g., after an offline edit) and the external SAF
    // document diverges from the local cache, NEVER silently overwrite local edits — raise a
    // SafConflictException unless the caller explicitly requested a reload (`resetUnsyncedOnSafReload`).
    String? updatedSafHash;
    bool clearUnsyncedBecauseIdentical = false;
    if (initialEntry.safUri != null && !skipSafRead) {
      Uint8List? safBytes;
      try {
        safBytes = await _readSafUri(initialEntry.safUri!);
      } catch (e) {
        AppLogger.warn('Storage', 'SAF read failed on load; falling back to local cache', e);
      }
      if (safBytes != null && safBytes.isNotEmpty) {
        final safHash = sha256.convert(safBytes).toString();
        if (initialEntry.hasUnsyncedChanges && !resetUnsyncedOnSafReload) {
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
            clearUnsyncedBecauseIdentical = true;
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

        bool identicalUnderLock = clearUnsyncedBecauseIdentical;
        if (!resetUnsyncedOnSafReload) {
          final localFile = File(current.localPath);
          if (current.hasUnsyncedChanges) {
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

        bool localCacheRefreshed = identicalUnderLock && newLocalPath == current.localPath;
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

        if (updatedSafHash != current.lastKnownSafSha256 ||
            resetUnsyncedOnSafReload ||
            identicalUnderLock ||
            decoded.format != current.format ||
            decoded.zipEntryName != current.zipEntryName ||
            newLocalPath != current.localPath) {
          await updateEntryMetadata(
            current.id,
            (curr) {
              final hasRemoteCloudSync = curr.driveFileId != null || curr.webdavHref != null;
              final bool nextUnsynced;
              if (hasRemoteCloudSync) {
                nextUnsynced = identicalUnderLock ? curr.hasUnsyncedChanges : true;
              } else {
                nextUnsynced = (resetUnsyncedOnSafReload || identicalUnderLock)
                    ? false
                    : curr.hasUnsyncedChanges;
              }
              return curr.copyWith(
                format: decoded.format,
                zipEntryName: decoded.zipEntryName,
                clearZipEntryName: decoded.zipEntryName == null,
                localPath: newLocalPath,
                relativePath: newRelativePath,
                lastKnownSafSha256: updatedSafHash,
                hasUnsyncedChanges: nextUnsynced,
                lastModifiedLocal:
                    resetUnsyncedOnSafReload ? DateTime.now() : curr.lastModifiedLocal,
              );
            },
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
            decoded.zipEntryName != initialEntry.zipEntryName) &&
        !_deletedEntryIds.contains(entry.id)) {
      await updateEntryMetadata(
        entry.id,
        (curr) => curr.copyWith(
          format: decoded.format,
          zipEntryName: decoded.zipEntryName,
          clearZipEntryName: decoded.zipEntryName == null,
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
    String? lastSyncedMd5,
    DateTime? lastSyncedRemoteModified,
    bool hasUnsyncedChanges = false,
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
              'SAF write returned false during atomic replace; marking entry unsynced',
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
          driveFileId: driveFileId ?? base.driveFileId,
          lastKnownSafSha256: newSafHash ?? base.lastKnownSafSha256,
          webdavHref: webdavHref ?? base.webdavHref,
          webdavEtag: clearWebdavEtag ? null : (webdavEtag ?? base.webdavEtag),
          clearWebdavEtag: clearWebdavEtag,
          lastSyncedMd5: lastSyncedMd5 ?? base.lastSyncedMd5,
          lastSyncedRemoteModified: lastSyncedRemoteModified ?? base.lastSyncedRemoteModified,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: safSyncFailed ? true : hasUnsyncedChanges,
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
    bool markUnsynced = true,
    bool forceOverwriteSaf = false,
    bool includeCachedQuotes = true,
  }) {
    return _enqueueWrite(entry.id, () async {
      _ensureNotDeleted(entry.id);
      final current = await _readLatestEntry(entry);
      final targetFile = File(current.localPath);

      final format = current.format;
      final bytes = await encodePortfolioInIsolate(
        client,
        format,
        password: password,
        zipEntryName: current.zipEntryName,
        includeCachedQuotes: includeCachedQuotes,
      );
      _ensureNotDeleted(current.id);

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
          if (includeCachedQuotes) {
            for (final sec in client.securities) {
              sec.markAllPricesPersisted();
            }
          }
          late PortfolioFileEntry conflictEntry;
          await _mutateRegistry((entries) {
            final idx = entries.indexWhere((e) => e.id == current.id);
            final base = idx >= 0 ? entries[idx] : current;
            conflictEntry = base.copyWith(
              lastModifiedLocal: DateTime.now(),
              hasUnsyncedChanges: true,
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

      if (includeCachedQuotes) {
        for (final sec in client.securities) {
          sec.markAllPricesPersisted();
        }
      }

      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        final hasRemoteCloudSync = base.driveFileId != null || base.webdavHref != null;
        final bool nextUnsynced;
        if (hasRemoteCloudSync) {
          nextUnsynced = markUnsynced ? true : base.hasUnsyncedChanges;
        } else {
          nextUnsynced = syncedViaSaf
              ? false
              : ((current.safUri != null || markUnsynced) ? true : base.hasUnsyncedChanges);
        }
        updated = base.copyWith(
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: nextUnsynced,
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

      if (includeCachedQuotes) {
        for (final sec in client.securities) {
          sec.markAllPricesPersisted();
        }
      }

      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        final hasRemoteCloudSync = base.driveFileId != null || base.webdavHref != null;
        updated = base.copyWith(
          format: targetFormat,
          zipEntryName: nextZipEntryName,
          clearZipEntryName: nextZipEntryName == null,
          localPath: newLocalPath,
          relativePath: newRelativePath,
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: (syncedViaSaf && !hasRemoteCloudSync) ? false : true,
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

  Future<List<File>> listBackupsFor(String entryId) async {
    final bDir = await _backupsDir();
    final files = await bDir
        .list()
        .where((e) => e is File && p.basename(e.path).startsWith('${entryId}_'))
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

      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        final hasRemoteCloudSync = base.driveFileId != null || base.webdavHref != null;
        updated = base.copyWith(
          format: decoded.format,
          zipEntryName: decoded.zipEntryName,
          clearZipEntryName: decoded.zipEntryName == null,
          localPath: newLocalPath,
          relativePath: newRelativePath,
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: (syncedViaSaf && !hasRemoteCloudSync) ? false : true,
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
    final ts = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    final backupPath = p.join(bDir.path, '${entryId}_$ts.bak');
    final copied = await source.copy(backupPath);
    await _excludeFromBackup(copied.path);

    // Rotate old backups
    final existing = await listBackupsFor(entryId);
    if (existing.length > maxBackupsPerFile) {
      for (final old in existing.sublist(maxBackupsPerFile)) {
        if (await old.exists()) await old.delete();
      }
    }
    return copied;
  }
}
