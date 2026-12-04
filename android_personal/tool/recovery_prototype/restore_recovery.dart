import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'restore_snapshot.dart';

/// Restores a verified pending snapshot before the live database is opened.
/// The caller owns exclusive access and must retain the journal until completion.
class PendingRestoreRecovery {
  const PendingRestoreRecovery._();

  static void _validatePaths(Directory journal, File database, Directory media) {
    final journalPath = p.normalize(p.absolute(journal.path));
    final databasePath = p.normalize(p.absolute(database.path));
    final mediaPath = p.normalize(p.absolute(media.path));
    bool overlaps(String a, String b) => p.equals(a, b) || p.isWithin(a, b) || p.isWithin(b, a);
    if (overlaps(databasePath, mediaPath) ||
        [journalPath, '$journalPath.settled', '$journalPath.committed', '$journalPath.committed.tmp']
            .any((path) => overlaps(path, databasePath) || overlaps(path, mediaPath))) {
      throw StateError('Пути журнала, базы и фотографий пересекаются.');
    }
  }

  /// Call only after the incoming database and media have both been verified.
  /// The caller must hold exclusive access until durable journal cleanup.
  static Future<void> markCommitted(Directory journal) async {
    await RestoreSnapshot.verifyStreaming(journalDirectory: journal);
    await _writeSettledMarker(journal);
  }

  static Future<void> _writeSettledMarker(Directory journal) async {
    final marker = File('${journal.path}.committed');
    final temporary = File('${marker.path}.tmp');
    if (await FileSystemEntity.type(marker.path, followLinks: false) != FileSystemEntityType.notFound) {
      throw StateError('Маркер завершения уже существует.');
    }
    final temporaryType = await FileSystemEntity.type(temporary.path, followLinks: false);
    if (temporaryType == FileSystemEntityType.file) {
      // A prior interruption may leave an unpublished temporary marker.
      await temporary.delete();
    } else if (temporaryType != FileSystemEntityType.notFound) {
      throw StateError('Небезопасный временный маркер восстановления.');
    }
    final manifest = File(p.join(journal.path, RestoreSnapshot.manifestFileName));
    final hash = sha256.convert(await manifest.readAsBytes()).toString();
    await temporary.writeAsString(hash, flush: true);
    await temporary.rename(marker.path);
  }

  /// Discard a settled journal only after its marker matches the manifest.
  /// Renaming first prevents an interrupted recursive deletion from appearing
  /// as a pending, partially damaged snapshot on the next start.
  static Future<void> cleanupSettled(Directory journal, {
    required File liveDatabase,
    required Directory liveMedia,
    Future<void> Function(String)? onStep,
  }) async {
    _validatePaths(journal, liveDatabase, liveMedia);
    final marker = File('${journal.path}.committed');
    final settled = Directory('${journal.path}.settled');
    if (await FileSystemEntity.type(marker.path, followLinks: false) != FileSystemEntityType.file ||
        await FileSystemEntity.type(journal.path, followLinks: false) != FileSystemEntityType.directory ||
        await FileSystemEntity.type(settled.path, followLinks: false) != FileSystemEntityType.notFound) {
      throw StateError('Нельзя безопасно очистить журнал восстановления.');
    }
    final manifest = File(p.join(journal.path, RestoreSnapshot.manifestFileName));
    if (await FileSystemEntity.type(manifest.path, followLinks: false) != FileSystemEntityType.file ||
        await marker.readAsString() != sha256.convert(await manifest.readAsBytes()).toString()) {
      throw StateError('Маркер завершения восстановления повреждён.');
    }
    await journal.rename(settled.path);
    await onStep?.call('renamed');
    await settled.delete(recursive: true);
    await onStep?.call('deleted');
    await marker.delete();
  }

