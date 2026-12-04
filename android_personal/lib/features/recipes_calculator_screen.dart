import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/calculator_core.dart';
import '../core/money_format.dart';
import '../core/pack_variant_core.dart';
import '../core/units.dart';
import '../data/draft_storage.dart';
import '../data/models.dart';
import '../state/studio_store.dart';
import '../ui/atelier_widgets.dart';
import '../ui/damaged_draft_dialog.dart';

class RecipesCalculatorScreen extends StatefulWidget {
  const RecipesCalculatorScreen({super.key});

  @override
  State<RecipesCalculatorScreen> createState() =>
      _RecipesCalculatorScreenState();
}

class _RecipesCalculatorScreenState extends State<RecipesCalculatorScreen> {
  int _tab = 0; // 0 = Рецепты, 1 = Калькулятор
  String _search = '';

  // Calculator state
  String? _calcRecipeId;
  int _materialsCents = 150000;
  double _laborHours = 2.0;
  int _laborRateCents = 60000;
  int _packagingCents = 18000;
  PackagingLink? _batchPackaging;
  double _overheadPct = 10;
  PricingMode _pricingMode = PricingMode.markup;
  double _marginPct = 50;
  double _targetMarginPct = 35;
  int _fixedPriceCents = 400000;
  double _feePct = 0;
  double _defectPct = 0;

  void _loadRecipeIntoCalculator(Recipe r) {
    final materials = r.ingredients.fold<int>(0, (s, l) {
      final eff = effectiveQuantity(l.qty, l.lossPercent) ?? l.qty;
      return s +
          resourceLineTotalCents(
            qty: eff,
            qtyUnit: l.unit,
            priceCents: l.priceCents,
            priceUnit: l.priceUnit,
          );
    });
    final snapshot = r.calculator;
    final canRestoreSnapshot = snapshot != null &&
        r.calculatorError == null &&
        snapshot.materialsFingerprint == recipeMaterialsFingerprint(r);
    final saved = canRestoreSnapshot
        ? calculatorInputFromSnapshot(snapshot)
        : null;
    setState(() {
      _calcRecipeId = r.id;
      _materialsCents = saved?.materialsCents ?? materials;
      _laborHours = saved?.laborHours ?? r.laborHours;
      _laborRateCents = saved?.laborRateCents ?? r.laborRateCents;
      _packagingCents = saved?.packagingCents ?? r.packagingCents;
      _batchPackaging = r.packaging;
      _overheadPct = saved?.overheadPercent ?? r.overheadPercent;
      _pricingMode = saved?.pricingMode ?? PricingMode.markup;
      _marginPct = saved?.marginPercent ?? r.marginPercent;
      _targetMarginPct = saved?.targetMarginPercent ?? _targetMarginPct;
      _fixedPriceCents = saved?.fixedPriceCents ?? _fixedPriceCents;
      _feePct = saved == null
          ? 0
          : saved.commissionPercent + saved.acquiringPercent;
      _defectPct = saved?.finishedDefectPercent ?? 0;
      _tab = 1;
    });
  }

