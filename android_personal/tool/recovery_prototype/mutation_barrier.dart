import 'dart:async';

/// Prototype gate for one Dart isolate. Every database/media operation must
/// participate; this class alone cannot protect unwrapped accesses.
class MutationBarrier {
  bool _blocked = false;
  bool _recoveryRunning = false;
  int _active = 0;
  Completer<void>? _drained;

  bool get isBlocked => _blocked;

  Future<T> runOperation<T>(Future<T> Function() operation) async {
    if (_blocked) throw StateError('Операции временно недоступны: требуется восстановление.');
    _active++;
    try {
      return await operation();
    } finally {
      _active--;
      if (_active == 0 && _drained != null && !_drained!.isCompleted) {
        _drained!.complete();
      }
    }
  }

  /// Blocks new work before waiting for already running operations to finish.
  /// If anything fails, the gate stays closed until a later successful retry
  /// explicitly marks the data and journal as settled.
  Future<T> runRecovery<T>(Future<T> Function(RecoveryCompletion completion) recovery) async {
    if (_recoveryRunning) throw StateError('Восстановление уже выполняется.');
    _blocked = true;
    _recoveryRunning = true;
    final completion = RecoveryCompletion._();
    var completed = false;
    try {
      if (_active != 0) {
        _drained = Completer<void>();
        await _drained!.future;
      }
      final result = await recovery(completion);
      completed = true;
      return result;
    } finally {
      _recoveryRunning = false;
      _drained = null;
      if (completed && completion._settled) _blocked = false;
    }
  }
}

class RecoveryCompletion {
  RecoveryCompletion._();
  bool _settled = false;

  /// Only call after the journal and data have reached a verified safe state.
  void markSettled() => _settled = true;
}
