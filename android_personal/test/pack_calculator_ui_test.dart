import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/draft_storage.dart';
import 'package:sweet_studio_personal/data/models.dart';
import 'package:sweet_studio_personal/main.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';

void main() {
  sqfliteFfiInit();
  testWidgets('calculator compares packages from selected recipe', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('pack_calc_'),
    ))!;
    final db = (await tester.runAsync(
      () => AppDatabase.openAtPath(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      ),
    ))!;
    final store = StudioStore(
      db: db,
      mediaStore: MediaStore(dir),
      drafts: DraftStorage(),
    );
    addTearDown(() async {
      store.dispose();
      await db.close();
      await dir.delete(recursive: true);
    });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(
        studioName: 'Тест',
        slogan: '',
        themeIndex: 0,
        withDemoData: false,
      );
      await store.saveRecipe(
        const Recipe(
          id: 'r',
          title: 'Торт',
          category: 'Торты',
          yieldGrams: 2000,
          yieldPortions: 10,
          costCents: 10000,
          recommendedPriceCents: 0,
          laborHours: 1,
          laborRateCents: 10000,
          overheadPercent: 0,
          packVariants: [
            RecipePackVariant(
              id: 'g',
              label: 'Полкило',
              qtyOrGrams: 500,
              mode: 'grams',
              packagingCents: 1000,
            ),
            RecipePackVariant(
              id: 'p',
              label: 'Четыре штуки',
              qtyOrGrams: 4,
              mode: 'pieces',
              packagingCents: 2000,
            ),
          ],
        ),
      );
      await store.saveRecipe(
        const Recipe(
          id: 'old',
          title: 'Старый рецепт',
          category: 'Торты',
          yieldGrams: 1000,
          yieldPortions: 1,
          costCents: 999999,
          recommendedPriceCents: 1000000,
          laborHours: 1,
          laborRateCents: 10000,
          overheadPercent: 0,
          packVariants: [
            RecipePackVariant(
              id: 'v',
              label: 'Коробка',
              qtyOrGrams: 500,
              mode: 'grams',
            ),
          ],
        ),
      );
    });
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рецепты').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Калькулятор').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Торт').last);
    await tester.pumpAndSettle();
    expect(find.text('Полкило'), findsOneWidget);
    expect(find.text('Четыре штуки'), findsOneWidget);
    expect(find.textContaining('35 ₽'), findsOneWidget);
    expect(find.textContaining('60 ₽'), findsOneWidget);
    final materials = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.labelText == 'Сырьё, ₽');
    await tester.ensureVisible(materials);
    await tester.enterText(materials, '123');
    await tester.pumpAndSettle();
    final saveInvalid = find.widgetWithText(FilledButton, 'Сохранить в выбранный рецепт');
    await tester.ensureVisible(saveInvalid);
    await tester.drag(find.byType(ListView).last, const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.tap(saveInvalid);
    await tester.pumpAndSettle();
    expect(find.text('Сохранить расчёт?'), findsOneWidget);
    await tester.tap(find.text('Отмена').last);
    await tester.pumpAndSettle();
    expect(store.recipes.firstWhere((r) => r.id == 'r').costCents, 10000);
    await tester.drag(find.byType(ListView).last, const Offset(0, 1800));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Старый рецепт').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Сохранённая себестоимость не совпадает'),
      findsOneWidget,
    );
    expect(find.textContaining('Нельзя рассчитать:'), findsOneWidget);
    final save = find.widgetWithText(
      FilledButton,
      'Сохранить исправленный расчёт',
    );
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    expect(store.recipes.firstWhere((r) => r.id == 'old').costCents, 999999);
  });
}
