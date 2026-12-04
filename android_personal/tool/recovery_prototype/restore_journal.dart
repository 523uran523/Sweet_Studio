import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';

import 'recovery_lock.dart';
import 'restore_recovery.dart';
import 'restore_snapshot.dart';

/// EXPERIMENTAL: Requires app-wide exclusive access before it may be used.
/// The user-facing import remains disabled until all access paths are gated.
class RestoreJournal {
  RestoreJournal._();
  static const name = 'restore_journal_v1';

  static Directory _journal(Directory support) =>
      Directory(p.join(support.path, name));

  /// The database snapshot and all media must already represent a stable state.
  /// Callers must close the live DB before [apply] and retain exclusive access.
  static Future<void> runCandidate({
    required Directory support,
    required File databaseSnapshot,
    required Map<String, File> mediaSnapshot,
    required File liveDatabase,
    required Directory liveMedia,
    required Future<void> Function() apply,
    required Future<void> Function() verifyApplied,
    Future<void> Function(String)? onStep,
  }) => RecoveryLock.run(support, () async {
    final journal = _journal(support);
    for (final path in [
      journal.path,
      '${journal.path}.committed',
      '${journal.path}.settled',
      '${journal.path}.committed.tmp',
    ]) {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw StateError('Неразрешённое состояние журнала восстановления.');
      }
    }
    await RestoreSnapshot.stageFiles(
      journalDirectory: journal,
      databaseFile: databaseSnapshot,
      mediaFiles: mediaSnapshot,
    );
    await onStep?.call('published');
    // Any failure after publication intentionally retains the rollback journal.
    await apply();
    await onStep?.call('applied');
    await verifyApplied();
    await PendingRestoreRecovery.markCommitted(journal);
    await onStep?.call('committed');
    await PendingRestoreRecovery.cleanupSettled(
      journal,
      liveDatabase: liveDatabase,
      liveMedia: liveMedia,
    );
  });

  /// Must run before opening the live database. Never deletes ambiguous data.
  static Future<void> recoverBeforeOpen({
    required Directory support,
    required File liveDatabase,
    required Directory liveMedia,
    required Future<List<String>> Function(String path) validateDatabase,
    Future<void> Function(String)? onStep,
  }) => RecoveryLock.run(support, () async {
    final journal = _journal(support);
    final jt = await FileSystemEntity.type(journal.path, followLinks: false);
    final marker = await FileSystemEntity.type(
      '${journal.path}.committed',
      followLinks: false,
    );
    final settled = await FileSystemEntity.type(
      '${journal.path}.settled',
      followLinks: false,
    );
    final temporary = await FileSystemEntity.type(
      '${journal.path}.committed.tmp',
      followLinks: false,
    );
    if (jt == FileSystemEntityType.notFound &&
        marker == FileSystemEntityType.notFound &&
        settled == FileSystemEntityType.notFound &&
        temporary == FileSystemEntityType.notFound) {
      return;
    }
    // A committed or partially cleaned journal needs an authenticated manifest
    // of the installed target state, which this experiment does not yet have.
    if (marker != FileSystemEntityType.notFound ||
        settled != FileSystemEntityType.notFound) {
      // Only a complete rollback matching the old snapshot can be recognized.
      // A committed incoming state has no authenticated receipt in this candidate.
      if (marker != FileSystemEntityType.file ||
          jt != FileSystemEntityType.directory ||
          settled != FileSystemEntityType.notFound) {
        throw StateError(
          'Неоднозначное состояние восстановления. Данные и журнал сохранены.',
        );
      }
      final snapshot = await RestoreSnapshot.verifyStreaming(
        journalDirectory: journal,
      );
      if (!await liveDatabase.exists() ||
          await liveDatabase.length() != snapshot.database.size ||
          (await sha256.bind(liveDatabase.openRead()).first).toString() !=
              snapshot.database.sha256 ||
          (await validateDatabase(liveDatabase.path)).isNotEmpty ||
          !await liveMedia.exists()) {
        throw StateError(
          'Завершённое восстановление требует проверки. Данные и журнал сохранены.',
        );
      }
      final found = <String>{};
      await for (final entity in liveMedia.list(followLinks: false)) {
        if (entity is! File) {
          throw StateError('Неоднозначные данные фотографий.');
        }
        final fileName = p.basename(entity.path);
        final expected = snapshot.media[fileName];
        if (expected == null ||
            await entity.length() != expected.size ||
            (await sha256.bind(entity.openRead()).first).toString() !=
                expected.sha256) {
          throw StateError(
            'Завершённое восстановление требует проверки фотографий.',
          );
        }
        found.add(fileName);
      }
      if (found.length != snapshot.media.length) {
        throw StateError('Часть фотографий отсутствует.');
      }
      await PendingRestoreRecovery.cleanupSettled(
        journal,
        liveDatabase: liveDatabase,
        liveMedia: liveMedia,
      );
      return;
    }
    if (jt != FileSystemEntityType.directory) {
      throw StateError(
        'Неоднозначный журнал восстановления. Данные сохранены.',
      );
    }
    await PendingRestoreRecovery.recover(
      journal: journal,
      liveDatabase: liveDatabase,
      liveMedia: liveMedia,
      validateDatabase: validateDatabase,
      onStep: onStep,
    );
    await PendingRestoreRecovery.cleanupSettled(
      journal,
      liveDatabase: liveDatabase,
      liveMedia: liveMedia,
    );
  });
}
