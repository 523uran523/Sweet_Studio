import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Thrown when a restore snapshot cannot be staged or read safely.
class RestoreSnapshotException implements Exception {
  RestoreSnapshotException(this.message);

  final String message;

  @override
  String toString() => 'RestoreSnapshotException: $message';
}

/// A single file entry recorded in a snapshot manifest.
class RestoreSnapshotFile {
  const RestoreSnapshotFile({
    required this.name,
    required this.sha256,
    required this.size,
  });

  final String name;
  final String sha256;
  final int size;

  Map<String, Object> toJson() => {
        'name': name,
        'sha256': sha256,
        'size': size,
      };
}

/// Manifest of a fully written restore snapshot.
class RestoreSnapshotManifest {
  const RestoreSnapshotManifest({
    required this.formatVersion,
    required this.createdAt,
    required this.database,
    required this.media,
  });

  final int formatVersion;
  final String createdAt;
  final RestoreSnapshotFile database;
  final Map<String, RestoreSnapshotFile> media;

  Map<String, Object> toJson() {
    final sortedMedia = <String, Object>{};
    final names = media.keys.toList()..sort();
    for (final name in names) {
      sortedMedia[name] = media[name]!.toJson();
    }
    return {
      'formatVersion': formatVersion,
      'createdAt': createdAt,
      'database': database.toJson(),
      'media': sortedMedia,
    };
  }
}

/// Result of successfully staging a journal.
class RestoreSnapshotReceipt {
  const RestoreSnapshotReceipt({
    required this.journalDirectory,
    required this.manifest,
  });

  final Directory journalDirectory;
  final RestoreSnapshotManifest manifest;
}

/// Verified snapshot data. Data is only returned after every file and hash has
/// been checked against the manifest.
class RestoreSnapshotData {
  RestoreSnapshotData({
    required this.manifest,
    required this.databaseBytes,
    required Map<String, Uint8List> mediaBytes,
  }) : mediaBytes = Map.unmodifiable(mediaBytes);

  final RestoreSnapshotManifest manifest;
  final Uint8List databaseBytes;
  final Map<String, Uint8List> mediaBytes;
}

/// Stages and reads durable, private rollback snapshots.
///
/// This class never reads or writes a live application database, never talks to
/// a device, and has no delete API for an existing journal.
///
/// [stage] writes into a uniquely named sibling directory and atomically
/// renames it to [journalDirectory] only after the database, media files and
/// manifest are fully written and flushed. An existing journal of any kind is
/// never overwritten.
class RestoreSnapshot {
  RestoreSnapshot._();

  static const int formatVersion = 1;
  static const String manifestFileName = 'manifest.json';
  static const String databaseFileName = 'database.db';
  static const String mediaDirectoryName = 'media';

  /// Manifest files larger than this are treated as corrupt.
  static const int maxManifestBytes = 1024 * 1024;

  static final RegExp _mediaNamePattern =
      RegExp(r'^[A-Za-z0-9._-]+$');
  static final RegExp _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');

  static const Set<String> _windowsReservedStems = <String>{
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
  };

