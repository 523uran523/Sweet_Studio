import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/backup_service.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';

void main() {
  sqfliteFfiInit();

  test('manifest rejects missing or unsafe media list', () {
    expect(() => BackupManifest.fromJson({}), throwsA(isA<BackupValidationException>()));
    expect(
      () => BackupManifest.fromJson({'mediaChecksums': {'media/../image.jpg': 'a' * 64}}),
      throwsA(isA<BackupValidationException>()),
    );
    expect(BackupManifest.fromJson({'mediaChecksums': <String, String>{}}).mediaChecksums, isEmpty);
  });

  test('backup rejects missing listed photo and keeps separate exports', () async {
    final ws = await _BackupTestWorkspace.create();
    addTearDown(ws.dispose);
    await expectLater(
      () => BackupService.createBackupZip(
        db: ws.db, mediaStore: _MissingListedMediaStore(ws.media.rootDir), outputDir: ws.exportDir,
      ),
      throwsA(isA<BackupValidationException>()),
    );
    final first = await BackupService.createBackupZip(db: ws.db, mediaStore: ws.media, outputDir: ws.exportDir);
    final second = await BackupService.createBackupZip(db: ws.db, mediaStore: ws.media, outputDir: ws.exportDir);
    expect(first.path, isNot(second.path));
    expect(await first.exists(), isTrue);
    expect(await second.exists(), isTrue);
  });

  test('ZIP backup export, SHA-256 tamper rejection, and full restore with media', () async {
    final sandbox = await Directory.systemTemp.createTemp('ss_backup_test_');
    addTearDown(() async {
      if (await sandbox.exists()) await sandbox.delete(recursive: true);
    });

    final dbPath = p.join(sandbox.path, 'sweet_studio.db');
    final db = await AppDatabase.openAtPath(dbPath, factory: databaseFactoryFfi);
    final media = MediaStore(Directory(p.join(sandbox.path, 'app_docs')));
    final exportDir = Directory(p.join(sandbox.path, 'exports'));
    final tempDir = Directory(p.join(sandbox.path, 'tmp'));
    await tempDir.create(recursive: true);

    await db.seedDemoData(todayIso: '2026-05-01');
    final savedPhoto = await media.savePhotoBytes(
      Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      ext: 'jpg',
      preferredName: 'cake_demo.jpg',
    );
    final firstRec = (await db.getRecipes()).first;
    await db.upsertRecipe(firstRec.copyWith(photoPath: savedPhoto));

    final zipFile = await BackupService.createBackupZip(
      db: db,
      mediaStore: media,
      outputDir: exportDir,
    );
    expect(await zipFile.exists(), isTrue);

    // 1. Tamper with ZIP archive and confirm validation rejects without touching active DB
    final rawZip = await zipFile.readAsBytes();
    final decoded = ZipDecoder().decodeBytes(rawZip);
    final tamperedArchive = Archive();
    for (final f in decoded) {
      if (f.name == 'sweet_studio.db') {
        final altered = List<int>.from(f.content as List<int>);
        altered[altered.length - 1] ^= 0xFF;
        tamperedArchive.addFile(ArchiveFile(f.name, altered.length, altered));
      } else {
        final content = f.content as List<int>;
        tamperedArchive.addFile(ArchiveFile(f.name, content.length, content));
      }
    }
    final tamperedZip = File(p.join(exportDir.path, 'tampered.zip'));
    await tamperedZip.writeAsBytes(ZipEncoder().encode(tamperedArchive));

    await expectLater(
      () => BackupService.inspectBackupZip(
        zipPath: tamperedZip.path,
        tempRoot: tempDir,
        dbFactory: databaseFactoryFfi,
      ),
      throwsA(isA<BackupValidationException>()),
    );

    // 2. Clear active workspace completely, then restore from valid ZIP
    await db.clearAllBusinessData(isDemoMode: false);
    await media.clearAllMedia();
    expect(await db.getRecipes(), isEmpty);
    expect(media.resolvePhotoFile(savedPhoto), isNull);

    final inspection = await BackupService.inspectBackupZip(
      zipPath: zipFile.path,
      tempRoot: tempDir,
      dbFactory: databaseFactoryFfi,
    );
    expect(inspection.manifest.recordCounts['recipes'], 3);
    expect(inspection.mediaCount, 1);

    await BackupService.restoreFromInspection(
      inspection: inspection,
      targetDb: db,
      targetMedia: media,
      tempRoot: tempDir,
    );
    await inspection.dispose();

    expect((await db.getRecipes()).length, 3);
    expect((await db.getOrders()).length, 2);
    final restoredPhoto = media.resolvePhotoFile(savedPhoto);
    expect(restoredPhoto, isNotNull);
    expect(await restoredPhoto!.readAsBytes(), [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(await db.checkIntegrity(), isEmpty);

    await db.close();
  });

  test('snapshot failure leaves live database and media untouched', () async {
    final ws = await _BackupTestWorkspace.create();
    addTearDown(ws.dispose);

    await ws.db.seedDemoData(todayIso: '2026-05-01');
    final backupPhoto = await ws.media.savePhotoBytes(
      Uint8List.fromList([1, 2, 3]),
      ext: 'jpg',
      preferredName: 'backup.jpg',
    );
    final zip = await BackupService.createBackupZip(
      db: ws.db,
      mediaStore: ws.media,
      outputDir: ws.exportDir,
    );
    final inspection = await BackupService.inspectBackupZip(
      zipPath: zip.path,
      tempRoot: ws.tempDir,
      dbFactory: databaseFactoryFfi,
    );
    addTearDown(inspection.dispose);

    await ws.db.clearAllBusinessData(isDemoMode: false);
    await ws.media.clearAllMedia();
    final livePhoto = await ws.media.savePhotoBytes(
      Uint8List.fromList([9, 9, 9]),
      ext: 'jpg',
      preferredName: 'live.jpg',
    );

    await expectLater(
      () => BackupService.restoreFromInspection(
        inspection: inspection,
        targetDb: ws.db,
        targetMedia: _ThrowingListMediaStore(ws.media.rootDir),
        tempRoot: ws.tempDir,
      ),
      throwsA(isA<FileSystemException>()),
    );

    // Snapshot failed before mutation: the cleared live workspace must stay
    // cleared, and its media must not be replaced by the backup media.
    expect(await ws.db.getRecipes(), isEmpty);
    final liveFile = ws.media.resolvePhotoFile(livePhoto);
    expect(liveFile, isNotNull);
    expect(await liveFile!.readAsBytes(), [9, 9, 9]);
    expect(ws.media.resolvePhotoFile(backupPhoto), isNull);
  });

  test('media snapshot failure mid-way keeps uncaptured media', () async {
    final ws = await _BackupTestWorkspace.create();
    addTearDown(ws.dispose);

    await ws.db.seedDemoData(todayIso: '2026-05-01');
    final firstPhoto = await ws.media.savePhotoBytes(
      Uint8List.fromList([1, 1, 1]),
      ext: 'jpg',
      preferredName: 'a_keep.jpg',
    );
    final secondPhoto = await ws.media.savePhotoBytes(
      Uint8List.fromList([2, 2, 2]),
      ext: 'jpg',
      preferredName: 'b_fail.jpg',
    );
    final zip = await BackupService.createBackupZip(
      db: ws.db,
      mediaStore: ws.media,
      outputDir: ws.exportDir,
    );
    final inspection = await BackupService.inspectBackupZip(
      zipPath: zip.path,
      tempRoot: ws.tempDir,
      dbFactory: databaseFactoryFfi,
    );
    addTearDown(inspection.dispose);

    await expectLater(
      () => BackupService.restoreFromInspection(
        inspection: inspection,
        targetDb: ws.db,
        targetMedia: _ThrowingResolveMediaStore(
          ws.media.rootDir,
          failOn: 'b_fail.jpg',
        ),
        tempRoot: ws.tempDir,
      ),
      throwsA(isA<FileSystemException>()),
    );

    // The first media file was already captured before the failure. The old
    // implementation cleared all media and restored only that first file,
    // losing b_fail.jpg.
    final firstFile = ws.media.resolvePhotoFile(firstPhoto);
    final secondFile = ws.media.resolvePhotoFile(secondPhoto);
    expect(firstFile, isNotNull);
    expect(secondFile, isNotNull);
    expect(await firstFile!.readAsBytes(), [1, 1, 1]);
    expect(await secondFile!.readAsBytes(), [2, 2, 2]);
    expect((await ws.db.getRecipes()).length, 3);
  });

  test('failure during media apply rolls back database and media', () async {
    final ws = await _BackupTestWorkspace.create();
    addTearDown(ws.dispose);

    await ws.db.seedDemoData(todayIso: '2026-05-01');
    final backupPhoto = await ws.media.savePhotoBytes(
      Uint8List.fromList([1, 2, 3]),
      ext: 'jpg',
      preferredName: 'cake_demo.jpg',
    );
    final zip = await BackupService.createBackupZip(
      db: ws.db,
      mediaStore: ws.media,
      outputDir: ws.exportDir,
    );
    final inspection = await BackupService.inspectBackupZip(
      zipPath: zip.path,
      tempRoot: ws.tempDir,
      dbFactory: databaseFactoryFfi,
    );
    addTearDown(inspection.dispose);

    await ws.db.clearAllBusinessData(isDemoMode: false);
    await ws.media.clearAllMedia();
    final livePhoto = await ws.media.savePhotoBytes(
      Uint8List.fromList([9, 9, 9]),
      ext: 'jpg',
      preferredName: 'live.jpg',
    );

    await expectLater(
      () => BackupService.restoreFromInspection(
        inspection: inspection,
        targetDb: ws.db,
        targetMedia: _FailingSaveMediaStore(
          ws.media.rootDir,
          failOn: 'cake_demo.jpg',
        ),
        tempRoot: ws.tempDir,
      ),
      throwsA(isA<FileSystemException>()),
    );

    // The incoming database was written before the media failure, so the
    // rollback must restore the pre-restore (empty) database and live media.
    expect(await ws.db.getRecipes(), isEmpty);
    final liveFile = ws.media.resolvePhotoFile(livePhoto);
    expect(liveFile, isNotNull);
    expect(await liveFile!.readAsBytes(), [9, 9, 9]);
    expect(ws.media.resolvePhotoFile(backupPhoto), isNull);
    expect(await ws.db.checkIntegrity(), isEmpty);
  });

  test('rollback failure is surfaced instead of being suppressed', () async {
    final ws = await _BackupTestWorkspace.create();
    addTearDown(ws.dispose);

    await ws.db.seedDemoData(todayIso: '2026-05-01');
    await ws.media.savePhotoBytes(
      Uint8List.fromList([1, 2, 3]),
      ext: 'jpg',
      preferredName: 'cake_demo.jpg',
    );
    final zip = await BackupService.createBackupZip(
      db: ws.db,
      mediaStore: ws.media,
      outputDir: ws.exportDir,
    );
    final inspection = await BackupService.inspectBackupZip(
      zipPath: zip.path,
      tempRoot: ws.tempDir,
      dbFactory: databaseFactoryFfi,
    );
    addTearDown(inspection.dispose);

    await ws.db.clearAllBusinessData(isDemoMode: false);
    await ws.media.clearAllMedia();
    await ws.media.savePhotoBytes(
      Uint8List.fromList([9, 9, 9]),
      ext: 'jpg',
      preferredName: 'live.jpg',
    );

    Object? caught;
    try {
      await BackupService.restoreFromInspection(
        inspection: inspection,
        targetDb: ws.db,
        targetMedia: _FailingSaveAndRollbackMediaStore(
          ws.media.rootDir,
          failSaveOn: 'cake_demo.jpg',
        ),
        tempRoot: ws.tempDir,
      );
    } catch (e) {
      caught = e;
    }

    expect(caught, isA<BackupRestoreException>());
    final restoreError = caught as BackupRestoreException;
    expect(restoreError.cause, isA<FileSystemException>());
    expect(restoreError.rollbackError, isA<FileSystemException>());
    expect(restoreError.toString(), contains('Ошибка отката'));
    expect(restoreError.recoveryDirectory, isNotNull);
    expect(
      await Directory(restoreError.recoveryDirectory!).exists(),
      isTrue,
    );
    expect(await File(p.join(restoreError.recoveryDirectory!, 'prev.db')).exists(), isTrue);
    expect(
      await File(p.join(restoreError.recoveryDirectory!, 'prev_media', 'live.jpg')).readAsBytes(),
      [9, 9, 9],
    );
  });
}

class _BackupTestWorkspace {
  _BackupTestWorkspace({
    required this.sandbox,
    required this.db,
    required this.media,
    required this.exportDir,
    required this.tempDir,
  });

  final Directory sandbox;
  final AppDatabase db;
  final MediaStore media;
  final Directory exportDir;
  final Directory tempDir;

  static Future<_BackupTestWorkspace> create() async {
    final sandbox = await Directory.systemTemp.createTemp('ss_backup_test_');
    final db = await AppDatabase.openAtPath(
      p.join(sandbox.path, 'sweet_studio.db'),
      factory: databaseFactoryFfi,
    );
    final tempDir = Directory(p.join(sandbox.path, 'tmp'));
    await tempDir.create(recursive: true);
    return _BackupTestWorkspace(
      sandbox: sandbox,
      db: db,
      media: MediaStore(Directory(p.join(sandbox.path, 'app_docs'))),
      exportDir: Directory(p.join(sandbox.path, 'exports')),
      tempDir: tempDir,
    );
  }

  Future<void> dispose() async {
    await db.close();
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  }
}

class _MissingListedMediaStore extends MediaStore {
  _MissingListedMediaStore(super.rootDir);

  @override
  Future<List<String>> listMediaFilenames() async => ['missing.jpg'];
}

class _ThrowingListMediaStore extends MediaStore {
  _ThrowingListMediaStore(super.rootDir);

  @override
  Future<List<String>> listMediaFilenames() async {
    throw FileSystemException(
      'simulated snapshot listing failure',
      rootDir.path,
    );
  }
}

class _ThrowingResolveMediaStore extends MediaStore {
  _ThrowingResolveMediaStore(super.rootDir, {required this.failOn});

  final String failOn;

  @override
  File? resolvePhotoFile(String? storedName) {
    if (storedName == failOn) {
      throw FileSystemException(
        'simulated snapshot read failure',
        storedName,
      );
    }
    return super.resolvePhotoFile(storedName);
  }
}

class _FailingSaveMediaStore extends MediaStore {
  _FailingSaveMediaStore(super.rootDir, {required this.failOn});

  final String failOn;

  @override
  Future<String> savePhotoBytes(
    Uint8List bytes, {
    String ext = 'jpg',
    String? preferredName,
  }) async {
    if (preferredName == failOn) {
      throw FileSystemException('simulated media write failure', preferredName);
    }
    return super.savePhotoBytes(bytes, ext: ext, preferredName: preferredName);
  }
}

class _FailingSaveAndRollbackMediaStore extends _FailingSaveMediaStore {
  _FailingSaveAndRollbackMediaStore(
    super.rootDir, {
    required String failSaveOn,
  }) : super(failOn: failSaveOn);

  int _clearCalls = 0;

  @override
  Future<void> clearAllMedia() async {
    _clearCalls++;
    if (_clearCalls >= 2) {
      throw FileSystemException(
        'simulated rollback clear failure',
        mediaDir.path,
      );
    }
    return super.clearAllMedia();
  }
}
