import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../tool/recovery_prototype/restore_snapshot.dart';

void main() {
  group('RestoreSnapshot staging and reading', () {
    test('file-based staging handles large photos and verifies them by streaming', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_stage_files_');
      addTearDown(() => sandbox.delete(recursive: true));
      final sourceDb = File(p.join(sandbox.path, 'source.db'));
      final sourcePhoto = File(p.join(sandbox.path, 'source.jpg'));
      await sourceDb.writeAsBytes([1, 2, 3]);
      final output = await sourcePhoto.open(mode: FileMode.write);
      final chunk = Uint8List.fromList(List<int>.generate(64 * 1024, (i) => i % 251));
      for (var i = 0; i < 64; i++) { await output.writeFrom(chunk); }
      await output.flush();
      await output.close();
      final journal = Directory(p.join(sandbox.path, 'journal'));
      await RestoreSnapshot.stageFiles(
        journalDirectory: journal, databaseFile: sourceDb, mediaFiles: {'large.jpg': sourcePhoto},
      );
      final manifest = await RestoreSnapshot.verifyStreaming(journalDirectory: journal);
      expect(manifest.media['large.jpg']!.size, 4 * 1024 * 1024);
      expect(manifest.media['large.jpg']!.sha256,
          (await sha256.bind(sourcePhoto.openRead()).first).toString());
    });

    test('file-based staging fails safely when a source photo is missing', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_stage_missing_');
      addTearDown(() => sandbox.delete(recursive: true));
      final sourceDb = File(p.join(sandbox.path, 'source.db'));
      await sourceDb.writeAsBytes([7, 8]);
      final journal = Directory(p.join(sandbox.path, 'journal'));
      await expectLater(
        () => RestoreSnapshot.stageFiles(
          journalDirectory: journal, databaseFile: sourceDb,
          mediaFiles: {'missing.jpg': File(p.join(sandbox.path, 'missing.jpg'))},
        ),
        throwsA(isA<RestoreSnapshotException>()),
      );
      expect(await journal.exists(), isFalse);
      expect(await sourceDb.readAsBytes(), [7, 8]);
      expect(await sandbox.list().where((e) => p.basename(e.path).contains('.staging_')).isEmpty, isTrue);
    });
    test('streaming verification detects changes in a multi-chunk photo', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_stream_');
      addTearDown(() => sandbox.delete(recursive: true));
      final journal = Directory(p.join(sandbox.path, 'journal'));
      final bytes = Uint8List.fromList(List<int>.generate(2 * 1024 * 1024, (i) => i % 251));
      await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: [1], mediaBytes: {'photo.jpg': bytes});
      final manifest = await RestoreSnapshot.verifyStreaming(journalDirectory: journal);
      expect(manifest.media['photo.jpg']!.size, bytes.length);
      bytes[bytes.length - 1] ^= 1;
      await File(p.join(journal.path, 'media', 'photo.jpg')).writeAsBytes(bytes);
      await expectLater(
        () => RestoreSnapshot.verifyStreaming(journalDirectory: journal),
        throwsA(isA<RestoreSnapshotException>()),
      );
    });
    test('accepts existing archive-compatible dot and dash filenames', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_names_');
      addTearDown(() => sandbox.delete(recursive: true));
      final journal = Directory(p.join(sandbox.path, 'journal'));
      await RestoreSnapshot.stage(journalDirectory: journal, databaseBytes: [1], mediaBytes: {
        '.photo.jpg': [1, 2], '-layer.png': [3, 4],
      });
      final snapshot = await RestoreSnapshot.read(journalDirectory: journal);
      expect(snapshot.mediaBytes['.photo.jpg'], [1, 2]);
      expect(snapshot.mediaBytes['-layer.png'], [3, 4]);
    });
    test(
      'success: stages to uniquely named sibling, reads exact files and content',
      () async {
        final sandbox = await Directory.systemTemp.createTemp('ss_restore_ok_');
        addTearDown(() async {
          if (await sandbox.exists()) {
            await sandbox.delete(recursive: true);
          }
        });

        final journalDir = Directory(p.join(sandbox.path, 'journal'));
        final databaseBytes = Uint8List.fromList([1, 2, 3, 4, 5]);
        final mediaBytes = <String, List<int>>{
          'cake.jpg': [10, 20, 30],
          'icon.png': [7, 8, 9],
        };

        final receipt = await RestoreSnapshot.stage(
          journalDirectory: journalDir,
          databaseBytes: databaseBytes,
          mediaBytes: mediaBytes,
        );

        expect(await journalDir.exists(), isTrue);
        expect(
          p.normalize(receipt.journalDirectory.path),
          p.normalize(journalDir.path),
        );

        // Only the published journal remains as a sibling of the parent.
        final siblings =
            await Directory(sandbox.path).list().toList();
        expect(siblings.whereType<Directory>().length, 1);

        // Exact root entries: manifest.json, database.db, media/.
        final rootNames = <String>{};
        await for (final entity in Directory(journalDir.path).list()) {
          rootNames.add(p.basename(entity.path));
        }
        expect(
          rootNames,
          equals(<String>{'manifest.json', 'database.db', 'media'}),
        );

        final mediaDir = Directory(p.join(journalDir.path, 'media'));
        final mediaNames = <String>{};
        await for (final entity in mediaDir.list()) {
          mediaNames.add(p.basename(entity.path));
        }
        expect(mediaNames, equals(<String>{'cake.jpg', 'icon.png'}));

        final manifest = receipt.manifest;
        expect(manifest.formatVersion, RestoreSnapshot.formatVersion);
        expect(manifest.createdAt, isNotEmpty);
        expect(manifest.database.name, 'database.db');
        expect(manifest.database.size, databaseBytes.length);
        expect(manifest.database.sha256, sha256Hex(databaseBytes));
        expect(manifest.media.length, 2);
        expect(manifest.media['cake.jpg']!.sha256, sha256Hex(Uint8List.fromList([10, 20, 30])));
        expect(manifest.media['cake.jpg']!.size, 3);
        expect(manifest.media['icon.png']!.sha256, sha256Hex(Uint8List.fromList([7, 8, 9])));
        expect(manifest.media['icon.png']!.size, 3);

        final data = await RestoreSnapshot.read(journalDirectory: journalDir);
        expect(data.databaseBytes, equals(databaseBytes));
        expect(
          data.mediaBytes['cake.jpg'],
          equals(Uint8List.fromList([10, 20, 30])),
        );
        expect(
          data.mediaBytes['icon.png'],
          equals(Uint8List.fromList([7, 8, 9])),
        );
        expect(data.manifest.formatVersion, manifest.formatVersion);
        expect(data.manifest.database.sha256, manifest.database.sha256);
      },
    );

    test('success: empty media set is accepted', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_empty_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_empty'));
      final databaseBytes = Uint8List.fromList([9]);

      final receipt = await RestoreSnapshot.stage(
        journalDirectory: journalDir,
        databaseBytes: databaseBytes,
      );

      expect(await journalDir.exists(), isTrue);
      expect(receipt.manifest.media, isEmpty);

      final data = await RestoreSnapshot.read(journalDirectory: journalDir);
      expect(data.databaseBytes, equals(databaseBytes));
      expect(data.mediaBytes, isEmpty);
    });

    test('fail closed: existing journal directory is never overwritten',
        () async {
      final sandbox =
          await Directory.systemTemp.createTemp('ss_restore_existing_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_exists'));
      await journalDir.create();
      await File(p.join(journalDir.path, 'sentinel.txt')).writeAsBytes([0]);

      await expectLater(
        () => RestoreSnapshot.stage(
          journalDirectory: journalDir,
          databaseBytes: [1],
        ),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('already exists'),
        )),
      );

      expect(await journalDir.exists(), isTrue);
      expect(
        await File(p.join(journalDir.path, 'sentinel.txt')).readAsBytes(),
        [0],
      );
    });

    test('fail closed: existing journal file blocks staging', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_file_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalPath = p.join(sandbox.path, 'journal_file');
      await File(journalPath).writeAsBytes([1]);

      await expectLater(
        () => RestoreSnapshot.stage(
          journalDirectory: Directory(journalPath),
          databaseBytes: [1],
        ),
        throwsA(isA<RestoreSnapshotException>()),
      );
      expect(await File(journalPath).exists(), isTrue);
    });

    test('fail closed: missing journal directory is rejected on read', () async {
      final sandbox =
          await Directory.systemTemp.createTemp('ss_restore_no_journal_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'does_not_exist'));

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>()),
      );
    });

    test('fail closed: missing manifest is rejected on read', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_missing_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_no_manifest'));
      await journalDir.create();
      await Directory(p.join(journalDir.path, 'media')).create();
      await File(p.join(journalDir.path, 'database.db')).writeAsBytes([1]);

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('manifest is missing'),
        )),
      );
    });

    test('fail closed: missing database is rejected on read', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_no_db_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_no_db'));
      await journalDir.create();
      await Directory(p.join(journalDir.path, 'media')).create();
      await File(p.join(journalDir.path, 'manifest.json')).writeAsString('{}');

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('database is missing'),
        )),
      );
    });

    test('fail closed: missing media directory is rejected on read', () async {
      final sandbox =
          await Directory.systemTemp.createTemp('ss_restore_no_media_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_no_media'));
      await journalDir.create();
      await File(p.join(journalDir.path, 'manifest.json')).writeAsString('{}');
      await File(p.join(journalDir.path, 'database.db')).writeAsBytes([1]);

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('media directory is missing'),
        )),
      );
    });

    test('fail closed: corrupt manifest JSON is rejected on read', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_corrupt_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_corrupt'));
      await journalDir.create();
      await Directory(p.join(journalDir.path, 'media')).create();
      await File(p.join(journalDir.path, 'database.db')).writeAsBytes([1]);
      await File(p.join(journalDir.path, 'manifest.json'))
          .writeAsString('{not valid json');

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('corrupt'),
        )),
      );
    });

    test('fail closed: manifest lists an unlisted media file', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_extra_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_extra'));
      await journalDir.create();
      await Directory(p.join(journalDir.path, 'media')).create();
      await File(p.join(journalDir.path, 'database.db')).writeAsBytes([1]);
      await File(p.join(journalDir.path, 'manifest.json')).writeAsString(
        jsonEncode(<String, dynamic>{
          'formatVersion': RestoreSnapshot.formatVersion,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'database': <String, dynamic>{
            'name': 'database.db',
            'sha256': sha256Hex([1]),
            'size': 1,
          },
          'media': <String, dynamic>{},
        }),
      );
      await File(p.join(journalDir.path, 'media', 'rogue.jpg'))
          .writeAsBytes([5, 6]);

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('unlisted file'),
        )),
      );
    });

    test('fail closed: database hash mismatch is rejected on read', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_hash_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_hash'));
      await journalDir.create();
      await Directory(p.join(journalDir.path, 'media')).create();
      await File(p.join(journalDir.path, 'database.db')).writeAsBytes([9, 9]);
      await File(p.join(journalDir.path, 'manifest.json')).writeAsString(
        jsonEncode(<String, dynamic>{
          'formatVersion': RestoreSnapshot.formatVersion,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'database': <String, dynamic>{
            'name': 'database.db',
            'sha256': sha256Hex([1]),
            'size': 2,
          },
          'media': <String, dynamic>{},
        }),
      );

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('hash does not match'),
        )),
      );
    });

    test('fail closed: journal root contains unexpected file is rejected',
        () async {
      final sandbox = await Directory.systemTemp.createTemp(
        'ss_restore_unexpected_',
      );
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_unexpected'));
      await journalDir.create();
      await Directory(p.join(journalDir.path, 'media')).create();
      await File(p.join(journalDir.path, 'database.db')).writeAsBytes([1]);
      await File(p.join(journalDir.path, 'manifest.json')).writeAsString(
        jsonEncode(<String, dynamic>{
          'formatVersion': RestoreSnapshot.formatVersion,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'database': <String, dynamic>{
            'name': 'database.db',
            'sha256': sha256Hex([1]),
            'size': 1,
          },
          'media': <String, dynamic>{},
        }),
      );
      await File(p.join(journalDir.path, 'notes.txt')).writeAsBytes([1]);

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('unexpected file'),
        )),
      );
    });

    test('fail closed: media file listed in manifest is missing on disk',
        () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_listed_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_listed'));
      await journalDir.create();
      await Directory(p.join(journalDir.path, 'media')).create();
      await File(p.join(journalDir.path, 'database.db')).writeAsBytes([1]);
      await File(p.join(journalDir.path, 'manifest.json')).writeAsString(
        jsonEncode(<String, dynamic>{
          'formatVersion': RestoreSnapshot.formatVersion,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'database': <String, dynamic>{
            'name': 'database.db',
            'sha256': sha256Hex([1]),
            'size': 1,
          },
          'media': <String, dynamic>{
            'missing.jpg': <String, dynamic>{
              'name': 'missing.jpg',
              'sha256': '0' * 64,
              'size': 0,
            },
          },
        }),
      );

      await expectLater(
        () => RestoreSnapshot.read(journalDirectory: journalDir),
        throwsA(isA<RestoreSnapshotException>().having(
          (e) => e.message,
          'message',
          contains('missing'),
        )),
      );
    });

    test('fail closed: unsafe media filename is rejected on staging', () async {
      final sandbox = await Directory.systemTemp.createTemp('ss_restore_name_');
      addTearDown(() async {
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      });

      final journalDir = Directory(p.join(sandbox.path, 'journal_name'));

      await expectLater(
        () => RestoreSnapshot.stage(
          journalDirectory: journalDir,
          databaseBytes: [1],
          mediaBytes: {'../evil.jpg': [1]},
        ),
        throwsA(isA<RestoreSnapshotException>()),
      );
      expect(await journalDir.exists(), isFalse);
    });
  });
}

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();
