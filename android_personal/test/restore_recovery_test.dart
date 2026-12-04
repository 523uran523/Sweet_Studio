import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../tool/recovery_prototype/restore_recovery.dart';
import '../tool/recovery_prototype/restore_snapshot.dart';
import 'package:sweet_studio_personal/data/app_database.dart';

void main() {
  sqfliteFfiInit();

  for (final stopAt in ['staged', 'database_removed', 'database_restored', 'media_cleared', 'media_written', 'complete', 'settled']) {
    test('recovery can restart after interruption at $stopAt', () async {
      final root = await Directory.systemTemp.createTemp('ss_recovery_test_');
      addTearDown(() => root.delete(recursive: true));
      final dbFile = File(p.join(root.path, 'db', 'studio.db'));
      await dbFile.parent.create();
      final media = Directory(p.join(root.path, 'media'));
      await media.create();
      final original = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      await original.seedDemoData(todayIso: '2026-05-01');
      final originalBytes = await original.exportDatabaseBytes();
      await original.close();
      final journal = Directory(p.join(root.path, 'journal'));
      final photoBytes = stopAt == 'media_written'
          ? Uint8List.fromList(List<int>.generate(512 * 1024, (i) => i % 251))
          : Uint8List.fromList([1, 2, 3]);
      await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: originalBytes,
          mediaBytes: {'original.jpg': photoBytes});
      // A crash while writing the success marker must not prevent rollback.
      await File('${journal.path}.committed.tmp').writeAsString('partial');

      final current = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      await current.clearAllBusinessData(isDemoMode: false);
      await current.close();
      await File(p.join(media.path, 'new.jpg')).writeAsBytes([9]);
      var faultInjected = false;
      await expectLater(
        () => PendingRestoreRecovery.recover(
          journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
          onStep: (step) async {
            if (!faultInjected && step == stopAt) {
              faultInjected = true;
              throw StateError('simulated process interruption');
            }
          },
        ),
        throwsA(isA<StateError>()),
      );
      expect(await journal.exists(), isTrue);
      await PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      );
      final restored = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      expect((await restored.getOrders()).length, 2);
      await restored.close();
      expect(await File(p.join(media.path, 'original.jpg')).readAsBytes(), photoBytes);
      expect(await File(p.join(media.path, 'new.jpg')).exists(), isFalse);
      expect(await journal.exists(), isTrue);
      expect(await File('${journal.path}.committed.tmp').exists(), isFalse);
      await PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      );
      expect(await File(p.join(media.path, 'original.jpg')).readAsBytes(), photoBytes);
    });
  }

  test('damaged snapshot leaves current database and photo intact', () async {
    final root = await Directory.systemTemp.createTemp('ss_recovery_invalid_');
    addTearDown(() => root.delete(recursive: true));
    final dbFile = File(p.join(root.path, 'studio.db'));
    final live = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
    await live.seedDemoData(todayIso: '2026-05-01');
    final bytes = await live.exportDatabaseBytes();
    await live.close();
    final media = Directory(p.join(root.path, 'media'));
    await media.create();
    final photo = File(p.join(media.path, 'live.jpg'));
    await photo.writeAsBytes([7, 8, 9]);
    final journal = Directory(p.join(root.path, 'journal'));
    await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: bytes);
    await File(p.join(journal.path, RestoreSnapshot.databaseFileName)).writeAsBytes([0, 1]);
    final before = await dbFile.readAsBytes();
    await expectLater(
      () => PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      ),
      throwsA(isA<RestoreSnapshotException>()),
    );
    expect(await dbFile.readAsBytes(), before);
    expect(await photo.readAsBytes(), [7, 8, 9]);
  });

  test('snapshot from a newer schema cannot replace the live database', () async {
    final root = await Directory.systemTemp.createTemp('ss_recovery_version_');
    addTearDown(() => root.delete(recursive: true));
    final dbFile = File(p.join(root.path, 'studio.db'));
    final db = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
    await db.seedDemoData(todayIso: '2026-05-01');
    final bytes = await db.exportDatabaseBytes();
    await db.close();
    final newer = File(p.join(root.path, 'newer.db'));
    await newer.writeAsBytes(bytes);
    final raw = await databaseFactoryFfi.openDatabase(newer.path);
    await raw.execute('PRAGMA user_version = ${AppDatabase.schemaVersion + 1}');
    await raw.close();
    final journal = Directory(p.join(root.path, 'journal'));
    await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: await newer.readAsBytes());
    final media = Directory(p.join(root.path, 'media'));
    await media.create();
    final photo = File(p.join(media.path, 'current.jpg'));
    await photo.writeAsBytes([7, 8]);
    final before = await dbFile.readAsBytes();
    await expectLater(
      () => PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media,
        validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      ),
      throwsA(isA<StateError>()),
    );
    expect(await dbFile.readAsBytes(), before);
    expect(await photo.readAsBytes(), [7, 8]);
  });

  test('committed restore is not rolled back and a damaged marker fails closed', () async {
    final root = await Directory.systemTemp.createTemp('ss_committed_test_');
    addTearDown(() => root.delete(recursive: true));
    final dbFile = File(p.join(root.path, 'studio.db'));
    final original = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
    await original.seedDemoData(todayIso: '2026-05-01');
    final bytes = await original.exportDatabaseBytes();
    await original.clearAllBusinessData(isDemoMode: false);
    await original.close();
    final media = Directory(p.join(root.path, 'media'));
    await media.create();
    final photo = File(p.join(media.path, 'new.jpg'));
    await photo.writeAsBytes([9]);
    final journal = Directory(p.join(root.path, 'journal'));
    await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: bytes,
        mediaBytes: {'old.jpg': [1]});
    await PendingRestoreRecovery.markCommitted(journal);
    final didRestore = await PendingRestoreRecovery.recover(
      journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
    );
    expect(didRestore, isFalse);
    expect(await photo.readAsBytes(), [9]);
    final current = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
    expect(await current.getOrders(), isEmpty);
    await current.close();

    await File('${journal.path}.committed').writeAsString('broken');
    await expectLater(
      () => PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      ),
      throwsA(isA<StateError>()),
    );
    expect(await photo.readAsBytes(), [9]);
  });

  for (final changedPart in ['database', 'media']) {
    test('changed restored $changedPart is rejected before the success marker', () async {
      final root = await Directory.systemTemp.createTemp('ss_recovery_verify_');
      addTearDown(() => root.delete(recursive: true));
      final dbFile = File(p.join(root.path, 'studio.db'));
      final original = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      await original.seedDemoData(todayIso: '2026-05-01');
      final bytes = await original.exportDatabaseBytes();
      await original.close();
      final media = Directory(p.join(root.path, 'media'));
      await media.create();
      final journal = Directory(p.join(root.path, 'journal'));
      await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: bytes,
          mediaBytes: {'photo.jpg': [1, 2, 3]});
      var modified = false;
      await expectLater(
        () => PendingRestoreRecovery.recover(
          journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
          onStep: (step) async {
            if (!modified && changedPart == 'database' && step == 'database_restored') {
              modified = true;
              await dbFile.writeAsBytes([0, 1, 2]);
            }
            if (!modified && changedPart == 'media' && step == 'media_written') {
              modified = true;
              await File(p.join(media.path, 'photo.jpg')).writeAsBytes([3, 2, 1]);
            }
          },
        ),
        throwsA(isA<StateError>()),
      );
      expect(await File('${journal.path}.committed').exists(), isFalse);
      expect(await journal.exists(), isTrue);
      expect(await PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      ), isTrue);
      expect(await File(p.join(media.path, 'photo.jpg')).readAsBytes(), [1, 2, 3]);
    });
  }

  for (final stopAt in ['renamed', 'deleted']) {
    test('interrupted settled-journal cleanup resumes safely after $stopAt', () async {
      final root = await Directory.systemTemp.createTemp('ss_cleanup_test_');
      addTearDown(() => root.delete(recursive: true));
      final dbFile = File(p.join(root.path, 'studio.db'));
      final db = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      await db.seedDemoData(todayIso: '2026-05-01');
      final bytes = await db.exportDatabaseBytes();
      await db.close();
      final media = Directory(p.join(root.path, 'media'));
      await media.create();
      final photo = File(p.join(media.path, 'live.jpg'));
      await photo.writeAsBytes([3, 2, 1]);
      final journal = Directory(p.join(root.path, 'journal'));
      await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: bytes);
      await PendingRestoreRecovery.markCommitted(journal);
      await expectLater(
        () => PendingRestoreRecovery.cleanupSettled(journal, liveDatabase: dbFile, liveMedia: media, onStep: (step) async {
          if (step == stopAt) throw StateError('simulated process interruption');
        }),
        throwsA(isA<StateError>()),
      );
      final result = await PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      );
      expect(result, isFalse);
      expect(await photo.readAsBytes(), [3, 2, 1]);
      expect(await File('${journal.path}.committed').exists(), stopAt == 'deleted');
      expect(await Directory('${journal.path}.settled').exists(), isFalse);
      final loaded = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      expect((await loaded.getOrders()).length, 2);
      await loaded.close();
    });
  }

  test('changed cleanup directory is retained instead of recursively deleted', () async {
    final root = await Directory.systemTemp.createTemp('ss_cleanup_unknown_');
    addTearDown(() => root.delete(recursive: true));
    final dbFile = File(p.join(root.path, 'studio.db'));
    final db = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
    final bytes = await db.exportDatabaseBytes();
    await db.close();
    final journal = Directory(p.join(root.path, 'journal'));
    await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: bytes);
    await PendingRestoreRecovery.markCommitted(journal);
    await expectLater(
      () => PendingRestoreRecovery.cleanupSettled(journal,
        liveDatabase: dbFile, liveMedia: Directory(p.join(root.path, 'media')),
        onStep: (_) async => throw StateError('stop')),
      throwsA(isA<StateError>()),
    );
    final unknown = File(p.join('${journal.path}.settled', 'unrelated.txt'));
    await unknown.writeAsString('keep');
    await expectLater(
      () => PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: Directory(p.join(root.path, 'media')),
        validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      ),
      throwsA(isA<RestoreSnapshotException>()),
    );
    expect(await unknown.readAsString(), 'keep');
    expect(await File('${journal.path}.committed').exists(), isTrue);
  });

  test('cleanup rejects a settled path that overlaps the live media', () async {
    final root = await Directory.systemTemp.createTemp('ss_cleanup_overlap_');
    addTearDown(() => root.delete(recursive: true));
    final dbFile = File(p.join(root.path, 'studio.db'));
    final db = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
    final bytes = await db.exportDatabaseBytes();
    await db.close();
    final journal = Directory(p.join(root.path, 'journal'));
    await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: bytes,
        mediaBytes: {'photo.jpg': [4, 5, 6]});
    await PendingRestoreRecovery.markCommitted(journal);
    final settled = await journal.rename('${journal.path}.settled');
    final photo = File(p.join(settled.path, 'media', 'photo.jpg'));
    await expectLater(
      () => PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: Directory(p.join(settled.path, 'media')),
        validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      ),
      throwsA(isA<StateError>()),
    );
    expect(await photo.readAsBytes(), [4, 5, 6]);
  });
}
