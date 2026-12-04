import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sweet_studio_personal/core/orders_core.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  Future<AppDatabase> openTestDb() =>
      AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi);

  Future<void> addRawStock(
    AppDatabase db, {
    required String id,
    required String name,
    required double qty,
  }) async {
    await db.upsertInventoryItem(
      InventoryItem(
        id: id,
        name: name,
        kind: InventoryKind.raw,
        unit: 'г',
        qtyOnHand: 0,
        avgCostCents: 100,
      ),
    );
    await db.addStockLotReceipt(
      itemId: id,
      qty: qty,
      unit: 'г',
      totalCostCents: (qty * 100).round(),
      expiresAt: '2030-01-01',
    );
  }

  Future<double> onHand(AppDatabase db, String id) async {
    final items = await db.getInventoryItems();
    return items.firstWhere((e) => e.id == id).qtyOnHand;
  }

  test('malformed snapshot survives reload and blocks stock deduction', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await addRawStock(db, id: 'flour', name: 'Мука', qty: 1000);
    final corrupt = {
      'recipeId': 'cake', 'version': 1, 'title': 'Торт', 'category': 'Торты',
      'yieldGrams': 100, 'yieldPortions': 1, 'ingredients': ['invalid'],
      'nestedRecipes': <String, dynamic>{}, 'capturedAt': '2026-01-01',
    };
    final item = OrderItem.fromJson({
      'id': 'item', 'recipeId': 'cake', 'recipeTitle': 'Торт', 'qty': 1,
      'weightGrams': 100, 'priceCents': 100, 'costCents': 20,
      'recipeSnapshot': corrupt,
    });
    expect(item.hasCorruptRecipeSnapshot, isTrue);
    await db.upsertOrder(Order(
      id: 'corrupt', orderNumber: '1', title: 'Торт', clientName: 'Клиент',
      items: [item], priceCents: 100, costCents: 20, createdAt: '2026-01-01',
    ));
    final loaded = (await db.getOrders()).single.items.single;
    expect(loaded.hasCorruptRecipeSnapshot, isTrue);
    expect(loaded.toJson()['recipeSnapshot'], corrupt);
    await expectLater(
      () => db.deductOrderStockFefo('corrupt', todayIso: '2026-01-02'),
      throwsA(isA<StateError>()),
    );
    expect(await onHand(db, 'flour'), 1000);
    expect((await db.getOrders()).single.stockDeducted, isFalse);
  });

  test('cyclic recipes are rejected while building a snapshot', () {
    const recipe = Recipe(
      id: 'cycle', title: 'Цикл', category: 'Торты', yieldGrams: 100,
      costCents: 0, recommendedPriceCents: 0,
      ingredients: [RecipeIngredientLine(
        subRecipeId: 'cycle', name: 'Цикл', qty: 10, unit: 'г',
        priceCents: 0, priceUnit: 'г',
      )],
    );
    expect(() => buildRecipeSnapshot(recipe, allRecipes: [recipe]),
        throwsA(isA<StateError>()));
  });

  test('creates snapshot with version, yield, ingredients and nested recipes, '
      'and reloads it from SQLite', () async {
    final db = await openTestDb();
    addTearDown(db.close);

    const sub = Recipe(
      id: 'rec_cream',
      title: 'Крем',
      category: 'Полуфабрикаты',
      version: 3,
      yieldGrams: 100,
      ingredients: [
        RecipeIngredientLine(
          itemId: 'inv_flour',
          name: 'Мука',
          qty: 100,
          unit: 'г',
          priceCents: 10000,
          priceUnit: 'за кг',
        ),
      ],
      costCents: 0,
      recommendedPriceCents: 0,
    );
    const main = Recipe(
      id: 'rec_cake',
      title: 'Торт',
      category: 'Десерты',
      version: 7,
      yieldGrams: 200,
      ingredients: [
        RecipeIngredientLine(
          subRecipeId: 'rec_cream',
          name: 'Крем',
          qty: 100,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
        RecipeIngredientLine(
          itemId: 'inv_sugar',
          name: 'Сахар',
          qty: 50,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
      ],
      costCents: 0,
      recommendedPriceCents: 0,
    );

    final snapshot = buildRecipeSnapshot(
      main,
      allRecipes: const [main, sub],
      capturedAt: '2026-01-01T10:00:00',
    );
    final item = OrderItem(
      id: 'oi_1',
      recipeId: main.id,
      recipeTitle: main.title,
      qty: 1,
      weightGrams: 200,
      priceCents: 50000,
      costCents: 20000,
      recipeSnapshot: snapshot,
    );

    await db.upsertOrder(
      Order(
        id: 'ord_1',
        orderNumber: '№1',
        title: 'Торт',
        clientName: 'Клиент',
        items: [item],
        priceCents: 50000,
        costCents: 20000,
        createdAt: '2026-01-01T10:00:00',
      ),
    );

    final loaded = (await db.getOrders()).single.items.single;
    final frozen = loaded.recipeSnapshot;
    expect(frozen, isNotNull);
    expect(loaded.hasRecipeSnapshot, isTrue);
    expect(loaded.recipeVersion, 7);
    expect(loaded.recipeYieldGrams, 200);
    expect(frozen!.title, 'Торт');
    expect(frozen.capturedAt, '2026-01-01T10:00:00');
    expect(frozen.ingredients.length, 2);
    expect(frozen.nestedRecipes.keys, contains('rec_cream'));
    expect(frozen.nestedRecipes['rec_cream']!.version, 3);
    expect(
      frozen.nestedRecipes['rec_cream']!.ingredients.single.itemId,
      'inv_flour',
    );

    final roundTripped = OrderItem.fromJson(
      jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>,
    );
    expect(roundTripped.recipeSnapshot!.nestedRecipes.length, 1);

    final legacy = OrderItem.fromJson({
      'id': 'legacy',
      'recipeId': 'rec_cake',
      'recipeTitle': 'Торт',
      'qty': 1,
      'weightGrams': 200,
      'priceCents': 50000,
      'costCents': 20000,
    });
    expect(legacy.recipeSnapshot, isNull);
    expect(legacy.hasRecipeSnapshot, isFalse);
  });

  test('changed and deleted recipes do not affect deduction of a snapshotted '
      'order, including nested recipes', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await addRawStock(db, id: 'inv_flour', name: 'Мука', qty: 1000);
    await addRawStock(db, id: 'inv_sugar', name: 'Сахар', qty: 1000);

    const sub = Recipe(
      id: 'rec_cream',
      title: 'Крем',
      category: 'Полуфабрикаты',
      yieldGrams: 100,
      ingredients: [
        RecipeIngredientLine(
          itemId: 'inv_flour',
          name: 'Мука',
          qty: 100,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
      ],
      costCents: 0,
      recommendedPriceCents: 0,
    );
    const main = Recipe(
      id: 'rec_cake',
      title: 'Торт',
      category: 'Десерты',
      yieldGrams: 200,
      ingredients: [
        RecipeIngredientLine(
          subRecipeId: 'rec_cream',
          name: 'Крем',
          qty: 100,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
        RecipeIngredientLine(
          itemId: 'inv_sugar',
          name: 'Сахар',
          qty: 50,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
      ],
      costCents: 0,
      recommendedPriceCents: 0,
    );
    await db.upsertRecipe(sub);
    await db.upsertRecipe(main);

    final item = OrderItem(
      id: 'oi_1',
      recipeId: main.id,
      recipeTitle: main.title,
      qty: 1,
      weightGrams: 200,
      priceCents: 50000,
      costCents: 20000,
      recipeSnapshot: buildRecipeSnapshot(
        main,
        allRecipes: [main, sub],
        capturedAt: '2026-01-01T10:00:00',
      ),
    );
    await db.upsertOrder(
      Order(
        id: 'ord_1',
        orderNumber: '№1',
        title: 'Торт',
        clientName: 'Клиент',
        items: [item],
        priceCents: 50000,
        costCents: 20000,
        createdAt: '2026-01-01T10:00:00',
      ),
    );

    // Change both live recipes drastically, then delete them entirely.
    await db.upsertRecipe(
      main.copyWith(
        version: 99,
        ingredients: const [
          RecipeIngredientLine(
            itemId: 'inv_sugar',
            name: 'Сахар',
            qty: 900,
            unit: 'г',
            priceCents: 0,
            priceUnit: 'г',
          ),
        ],
      ),
    );
    await db.deleteRecipe(sub.id);
    await db.deleteRecipe(main.id);

    await db.deductOrderStockFefo('ord_1', todayIso: '2026-01-02');

    expect(await onHand(db, 'inv_flour'), 900);
    expect(await onHand(db, 'inv_sugar'), 950);
    expect((await db.getOrders()).single.stockDeducted, isTrue);
  });

  test(
    'multi-item order deducts every snapshotted item and nested branch',
    () async {
      final db = await openTestDb();
      addTearDown(db.close);
      await addRawStock(db, id: 'inv_flour', name: 'Мука', qty: 1000);
      await addRawStock(db, id: 'inv_sugar', name: 'Сахар', qty: 1000);
      await addRawStock(db, id: 'inv_choc', name: 'Шоколад', qty: 1000);

      const sub = Recipe(
        id: 'rec_cream',
        title: 'Крем',
        category: 'Полуфабрикаты',
        yieldGrams: 100,
        ingredients: [
          RecipeIngredientLine(
            itemId: 'inv_flour',
            name: 'Мука',
            qty: 100,
            unit: 'г',
            priceCents: 0,
            priceUnit: 'г',
          ),
        ],
        costCents: 0,
        recommendedPriceCents: 0,
      );
      const cake = Recipe(
        id: 'rec_cake',
        title: 'Торт',
        category: 'Десерты',
        yieldGrams: 200,
        ingredients: [
          RecipeIngredientLine(
            subRecipeId: 'rec_cream',
            name: 'Крем',
            qty: 100,
            unit: 'г',
            priceCents: 0,
            priceUnit: 'г',
          ),
          RecipeIngredientLine(
            itemId: 'inv_sugar',
            name: 'Сахар',
            qty: 50,
            unit: 'г',
            priceCents: 0,
            priceUnit: 'г',
          ),
        ],
        costCents: 0,
        recommendedPriceCents: 0,
      );
      const brownie = Recipe(
        id: 'rec_brownie',
        title: 'Брауни',
        category: 'Десерты',
        yieldGrams: 100,
        ingredients: [
          RecipeIngredientLine(
            itemId: 'inv_choc',
            name: 'Шоколад',
            qty: 150,
            unit: 'г',
            priceCents: 0,
            priceUnit: 'г',
          ),
        ],
        costCents: 0,
        recommendedPriceCents: 0,
      );
      await db.upsertRecipe(sub);
      await db.upsertRecipe(cake);
      await db.upsertRecipe(brownie);

      final items = [
        OrderItem(
          id: 'oi_cake',
          recipeId: cake.id,
          recipeTitle: cake.title,
          qty: 2,
          weightGrams: 200,
          priceCents: 50000,
          costCents: 20000,
          recipeSnapshot: buildRecipeSnapshot(
            cake,
            allRecipes: [cake, sub],
            capturedAt: '2026-01-01T10:00:00',
          ),
        ),
        OrderItem(
          id: 'oi_brownie',
          recipeId: brownie.id,
          recipeTitle: brownie.title,
          qty: 1,
          weightGrams: 100,
          priceCents: 20000,
          costCents: 8000,
          recipeSnapshot: buildRecipeSnapshot(
            brownie,
            allRecipes: [brownie],
            capturedAt: '2026-01-01T10:00:00',
          ),
        ),
      ];
      await db.upsertOrder(
        Order(
          id: 'ord_multi',
          orderNumber: '№2',
          title: 'Торт + Брауни',
          clientName: 'Клиент',
          items: items,
          priceCents: 120000,
          costCents: 48000,
          createdAt: '2026-01-01T10:00:00',
        ),
      );

      // Live recipes change after the order was frozen.
      await db.upsertRecipe(cake.copyWith(version: 10, ingredients: const []));
      await db.upsertRecipe(
        brownie.copyWith(version: 10, ingredients: const []),
      );
      await db.deleteRecipe(sub.id);

      await db.deductOrderStockFefo('ord_multi', todayIso: '2026-01-02');

      // Cake qty 2 at 200 g => scale 2: flour 200, sugar 100.
      // Brownie qty 1 at 100 g => scale 1: chocolate 150.
      expect(await onHand(db, 'inv_flour'), 800);
      expect(await onHand(db, 'inv_sugar'), 900);
      expect(await onHand(db, 'inv_choc'), 850);
    },
  );

  test('snapshotted items still use finished stock and nested semi stock first',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await addRawStock(db, id: 'inv_flour', name: 'Мука', qty: 1000);
    await addRawStock(db, id: 'inv_sugar', name: 'Сахар', qty: 1000);

    const sub = Recipe(
      id: 'rec_cream',
      title: 'Крем',
      category: 'Полуфабрикаты',
      yieldGrams: 100,
      ingredients: [
        RecipeIngredientLine(
          itemId: 'inv_flour',
          name: 'Мука',
          qty: 100,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
      ],
      costCents: 0,
      recommendedPriceCents: 0,
    );
    const main = Recipe(
      id: 'rec_cake',
      title: 'Торт',
      category: 'Десерты',
      yieldGrams: 200,
      ingredients: [
        RecipeIngredientLine(
          subRecipeId: 'rec_cream',
          name: 'Крем',
          qty: 100,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
        RecipeIngredientLine(
          itemId: 'inv_sugar',
          name: 'Сахар',
          qty: 50,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
      ],
      costCents: 0,
      recommendedPriceCents: 0,
    );
    await db.upsertRecipe(sub);
    await db.upsertRecipe(main);

    OrderItem cakeItem(String id) => OrderItem(
          id: id,
          recipeId: main.id,
          recipeTitle: main.title,
          qty: 1,
          weightGrams: 200,
          priceCents: 50000,
          costCents: 20000,
          recipeSnapshot: buildRecipeSnapshot(
            main,
            allRecipes: const [main, sub],
            capturedAt: '2026-01-01T10:00:00',
          ),
        );

    // Finished product takes precedence over raw ingredients.
    await db.upsertInventoryItem(const InventoryItem(
      id: 'inv_finished_cake',
      name: 'Торт',
      kind: InventoryKind.finished,
      unit: 'шт',
      qtyOnHand: 0,
      avgCostCents: 0,
    ));
    await db.addStockLotReceipt(
      itemId: 'inv_finished_cake',
      qty: 1,
      unit: 'шт',
      totalCostCents: 1000,
    );
    await db.upsertOrder(Order(
      id: 'ord_finished',
      orderNumber: '№6',
      title: 'Торт',
      clientName: 'Клиент',
      items: [cakeItem('oi_finished')],
      priceCents: 50000,
      costCents: 20000,
      createdAt: '2026-01-01T10:00:00',
    ));
    await db.deductOrderStockFefo('ord_finished', todayIso: '2026-01-02');
    expect(await onHand(db, 'inv_finished_cake'), 0);
    expect(await onHand(db, 'inv_flour'), 1000);
    expect(await onHand(db, 'inv_sugar'), 1000);

    // Nested semi-finished stock takes precedence inside the frozen tree.
    await db.upsertInventoryItem(const InventoryItem(
      id: 'inv_semi_cream',
      name: 'Крем',
      kind: InventoryKind.semi,
      unit: 'г',
      qtyOnHand: 0,
      avgCostCents: 0,
    ));
    await db.addStockLotReceipt(
      itemId: 'inv_semi_cream',
      qty: 1000,
      unit: 'г',
      totalCostCents: 1000,
    );
    await db.upsertOrder(Order(
      id: 'ord_semi',
      orderNumber: '№7',
      title: 'Торт',
      clientName: 'Клиент',
      items: [cakeItem('oi_semi')],
      priceCents: 50000,
      costCents: 20000,
      createdAt: '2026-01-01T10:00:00',
    ));
    await db.deductOrderStockFefo('ord_semi', todayIso: '2026-01-02');
    expect(await onHand(db, 'inv_semi_cream'), 900);
    expect(await onHand(db, 'inv_flour'), 1000);
    expect(await onHand(db, 'inv_sugar'), 950);
  });

  test('legacy item without snapshot falls back to the live recipe, while an '
      'empty snapshot stays empty', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await addRawStock(db, id: 'inv_flour', name: 'Мука', qty: 2000);

    const live = Recipe(
      id: 'rec_live',
      title: 'Живой рецепт',
      category: 'Десерты',
      version: 2,
      yieldGrams: 100,
      ingredients: [
        RecipeIngredientLine(
          itemId: 'inv_flour',
          name: 'Мука',
          qty: 100,
          unit: 'г',
          priceCents: 0,
          priceUnit: 'г',
        ),
      ],
      costCents: 0,
      recommendedPriceCents: 0,
    );
    await db.upsertRecipe(live);

    const legacyItem = OrderItem(
      id: 'oi_legacy',
      recipeId: 'rec_live',
      recipeTitle: 'Живой рецепт',
      qty: 1,
      weightGrams: 100,
      priceCents: 10000,
      costCents: 4000,
    );
    expect(legacyItem.recipeSnapshot, isNull);
    expect(legacyItem.hasRecipeSnapshot, isFalse);
    expect(
      ensureOrderItemSnapshots(
        items: const [legacyItem],
        recipes: const [live],
        existingItemIds: const {'oi_legacy'},
      ).single.recipeSnapshot,
      isNull,
      reason: 'editing a legacy order must not fabricate a history snapshot',
    );

    await db.upsertOrder(
      const Order(
        id: 'ord_legacy',
        orderNumber: '№3',
        title: 'Живой рецепт',
        clientName: 'Клиент',
        items: [legacyItem],
        priceCents: 10000,
        costCents: 4000,
        createdAt: '2026-01-01T10:00:00',
      ),
    );
    await db.deductOrderStockFefo('ord_legacy', todayIso: '2026-01-02');
    expect(await onHand(db, 'inv_flour'), 1900);

    final emptySnapshotItem = OrderItem(
      id: 'oi_empty',
      recipeId: 'rec_live',
      recipeTitle: 'Живой рецепт',
      qty: 1,
      weightGrams: 100,
      priceCents: 10000,
      costCents: 4000,
      recipeSnapshot: const RecipeSnapshot(
        recipeId: 'rec_live',
        version: 2,
        title: 'Живой рецепт',
        category: 'Десерты',
        yieldGrams: 100,
        ingredients: [],
        capturedAt: '2026-01-01T10:00:00',
      ),
    );
    expect(emptySnapshotItem.hasRecipeSnapshot, isTrue);
    await db.upsertOrder(
      Order(
        id: 'ord_empty',
        orderNumber: '№4',
        title: 'Живой рецепт',
        clientName: 'Клиент',
        items: [emptySnapshotItem],
        priceCents: 10000,
        costCents: 4000,
        createdAt: '2026-01-01T10:00:00',
      ),
    );

    await expectLater(
      () => db.deductOrderStockFefo('ord_empty', todayIso: '2026-01-02'),
      throwsA(isA<StateError>()),
    );
    // The empty frozen composition must not fall back to the live ingredient.
    expect(await onHand(db, 'inv_flour'), 1900);
    final emptyOrder = (await db.getOrders()).firstWhere(
      (o) => o.id == 'ord_empty',
    );
    expect(emptyOrder.stockDeducted, isFalse);
  });

  test(
    'editing an order preserves snapshots and only snapshots new items',
    () async {
      final db = await openTestDb();
      addTearDown(db.close);

      const original = Recipe(
        id: 'rec_edit',
        title: 'Торт',
        category: 'Десерты',
        version: 1,
        yieldGrams: 200,
        ingredients: [
          RecipeIngredientLine(
            itemId: 'inv_sugar',
            name: 'Сахар',
            qty: 50,
            unit: 'г',
            priceCents: 0,
            priceUnit: 'г',
          ),
        ],
        costCents: 0,
        recommendedPriceCents: 0,
      );
      final oldItem = OrderItem(
        id: 'oi_old',
        recipeId: original.id,
        recipeTitle: original.title,
        qty: 1,
        weightGrams: 200,
        priceCents: 50000,
        costCents: 20000,
        recipeSnapshot: buildRecipeSnapshot(
          original,
          allRecipes: const [original],
          capturedAt: '2026-01-01T10:00:00',
        ),
      );

      const changed = Recipe(
        id: 'rec_edit',
        title: 'Торт',
        category: 'Десерты',
        version: 2,
        yieldGrams: 150,
        ingredients: [
          RecipeIngredientLine(
            itemId: 'inv_sugar',
            name: 'Сахар',
            qty: 500,
            unit: 'г',
            priceCents: 0,
            priceUnit: 'г',
          ),
        ],
        costCents: 0,
        recommendedPriceCents: 0,
      );

      // Unrelated edits (qty/price) keep the original frozen composition.
      final edited = oldItem.copyWith(qty: 2, priceCents: 99000);
      final newItem = OrderItem(
        id: 'oi_new',
        recipeId: changed.id,
        recipeTitle: changed.title,
        qty: 1,
        weightGrams: changed.yieldGrams,
        priceCents: 60000,
        costCents: 24000,
      );
      final prepared = ensureOrderItemSnapshots(
        items: [edited, newItem],
        recipes: const [changed],
        existingItemIds: const {'oi_old'},
        capturedAt: '2026-02-01T10:00:00',
      );

      final preserved = prepared[0];
      expect(preserved.qty, 2);
      expect(preserved.priceCents, 99000);
      expect(preserved.recipeSnapshot!.version, 1);
      expect(preserved.recipeSnapshot!.yieldGrams, 200);
      expect(preserved.recipeSnapshot!.ingredients.single.qty, 50);
      expect(preserved.recipeSnapshot!.capturedAt, '2026-01-01T10:00:00');

      final fresh = prepared[1];
      expect(fresh.recipeSnapshot!.version, 2);
      expect(fresh.recipeSnapshot!.yieldGrams, 150);
      expect(fresh.recipeSnapshot!.ingredients.single.qty, 500);

      await db.upsertOrder(
        Order(
          id: 'ord_edit',
          orderNumber: '№5',
          title: 'Торт',
          clientName: 'Клиент',
          items: prepared,
          priceCents: 99000,
          costCents: 20000,
          createdAt: '2026-01-01T10:00:00',
        ),
      );
      final reloaded = (await db.getOrders()).single.items;
      expect(reloaded[0].recipeSnapshot!.version, 1);
      expect(reloaded[1].recipeSnapshot!.version, 2);
    },
  );
}
