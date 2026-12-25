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
  bool includeCachedQuotes = true,
}) =>
    Isolate.run(
      () => PortfolioXmlCodec.encodeBytes(
        client,
        format: format,
        password: password,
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
  final PortfolioFileFormat format;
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
    required this.format,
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
    PortfolioFileFormat? format,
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
      format: format ?? this.format,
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
        'format': format.name,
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
        format: PortfolioFileFormat.values.firstWhere(
          (f) => f.name == (j['format'] as String?),
          orElse: () => PortfolioFileFormat.zip,
        ),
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

  Future<List<PortfolioFileEntry>> listEntries() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_entriesKey);
    if (raw == null) return [];
    final list = (jsonDecode(raw) as List<dynamic>)
        .map((e) => PortfolioFileEntry.fromJson(e as Map<String, dynamic>))
        .toList();
    // Filter out missing files
    final existing = <PortfolioFileEntry>[];
    for (final e in list) {
      if (await File(e.localPath).exists()) existing.add(e);
    }
    return existing;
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
      final current = await listEntries();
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
      final entries = await listEntries();
      for (final e in entries) {
        if (e.id == fallback.id) return e;
      }
      return fallback;
    });
  }

  Future<PortfolioFileEntry?> _findRawEntryInRegistry(String entryId) {
    return _enqueueRegistry(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_entriesKey);
      if (raw == null) return null;
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => PortfolioFileEntry.fromJson(e as Map<String, dynamic>));
      for (final e in list) {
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
        if (sec.isRetired || !LiveQuoteService.isSupportedMobileFeed(sec.feed)) continue;
        final secData = decoded[sec.uuid];
        if (secData is! Map<String, dynamic>) continue;

        final rawPrices = secData['prices'];
        if (rawPrices is Map<String, dynamic> && LiveQuoteService.isYahooFeed(sec.feed)) {
          final batch = <DateTime, double>{};
          rawPrices.forEach((dateStr, priceVal) {
            final dt = DateTime.tryParse(dateStr);
            if (dt != null && priceVal is num && priceVal > 0) {
              batch[DateTime(dt.year, dt.month, dt.day)] = priceVal.toDouble();
            }
          });
          if (batch.isNotEmpty) {
            sec.applyCachedPricesBatch(
              batch,
              overwriteExisting: false,
              updateLatestFromNewest: false,
            );
          }
        }

        final rawLatest = secData['latest'];
        if (rawLatest is Map<String, dynamic> &&
            (LiveQuoteService.isCoinGeckoFeed(sec.feed) ||
                LiveQuoteService.canUpdateLatestFromYahoo(sec))) {
          final dateStr = rawLatest['date'] as String?;
          final dt = dateStr != null ? DateTime.tryParse(dateStr) : null;
          final val = rawLatest['value'];
          if (dt != null && val is num && val > 0) {
            final day = DateTime(dt.year, dt.month, dt.day);
            final fetchedAtStr = rawLatest['fetchedAt'] as String?;
            final fetchedAt = fetchedAtStr != null ? DateTime.tryParse(fetchedAtStr) : null;
            final allowSameDay = fetchedAt != null &&
                (sec.updatedAt == null || fetchedAt.isAfter(sec.updatedAt!));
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
          if (newPrices is Map<String, dynamic>) {
            final existingPrices = target['prices'] is Map<String, dynamic>
                ? Map<String, dynamic>.from(target['prices'] as Map<String, dynamic>)
                : <String, dynamic>{};
            existingPrices.addAll(newPrices);
            target['prices'] = existingPrices;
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
      format: decoded.format,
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

        if (!identicalUnderLock) {
          final localFile = File(current.localPath);
          if ((createBackupBeforeSafOverwrite || updatedSafHash != current.lastKnownSafSha256) &&
              await localFile.exists()) {
            await _createBackup(current.id, localFile);
          }
          final tmp = File('${current.localPath}.${_uuid.v4()}.tmp');
          try {
            await tmp.writeAsBytes(bytes, flush: true);
            await tmp.rename(current.localPath);
            await _excludeFromBackup(current.localPath);
          } catch (e) {
            AppLogger.warn('Storage', 'Failed to refresh local cache from SAF', e);
            if (await tmp.exists()) await tmp.delete();
          }
        }

        if (updatedSafHash != current.lastKnownSafSha256 ||
            resetUnsyncedOnSafReload ||
            identicalUnderLock ||
            decoded.format != current.format) {
          await updateEntryMetadata(
            current.id,
            (curr) => curr.copyWith(
              format: decoded.format,
              lastKnownSafSha256: updatedSafHash,
              hasUnsyncedChanges: (resetUnsyncedOnSafReload || identicalUnderLock)
                  ? false
                  : curr.hasUnsyncedChanges,
              lastModifiedLocal: resetUnsyncedOnSafReload ? DateTime.now() : curr.lastModifiedLocal,
            ),
          );
        }
      });
    } else if (decoded.format != initialEntry.format && !_deletedEntryIds.contains(entry.id)) {
      await updateEntryMetadata(
        entry.id,
        (curr) => curr.copyWith(format: decoded.format),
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
    String? driveFileId,
    String? webdavHref,
    String? webdavEtag,
    String? lastSyncedMd5,
    DateTime? lastSyncedRemoteModified,
    bool hasUnsyncedChanges = false,
    String? expectedLocalMd5,
  }) {
    return _enqueueWrite(entry.id, () async {
      _ensureNotDeleted(entry.id);
      final current = await _readLatestEntry(entry);
      final targetFile = File(current.localPath);
      if (expectedLocalMd5 != null && await targetFile.exists()) {
        final existingBytes = await targetFile.readAsBytes();
        final actualMd5 = md5.convert(existingBytes).toString();
        if (actualMd5 != expectedLocalMd5) {
          throw const LocalFileChangedException(
            'Local portfolio file changed concurrently before remote replace.',
          );
        }
      }

      final tmpFile = File('${current.localPath}.${_uuid.v4()}.tmp');
      String? newSafHash = current.lastKnownSafSha256;
      bool safSyncFailed = false;
      try {
        await tmpFile.writeAsBytes(bytes, flush: true);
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
        if (await targetFile.exists()) {
          await _createBackup(current.id, targetFile);
        }
        await tmpFile.rename(current.localPath);
        await _excludeFromBackup(current.localPath);
      } catch (_) {
        if (await tmpFile.exists()) await tmpFile.delete();
        rethrow;
      }

      late PortfolioFileEntry updated;
      await _mutateRegistry((entries) {
        final idx = entries.indexWhere((e) => e.id == current.id);
        final base = idx >= 0 ? entries[idx] : current;
        updated = base.copyWith(
          format: format,
          driveFileId: driveFileId ?? base.driveFileId,
          lastKnownSafSha256: newSafHash ?? base.lastKnownSafSha256,
          webdavHref: webdavHref ?? base.webdavHref,
          webdavEtag: webdavEtag ?? base.webdavEtag,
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
      return updated;
    });
  }

  /// Writes the updated [PortfolioClient] to disk after creating a rotating `.bak` backup.
  /// Serialized per portfolio ID with unique temp filenames so concurrent saves/syncs
  /// can never race on `.tmp`. Heavy XML/Protobuf + PBKDF2/AES-256 runs in Isolate.run.
  /// For Android SAF documents, stages the encoded file and validates/writes SAF BEFORE
  /// replacing [localPath], so any non-conflict SAF failure leaves disk and memory in sync.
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
        includeCachedQuotes: includeCachedQuotes,
      );
      _ensureNotDeleted(current.id);

      // Stage into a unique temp file before touching SAF or localPath so any failure
      // leaves localPath & registry completely untouched (no memory/disk split-brain).
      final tmpFile = File('${current.localPath}.${_uuid.v4()}.tmp');
      bool syncedViaSaf = false;
      String? newSafHash = current.lastKnownSafSha256;
      try {
        await tmpFile.writeAsBytes(bytes, flush: true);

        if (current.safUri != null) {
          if (!forceOverwriteSaf && current.lastKnownSafSha256 != null) {
            final currentExternal = await _readSafUri(current.safUri!);
            if (currentExternal != null && currentExternal.isNotEmpty) {
              final currentHash = sha256.convert(currentExternal).toString();
              if (currentHash != current.lastKnownSafSha256) {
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
            }
          }
          syncedViaSaf = await _writeSafUri(current.safUri!, bytes);
          if (syncedViaSaf) {
            newSafHash = sha256.convert(bytes).toString();
          }
        }

        if (await targetFile.exists()) {
          await _createBackup(current.id, targetFile);
        }
        await saveFxRatesCache(client);
        await tmpFile.rename(current.localPath);
        await _excludeFromBackup(current.localPath);
      } catch (_) {
        if (await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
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
        updated = base.copyWith(
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: syncedViaSaf
              ? false
              : ((current.safUri != null || markUnsynced) ? true : base.hasUnsyncedChanges),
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
  /// Stages the encoded bytes and validates/writes any linked SAF document BEFORE
  /// replacing the active local file or mutating the registry, so any failure
  /// (SAF conflict, I/O error, or encoding failure) leaves disk & registry untouched.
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
      final bytes = await encodePortfolioInIsolate(
        client,
        targetFormat,
        password: password,
        includeCachedQuotes: includeCachedQuotes,
      );
      _ensureNotDeleted(current.id);

      final desiredExt = targetFormat == PortfolioFileFormat.xml ? '.xml' : '.portfolio';
      final newLocalPath = p.extension(current.localPath).toLowerCase() == desiredExt
          ? current.localPath
          : p.setExtension(current.localPath, desiredExt);

      final tmpFile = File('$newLocalPath.${_uuid.v4()}.tmp');
      bool syncedViaSaf = false;
      String? newSafHash = current.lastKnownSafSha256;
      final oldFile = File(current.localPath);

      try {
        await tmpFile.writeAsBytes(bytes, flush: true);

        if (current.safUri != null) {
          if (!forceOverwriteSaf && current.lastKnownSafSha256 != null) {
            final currentExternal = await _readSafUri(current.safUri!);
            if (currentExternal != null && currentExternal.isNotEmpty) {
              final currentHash = sha256.convert(currentExternal).toString();
              if (currentHash != current.lastKnownSafSha256) {
                throw SafConflictException(
                  entry: current,
                  message: currentAppL10n.dataSafConflictMessage,
                );
              }
            }
          }
          syncedViaSaf = await _writeSafUri(current.safUri!, bytes);
          if (!syncedViaSaf) {
            throw FileSystemException(
              'Failed to write converted portfolio to SAF URI',
              current.safUri,
            );
          }
          newSafHash = sha256.convert(bytes).toString();
        }

        if (await oldFile.exists()) {
          await _createBackup(current.id, oldFile);
        }

        await saveFxRatesCache(client);
        await tmpFile.rename(newLocalPath);
        await _excludeFromBackup(newLocalPath);
      } catch (_) {
        if (await tmpFile.exists()) {
          try {
            await tmpFile.delete();
          } catch (_) {}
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
        updated = base.copyWith(
          format: targetFormat,
          localPath: newLocalPath,
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: syncedViaSaf ? false : true,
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

  /// Creates an explicit local snapshot backup of [entry] (same rotating pool of 5).
  Future<File?> createManualBackup(PortfolioFileEntry entry) async {
    final target = File(entry.localPath);
    if (!await target.exists()) return null;
    return _createBackup(entry.id, target);
  }

  /// Restores [backupFile] onto [entry.localPath] after safely backing up the current file first.
  Future<(PortfolioFileEntry, DecodedPortfolio)> restoreBackup(
    PortfolioFileEntry entry,
    File backupFile, {
    String? password,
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

      final targetFile = File(current.localPath);
      if (await targetFile.exists()) {
        await _createBackup(current.id, targetFile);
      }

      final tmpFile = File('${current.localPath}.${_uuid.v4()}.tmp');
      try {
        await tmpFile.writeAsBytes(backupBytes, flush: true);
        await tmpFile.rename(current.localPath);
        await _excludeFromBackup(current.localPath);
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
        updated = base.copyWith(
          format: decoded.format,
          lastKnownSafSha256: syncedViaSaf ? newSafHash : base.lastKnownSafSha256,
          lastModifiedLocal: DateTime.now(),
          hasUnsyncedChanges: syncedViaSaf ? false : true,
        );
        if (idx >= 0) {
          entries[idx] = updated;
        } else {
          entries.add(updated);
        }
        return entries;
      });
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
