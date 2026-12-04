import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';

void main() {
  sqfliteFfiInit();

  test('startup refuses to open data when an old restore snapshot remains', () async {
    final dir = await Directory.systemTemp.createTemp('ss_pending_restore_');
    addTearDown(() => dir.delete(recursive: true));
    final pending = Directory(p.join(dir.path, 'pre_restore_safety_interrupted'));
    await pending.create();
    final snapshot = File(p.join(pending.path, 'prev.db'));
    await snapshot.writeAsBytes([1, 2, 3]);
    var opened = false;
    await expectLater(
      () => StudioStore.bootstrap(
        recoveryDirectory: () async => dir,
        openDatabase: () async {
          opened = true;
          throw StateError('database must not be opened');
        },
      ),
      throwsA(isA<UnfinishedRestoreException>()),
    );
    expect(opened, isFalse);
    expect(await snapshot.readAsBytes(), [1, 2, 3]);
  });

  test('bootstrap failure closes the database without replacing existing data', () async {
    final dir = await Directory.systemTemp.createTemp('ss_boot_failure_');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'studio.db');
    final db = await AppDatabase.openAtPath(path, factory: databaseFactoryFfi);
    await db.seedDemoData(todayIso: '2026-05-01');
    expect((await db.getOrders()).length, 2);

    await expectLater(
      () => StudioStore.bootstrap(
        openDatabase: () async => db,
        createMedia: () async => throw FileSystemException('simulated startup error'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(db.rawDb.isOpen, isFalse);
    final reopened = await AppDatabase.openAtPath(path, factory: databaseFactoryFfi);
    expect((await reopened.getOrders()).length, 2);
    await reopened.close();
  });
}