  static Future<bool> recover({
    required Directory journal,
    required File liveDatabase,
    required Directory liveMedia,
    required Future<List<String>> Function(String path) validateDatabase,
    Future<void> Function(String step)? onStep,
  }) async {
    _validatePaths(journal, liveDatabase, liveMedia);
    final marker = File('${journal.path}.committed');
    final markerType = await FileSystemEntity.type(marker.path, followLinks: false);
    if (markerType != FileSystemEntityType.notFound) {
      if (markerType != FileSystemEntityType.file) {
        throw StateError('Некорректный маркер завершения восстановления.');
      }
      final journalType = await FileSystemEntity.type(journal.path, followLinks: false);
      final settled = Directory('${journal.path}.settled');
      final settledType = await FileSystemEntity.type(settled.path, followLinks: false);
      if (journalType == FileSystemEntityType.notFound) {
        if (settledType != FileSystemEntityType.notFound && settledType != FileSystemEntityType.directory) {
          throw StateError('Небезопасный каталог очистки журнала.');
        }
        final savedHash = await marker.readAsString();
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(savedHash)) {
          throw StateError('Маркер завершения восстановления повреждён.');
        }
        if (settledType == FileSystemEntityType.directory) {
          final manifest = File(p.join(settled.path, RestoreSnapshot.manifestFileName));
          if (await FileSystemEntity.type(manifest.path, followLinks: false) != FileSystemEntityType.file ||
              savedHash != sha256.convert(await manifest.readAsBytes()).toString()) {
            throw StateError('Нельзя проверить связь маркера с каталогом очистки.');
          }
          // A partially removed or modified snapshot is retained for inspection.
          await RestoreSnapshot.verifyStreaming(journalDirectory: settled);
          await settled.delete(recursive: true);
          await marker.delete();
        }
        // If deletion already finished, retain the marker as evidence. The
        // caller must reconcile that state before allowing another restore.
        return false;
      }
      if (journalType != FileSystemEntityType.directory || settledType != FileSystemEntityType.notFound) {
        throw StateError('Неоднозначное состояние журнала восстановления.');
      }
      final manifest = File(p.join(journal.path, RestoreSnapshot.manifestFileName));
      if (await FileSystemEntity.type(manifest.path, followLinks: false) != FileSystemEntityType.file) {
        throw StateError('Манифест завершённого восстановления отсутствует.');
      }
      final savedHash = await marker.readAsString();
      if (savedHash != sha256.convert(await manifest.readAsBytes()).toString()) {
        throw StateError('Маркер завершения восстановления повреждён.');
      }
      return false;
    }
    final databasePath = p.normalize(p.absolute(liveDatabase.path));
    for (final path in [databasePath, '$databasePath.recovery-write',
      '$databasePath-wal', '$databasePath-shm', '$databasePath-journal']) {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file) {
        throw StateError('Небезопасный объект рядом с базой: $path');
      }
    }
    // Verify the complete snapshot before touching live files.
    final snapshot = await RestoreSnapshot.verifyStreaming(journalDirectory: journal);
    final dbSnapshot = p.join(journal.path, RestoreSnapshot.databaseFileName);
    final issues = await validateDatabase(dbSnapshot);
    if (issues.isNotEmpty) {
      throw StateError('Снимок базы не прошёл проверку: ${issues.first}');
    }
    if (await FileSystemEntity.type(liveMedia.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw StateError('Каталог фотографий является ссылкой.');
    }
    if (await liveMedia.exists()) {
      await for (final entity in liveMedia.list(followLinks: false)) {
        if (entity is! File) {
          throw StateError('В каталоге фотографий найден неподдерживаемый объект.');
        }
      }
    }
    final tempDb = File('${liveDatabase.path}.recovery-write');
    await liveDatabase.parent.create(recursive: true);
    await _copyFlushed(File(dbSnapshot), tempDb);
    await onStep?.call('staged');
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final sidecar = File('${liveDatabase.path}$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
    if (await liveDatabase.exists()) await liveDatabase.delete();
    await onStep?.call('database_removed');
    await tempDb.rename(liveDatabase.path);
    await onStep?.call('database_restored');

    await liveMedia.create(recursive: true);
    await for (final entity in liveMedia.list(followLinks: false)) {
      if (entity is! File) throw StateError('Каталог фотографий изменился при откате.');
      await entity.delete();
    }
    await onStep?.call('media_cleared');
    for (final entry in snapshot.media.entries) {
      await _copyFlushed(
        File(p.join(journal.path, RestoreSnapshot.mediaDirectoryName, entry.key)),
        File(p.join(liveMedia.path, entry.key)),
      );
      await onStep?.call('media_written');
    }
    // Do not mark the rollback complete unless the installed bytes still
    // match the verified snapshot and SQLite can open them read-only.
    if (await liveDatabase.length() != snapshot.database.size ||
        (await sha256.bind(liveDatabase.openRead()).first).toString() !=
        snapshot.database.sha256) {
      throw StateError('Восстановленная база не совпадает со снимком.');
    }
    final restoredIssues = await validateDatabase(liveDatabase.path);
    if (restoredIssues.isNotEmpty) {
      throw StateError('Восстановленная база не прошла проверку: ${restoredIssues.first}');
    }
    final installed = <String>{};
    await for (final entity in liveMedia.list(followLinks: false)) {
      if (entity is! File) throw StateError('Каталог фотографий изменился при проверке.');
      final name = p.basename(entity.path);
      final expected = snapshot.media[name];
      if (expected == null ||
          await entity.length() != expected.size ||
          (await sha256.bind(entity.openRead()).first).toString() != expected.sha256) {
        throw StateError('Восстановленная фотография не совпадает со снимком.');
      }
      installed.add(name);
    }
    if (installed.length != snapshot.media.length) {
      throw StateError('Восстановлены не все фотографии из снимка.');
    }
    await onStep?.call('complete');
    await _writeSettledMarker(journal);
    await onStep?.call('settled');
    return true;
  }

  static Future<void> _copyFlushed(File source, File destination) async {
    if (await FileSystemEntity.type(source.path, followLinks: false) != FileSystemEntityType.file) {
      throw StateError('Файл снимка отсутствует или является ссылкой.');
    }
    final input = await source.open(mode: FileMode.read);
    RandomAccessFile? output;
    try {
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
  }
}
