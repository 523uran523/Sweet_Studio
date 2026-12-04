enum AppThemeKind { berryCream, vanillaPistachio, porcelain, darkChocolate }

enum InventoryKind { raw, semi, finished, packaging }

enum StockLotStatus { active, quarantine, expired, depleted }

enum MovementKind {
  receipt,
  issue,
  adjustment,
  productionIn,
  productionOut,
  sale,
}

enum PurchaseStatus { planned, ordered, received, cancelled }

enum ProductionStatus { planned, completed, reversed }

enum OrderStatus {
  lead,
  negotiation,
  confirmed,
  inProgress,
  ready,
  delivered,
  closed,
  cancelled,
}

enum WorkItemType {
  order,
  production,
  task,
  purchase,
  finance,
  quality,
  promo,
}

enum WorkPriority { low, normal, high }

enum WorkStage { queue, inProgress, done }

enum WorkRecurrence { none, daily, weekly, biweekly, monthly }

enum AccountKind { cash, card, bank }

enum TransactionKind { income, expense, transfer, reversal }

class StudioProfile {
  const StudioProfile({
    this.studioName = 'Моя кондитерская',
    this.slogan = 'Авторские десерты на заказ',
    this.currencySymbol = '₽',
    this.themeIndex = 0,
    this.hiddenModules = const [],
    this.isDemoMode = false,
    this.onboardingCompleted = false,
    this.lastBackupAt,
    this.notifyOrders = true,
    this.notifyTasks = true,
    this.notifyStock = true,
    this.notifyExpiry = true,
    this.localNotificationsEnabled = false,
  });

  final String studioName;
  final String slogan;
  final String currencySymbol;
  final int themeIndex;
  final List<String> hiddenModules;
  final bool isDemoMode;
  final bool onboardingCompleted;
  final String? lastBackupAt;
  final bool notifyOrders;
  final bool notifyTasks;
  final bool notifyStock;
  final bool notifyExpiry;
  final bool localNotificationsEnabled;

  StudioProfile copyWith({
    String? studioName,
    String? slogan,
    String? currencySymbol,
    int? themeIndex,
    List<String>? hiddenModules,
    bool? isDemoMode,
    bool? onboardingCompleted,
    String? lastBackupAt,
    bool? notifyOrders,
    bool? notifyTasks,
    bool? notifyStock,
    bool? notifyExpiry,
    bool? localNotificationsEnabled,
  }) {
    return StudioProfile(
      studioName: studioName ?? this.studioName,
      slogan: slogan ?? this.slogan,
      currencySymbol: currencySymbol ?? this.currencySymbol,
      themeIndex: themeIndex ?? this.themeIndex,
      hiddenModules: hiddenModules ?? this.hiddenModules,
      isDemoMode: isDemoMode ?? this.isDemoMode,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      lastBackupAt: lastBackupAt ?? this.lastBackupAt,
      notifyOrders: notifyOrders ?? this.notifyOrders,
      notifyTasks: notifyTasks ?? this.notifyTasks,
      notifyStock: notifyStock ?? this.notifyStock,
      notifyExpiry: notifyExpiry ?? this.notifyExpiry,
      localNotificationsEnabled:
          localNotificationsEnabled ?? this.localNotificationsEnabled,
    );
  }
}

class RecipeIngredientLine {
  const RecipeIngredientLine({
    this.itemId,
    this.subRecipeId,
    required this.name,
    required this.qty,
    required this.unit,
    this.lossPercent = 0,
    required this.priceCents,
    required this.priceUnit,
    this.isPackaging = false,
  });

  final String? itemId;
  final String? subRecipeId;
  final String name;
  final double qty;
  final String unit;
  final double lossPercent;
  final int priceCents;
  final String priceUnit;
  final bool isPackaging;

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'subRecipeId': subRecipeId,
        'name': name,
        'qty': qty,
        'unit': unit,
        'lossPercent': lossPercent,
        'priceCents': priceCents,
        'priceUnit': priceUnit,
        'isPackaging': isPackaging,
      };

  factory RecipeIngredientLine.fromJson(Map<String, dynamic> json) =>
      RecipeIngredientLine(
        itemId: json['itemId'] as String?,
        subRecipeId: json['subRecipeId'] as String?,
        name: (json['name'] ?? '') as String,
        qty: ((json['qty'] ?? 0) as num).toDouble(),
        unit: (json['unit'] ?? 'г') as String,
        lossPercent: ((json['lossPercent'] ?? 0) as num).toDouble(),
        priceCents: ((json['priceCents'] ?? 0) as num).round(),
        priceUnit: (json['priceUnit'] ?? 'за кг') as String,
        isPackaging: json['isPackaging'] == true,
      );
}

/// Link between a recipe (or one pack variant) and a real warehouse item.
///
/// [qty] is expressed in [unit] and is stored per recipe batch for
/// [Recipe.packaging], or per sold package for [RecipePackVariant.packaging].
/// Units are validated against the warehouse item with the normal unit and
/// density conversion rules.
class PackagingLink {
  const PackagingLink({
    required this.itemId,
    required this.qty,
    required this.unit,
  });

  final String itemId;
  final double qty;
  final String unit;

  bool get isValid =>
      itemId.trim().isNotEmpty &&
      qty.isFinite &&
      qty > 0 &&
      unit.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'qty': qty,
        'unit': unit,
      };

  factory PackagingLink.fromJson(Map<String, dynamic> json) => PackagingLink(
        itemId: (json['itemId'] ?? '') as String,
        qty: ((json['qty'] ?? 0) as num).toDouble(),
        unit: (json['unit'] ?? '') as String,
      );
}

/// Immutable packaging usage stored in an order item or production run.
///
/// A linked line is deducted from the warehouse exactly once. A manual line
/// (no [itemId]) only carries historical cost and never affects stock.
class PackagingUsageSnapshot {
  const PackagingUsageSnapshot({
    this.itemId,
    required this.name,
    required this.qty,
    required this.unit,
    this.unitCostCents = 0,
    this.manualCostCents = 0,
  });

