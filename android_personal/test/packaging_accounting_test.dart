import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/orders_core.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/models.dart';

void main() {
  sqfliteFfiInit();

  Future<AppDatabase> openTestDb() async {
    return AppDatabase.openAtPath(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
  }

  Future<void> seedBoxLots(AppDatabase db) async {
    await db.upsertInventoryItem(const InventoryItem(
      id: 'box',
      name: 'Коробка',
      kind: InventoryKind.packaging,
      unit: 'шт',
      qtyOnHand: 0,
      avgCostCents: 100,
    ));
    await db.addStockLotReceipt(
      itemId: 'box',
      qty: 2,
      unit: 'шт',
      totalCostCents: 200,
      expiresAt: '2027-01-01',
    );
    await db.addStockLotReceipt(
      itemId: 'box',
      qty: 5,
      unit: 'шт',
      totalCostCents: 750,
      expiresAt: '2028-01-01',
    );
  }

  Future<void> seedFlour(AppDatabase db, double grams) async {
    await db.upsertInventoryItem(const InventoryItem(
      id: 'flour',
      name: 'Мука',
      kind: InventoryKind.raw,
      unit: 'г',
      qtyOnHand: 0,
      avgCostCents: 10,
    ));
    await db.addStockLotReceipt(
      itemId: 'flour',
      qty: grams,
      unit: 'г',
      totalCostCents: (grams * 0.1).round(),
      expiresAt: '2027-01-01',
    );
  }

  Recipe cake({
    List<RecipeIngredientLine> ingredients = const [],
    PackagingLink? packaging,
  }) {
    return Recipe(
      id: 'cake',
      title: 'Торт',
      category: 'Торты',
      yieldGrams: 1000,
      yieldPortions: 10,
      ingredients: ingredients,
      packaging: packaging,
      costCents: 0,
      recommendedPriceCents: 0,
    );
  }

  test('linked pack packaging is deducted FEFO per ordered unit and reversed '
      'exactly', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await seedFlour(db, 1000);
    await seedBoxLots(db);
    await db.upsertRecipe(cake());

    const item = OrderItem(
      id: 'item',
      recipeId: 'cake',
      recipeTitle: 'Торт',
      qty: 3,
      weightGrams: 300,
      priceCents: 1000,
      costCents: 700,
      packagingLines: [
        PackagingUsageSnapshot(
          itemId: 'box',
          name: 'Коробка',
          qty: 1,
          unit: 'шт',
          unitCostCents: 100,
        ),
      ],
    );
    await db.upsertOrder(const Order(
      id: 'order',
      orderNumber: '1',
      title: 'Торт',
      clientName: 'Клиент',
      items: [item],
      priceCents: 3000,
      costCents: 2100,
      createdAt: '2026-12-04T10:00:00',
    ));

    await db.deductOrderStockFefo('order', todayIso: '2026-12-04');

    var boxes = (await db.getInventoryItems())
        .firstWhere((entry) => entry.id == 'box');
    expect(boxes.qtyOnHand, closeTo(4, 1e-6));
    final lots = await db.getStockLots();
    expect(
      lots
          .firstWhere((lot) =>
              lot.itemId == 'box' && lot.expiresAt == '2027-01-01')
          .remainingQty,
      0,
    );
    expect(
      lots
          .firstWhere((lot) =>
              lot.itemId == 'box' && lot.expiresAt == '2028-01-01')
          .remainingQty,
      4,
    );
    expect((await db.getOrders()).single.stockDeducted, isTrue);

    await db.reverseOrderStockFefo('order');

    boxes = (await db.getInventoryItems())
        .firstWhere((entry) => entry.id == 'box');
    expect(boxes.qtyOnHand, closeTo(7, 1e-6));
    final restoredLots = await db.getStockLots();
    expect(
      restoredLots
          .firstWhere((lot) =>
              lot.itemId == 'box' && lot.expiresAt == '2027-01-01')
          .remainingQty,
      2,
    );
    expect(
      restoredLots
          .firstWhere((lot) =>
              lot.itemId == 'box' && lot.expiresAt == '2028-01-01')
          .remainingQty,
      5,
    );
    expect((await db.getOrders()).single.stockDeducted, isFalse);

    await expectLater(
      () => db.reverseOrderStockFefo('order'),
      throwsA(isA<StateError>()),
    );
  });

  test('production run scales linked batch packaging and reversal restores it',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await seedBoxLots(db);
    await db.upsertRecipe(cake(
      packaging: const PackagingLink(itemId: 'box', qty: 2, unit: 'шт'),
    ));

    final run = await db.completeProductionRun(
      recipeId: 'cake',
      plannedGrams: 500,
      actualGrams: 500,
      todayIso: '2026-12-04',
    );

    final boxes =
        (await db.getInventoryItems()).firstWhere((entry) => entry.id == 'box');
    expect(boxes.qtyOnHand, closeTo(6, 1e-6));
    expect(run.packagingLines, hasLength(1));
    expect(run.packagingLines.single.qty, 2);
    expect(run.packagingLines.single.itemId, 'box');

    await db.reverseProductionRun(run.id);

    final restoredBoxes = (await db.getInventoryItems())
        .firstWhere((entry) => entry.id == 'box');
    expect(restoredBoxes.qtyOnHand, closeTo(7, 1e-6));
  });

  test('legacy order without a snapshot never invents packaging from the live '
      'recipe', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await seedFlour(db, 1000);
    await seedBoxLots(db);
    await db.upsertRecipe(cake(
      ingredients: const [
        RecipeIngredientLine(
          itemId: 'flour',
          name: 'Мука',
          qty: 100,
          unit: 'г',
          priceCents: 10,
          priceUnit: 'за г',
        ),
      ],
      packaging: const PackagingLink(itemId: 'box', qty: 1, unit: 'шт'),
    ));

    const item = OrderItem(
      id: 'legacy',
      recipeId: 'cake',
      recipeTitle: 'Торт',
      qty: 1,
      weightGrams: 1000,
      priceCents: 1000,
      costCents: 100,
    );
    await db.upsertOrder(const Order(
      id: 'order',
      orderNumber: '2',
      title: 'Торт',
      clientName: 'Клиент',
      items: [item],
      priceCents: 1000,
      costCents: 100,
      createdAt: '2026-12-04T10:00:00',
    ));

    await db.deductOrderStockFefo('order', todayIso: '2026-12-04');

    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'flour')
          .qtyOnHand,
      closeTo(900, 1e-6),
    );
    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'box')
          .qtyOnHand,
      closeTo(7, 1e-6),
    );
  });

  test('legacy order with a frozen snapshot deducts its scaled batch packaging',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await seedFlour(db, 1000);
    await seedBoxLots(db);
    final recipe = cake(
      ingredients: const [
        RecipeIngredientLine(
          itemId: 'flour',
          name: 'Мука',
          qty: 100,
          unit: 'г',
          priceCents: 10,
          priceUnit: 'за г',
        ),
      ],
      packaging: const PackagingLink(itemId: 'box', qty: 2, unit: 'шт'),
    );
    await db.upsertRecipe(recipe);
    final snapshot = buildRecipeSnapshot(
      recipe,
      allRecipes: [recipe],
      capturedAt: '2026-12-04T10:00:00',
    );

    await db.upsertOrder(Order(
      id: 'order',
      orderNumber: '3',
      title: 'Торт',
      clientName: 'Клиент',
      items: [
        OrderItem(
          id: 'legacy-snapshot',
          recipeId: 'cake',
          recipeTitle: 'Торт',
          qty: 1,
          weightGrams: 500,
          priceCents: 1000,
          costCents: 100,
          recipeSnapshot: snapshot,
        ),
      ],
      priceCents: 1000,
      costCents: 100,
      createdAt: '2026-12-04T10:00:00',
    ));

    await db.deductOrderStockFefo('order', todayIso: '2026-12-04');

    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'box')
          .qtyOnHand,
      closeTo(6, 1e-6),
    );
    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'flour')
          .qtyOnHand,
      closeTo(950, 1e-6),
    );
  });

  test('corrupt packaging JSON stays readable but blocks deduction atomically',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await seedFlour(db, 1000);
    await seedBoxLots(db);
    await db.upsertRecipe(cake());

    final item = OrderItem.fromJson({
      'id': 'corrupt',
      'recipeId': 'cake',
      'recipeTitle': 'Торт',
      'qty': 1,
      'weightGrams': 300,
      'priceCents': 1000,
      'costCents': 700,
      'packagingLines': [
        {'itemId': 'box'},
      ],
    });
    expect(item.hasCorruptPackagingLines, isTrue);
    expect(item.packagingLines, isEmpty);
    expect(item.toJson()['packagingLines'], isA<List<dynamic>>());

    await db.upsertOrder(Order(
      id: 'order',
      orderNumber: '4',
      title: 'Торт',
      clientName: 'Клиент',
      items: [item],
      priceCents: 1000,
      costCents: 700,
      createdAt: '2026-12-04T10:00:00',
    ));

    await expectLater(
      () => db.deductOrderStockFefo('order', todayIso: '2026-12-04'),
      throwsA(isA<StateError>()),
    );
    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'box')
          .qtyOnHand,
      closeTo(7, 1e-6),
    );
    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'flour')
          .qtyOnHand,
      closeTo(1000, 1e-6),
    );
    expect(
      (await db.getOrders()).single.stockDeducted,
      isFalse,
    );

    final fixed = item.copyWith(
      packagingLines: const [
        PackagingUsageSnapshot(
          itemId: 'box',
          name: 'Коробка',
          qty: 1,
          unit: 'шт',
          unitCostCents: 100,
        ),
      ],
    );
    expect(fixed.hasCorruptPackagingLines, isFalse);
  });

  test('manual packaging cost is kept in history but never deducted from stock',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await seedFlour(db, 1000);
    await seedBoxLots(db);
    await db.upsertRecipe(cake(
      ingredients: const [
        RecipeIngredientLine(
          itemId: 'flour',
          name: 'Мука',
          qty: 100,
          unit: 'г',
          priceCents: 10,
          priceUnit: 'за г',
        ),
      ],
    ));

    const item = OrderItem(
      id: 'manual',
      recipeId: 'cake',
      recipeTitle: 'Торт',
      qty: 1,
      weightGrams: 1000,
      priceCents: 1000,
      costCents: 600,
      packagingLines: [
        PackagingUsageSnapshot(
          name: 'Плёнка',
          qty: 1,
          unit: 'шт',
          manualCostCents: 500,
        ),
      ],
    );
    expect(item.packagingCostCents, 500);

    await db.upsertOrder(const Order(
      id: 'order',
      orderNumber: '5',
      title: 'Торт',
      clientName: 'Клиент',
      items: [item],
      priceCents: 1000,
      costCents: 600,
      createdAt: '2026-12-04T10:00:00',
    ));
    await db.deductOrderStockFefo('order', todayIso: '2026-12-04');

    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'flour')
          .qtyOnHand,
      closeTo(900, 1e-6),
    );
    expect(
      (await db.getInventoryItems())
          .firstWhere((entry) => entry.id == 'box')
          .qtyOnHand,
      closeTo(7, 1e-6),
    );
    final loaded = (await db.getOrders()).single.items.single;
    expect(loaded.packagingCostCents, 500);
  });
}
