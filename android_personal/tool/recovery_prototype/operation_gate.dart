import 'dart:async';

/// Coordinates access to live data in one Dart isolate.
/// Every operation that touches the data must use this same instance.
class OperationGate {
  final Object _zoneKey = Object();
  bool _closed = false;
  bool _exclusiveRunning = false;
  int _active = 0;
  Completer<void>? _drained;

  bool get isClosed => _closed;
  int get activeOperations => _active;

  /// Enters synchronously. Nested operations belonging to a still-active
  /// operation may finish after closure; unrelated new operations are refused.
  Future<T> run<T>(Future<T> Function() operation) {
    final parent = Zone.current[_zoneKey] as _GateContext?;
    if (_closed && (parent == null || !parent.active)) {
      return Future<T>.error(
        StateError('Операции временно недоступны: требуется восстановление.'),
      );
    }
    _active++;
    final context = _GateContext();
    return runZoned(() async {
      try {
        return await operation();
      } finally {
        context.active = false;
        _active--;
        if (_active == 0 && _drained != null && !_drained!.isCompleted) {
          _drained!.complete();
        }
      }
    }, zoneValues: {_zoneKey: context});
  }

  Future<void> _waitForDrain() async {
    while (_active != 0) {
      _drained ??= Completer<void>();
      await _drained!.future;
      _drained = null;
    }
  }

  /// Closes entry before returning a future and waits for current operations.
  /// An exception or missing verification leaves the gate closed. A later
  /// exclusive retry can repair the condition and explicitly mark it verified.
  Future<T> runExclusive<T>(Future<T> Function(GateVerification) operation) {
    final parent = Zone.current[_zoneKey] as _GateContext?;
    if (parent != null && parent.active) {
      return Future<T>.error(
        StateError('Нельзя начать восстановление внутри операции.'),
      );
    }
    if (_exclusiveRunning) {
      return Future<T>.error(StateError('Восстановление уже выполняется.'));
    }
    _closed = true;
    _exclusiveRunning = true;
    return _runExclusive(operation);
  }

  Future<T> _runExclusive<T>(
    Future<T> Function(GateVerification) operation,
  ) async {
    final verification = GateVerification._();
    final context = _GateContext();
    var success = false;
    try {
      await _waitForDrain();
      final result = await runZoned(
        () => operation(verification),
        zoneValues: {_zoneKey: context},
      );
      // Wait for operations explicitly started from the exclusive callback too.
      context.active = false;
      verification._active = false;
      await _waitForDrain();
      if (!verification._verified) {
        throw StateError(
          'Безопасность данных не подтверждена; операции заблокированы.',
        );
      }
      success = true;
      return result;
    } finally {
      context.active = false;
      verification._active = false;
      _exclusiveRunning = false;
      if (success) _closed = false;
    }
  }
}

class _GateContext {
  bool active = true;
}

/// This capability is valid only during the exclusive operation.
class GateVerification {
  GateVerification._();
  bool _active = true;
  bool _verified = false;

  void markVerified() {
    if (!_active) throw StateError('Проверка восстановления уже завершена.');
    _verified = true;
  }
}