  final String? itemId;
  final String name;
  final double qty;
  final String unit;
  final int unitCostCents;
  final int manualCostCents;

  bool get isLinked => itemId != null && itemId!.trim().isNotEmpty;

  int get totalCostCents =>
      isLinked ? (qty * unitCostCents).round() : manualCostCents;

  Map<String, dynamic> toJson() => {
        if (itemId != null) 'itemId': itemId,
        'name': name,
        'qty': qty,
        'unit': unit,
        'unitCostCents': unitCostCents,
        'manualCostCents': manualCostCents,
      };

  factory PackagingUsageSnapshot.fromJson(Map<String, dynamic> json) {
    final rawItemId = json['itemId'];
    if (rawItemId != null && rawItemId is! String) {
      throw const FormatException('У упаковки некорректный идентификатор склада.');
    }
    final itemId = rawItemId as String?;
    final name = json['name'];
    final unit = json['unit'];
    final qty = json['qty'];
    final unitCost = json['unitCostCents'];
    final manualCost = json['manualCostCents'];
    if (name is! String || unit is! String || qty is! num) {
      throw const FormatException('В упаковке отсутствуют обязательные поля.');
    }
    if (unitCost != null && unitCost is! num ||
        manualCost != null && manualCost is! num) {
      throw const FormatException('В упаковке некорректная стоимость.');
    }
    final quantity = qty.toDouble();
    final unitCostCents = (unitCost as num?)?.round() ?? 0;
    final manualCostCents = (manualCost as num?)?.round() ?? 0;
    final linked = itemId != null && itemId.trim().isNotEmpty;
    if (!quantity.isFinite ||
        quantity < 0 ||
        (linked && quantity <= 0) ||
        (linked && unit.trim().isEmpty) ||
        unitCostCents < 0 ||
        manualCostCents < 0) {
      throw const FormatException('В упаковке некорректное количество или цена.');
    }
    return PackagingUsageSnapshot(
      itemId: itemId,
      name: name,
      qty: quantity,
      unit: unit,
      unitCostCents: unitCostCents,
      manualCostCents: manualCostCents,
    );
  }
}

/// Full calculator state captured when a recipe calculation is saved.
///
/// The snapshot is what makes manual materials, labor, packaging, pricing
/// mode, commission, defect reserve and other costs survive a restart. It is
/// deliberately self-contained instead of being re-derived from the current
/// ingredient list: [materialsFingerprint] is compared with the live recipe to
/// detect that the composition changed after the calculation was saved.
class CalculatorSnapshot {
  const CalculatorSnapshot({
    this.version = 1,
    required this.materialsCents,
    required this.laborHours,
    required this.laborRateCents,
    this.pieceworkCents = 0,
    this.otherCents = 0,
    this.overheadPercent = 0,
    this.overheadFixedCents = 0,
    this.marginPercent = 0,
    this.pricingMode = 'markup',
    this.targetMarginPercent = 30,
    this.fixedPriceCents = 0,
    this.packagingCents = 0,
    this.shippingCents = 0,
    this.storageCents = 0,
    this.returnShippingCents = 0,
    this.buyoutPercent = 100,
    this.commissionPercent = 0,
    this.advertisingPercent = 0,
    this.acquiringPercent = 0,
    this.finishedDefectPercent = 0,
    required this.productionCostCents,
    required this.costCents,
    required this.priceCents,
    required this.materialsFingerprint,
    this.capturedAt = '',
  });

  final int version;
  final int materialsCents;
  final double laborHours;
  final int laborRateCents;
  final int pieceworkCents;
  final int otherCents;
  final double overheadPercent;
  final int overheadFixedCents;
  final double marginPercent;
  final String pricingMode;
  final double targetMarginPercent;
  final int fixedPriceCents;
  final int packagingCents;
  final int shippingCents;
  final int storageCents;
  final int returnShippingCents;
  final double buyoutPercent;
  final double commissionPercent;
  final double advertisingPercent;
  final double acquiringPercent;
  final double finishedDefectPercent;
  final int productionCostCents;
  final int costCents;
  final int priceCents;
  final String materialsFingerprint;
  final String capturedAt;

  Map<String, dynamic> toJson() => {
        'version': version,
        'materialsCents': materialsCents,
        'laborHours': laborHours,
        'laborRateCents': laborRateCents,
        'pieceworkCents': pieceworkCents,
        'otherCents': otherCents,
        'overheadPercent': overheadPercent,
        'overheadFixedCents': overheadFixedCents,
        'marginPercent': marginPercent,
        'pricingMode': pricingMode,
        'targetMarginPercent': targetMarginPercent,
        'fixedPriceCents': fixedPriceCents,
        'packagingCents': packagingCents,
        'shippingCents': shippingCents,
        'storageCents': storageCents,
        'returnShippingCents': returnShippingCents,
        'buyoutPercent': buyoutPercent,
        'commissionPercent': commissionPercent,
        'advertisingPercent': advertisingPercent,
        'acquiringPercent': acquiringPercent,
        'finishedDefectPercent': finishedDefectPercent,
        'productionCostCents': productionCostCents,
        'costCents': costCents,
        'priceCents': priceCents,
        'materialsFingerprint': materialsFingerprint,
        'capturedAt': capturedAt,
      };

