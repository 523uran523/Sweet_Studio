import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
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

  testWidgets('startup error can be retried without resetting existing data', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_boot_retry_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(
      inMemoryDatabasePath, factory: databaseFactoryFfi,
    )))!;
    final store = StudioStore(db: db, mediaStore: MediaStore(temp), drafts: DraftStorage());
    addTearDown(() async {
      store.dispose();
      await db.close();
      await temp.delete(recursive: true);
    });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
    });
    final originalIds = store.orders.map((order) => order.id).toSet();
    var attempts = 0;
    await tester.pumpWidget(SweetStudioBootstrapApp(loadStore: () async {
      attempts++;
      if (attempts == 1) throw StateError('simulated startup failure');
      return store;
    }));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось открыть данные приложения'), findsOneWidget);
    expect(find.text('Повторить'), findsOneWidget);
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Денежный поток'), findsOneWidget);
    expect(store.orders.map((order) => order.id).toSet(), originalIds);
  });

  testWidgets('startup error remains usable with large text on a small screen', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(SweetStudioBootstrapApp(
      loadStore: () async => throw StateError('simulated failure'),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Повторить'));
    expect(find.text('Повторить'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('damaged recipe ingredient is retained and editor is not opened', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_bad_recipe_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi)))!;
    final drafts = DraftStorage();
    final store = StudioStore(db: db, mediaStore: MediaStore(temp), drafts: drafts);
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: false);
      await drafts.saveJson(DraftStorage.recipeDraftKey, {'title': 'Сохранить', 'ingredients': ['broken']});
    });
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рецепты').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый рецепт'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('Черновик повреждён'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Сохранить техкарту'), findsNothing);
    await tester.tap(find.text('Сохранить').last);
    await tester.pumpAndSettle();
    final draft = await tester.runAsync(() => drafts.loadJson(DraftStorage.recipeDraftKey));
    expect(draft?['ingredients'], ['broken']);
    expect(draft?['title'], 'Сохранить');
  });

  testWidgets('recipe draft restores old numeric fields and retains photo and text', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_recipe_draft_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(
      inMemoryDatabasePath, factory: databaseFactoryFfi,
    )))!;
    final media = MediaStore(temp);
    final drafts = DraftStorage();
    final store = StudioStore(db: db, mediaStore: media, drafts: drafts);
    addTearDown(() async {
      store.dispose();
      await db.close();
      await temp.delete(recursive: true);
    });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: false);
      final bytes = await File('assets/icon.png').readAsBytes();
      await media.savePhotoBytes(bytes, preferredName: 'draft.png');
      await drafts.saveJson(DraftStorage.recipeDraftKey, {
        'title': 'Черновик', 'yieldGrams': 1200, 'grossGrams': 1350,
        'photoPath': 'draft.png', 'ingredients': <Object>[],
      });
    });
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рецепты').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый рецепт'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    String text(String label) => tester.widget<TextField>(field(label)).controller!.text;
    expect(text('Выход, г'), '1200');
    expect(text('Брутто, г'), '1350');
    expect(find.text('Убрать фото'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.enterText(field('Порций'), '16');
      await drafts.loadJson(DraftStorage.recipeDraftKey);
    });
    await tester.ensureVisible(field('Аллергены (через запятую)'));
    await tester.runAsync(() async {
      await tester.enterText(field('Аллергены (через запятую)'), 'Орехи');
      await drafts.loadJson(DraftStorage.recipeDraftKey);
    });
    await tester.ensureVisible(field('Шаги приготовления (каждый с новой строки)'));
    await tester.runAsync(() async {
      await tester.enterText(field('Шаги приготовления (каждый с новой строки)'), 'Смешать\nИспечь');
      await drafts.loadJson(DraftStorage.recipeDraftKey);
    });
    await tester.ensureVisible(field('Выход, г'));
    await tester.runAsync(() async {
      await tester.enterText(field('Выход, г'), '1250,');
      await drafts.loadJson(DraftStorage.recipeDraftKey);
    });
    await tester.pump();
    final saved = await tester.runAsync(() => drafts.loadJson(DraftStorage.recipeDraftKey));
    expect(saved?['yieldText'], '1250,');
    expect(saved?['portionsText'], '16');
    expect(saved?['allergensText'], 'Орехи');
    expect(saved?['stepsText'], 'Смешать\nИспечь');
    expect(saved?['photoPath'], 'draft.png');
    expect(await tester.runAsync(() => media.resolvePhotoFile('draft.png')!.exists()), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый рецепт'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(text('Выход, г'), '1250,');
    expect(text('Порций'), '16');
    expect(text('Аллергены (через запятую)'), 'Орехи');
    expect(text('Шаги приготовления (каждый с новой строки)'), 'Смешать\nИспечь');
    expect(find.text('Убрать фото'), findsOneWidget);
    await tester.ensureVisible(find.text('Убрать фото'));
    await tester.runAsync(() async {
      await tester.tap(find.text('Убрать фото'));
      await drafts.loadJson(DraftStorage.recipeDraftKey);
    });
    final withoutPhoto = await tester.runAsync(() => drafts.loadJson(DraftStorage.recipeDraftKey));
    expect(withoutPhoto?['photoPath'], isNull);
    expect(await tester.runAsync(() => media.resolvePhotoFile('draft.png')!.exists()), isTrue);

    await tester.ensureVisible(field('Выход, г'));
    await tester.runAsync(() async {
      await tester.enterText(field('Выход, г'), 'ошибка');
      await drafts.loadJson(DraftStorage.recipeDraftKey);
    });
    await tester.ensureVisible(find.text('Сохранить техкарту'));
    await tester.tap(find.text('Сохранить техкарту'));
    await tester.pump();
    expect(store.recipes, isEmpty);
    expect(find.text('Укажите выход больше нуля и не больше 100 000 г.'), findsOneWidget);

    await tester.ensureVisible(field('Выход, г'));
    await tester.runAsync(() async {
      await tester.enterText(field('Выход, г'), '1250,5');
      await drafts.loadJson(DraftStorage.recipeDraftKey);
    });
    await tester.ensureVisible(find.text('Сохранить техкарту'));
    await tester.runAsync(() async {
      await tester.tap(find.text('Сохранить техкарту'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while ((store.recipes.isEmpty || await drafts.loadJson(DraftStorage.recipeDraftKey) != null) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    expect(store.recipes, hasLength(1));
    expect(store.recipes.single.yieldGrams, 1250.5);
    expect(store.recipes.single.yieldPortions, 16);
    expect(store.recipes.single.allergens, ['Орехи']);
    expect(store.recipes.single.steps, ['Смешать', 'Испечь']);
    expect(await tester.runAsync(() => drafts.loadJson(DraftStorage.recipeDraftKey)), isNull);
  });

  testWidgets('repeated taps while saving a recipe create only one record', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_recipe_once_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(
      inMemoryDatabasePath, factory: databaseFactoryFfi,
    )))!;
    final drafts = DraftStorage();
    final store = _BlockingSaveStore(db: db, mediaStore: MediaStore(temp), drafts: drafts, blockRecipe: true);
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: false);
      await drafts.saveJson(DraftStorage.recipeDraftKey, {
        'title': 'Торт', 'yieldGrams': 1000, 'grossGrams': 1200, 'ingredients': <Object>[],
      });
    });
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рецепты').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый рецепт'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Сохранить техкарту');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    tester.widget<FilledButton>(save).onPressed!();
    for (var i = 0; i < 100 && !store.started.isCompleted; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    expect(store.started.isCompleted, isTrue, reason: 'The save must reach the store');
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.tap(save, warnIfMissed: false);
    expect(store.saveCalls, 1);
    store.release.complete();
    for (var i = 0; i < 200 && store.recipes.isEmpty; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await tester.pumpAndSettle();
    expect(store.recipes, hasLength(1));
    expect(store.saveCalls, 1);
  });

  testWidgets('repeated taps while saving an order create only one record', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_order_once_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(
      inMemoryDatabasePath, factory: databaseFactoryFfi,
    )))!;
    final drafts = DraftStorage();
    final store = _BlockingSaveStore(db: db, mediaStore: MediaStore(temp), drafts: drafts, blockOrder: true);
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
    });
    final before = store.orders.map((order) => order.id).toSet();
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый заказ'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Сохранить заказ');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    tester.widget<FilledButton>(save).onPressed!();
    await tester.pump();
    await tester.runAsync(() async {
      await store.started.future.timeout(const Duration(seconds: 5));
    });
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.tap(save, warnIfMissed: false);
    expect(store.saveCalls, 1);
    await tester.runAsync(() async {
      store.release.complete();
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (store.orders.length == before.length && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    expect(store.orders.length, before.length + 1);
    expect(store.orders.map((order) => order.id).toSet().length, before.length + 1);
    expect(store.saveCalls, 1);
  });

  testWidgets('payment dialog prevents a second submission while payment is pending', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_payment_once_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi)))!;
    final store = _BlockingPaymentStore(db: db, mediaStore: MediaStore(temp), drafts: DraftStorage());
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
    });
    final order = store.orders.first;
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('${order.orderNumber} · ${order.clientName}').first);
    await tester.pumpAndSettle();
    final openPayment = find.widgetWithText(FilledButton, 'Принять оплату');
    await tester.ensureVisible(openPayment);
    await tester.tap(openPayment);
    await tester.pumpAndSettle();
    final pay = find.widgetWithText(FilledButton, 'Провести');
    await tester.tap(pay);
    await tester.pump();
    expect(store.calls, 1);
    expect(tester.widget<FilledButton>(pay).onPressed, isNull);
    await tester.tap(pay, warnIfMissed: false);
    expect(store.calls, 1);
    store.release.complete();
    await tester.pumpAndSettle();
  });

  for (final operation in ['payment', 'refund', 'deposit']) {
    testWidgets('failed $operation can be closed without a duplicate submission', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_failed_money_')))!;
      final db = (await tester.runAsync(() => AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi)))!;
      final store = _FailingMoneyStore(db: db, mediaStore: MediaStore(temp), drafts: DraftStorage());
      addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
      await tester.runAsync(() async {
        await store.loadAll();
        await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
      });
      final order = store.orders.firstWhere((item) => item.paidCents > 0);
      await tester.pumpWidget(SweetStudioPersonalApp(store: store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Заказы').last);
      await tester.pumpAndSettle();
      String submitLabel;
      if (operation == 'deposit') {
        await tester.tap(find.textContaining('Клиенты (').first);
        await tester.pumpAndSettle();
        final topup = find.widgetWithText(TextButton, 'Пополнить депозит').first;
        await tester.ensureVisible(topup);
        await tester.tap(topup);
        submitLabel = 'Пополнить';
      } else {
        await tester.tap(find.text('${order.orderNumber} · ${order.clientName}').first);
        await tester.pumpAndSettle();
        if (operation == 'payment') {
          final action = find.widgetWithText(FilledButton, 'Принять оплату');
          await tester.ensureVisible(action);
          await tester.tap(action);
        } else {
          final menu = find.widgetWithText(OutlinedButton, 'Ещё');
          await tester.ensureVisible(menu);
          await tester.tap(menu);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(MenuItemButton, 'Возврат'));
        }
        submitLabel = operation == 'payment' ? 'Провести' : 'Вернуть';
      }
      await tester.pumpAndSettle();
      final submit = find.widgetWithText(FilledButton, submitLabel);
      await tester.tap(submit);
      await tester.pump();
      expect(store.calls, 1);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      final cancel = find.widgetWithText(TextButton, 'Отмена').last;
      expect(tester.widget<TextButton>(cancel).onPressed, isNull);
      final popScope = find.ancestor(of: find.byType(AlertDialog).last, matching: find.byType(PopScope)).first;
      expect(tester.widget<PopScope>(popScope).canPop, isFalse);
      store.release.completeError(StateError('simulated failure'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      expect(tester.widget<TextButton>(cancel).onPressed, isNotNull);
      expect(tester.widget<PopScope>(popScope).canPop, isTrue);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.calls, 1);
    });
  }

  testWidgets('an order draft referencing a saved order is never silently discarded', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_existing_draft_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi)))!;
    final drafts = DraftStorage();
    final store = StudioStore(db: db, mediaStore: MediaStore(temp), drafts: drafts);
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
      await drafts.saveJson(DraftStorage.orderDraftKey, {'editorOrderId': store.orders.first.id, 'clientName': 'Несохранённые изменения'});
    });
    final count = store.orders.length;
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый заказ'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('Заказ уже сохранён'), findsOneWidget);
    await tester.tap(find.text('Отмена').last);
    await tester.pumpAndSettle();
    final restored = await tester.runAsync(() => drafts.loadJson(DraftStorage.orderDraftKey));
    expect(restored?['clientName'], 'Несохранённые изменения');
    expect(store.orders.length, count);
  });

  testWidgets('new order form fits a narrow screen with larger text', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_order_small_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(
      inMemoryDatabasePath, factory: databaseFactoryFfi,
    )))!;
    final store = StudioStore(db: db, mediaStore: MediaStore(temp), drafts: DraftStorage());
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
    });
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Новый заказ'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Сохранить заказ'));
    expect(find.text('Сохранить заказ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('demo data can be kept without deleting records or photos', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_keep_demo_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(
      inMemoryDatabasePath, factory: databaseFactoryFfi,
    )))!;
    final media = MediaStore(temp);
    final store = StudioStore(db: db, mediaStore: media, drafts: DraftStorage());
    addTearDown(() async {
      await db.close();
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
      await media.savePhotoBytes(Uint8List.fromList([1, 2, 3]), preferredName: 'test.jpg');
    });
    final orderIds = store.orders.map((o) => o.id).toSet();
    expect(orderIds, isNotEmpty);
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    expect(find.text('Оставить все данные'), findsOneWidget);
    var updateFinished = false;
    void onUpdated() => updateFinished = true;
    store.addListener(onUpdated);
    addTearDown(() => store.removeListener(onUpdated));
    await tester.runAsync(() async {
      await tester.tap(find.text('Оставить все данные'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (!updateFinished && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(updateFinished, isTrue);
    await tester.pumpAndSettle();
    expect(store.profile.isDemoMode, isFalse);
    expect(store.orders.map((o) => o.id).toSet(), orderIds);
    await tester.runAsync(() async {
      await expectLater(
        () => store.completeOnboarding(studioName: 'Демо', slogan: '', themeIndex: 0, withDemoData: true),
        throwsA(isA<StateError>()),
      );
    });
    expect(store.orders.map((o) => o.id).toSet(), orderIds);
    final photo = await tester.runAsync(() => media.resolvePhotoFile('test.jpg')!.readAsBytes());
    expect(photo, [1, 2, 3]);
  });

  testWidgets('onboarding -> clean workspace -> shell navigation at 1.5x text scale',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final tmpDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('ss_widget_test_'),
    );
    expect(tmpDir, isNotNull);
    addTearDown(() async {
      if (await tmpDir!.exists()) await tmpDir.delete(recursive: true);
    });

    final db = (await tester.runAsync(
      () => AppDatabase.openAtPath(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      ),
    ))!;
    addTearDown(db.close);

    final store = StudioStore(
      db: db,
      mediaStore: MediaStore(tmpDir!),
      drafts: DraftStorage(),
    );
    await tester.runAsync(store.loadAll);

    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();

    expect(find.text('SweetStudio Personal'), findsOneWidget);
    expect(find.text('Начать с чистой базы'), findsOneWidget);

    await tester.ensureVisible(find.text('Начать с чистой базы'));

    // Tapping the button persists onboarding through sqflite_ffi, which
    // completes on the real event loop. Widget tests run on a fake clock, so
    // this work must happen inside runAsync or pumpAndSettle never settles.
    var storeNotified = false;
    void onStoreChanged() => storeNotified = true;
    store.addListener(onStoreChanged);
    addTearDown(() => store.removeListener(onStoreChanged));

    await tester.runAsync(() async {
      await tester.tap(find.text('Начать с чистой базы'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while ((!store.profile.onboardingCompleted || !storeNotified) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(store.profile.onboardingCompleted, isTrue);
    await tester.pumpAndSettle();

    expect(find.text('Денежный поток'), findsOneWidget);
    expect(find.text('Заказы'), findsOneWidget);

    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Заказов пока нет'), findsOneWidget);

    await tester.tap(find.text('Рецепты').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Техкарты не найдены'), findsOneWidget);
  });
}

class _BlockingSaveStore extends StudioStore {
  _BlockingSaveStore({required super.db, required super.mediaStore, required super.drafts, this.blockRecipe = false, this.blockOrder = false});
  final bool blockRecipe;
  final bool blockOrder;
  final started = Completer<void>();
  final release = Completer<void>();
  int saveCalls = 0;

  @override
  Future<void> saveRecipe(Recipe recipe) async {
    if (blockRecipe) {
      saveCalls++;
      if (!started.isCompleted) started.complete();
      await release.future;
    }
    await super.saveRecipe(recipe);
  }

  @override
  Future<void> saveOrder(Order order) async {
    if (blockOrder) {
      saveCalls++;
      if (!started.isCompleted) started.complete();
      await release.future;
    }
    await super.saveOrder(order);
  }
}

class _BlockingPaymentStore extends StudioStore {
  _BlockingPaymentStore({required super.db, required super.mediaStore, required super.drafts});
  final release = Completer<void>();
  int calls = 0;

  @override
  Future<void> recordOrderPayment({required String orderId, required String accountId, required int amountCents, String? note}) async {
    calls++;
    await release.future;
  }
}

class _FailingMoneyStore extends StudioStore {
  _FailingMoneyStore({required super.db, required super.mediaStore, required super.drafts});
  final release = Completer<void>();
  int calls = 0;

  Future<void> fail() async { calls++; await release.future; }

  @override
  Future<void> recordOrderPayment({required String orderId, required String accountId, required int amountCents, String? note}) => fail();
  @override
  Future<void> refundOrderPayment({required String orderId, required String accountId, required int amountCents, String? reason}) => fail();
  @override
  Future<void> topUpClientDeposit({required String clientId, required String accountId, required int amountCents, String? note}) => fail();
}
