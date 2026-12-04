import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/models.dart';
import '../tool/recovery_prototype/mutation_barrier.dart';

void main() {
  sqfliteFfiInit();
  test('recovery blocks new writes and waits for an in-flight operation', () async {
    final barrier = MutationBarrier();
    final release = Completer<void>();
    final started = Completer<void>();
    final write = barrier.runOperation(() async { started.complete(); await release.future; });
    await started.future;
    var recoveryEntered = false;
    final recovery = barrier.runRecovery((completion) async {
      recoveryEntered = true;
      completion.markSettled();
    });
    expect(barrier.isBlocked, isTrue);
    await expectLater(() => barrier.runOperation(() async {}), throwsA(isA<StateError>()));
    await expectLater(() => barrier.runRecovery((_) async {}), throwsA(isA<StateError>()));
    expect(recoveryEntered, isFalse);
    release.complete();
    await write;
    await recovery;
    expect(recoveryEntered, isTrue);
    expect(barrier.isBlocked, isFalse);
  });

  test('failed or unconfirmed recovery keeps the gate closed until a safe retry', () async {
    final barrier = MutationBarrier();
    await expectLater(() => barrier.runRecovery((completion) async {
      completion.markSettled();
      throw StateError('failure after marker');
    }), throwsA(isA<StateError>()));
    expect(barrier.isBlocked, isTrue);
    await expectLater(() => barrier.runOperation(() async {}), throwsA(isA<StateError>()));
    await barrier.runRecovery((_) async {});
    expect(barrier.isBlocked, isTrue);
    await barrier.runRecovery((completion) async { completion.markSettled(); });
    expect(barrier.isBlocked, isFalse);
    expect(await barrier.runOperation(() async => 42), 42);
  });

  test('recovery sees a completed order and photo from an earlier operation', () async {
    final root = await Directory.systemTemp.createTemp('ss_barrier_data_');
    addTearDown(() => root.delete(recursive: true));
    final db = await AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi);
    addTearDown(db.close);
    final barrier = MutationBarrier();
    final started = Completer<void>();
    final release = Completer<void>();
    final photo = File(p.join(root.path, 'photo.jpg'));
    final write = barrier.runOperation(() async {
      started.complete();
      await release.future;
      await photo.writeAsBytes([4, 5, 6]);
      await db.upsertOrder(Order(
        id: 'new', orderNumber: '1', title: 'Торт', clientName: 'Клиент',
        priceCents: 100, costCents: 20, createdAt: '2026-01-01',
      ));
    });
    await started.future;
    var orderCount = -1;
    List<int>? photoBytes;
    final recovery = barrier.runRecovery((completion) async {
      orderCount = (await db.getOrders()).length;
      photoBytes = await photo.readAsBytes();
      completion.markSettled();
    });
    expect(barrier.isBlocked, isTrue);
    release.complete();
    await write;
    await recovery;
    expect(orderCount, 1);
    expect(photoBytes, [4, 5, 6]);
  });
}
