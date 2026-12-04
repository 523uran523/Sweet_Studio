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
  Finder field(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label);

  test('old positions remain compatible and corrupt pack metadata is rejected', () {
    final legacy = OrderItem.fromJson({'id': 'i', 'recipeId': 'r', 'recipeTitle': 'Торт', 'qty': 1, 'weightGrams': 500, 'priceCents': 100, 'costCents': 50});
    expect(legacy.packVariantId, isNull);
    expect(legacy.toJson().containsKey('packVariantId'), isFalse);
    expect(() => OrderItem.fromJson({...legacy.toJson(), 'packVariantId': 'p', 'packVariantLabel': 10}), throwsFormatException);
  });

  test('piece packs consume contained pieces FEFO; grams with counted stock roll back', () async {
    final db = await AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi);
    addTearDown(db.close);
    await db.upsertInventoryItem(const InventoryItem(id: 'finished', name: 'Пирожное', kind: InventoryKind.finished, unit: 'шт', qtyOnHand: 0, avgCostCents: 100));
    await db.addStockLotReceipt(itemId: 'finished', qty: 3, unit: 'шт', totalCostCents: 300, expiresAt: '2027-01-01');
    await db.addStockLotReceipt(itemId: 'finished', qty: 10, unit: 'шт', totalCostCents: 1000, expiresAt: '2028-01-01');
    const item = OrderItem(id: 'i', recipeId: '', recipeTitle: 'Пирожное', qty: 2, weightGrams: 250, priceCents: 100, costCents: 50,
        packVariantId: 'p', packVariantLabel: 'Две штуки', packVariantMode: 'pieces', packVariantQuantity: 2);
    await db.upsertOrder(const Order(id: 'ord', orderNumber: '1', title: 'Пирожное', clientName: 'Тест', items: [item], priceCents: 200, costCents: 100, createdAt: '2026-12-03'));
    await db.deductOrderStockFefo('ord', todayIso: '2026-12-03');
    final lots = await db.getStockLots();
    expect(lots.firstWhere((lot) => lot.expiresAt == '2027-01-01').remainingQty, 0);
    expect(lots.firstWhere((lot) => lot.expiresAt == '2028-01-01').remainingQty, 9);
    expect((await db.getInventoryItems()).single.qtyOnHand, 9);

    final grams = item.copyWith(id: 'grams', packVariantId: 'g', packVariantLabel: '250 г', packVariantMode: 'grams', packVariantQuantity: 250);
    await db.upsertOrder(Order(id: 'ord-grams', orderNumber: '2', title: 'Пирожное', clientName: 'Тест', items: [item.copyWith(id: 'first'), grams], priceCents: 400, costCents: 200, createdAt: '2026-12-03'));
    await expectLater(() => db.deductOrderStockFefo('ord-grams', todayIso: '2026-12-03'), throwsA(isA<StateError>()));
    expect((await db.getInventoryItems()).single.qtyOnHand, 9);
    expect((await db.getOrders()).firstWhere((order) => order.id == 'ord-grams').stockDeducted, isFalse);

    final tooMany = item.copyWith(id: 'big', qty: 5);
    await db.upsertOrder(Order(id: 'ord-insufficient', orderNumber: '3', title: 'Пирожное', clientName: 'Тест', items: [tooMany], priceCents: 500, costCents: 250, createdAt: '2026-12-03'));
    await expectLater(() => db.deductOrderStockFefo('ord-insufficient', todayIso: '2026-12-03'), throwsA(isA<StateError>()));
    expect((await db.getInventoryItems()).single.qtyOnHand, 9);
    expect((await db.getOrders()).firstWhere((order) => order.id == 'ord-insufficient').stockDeducted, isFalse);

    final legacy = OrderItem.fromJson({'id': 'old', 'recipeId': '', 'recipeTitle': 'Пирожное', 'qty': 2, 'weightGrams': 250, 'priceCents': 100, 'costCents': 50});
    await db.upsertOrder(Order(id: 'ord-legacy', orderNumber: '4', title: 'Пирожное', clientName: 'Тест', items: [legacy], priceCents: 200, costCents: 100, createdAt: '2026-12-03'));
    await db.deductOrderStockFefo('ord-legacy', todayIso: '2026-12-03');
    expect((await db.getInventoryItems()).single.qtyOnHand, 7);
  });

  testWidgets('order snapshots pack weight, price and cost and deducts FEFO after recipe changes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_order_pack_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi)))!;
    final store = StudioStore(db: db, mediaStore: MediaStore(dir), drafts: DraftStorage());
    addTearDown(() async { store.dispose(); await db.close(); await dir.delete(recursive: true); });
    const recipe = Recipe(
      id: 'cake', title: 'Торт', category: 'Торты', yieldGrams: 1000, yieldPortions: 8,
      laborHours: 0, laborRateCents: 0, overheadPercent: 0, marginPercent: 50,
      costCents: 10000, recommendedPriceCents: 15000,
      ingredients: [RecipeIngredientLine(itemId: 'flour', name: 'Мука', qty: 1000, unit: 'г', priceCents: 10000, priceUnit: 'за кг')],
      packVariants: [
        RecipePackVariant(id: 'small', label: 'Коробка 250 г', qtyOrGrams: 250, mode: 'grams', packagingCents: 300, priceCents: 10000),
        RecipePackVariant(id: 'two', label: 'Две порции', qtyOrGrams: 2, mode: 'pieces', packagingCents: 300),
      ],
    );
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: false);
      await db.upsertInventoryItem(const InventoryItem(id: 'flour', name: 'Мука', kind: InventoryKind.raw, unit: 'г', qtyOnHand: 0, avgCostCents: 10000));
      await db.addStockLotReceipt(itemId: 'flour', qty: 1000, unit: 'г', totalCostCents: 10000, expiresAt: '2099-01-01');
      await store.saveRecipe(recipe);
      await store.loadAll();
    });
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async { await tester.tap(find.byTooltip('Новый заказ')); await Future<void>.delayed(const Duration(milliseconds: 100)); });
    await tester.pumpAndSettle();
    await tester.enterText(field('Имя заказчика *'), 'Клиент');
    final pack = find.byWidgetPredicate((w) => w is DropdownButtonFormField<String> && w.decoration.labelText == 'Фасовка');
    await tester.ensureVisible(pack);
    await tester.tap(pack);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Две порции').last);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('Вес, г')).controller!.text, '250');
    expect(tester.widget<TextField>(field('Цена, ₽')).controller!.text, '42');
    expect(find.textContaining('Цена рассчитана по наценке'), findsOneWidget);
    await tester.tap(pack);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Коробка 250 г').last);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('Вес, г')).readOnly, isTrue);
    expect(tester.widget<TextField>(field('Вес, г')).controller!.text, '250');
    await tester.enterText(field('Шт'), '2');
    await tester.pumpAndSettle();
    expect(find.text('Вес / объём: 500 г'), findsOneWidget);
    final save = find.widgetWithText(FilledButton, 'Сохранить заказ');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    tester.widget<FilledButton>(save).onPressed!();
    for (var i = 0; i < 200 && store.orders.isEmpty; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    expect(store.orders, hasLength(1));
    final order = store.orders.single;
    final item = order.items.single;
    expect(item.packVariantId, 'small');
    expect(item.packVariantLabel, 'Коробка 250 г');
    expect(item.weightGrams, 250);
    expect(item.qty, 2);
    expect(item.priceCents, 10000);
    expect(item.costCents, 2800);
    expect(order.priceCents, 20000);
    expect(order.costCents, 5600);
    await tester.runAsync(() async {
      await db.upsertRecipe(recipe.copyWith(packVariants: const [], ingredients: const [], yieldGrams: 2000));
      final loaded = (await db.getOrders()).single.items.single;
      expect(loaded.packVariantLabel, 'Коробка 250 г');
      expect(loaded.weightGrams, 250);
      expect(loaded.costCents, 2800);
      await db.deductOrderStockFefo(order.id, todayIso: '2026-12-03');
      expect((await db.getInventoryItems()).single.qtyOnHand, 500);
    });
  });
}
