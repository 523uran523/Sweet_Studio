import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sweet_studio_personal/core/backup_service.dart';

void main() {
  test('archive with unsafe path is rejected before extraction', () async {
    final root = await Directory.systemTemp.createTemp('zip_safety_');
    addTearDown(() => root.delete(recursive: true));
    final archive = Archive()..add(ArchiveFile('outside/../../escape.txt', 1, [42]));
    final file = File(p.join(root.path, 'unsafe.zip'));
    await file.writeAsBytes(ZipEncoder().encode(archive));
    final staging = Directory(p.join(root.path, 'stage'));
    await expectLater(
      BackupService.inspectBackupZip(zipPath: file.path, tempRoot: staging),
      throwsA(isA<BackupValidationException>().having(
        (e) => e.message, 'message', contains('Недопустимое'),
      )),
    );
    expect(await File(p.join(root.path, 'escape.txt')).exists(), isFalse);
    expect(await staging.exists(), isFalse);
  });

  test('duplicate archive names are rejected before library deduplication', () async {
    final root = await Directory.systemTemp.createTemp('zip_safety_');
    addTearDown(() => root.delete(recursive: true));
    final archive = Archive()
      ..add(ArchiveFile('media/a.jpg', 1, [1]))
      ..add(ArchiveFile('media/b.jpg', 1, [2]));
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    final from = 'media/b.jpg'.codeUnits;
    final to = 'media/a.jpg'.codeUnits;
    var matches = 0;
    for (var i = 0; i <= bytes.length - from.length; i++) {
      if (List.generate(from.length, (j) => bytes[i + j]).toString() == from.toString()) {
        bytes.setRange(i, i + to.length, to);
        matches++;
      }
    }
    expect(matches, 2); // local and central-directory names
    final file = File(p.join(root.path, 'duplicate.zip'));
    await file.writeAsBytes(bytes);
    await expectLater(
      BackupService.inspectBackupZip(zipPath: file.path, tempRoot: root),
      throwsA(isA<BackupValidationException>().having(
        (e) => e.message, 'message', contains('повторяющееся'),
      )),
    );
  });

  test('symbolic links cannot be restored as media files', () async {
    final root = await Directory.systemTemp.createTemp('zip_safety_');
    addTearDown(() => root.delete(recursive: true));
    final link = ArchiveFile('media/link.jpg', 0, <int>[])
      ..mode = 0xa1ff
      ..symbolicLink = '../outside';
    final archive = Archive()..add(link);
    final file = File(p.join(root.path, 'link.zip'));
    await file.writeAsBytes(ZipEncoder().encode(archive));
    await expectLater(
      BackupService.inspectBackupZip(zipPath: file.path, tempRoot: root),
      throwsA(isA<BackupValidationException>().having(
        (e) => e.message, 'message', contains('Недопустимое'),
      )),
    );
  });

  test('declared oversized entry is rejected before decompression', () async {
    final root = await Directory.systemTemp.createTemp('zip_safety_');
    addTearDown(() => root.delete(recursive: true));
    final archive = Archive()..add(ArchiveFile('manifest.json', 2, [123, 125]));
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    final data = ByteData.sublistView(bytes);
    var central = -1;
    for (var i = 0; i < bytes.length - 46; i++) {
      if (data.getUint32(i, Endian.little) == 0x02014b50) { central = i; break; }
    }
    expect(central, greaterThanOrEqualTo(0));
    data.setUint32(central + 24, BackupService.maxManifestBytes + 1, Endian.little);
    final file = File(p.join(root.path, 'large.zip'));
    await file.writeAsBytes(bytes);
    await expectLater(
      BackupService.inspectBackupZip(zipPath: file.path, tempRoot: root),
      throwsA(isA<BackupValidationException>().having(
        (e) => e.message, 'message', contains('слишком велик'),
      )),
    );
  });
}
