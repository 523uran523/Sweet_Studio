import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../data/app_database.dart';
import 'media_store.dart';
import 'money_format.dart';

class BackupValidationException implements Exception {
  BackupValidationException(this.message);
  final String message;

  @override
  String toString() => message;
}

class BackupRestoreException implements Exception {
  BackupRestoreException(
    this.message, {
    required this.cause,
    required this.causeStackTrace,
    required this.rollbackError,
    required this.rollbackStackTrace,
    this.recoveryDirectory,
  });

  final String message;
  final Object cause;
  final StackTrace causeStackTrace;
  final Object rollbackError;
  final StackTrace rollbackStackTrace;
  final String? recoveryDirectory;

  @override
  String toString() {
    final buffer = StringBuffer(message)
      ..write('\nИсходная ошибка: $cause')
      ..write('\nОшибка отката: $rollbackError');
    final dir = recoveryDirectory;
    if (dir != null) {
      buffer.write('\nРезервные данные сохранены в: $dir');
    }
    return buffer.toString();
  }
}

class BackupManifest {
  const BackupManifest({
    required this.formatVersion,
    required this.schemaVersion,
    required this.appVersion,
    required this.createdAt,
    required this.dbFileName,
    required this.dbSha256,
    required this.recordCounts,
    required this.mediaChecksums,
  });

  final int formatVersion;
  final int schemaVersion;
  final String appVersion;
  final String createdAt;
  final String dbFileName;
  final String dbSha256;
  final Map<String, int> recordCounts;
  final Map<String, String> mediaChecksums;

  Map<String, dynamic> toJson() => {
        'formatVersion': formatVersion,
        'schemaVersion': schemaVersion,
        'appVersion': appVersion,
        'createdAt': createdAt,
        'dbFileName': dbFileName,
        'dbSha256': dbSha256,
        'recordCounts': recordCounts,
        'mediaChecksums': mediaChecksums,
      };

  factory BackupManifest.fromJson(Map<String, dynamic> json) {
    final countsRaw = json['recordCounts'];
    final counts = <String, int>{};
    if (countsRaw is Map) {
      for (final entry in countsRaw.entries) {
        if (entry.value is num) {
          counts[entry.key.toString()] = (entry.value as num).toInt();
        }
      }
    }
    final mediaRaw = json['mediaChecksums'];
    final media = <String, String>{};
    if (mediaRaw is! Map) {
      throw BackupValidationException('В манифесте отсутствует список фотографий.');
    }
    for (final entry in mediaRaw.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw BackupValidationException('Некорректная запись фотографии в манифесте.');
      }
      final name = entry.key as String;
      if (!RegExp(r'^media/[a-zA-Z0-9._-]+$').hasMatch(name) ||
          name == 'media/.' || name == 'media/..' ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(entry.value as String)) {
        throw BackupValidationException('Некорректная запись фотографии в манифесте.');
      }
      media[name] = entry.value as String;
    }
    return BackupManifest(
      formatVersion: (json['formatVersion'] as num?)?.toInt() ?? 0,
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 0,
      appVersion: (json['appVersion'] ?? '') as String,
      createdAt: (json['createdAt'] ?? '') as String,
      dbFileName: (json['dbFileName'] ?? 'sweet_studio.db') as String,
      dbSha256: (json['dbSha256'] ?? '') as String,
      recordCounts: counts,
      mediaChecksums: media,
    );
  }
}

class BackupInspection {
  const BackupInspection({
    required this.manifest,
    required this.stagingDir,
    required this.extractedDbFile,
    required this.mediaCount,
    required this.totalMediaBytes,
  });

  final BackupManifest manifest;
  final Directory stagingDir;
  final File extractedDbFile;
  final int mediaCount;
  final int totalMediaBytes;

  Future<void> dispose() async {
    if (await stagingDir.exists()) {
      await stagingDir.delete(recursive: true);
    }
  }
}

