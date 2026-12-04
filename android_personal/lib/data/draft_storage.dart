import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class DraftContents {
  const DraftContents(this.raw, this.json);
  final String raw;
  final Map<String, dynamic> json;
}

class DraftStorage {
  static const String orderDraftKey = 'sweet_studio_order_draft_v1';
  static const String recipeDraftKey = 'sweet_studio_recipe_draft_v1';
  static const String timerStateKey = 'sweet_studio_work_timer_v1';
  final Map<String, Future<void>> _pending = {};

  Future<void> _enqueue(String key, Future<void> Function() action) {
    final previous = _pending[key] ?? Future<void>.value();
    final next = previous.catchError((Object _) {}).then((_) => action());
    _pending[key] = next;
    return next;
  }

  Future<void> saveJson(String key, Map<String, dynamic> data) {
    final encoded = jsonEncode(data);
    return _enqueue(key, () async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(key, encoded)) {
        throw StateError('Не удалось сохранить черновик на устройстве.');
      }
    });
  }

  Future<DraftContents?> loadContents(String key) async {
    try {
      await _pending[key];
    } catch (_) {
      // A failed write must not hide the last successfully stored draft.
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Некорректный формат черновика.');
      }
      return DraftContents(raw, decoded);
    } on FormatException {
      throw FormatException('Не удалось прочитать сохранённый черновик.', raw);
    }
  }

  Future<Map<String, dynamic>?> loadJson(String key) async => (await loadContents(key))?.json;

  Future<bool> clearIfUnchanged(String key, String original) async {
    var removed = false;
    await _enqueue(key, () async {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(key) != original) return;
      if (!await prefs.remove(key)) {
        throw StateError('Не удалось очистить черновик на устройстве.');
      }
      removed = true;
    });
    return removed;
  }

  Future<void> clearKey(String key) => _enqueue(key, () async {
        final prefs = await SharedPreferences.getInstance();
        if (!await prefs.remove(key)) {
          throw StateError('Не удалось очистить черновик на устройстве.');
        }
      });
}
