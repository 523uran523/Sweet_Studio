import 'dart:async';
import 'dart:io';

import 'recovery_lock.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Expected one temporary directory.');
  stdout.writeln('ATTEMPTING');
  await stdout.flush();
  await RecoveryLock.run(Directory(args.single), () async {
    stdout.writeln('ACQUIRED');
    await stdout.flush();
    final keepAlive = Timer.periodic(const Duration(seconds: 30), (_) {});
    try {
      await Completer<void>().future;
    } finally {
      keepAlive.cancel();
    }
  });
}