  factory CalculatorSnapshot.fromJson(Map<String, dynamic> json) {
    final fingerprint = json['materialsFingerprint'];
    if (fingerprint is! String || fingerprint.isEmpty) {
      throw const FormatException(
        'calculatorSnapshot: materialsFingerprint отсутствует.',
      );
    }
    num requiredNum(String key) {
      final value = json[key];
      if (value is! num || !value.isFinite) {
        throw FormatException('calculatorSnapshot: $key должен быть числом.');
      }
      return value;
    }

    return CalculatorSnapshot(
      version: (json['version'] as num?)?.toInt() ?? 1,
      materialsCents: requiredNum('materialsCents').round(),
      laborHours: requiredNum('laborHours').toDouble(),
      laborRateCents: requiredNum('laborRateCents').round(),
      pieceworkCents: (json['pieceworkCents'] as num?)?.round() ?? 0,
      otherCents: (json['otherCents'] as num?)?.round() ?? 0,
      overheadPercent: (json['overheadPercent'] as num?)?.toDouble() ?? 0,
      overheadFixedCents: (json['overheadFixedCents'] as num?)?.round() ?? 0,
      marginPercent: (json['marginPercent'] as num?)?.toDouble() ?? 0,
      pricingMode: (json['pricingMode'] as String?) ?? 'markup',
      targetMarginPercent:
          (json['targetMarginPercent'] as num?)?.toDouble() ?? 30,
      fixedPriceCents: (json['fixedPriceCents'] as num?)?.round() ?? 0,
      packagingCents: (json['packagingCents'] as num?)?.round() ?? 0,
      shippingCents: (json['shippingCents'] as num?)?.round() ?? 0,
      storageCents: (json['storageCents'] as num?)?.round() ?? 0,
      returnShippingCents:
          (json['returnShippingCents'] as num?)?.round() ?? 0,
      buyoutPercent: (json['buyoutPercent'] as num?)?.toDouble() ?? 100,
      commissionPercent:
          (json['commissionPercent'] as num?)?.toDouble() ?? 0,
      advertisingPercent:
          (json['advertisingPercent'] as num?)?.toDouble() ?? 0,
      acquiringPercent: (json['acquiringPercent'] as num?)?.toDouble() ?? 0,
      finishedDefectPercent:
          (json['finishedDefectPercent'] as num?)?.toDouble() ?? 0,
      productionCostCents: requiredNum('productionCostCents').round(),
      costCents: requiredNum('costCents').round(),
      priceCents: requiredNum('priceCents').round(),
      materialsFingerprint: fingerprint,
      capturedAt: (json['capturedAt'] as String?) ?? '',
    );
  }
}

class RecipePackVariant {
  const RecipePackVariant({
    required this.id,
    required this.label,
    required this.qtyOrGrams,
    required this.mode,
    this.packagingCents = 0,
    this.priceCents,
    this.packaging,
  });

  final String id;
  final String label;
  final double qtyOrGrams;
  final String mode; // 'grams' | 'pieces'
  final int packagingCents;
  final int? priceCents;

  /// Optional warehouse item used for one package. When present, its cost and
  /// stock deduction are authoritative; [packagingCents] is only a legacy or
  /// manual fallback.
  final PackagingLink? packaging;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'qtyOrGrams': qtyOrGrams,
        'mode': mode,
        'packagingCents': packagingCents,
        'priceCents': priceCents,
        if (packaging != null) 'packaging': packaging!.toJson(),
      };

  factory RecipePackVariant.fromJson(Map<String, dynamic> json) {
    PackagingLink? packaging;
    final rawPackaging = json['packaging'];
    if (rawPackaging != null) {
      if (rawPackaging is! Map) {
        throw const FormatException(
          'Некорректная привязка упаковки варианта фасовки.',
        );
      }
      packaging =
          PackagingLink.fromJson(Map<String, dynamic>.from(rawPackaging));
    }
    return RecipePackVariant(
      id: (json['id'] ?? '') as String,
      label: (json['label'] ?? '') as String,
      qtyOrGrams: ((json['qtyOrGrams'] ?? 0) as num).toDouble(),
      mode: (json['mode'] ?? 'grams') as String,
      packagingCents: ((json['packagingCents'] ?? 0) as num).round(),
      priceCents: json['priceCents'] != null
          ? (json['priceCents'] as num).round()
          : null,
      packaging: packaging,
    );
  }
}

class Recipe {
  const Recipe({
    required this.id,
    required this.title,
    required this.category,
    this.version = 1,
    this.status = 'approved',
    required this.yieldGrams,
    this.grossGrams,
    this.yieldPortions = 1,
    this.formSize,
    this.photoPath,
    this.ingredients = const [],
    this.packVariants = const [],
    this.steps = const [],
    this.allergens = const [],
    this.laborHours = 1.5,
    this.laborRateCents = 55000,
    this.packagingCents = 0,
    this.packaging,
    this.overheadPercent = 10,
    this.marginPercent = 45,
    required this.costCents,
    required this.recommendedPriceCents,
    this.calculator,
    this.calculatorError,
    this.calculatorRaw,
    this.shelfLifeHours = 72,
    this.storageCondition,
    this.favorite = false,
    this.updatedAt = '',
  });

  final String id;
  final String title;
  final String category;
  final int version;
  final String status;
  final double yieldGrams;
  final double? grossGrams;
  final int yieldPortions;
  final String? formSize;
  final String? photoPath; // relative filename in media/
  final List<RecipeIngredientLine> ingredients;
  final List<RecipePackVariant> packVariants;
  final List<String> steps;
  final List<String> allergens;
  final double laborHours;
  final int laborRateCents;
  final int packagingCents;

  /// Optional warehouse packaging used once per production batch.
  final PackagingLink? packaging;
  final double overheadPercent;
  final double marginPercent;
  final int costCents;
  final int recommendedPriceCents;

  /// Full calculator state, when the calculation was saved by this version.
  final CalculatorSnapshot? calculator;

  /// Non-null when a persisted calculator snapshot exists but cannot be parsed.
  /// Such a recipe must not be treated as a verified legacy calculation.
  final String? calculatorError;
  final Object? calculatorRaw;
  final int shelfLifeHours;
  final String? storageCondition;
  final bool favorite;
  final String updatedAt;