class BackupService {
  static const int currentFormatVersion = 1;
  static const String appVersion = '1.0.0+1';

  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  static Future<File> createBackupZip({
    required AppDatabase db,
    required MediaStore mediaStore,
    required Directory outputDir,
  }) async {
    if (!await outputDir.exists()) {
      await outputDir.create(recursive: true);
    }

    final counts = await db.getRecordCounts();
    final dbBytes = await db.exportDatabaseBytes();
    final dbHash = sha256Hex(dbBytes);

    final mediaFiles = await mediaStore.listMediaFilenames();
    final mediaChecksums = <String, String>{};
    final archive = Archive();

    archive.addFile(
      ArchiveFile('sweet_studio.db', dbBytes.length, dbBytes),
    );

    for (final filename in mediaFiles) {
      final f = mediaStore.resolvePhotoFile(filename);
      if (f == null || !await f.exists()) {
        throw BackupValidationException('Не удалось прочитать фотографию $filename; копия не создана.');
      }
      final bytes = await f.readAsBytes();
      final rel = 'media/$filename';
      mediaChecksums[rel] = sha256Hex(bytes);
      archive.addFile(ArchiveFile(rel, bytes.length, bytes));
    }

    final nowIso = DateTime.now().toIso8601String();
    final manifest = BackupManifest(
      formatVersion: currentFormatVersion,
      schemaVersion: AppDatabase.schemaVersion,
      appVersion: appVersion,
      createdAt: nowIso,
      dbFileName: 'sweet_studio.db',
      dbSha256: dbHash,
      recordCounts: counts,
      mediaChecksums: mediaChecksums,
    );

    final manifestBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
    );
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );

    final zipBytes = ZipEncoder().encode(archive);
    final stamp = todayIsoDate();
    final outFile = File(
      p.join(outputDir.path, 'sweet_studio_backup_${stamp}_${DateTime.now().microsecondsSinceEpoch}.zip'),
    );
    await outFile.writeAsBytes(zipBytes, flush: true);
    await db.updateLastBackupAt(nowIso);
    return outFile;
  }

  static Future<BackupInspection> inspectBackupZip({
    required String zipPath,
    required Directory tempRoot,
    DatabaseFactory? dbFactory,
  }) async {
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) {
      throw BackupValidationException('Файл резервной копии не найден.');
    }

    final bytes = await zipFile.readAsBytes();
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw BackupValidationException(
        'Архив повреждён или не является ZIP-файлом.',
      );
    }

    final staging = Directory(
      p.join(tempRoot.path, newId('backup_stage')),
    );
    await staging.create(recursive: true);

    try {
      for (final file in archive) {
        if (!file.isFile) continue;
        final normalized = p.posix.normalize(file.name.replaceAll('\\', '/'));
        if (normalized.startsWith('..') || p.posix.isAbsolute(normalized)) {
          throw BackupValidationException(
            'Недопустимый путь внутри архива: ${file.name}',
          );
        }
        final outFile = File(p.joinAll([staging.path, ...normalized.split('/')]));
        await outFile.parent.create(recursive: true);
        final content = file.content as List<int>;
        await outFile.writeAsBytes(content, flush: true);
      }

      final manifestFile = File(p.join(staging.path, 'manifest.json'));
      if (!await manifestFile.exists()) {
        throw BackupValidationException(
          'В архиве отсутствует manifest.json — это не резервная копия SweetStudio.',
        );
      }

      Map<String, dynamic> manifestJson;
      try {
        final decoded = jsonDecode(await manifestFile.readAsString());
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException();
        }
        manifestJson = decoded;
      } catch (_) {
        throw BackupValidationException('manifest.json повреждён.');
      }

      final manifest = BackupManifest.fromJson(manifestJson);
      if (manifest.formatVersion != currentFormatVersion) {
        throw BackupValidationException(
          'Неподдерживаемая версия формата копии (${manifest.formatVersion}).',
        );
      }
      if (manifest.schemaVersion <= 0 ||
          manifest.schemaVersion > AppDatabase.schemaVersion) {
        throw BackupValidationException(
          'Копия создана более новой версией приложения (схема ${manifest.schemaVersion}, текущая ${AppDatabase.schemaVersion}). Обновите приложение.',
        );
      }

      final dbName = p.basename(manifest.dbFileName);
      final extractedDb = File(p.join(staging.path, dbName));
      if (!await extractedDb.exists()) {
        throw BackupValidationException('В архиве отсутствует файл базы данных.');
      }

      final dbBytes = await extractedDb.readAsBytes();
      final actualDbHash = sha256Hex(dbBytes);
      if (actualDbHash != manifest.dbSha256) {
        throw BackupValidationException(
          'Контрольная сумма базы данных не совпадает. Файл повреждён или изменён.',
        );
      }

      var mediaBytesTotal = 0;
      for (final entry in manifest.mediaChecksums.entries) {
        final relParts = entry.key.replaceAll('\\', '/').split('/');
        final mediaFile = File(p.joinAll([staging.path, ...relParts]));
        if (!await mediaFile.exists()) {
          throw BackupValidationException(
            'В копии отсутствует медиафайл ${entry.key}.',
          );
        }
        final mBytes = await mediaFile.readAsBytes();
        if (sha256Hex(mBytes) != entry.value) {
          throw BackupValidationException(
            'Повреждён медиафайл ${entry.key} (неверная контрольная сумма).',
          );
        }
        mediaBytesTotal += mBytes.length;
      }

      final integrityErrors = await AppDatabase.validateExternalDatabaseFile(
        extractedDb.path,
        dbFactory: dbFactory,
      );
      if (integrityErrors.isNotEmpty) {
        throw BackupValidationException(
          'База в копии не прошла проверку целостности: ${integrityErrors.first}',
        );
      }

      return BackupInspection(
        manifest: manifest,
        stagingDir: staging,
        extractedDbFile: extractedDb,
        mediaCount: manifest.mediaChecksums.length,
        totalMediaBytes: mediaBytesTotal,
      );
    } catch (e) {
      if (await staging.exists()) {
        await staging.delete(recursive: true);
      }
      rethrow;
    }
  }

  static Future<void> restoreFromInspection({
    required BackupInspection inspection,
    required AppDatabase targetDb,
    required MediaStore targetMedia,
    required Directory tempRoot,
  }) async {
    final safetyDir = Directory(
      p.join(tempRoot.path, newId('pre_restore_safety')),
    );
    await safetyDir.create(recursive: true);

    final prevDbFile = File(p.join(safetyDir.path, 'prev.db'));
    final prevMediaDir = Directory(p.join(safetyDir.path, 'prev_media'));
    final incomingDbFile = File(p.join(safetyDir.path, 'incoming.db'));
    final incomingMediaDir = Directory(p.join(safetyDir.path, 'incoming_media'));

    var mutationStarted = false;
    var keepSafetyDir = false;
    Object? failure;
    StackTrace? failureStack;
    Object? rollbackFailure;
    StackTrace? rollbackFailureStack;

    try {
      // Snapshot the live state to disk before touching anything. If any part
      // of this phase fails, the live database and media are still untouched.
      final prevDbBytes = await targetDb.exportDatabaseBytes();
      await prevDbFile.writeAsBytes(prevDbBytes, flush: true);

      await prevMediaDir.create(recursive: true);
      for (final name in await targetMedia.listMediaFilenames()) {
        final f = targetMedia.resolvePhotoFile(name);
        if (f == null || !await f.exists()) {
          throw FileSystemException('Не удалось сохранить исходное фото', name);
        }
        final staged = File(p.join(prevMediaDir.path, p.basename(name)));
        await staged.writeAsBytes(await f.readAsBytes(), flush: true);
      }

      // Stage the complete incoming state durably before mutating live data.
      final incomingDbBytes = await inspection.extractedDbFile.readAsBytes();
      await incomingDbFile.writeAsBytes(incomingDbBytes, flush: true);

      await incomingMediaDir.create(recursive: true);
      final incomingMedia = <String, File>{};
      for (final rel in inspection.manifest.mediaChecksums.keys) {
        final relParts = rel.replaceAll('\\', '/').split('/');
        final srcFile = File(
          p.joinAll([inspection.stagingDir.path, ...relParts]),
        );
        if (!await srcFile.exists()) {
          throw BackupValidationException(
            'В копии отсутствует медиафайл $rel.',
          );
        }
        final filename = p.basename(rel);
        final staged = File(p.join(incomingMediaDir.path, filename));
        await staged.writeAsBytes(await srcFile.readAsBytes(), flush: true);
        incomingMedia[filename] = staged;
      }

      // Only from this point on can the live data change, so only now is a
      // rollback required if something goes wrong.
      mutationStarted = true;
      await targetDb.replaceDatabaseWithBytes(
        await incomingDbFile.readAsBytes(),
      );

      await targetMedia.clearAllMedia();
      for (final entry in incomingMedia.entries) {
        await targetMedia.savePhotoBytes(
          await entry.value.readAsBytes(),
          preferredName: entry.key,
        );
      }

      final issues = await targetDb.checkIntegrity();
      if (issues.isNotEmpty) {
        throw BackupValidationException(
          'После восстановления выявлена ошибка БД: ${issues.first}',
        );
      }

      mutationStarted = false;
    } catch (e, st) {
      failure = e;
      failureStack = st;
      if (mutationStarted) {
        try {
          await _rollbackFromSafetyDir(
            targetDb: targetDb,
            targetMedia: targetMedia,
            safetyDir: safetyDir,
          );
        } catch (e, st) {
          rollbackFailure = e;
          rollbackFailureStack = st;
          // Keep the durable snapshot so the user can recover manually.
          keepSafetyDir = true;
        }
      }
    } finally {
      if (!keepSafetyDir) {
        try {
          if (await safetyDir.exists()) {
            await safetyDir.delete(recursive: true);
          }
        } catch (_) {
          // Cleanup is best effort; the restore outcome takes precedence.
        }
      }
    }

    if (failure == null) return;

    if (rollbackFailure != null) {
      throw BackupRestoreException(
        'Восстановление не удалось, и автоматический откат также завершился '
        'ошибкой. Исходные данные могут быть неполными.',
        cause: failure,
        causeStackTrace: failureStack!,
        rollbackError: rollbackFailure,
        rollbackStackTrace: rollbackFailureStack!,
        recoveryDirectory: safetyDir.path,
      );
    }

    Error.throwWithStackTrace(failure, failureStack!);
  }

  static Future<void> _rollbackFromSafetyDir({
    required AppDatabase targetDb,
    required MediaStore targetMedia,
    required Directory safetyDir,
  }) async {
    final prevDbFile = File(p.join(safetyDir.path, 'prev.db'));
    if (!await prevDbFile.exists()) {
      throw StateError('Не найден снимок базы для отката восстановления.');
    }
    await targetDb.replaceDatabaseWithBytes(await prevDbFile.readAsBytes());

    final prevMediaDir = Directory(p.join(safetyDir.path, 'prev_media'));
    if (!await prevMediaDir.exists()) {
      throw StateError('Не найдены исходные фото для отката восстановления.');
    }

    final entries = await prevMediaDir.list(followLinks: false).toList();
    entries.sort((a, b) => a.path.compareTo(b.path));
    await targetMedia.clearAllMedia();
    for (final entity in entries) {
      if (entity is! File) continue;
      await targetMedia.savePhotoBytes(
        await entity.readAsBytes(),
        preferredName: p.basename(entity.path),
      );
    }
  }
}
