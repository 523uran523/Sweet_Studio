import 'package:flutter_test/flutter_test.dart';
import 'package:sweet_studio_personal/core/pack_variant_core.dart';
import 'package:sweet_studio_personal/data/models.dart';
import 'package:sweet_studio_personal/features/recipes_calculator_screen.dart' show validateRecipePackVariant;

void main() {
  const recipe = Recipe(
    id: 'r',
    title: 'Торт',
    category: 'Торты',
    yieldGrams: 2000,
    yieldPortions: 10,
    costCents: 136300,
    recommendedPriceCents: 0,
    laborHours: 1,
    laborRateCents: 10000,
    overheadPercent: 10,
    packagingCents: 100000,
    ingredients: [
      RecipeIngredientLine(
        name: 'Сырьё',
        qty: 1000,
        unit: 'г',
        priceCents: 20000,
        priceUnit: 'за кг',
      ),
      RecipeIngredientLine(
        name: 'Упаковка партии',
        qty: 1,
        unit: 'шт',
        priceCents: 3000,
        priceUnit: 'за шт',
        isPackaging: true,
      ),
    ],
  );
  const grams = RecipePackVariant(
    id: 'g',
    label: 'Полкило',
    qtyOrGrams: 500,
    mode: 'grams',
    packagingCents: 1000,
    priceCents: 20000,
  );
  const pieces = RecipePackVariant(
    id: 'p',
    label: 'Четыре',
    qtyOrGrams: 4,
    mode: 'pieces',
    packagingCents: 2000,
  );

  test('batch production includes packaging ingredient but not separate batch packaging', () {
    expect(recipeBatchProductionCostCents(recipe), 36300);
  });
  test('grams and pieces scale production and add per-package packaging', () {
    final byWeight = calculatePackVariant(
      recipe: recipe,
      variant: grams,
      batchProductionCostCents: 36300,
    )!;
    expect(byWeight.batchFraction, 0.25);
    expect(byWeight.unitWeightGrams, 500);
    expect(byWeight.costCents, 10075);
    expect(byWeight.priceCents, 20000);
    final byPieces = calculatePackVariant(
      recipe: recipe,
      variant: pieces,
      batchProductionCostCents: 36300,
    )!;
    expect(byPieces.batchFraction, 0.4);
    expect(byPieces.unitWeightGrams, 800);
    expect(byPieces.costCents, 16520);
    expect(byPieces.priceCents, isNull);
  });
  test('linked packaging resolves through warehouse units and cost', () {
    const item = InventoryItem(
      id: 'box',
      name: 'Коробка',
      kind: InventoryKind.packaging,
      unit: 'г',
      qtyOnHand: 1000,
      avgCostCents: 10,
    );
    final inventoryById = {item.id: item};
    const link = PackagingLink(itemId: 'box', qty: 0.5, unit: 'кг');

    expect(resolvePackagingQty(link, inventoryById), 500);
    expect(
      resolvePackagingCostCents(
        link: link,
        manualCents: 999,
        inventoryById: inventoryById,
      ),
      5000,
    );
    final usage = buildPackagingUsageSnapshot(
      link: link,
      manualCents: 0,
      label: 'Коробка',
      inventoryById: inventoryById,
    );
    expect(usage, isNotNull);
    expect(usage!.itemId, 'box');
    expect(usage.qty, 500);
    expect(usage.unit, 'г');
    expect(usage.totalCostCents, 5000);

    expect(
      resolvePackagingCostCents(
        link: const PackagingLink(itemId: 'missing', qty: 1, unit: 'шт'),
        manualCents: 0,
        inventoryById: inventoryById,
      ),
      isNull,
    );
    expect(
      buildPackagingUsageSnapshot(
        link: null,
        manualCents: 700,
        label: 'Плёнка',
        inventoryById: inventoryById,
      )!.manualCostCents,
      700,
    );
  });

  test('invalid weights, counts, prices and unknown modes do not produce zero cost', () {
    const legacy = RecipePackVariant(id: 'legacy', label: 'legacy', qtyOrGrams: 1.5, mode: 'pieces');
    expect(validateRecipePackVariant(legacy), isNotNull);
    expect(validateRecipePackVariant(legacy, allowLegacyFractionalPieces: true), isNull);
    expect(calculatePackVariant(recipe: recipe, variant: const RecipePackVariant(id: 'x', label: 'x', qtyOrGrams: 1.5, mode: 'pieces'), batchProductionCostCents: 36300), isNull);
    expect(
      recipeBatchProductionCostCents(recipe.copyWith(costCents: 136301)),
      isNull,
    );
    expect(
      recipeBatchProductionCostCents(
        recipe.copyWith(ingredients: [], costCents: 999999),
      ),
      isNull,
    );
    expect(
      calculatePackVariant(
        recipe: recipe.copyWith(yieldGrams: 0),
        variant: grams,
        batchProductionCostCents: 36300,
      ),
      isNull,
    );
    expect(
      calculatePackVariant(
        recipe: recipe.copyWith(yieldPortions: 0),
        variant: pieces,
        batchProductionCostCents: 36300,
      ),
      isNull,
    );
    expect(
      calculatePackVariant(
        recipe: recipe,
        variant: const RecipePackVariant(
          id: 'x',
          label: 'x',
          qtyOrGrams: double.infinity,
          mode: 'grams',
        ),
        batchProductionCostCents: 36300,
      ),
      isNull,
    );
    expect(
      calculatePackVariant(
        recipe: recipe,
        variant: const RecipePackVariant(
          id: 'x',
          label: 'x',
          qtyOrGrams: 1,
          mode: 'unknown',
        ),
        batchProductionCostCents: 36300,
      ),
      isNull,
    );
    expect(
      calculatePackVariant(
        recipe: recipe,
        variant: const RecipePackVariant(
          id: 'x',
          label: 'x',
          qtyOrGrams: 1,
          mode: 'grams',
          priceCents: -1,
        ),
        batchProductionCostCents: 36300,
      ),
      isNull,
    );
    expect(
      calculatePackVariant(
        recipe: recipe,
        variant: grams,
        batchProductionCostCents: -1,
      ),
      isNull,
    );
  });
}