  Future<void> _openRecipeEditor(
    BuildContext context, {
    Recipe? existing,
  }) async {
    final store = context.read<StudioStore>();
    double? parseDecimal(String value) =>
        double.tryParse(value.trim().replaceAll(',', '.'));
    Future<bool> discardDamagedDraft(String original) async {
      if (!context.mounted ||
          !await confirmDiscardDamagedDraft(context, label: 'рецепта')) {
        return false;
      }
      try {
        if (!await store.drafts.clearIfUnchanged(
          DraftStorage.recipeDraftKey,
          original,
        )) {
          if (context.mounted) {
            showAtelierMessage(
              context,
              'Черновик изменился. Он не был удалён.',
              isError: true,
            );
          }
          return false;
        }
        return true;
      } catch (_) {
        if (context.mounted) {
          showAtelierMessage(
            context,
            'Не удалось удалить черновик рецепта. Он сохранён.',
            isError: true,
          );
        }
        return false;
      }
    }

    Map<String, dynamic>? savedDraft;
    String? originalDraftRaw;
    if (existing == null) {
      try {
        final contents = await store.drafts.loadContents(
          DraftStorage.recipeDraftKey,
        );
        savedDraft = contents?.json;
        originalDraftRaw = contents?.raw;
      } on FormatException catch (error) {
        final original = error.source;
        if (original is! String || !await discardDamagedDraft(original)) return;
      } catch (_) {
        if (context.mounted) {
          showAtelierMessage(
            context,
            'Не удалось открыть черновик рецепта.',
            isError: true,
          );
        }
        return;
      }
    }

    List<RecipeIngredientLine> draftIngredients =
        const <RecipeIngredientLine>[];
    List<RecipePackVariant> draftPackVariants = const <RecipePackVariant>[];
    if (existing == null && savedDraft != null) {
      final draftInspection = _inspectRecipeDraft(savedDraft);
      if (draftInspection.error != null) {
        if (originalDraftRaw == null ||
            !await discardDamagedDraft(originalDraftRaw)) {
          return;
        }
        savedDraft = null;
      } else {
        draftIngredients = draftInspection.ingredients;
        draftPackVariants = draftInspection.packVariants;
      }
    }
    if (existing == null && savedDraft != null) {
      try {
        final id = savedDraft['editorRecipeId'] as String?;
        if (id != null &&
            (await store.db.getRecipes()).any((recipe) => recipe.id == id)) {
          if (!context.mounted) return;
          final discard = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Рецепт уже сохранён'),
              content: const Text(
                'Черновик относится к существующему рецепту. Сначала проверьте его в списке: в черновике могут остаться изменения. Удалить черновик и начать новый рецепт?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Отмена'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Удалить черновик'),
                ),
              ],
            ),
          );
          if (discard != true) return;
          if (originalDraftRaw == null ||
              !await store.drafts.clearIfUnchanged(
                DraftStorage.recipeDraftKey,
                originalDraftRaw,
              )) {
            if (context.mounted) {
              showAtelierMessage(
                context,
                'Черновик изменился. Он не был удалён.',
                isError: true,
              );
            }
            return;
          }
          savedDraft = null;
          draftIngredients = const <RecipeIngredientLine>[];
        }
      } catch (_) {
        if (context.mounted) {
          showAtelierMessage(
            context,
            'Не удалось проверить черновик рецепта. Он сохранён.',
            isError: true,
          );
        }
        return;
      }
    }

    final titleCtrl = TextEditingController(
      text: existing?.title ?? (savedDraft?['title'] as String? ?? ''),
    );
    final categoryCtrl = TextEditingController(
      text:
          existing?.category ?? (savedDraft?['category'] as String? ?? 'Торты'),
    );
    final yieldCtrl = TextEditingController(
      text: existing != null
          ? existing.yieldGrams.round().toString()
          : (savedDraft?['yieldText'] as String? ??
                ((savedDraft?['yieldGrams'] as num?)?.toDouble() ?? 1500)
                    .round()
                    .toString()),
    );
    final grossCtrl = TextEditingController(
      text: existing != null
          ? existing.grossGrams?.round().toString() ?? ''
          : (savedDraft?['grossText'] as String? ??
                ((savedDraft?['grossGrams'] as num?)?.toDouble() ?? 1650)
                    .round()
                    .toString()),
    );
    final portionsCtrl = TextEditingController(
      text:
          existing?.yieldPortions.toString() ??
          (savedDraft?['portionsText'] as String? ?? '8'),
    );
    final allergensCtrl = TextEditingController(
      text:
          existing?.allergens.join(', ') ??
          (savedDraft?['allergensText'] as String? ?? ''),
    );
    final stepsCtrl = TextEditingController(
      text:
          existing?.steps.join('\n') ??
          (savedDraft?['stepsText'] as String? ?? ''),
    );
    String? photoPath =
        existing?.photoPath ?? (savedDraft?['photoPath'] as String?);
    final editorRecipeId =
        existing?.id ??
        (savedDraft?['editorRecipeId'] as String?) ??
        newId('rec');
    var savingRecipe = false;

    List<RecipeIngredientLine> ingredients = existing != null
        ? List<RecipeIngredientLine>.from(existing.ingredients)
        : draftIngredients;
    List<RecipePackVariant> packVariants = existing != null
        ? List<RecipePackVariant>.from(existing.packVariants)
        : List<RecipePackVariant>.from(draftPackVariants);

    Map<String, dynamic> draftData() => {
      'editorRecipeId': editorRecipeId,
      'title': titleCtrl.text,
      'category': categoryCtrl.text,
      'yieldGrams': parseDecimal(yieldCtrl.text) ?? 1500,
      'grossGrams': parseDecimal(grossCtrl.text) ?? 1650,
      'yieldText': yieldCtrl.text,
      'grossText': grossCtrl.text,
      'portionsText': portionsCtrl.text,
      'allergensText': allergensCtrl.text,
      'stepsText': stepsCtrl.text,
      'photoPath': photoPath,
      'ingredients': ingredients.map((e) => e.toJson()).toList(),
      'packVariants': packVariants.map((e) => e.toJson()).toList(),
    };

    void persistDraft() {
      if (existing != null || savingRecipe) return;
      unawaited(
        store.drafts
            .saveJson(DraftStorage.recipeDraftKey, draftData())
            .catchError((Object _) {
              if (context.mounted) {
                showAtelierMessage(
                  context,
                  'Не удалось сохранить черновик рецепта.',
                  isError: true,
                );
              }
            }),
      );
    }

    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final edibleGrams = ingredients
              .where((l) => !l.isPackaging)
              .fold<double>(
                0,
                (s, l) => s + (convertQty(l.qty, l.unit, 'г') ?? 0),
              );
          final yieldG = parseDecimal(yieldCtrl.text) ?? 0;
          final grossG = parseDecimal(grossCtrl.text) ?? 0;
          final bakeLossPct = grossG > 0
              ? ((grossG - yieldG) / grossG * 100).clamp(0, 99)
              : 0.0;

          final materialsCents = ingredients.fold<int>(0, (s, l) {
            final eff = effectiveQuantity(l.qty, l.lossPercent) ?? l.qty;
            return s +
                resourceLineTotalCents(
                  qty: eff,
                  qtyUnit: l.unit,
                  priceCents: l.priceCents,
                  priceUnit: l.priceUnit,
                );
          });

          final calcTotals = computeCalculatorTotals(
            CalculatorInput(
              materialsCents: materialsCents,
              laborHours: existing?.laborHours ?? 1.5,
              laborRateCents: existing?.laborRateCents ?? 60000,
              packagingCents: existing?.packagingCents ?? 0,
              overheadPercent: existing?.overheadPercent ?? 10,
              marginPercent: existing?.marginPercent ?? 45,
            ),
          );

          final resolvedPhoto = store.mediaStore.resolvePhotoFile(photoPath);

          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: AbsorbPointer(
              absorbing: savingRecipe,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            existing == null
                                ? 'Новый рецепт'
                                : 'Техкарта: ${existing.title}',
                            style: Theme.of(ctx).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (existing != null)
                          TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _loadRecipeIntoCalculator(existing);
                            },
                            icon: const Icon(
                              Icons.calculate_outlined,
                              size: 18,
                            ),
                            label: const Text('В калькулятор'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Photo picker card
                    Row(
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: store.palette.surfaceAlt,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: store.palette.border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: resolvedPhoto != null
                              ? Image.file(resolvedPhoto, fit: BoxFit.cover)
                              : Icon(
                                  Icons.cake_outlined,
                                  color: store.palette.primary,
                                  size: 30,
                                ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () async {
                                  try {
                                    final picker = ImagePicker();
                                    final xFile = await picker.pickImage(
                                      source: ImageSource.gallery,
                                      maxWidth: 1600,
                                      imageQuality: 85,
                                    );
                                    if (xFile != null) {
                                      if (!ctx.mounted) return;
                                      final storedName = await store.mediaStore
                                          .savePhotoFromFile(xFile.path);
                                      if (!ctx.mounted) return;
                                      setModalState(
                                        () => photoPath = storedName,
                                      );
                                      persistDraft();
                                    }
                                  } catch (_) {
                                    if (ctx.mounted) {
                                      showAtelierMessage(
                                        ctx,
                                        'Не удалось выбрать или сохранить фото.',
                                        isError: true,
                                      );
                                    }
                                  }
                                },
                                icon: const Icon(
                                  Icons.photo_library_outlined,
                                  size: 16,
                                ),
                                label: const Text('Фото из галереи'),
                              ),
                              if (photoPath != null)
                                TextButton(
                                  onPressed: () {
                                    setModalState(() => photoPath = null);
                                    persistDraft();
                                  },
                                  child: const Text('Убрать фото'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Название рецепта *',
                      ),
                      onChanged: (_) => persistDraft(),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: categoryCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Категория',
                            ),
                            onChanged: (_) => persistDraft(),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 90,
                          child: TextField(
                            controller: portionsCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Порций',
                            ),
                            onChanged: (_) => persistDraft(),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: grossCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Брутто, г',
                            ),
                            onChanged: (_) {
                              setModalState(() {});
                              persistDraft();
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: yieldCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Выход, г',
                            ),
                            onChanged: (_) {
                              setModalState(() {});
                              persistDraft();
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Съедобная масса ингредиентов: ${edibleGrams.round()} г (упаковка не учитывается) · упёк ${bakeLossPct.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 12,
                        color: store.palette.textMuted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Ингредиенты и подрецепты',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            final line = await _pickIngredientDialog(
                              ctx,
                              store,
                              existingRecipeId: existing?.id ?? '',
                            );
                            if (line != null) {
                              setModalState(() => ingredients.add(line));
                              persistDraft();
                            }
                          },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Добавить'),
                        ),
                      ],
                    ),
                    for (var idx = 0; idx < ingredients.length; idx++) ...[
                      AtelierCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ingredients[idx].name +
                                        (ingredients[idx].isPackaging
                                            ? ' (упаковка)'
                                            : ''),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '${formatQty(ingredients[idx].qty, ingredients[idx].unit)}'
                                    '${ingredients[idx].lossPercent > 0 ? ' · потери ${ingredients[idx].lossPercent}%' : ''}'
                                    ' · ${formatMoneyCents(
                                      resourceLineTotalCents(qty: effectiveQuantity(ingredients[idx].qty, ingredients[idx].lossPercent) ?? ingredients[idx].qty, qtyUnit: ingredients[idx].unit, priceCents: ingredients[idx].priceCents, priceUnit: ingredients[idx].priceUnit),
                                      currencySymbol: store.profile.currencySymbol,
                                    )}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: store.palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () {
                                setModalState(() => ingredients.removeAt(idx));
                                persistDraft();
                              },
                              icon: const Icon(Icons.close, size: 18),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Варианты фасовки',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            final variant = await _editPackVariantDialog(ctx);
                            if (variant == null) return;
                            setModalState(() => packVariants.add(variant));
                            persistDraft();
                          },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Добавить вариант'),
                        ),
                      ],
                    ),
                    if (packVariants.isNotEmpty)
                      for (var idx = 0; idx < packVariants.length; idx++) ...[
                        AtelierCard(
                          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      packVariants[idx].label,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      '${formatQty(packVariants[idx].qtyOrGrams, packVariants[idx].mode == 'pieces' ? 'шт' : 'г')}'
                                      ' · упаковка ${formatMoneyCents(packVariants[idx].packagingCents, currencySymbol: store.profile.currencySymbol)}'
                                      ' · ${packVariants[idx].priceCents != null ? 'цена ${formatMoneyCents(packVariants[idx].priceCents!, currencySymbol: store.profile.currencySymbol)}' : 'цена не указана'}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: store.palette.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Изменить вариант фасовки',
                                visualDensity: VisualDensity.compact,
                                onPressed: () async {
                                  final variant = await _editPackVariantDialog(
                                    ctx,
                                    existing: packVariants[idx],
                                  );
                                  if (variant == null ||
                                      idx >= packVariants.length) {
                                    return;
                                  }
                                  setModalState(
                                    () => packVariants[idx] = variant,
                                  );
                                  persistDraft();
                                },
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                              IconButton(
                                tooltip: 'Удалить вариант фасовки',
                                visualDensity: VisualDensity.compact,
                                onPressed: () {
                                  setModalState(
                                    () => packVariants.removeAt(idx),
                                  );
                                  persistDraft();
                                },
                                icon: const Icon(Icons.close, size: 18),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                    const SizedBox(height: 4),
                    TextField(
                      controller: allergensCtrl,
                      onChanged: (_) => persistDraft(),
                      decoration: const InputDecoration(
                        labelText: 'Аллергены (через запятую)',
                        hintText: 'Глютен, Яйца, Лактоза, Орехи',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: stepsCtrl,
                      onChanged: (_) => persistDraft(),
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Шаги приготовления (каждый с новой строки)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    AtelierCard(
                      color: store.palette.surfaceAlt,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Сырьё + упаковка:'),
                          Text(
                            formatMoneyCents(
                              materialsCents,
                              currencySymbol: store.profile.currencySymbol,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          const Text('Себест. / Рек. цена:'),
                          Text(
                            '${formatMoneyCents(calcTotals.costCents, currencySymbol: store.profile.currencySymbol)} / ${formatMoneyCents(calcTotals.priceCents, currencySymbol: store.profile.currencySymbol)}',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: store.palette.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: savingRecipe
                          ? null
                          : () async {
                              if (titleCtrl.text.trim().isEmpty) return;
                              final parsedYield = parseDecimal(yieldCtrl.text);
                              final parsedGross = grossCtrl.text.trim().isEmpty
                                  ? null
                                  : parseDecimal(grossCtrl.text);
                              final parsedPortions = int.tryParse(
                                portionsCtrl.text.trim(),
                              );
                              if (parsedYield == null ||
                                  !parsedYield.isFinite ||
                                  parsedYield <= 0 ||
                                  parsedYield > 100000) {
                                showAtelierMessage(
                                  ctx,
                                  'Укажите выход больше нуля и не больше 100 000 г.',
                                  isError: true,
                                );
                                return;
                              }
                              if (grossCtrl.text.trim().isNotEmpty &&
                                  (parsedGross == null ||
                                      !parsedGross.isFinite ||
                                      parsedGross <= 0 ||
                                      parsedGross > 100000)) {
                                showAtelierMessage(
                                  ctx,
                                  'Укажите брутто больше нуля и не больше 100 000 г либо оставьте поле пустым.',
                                  isError: true,
                                );
                                return;
                              }
                              if (parsedPortions == null ||
                                  parsedPortions < 1 ||
                                  parsedPortions > 500) {
                                showAtelierMessage(
                                  ctx,
                                  'Укажите количество порций от 1 до 500.',
                                  isError: true,
                                );
                                return;
                              }
                              FocusScope.of(ctx).unfocus();
                              setModalState(() => savingRecipe = true);
                              if (existing == null) {
                                try {
                                  await store.drafts.saveJson(
                                    DraftStorage.recipeDraftKey,
                                    draftData(),
                                  );
                                } catch (_) {
                                  if (ctx.mounted) {
                                    setModalState(() => savingRecipe = false);
                                    showAtelierMessage(
                                      ctx,
                                      'Не удалось защитить черновик. Рецепт не сохранён.',
                                      isError: true,
                                    );
                                  }
                                  return;
                                }
                              }
                              final rec = Recipe(
                                id: editorRecipeId,
                                title: titleCtrl.text.trim(),
                                category: categoryCtrl.text.trim().isEmpty
                                    ? 'Торты'
                                    : categoryCtrl.text.trim(),
                                version: existing?.version ?? 1,
                                status: existing?.status ?? 'approved',
                                yieldGrams: parsedYield,
                                grossGrams: parsedGross,
                                yieldPortions: parsedPortions,
                                formSize: existing?.formSize,
                                photoPath: photoPath,
                                ingredients: ingredients,
                                packVariants: packVariants,
                                steps: stepsCtrl.text
                                    .split('\n')
                                    .map((e) => e.trim())
                                    .where((e) => e.isNotEmpty)
                                    .toList(),
                                allergens: allergensCtrl.text
                                    .split(',')
                                    .map((e) => e.trim())
                                    .where((e) => e.isNotEmpty)
                                    .toList(),
                                laborHours: existing?.laborHours ?? 1.5,
                                laborRateCents:
                                    existing?.laborRateCents ?? 60000,
                                packagingCents: existing?.packagingCents ?? 0,
                                packaging: existing?.packaging,
                                calculator: existing?.calculator,
                                calculatorError: existing?.calculatorError,
                                calculatorRaw: existing?.calculatorRaw,
                                overheadPercent:
                                    existing?.overheadPercent ?? 10,
                                marginPercent: existing?.marginPercent ?? 45,
                                costCents: calcTotals.costCents,
                                recommendedPriceCents: calcTotals.priceCents,
                                shelfLifeHours: existing?.shelfLifeHours ?? 72,
                                storageCondition: existing?.storageCondition,
                                favorite: existing?.favorite ?? false,
                                updatedAt: DateTime.now().toIso8601String(),
                              );
                              try {
                                await store.saveRecipe(rec);
                              } catch (_) {
                                if (ctx.mounted) {
                                  if (existing != null) {
                                    setModalState(() => savingRecipe = false);
                                  }
                                  showAtelierMessage(
                                    ctx,
                                    'Результат сохранения неизвестен. Закройте форму и проверьте список рецептов; черновик сохранён.',
                                    isError: true,
                                  );
                                }
                                return;
                              }
                              if (existing == null) {
                                try {
                                  await store.drafts.clearKey(
                                    DraftStorage.recipeDraftKey,
                                  );
                                } catch (_) {
                                  if (ctx.mounted) {
                                    showAtelierMessage(
                                      ctx,
                                      'Рецепт сохранён, но черновик не удалось очистить.',
                                      isError: true,
                                    );
                                  }
                                }
                              }
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                      child: const Text('Сохранить техкарту'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<RecipeIngredientLine?> _pickIngredientDialog(
    BuildContext context,
    StudioStore store, {
    required String existingRecipeId,
  }) async {
    var mode = 0; // 0 = Из кладовой, 1 = Подрецепт, 2 = Вручную
    String? selectedInvId = store.inventoryItems.isNotEmpty
        ? store.inventoryItems.first.id
        : null;
    String? selectedSubId;
    final nameCtrl = TextEditingController(
      text: store.inventoryItems.isNotEmpty
          ? store.inventoryItems.first.name
          : '',
    );
    final qtyCtrl = TextEditingController(text: '200');
    final lossCtrl = TextEditingController(text: '0');
    var unit = store.inventoryItems.isNotEmpty
        ? store.inventoryItems.first.unit
        : 'г';
    var priceCents = store.inventoryItems.isNotEmpty
        ? store.inventoryItems.first.avgCostCents
        : 10000;
    var priceUnit = defaultPriceUnit(unit);
    final priceCtrl = TextEditingController(text: centsToRubInput(priceCents));
    var isPackaging =
        store.inventoryItems.isNotEmpty &&
        store.inventoryItems.first.kind == InventoryKind.packaging;

    return showDialog<RecipeIngredientLine>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Добавить ингредиент / упаковку'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Кладовая')),
                    ButtonSegment(value: 1, label: Text('Подрецепт')),
                    ButtonSegment(value: 2, label: Text('Вручную')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setDlg(() => mode = s.first),
                ),
                const SizedBox(height: 10),
                if (mode == 0 && store.inventoryItems.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: selectedInvId,
                    decoration: const InputDecoration(
                      labelText: 'Позиция кладовой',
                    ),
                    items: store.inventoryItems
                        .map(
                          (i) => DropdownMenuItem(
                            value: i.id,
                            child: Text('${i.name} (${i.unit})'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      final found = store.inventoryItems.firstWhere(
                        (e) => e.id == v,
                      );
                      setDlg(() {
                        selectedInvId = found.id;
                        selectedSubId = null;
                        nameCtrl.text = found.name;
                        unit = found.unit;
                        priceCents = found.avgCostCents;
                        priceUnit = defaultPriceUnit(found.unit);
                        priceCtrl.text = centsToRubInput(priceCents);
                        isPackaging = found.kind == InventoryKind.packaging;
                      });
                    },
                  )
                else if (mode == 1)
                  DropdownButtonFormField<String>(
                    initialValue: selectedSubId,
                    decoration: const InputDecoration(
                      labelText: 'Полуфабрикат (рецепт)',
                    ),
                    items: store.recipes
                        .where((r) => r.id != existingRecipeId)
                        .map(
                          (r) => DropdownMenuItem(
                            value: r.id,
                            child: Text(r.title),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      if (wouldCreateSubRecipeCycle(
                        parentRecipeId: existingRecipeId,
                        candidateSubRecipeId: v,
                        allRecipes: store.recipes,
                      )) {
                        showAtelierMessage(
                          ctx,
                          'Циклическая зависимость запрещена!',
                          isError: true,
                        );
                        return;
                      }
                      final sub = store.recipes.firstWhere((e) => e.id == v);
                      setDlg(() {
                        selectedSubId = sub.id;
                        selectedInvId = null;
                        nameCtrl.text = sub.title;
                        unit = 'г';
                        priceUnit = 'за кг';
                        final perKg = sub.yieldGrams > 0
                            ? ((sub.costCents / sub.yieldGrams) * 1000).round()
                            : sub.costCents;
                        priceCtrl.text = centsToRubInput(perKg);
                        isPackaging = false;
                      });
                    },
                  )
                else
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Название'),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Количество',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 90,
                      child: DropdownButtonFormField<String>(
                        initialValue: kQtyUnits.contains(unit) ? unit : 'г',
                        decoration: const InputDecoration(labelText: 'Ед.'),
                        items: kQtyUnits
                            .map(
                              (u) => DropdownMenuItem(value: u, child: Text(u)),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setDlg(() {
                              unit = v;
                              if (!priceUnitsFor(unit).contains(priceUnit)) {
                                priceUnit = defaultPriceUnit(unit);
                              }
                            });
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Цена, ₽'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: kPriceUnits.contains(priceUnit)
                            ? priceUnit
                            : 'за кг',
                        decoration: const InputDecoration(labelText: 'За ед.'),
                        items: kPriceUnits
                            .map(
                              (u) => DropdownMenuItem(value: u, child: Text(u)),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDlg(() => priceUnit = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: lossCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Потери при обработке, %',
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: isPackaging,
                  onChanged: (v) => setDlg(() => isPackaging = v == true),
                  title: const Text('Это упаковка / декор (не входит в вес)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(
                  ctx,
                  RecipeIngredientLine(
                    itemId: mode == 0 ? selectedInvId : null,
                    subRecipeId: mode == 1 ? selectedSubId : null,
                    name: nameCtrl.text.trim(),
                    qty:
                        double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 0,
                    unit: unit,
                    lossPercent:
                        double.tryParse(lossCtrl.text.replaceAll(',', '.')) ??
                        0,
                    priceCents: parseRubToCents(priceCtrl.text),
                    priceUnit: priceUnit,
                    isPackaging: isPackaging,
                  ),
                );
              },
              child: const Text('Добавить'),
            ),
          ],
        ),
      ),
    );
  }

  Future<RecipePackVariant?> _editPackVariantDialog(
    BuildContext context, {
    RecipePackVariant? existing,
  }) async {
    final labelCtrl = TextEditingController(text: existing?.label ?? '');
    final qtyCtrl = TextEditingController(
      text: existing != null
          ? _formatPackVariantQty(existing.qtyOrGrams)
          : '500',
    );
    final packagingCtrl = TextEditingController(
      text: centsToRubInput(existing?.packagingCents ?? 0),
    );
    final priceCtrl = TextEditingController(
      text: existing?.priceCents != null
          ? centsToRubInput(existing!.priceCents!)
          : '',
    );
    final store = context.read<StudioStore>();
    final packagingItems = store.inventoryItems
        .where((item) => item.kind == InventoryKind.packaging)
        .toList(growable: false);
    var packagingItemId = existing?.packaging?.itemId ?? '';
    final existingLinkMissing = packagingItemId.isNotEmpty &&
        !packagingItems.any((item) => item.id == packagingItemId);
    final packagingQtyCtrl = TextEditingController(
      text: _formatPackVariantQty(existing?.packaging?.qty ?? 1),
    );
    var mode = existing?.mode == 'pieces' ? 'pieces' : 'grams';
    String? errorText;

    try {
      return await showDialog<RecipePackVariant>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            InventoryItem? selectedPackagingItem;
            for (final item in packagingItems) {
              if (item.id == packagingItemId) {
                selectedPackagingItem = item;
                break;
              }
            }
            final selectedPackagingUnit = selectedPackagingItem?.unit ??
                (existing?.packaging?.itemId == packagingItemId
                    ? existing?.packaging?.unit
                    : null);
            int? parseCents(String raw, {required bool emptyAsZero}) {
              final normalized = raw
                  .trim()
                  .replaceAll('\u00A0', '')
                  .replaceAll(' ', '')
                  .replaceAll(',', '.');
              if (normalized.isEmpty) return emptyAsZero ? 0 : null;
              final value = double.tryParse(normalized);
              if (value == null || !value.isFinite || value < 0 || value > 10000000) return null;
              return (value * 100).round();
            }

            return AlertDialog(
              title: Text(
                existing == null
                    ? 'Новый вариант фасовки'
                    : 'Изменить вариант фасовки',
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: labelCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Название варианта *',
                        hintText: 'Целый торт, кусок, набор',
                      ),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'grams', label: Text('Граммы')),
                        ButtonSegment(value: 'pieces', label: Text('Штуки')),
                      ],
                      selected: {mode},
                      onSelectionChanged: (s) => setDlg(() => mode = s.first),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: qtyCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: mode == 'pieces'
                            ? 'Количество, шт *'
                            : 'Вес, г *',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: packagingCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Упаковка, ${context.read<StudioStore>().profile.currencySymbol}',
                        helperText: packagingItemId.isEmpty
                            ? null
                            : 'Стоимость и списание берутся по позиции склада',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: ValueKey('pack-variant-packaging-$packagingItemId'),
                      initialValue: packagingItemId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Упаковка со склада (на 1 упаковку)',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Без привязки · только стоимость'),
                        ),
                        ...packagingItems.map(
                          (item) => DropdownMenuItem(
                            value: item.id,
                            child: Text(
                              '${item.name} · ${item.unit}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        if (existingLinkMissing)
                          DropdownMenuItem(
                            value: existing!.packaging!.itemId,
                            child: Text(
                              'Привязка не найдена · ${existing.packaging!.unit}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) {
                        final next = id ?? '';
                        setDlg(() {
                          if (next != packagingItemId) {
                            packagingItemId = next;
                            packagingQtyCtrl.text = '1';
                          }
                        });
                      },
                    ),
                    if (packagingItemId.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: packagingQtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText:
                              'Кол-во упаковки, ${selectedPackagingUnit ?? '—'}',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Цена, ${context.read<StudioStore>().profile.currencySymbol}',
                        hintText: 'Необязательно',
                      ),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          errorText!,
                          style: TextStyle(
                            color: Theme.of(ctx).colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Отмена'),
                ),
                FilledButton(
                  onPressed: () {
                    final qty = double.tryParse(
                      qtyCtrl.text.trim().replaceAll(',', '.'),
                    );
                    final packagingCents = parseCents(
                      packagingCtrl.text,
                      emptyAsZero: true,
                    );
                    final priceRaw = priceCtrl.text.trim();
                    final priceCents = priceRaw.isEmpty
                        ? null
                        : parseCents(priceCtrl.text, emptyAsZero: false);
                    if (qty == null || !qty.isFinite) {
                      setDlg(
                        () => errorText = mode == 'pieces'
                            ? 'Укажите количество штук числом.'
                            : 'Укажите вес числом.',
                      );
                      return;
                    }
                    if (packagingCents == null) {
                      setDlg(
                        () => errorText =
                            'Укажите стоимость упаковки числом не меньше нуля.',
                      );
                      return;
                    }
                    if (priceRaw.isNotEmpty && priceCents == null) {
                      setDlg(
                        () => errorText = 'Укажите цену числом не меньше нуля или оставьте поле пустым.',
                      );
                      return;
                    }
                    PackagingLink? packaging;
                    if (packagingItemId.isNotEmpty) {
                      final unit = selectedPackagingUnit;
                      final packagingQty = double.tryParse(
                        packagingQtyCtrl.text.trim().replaceAll(',', '.'),
                      );
                      if (unit == null || unit.trim().isEmpty) {
                        setDlg(
                          () => errorText =
                              'Позиция упаковки не найдена на складе.',
                        );
                        return;
                      }
                      if (packagingQty == null ||
                          !packagingQty.isFinite ||
                          packagingQty <= 0) {
                        setDlg(
                          () => errorText =
                              'Укажите количество упаковки больше нуля.',
                        );
                        return;
                      }
                      packaging = PackagingLink(
                        itemId: packagingItemId,
                        qty: packagingQty,
                        unit: unit,
                      );
                    }
                    final variant = RecipePackVariant(
                      id: existing?.id ?? newId('pack'),
                      label: labelCtrl.text.trim(),
                      qtyOrGrams: qty,
                      mode: mode,
                      packagingCents: packagingCents,
                      priceCents: priceCents,
                      packaging: packaging,
                    );
                    final validation = validateRecipePackVariant(variant);
                    if (validation != null) {
                      setDlg(() => errorText = validation);
                      return;
                    }
                    Navigator.pop(ctx, variant);
                  },
                  child: const Text('Сохранить вариант'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      labelCtrl.dispose();
      qtyCtrl.dispose();
      packagingCtrl.dispose();
      packagingQtyCtrl.dispose();
      priceCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<StudioStore>();
    final p = store.palette;
    final curr = store.profile.currencySymbol;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<int>(
                      segments: [
                        ButtonSegment(
                          value: 0,
                          label: Text('Рецепты (${store.recipes.length})'),
                        ),
                        const ButtonSegment(
                          value: 1,
                          label: Text('Калькулятор'),
                        ),
                      ],
                      selected: {_tab},
                      onSelectionChanged: (s) => setState(() => _tab = s.first),
                    ),
                  ),
                  if (_tab == 0) ...[
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: () => _openRecipeEditor(context),
                      tooltip: 'Новый рецепт',
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ],
              ),
              if (_tab == 0) ...[
                const SizedBox(height: 8),
                TextField(
                  decoration: const InputDecoration(
                    hintText: 'Поиск по названию, категории или аллергенам...',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: _tab == 0
              ? _buildRecipesList(context, store, p, curr)
              : _buildCalculator(context, store, p, curr),
        ),
      ],
    );
  }

  Widget _buildRecipesList(
    BuildContext context,
    StudioStore store,
    dynamic p,
    String curr,
  ) {
    final q = _search.trim().toLowerCase();
    final filtered = store.recipes.where((r) {
      if (q.isEmpty) return true;
      return '${r.title} ${r.category} ${r.allergens.join(' ')}'
          .toLowerCase()
          .contains(q);
    }).toList();

    if (filtered.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          EmptyAtelierState(
            icon: Icons.menu_book_outlined,
            title: 'Техкарты не найдены',
            description: 'Создавайте рецепты с привязкой к кладовой, подрецептами, фото и калькуляцией маржи.',
            actionLabel: 'Создать рецепт',
            onAction: () => _openRecipeEditor(context),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final r = filtered[i];
        final photo = store.mediaStore.resolvePhotoFile(r.photoPath);
        return AtelierCard(
          onTap: () => _openRecipeEditor(ctx, existing: r),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: photo != null
                    ? Image.file(photo, fit: BoxFit.cover)
                    : Icon(Icons.cake_outlined, color: p.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${r.category} · выход ${r.yieldGrams.round()} г · ${r.yieldPortions} порц.',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        StatusBadge(
                          label:
                              'Себест. ${formatMoneyCents(r.costCents, currencySymbol: curr)}',
                          color: p.secondary,
                        ),
                        StatusBadge(
                          label:
                              'Цена ${formatMoneyCents(r.recommendedPriceCents, currencySymbol: curr)}',
                          color: p.primary,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Открыть в калькуляторе',
                onPressed: () => _loadRecipeIntoCalculator(r),
                icon: const Icon(Icons.calculate_outlined),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCalculator(
    BuildContext context,
    StudioStore store,
    dynamic p,
    String curr,
  ) {
    final inventoryById = {
      for (final item in store.inventoryItems) item.id: item,
    };
    final resolvedPackagingCents = resolvePackagingCostCents(
      link: _batchPackaging,
      manualCents: _packagingCents,
      inventoryById: inventoryById,
    );
    final calculatorInput = CalculatorInput(
      materialsCents: _materialsCents,
      laborHours: _laborHours,
      laborRateCents: _laborRateCents,
      packagingCents: resolvedPackagingCents ?? _packagingCents,
      overheadPercent: _overheadPct,
      pricingMode: _pricingMode,
      marginPercent: _marginPct,
      targetMarginPercent: _targetMarginPct,
      fixedPriceCents: _fixedPriceCents,
      commissionPercent: _feePct,
      finishedDefectPercent: _defectPct,
    );
    final totals = computeCalculatorTotals(calculatorInput);
    final packagingLinkBroken =
        _batchPackaging != null && resolvedPackagingCents == null;

    final selectedRecipe = store.recipes.cast<Recipe?>().firstWhere(
      (recipe) => recipe?.id == _calcRecipeId,
      orElse: () => null,
    );
    final unknownProductionCost = selectedRecipe != null &&
        recipeBatchProductionCostCents(selectedRecipe) == null;
    final proposedRecipe = selectedRecipe?.copyWith(
      laborHours: _laborHours,
      laborRateCents: _laborRateCents,
      packagingCents: calculatorInput.packagingCents,
      packaging: _batchPackaging,
      clearPackaging: _batchPackaging == null,
      overheadPercent: _overheadPct,
      costCents: totals.costCents,
    );
    final proposedCostCannotBeRestored = proposedRecipe != null &&
        recipeBatchProductionCostCents(proposedRecipe) == null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: [
        if (store.recipes.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: _calcRecipeId,
            decoration: const InputDecoration(
              labelText: 'Загрузить данные из рецепта',
            ),
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('Свободный расчёт'),
              ),
              ...store.recipes.map(
                (r) => DropdownMenuItem(value: r.id, child: Text(r.title)),
              ),
            ],
            onChanged: (v) {
              if (v == null) {
                setState(() => _calcRecipeId = null);
              } else {
                final rec = store.recipes.firstWhere((e) => e.id == v);
                _loadRecipeIntoCalculator(rec);
              }
            },
          ),
        const SizedBox(height: 12),
        if (unknownProductionCost) ...[
          const Text('Сохранённая себестоимость не совпадает с составом и затратами. Проверьте рецепт: сохранение исправленного расчёта заменит прежнюю сумму.'),
          const SizedBox(height: 12),
        ],
        if (proposedCostCannotBeRestored) ...[
          const Text('В расчёте есть ручные значения. Они сохранятся как снимок параметров вместе с рецептом; проверьте итог перед сохранением.'),
          const SizedBox(height: 12),
        ],
        if (packagingLinkBroken) ...[
          Text(
            'Упаковка со склада не найдена или единицы несовместимы. Выберите другую позицию или снимите привязку.',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 12),
        ],
        if (selectedRecipe != null && selectedRecipe.packVariants.isNotEmpty) ...[
          AtelierCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Фасовки · за 1 набор', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final variant in selectedRecipe.packVariants)
                  Builder(builder: (context) {
                    final linkedCost = resolvePackagingCostCents(
                      link: variant.packaging,
                      manualCents: variant.packagingCents,
                      inventoryById: inventoryById,
                    );
                    final result = unknownProductionCost || linkedCost == null
                        ? null
                        : calculatePackVariant(
                            recipe: selectedRecipe,
                            variant: variant,
                            batchProductionCostCents: totals.productionCostCents,
                            packagingCostCents: linkedCost,
                          );
                    final linkHint = variant.packaging != null && linkedCost == null
                        ? 'Упаковка со склада не найдена'
                        : null;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(variant.label),
                      subtitle: Text(result == null
                          ? (linkHint ?? 'Нельзя рассчитать: проверьте состав, выход и размер фасовки')
                          : '${formatQty(variant.qtyOrGrams, variant.mode == 'pieces' ? 'шт' : 'г')} · себестоимость ${formatMoneyCents(result.costCents, currencySymbol: curr)}\n${result.priceCents != null ? 'Цена: ${formatMoneyCents(result.priceCents!, currencySymbol: curr)}' : 'По наценке: ${formatMoneyCents((result.costCents * (1 + (_marginPct.isFinite ? _marginPct.clamp(0, 10000) : 0) / 100)).round(), currencySymbol: curr)}'}'),
                    );
                  }),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        AtelierCard(
          color: p.surfaceAlt,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 20,
                runSpacing: 8,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Рекомендованная цена',
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                      Text(
                        totals.validPrice
                            ? formatMoneyCents(
                                totals.priceCents,
                                currencySymbol: curr,
                              )
                            : 'Некорректные %',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: totals.validPrice ? p.primary : p.danger,
                            ),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Чистая маржа',
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                      Text(
                        formatMoneyCents(
                          totals.marginCents,
                          currencySymbol: curr,
                        ),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: totals.marginCents >= 0 ? p.success : p.danger,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const Divider(),
              Text(
                'Производство: ${formatMoneyCents(totals.productionCostCents, currencySymbol: curr)} · '
                'Коммерческие: ${formatMoneyCents(totals.sellingCostCents, currencySymbol: curr)} · '
                'Безубыточность: ${totals.breakEvenCents != null ? formatMoneyCents(totals.breakEvenCents!, currencySymbol: curr) : '—'}'
                '${totals.roiPercent != null ? ' · ROI ${totals.roiPercent!.toStringAsFixed(0)}%' : ''}',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AtelierCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<PricingMode>(
                segments: const [
                  ButtonSegment(
                    value: PricingMode.markup,
                    label: Text('Наценка %'),
                  ),
                  ButtonSegment(
                    value: PricingMode.targetMargin,
                    label: Text('Маржа %'),
                  ),
                  ButtonSegment(
                    value: PricingMode.fixedPrice,
                    label: Text('Фикс. цена'),
                  ),
                ],
                selected: {_pricingMode},
                onSelectionChanged: (s) =>
                    setState(() => _pricingMode = s.first),
              ),
              const SizedBox(height: 12),
              _NumericStepRow(
                label: 'Сырьё, ₽',
                initial: centsToRubInput(_materialsCents),
                onChanged: (v) =>
                    setState(() => _materialsCents = parseRubToCents(v)),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _NumericStepRow(
                      label: 'Труд, ч',
                      initial: _laborHours.toString(),
                      onChanged: (v) => setState(
                        () => _laborHours =
                            double.tryParse(v.replaceAll(',', '.')) ?? 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _NumericStepRow(
                      label: 'Ставка, ₽/ч',
                      initial: centsToRubInput(_laborRateCents),
                      onChanged: (v) =>
                          setState(() => _laborRateCents = parseRubToCents(v)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _NumericStepRow(
                      label: 'Упаковка, ₽',
                      initial: centsToRubInput(_packagingCents),
                      onChanged: (v) =>
                          setState(() => _packagingCents = parseRubToCents(v)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _NumericStepRow(
                      label: 'Накладные, %',
                      initial: _overheadPct.toStringAsFixed(0),
                      onChanged: (v) => setState(
                        () => _overheadPct =
                            double.tryParse(v.replaceAll(',', '.')) ?? 0,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: ValueKey(_batchPackaging?.itemId ?? 'manual-packaging'),
                initialValue: _batchPackaging?.itemId ?? '',
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Упаковка со склада (на партию)',
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Без привязки · ручная сумма'),
                  ),
                  ...store.inventoryItems
                      .where((item) => item.kind == InventoryKind.packaging)
                      .map(
                        (item) => DropdownMenuItem(
                          value: item.id,
                          child: Text(
                            '${item.name} · ${item.unit}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                ],
                onChanged: (id) {
                  setState(() {
                    if (id == null || id.isEmpty) {
                      _batchPackaging = null;
                      return;
                    }
                    final item = store.inventoryItems
                        .firstWhere((entry) => entry.id == id);
                    final previous = _batchPackaging;
                    final qty = previous != null && previous.itemId == id
                        ? previous.qty
                        : 1.0;
                    _batchPackaging = PackagingLink(
                      itemId: id,
                      qty: qty,
                      unit: item.unit,
                    );
                  });
                },
              ),
              if (_batchPackaging != null) ...[
                const SizedBox(height: 8),
                _NumericStepRow(
                  label: 'Кол-во упаковки, ${_batchPackaging!.unit}',
                  initial: _formatPackVariantQty(_batchPackaging!.qty),
                  onChanged: (v) {
                    final qty = double.tryParse(v.trim().replaceAll(',', '.'));
                    if (qty == null || !qty.isFinite || qty <= 0) return;
                    setState(
                      () => _batchPackaging = PackagingLink(
                        itemId: _batchPackaging!.itemId,
                        qty: qty,
                        unit: _batchPackaging!.unit,
                      ),
                    );
                  },
                ),
                Text(
                  'Стоимость берётся по средней цене выбранной позиции склада.',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _NumericStepRow(
                      label: _pricingMode == PricingMode.markup
                          ? 'Наценка, %'
                          : (_pricingMode == PricingMode.targetMargin
                                ? 'Целевая маржа, %'
                                : 'Фикс. цена, ₽'),
                      initial: _pricingMode == PricingMode.markup
                          ? _marginPct.toStringAsFixed(0)
                          : (_pricingMode == PricingMode.targetMargin
                                ? _targetMarginPct.toStringAsFixed(0)
                                : centsToRubInput(_fixedPriceCents)),
                      onChanged: (v) => setState(() {
                        final numVal =
                            double.tryParse(v.replaceAll(',', '.')) ?? 0;
                        if (_pricingMode == PricingMode.markup) {
                          _marginPct = numVal;
                        } else if (_pricingMode == PricingMode.targetMargin) {
                          _targetMarginPct = numVal;
                        } else {
                          _fixedPriceCents = parseRubToCents(v);
                        }
                      }),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _NumericStepRow(
                      label: 'Комиссия / эквайринг, %',
                      initial: _feePct.toStringAsFixed(0),
                      onChanged: (v) => setState(
                        () => _feePct =
                            double.tryParse(v.replaceAll(',', '.')) ?? 0,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _NumericStepRow(
                label: 'Резерв на брак, %',
                initial: _defectPct.toStringAsFixed(0),
                onChanged: (v) => setState(
                  () =>
                      _defectPct = double.tryParse(v.replaceAll(',', '.')) ?? 0,
                ),
              ),
              if (_calcRecipeId != null && totals.validPrice) ...[
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () async {
                    if (proposedCostCannotBeRestored) {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('Сохранить расчёт?'),
                          content: const Text('Ручное сырьё, комиссия и брак сохранятся как снимок параметров вместе с рецептом. Продолжить?'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
                            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Сохранить')),
                          ],
                        ),
                      );
                      if (confirmed != true || !context.mounted) return;
                    }
                    final rec = store.recipes.cast<Recipe?>().firstWhere(
                      (r) => r!.id == _calcRecipeId,
                      orElse: () => null,
                    );
                    if (rec == null) return;
                    final updated = rec.copyWith(
                      laborHours: _laborHours,
                      laborRateCents: _laborRateCents,
                      packagingCents: calculatorInput.packagingCents,
                      packaging: _batchPackaging,
                      clearPackaging: _batchPackaging == null,
                      overheadPercent: _overheadPct,
                      marginPercent: _marginPct,
                      costCents: totals.costCents,
                      recommendedPriceCents: totals.priceCents,
                      updatedAt: DateTime.now().toIso8601String(),
                    );
                    final snapshot = buildCalculatorSnapshot(
                      recipe: updated,
                      input: calculatorInput,
                      totals: totals,
                    );
                    await store.saveRecipe(
                      updated.copyWith(calculator: snapshot),
                    );
                    if (context.mounted) {
                      showAtelierMessage(
                        context,
                        'Цена и себестоимость сохранены в «${rec.title}».',
                      );
                    }
                  },
                  icon: const Icon(Icons.save_outlined),
                  label: Text(unknownProductionCost
                      ? 'Сохранить исправленный расчёт'
                      : 'Сохранить в выбранный рецепт'),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _NumericStepRow extends StatefulWidget {
  const _NumericStepRow({
    required this.label,
    required this.initial,
    required this.onChanged,
  });

  final String label;
  final String initial;
  final ValueChanged<String> onChanged;

  @override
  State<_NumericStepRow> createState() => _NumericStepRowState();
}

class _NumericStepRowState extends State<_NumericStepRow> {
  late TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
  }

  @override
  void didUpdateWidget(covariant _NumericStepRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initial != widget.initial && _ctrl.text != widget.initial) {
      // Only sync if widget was externally reloaded (e.g., recipe switch)
      _ctrl.text = widget.initial;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: widget.label, isDense: true),
      onChanged: widget.onChanged,
    );
  }
}

/// Результат проверки черновика: либо ошибка, либо уже разобранные данные.
class _RecipeDraftInspection {
  const _RecipeDraftInspection._(
    this.error,
    this.ingredients,
    this.packVariants,
  );

  _RecipeDraftInspection.valid(
    List<RecipeIngredientLine> ingredients,
    List<RecipePackVariant> packVariants,
  ) : this._(null, ingredients, packVariants);

  _RecipeDraftInspection.invalid(String error)
    : this._(
        error,
        const <RecipeIngredientLine>[],
        const <RecipePackVariant>[],
      );

  final String? error;
  final List<RecipeIngredientLine> ingredients;
  final List<RecipePackVariant> packVariants;
}

/// Проверяет типы полей черновика и каждого ингредиента, ничего не изменяя.
/// Повреждённые ингредиенты не отбрасываются, а приводят к ошибке.
_RecipeDraftInspection _inspectRecipeDraft(Map<String, dynamic> draft) {
  final fieldError =
      _checkDraftField(
        draft,
        'черновик',
        'editorRecipeId',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'title',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'category',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'yieldGrams',
        (v) => v is num && v.isFinite,
        'число',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'grossGrams',
        (v) => v is num && v.isFinite,
        'число',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'yieldText',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'grossText',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'portionsText',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'allergensText',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'stepsText',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'photoPath',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'ingredients',
        (v) => v is List,
        'список',
      ) ??
      _checkDraftField(
        draft,
        'черновик',
        'packVariants',
        (v) => v is List,
        'список',
      );
  if (fieldError != null) {
    return _RecipeDraftInspection.invalid(fieldError);
  }

  final rawIngredients = draft['ingredients'];
  final parsed = <RecipeIngredientLine>[];
  if (rawIngredients is List) {
    for (var i = 0; i < rawIngredients.length; i++) {
      final raw = rawIngredients[i];
      if (raw is! Map<String, dynamic>) {
        return _RecipeDraftInspection.invalid(
          'ингредиент №${i + 1}: ожидается объект',
        );
      }
      final ingredientError = _checkDraftIngredient(raw, i);
      if (ingredientError != null) {
        return _RecipeDraftInspection.invalid(ingredientError);
      }
      try {
        parsed.add(RecipeIngredientLine.fromJson(raw));
      } catch (_) {
        return _RecipeDraftInspection.invalid(
          'ингредиент №${i + 1}: не удалось прочитать данные',
        );
      }
    }
  }

  final rawPackVariants = draft['packVariants'];
  final parsedPackVariants = <RecipePackVariant>[];
  final seenPackVariantIds = <String>{};
  if (rawPackVariants is List) {
    for (var i = 0; i < rawPackVariants.length; i++) {
      final raw = rawPackVariants[i];
      if (raw is! Map<String, dynamic>) {
        return _RecipeDraftInspection.invalid(
          'вариант фасовки №${i + 1}: ожидается объект',
        );
      }
      final packVariantError = _checkDraftPackVariant(raw, i);
      if (packVariantError != null) {
        return _RecipeDraftInspection.invalid(packVariantError);
      }
      try {
        final variant = RecipePackVariant.fromJson(raw);
        final semanticError = validateRecipePackVariant(variant, allowLegacyFractionalPieces: true);
        if (semanticError != null) {
          return _RecipeDraftInspection.invalid(
            'вариант фасовки №${i + 1}: $semanticError',
          );
        }
        if (!seenPackVariantIds.add(variant.id)) {
          return _RecipeDraftInspection.invalid(
            'вариант фасовки №${i + 1}: повторяется идентификатор',
          );
        }
        parsedPackVariants.add(variant);
      } catch (_) {
        return _RecipeDraftInspection.invalid(
          'вариант фасовки №${i + 1}: не удалось прочитать данные',
        );
      }
    }
  }
  return _RecipeDraftInspection.valid(parsed, parsedPackVariants);
}

String? _checkDraftIngredient(Map<String, dynamic> json, int index) {
  final label = 'ингредиент №${index + 1}';
  return _checkDraftField(
        json,
        label,
        'itemId',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        json,
        label,
        'subRecipeId',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(json, label, 'name', (v) => v is String, 'строка') ??
      _checkDraftField(
        json,
        label,
        'qty',
        (v) => v is num && v.isFinite,
        'число',
      ) ??
      _checkDraftField(json, label, 'unit', (v) => v is String, 'строка') ??
      _checkDraftField(
        json,
        label,
        'lossPercent',
        (v) => v is num && v.isFinite,
        'число',
      ) ??
      _checkDraftField(
        json,
        label,
        'priceCents',
        (v) => v is num && v.isFinite,
        'число',
      ) ??
      _checkDraftField(
        json,
        label,
        'priceUnit',
        (v) => v is String,
        'строка',
      ) ??
      _checkDraftField(
        json,
        label,
        'isPackaging',
        (v) => v is bool,
        'логическое значение',
      );
}

String? _checkDraftPackVariant(Map<String, dynamic> json, int index) {
  final label = 'вариант фасовки №${index + 1}';
  return _checkDraftField(json, label, 'id', (v) => v is String, 'строка') ??
      _checkDraftField(json, label, 'label', (v) => v is String, 'строка') ??
      _checkDraftField(
        json,
        label,
        'qtyOrGrams',
        (v) => v is num && v.isFinite,
        'число',
      ) ??
      _checkDraftField(json, label, 'mode', (v) => v is String, 'строка') ??
      _checkDraftField(
        json,
        label,
        'packagingCents',
        (v) => v is num && v.isFinite,
        'число',
      ) ??
      _checkDraftField(
        json,
        label,
        'priceCents',
        (v) => v is num && v.isFinite,
        'число',
      );
}

String _formatPackVariantQty(double value) {
  if (!value.isFinite) return '0';
  final rounded = (value * 1000).round() / 1000;
  return rounded % 1 == 0
      ? rounded.toInt().toString()
      : rounded
            .toStringAsFixed(3)
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '');
}

/// Проверяет значения варианта фасовки перед сохранением.
/// Возвращает текст ошибки или null, если вариант корректен.
String? validateRecipePackVariant(RecipePackVariant variant, {bool allowLegacyFractionalPieces = false}) {
  if (variant.id.trim().isEmpty) {
    return 'Не удалось определить идентификатор варианта.';
  }
  if (variant.label.trim().isEmpty) {
    return 'Укажите название варианта фасовки.';
  }
  if (variant.mode != 'grams' && variant.mode != 'pieces') {
    return 'Выберите единицу: граммы или штуки.';
  }
  if (!variant.qtyOrGrams.isFinite ||
      variant.qtyOrGrams <= 0 ||
      variant.qtyOrGrams > 1000000) {
    return variant.mode == 'pieces'
        ? 'Укажите количество штук больше нуля и не больше 1 000 000.'
        : 'Укажите вес больше нуля и не больше 1 000 000 г.';
  }
  if (!allowLegacyFractionalPieces && variant.mode == 'pieces' &&
      variant.qtyOrGrams != variant.qtyOrGrams.truncateToDouble()) {
    return 'Количество штук должно быть целым.';
  }
  if (variant.packagingCents < 0 || variant.packagingCents > 1000000000) {
    return 'Укажите стоимость упаковки от 0 до 10 000 000 ₽.';
  }
  final priceCents = variant.priceCents;
  if (priceCents != null && (priceCents < 0 || priceCents > 1000000000)) {
    return 'Укажите цену от 0 до 10 000 000 ₽.';
  }
  return null;
}

/// Отсутствующее или null-значение допустимо (используется значение по умолчанию),
/// неверный тип — ошибка.
String? _checkDraftField(
  Map<String, dynamic> json,
  String label,
  String key,
  bool Function(Object value) isValid,
  String expected,
) {
  final value = json[key];
  if (value == null) return null;
  if (isValid(value)) return null;
  return '$label: поле «$key» имеет неверный тип (ожидается $expected)';
}
