import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import '../tool/recovery_prototype/recovery_lock.dart';

String _dartExecutable() {
  var dir = Directory(p.dirname(Platform.resolvedExecutable));
  final name = Platform.isWindows ? 'dart.exe' : 'dart';
  for (var i = 0; i < 10; i++) {
    final candidate = File(p.join(dir.path, 'dart-sdk', 'bin', name));
    if (candidate.existsSync()) return candidate.path;
    if (dir.parent.path == dir.path) break;
    dir = dir.parent;
  }
  throw StateError('Dart SDK executable could not be found.');
}

void main() {
  test('recovery actions wait for each other and an error releases the lock', () async {
    final root = await Directory.systemTemp.createTemp('ss_recovery_lock_');
    addTearDown(() => root.delete(recursive: true));
    final entered = Completer<void>();
    final release = Completer<void>();
    var secondEntered = false;
    final first = RecoveryLock.run(root, () async {
      entered.complete();
      await release.future;
      throw StateError('simulated failure');
    });
    final firstError = expectLater(first, throwsA(isA<StateError>()));
    await entered.future;
    final second = RecoveryLock.run(root, () async { secondEntered = true; });
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(secondEntered, isFalse);
    release.complete();
    await firstError;
    await second;
    expect(secondEntered, isTrue);
  });

  test('OS lock excludes another process and releases when owner is killed', () async {
    final root = await Directory.systemTemp.createTemp('ss_process_lock_');
    addTearDown(() => root.delete(recursive: true));
    final exe = _dartExecutable();
    final script = p.join('tool', 'recovery_prototype', 'lock_child.dart');
    Future<Process> start() => Process.start(exe, ['run', script, root.path],
        workingDirectory: Directory.current.path);
    final first = await start();
    var firstExited = false;
    unawaited(first.exitCode.then((_) { firstExited = true; }));
    Process? second;
    final firstAcquired = Completer<void>();
    final secondAttempted = Completer<void>();
    final secondAcquired = Completer<void>();
    final firstOutput = first.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      if (line == 'ACQUIRED' && !firstAcquired.isCompleted) firstAcquired.complete();
    });
    final firstErrors = first.stderr.drain<void>();
    StreamSubscription<String>? secondOutput;
    Future<void>? secondErrors;
    try {
      await Future.any<void>([
        firstAcquired.future,
        first.exitCode.then((code) => throw StateError('First lock process exited: $code')),
      ]).timeout(const Duration(seconds: 90));
      second = await start();
      secondOutput = second.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        if (line == 'ATTEMPTING' && !secondAttempted.isCompleted) secondAttempted.complete();
        if (line == 'ACQUIRED' && !secondAcquired.isCompleted) secondAcquired.complete();
      });
      secondErrors = second.stderr.drain<void>();
      await Future.any<void>([
        secondAttempted.future,
        second.exitCode.then((code) => throw StateError('Second lock process exited: $code')),
      ]).timeout(const Duration(seconds: 90));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(firstExited, isFalse);
      expect(secondAcquired.isCompleted, isFalse);
      expect(first.kill(ProcessSignal.sigkill), isTrue);
      await first.exitCode.timeout(const Duration(seconds: 20));
      await Future.any<void>([
        secondAcquired.future,
        second.exitCode.then((code) => throw StateError('Second lock process exited: $code')),
      ]).timeout(const Duration(seconds: 30));
    } finally {
      first.kill(ProcessSignal.sigkill);
      second?.kill(ProcessSignal.sigkill);
      await first.exitCode;
      if (second != null) await second.exitCode;
      await firstOutput.cancel();
      await secondOutput?.cancel();
      await firstErrors;
      await secondErrors;
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
