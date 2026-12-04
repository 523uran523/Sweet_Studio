import 'dart:async';
import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'restore_recovery.dart';

/// Synthetic subprocess used only by the interruption test.
Future<void> main(List<String> args) async {
  if (args.length != 5) throw ArgumentError('Expected journal, database, media, step and schema version.');
  sqfliteFfiInit();
  await PendingRestoreRecovery.recover(
    journal: Directory(args[0]),
    liveDatabase: File(args[1]),
    liveMedia: Directory(args[2]),
    validateDatabase: (path) async {
      final db = await databaseFactoryFfi.openDatabase(
        path, options: OpenDatabaseOptions(readOnly: true),
      );
      try {
        final checks = await db.rawQuery('PRAGMA integrity_check');
        final foreignKeys = await db.rawQuery('PRAGMA foreign_key_check');
        final issues = <String>[
          for (final row in checks)
            if (row.values.first.toString().toLowerCase() != 'ok') row.values.first.toString(),
          if (foreignKeys.isNotEmpty) 'foreign key violation',
        ];
        final version = ((await db.rawQuery('PRAGMA user_version')).first.values.first as num).toInt();
        if (version < 1 || version > int.parse(args[4])) issues.add('unsupported schema $version');
        if (version >= 2 && version <= int.parse(args[4])) {
          final columns = await db.rawQuery('PRAGMA table_info(orders)');
          if (!columns.any((column) => column['name'] == 'delivered_at')) {
            issues.add('missing delivered_at');
          }
        }
        final tables = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
        final names = tables.map((e) => e['name']).toSet();
        for (final requiredName in ['studio_profile', 'recipes', 'orders', 'inventory_items',
          'stock_lots', 'stock_movements', 'suppliers', 'purchases', 'production_runs',
          'clients', 'work_items', 'accounts', 'money_transactions', 'time_entries']) {
          if (!names.contains(requiredName)) issues.add('missing $requiredName');
        }
        return issues;
      } finally {
        await db.close();
      }
    },
    onStep: (step) async {
      if (step == args[3]) {
        stdout.writeln('REACHED:$step');
        await stdout.flush();
        final keepAlive = Timer.periodic(const Duration(seconds: 30), (_) {});
        try {
          await Completer<void>().future;
        } finally {
          keepAlive.cancel();
        }
      }
    },
  );
}
