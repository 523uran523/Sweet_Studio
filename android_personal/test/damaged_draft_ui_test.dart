import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/draft_storage.dart';
import 'package:sweet_studio_personal/main.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';

class FaultyDraftStorage extends DraftStorage {
  bool failClear = false;
  bool failLoad = false;
  @override
  Future<bool> clearIfUnchanged(String key, String original) {
    if (failClear) throw StateError('disk unavailable');
    return super.clearIfUnchanged(key, original);
  }
  @override
  Future<DraftContents?> loadContents(String key) {
    if (failLoad && key == DraftStorage.orderDraftKey) throw StateError('storage unavailable');
    return super.loadContents(key);
  }
}

void main() {
  sqfliteFfiInit();
  for (final recipe in [false, true]) {
    final kind = recipe ? 'recipe' : 'order';
    final key = recipe ? DraftStorage.recipeDraftKey : DraftStorage.orderDraftKey;
    final otherKey = recipe ? DraftStorage.orderDraftKey : DraftStorage.recipeDraftKey;

    testWidgets('$kind corrupted draft cancel preserves raw data', (tester) async {
      final storage = FaultyDraftStorage();
      final store = await _setup(tester, storage);
      final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
      await tester.runAsync(() async { await prefs.setString(key, '{bad'); });
      await _open(tester, recipe);
      expect(find.text('Черновик повреждён'), findsOneWidget);
      await tester.tap(find.text('Сохранить').last);
      await tester.pumpAndSettle();
      expect(prefs.getString(key), '{bad');
      expect(find.text(recipe ? 'Сохранить техкарту' : 'Сохранить заказ'), findsNothing);
      expect(store.orders, isEmpty);
    });

    testWidgets('$kind explicit deletion affects only the selected draft', (tester) async {
      final storage = FaultyDraftStorage();
      final store = await _setup(tester, storage);
      final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
      await tester.runAsync(() async {
        await prefs.setString(key, '');
        await prefs.setString(otherKey, '{"keep":true}');
      });
      final originalRecipes = store.recipes.length;
      await _open(tester, recipe);
      expect(find.text('Черновик повреждён'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('Удалить черновик').last);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('Удалить черновик?'), findsOneWidget);
      expect(prefs.getString(key), '');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Удалить'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(prefs.getString(key), isNull);
      expect(prefs.getString(otherKey), '{"keep":true}');
      expect(find.text(recipe ? 'Сохранить техкарту' : 'Сохранить заказ'), findsOneWidget);
      expect(store.recipes.length, originalRecipes);
      expect(store.orders, isEmpty);
    });

    testWidgets('$kind changed draft is preserved while deletion dialog is open', (tester) async {
      final storage = FaultyDraftStorage();
      await _setup(tester, storage);
      final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
      await tester.runAsync(() async { await prefs.setString(key, '{bad'); });
      await _open(tester, recipe);
      await tester.runAsync(() async {
        await tester.tap(find.text('Удалить черновик').last);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      await tester.runAsync(() => storage.saveJson(key, {'title': 'new data'}));
      final newer = prefs.getString(key);
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Удалить'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(prefs.getString(key), newer);
      expect(find.text(recipe ? 'Сохранить техкарту' : 'Сохранить заказ'), findsNothing);
    });

    testWidgets('$kind saved-record dialog does not erase a newer draft', (tester) async {
      final storage = FaultyDraftStorage();
      final store = await _setup(tester, storage, demo: true);
      final id = recipe ? store.recipes.first.id : store.orders.first.id;
      final idField = recipe ? 'editorRecipeId' : 'editorOrderId';
      await tester.runAsync(() => storage.saveJson(key, {idField: id}));
      await _open(tester, recipe);
      expect(find.text(recipe ? 'Рецепт уже сохранён' : 'Заказ уже сохранён'), findsOneWidget);
      await tester.runAsync(() => storage.saveJson(key, {'title': 'new data'}));
      final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
      final newer = prefs.getString(key);
      await tester.runAsync(() async {
        await tester.tap(find.text('Удалить черновик').last);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(prefs.getString(key), newer);
      expect(find.text(recipe ? 'Сохранить техкарту' : 'Сохранить заказ'), findsNothing);
    });

    testWidgets('$kind failed deletion preserves damaged draft and does not open editor', (tester) async {
      final storage = FaultyDraftStorage();
      await _setup(tester, storage);
      final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
      await tester.runAsync(() async { await prefs.setString(key, '{bad'); });
      storage.failClear = true;
      await _open(tester, recipe);
      await tester.runAsync(() async {
        await tester.tap(find.text('Удалить черновик').last);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Удалить'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(prefs.getString(key), '{bad');
      expect(find.text(recipe ? 'Сохранить техкарту' : 'Сохранить заказ'), findsNothing);
    });
  }

  testWidgets('storage access error does not offer draft deletion', (tester) async {
    final storage = FaultyDraftStorage();
    await _setup(tester, storage);
    final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
    await tester.runAsync(() async { await prefs.setString(DraftStorage.orderDraftKey, '{bad'); });
    storage.failLoad = true;
    await _open(tester, false);
    expect(find.text('Черновик повреждён'), findsNothing);
    expect(find.text('Удалить черновик'), findsNothing);
    expect(prefs.getString(DraftStorage.orderDraftKey), '{bad');
  });
}

Future<StudioStore> _setup(WidgetTester tester, DraftStorage storage, {bool demo = false}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_bad_draft_')))!;
  final db = (await tester.runAsync(() => AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi)))!;
  final store = StudioStore(db: db, mediaStore: MediaStore(temp), drafts: storage);
  addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
  await tester.runAsync(() async {
    await store.loadAll();
    await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: demo);
  });
  await tester.pumpWidget(SweetStudioPersonalApp(store: store));
  await tester.pumpAndSettle();
  return store;
}

Future<void> _open(WidgetTester tester, bool recipe) async {
  await tester.tap(find.text(recipe ? 'Рецепты' : 'Заказы').last);
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    await tester.tap(find.byTooltip(recipe ? 'Новый рецепт' : 'Новый заказ'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await tester.pumpAndSettle();
}
