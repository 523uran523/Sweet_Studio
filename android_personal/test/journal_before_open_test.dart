import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../tool/recovery_prototype/restore_journal.dart';
import '../tool/recovery_prototype/restore_snapshot.dart';
import '../tool/recovery_prototype/restore_recovery.dart';

import 'package:sweet_studio_personal/data/app_database.dart';

String dartBin() {
  var dir = Directory(p.dirname(Platform.resolvedExecutable));
  for (var i = 0; i < 10; i++) {
    final f = File(
      p.join(
        dir.path,
        'dart-sdk',
        'bin',
        Platform.isWindows ? 'dart.exe' : 'dart',
      ),
    );
    if (f.existsSync()) return f.path;
    dir = dir.parent;
  }
  throw StateError('No Dart SDK');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  for (final stop in ['published', 'applied', 'committed']) {
    test('startup after interrupted import at $stop', () async {
      final root = await Directory.systemTemp.createTemp('journal_boot_');
      addTearDown(() async {
        await root.delete(recursive: true);
      });
      final support = Directory(p.join(root.path, 'support'))..createSync();
      final media = Directory(p.join(root.path, 'media'))..createSync();
      final live = File(p.join(root.path, 'live.db'));
      final db = await AppDatabase.openAtPath(
        live.path,
        factory: databaseFactoryFfi,
      );
      await db.seedDemoData(todayIso: '2026-05-01');
      final oldBytes = await db.exportDatabaseBytes();
      await db.clearAllBusinessData(isDemoMode: false);
      final newBytes = await db.exportDatabaseBytes();
      await db.close();
      await File(p.join(root.path, 'old.db')).writeAsBytes(oldBytes);
      await File(p.join(root.path, 'new.db')).writeAsBytes(newBytes);
      await live.writeAsBytes(oldBytes);
      await File(p.join(root.path, 'old.jpg')).writeAsBytes([1, 2, 3]);
      await File(p.join(media.path, 'old.jpg')).writeAsBytes([1, 2, 3]);
      final child = await Process.start(dartBin(), [
        'run',
        'tool/recovery_prototype/import_child.dart',
        root.path,
        stop,
      ], workingDirectory: Directory.current.path);
      addTearDown(() => child.kill());
      final hit = Completer<void>();
      final errs = StringBuffer();
      final outSub = child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (line == 'REACHED:$stop' && !hit.isCompleted) hit.complete();
          });
      final errSub = child.stderr.transform(utf8.decoder).listen((chunk) {
        if (errs.length < 3000) {
          errs.write(
            chunk.substring(0, chunk.length.clamp(0, 3000 - errs.length)),
          );
        }
      });
      try {
        await Future.any<void>([
          hit.future,
          child.exitCode.then((code) => throw StateError('child $code $errs')),
        ]).timeout(const Duration(seconds: 90));
        expect(child.kill(ProcessSignal.sigkill), isTrue);
        await child.exitCode.timeout(const Duration(seconds: 20));
      } finally {
        await outSub.cancel();
        await errSub.cancel();
      }
      var opened = false;
      Future<AppDatabase> start() async {
        await RestoreJournal.recoverBeforeOpen(
          support: support,
          liveDatabase: live,
          liveMedia: media,
          validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(
            path,
            dbFactory: databaseFactoryFfi,
          ),
        );
        opened = true;
        return AppDatabase.openAtPath(live.path, factory: databaseFactoryFfi);
      }

      if (stop == 'committed') {
        await expectLater(start(), throwsStateError);
        expect(opened, isFalse);
        expect(
          await Directory(p.join(support.path, RestoreJournal.name)).exists(),
          isTrue,
        );
      } else {
        final restored = await start();
        expect(opened, isTrue);
        expect((await restored.getOrders()).length, 2);
        expect(await File(p.join(media.path, 'old.jpg')).readAsBytes(), [
          1,
          2,
          3,
        ]);
        expect(await File(p.join(media.path, 'new.jpg')).exists(), isFalse);
        expect(
          await Directory(p.join(support.path, RestoreJournal.name)).exists(),
          isFalse,
        );
        await restored.close();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
  test('corrupt snapshot fails before database is opened', () async {
    final root = await Directory.systemTemp.createTemp('journal_corrupt_');
    addTearDown(() async => root.delete(recursive: true));
    final support = Directory(p.join(root.path, 'support'))..createSync();
    final media = Directory(p.join(root.path, 'media'))..createSync();
    final live = File(p.join(root.path, 'live.db'));
    final db = await AppDatabase.openAtPath(
      live.path,
      factory: databaseFactoryFfi,
    );
    await db.seedDemoData(todayIso: '2026-05-01');
    final before = await db.exportDatabaseBytes();
    await db.close();
    final journal = Directory(p.join(support.path, RestoreJournal.name));
    await RestoreSnapshot.stage(
      journalDirectory: journal,
      databaseBytes: before,
      mediaBytes: {
        'a.jpg': [1],
      },
    );
    await File(p.join(journal.path, 'media', 'a.jpg')).writeAsBytes([2]);
    await expectLater(
      RestoreJournal.recoverBeforeOpen(
        support: support,
        liveDatabase: live,
        liveMedia: media,
        validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(
          path,
          dbFactory: databaseFactoryFfi,
        ),
      ),
      throwsA(isA<Object>()),
    );
    expect(await live.readAsBytes(), before);
    expect(await journal.exists(), isTrue);
  });

  test('completed rollback is verified before removing its marker', () async {
    final root = await Directory.systemTemp.createTemp('journal_settled_');
    addTearDown(() async => root.delete(recursive: true));
    final support = Directory(p.join(root.path, 'support'))..createSync();
    final media = Directory(p.join(root.path, 'media'))..createSync();
    final live = File(p.join(root.path, 'live.db'));
    final db = await AppDatabase.openAtPath(
      live.path,
      factory: databaseFactoryFfi,
    );
    await db.seedDemoData(todayIso: '2026-05-01');
    final before = await db.exportDatabaseBytes();
    await db.close();
    final journal = Directory(p.join(support.path, RestoreJournal.name));
    await RestoreSnapshot.stage(
      journalDirectory: journal,
      databaseBytes: before,
      mediaBytes: {
        'old.jpg': [1, 2, 3],
      },
    );
    await PendingRestoreRecovery.recover(
      journal: journal,
      liveDatabase: live,
      liveMedia: media,
      validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(
        path,
        dbFactory: databaseFactoryFfi,
      ),
    );
    await RestoreJournal.recoverBeforeOpen(
      support: support,
      liveDatabase: live,
      liveMedia: media,
      validateDatabase: (path) => AppDatabase.validateExternalDatabaseFile(
        path,
        dbFactory: databaseFactoryFfi,
      ),
    );
    expect(await journal.exists(), isFalse);
    expect(await File(p.join(media.path, 'old.jpg')).readAsBytes(), [1, 2, 3]);
  });
}
