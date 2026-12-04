import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sweet_studio_personal/data/draft_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('draft saves and clearing are applied in request order', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = DraftStorage();
    final first = storage.saveJson(DraftStorage.recipeDraftKey, {'title': 'first'});
    final clear = storage.clearKey(DraftStorage.recipeDraftKey);
    final last = storage.saveJson(DraftStorage.recipeDraftKey, {'title': 'last'});
    await Future.wait([first, clear, last]);
    expect((await storage.loadJson(DraftStorage.recipeDraftKey))?['title'], 'last');

    final pending = storage.saveJson(DraftStorage.recipeDraftKey, {'title': 'saved'});
    final deleted = storage.clearKey(DraftStorage.recipeDraftKey);
    await Future.wait([pending, deleted]);
    expect(await storage.loadJson(DraftStorage.recipeDraftKey), isNull);
  });

  test('draft save captures the values at the time of the request', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = DraftStorage();
    final values = <String, dynamic>{'title': 'original'};
    final saved = storage.saveJson(DraftStorage.recipeDraftKey, values);
    values['title'] = 'changed';
    await saved;
    expect((await storage.loadJson(DraftStorage.recipeDraftKey))?['title'], 'original');
  });
  test('malformed draft is reported without erasing its contents', () async {
    const key = DraftStorage.orderDraftKey;
    const malformed = '{not json';
    SharedPreferences.setMockInitialValues({key: malformed});
    final storage = DraftStorage();
    await expectLater(storage.loadJson(key), throwsFormatException);
    expect((await SharedPreferences.getInstance()).getString(key), malformed);
  });
  test('empty persisted draft is reported as damaged', () async {
    const key = DraftStorage.recipeDraftKey;
    SharedPreferences.setMockInitialValues({key: ''});
    await expectLater(DraftStorage().loadJson(key), throwsFormatException);
    expect((await SharedPreferences.getInstance()).getString(key), '');
  });
}