  Recipe copyWith({
    String? title,
    String? category,
    int? version,
    String? status,
    double? yieldGrams,
    double? grossGrams,
    int? yieldPortions,
    String? formSize,
    String? photoPath,
    bool clearPhoto = false,
    List<RecipeIngredientLine>? ingredients,
    List<RecipePackVariant>? packVariants,
    List<String>? steps,
    List<String>? allergens,
    double? laborHours,
    int? laborRateCents,
    int? packagingCents,
    PackagingLink? packaging,
    bool clearPackaging = false,
    double? overheadPercent,
    double? marginPercent,
    int? costCents,
    int? recommendedPriceCents,
    CalculatorSnapshot? calculator,
    bool clearCalculator = false,
    String? calculatorError,
    Object? calculatorRaw,
    int? shelfLifeHours,
    String? storageCondition,
    bool? favorite,
    String? updatedAt,
  }) {
    final nextCalculator =
        clearCalculator ? null : (calculator ?? this.calculator);
    final nextCalculatorError = clearCalculator
        ? null
        : (nextCalculator != null
            ? null
            : (calculatorError ?? this.calculatorError));
    return Recipe(
      id: id,
      title: title ?? this.title,
      category: category ?? this.category,
      version: version ?? this.version,
      status: status ?? this.status,
      yieldGrams: yieldGrams ?? this.yieldGrams,
      grossGrams: grossGrams ?? this.grossGrams,
      yieldPortions: yieldPortions ?? this.yieldPortions,
      formSize: formSize ?? this.formSize,
      photoPath: clearPhoto ? null : (photoPath ?? this.photoPath),
      ingredients: ingredients ?? this.ingredients,
      packVariants: packVariants ?? this.packVariants,
      steps: steps ?? this.steps,
      allergens: allergens ?? this.allergens,
      laborHours: laborHours ?? this.laborHours,
      laborRateCents: laborRateCents ?? this.laborRateCents,
      packagingCents: packagingCents ?? this.packagingCents,
      packaging: clearPackaging ? null : (packaging ?? this.packaging),
      overheadPercent: overheadPercent ?? this.overheadPercent,
      marginPercent: marginPercent ?? this.marginPercent,
      costCents: costCents ?? this.costCents,
      recommendedPriceCents:
          recommendedPriceCents ?? this.recommendedPriceCents,
      calculator: nextCalculator,
      calculatorError: nextCalculatorError,
      calculatorRaw: nextCalculatorError != null
          ? (calculatorRaw ?? this.calculatorRaw)
          : null,
      shelfLifeHours: shelfLifeHours ?? this.shelfLifeHours,
      storageCondition: storageCondition ?? this.storageCondition,
      favorite: favorite ?? this.favorite,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Immutable composition of a recipe at the moment an order item was created.
///
/// The snapshot is deliberately separate from [Recipe]: recipes can be edited
/// or deleted later, while this structure keeps the version, yield, ingredient
/// lines and recursively referenced sub-recipes needed for an offline FEFO
/// deduction.
///
/// An order item without a snapshot is a legacy item (the live recipe is the
/// fallback). An item with an *empty* snapshot is a real, frozen composition
/// that happens to have no ingredients. Those two cases must never be merged.
class RecipeSnapshot {
  const RecipeSnapshot({
    required this.recipeId,
    required this.version,
    required this.title,
    required this.category,
    required this.yieldGrams,
    this.yieldPortions = 1,
    this.ingredients = const [],
    this.nestedRecipes = const {},
    this.packaging,
    this.packagingCents = 0,
    this.capturedAt = '',
  });

  final String recipeId;
  final int version;
  final String title;
  final String category;
  final double yieldGrams;
  final int yieldPortions;
  final List<RecipeIngredientLine> ingredients;

  /// Batch packaging link captured with the composition. A null link with
  /// [packagingCents] > 0 is a legacy manual cost and never affects stock.
  final PackagingLink? packaging;
  final int packagingCents;

  /// Sub-recipe snapshots keyed by recipe id. Nested snapshots are complete
  /// trees, so a changed or deleted sub-recipe cannot affect this order.
  final Map<String, RecipeSnapshot> nestedRecipes;
  final String capturedAt;

  Map<String, dynamic> toJson() => {
        'recipeId': recipeId,
        'version': version,
        'title': title,
        'category': category,
        'yieldGrams': yieldGrams,
        'yieldPortions': yieldPortions,
        'ingredients': ingredients.map((e) => e.toJson()).toList(),
        'nestedRecipes':
            nestedRecipes.map((key, value) => MapEntry(key, value.toJson())),
        if (packaging != null) 'packaging': packaging!.toJson(),
        'packagingCents': packagingCents,
        'capturedAt': capturedAt,
      };

  factory RecipeSnapshot.fromJson(Map<String, dynamic> json) {
    // Validate required fields exist and have correct types.
    // Fail closed on corrupted/malformed JSON — never produce a "valid empty"
    // snapshot that could be misinterpreted as a legitimate frozen composition.
    final recipeId = json['recipeId'];
    if (recipeId == null || recipeId is! String) {
      throw FormatException('recipeSnapshot: recipeId must be a non-empty string.');
    }
    final version = json['version'];
    if (version == null || version is! num) {
      throw FormatException('recipeSnapshot: version must be an integer.');
    }
    final title = json['title'];
    if (title == null || title is! String) {
      throw FormatException('recipeSnapshot: title must be a non-empty string.');
    }
    final category = json['category'];
    if (category == null || category is! String) {
      throw FormatException('recipeSnapshot: category must be a non-empty string.');
    }
    final yieldGrams = json['yieldGrams'];
    if (yieldGrams == null || yieldGrams is! num) {
      throw FormatException('recipeSnapshot: yieldGrams must be a number.');
    }
    final yieldPortions = json['yieldPortions'];
    if (yieldPortions == null || yieldPortions is! num) {
      throw FormatException('recipeSnapshot: yieldPortions must be an integer.');
    }

    final ingredientsRaw = json['ingredients'];
    final ingredients = ingredientsRaw is List
        ? ingredientsRaw
            .map((e) {
                if (e is! Map) {
                  throw const FormatException(
                    'recipeSnapshot.ingredients: each element must be an object.',
                  );
                }
                if (e['name'] is! String || e['qty'] is! num ||
                    e['unit'] is! String || e['lossPercent'] is! num ||
                    e['priceCents'] is! num || e['priceUnit'] is! String ||
                    e['isPackaging'] is! bool) {
                  throw const FormatException('Некорректный ингредиент в снимке состава.');
                }
                return RecipeIngredientLine.fromJson(
                  Map<String, dynamic>.from(e),
                );
              })
            .toList()
        : throw FormatException(
            'recipeSnapshot: ingredients must be an array. '
            'A malformed snapshot cannot be interpreted as a legacy or empty valid snapshot.',
          );

    final nestedRaw = json['nestedRecipes'];
    final nested = <String, RecipeSnapshot>{};
    if (nestedRaw is Map) {
      nestedRaw.forEach((key, value) {
        if (value is! Map) {
          throw FormatException(
            'recipeSnapshot.nestedRecipes: each value must be an object. '
            'Malformed snapshot — fail closed.',
          );
        }
        try {
          nested[key.toString()] =
              RecipeSnapshot.fromJson(Map<String, dynamic>.from(value));
        } on FormatException {
          // Re-throw with context about the nested recipe key.
          rethrow;
        }
      });
    } else {
      throw const FormatException('Отсутствует список вложенных рецептов в снимке.');
    }

    final capturedAt = json['capturedAt'];
    if (capturedAt == null || capturedAt is! String) {
      throw FormatException('recipeSnapshot: capturedAt must be a string.');
    }

    PackagingLink? packaging;
    final packagingRaw = json['packaging'];
    if (packagingRaw != null) {
      if (packagingRaw is! Map) {
        throw const FormatException(
          'recipeSnapshot.packaging должен быть объектом.',
        );
      }
      packaging =
          PackagingLink.fromJson(Map<String, dynamic>.from(packagingRaw));
    }

    return RecipeSnapshot(
      recipeId: recipeId,
      version: version.toInt(),
      title: title,
      category: category,
      yieldGrams: yieldGrams.toDouble(),
      yieldPortions: yieldPortions.toInt(),
      ingredients: ingredients,
      nestedRecipes: Map.unmodifiable(nested),
      packaging: packaging,
      packagingCents: ((json['packagingCents'] ?? 0) as num).round(),
      capturedAt: capturedAt,
    );
  }

  /// Converts the frozen data back into a [Recipe] only for the in-memory FEFO
  /// walker. This object is never persisted back as a live recipe.
  Recipe toRecipe() => Recipe(
        id: recipeId,
        title: title,
        category: category,
        version: version,
        yieldGrams: yieldGrams,
        yieldPortions: yieldPortions,
        ingredients: ingredients,
        packaging: packaging,
        packagingCents: packagingCents,
        costCents: 0,
        recommendedPriceCents: 0,
        updatedAt: capturedAt,
      );
}

class InventoryItem {
  const InventoryItem({
    required this.id,
    required this.name,
    required this.kind,
    this.category,
    required this.unit,
    required this.qtyOnHand,
    this.minQty = 0,
    required this.avgCostCents,
    this.density,
  });

  final String id;
  final String name;
  final InventoryKind kind;
  final String? category;
  final String unit;
  final double qtyOnHand;
  final double minQty;
  final int avgCostCents;
  final double? density;
}

class StockLot {
  const StockLot({
    required this.id,
    required this.itemId,
    required this.itemName,
    required this.lotCode,
    required this.unit,
    required this.initialQty,
    required this.remainingQty,
    required this.unitCostCents,
    this.expiresAt,
    this.status = StockLotStatus.active,
    this.createdAt = '',
  });

  final String id;
  final String itemId;
  final String itemName;
  final String lotCode;
  final String unit;
  final double initialQty;
  final double remainingQty;
  final int unitCostCents;
  final String? expiresAt;
  final StockLotStatus status;
  final String createdAt;
}

class StockMovement {
  const StockMovement({
    required this.id,
    required this.kind,
    required this.itemId,
    required this.itemName,
    this.lotId,
    required this.qty,
    required this.unit,
    required this.totalCents,
    this.reason,
    required this.occurredAt,
  });

  final String id;
  final MovementKind kind;
  final String itemId;
  final String itemName;
  final String? lotId;
  final double qty;
  final String unit;
  final int totalCents;
  final String? reason;
  final String occurredAt;
}

class Supplier {
  const Supplier({
    required this.id,
    required this.name,
    this.contactName,
    this.phone,
    this.category,
    this.debtCents = 0,
  });

  final String id;
  final String name;
  final String? contactName;
  final String? phone;
  final String? category;
  final int debtCents;
}

class Purchase {
  const Purchase({
    required this.id,
    this.supplierId,
    required this.supplierName,
    this.itemId,
    required this.itemName,
    required this.qty,
    required this.unit,
    required this.priceCents,
    this.deliveryCents = 0,
    this.expectedDate,
    this.expiresAt,
    this.status = PurchaseStatus.ordered,
  });

  final String id;
  final String? supplierId;
  final String supplierName;
  final String? itemId;
  final String itemName;
  final double qty;
  final String unit;
  final int priceCents;
  final int deliveryCents;
  final String? expectedDate;
  final String? expiresAt;
  final PurchaseStatus status;
}

class ProductionRun {
  const ProductionRun({
    required this.id,
    this.recipeId,
    required this.recipeTitle,
    required this.plannedGrams,
    this.actualGrams = 0,
    this.totalCostCents = 0,
    this.outputLotId,
    this.outputItemId,
    this.outputQty = 0,
    this.outputUnit,
    this.packagingLines = const [],
    this.recipeSnapshot,
    this.recipeSnapshotError,
    this.status = ProductionStatus.completed,
    required this.createdAt,
  });

  final String id;
  final String? recipeId;
  final String recipeTitle;
  final double plannedGrams;
  final double actualGrams;
  final int totalCostCents;
  final String? outputLotId;
  final String? outputItemId;
  final double outputQty;
  final String? outputUnit;

  /// Packaging actually deducted by this run. Kept on the run so a later
  /// recipe edit cannot change what a reversal has to restore.
  final List<PackagingUsageSnapshot> packagingLines;
  final RecipeSnapshot? recipeSnapshot;
  final String? recipeSnapshotError;
  final ProductionStatus status;
  final String createdAt;
}

class Client {
  const Client({
    required this.id,
    required this.name,
    this.phone,
    this.address,
    this.preferences,
    this.allergens,
    this.depositCents = 0,
    this.favorite = false,
  });

  final String id;
  final String name;
  final String? phone;
  final String? address;
  final String? preferences;
  final String? allergens;
  final int depositCents;
  final bool favorite;
}

class OrderItem {
  const OrderItem({
    required this.id,
    required this.recipeId,
    required this.recipeTitle,
    required this.qty,
    required this.weightGrams,
    required this.priceCents,
    required this.costCents,
    this.packVariantId,
    this.packVariantLabel,
    this.packVariantMode,
    this.packVariantQuantity,
    this.packagingLines = const [],
    this.packagingLinesError,
    this.packagingLinesRaw,
    this.calculatorSnapshot,
    this.recipeSnapshot,
    this.recipeSnapshotError,
    this.recipeSnapshotRaw,
  });

  final String id;
  final String recipeId;
  final String recipeTitle;
  final int qty;
  final double weightGrams;
  final int priceCents; // unit price cents
  final int costCents; // unit cost cents
  /// The selected pack is recorded at selection time; never resolved from a
  /// later version of the recipe to reconstruct a historical order.
  final String? packVariantId;
  final String? packVariantLabel;
  final String? packVariantMode;
  final double? packVariantQuantity;

  /// Packaging actually used by one unit of this order item. Linked lines are
  /// deducted FEFO with the rest of the order; manual lines only carry cost.
  final List<PackagingUsageSnapshot> packagingLines;

  /// Non-null when persisted packaging data existed but could not be parsed.
  /// The order must remain readable, but stock deduction fails closed instead
  /// of silently dropping packaging that the customer paid for.
  final String? packagingLinesError;
  final Object? packagingLinesRaw;

  bool get hasCorruptPackagingLines => packagingLinesError != null;

  /// Calculator state captured with the item, so later recipe edits cannot
  /// rewrite the historical cost basis.
  final CalculatorSnapshot? calculatorSnapshot;

  int get packagingCostCents =>
      packagingLines.fold<int>(0, (sum, line) => sum + line.totalCostCents);

  /// Immutable recipe composition frozen when the item was created.
  ///
  /// `null` means this is a legacy item without a historical composition. It
  /// must fall back to the live recipe. A non-null snapshot with empty
  /// ingredients means the recipe genuinely had an empty composition and the
  /// item must not silently fall back to a later live recipe.
  final RecipeSnapshot? recipeSnapshot;

  /// Non-null when the persisted `recipeSnapshot` field existed but could not
  /// be parsed as a valid composition. Such an item must never be treated as
  /// legacy or as an empty valid snapshot; deduction fails closed with this
  /// message instead of using the live recipe.
  final String? recipeSnapshotError;
  final Object? recipeSnapshotRaw;

  bool get hasRecipeSnapshot => recipeSnapshot != null;
  bool get hasCorruptRecipeSnapshot => recipeSnapshotError != null;
  int? get recipeVersion => recipeSnapshot?.version;
  double? get recipeYieldGrams => recipeSnapshot?.yieldGrams;

  OrderItem copyWith({
    String? id,
    String? recipeId,
    String? recipeTitle,
    int? qty,
    double? weightGrams,
    int? priceCents,
    int? costCents,
    String? packVariantId,
    String? packVariantLabel,
    String? packVariantMode,
    double? packVariantQuantity,
    bool clearPackVariant = false,
    List<PackagingUsageSnapshot>? packagingLines,
    String? packagingLinesError,
    bool clearPackagingLinesError = false,
    CalculatorSnapshot? calculatorSnapshot,
    bool clearCalculatorSnapshot = false,
    RecipeSnapshot? recipeSnapshot,
    String? recipeSnapshotError,
    bool clearRecipeSnapshot = false,
  }) {
    final nextSnapshot =
        clearRecipeSnapshot ? null : (recipeSnapshot ?? this.recipeSnapshot);
    final nextError = clearRecipeSnapshot
        ? null
        : (nextSnapshot != null
            ? null
            : (recipeSnapshotError ?? this.recipeSnapshotError));
    final nextPackagingLines = clearPackVariant
        ? const <PackagingUsageSnapshot>[]
        : (packagingLines ?? this.packagingLines);
    final nextPackagingError = clearPackVariant || clearPackagingLinesError
        ? null
        : (packagingLines != null
            ? null
            : (packagingLinesError ?? this.packagingLinesError));
    return OrderItem(
      id: id ?? this.id,
      recipeId: recipeId ?? this.recipeId,
      recipeTitle: recipeTitle ?? this.recipeTitle,
      qty: qty ?? this.qty,
      weightGrams: weightGrams ?? this.weightGrams,
      priceCents: priceCents ?? this.priceCents,
      costCents: costCents ?? this.costCents,
      packVariantId: clearPackVariant ? null : (packVariantId ?? this.packVariantId),
      packVariantLabel: clearPackVariant ? null : (packVariantLabel ?? this.packVariantLabel),
      packVariantMode: clearPackVariant ? null : (packVariantMode ?? this.packVariantMode),
      packVariantQuantity: clearPackVariant ? null : (packVariantQuantity ?? this.packVariantQuantity),
      // A packaging snapshot belongs to the selected pack variant. Removing the
      // variant must also drop it, otherwise a later deduction would consume
      // packaging that the order no longer contains.
      packagingLines: nextPackagingLines,
      packagingLinesError: nextPackagingError,
      packagingLinesRaw:
          nextPackagingError != null ? packagingLinesRaw : null,
      calculatorSnapshot: clearCalculatorSnapshot
          ? null
          : (calculatorSnapshot ?? this.calculatorSnapshot),
      recipeSnapshot: nextSnapshot,
      recipeSnapshotError: nextError,
      recipeSnapshotRaw: nextError != null ? recipeSnapshotRaw : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'recipeId': recipeId,
        'recipeTitle': recipeTitle,
        'qty': qty,
        'weightGrams': weightGrams,
        'priceCents': priceCents,
        'costCents': costCents,
        if (packVariantId != null) 'packVariantId': packVariantId,
        if (packVariantLabel != null) 'packVariantLabel': packVariantLabel,
        if (packVariantMode != null) 'packVariantMode': packVariantMode,
        if (packVariantQuantity != null) 'packVariantQuantity': packVariantQuantity,
        if (packagingLines.isNotEmpty)
          'packagingLines': packagingLines.map((e) => e.toJson()).toList(),
        if (packagingLinesError != null)
          'packagingLines': packagingLinesRaw,
        if (calculatorSnapshot != null)
          'calculatorSnapshot': calculatorSnapshot!.toJson(),
        if (recipeSnapshot != null)
          'recipeSnapshot': recipeSnapshot!.toJson(),
        if (recipeSnapshotError != null)
          'recipeSnapshot': recipeSnapshotRaw,
      };

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    final packId = json['packVariantId'];
    final packLabel = json['packVariantLabel'];
    final packMode = json['packVariantMode'];
    final packQty = json['packVariantQuantity'];
    if ((packId != null || packLabel != null || packMode != null || packQty != null) &&
        (packId is! String || packId.trim().isEmpty ||
         packLabel is! String || packLabel.trim().isEmpty ||
         (packMode != 'grams' && packMode != 'pieces') ||
         packQty is! num || !packQty.isFinite || packQty <= 0 ||
         (packMode == 'pieces' && packQty != packQty.roundToDouble()))) {
      throw const FormatException('Некорректные данные выбранной фасовки.');
    }
    final packagingLines = <PackagingUsageSnapshot>[];
    String? packagingLinesError;
    Object? packagingLinesRaw;
    final packagingRaw = json['packagingLines'];
    if (packagingRaw != null) {
      try {
        if (packagingRaw is! List) {
          throw const FormatException(
            'Некорректный список упаковки в позиции заказа.',
          );
        }
        for (final raw in packagingRaw) {
          if (raw is! Map) {
            throw const FormatException(
              'Некорректная строка упаковки в позиции заказа.',
            );
          }
          packagingLines.add(
            PackagingUsageSnapshot.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      } on Object catch (error) {
        // Keep the order readable. Deduction checks this flag and stops
        // instead of pretending that the missing packaging never existed.
        packagingLines.clear();
        packagingLinesError = error is FormatException
            ? error.message
            : 'не удалось разобрать упаковку: $error';
        packagingLinesRaw = packagingRaw;
      }
    }
    CalculatorSnapshot? calculatorSnapshot;
    final calculatorRaw = json['calculatorSnapshot'];
    if (calculatorRaw is Map) {
      try {
        calculatorSnapshot =
            CalculatorSnapshot.fromJson(Map<String, dynamic>.from(calculatorRaw));
      } on Object {
        // The monetary cost is already frozen in costCents. A malformed
        // auxiliary calculator snapshot must not make the whole order unreadable.
        calculatorSnapshot = null;
      }
    }
    RecipeSnapshot? snapshot;
    String? snapshotError;
    if (json.containsKey('recipeSnapshot')) {
      final raw = json['recipeSnapshot'];
      if (raw is Map) {
        try {
          snapshot = RecipeSnapshot.fromJson(Map<String, dynamic>.from(raw));
        } on Object catch (e) {
          snapshotError = e is FormatException
              ? e.message
              : 'не удалось разобрать recipeSnapshot: $e';
        }
      } else {
        snapshotError =
            'recipeSnapshot должен быть объектом JSON, получен ${raw.runtimeType}.';
      }
    }
    return OrderItem(
      id: (json['id'] ?? '') as String,
      recipeId: (json['recipeId'] ?? '') as String,
      recipeTitle: (json['recipeTitle'] ?? '') as String,
      qty: ((json['qty'] ?? 1) as num).round().clamp(1, 10000),
      weightGrams: ((json['weightGrams'] ?? 0) as num).toDouble(),
      priceCents: ((json['priceCents'] ?? 0) as num).round(),
      costCents: ((json['costCents'] ?? 0) as num).round(),
      packVariantId: packId as String?,
      packVariantLabel: packLabel as String?,
      packVariantMode: packMode as String?,
      packVariantQuantity: (packQty as num?)?.toDouble(),
      packagingLines: List<PackagingUsageSnapshot>.unmodifiable(packagingLines),
      packagingLinesError: packagingLinesError,
      packagingLinesRaw: packagingLinesRaw,
      calculatorSnapshot: calculatorSnapshot,
      recipeSnapshot: snapshot,
      recipeSnapshotError: snapshotError,
      recipeSnapshotRaw: snapshotError != null ? json['recipeSnapshot'] : null,
    );
  }
}

class Order {
  const Order({
    required this.id,
    required this.orderNumber,
    required this.title,
    this.clientId,
    required this.clientName,
    this.items = const [],
    this.recipeId,
    this.recipeTitle,
    this.weightGrams = 0,
    required this.priceCents,
    required this.costCents,
    this.prepaymentCents = 0,
    this.paidCents = 0,
    this.discountCents = 0,
    this.status = OrderStatus.confirmed,
    this.dueDate,
    this.deliveredAt,
    this.deliveryAddress,
    this.wishes,
    this.allergens,
    this.stockDeducted = false,
    this.favorite = false,
    required this.createdAt,
  });

  final String id;
  final String orderNumber;
  final String title;
  final String? clientId;
  final String clientName;
  final List<OrderItem> items;
  final String? recipeId;
  final String? recipeTitle;
  final double weightGrams;
  final int priceCents;
  final int costCents;
  final int prepaymentCents;
  final int paidCents;
  final int discountCents;
  final OrderStatus status;
  final String? dueDate;

  /// Actual moment the order first became delivered/closed (schema v2).
  /// `null` for legacy orders imported from schema v1; those orders are never
  /// backfilled because their real delivery date is unknown.
  final String? deliveredAt;
  final String? deliveryAddress;
  final String? wishes;
  final String? allergens;
  final bool stockDeducted;
  final bool favorite;
  final String createdAt;

  int get balanceDueCents =>
      (priceCents - paidCents) > 0 ? (priceCents - paidCents) : 0;
}

class WorkItem {
  const WorkItem({
    required this.id,
    required this.type,
    this.sourceId,
    required this.title,
    this.dueDate,
    this.priority = WorkPriority.normal,
    this.stage = WorkStage.queue,
    this.tags = const [],
    this.recurrence = WorkRecurrence.none,
    this.seriesId,
    this.occurrenceIndex,
  });

  final String id;
  final WorkItemType type;
  final String? sourceId;
  final String title;
  final String? dueDate;
  final WorkPriority priority;
  final WorkStage stage;
  final List<String> tags;
  final WorkRecurrence recurrence;
  final String? seriesId;
  final int? occurrenceIndex;
}

class Account {
  const Account({
    required this.id,
    required this.name,
    required this.kind,
    required this.balanceCents,
  });

  final String id;
  final String name;
  final AccountKind kind;
  final int balanceCents;
}

class MoneyTransaction {
  const MoneyTransaction({
    required this.id,
    required this.kind,
    required this.category,
    required this.amountCents,
    required this.accountId,
    required this.accountName,
    this.orderId,
    this.reversesId,
    this.note,
    required this.occurredAt,
  });

  final String id;
  final TransactionKind kind;
  final String category;
  final int amountCents;
  final String accountId;
  final String accountName;
  final String? orderId;
  final String? reversesId;
  final String? note;
  final String occurredAt;
}

class TimeEntry {
  const TimeEntry({
    required this.id,
    required this.date,
    required this.minutes,
    this.note,
  });

  final String id;
  final String date;
  final int minutes;
  final String? note;
}

const Map<OrderStatus, String> kOrderStatusLabelsRu = {
  OrderStatus.lead: 'Заявка',
  OrderStatus.negotiation: 'Согласование',
  OrderStatus.confirmed: 'Подтверждён',
  OrderStatus.inProgress: 'В работе',
  OrderStatus.ready: 'Готов',
  OrderStatus.delivered: 'Выдан',
  OrderStatus.closed: 'Закрыт',
  OrderStatus.cancelled: 'Отменён',
};

const Map<InventoryKind, String> kInventoryKindLabelsRu = {
  InventoryKind.raw: 'Сырьё',
  InventoryKind.semi: 'Полуфабрикаты',
  InventoryKind.finished: 'Готовые изделия',
  InventoryKind.packaging: 'Упаковка и декор',
};

const Map<WorkStage, String> kWorkStageLabelsRu = {
  WorkStage.queue: 'Очередь',
  WorkStage.inProgress: 'В работе',
  WorkStage.done: 'Готово',
};

/// Whether an order's revenue is recognized in analytics at all.
bool isOrderRevenueRecognized(Order order) =>
    order.status == OrderStatus.delivered ||
    order.status == OrderStatus.closed;

/// The date used to attribute recognized revenue to a period.
///
/// Prefers the real delivery moment ([Order.deliveredAt]). Legacy schema-v1
/// orders have no actual date, so they keep the previous behaviour and fall
/// back to the planned due date and then to the creation date. No historical
/// date is invented by the migration.
String? orderRevenueRecognitionDateIso(Order order) {
  final actual = _isoDateOnly(order.deliveredAt);
  if (actual != null) return actual;
  final due = _isoDateOnly(order.dueDate);
  if (due != null) return due;
  return _isoDateOnly(order.createdAt);
}

/// Period check shared by analytics so tests exercise the same rule.
/// [periodDays] <= 0 means "all time". The period is inclusive of today and
/// starts [periodDays] - 1 days ago (same window as the rest of the screen).
bool isOrderRevenueInPeriod(
  Order order, {
  required String todayIso,
  required int periodDays,
}) {
  if (!isOrderRevenueRecognized(order)) return false;
  final date = orderRevenueRecognitionDateIso(order);
  if (date == null) return false;
  if (periodDays <= 0) return true;
  final start = _addDaysIso(todayIso, -(periodDays - 1));
  return date.compareTo(start) >= 0 && date.compareTo(todayIso) <= 0;
}

String? _isoDateOnly(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final dateOnly = iso.length >= 10 ? iso.substring(0, 10) : iso;
  final parts = dateOnly.split('-');
  if (parts.length != 3) return null;
  for (final part in parts) {
    if (part.isEmpty || int.tryParse(part) == null) return null;
  }
  return dateOnly;
}

String _addDaysIso(String isoDate, int days) {
  final parts = isoDate.split('-');
  if (parts.length == 3) {
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y != null && m != null && d != null) {
      final dt = DateTime.utc(y, m, d + days);
      final yy = dt.year.toString().padLeft(4, '0');
      final mm = dt.month.toString().padLeft(2, '0');
      final dd = dt.day.toString().padLeft(2, '0');
      return '$yy-$mm-$dd';
    }
  }
  return isoDate;
}
