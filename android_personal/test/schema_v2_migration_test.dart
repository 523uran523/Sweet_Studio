import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/backup_service.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/models.dart';

void main() {
  sqfliteFfiInit();

  test('reopening a missing live database does not create an empty one', () async {
    final dir = await Directory.systemTemp.createTemp('ss_missing_reopen_');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'live.db');
    final db = await AppDatabase.openAtPath(path, factory: databaseFactoryFfi);
    addTearDown(db.close);
    await db.seedDemoData(todayIso: '2026-05-01');
    await db.close();
    await File(path).delete();

    await expectLater(db.exportDatabaseBytes, throwsA(isA<StateError>()));
    expect(await File(path).exists(), isFalse);
  });

  /// Turns a freshly created current file into the exact v1 shape the released
  /// app wrote: no `orders.delivered_at` and `PRAGMA user_version = 1`.
  Future<void> downgradeToV1(String path) async {
    final db = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    try {
      final columns = await db.rawQuery('PRAGMA table_info(orders)');
      if (columns.any((c) => c['name']?.toString() == 'delivered_at')) {
        await db.execute('ALTER TABLE orders DROP COLUMN delivered_at');
      }
      await db.execute('PRAGMA user_version = 1');
    } finally {
      await db.close();
    }
  }

  Future<int> userVersion(String path) async {
    final db = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    try {
      final rows = await db.rawQuery('PRAGMA user_version');
      return (rows.first.values.first as num).toInt();
    } finally {
      await db.close();
    }
  }

  Future<bool> hasDeliveredAt(String path) async {
    final db = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    try {
      final rows = await db.rawQuery('PRAGMA table_info(orders)');
      return rows.any((c) => c['name']?.toString() == 'delivered_at');
    } finally {
      await db.close();
    }
  }

  test('v1 file with retained records migrates to the current schema without inventing dates',
      () async {
    final dir = await Directory.systemTemp.createTemp('ss_v1_migrate_');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'sweet_studio.db');

    final original = await AppDatabase.openAtPath(
      path,
      factory: databaseFactoryFfi,
    );
    await original.seedDemoData(todayIso: '2026-05-01');
    final beforeOrders = await original.getOrders();
    final beforeRecipes = await original.getRecipes();
    await original.close();

    await downgradeToV1(path);
    expect(await userVersion(path), 1);
    expect(await hasDeliveredAt(path), isFalse);

    final migrated = await AppDatabase.openAtPath(
      path,
      factory: databaseFactoryFfi,
    );
    addTearDown(migrated.close);

    expect(await userVersion(path), AppDatabase.schemaVersion);
    expect(await hasDeliveredAt(path), isTrue);

    final afterOrders = await migrated.getOrders();
    expect(
      afterOrders.map((o) => o.id).toSet(),
      beforeOrders.map((o) => o.id).toSet(),
    );
    expect((await migrated.getRecipes()).length, beforeRecipes.length);
    expect(afterOrders.every((o) => o.deliveredAt == null), isTrue);

    final legacyDelivered =
        afterOrders.firstWhere((o) => o.id == 'ord_demo_2');
    expect(legacyDelivered.status, OrderStatus.delivered);
    expect(legacyDelivered.deliveredAt, isNull);
    expect(await migrated.checkIntegrity(), isEmpty);
  });

  test('old v1 ZIP validates against its manifest and restores with reopen migration',
      () async {
    final dir = await Directory.systemTemp.createTemp('ss_v1_backup_');
    addTearDown(() => dir.delete(recursive: true));

    // Build a real v1 file with retained business records.
    final sourcePath = p.join(dir.path, 'source', 'sweet_studio.db');
    await Directory(p.dirname(sourcePath)).create(recursive: true);
    final source = await AppDatabase.openAtPath(
      sourcePath,
      factory: databaseFactoryFfi,
    );
    await source.seedDemoData(todayIso: '2026-05-01');
    await source.close();
    await downgradeToV1(sourcePath);
    final v1Bytes = await File(sourcePath).readAsBytes();
    expect(await userVersion(sourcePath), 1);

    final manifest = BackupManifest(
      formatVersion: 1,
      schemaVersion: 1,
      appVersion: '0.9.0+1',
      createdAt: '2026-05-02T10:00:00',
      dbFileName: 'sweet_studio.db',
      dbSha256: BackupService.sha256Hex(v1Bytes),
      recordCounts: const {'orders': 2, 'recipes': 3},
      mediaChecksums: const {},
    );
    final archive = Archive()
      ..addFile(ArchiveFile('sweet_studio.db', v1Bytes.length, v1Bytes));
    final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
    final zipPath = p.join(dir.path, 'old_v1.zip');
    await File(zipPath).writeAsBytes(ZipEncoder().encode(archive));

    final tempRoot = Directory(p.join(dir.path, 'tmp'))..createSync(recursive: true);
    final inspection = await BackupService.inspectBackupZip(
      zipPath: zipPath,
      tempRoot: tempRoot,
      dbFactory: databaseFactoryFfi,
    );
    addTearDown(inspection.dispose);
    expect(inspection.manifest.schemaVersion, 1);

    final livePath = p.join(dir.path, 'live', 'sweet_studio.db');
    await Directory(p.dirname(livePath)).create(recursive: true);
    final live = await AppDatabase.openAtPath(
      livePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(live.close);
    await live.seedDemoData(todayIso: '2026-06-01');
    expect((await live.getOrders()).length, 2);

    await BackupService.restoreFromInspection(
      inspection: inspection,
      targetDb: live,
      targetMedia: MediaStore(Directory(p.join(dir.path, 'live_docs'))),
      tempRoot: tempRoot,
    );

    // The restored bytes were v1; reopening the live connection must migrate.
    expect(await userVersion(livePath), AppDatabase.schemaVersion);
    expect(await hasDeliveredAt(livePath), isTrue);

    final restoredOrders = await live.getOrders();
    expect(restoredOrders.length, 2);
    expect(restoredOrders.every((o) => o.deliveredAt == null), isTrue);
    expect(
      restoredOrders.firstWhere((o) => o.id == 'ord_demo_2').status,
      OrderStatus.delivered,
    );
    expect((await live.getRecipes()).length, 3);
    expect(await live.checkIntegrity(), isEmpty);

    // Legacy delivered row keeps NULL when moved to closed (no fabrication)...
    await live.updateOrderStatus(
      'ord_demo_2',
      OrderStatus.closed,
      atIso: '2026-06-10T10:00:00',
    );
    expect(
      (await live.getOrders())
          .firstWhere((o) => o.id == 'ord_demo_2')
          .deliveredAt,
      isNull,
    );

    // ...while a genuine new delivery transition records its real date.
    await live.updateOrderStatus(
      'ord_demo_1',
      OrderStatus.delivered,
      atIso: '2026-06-10T12:00:00',
    );
    expect(
      (await live.getOrders())
          .firstWhere((o) => o.id == 'ord_demo_1')
          .deliveredAt,
      '2026-06-10T12:00:00',
    );
  });

  test('schema validation follows the backup manifest, v1 or v2', () async {
    final dir = await Directory.systemTemp.createTemp('ss_manifest_schema_');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'candidate.db');

    final db = await AppDatabase.openAtPath(
      path,
      factory: databaseFactoryFfi,
    );
    await db.seedDemoData(todayIso: '2026-05-01');
    await db.rawDb.execute('ALTER TABLE orders DROP COLUMN delivered_at');
    await db.rawDb.execute('PRAGMA user_version = 2');
    await db.close();

    final v2Issues = await AppDatabase.validateExternalDatabaseFile(
      path,
      dbFactory: databaseFactoryFfi,
      expectedSchemaVersion: 2,
    );
    expect(v2Issues, anyElement(contains('delivered_at')));

    // The same physical file declared as a v1 backup is valid: old manifests
    // do not require delivered_at, and migration happens on restore/reopen.
    final db1 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db1.execute('PRAGMA user_version = 1');
    await db1.close();
    final v1Issues = await AppDatabase.validateExternalDatabaseFile(
      path,
      dbFactory: databaseFactoryFfi,
      expectedSchemaVersion: 1,
    );
    expect(v1Issues, isEmpty);
  });
}
