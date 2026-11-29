import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/models.dart';

void main() {
  sqfliteFfiInit();

  test('preview shares recipe conversion and FEFO cost; posting rechecks stock', () async {
    final db = await AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi);
    addTearDown(db.close);
    await db.upsertInventoryItem(const InventoryItem(
      id: 'milk', name: 'Молоко', kind: InventoryKind.raw, unit: 'г',
      qtyOnHand: 0, avgCostCents: 0, density: 1,
    ));
    await db.addStockLotReceipt(itemId: 'milk', qty: 100, unit: 'г',
      totalCostCents: 100, expiresAt: '2026-01-01');
    await db.addStockLotReceipt(itemId: 'milk', qty: 100, unit: 'г',
      totalCostCents: 200, expiresAt: '2026-08-01');
    await db.addStockLotReceipt(itemId: 'milk', qty: 100, unit: 'г',
      totalCostCents: 300, expiresAt: '2026-09-01');
    await db.upsertRecipe(const Recipe(
      id: 'recipe', title: 'Крем', category: 'Крем', yieldGrams: 100,
      costCents: 0, recommendedPriceCents: 0,
      ingredients: [RecipeIngredientLine(itemId: 'milk', name: 'Молоко',
        qty: 150, unit: 'мл', priceCents: 0, priceUnit: 'мл')],
    ));
    final before = await db.getStockLots();
    final preview = await db.previewProductionRun(recipeId: 'recipe',
      plannedGrams: 100, todayIso: '2026-07-01');
    expect(preview.single.requiredQty, 150);
    expect(preview.single.availableQty, 200);
    expect(preview.single.expiredCount, 1);
    expect(preview.single.allocations.map((a) => a.qty), [100, 50]);
    expect(preview.single.costCents, 350);
    expect((await db.getStockLots()).map((l) => l.remainingQty),
      before.map((l) => l.remainingQty));
    final run = await db.completeProductionRun(recipeId: 'recipe',
      plannedGrams: 100, actualGrams: 100, todayIso: '2026-07-01');
    expect(run.totalCostCents, preview.single.costCents);
    final shortage = await db.previewProductionRun(recipeId: 'recipe',
      plannedGrams: 100, todayIso: '2026-07-01');
    expect(shortage.single.availableQty, 50);
    await expectLater(() => db.completeProductionRun(recipeId: 'recipe',
      plannedGrams: 100, actualGrams: 100, todayIso: '2026-07-01'),
      throwsA(isA<StateError>()));
  });
}
