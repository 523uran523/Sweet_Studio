import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;

/// Serializes recovery transactions within this isolate and acquires an OS lock.
/// The caller must separately prevent ordinary application writes during restore.
class RecoveryLock {
  RecoveryLock._();
  static Future<void> _tail = Future.value();

  static Future<T> run<T>(Directory supportDirectory, Future<T> Function() action) async {
    final previous = _tail;
    final finished = Completer<void>();
    _tail = finished.future;
    await previous;
    RandomAccessFile? handle;
    var locked = false;
    try {
      final rootType = await FileSystemEntity.type(supportDirectory.path, followLinks: false);
      if (rootType != FileSystemEntityType.directory) {
        throw StateError('Каталог журнала недоступен или является ссылкой.');
      }
      final lockPath = p.join(supportDirectory.path, 'restore.lock');
      final lockType = await FileSystemEntity.type(lockPath, followLinks: false);
      if (lockType != FileSystemEntityType.file && lockType != FileSystemEntityType.notFound) {
        throw StateError('Небезопасный файл блокировки восстановления.');
      }
      handle = await File(lockPath).open(mode: FileMode.append);
      await handle.lock(FileLock.blockingExclusive, 0, 1);
      locked = true;
      return await action();
    } finally {
      try {
        if (handle != null) {
          try { if (locked) await handle.unlock(0, 1); } finally { await handle.close(); }
        }
      } finally {
        finished.complete();
      }
    }
  }
}
