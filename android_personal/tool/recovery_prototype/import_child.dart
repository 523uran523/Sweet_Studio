import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'restore_journal.dart';

Future<void> main(List<String> args) async {
  final root = Directory(args[0]);
  final stopAt = args[1];
  final support = Directory(p.join(root.path, 'support'));
  final media = Directory(p.join(root.path, 'media'));
  final liveDb = File(p.join(root.path, 'live.db'));
  await RestoreJournal.runCandidate(
    support: support,
    databaseSnapshot: File(p.join(root.path, 'old.db')),
    mediaSnapshot: {'old.jpg': File(p.join(root.path, 'old.jpg'))},
    liveDatabase: liveDb,
    liveMedia: media,
    apply: () async {
      await liveDb.writeAsBytes(
        await File(p.join(root.path, 'new.db')).readAsBytes(),
        flush: true,
      );
      await media.delete(recursive: true);
      await media.create();
      await File(p.join(media.path, 'new.jpg')).writeAsBytes([9], flush: true);
    },
    verifyApplied: () async {},
    onStep: (step) async {
      if (step == stopAt) {
        stdout.writeln('REACHED:$step');
        await stdout.flush();
        final timer = Timer.periodic(const Duration(seconds: 30), (_) {});
        try {
          await Completer<void>().future;
        } finally {
          timer.cancel();
        }
      }
    },
  );
}
