import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/draft_storage.dart';
import 'package:sweet_studio_personal/data/models.dart';
import 'package:sweet_studio_personal/features/recipes_calculator_screen.dart'
    show validateRecipePackVariant;
import 'package:sweet_studio_personal/main.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';

void main() {
  sqfliteFfiInit();

  Finder field(String label) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );

  Future<void> openNewRecipeEditor(WidgetTester tester) async {
    await tester.tap(find.text('Рецепты').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый рецепт'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(finder);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
  }

  Future<void> settleAsync(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  test(
    'pack variant validation accepts valid values and rejects invalid ones',
    () {
      const valid = RecipePackVariant(
        id: 'pack_1',
        label: 'Целый торт, 1 кг',
        qtyOrGrams: 1000,
        mode: 'grams',
        packagingCents: 12000,
        priceCents: 250000,
      );
      expect(validateRecipePackVariant(valid), isNull);

      const validWithoutPrice = RecipePackVariant(
        id: 'pack_2',
        label: 'Кусок',
        qtyOrGrams: 150,
        mode: 'pieces',
        packagingCents: 0,
      );
      expect(validateRecipePackVariant(validWithoutPrice), isNull);

      expect(
        validateRecipePackVariant(
          const RecipePackVariant(
            id: '',
            label: 'Без id',
            qtyOrGrams: 100,
            mode: 'grams',
          ),
        ),
        isNotNull,
      );
      expect(
        validateRecipePackVariant(
          const RecipePackVariant(
            id: 'pack_3',
            label: '   ',
            qtyOrGrams: 100,
            mode: 'grams',
          ),
        ),
        isNotNull,
      );
      expect(
        validateRecipePackVariant(
          const RecipePackVariant(
            id: 'pack_4',
            label: 'Ноль',
            qtyOrGrams: 0,
            mode: 'grams',
          ),
        ),
        isNotNull,
      );
      expect(
        validateRecipePackVariant(
          const RecipePackVariant(
            id: 'pack_5',
            label: 'Бесконечность',
            qtyOrGrams: double.infinity,
            mode: 'grams',
          ),
        ),
        isNotNull,
      );
      expect(
        validateRecipePackVariant(
          const RecipePackVariant(
            id: 'pack_6',
            label: 'Неизвестный режим',
            qtyOrGrams: 1,
            mode: 'kg',
          ),
        ),
        isNotNull,
      );
      expect(
        validateRecipePackVariant(
          const RecipePackVariant(
            id: 'pack_7',
            label: 'Отрицательная упаковка',
            qtyOrGrams: 100,
            mode: 'grams',
            packagingCents: -1,
          ),
        ),
        isNotNull,
      );
      expect(
        validateRecipePackVariant(
          const RecipePackVariant(
            id: 'pack_8',
            label: 'Отрицательная цена',
            qtyOrGrams: 100,
            mode: 'grams',
            priceCents: -1,
          ),
        ),
        isNotNull,
      );
    },
  );

  testWidgets('new recipe keeps pack variants in draft and saves them', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('ss_recipe_pack_draft_'),
    ))!;
    final db = (await tester.runAsync(
      () => AppDatabase.openAtPath(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      ),
    ))!;
    final drafts = DraftStorage();
    final store = StudioStore(
      db: db,
      mediaStore: MediaStore(temp),
      drafts: drafts,
    );
    addTearDown(() async {
      store.dispose();
      await db.close();
      await temp.delete(recursive: true);
    });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(
        studioName: 'Тест',
        slogan: '',
        themeIndex: 0,
        withDemoData: false,
      );
    });

    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await openNewRecipeEditor(tester);
    expect(find.text('Новый рецепт'), findsOneWidget);

    await tapAndSettle(tester, find.text('Добавить вариант'));
    expect(find.text('Новый вариант фасовки'), findsOneWidget);

    // Invalid values stay in the dialog and show an inline error.
    await tester.enterText(field('Название варианта *'), '');
    await tester.enterText(field('Вес, г *'), '0');
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить вариант'));
    await settleAsync(tester);
    expect(find.text('Укажите название варианта фасовки.'), findsOneWidget);
    expect(find.text('Новый вариант фасовки'), findsOneWidget);

    await tester.enterText(field('Название варианта *'), 'Целый, 1 кг');
    await tester.enterText(field('Вес, г *'), '1000');
    await tester.enterText(field('Упаковка, ₽'), '120');
    await tester.enterText(field('Цена, ₽'), '2 500');
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить вариант'));
    await settleAsync(tester);

    expect(find.text('Целый, 1 кг'), findsOneWidget);
    expect(find.byTooltip('Изменить вариант фасовки'), findsOneWidget);

    Map<String, dynamic>? draft;
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (DateTime.now().isBefore(deadline)) {
        draft = await drafts.loadJson(DraftStorage.recipeDraftKey);
        final variants = draft?['packVariants'];
        if (variants is List && variants.isNotEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    final draftVariants = draft?['packVariants'] as List;
    expect(draftVariants, hasLength(1));
    final draftVariant = draftVariants.single as Map<String, dynamic>;
    expect(draftVariant['label'], 'Целый, 1 кг');
    expect(draftVariant['qtyOrGrams'], 1000);
    expect(draftVariant['mode'], 'grams');
    expect(draftVariant['packagingCents'], 12000);
    expect(draftVariant['priceCents'], 250000);
    expect(draftVariant['id'] as String, isNotEmpty);

    // Close the editor and reopen it: the draft must restore the variant.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openNewRecipeEditor(tester);
    expect(find.text('Целый, 1 кг'), findsOneWidget);

    await tester.enterText(field('Название рецепта *'), 'Торт с фасовкой');
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Сохранить техкарту');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    tester.widget<FilledButton>(save).onPressed!();
    for (var i = 0; i < 100 && store.recipes.isEmpty; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();

    expect(store.recipes, hasLength(1));
    final recipe = store.recipes.single;
    expect(recipe.title, 'Торт с фасовкой');
    expect(recipe.packVariants, hasLength(1));
    expect(recipe.packVariants.single.label, 'Целый, 1 кг');
    expect(recipe.packVariants.single.qtyOrGrams, 1000);
    expect(recipe.packVariants.single.mode, 'grams');
    expect(recipe.packVariants.single.packagingCents, 12000);
    expect(recipe.packVariants.single.priceCents, 250000);

    final stored = await tester.runAsync(() => db.getRecipes());
    expect(stored, hasLength(1));
    expect(stored!.single.packVariants, hasLength(1));
    expect(stored.single.packVariants.single.label, 'Целый, 1 кг');
    for (var i = 0; i < 100 && find.text('Новый рецепт').evaluate().isNotEmpty; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(() => drafts.loadJson(DraftStorage.recipeDraftKey)),
      isNull,
    );
  });

  testWidgets(
    'existing recipe variants can be edited and deleted without losing data',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final temp = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('ss_recipe_pack_edit_'),
      ))!;
      final db = (await tester.runAsync(
        () => AppDatabase.openAtPath(
          inMemoryDatabasePath,
          factory: databaseFactoryFfi,
        ),
      ))!;
      final store = StudioStore(
        db: db,
        mediaStore: MediaStore(temp),
        drafts: DraftStorage(),
      );
      addTearDown(() async {
        store.dispose();
        await db.close();
        await temp.delete(recursive: true);
      });
      const recipe = Recipe(
        id: 'rec_pack',
        title: 'Торт с вариантами',
        category: 'Торты',
        version: 3,
        status: 'draft',
        yieldGrams: 1000,
        yieldPortions: 8,
        formSize: '20 см',
        shelfLifeHours: 24,
        storageCondition: 'Холодильник',
        packVariants: [
          RecipePackVariant(
            id: 'variant_1',
            label: 'Целый',
            qtyOrGrams: 1000,
            mode: 'grams',
            packagingCents: 15000,
            priceCents: 250000,
            packaging: PackagingLink(itemId: 'box', qty: 1, unit: 'шт'),
          ),
          RecipePackVariant(
            id: 'variant_2',
            label: 'Кусок',
            qtyOrGrams: 150,
            mode: 'grams',
            packagingCents: 2000,
          ),
        ],
        costCents: 150000,
        recommendedPriceCents: 300000,
      );
      await tester.runAsync(() async {
        await store.loadAll();
        await store.completeOnboarding(
          studioName: 'Тест',
          slogan: '',
          themeIndex: 0,
          withDemoData: false,
        );
        await store.saveRecipe(recipe);
        await db.upsertInventoryItem(const InventoryItem(
          id: 'box',
          name: 'Коробка',
          kind: InventoryKind.packaging,
          unit: 'шт',
          qtyOnHand: 10,
          avgCostCents: 100,
        ));
        await store.loadAll();
      });

      await tester.pumpWidget(SweetStudioPersonalApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Рецепты').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Торт с вариантами'));
      await tester.pumpAndSettle();

      expect(find.text('Целый'), findsOneWidget);
      expect(find.text('Кусок'), findsOneWidget);

      final editButtons = find.byTooltip('Изменить вариант фасовки');
      expect(editButtons, findsNWidgets(2));
      await tapAndSettle(tester, editButtons.first);
      expect(find.text('Изменить вариант фасовки'), findsOneWidget);
      expect(
        find.text('Упаковка со склада (на 1 упаковку)'),
        findsOneWidget,
      );
      expect(find.text('Коробка · шт'), findsOneWidget);
      await tester.enterText(field('Название варианта *'), 'Целый, 900 г');
      await tester.enterText(field('Вес, г *'), '900');
      await tester.enterText(field('Кол-во упаковки, шт'), '2');
      await tester.tap(find.widgetWithText(FilledButton, 'Сохранить вариант'));
      await settleAsync(tester);

      expect(find.text('Целый, 900 г'), findsOneWidget);
      expect(find.text('Кусок'), findsOneWidget);
      expect(find.byTooltip('Удалить вариант фасовки'), findsNWidgets(2));

      await tapAndSettle(
        tester,
        find.byTooltip('Удалить вариант фасовки').last,
      );
      expect(find.text('Кусок'), findsNothing);
      expect(find.text('Целый, 900 г'), findsOneWidget);
      expect(find.byTooltip('Удалить вариант фасовки'), findsOneWidget);

      final save = find.widgetWithText(FilledButton, 'Сохранить техкарту');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(save);
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while ((store.recipes.isEmpty ||
                store.recipes.single.packVariants.length != 1) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      final saved = store.recipes.single;
      expect(saved.id, 'rec_pack');
      expect(saved.title, 'Торт с вариантами');
      expect(saved.category, 'Торты');
      expect(saved.version, 3);
      expect(saved.status, 'draft');
      expect(saved.formSize, '20 см');
      expect(saved.shelfLifeHours, 24);
      expect(saved.storageCondition, 'Холодильник');
      expect(saved.yieldGrams, 1000);
      expect(saved.packVariants, hasLength(1));
      expect(saved.packVariants.single.id, 'variant_1');
      expect(saved.packVariants.single.label, 'Целый, 900 г');
      expect(saved.packVariants.single.qtyOrGrams, 900);
      expect(saved.packVariants.single.packagingCents, 15000);
      expect(saved.packVariants.single.priceCents, 250000);
      expect(saved.packVariants.single.packaging?.itemId, 'box');
      expect(saved.packVariants.single.packaging?.qty, 2);
      expect(saved.packVariants.single.packaging?.unit, 'шт');

      final stored = await tester.runAsync(() => db.getRecipes());
      expect(stored, hasLength(1));
      expect(stored!.single.packVariants, hasLength(1));
      expect(stored.single.packVariants.single.label, 'Целый, 900 г');
      expect(stored.single.packVariants.single.id, 'variant_1');
      expect(stored.single.packVariants.single.packaging?.itemId, 'box');
      expect(stored.single.packVariants.single.packaging?.qty, 2);
    },
  );
}
