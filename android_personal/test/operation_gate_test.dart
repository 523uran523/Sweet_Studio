import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import '../tool/recovery_prototype/operation_gate.dart';

void main() {
  test(
    'closes entry synchronously, drains active work and permits nested work',
    () async {
      final gate = OperationGate();
      final continueOuter = Completer<void>();
      final events = <String>[];
      final active = gate.run(() async {
        events.add('active');
        await continueOuter.future;
        await gate.run(() async => events.add('nested'));
      });
      final restore = gate.runExclusive((proof) async {
        events.add('restore');
        proof.markVerified();
      });
      expect(gate.isClosed, isTrue);
      await expectLater(gate.run(() async {}), throwsStateError);
      expect(events, ['active']);
      continueOuter.complete();
      await active;
      await restore;
      expect(events, ['active', 'nested', 'restore']);
      expect(gate.isClosed, isFalse);
      await gate.run(() async => events.add('after'));
      expect(events.last, 'after');
    },
  );

  test(
    'failures and missing verification fail closed, retry can reopen',
    () async {
      final gate = OperationGate();
      await expectLater(
        gate.runExclusive<void>((proof) async => throw StateError('broken')),
        throwsStateError,
      );
      expect(gate.isClosed, isTrue);
      await expectLater(gate.run(() async {}), throwsStateError);
      await expectLater(
        gate.runExclusive<void>((proof) async {}),
        throwsStateError,
      );
      expect(gate.isClosed, isTrue);
      await gate.runExclusive<void>((proof) async => proof.markVerified());
      expect(gate.isClosed, isFalse);
    },
  );

  test('nested exclusive and concurrent exclusive are rejected', () async {
    final gate = OperationGate();
    await gate.run(() async {
      await expectLater(
        gate.runExclusive<void>((proof) async {}),
        throwsStateError,
      );
    });
    final finish = Completer<void>();
    final exclusive = gate.runExclusive((proof) async {
      await finish.future;
      proof.markVerified();
    });
    await expectLater(
      gate.runExclusive<void>((proof) async {}),
      throwsStateError,
    );
    finish.complete();
    await exclusive;
  });

  test('exclusive waits for operations it starts and stale zone cannot bypass closure', () async {
    final gate = OperationGate();
    final finishNested = Completer<void>();
    final entered = Completer<void>();
    late Future<void> Function() stale;
    final exclusive = gate.runExclusive((proof) async {
      stale = Zone.current.bindCallback(() => gate.run(() async {}));
      unawaited(
        gate.run(() async {
          entered.complete();
          await finishNested.future;
        }),
      );
      await entered.future;
      proof.markVerified();
    });
    await entered.future;
    await Future<void>.delayed(Duration.zero);
    expect(gate.isClosed, isTrue);
    finishNested.complete();
    await exclusive;
    final block = Completer<void>();
    final again = gate.runExclusive((proof) async {
      await block.future;
      proof.markVerified();
    });
    await expectLater(stale(), throwsStateError);
    block.complete();
    await again;
  });

  test('verification capability cannot be used after callback', () async {
    final gate = OperationGate();
    late GateVerification proof;
    await expectLater(
      gate.runExclusive<void>((p) async {
        proof = p;
      }),
      throwsStateError,
    );
    expect(proof.markVerified, throwsStateError);
    expect(gate.isClosed, isTrue);
  });
}
