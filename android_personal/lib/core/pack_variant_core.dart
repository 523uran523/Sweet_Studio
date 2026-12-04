import '../data/models.dart';
import 'calculator_core.dart';
import 'units.dart';

/// The recipe's production cost for one complete batch. Packaging ingredients
/// remain part of the batch; the separate batch packaging charge is added only
/// by [recipeOrderCostCents] because a pack variant uses its own packaging.
int? recipeBatchProductionCostCents(Recipe recipe) {
  return reconstructRecipeCalculatorTotals(recipe)?.productionCostCents;
}

/// Resolves one linked packaging usage to a warehouse item and converts the
/// quantity into the item's stock unit. Returns `null` when the link is broken
/// or the units are incompatible; callers must fail closed in that case.
double? resolvePackagingQty(
  PackagingLink link,
  Map<String, InventoryItem> inventoryById,
) {
  final item = inventoryById[link.itemId];
  if (item == null) return null;
  final converted = convertQtyWithDensity(
    link.qty,
    link.unit,
    item.unit,
    densityGPerMl: item.density,
  );
  if (converted == null || !converted.isFinite || converted <= 0) return null;
  return converted;
}

int? resolvePackagingCostCents({
  required PackagingLink? link,
  required int manualCents,
  required Map<String, InventoryItem> inventoryById,
}) {
  if (manualCents < 0) return null;
  if (link == null) return manualCents;
  final item = inventoryById[link.itemId];
  if (item == null) return null;
  final qty = resolvePackagingQty(link, inventoryById);
  if (qty == null) return null;
  return (qty * item.avgCostCents).round();
}

/// Builds the immutable packaging line that is stored in an order item or
/// production run. Manual cost lines are kept for history but never deducted.
PackagingUsageSnapshot? buildPackagingUsageSnapshot({
  required PackagingLink? link,
  required int manualCents,
  required String label,
  required Map<String, InventoryItem> inventoryById,
}) {
  if (manualCents < 0) return null;
  if (link == null) {
    if (manualCents <= 0) return null;
    return PackagingUsageSnapshot(
      name: label,
      qty: 0,
      unit: '',
      manualCostCents: manualCents,
    );
  }
  final item = inventoryById[link.itemId];
  if (item == null) return null;
  final qty = resolvePackagingQty(link, inventoryById);
  if (qty == null) return null;
  return PackagingUsageSnapshot(
    itemId: item.id,
    name: item.name,
    qty: qty,
    unit: item.unit,
    unitCostCents: item.avgCostCents,
  );
}

/// Cost of a batch order that actually uses the recipe's batch packaging.
int? recipeOrderCostCents(
  Recipe recipe, {
  Map<String, InventoryItem> inventoryById = const {},
}) {
  final totals = reconstructRecipeCalculatorTotals(recipe);
  if (totals == null) return null;
  final packaging = resolvePackagingCostCents(
    link: recipe.packaging,
    manualCents: recipe.packagingCents,
    inventoryById: inventoryById,
  );
  if (packaging == null) return null;
  return totals.productionCostCents + packaging;
}

class PackVariantCalculation {
  const PackVariantCalculation({
    required this.unitWeightGrams,
    required this.batchFraction,
    required this.costCents,
    required this.packagingCostCents,
    required this.priceCents,
  });

  final double unitWeightGrams;
  final double batchFraction;
  final int costCents;
  final int packagingCostCents;
  final int? priceCents;
}

/// One package. Null means the recipe or variant cannot be calculated safely.
/// Explicit packaging ingredients are included in the batch production cost;
/// the variant's packaging is then added once per package.
PackVariantCalculation? calculatePackVariant({
  required Recipe recipe,
  required RecipePackVariant variant,
  required int batchProductionCostCents,
  int? packagingCostCents,
}) {
  final amount = variant.qtyOrGrams;
  final weight = recipe.yieldGrams;
  final packageCost = packagingCostCents ?? variant.packagingCents;
  if (!amount.isFinite ||
      amount <= 0 ||
      !weight.isFinite ||
      weight <= 0 ||
      batchProductionCostCents < 0 ||
      packageCost < 0 ||
      (variant.priceCents != null && variant.priceCents! < 0)) {
    return null;
  }
  final double fraction;
  final double unitWeight;
  if (variant.mode == 'grams') {
    fraction = amount / weight;
    unitWeight = amount;
  } else if (variant.mode == 'pieces' && recipe.yieldPortions > 0 &&
      amount == amount.truncateToDouble()) {
    fraction = amount / recipe.yieldPortions;
    unitWeight = weight * fraction;
  } else {
    return null;
  }
  final scaled = batchProductionCostCents * fraction;
  if (!fraction.isFinite ||
      fraction <= 0 ||
      !unitWeight.isFinite ||
      !scaled.isFinite ||
      scaled > 9000000000000000) {
    return null;
  }
  return PackVariantCalculation(
    unitWeightGrams: unitWeight,
    batchFraction: fraction,
    costCents: scaled.round() + packageCost,
    packagingCostCents: packageCost,
    priceCents: variant.priceCents,
  );
}
