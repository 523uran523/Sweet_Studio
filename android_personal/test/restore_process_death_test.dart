import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/data/app_database.dart';

import '../tool/recovery_prototype/restore_recovery.dart';
import '../tool/recovery_prototype/restore_snapshot.dart';

String _dartExecutable() {
  var dir = Directory(p.dirname(Platform.resolvedExecutable));
  final binary = Platform.isWindows ? 'dart.exe' : 'dart';
  for (var i = 0; i < 10; i++) {
    final candidate = File(p.join(dir.path, 'dart-sdk', 'bin', binary));
    if (candidate.existsSync()) return candidate.path;
    if (dir.parent.path == dir.path) break;
    dir = dir.parent;
  }
  throw StateError('Dart SDK executable could not be found.');
}

void main() {
  sqfliteFfiInit();
  for (final stopAt in ['database_removed', 'media_cleared', 'settled']) {
    test('recovery resumes after the process is killed at $stopAt', () async {
      final root = await Directory.systemTemp.createTemp('ss_kill_recovery_');
      addTearDown(() => root.delete(recursive: true));
      final dbFile = File(p.join(root.path, 'studio.db'));
      final db = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      await db.seedDemoData(todayIso: '2026-05-01');
      final bytes = await db.exportDatabaseBytes();
      await db.clearAllBusinessData(isDemoMode: false);
      await db.close();
      final media = Directory(p.join(root.path, 'media'));
      await media.create();
      await File(p.join(media.path, 'new.jpg')).writeAsBytes([9]);
      final journal = Directory(p.join(root.path, 'journal'));
      await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: bytes,
          mediaBytes: {'old.jpg': [1, 2, 3]});

      final child = await Process.start(_dartExecutable(), [
        'run', p.join('tool', 'recovery_prototype', 'recovery_child.dart'),
        journal.path, dbFile.path, media.path, stopAt, AppDatabase.schemaVersion.toString(),
      ], workingDirectory: Directory.current.path);
      addTearDown(() => child.kill());
      final ready = Completer<void>();
      final errors = StringBuffer();
      final outputSub = child.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        if (line == 'REACHED:$stopAt' && !ready.isCompleted) ready.complete();
      });
      final errorSub = child.stderr.transform(utf8.decoder).listen((chunk) {
        if (errors.length < 3000) errors.write(chunk.substring(0, chunk.length.clamp(0, 3000 - errors.length)));
      });
      try {
        await Future.any<void>([
          ready.future,
          child.exitCode.then((code) => throw StateError('Child exited $code: $errors')),
        ]).timeout(const Duration(seconds: 90));
        expect(child.kill(ProcessSignal.sigkill), isTrue);
        await child.exitCode.timeout(const Duration(seconds: 20));
      } finally {
        await outputSub.cancel();
        await errorSub.cancel();
      }

      await PendingRestoreRecovery.recover(
        journal: journal, liveDatabase: dbFile, liveMedia: media, validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(path, dbFactory: databaseFactoryFfi),
      );
      final restored = await AppDatabase.openAtPath(dbFile.path, factory: databaseFactoryFfi);
      expect((await restored.getOrders()).length, 2);
      await restored.close();
      expect(await File(p.join(media.path, 'old.jpg')).readAsBytes(), [1, 2, 3]);
      expect(await File(p.join(media.path, 'new.jpg')).exists(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