  /// Stages pre-existing files without loading their full contents into memory.
  /// The caller must hold the application write barrier and provide a stable,
  /// SQLite-consistent database snapshot, never an open live database file.
  static Future<RestoreSnapshotReceipt> stageFiles({
    required Directory journalDirectory,
    required File databaseFile,
    Map<String, File> mediaFiles = const <String, File>{},
  }) async {
    final journalPath = _normalizeDirectoryPath(journalDirectory, 'journalDirectory');
    await _requireRealDirectory(p.dirname(journalPath), 'Journal parent');
    await _requireAbsent(journalPath, 'Journal');
    final folded = <String, String>{};
    for (final name in mediaFiles.keys) {
      _validateMediaName(name);
      final previous = folded[name.toLowerCase()];
      if (previous != null && !Platform.isAndroid) {
        throw RestoreSnapshotException('Ambiguous media filenames: $previous and $name.');
      }
      folded[name.toLowerCase()] = name;
    }

    Directory? staging;
    var published = false;
    try {
      staging = await _createStagingSibling(journalPath);
      final mediaDir = Directory(p.join(staging.path, mediaDirectoryName));
      await mediaDir.create();
      final database = await _copyFileToSnapshot(
        databaseFile, File(p.join(staging.path, databaseFileName)), databaseFileName,
      );
      final media = <String, RestoreSnapshotFile>{};
      final names = mediaFiles.keys.toList()..sort();
      for (final name in names) {
        media[name] = await _copyFileToSnapshot(
          mediaFiles[name]!, File(p.join(mediaDir.path, name)), name,
        );
      }
      final manifest = RestoreSnapshotManifest(
        formatVersion: formatVersion,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        database: database,
        media: media,
      );
      await _writeFlushedFile(
        File(p.join(staging.path, manifestFileName)),
        utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest.toJson())),
      );
      final verified = await _readValidated(staging.path, retainData: false);
      await _requireAbsent(journalPath, 'Journal');
      await staging.rename(journalPath);
      published = true;
      return RestoreSnapshotReceipt(journalDirectory: Directory(journalPath), manifest: verified.manifest);
    } finally {
      if (!published && staging != null) await _deleteStagingQuietly(staging);
    }
  }

  static Future<RestoreSnapshotFile> _copyFileToSnapshot(
      File source, File destination, String name) async {
    await _requireRegularFile(source.path, 'Snapshot source');
    final before = await source.stat();
    final input = await source.open(mode: FileMode.read);
    RandomAccessFile? output;
    try {
      await destination.create(exclusive: true);
      output = await destination.open(mode: FileMode.write);
      while (true) {
        final chunk = await input.read(64 * 1024);
        if (chunk.isEmpty) break;
        await output.writeFrom(chunk);
      }
      await output.flush();
    } finally {
      try { await input.close(); } finally { await output?.close(); }
    }
    final after = await source.stat();
    final size = await destination.length();
    if (before.type != FileSystemEntityType.file || after.type != FileSystemEntityType.file ||
        before.size != after.size || before.modified != after.modified || size != before.size) {
      throw RestoreSnapshotException('Snapshot source changed while being copied: $name');
    }
    return RestoreSnapshotFile(
      name: name, size: size, sha256: (await sha256.bind(destination.openRead()).first).toString(),
    );
  }

  /// Writes a new journal next to [journalDirectory] and renames it into place.
  ///
  /// [databaseBytes] and every media byte list are copied before the first
  /// asynchronous operation, so later mutation by the caller cannot change the
  /// staged snapshot.
  ///
  /// The parent of [journalDirectory] must already exist. It is never created,
  /// cleared, or otherwise modified.
  static Future<RestoreSnapshotReceipt> stage({
    required Directory journalDirectory,
    required List<int> databaseBytes,
    Map<String, List<int>> mediaBytes = const <String, List<int>>{},
  }) async {
    // Copy all caller data synchronously, before any I/O can interleave.
    final databaseCopy = Uint8List.fromList(databaseBytes);
    final mediaCopies = <String, Uint8List>{};
    final foldedNames = <String, String>{};
    for (final entry in mediaBytes.entries) {
      _validateMediaName(entry.key);
      final folded = entry.key.toLowerCase();
      final previous = foldedNames[folded];
      if (previous != null && !Platform.isAndroid) {
        throw RestoreSnapshotException(
          'Media filenames are ambiguous on case-insensitive file systems: '
          '$previous and ${entry.key}.',
        );
      }
      foldedNames[folded] = entry.key;
      mediaCopies[entry.key] = Uint8List.fromList(entry.value);
    }

    final journalPath =
        _normalizeDirectoryPath(journalDirectory, 'journalDirectory');
    final parentPath = p.dirname(journalPath);
    final journalName = p.basename(journalPath);
    if (journalName.isEmpty || journalName == '.' || journalName == '..') {
      throw RestoreSnapshotException(
        'Invalid journal directory path: ${journalDirectory.path}',
      );
    }

    await _requireRealDirectory(parentPath, 'Journal parent');
    await _requireAbsent(journalPath, 'Journal');

    final manifest = RestoreSnapshotManifest(
      formatVersion: formatVersion,
      createdAt: DateTime.now().toUtc().toIso8601String(),
      database: RestoreSnapshotFile(
        name: databaseFileName,
        sha256: _sha256Hex(databaseCopy),
        size: databaseCopy.length,
      ),
      media: {
        for (final entry in mediaCopies.entries)
          entry.key: RestoreSnapshotFile(
            name: entry.key,
            sha256: _sha256Hex(entry.value),
            size: entry.value.length,
          ),
      },
    );

    Directory? staging;
    var committed = false;
    try {
      staging = await _createStagingSibling(journalPath);

      final mediaDir = Directory(p.join(staging.path, mediaDirectoryName));
      await mediaDir.create();

      await _writeFlushedFile(
        File(p.join(staging.path, databaseFileName)),
        databaseCopy,
      );

      final mediaNames = mediaCopies.keys.toList()..sort();
      for (final name in mediaNames) {
        await _writeFlushedFile(
          File(p.join(mediaDir.path, name)),
          mediaCopies[name]!,
        );
      }

      final manifestBytes = utf8.encode(
        const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
      );
      await _writeFlushedFile(
        File(p.join(staging.path, manifestFileName)),
        manifestBytes,
      );

      // Read everything back from disk before the journal becomes visible.
      final verified = await _readValidated(staging.path, retainData: false);

      // Refuse to overwrite anything that appeared while staging.
      await _requireAbsent(journalPath, 'Journal');

      await staging.rename(journalPath);
      committed = true;

      return RestoreSnapshotReceipt(
        journalDirectory: Directory(journalPath),
        manifest: verified.manifest,
      );
    } finally {
      if (!committed && staging != null) {
        await _deleteStagingQuietly(staging);
      }
    }
  }

  /// Validates the journal at [journalDirectory] and returns its data.
  ///
  /// A missing journal, missing or corrupt manifest, missing file, unexpected
  /// entry, symlink, size mismatch, or hash mismatch fails closed before any
  /// data is returned.
  static Future<RestoreSnapshotData> read({
    required Directory journalDirectory,
  }) async {
    final journalPath =
        _normalizeDirectoryPath(journalDirectory, 'journalDirectory');
    return _readValidated(journalPath);
  }

  /// Verifies all files with streaming hashes and returns metadata only.
  static Future<RestoreSnapshotManifest> verifyStreaming({required Directory journalDirectory}) async {
    final path = _normalizeDirectoryPath(journalDirectory, 'journalDirectory');
    return (await _readValidated(path, retainData: false)).manifest;
  }

  static Future<RestoreSnapshotData> _readValidated(String journalPath, {bool retainData = true}) async {
    try {
      return await _readValidatedOrThrow(journalPath, retainData: retainData);
    } on RestoreSnapshotException {
      rethrow;
    } on FileSystemException catch (error) {
      throw RestoreSnapshotException(
        'Snapshot journal could not be read safely: '
        '${error.message} (${error.path ?? journalPath}).',
      );
    } on FormatException {
      throw RestoreSnapshotException(
        'Snapshot manifest is corrupt or unreadable.',
      );
    }
  }

  static Future<RestoreSnapshotData> _readValidatedOrThrow(
    String journalPath, {required bool retainData}
  ) async {
    await _requireRealDirectory(journalPath, 'Journal');

    final rootFiles = <String>{};
    var mediaDirSeen = false;
    final rootEntries =
        await Directory(journalPath).list(followLinks: false).toList();
    for (final entity in rootEntries) {
      final name = p.basename(entity.path);
      if (entity is Link) {
        throw RestoreSnapshotException(
          'Journal contains a symbolic link: $name',
        );
      }
      if (entity is Directory) {
        if (name != mediaDirectoryName || mediaDirSeen) {
          throw RestoreSnapshotException(
            'Journal contains an unexpected directory: $name',
          );
        }
        mediaDirSeen = true;
        continue;
      }
      if (entity is File) {
        if (name != manifestFileName && name != databaseFileName) {
          throw RestoreSnapshotException(
            'Journal contains an unexpected file: $name',
          );
        }
        if (!rootFiles.add(name)) {
          throw RestoreSnapshotException(
            'Journal contains a duplicate entry: $name',
          );
        }
        continue;
      }
      throw RestoreSnapshotException(
        'Journal contains an unsupported entry: $name',
      );
    }

    if (!rootFiles.contains(manifestFileName)) {
      throw RestoreSnapshotException(
        'Snapshot manifest is missing: $manifestFileName',
      );
    }
    if (!rootFiles.contains(databaseFileName)) {
      throw RestoreSnapshotException(
        'Snapshot database is missing: $databaseFileName',
      );
    }
    if (!mediaDirSeen) {
      throw RestoreSnapshotException(
        'Snapshot media directory is missing: $mediaDirectoryName',
      );
    }

    final manifestPath = p.join(journalPath, manifestFileName);
    await _requireRegularFile(manifestPath, 'Snapshot manifest');
    final manifestFile = File(manifestPath);
    final manifestLength = await manifestFile.length();
    if (manifestLength <= 0 || manifestLength > maxManifestBytes) {
      throw RestoreSnapshotException(
        'Snapshot manifest has an invalid size: $manifestLength bytes.',
      );
    }
    final manifestBytes = await manifestFile.readAsBytes();
    if (manifestBytes.length != manifestLength) {
      throw RestoreSnapshotException(
        'Snapshot manifest changed while it was being read.',
      );
    }

    RestoreSnapshotManifest manifest;
    try {
      final decoded = jsonDecode(utf8.decode(manifestBytes));
      if (decoded is! Map<String, dynamic>) {
        throw RestoreSnapshotException(
          'Snapshot manifest is corrupt: expected a JSON object.',
        );
      }
      manifest = _parseManifest(decoded);
    } on RestoreSnapshotException {
      rethrow;
    } catch (_) {
      throw RestoreSnapshotException(
        'Snapshot manifest is corrupt or unreadable.',
      );
    }

    if (manifest.formatVersion != formatVersion) {
      throw RestoreSnapshotException(
        'Unsupported snapshot format ${manifest.formatVersion}; '
        'expected $formatVersion.',
      );
    }
    if (manifest.database.name != databaseFileName) {
      throw RestoreSnapshotException(
        'Snapshot manifest does not name the expected database file.',
      );
    }

    final databasePath = p.join(journalPath, databaseFileName);
    await _requireRegularFile(databasePath, 'Snapshot database');
    final databaseFile = File(databasePath);
    final databaseLength = await databaseFile.length();
    if (databaseLength != manifest.database.size) {
      throw RestoreSnapshotException(
        'Snapshot database size does not match the manifest.',
      );
    }
    final databaseBytes = retainData ? await databaseFile.readAsBytes() : Uint8List(0);
    final databaseHash = retainData
        ? _sha256Hex(databaseBytes)
        : (await sha256.bind(databaseFile.openRead()).first).toString();
    if ((retainData ? databaseBytes.length : await databaseFile.length()) != manifest.database.size) {
      throw RestoreSnapshotException(
        'Snapshot database changed while it was being read.',
      );
    }
    if (databaseHash != manifest.database.sha256) {
      throw RestoreSnapshotException(
        'Snapshot database hash does not match the manifest.',
      );
    }

    final mediaPath = p.join(journalPath, mediaDirectoryName);
    await _requireRealDirectory(mediaPath, 'Snapshot media');
    final mediaEntries =
        await Directory(mediaPath).list(followLinks: false).toList();
    final foundMediaNames = <String>{};
    for (final entity in mediaEntries) {
      final name = p.basename(entity.path);
      if (entity is Link) {
        throw RestoreSnapshotException(
          'Snapshot media contains a symbolic link: $name',
        );
      }
      if (entity is! File) {
        throw RestoreSnapshotException(
          'Snapshot media contains an unexpected entry: $name',
        );
      }
      if (!manifest.media.containsKey(name)) {
        throw RestoreSnapshotException(
          'Snapshot media contains an unlisted file: $name',
        );
      }
      if (!foundMediaNames.add(name)) {
        throw RestoreSnapshotException(
          'Snapshot media contains a duplicate entry: $name',
        );
      }
    }

    for (final name in manifest.media.keys) {
      if (!foundMediaNames.contains(name)) {
        throw RestoreSnapshotException(
          'Snapshot media file is missing: $name',
        );
      }
    }

    final mediaData = <String, Uint8List>{};
    final sortedMediaNames = manifest.media.keys.toList()..sort();
    for (final name in sortedMediaNames) {
      final entry = manifest.media[name]!;
      final filePath = p.join(mediaPath, name);
      await _requireRegularFile(filePath, 'Snapshot media file $name');
      final file = File(filePath);
      final length = await file.length();
      if (length != entry.size) {
        throw RestoreSnapshotException(
          'Snapshot media file $name has an unexpected size.',
        );
      }
      final bytes = retainData ? await file.readAsBytes() : Uint8List(0);
      final hash = retainData ? _sha256Hex(bytes) : (await sha256.bind(file.openRead()).first).toString();
      if ((retainData ? bytes.length : await file.length()) != entry.size) {
        throw RestoreSnapshotException(
          'Snapshot media file $name changed while it was being read.',
        );
      }
      if (hash != entry.sha256) {
        throw RestoreSnapshotException(
          'Snapshot media file $name hash does not match the manifest.',
        );
      }
      if (retainData) mediaData[name] = bytes;
    }

    return RestoreSnapshotData(
      manifest: manifest,
      databaseBytes: databaseBytes,
      mediaBytes: mediaData,
    );
  }

  static RestoreSnapshotManifest _parseManifest(Map<String, dynamic> json) {
    final format = json['formatVersion'];
    if (format is! int) {
      throw RestoreSnapshotException(
        'Snapshot manifest has no valid formatVersion.',
      );
    }

    final createdAt = json['createdAt'];
    if (createdAt is! String || createdAt.isEmpty) {
      throw RestoreSnapshotException(
        'Snapshot manifest has no valid createdAt value.',
      );
    }

    final databaseRaw = json['database'];
    if (databaseRaw is! Map) {
      throw RestoreSnapshotException(
        'Snapshot manifest has no valid database entry.',
      );
    }
    final database = _parseFileEntry(
      databaseRaw,
      expectedName: databaseFileName,
      context: 'database',
    );

    final mediaRaw = json['media'];
    if (mediaRaw is! Map) {
      throw RestoreSnapshotException(
        'Snapshot manifest has no valid media map.',
      );
    }

    final media = <String, RestoreSnapshotFile>{};
    final foldedNames = <String, String>{};
    for (final entry in mediaRaw.entries) {
      final name = entry.key;
      final raw = entry.value;
      if (name is! String || raw is! Map) {
        throw RestoreSnapshotException(
          'Snapshot manifest contains an invalid media entry.',
        );
      }
      _validateMediaName(name);
      final folded = name.toLowerCase();
      final previous = foldedNames[folded];
      if (previous != null && !Platform.isAndroid) {
        throw RestoreSnapshotException(
          'Snapshot manifest contains ambiguous media names: '
          '$previous and $name.',
        );
      }
      foldedNames[folded] = name;
      media[name] = _parseFileEntry(
        raw,
        expectedName: name,
        context: 'media',
      );
    }

    return RestoreSnapshotManifest(
      formatVersion: format,
      createdAt: createdAt,
      database: database,
      media: media,
    );
  }

  static RestoreSnapshotFile _parseFileEntry(
    Map<dynamic, dynamic> raw, {
    required String expectedName,
    required String context,
  }) {
    final name = raw['name'];
    final hash = raw['sha256'];
    final size = raw['size'];

    if (name is! String || hash is! String || size is! int) {
      throw RestoreSnapshotException(
        'Snapshot manifest $context entry is incomplete.',
      );
    }
    if (name != expectedName) {
      throw RestoreSnapshotException(
        'Snapshot manifest $context entry name does not match its key.',
      );
    }
    if (!_sha256Pattern.hasMatch(hash)) {
      throw RestoreSnapshotException(
        'Snapshot manifest $context entry has an invalid SHA-256 value.',
      );
    }
    if (size < 0) {
      throw RestoreSnapshotException(
        'Snapshot manifest $context entry has an invalid size.',
      );
    }

    return RestoreSnapshotFile(name: name, sha256: hash, size: size);
  }

  static Future<Directory> _createStagingSibling(String journalPath) async {
    final parentPath = p.dirname(journalPath);
    final journalName = p.basename(journalPath);
    return Directory(parentPath).createTemp('.$journalName.staging_');
  }

  static Future<void> _writeFlushedFile(File file, List<int> bytes) async {
    await file.create(exclusive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  static Future<void> _deleteStagingQuietly(Directory staging) async {
    try {
      final type =
          await FileSystemEntity.type(staging.path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        await staging.delete(recursive: true);
      }
    } catch (_) {
      // Cleanup is best effort and only ever targets our exact staging
      // directory. The journal and its parent are never deleted.
    }
  }

  static String _normalizeDirectoryPath(Directory directory, String label) {
    final raw = directory.path.trim();
    if (raw.isEmpty) {
      throw RestoreSnapshotException('$label path is empty.');
    }
    final normalized = p.normalize(directory.absolute.path);
    if (p.dirname(normalized) == normalized) {
      throw RestoreSnapshotException(
        '$label must not be a filesystem root: ${directory.path}',
      );
    }
    return normalized;
  }

  static Future<void> _requireAbsent(String path, String label) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      throw RestoreSnapshotException(
        '$label already exists and will not be overwritten: $path',
      );
    }
  }

  static Future<void> _requireRealDirectory(String path, String label) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      throw RestoreSnapshotException(
        '$label must not be a symbolic link: $path',
      );
    }
    if (type != FileSystemEntityType.directory) {
      throw RestoreSnapshotException('$label is not a directory: $path');
    }
  }

  static Future<void> _requireRegularFile(String path, String label) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      throw RestoreSnapshotException(
        '$label must not be a symbolic link: $path',
      );
    }
    if (type != FileSystemEntityType.file) {
      throw RestoreSnapshotException('$label is not a regular file: $path');
    }
  }

  static void _validateMediaName(String name) {
    if (name.isEmpty || name.length > 255) {
      throw RestoreSnapshotException(
        'Media filename is empty or too long: "$name"',
      );
    }
    if (name == '.' || name == '..') {
      throw RestoreSnapshotException('Unsafe media filename: "$name"');
    }
    if (name.contains('/') || name.contains('\\')) {
      throw RestoreSnapshotException(
        'Media filename must not contain a path: "$name"',
      );
    }
    if (!_mediaNamePattern.hasMatch(name)) {
      throw RestoreSnapshotException(
        'Media filename contains unsupported characters: "$name"',
      );
    }
    if (Platform.isWindows && name.endsWith('.')) {
      throw RestoreSnapshotException(
        'Media filename must not end with a dot: "$name"',
      );
    }
    final stem = name.split('.').first.toUpperCase();
    if (Platform.isWindows && _windowsReservedStems.contains(stem)) {
      throw RestoreSnapshotException(
        'Media filename is reserved on Windows: "$name"',
      );
    }
  }

  static String _sha256Hex(List<int> bytes) =>
      sha256.convert(bytes).toString();
}
