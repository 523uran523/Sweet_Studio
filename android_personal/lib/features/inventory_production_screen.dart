import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/money_format.dart';
import '../core/units.dart';
import '../data/models.dart';
import '../state/studio_store.dart';
import '../theme/soft_atelier.dart';
import '../ui/atelier_widgets.dart';

const Map<MovementKind, String> _movementKindLabels = {
  MovementKind.receipt: 'Приход',
  MovementKind.issue: 'Списание',
  MovementKind.adjustment: 'Корректировка',
  MovementKind.productionIn: 'Выпуск в кладовую',
  MovementKind.productionOut: 'Списание в производство',
  MovementKind.sale: 'Продажа',
};

class InventoryProductionScreen extends StatefulWidget {
  const InventoryProductionScreen({super.key});

  @override
  State<InventoryProductionScreen> createState() =>
      _InventoryProductionScreenState();
}

class _InventoryProductionScreenState extends State<InventoryProductionScreen> {
  int _tab = 0; // 0 = Кладовая, 1 = Закупки, 2 = Производство
  InventoryKind? _kindFilter;
  int _inventorySort = 0;
  String _search = '';

  Future<void> _openNewInventoryItem(BuildContext context) async {
    final store = context.read<StudioStore>();
    final nameCtrl = TextEditingController();
    final minCtrl = TextEditingController(text: '0');
    final costCtrl = TextEditingController(text: '0');
    final densityCtrl = TextEditingController();
    var kind = InventoryKind.raw;
    var unit = 'г';

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Новая позиция кладовой'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Название *'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<InventoryKind>(
                        initialValue: kind,
                        decoration: const InputDecoration(labelText: 'Тип'),
                        items: InventoryKind.values
                            .map(
                              (k) => DropdownMenuItem(
                                value: k,
                                child: Text(
                                  kInventoryKindLabelsRu[k] ?? k.name,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDlg(() => kind = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 90,
                      child: DropdownButtonFormField<String>(
                        initialValue: unit,
                        decoration: const InputDecoration(labelText: 'Ед.'),
                        items: kQtyUnits
                            .map(
                              (u) => DropdownMenuItem(value: u, child: Text(u)),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDlg(() => unit = v);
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
                        controller: minCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Мин. остаток',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Цена за $unit, ₽',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: densityCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Плотность г/мл (для перевода г↔мл)',
                    hintText: 'Например, 1.03 для молока',
                  ),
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
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                final density = double.tryParse(
                  densityCtrl.text.trim().replaceAll(',', '.'),
                );
                await store.saveInventoryItem(
                  InventoryItem(
                    id: newId('inv'),
                    name: nameCtrl.text.trim(),
                    kind: kind,
                    unit: unit,
                    qtyOnHand: 0,
                    minQty:
                        double.tryParse(minCtrl.text.replaceAll(',', '.')) ?? 0,
                    avgCostCents: parseRubToCents(costCtrl.text),
                    density: (density != null && density > 0) ? density : null,
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Создать'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openItemDetails(BuildContext context, String itemId) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Consumer<StudioStore>(
        builder: (ctx, store, _) {
          final item = store.inventoryItems.cast<InventoryItem?>().firstWhere(
            (e) => e!.id == itemId,
            orElse: () => null,
          );
          if (item == null) return const SizedBox.shrink();
          final p = store.palette;
          final curr = store.profile.currencySymbol;
          final lots = store.stockLots
              .where((l) => l.itemId == item.id && l.remainingQty > 0)
              .toList();
          final itemMovements = store.stockMovements
              .where((m) => m.itemId == item.id)
              .toList();

          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    item.name,
                    style: Theme.of(ctx).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'Остаток: ${formatQty(item.qtyOnHand, item.unit)} · ср. цена ${formatMoneyCents(item.avgCostCents, currencySymbol: curr)}/${item.unit}',
                    style: TextStyle(color: p.textMuted),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () =>
                            _showReceiptLotDialog(ctx, store, item),
                        icon: const Icon(Icons.add_box_outlined, size: 18),
                        label: const Text('Приход партии'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _showReconcileDialog(ctx, store, item),
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const Text('Сверка остатка'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Активные партии (порядок FEFO)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  if (lots.isEmpty)
                    Text(
                      'Активных партий нет.',
                      style: TextStyle(color: p.textMuted),
                    )
                  else
                    for (final lot in lots) ...[
                      AtelierCard(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${lot.lotCode} · ${formatQty(lot.remainingQty, lot.unit)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    lot.expiresAt != null &&
                                            lot.expiresAt!.isNotEmpty
                                        ? 'Годен до ${lot.expiresAt}'
                                        : 'Без срока годности',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color:
                                          (lot.expiresAt != null &&
                                              lot.expiresAt!.compareTo(
                                                    todayIsoDate(),
                                                  ) <
                                                  0)
                                          ? p.danger
                                          : p.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  _showWriteOffDialog(ctx, store, lot),
                              child: const Text('Списать'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                  const SizedBox(height: 14),
                  const Text(
                    'История движений',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  if (itemMovements.isEmpty)
                    Text(
                      'Движений по позиции пока нет.',
                      style: TextStyle(color: p.textMuted),
                    )
                  else
                    for (final movement in itemMovements) ...[
                      _buildMovementCard(movement, p, curr),
                      const SizedBox(height: 6),
                    ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showReceiptLotDialog(
    BuildContext context,
    StudioStore store,
    InventoryItem item,
  ) async {
    final qtyCtrl = TextEditingController(text: '1000');
    final costCtrl = TextEditingController(text: '500');
    String? expiresAt = addDaysIso(todayIsoDate(), 14);
    var unit = item.unit;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Приход: ${item.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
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
                    width: 86,
                    child: DropdownButtonFormField<String>(
                      initialValue: unit,
                      items: kQtyUnits
                          .map(
                            (u) => DropdownMenuItem(value: u, child: Text(u)),
                          )
                          .toList(),
                      onChanged: (v) => setDlg(() => unit = v ?? unit),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: costCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Общая стоимость, ₽',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: DateTime.now().add(const Duration(days: 14)),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2035),
                  );
                  if (picked != null) {
                    setDlg(() => expiresAt = todayIsoDate(picked));
                  }
                },
                icon: const Icon(Icons.event, size: 16),
                label: Text('Срок годности: ${expiresAt ?? 'не указан'}'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await store.addStockLotReceipt(
                    itemId: item.id,
                    qty:
                        double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 0,
                    unit: unit,
                    totalCostCents: parseRubToCents(costCtrl.text),
                    expiresAt: expiresAt,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  if (ctx.mounted) showAtelierMessage(ctx, '$e', isError: true);
                }
              },
              child: const Text('Оприходовать'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showWriteOffDialog(
    BuildContext context,
    StudioStore store,
    StockLot lot,
  ) async {
    final qtyCtrl = TextEditingController(text: lot.remainingQty.toString());
    final reasonCtrl = TextEditingController(text: 'Списание брака / срока');
    var markExpired = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Списать партию ${lot.lotCode}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Количество (${lot.unit})',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(labelText: 'Причина'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: markExpired,
                onChanged: (v) => setDlg(() => markExpired = v == true),
                title: const Text('Пометить партию просроченной'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await store.writeOffStockLot(
                    lotId: lot.id,
                    qty:
                        double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 0,
                    reason: reasonCtrl.text,
                    markExpired: markExpired,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  if (ctx.mounted) showAtelierMessage(ctx, '$e', isError: true);
                }
              },
              child: const Text('Списать'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReconcileDialog(
    BuildContext context,
    StudioStore store,
    InventoryItem item,
  ) async {
    final qtyCtrl = TextEditingController(text: item.qtyOnHand.toString());
    final reasonCtrl = TextEditingController(
      text: 'Фактическая инвентаризация',
    );
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Сверка: ${item.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: qtyCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Фактический остаток (${item.unit})',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(labelText: 'Комментарий'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await store.reconcileInventoryItem(
                  itemId: item.id,
                  actualQty:
                      double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 0,
                  reason: reasonCtrl.text,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                if (ctx.mounted) showAtelierMessage(ctx, '$e', isError: true);
              }
            },
            child: const Text('Применить'),
          ),
        ],
      ),
    );
  }

  Future<void> _openNewPurchaseDialog(BuildContext context) async {
    final store = context.read<StudioStore>();
    final supCtrl = TextEditingController(
      text: store.suppliers.isNotEmpty
          ? store.suppliers.first.name
          : 'Кондитерский маркет',
    );
    String? itemId = store.inventoryItems.isNotEmpty
        ? store.inventoryItems.first.id
        : null;
    final itemNameCtrl = TextEditingController(
      text: store.inventoryItems.isNotEmpty
          ? store.inventoryItems.first.name
          : '',
    );
    final qtyCtrl = TextEditingController(text: '1000');
    var unit = store.inventoryItems.isNotEmpty
        ? store.inventoryItems.first.unit
        : 'г';
    final priceCtrl = TextEditingController(text: '950');
    final deliveryCtrl = TextEditingController(text: '0');

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Новая закупка'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: supCtrl,
                  decoration: const InputDecoration(labelText: 'Поставщик *'),
                ),
                const SizedBox(height: 8),
                if (store.inventoryItems.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: itemId,
                    decoration: const InputDecoration(
                      labelText: 'Позиция кладовой',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Новая позиция'),
                      ),
                      ...store.inventoryItems.map(
                        (i) =>
                            DropdownMenuItem(value: i.id, child: Text(i.name)),
                      ),
                    ],
                    onChanged: (v) {
                      setDlg(() {
                        itemId = v;
                        if (v != null) {
                          final inv = store.inventoryItems.firstWhere(
                            (e) => e.id == v,
                          );
                          itemNameCtrl.text = inv.name;
                          unit = inv.unit;
                        }
                      });
                    },
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: itemNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Название товара *',
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Кол-во'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 86,
                      child: DropdownButtonFormField<String>(
                        initialValue: kQtyUnits.contains(unit) ? unit : 'г',
                        items: kQtyUnits
                            .map(
                              (u) => DropdownMenuItem(value: u, child: Text(u)),
                            )
                            .toList(),
                        onChanged: (v) => setDlg(() => unit = v ?? unit),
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
                        decoration: const InputDecoration(
                          labelText: 'Сумма товара, ₽',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: deliveryCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Доставка, ₽',
                        ),
                      ),
                    ),
                  ],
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
              onPressed: () async {
                if (itemNameCtrl.text.trim().isEmpty) return;
                await store.savePurchase(
                  Purchase(
                    id: newId('pur'),
                    supplierName: supCtrl.text.trim(),
                    itemId: itemId,
                    itemName: itemNameCtrl.text.trim(),
                    qty:
                        double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 0,
                    unit: unit,
                    priceCents: parseRubToCents(priceCtrl.text),
                    deliveryCents: parseRubToCents(deliveryCtrl.text),
                    expectedDate: todayIsoDate(),
                    expiresAt: addDaysIso(todayIsoDate(), 21),
                    status: PurchaseStatus.ordered,
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Создать заказ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _receivePurchaseDialog(
    BuildContext context,
    StudioStore store,
    Purchase pItem,
  ) async {
    var payFromAccount = true;
    var accountId = store.accounts.isNotEmpty ? store.accounts.first.id : '';
    final total = pItem.priceCents + pItem.deliveryCents;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Оприходовать закупку'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${pItem.itemName}: ${formatQty(pItem.qty, pItem.unit)} на сумму ${formatMoneyCents(total, currencySymbol: store.profile.currencySymbol)}',
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: payFromAccount,
                onChanged: (v) => setDlg(() => payFromAccount = v == true),
                title: const Text('Списать оплату со счёта кассы'),
              ),
              if (payFromAccount && store.accounts.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: accountId,
                  decoration: const InputDecoration(labelText: 'Счёт оплаты'),
                  items: store.accounts
                      .map(
                        (a) =>
                            DropdownMenuItem(value: a.id, child: Text(a.name)),
                      )
                      .toList(),
                  onChanged: (v) => setDlg(() => accountId = v ?? accountId),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await store.receivePurchase(
                    purchaseId: pItem.id,
                    accountId: accountId.isNotEmpty ? accountId : null,
                    payFromAccount: payFromAccount,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  if (ctx.mounted) showAtelierMessage(ctx, '$e', isError: true);
                }
              },
              child: const Text('Оприходовать'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openProductionDialog(BuildContext context) async {
    final store = context.read<StudioStore>();
    if (store.recipes.isEmpty) {
      showAtelierMessage(context, 'Сначала создайте рецепт.', isError: true);
      return;
    }
    var recipeId = store.recipes.first.id;
    final plannedCtrl = TextEditingController(
      text: store.recipes.first.yieldGrams.round().toString(),
    );
    final actualCtrl = TextEditingController(
      text: store.recipes.first.yieldGrams.round().toString(),
    );
    String expiresAt = addDaysIso(todayIsoDate(), 3);

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Новый выпуск по рецепту'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: recipeId,
                  decoration: const InputDecoration(labelText: 'Рецепт'),
                  items: store.recipes
                      .map(
                        (r) =>
                            DropdownMenuItem(value: r.id, child: Text(r.title)),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    final rec = store.recipes.firstWhere((e) => e.id == v);
                    setDlg(() {
                      recipeId = v;
                      plannedCtrl.text = rec.yieldGrams.round().toString();
                      actualCtrl.text = rec.yieldGrams.round().toString();
                    });
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: plannedCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'План закладки, г',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: actualCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Фактический выход, г',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: DateTime.now().add(const Duration(days: 3)),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) {
                      setDlg(() => expiresAt = todayIsoDate(picked));
                    }
                  },
                  icon: const Icon(Icons.event, size: 16),
                  label: Text('Срок годности: $expiresAt'),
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
              onPressed: () async {
                try {
                  final planned =
                      double.tryParse(plannedCtrl.text.replaceAll(',', '.')) ??
                      0;
                  final actual =
                      double.tryParse(actualCtrl.text.replaceAll(',', '.')) ??
                      0;
                  if (!actual.isFinite || actual <= 0) {
                    throw StateError(
                      'Фактический выход должен быть больше нуля.',
                    );
                  }
                  final preview = await store.previewProductionRun(
                    recipeId: recipeId,
                    plannedGrams: planned,
                  );
                  if (!ctx.mounted) return;
                  final shortage = preview.any(
                    (p) => p.availableQty + 1e-6 < p.requiredQty,
                  );
                  final confirmed = await showDialog<bool>(
                    context: ctx,
                    builder: (dialogCtx) => AlertDialog(
                      title: const Text('Проверка перед выпуском'),
                      content: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Оценка по текущим остаткам. При проведении остатки проверяются повторно.',
                            ),
                            for (final need in preview) ...[
                              const SizedBox(height: 12),
                              Text(
                                '${need.item.name}: нужно ${formatQty(need.requiredQty, need.item.unit)}, доступно ${formatQty(need.availableQty, need.item.unit)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (need.availableQty + 1e-6 < need.requiredQty)
                                Text(
                                  'Не хватает ${formatQty(need.requiredQty - need.availableQty, need.item.unit)}',
                                  style: TextStyle(
                                    color: Theme.of(dialogCtx)
                                        .colorScheme
                                        .error,
                                  ),
                                ),
                              if (need.expiredCount > 0)
                                Text(
                                  'Просроченных партий исключено: ${need.expiredCount}',
                                ),
                              for (final allocation in need.allocations)
                                Text(
                                  '${allocation.lot.lotCode}: ${formatQty(allocation.qty, need.item.unit)} — ${formatMoneyCents(allocation.costCents, currencySymbol: store.profile.currencySymbol)}',
                                ),
                            ],
                            const SizedBox(height: 12),
                            Text(
                              '${shortage ? 'Стоимость доступного сырья (неполная)' : 'Оценка сырья'}: ${formatMoneyCents(preview.fold<int>(0, (sum, p) => sum + p.costCents), currencySymbol: store.profile.currencySymbol)}',
                            ),
                          ],
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogCtx, false),
                          child: const Text('Назад'),
                        ),
                        if (!shortage)
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogCtx, true),
                            child: const Text('Подтвердить выпуск'),
                          ),
                      ],
                    ),
                  );
                  if (confirmed != true || !ctx.mounted) return;
                  await store.completeProductionRun(
                    recipeId: recipeId,
                    plannedGrams: planned,
                    actualGrams: actual,
                    expiresAt: expiresAt,
                  );
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    showAtelierMessage(
                      context,
                      'Выпуск проведён: сырьё списано, партия оприходована.',
                    );
                  }
                } catch (e) {
                  if (ctx.mounted) showAtelierMessage(ctx, '$e', isError: true);
                }
              },
              child: const Text('Провести выпуск'),
            ),
          ],
        ),
      ),
    );
  }

  String _formatMovementDate(String iso) {
    final parsed = DateTime.tryParse(iso);
    if (parsed != null) {
      final local = parsed.isUtc ? parsed.toLocal() : parsed;
      String two(int value) => value.toString().padLeft(2, '0');
      final date = '${two(local.day)}.${two(local.month)}.${local.year}';
      return iso.contains('T')
          ? '$date ${two(local.hour)}:${two(local.minute)}'
          : date;
    }
    final dateOnly = iso.length >= 10 ? iso.substring(0, 10) : iso;
    final parts = dateOnly.split('-');
    if (parts.length == 3) return '${parts[2]}.${parts[1]}.${parts[0]}';
    return dateOnly;
  }

  String _movementSign(StockMovement movement) {
    switch (movement.kind) {
      case MovementKind.receipt:
      case MovementKind.productionIn:
        return '+';
      case MovementKind.issue:
      case MovementKind.productionOut:
      case MovementKind.sale:
        return '−';
      case MovementKind.adjustment:
        // The stored adjustment quantity is unsigned and the free-text reason
        // is not a reliable indicator of direction.
        return '';
    }
  }

  IconData _movementIcon(MovementKind kind) {
    switch (kind) {
      case MovementKind.receipt:
        return Icons.add_box_outlined;
      case MovementKind.issue:
        return Icons.remove_circle_outline;
      case MovementKind.adjustment:
        return Icons.tune;
      case MovementKind.productionIn:
        return Icons.inventory_2_outlined;
      case MovementKind.productionOut:
        return Icons.outbox_outlined;
      case MovementKind.sale:
        return Icons.shopping_bag_outlined;
    }
  }

  Widget _buildMovementCard(
    StockMovement movement,
    AtelierPalette p,
    String curr,
  ) {
    final sign = _movementSign(movement);
    final Color color = sign == '+'
        ? p.success
        : sign == '−'
        ? p.danger
        : p.textMuted;
    final label = _movementKindLabels[movement.kind] ?? movement.kind.name;
    final qtyPrefix = sign.isEmpty ? '' : '$sign ';
    final qty = '$qtyPrefix${formatQty(movement.qty, movement.unit)}';
    final details = <String>[
      if (movement.reason != null && movement.reason!.trim().isNotEmpty)
        movement.reason!.trim(),
      if (movement.totalCents > 0)
        formatMoneyCents(movement.totalCents, currencySymbol: curr),
      if (movement.occurredAt.isNotEmpty)
        _formatMovementDate(movement.occurredAt),
    ].join(' · ');

    return AtelierCard(
      padding: const EdgeInsets.all(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_movementIcon(movement.kind), size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  movement.itemName,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '$label · $qty',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                if (details.isNotEmpty)
                  Text(
                    details,
                    style: TextStyle(fontSize: 11, color: p.textMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmReverseProduction(
    BuildContext context,
    StudioStore store,
    ProductionRun run,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Сторнировать выпуск?'),
        content: Text(
          'Выпуск «${run.recipeTitle}» будет отменён: готовая партия спишется, '
          'а сырьё вернётся на склад по партиям. Отменить это действие нельзя.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сторнировать'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await store.reverseProductionRun(run.id);
      if (context.mounted) {
        showAtelierMessage(context, 'Выпуск сторнирован, сырьё возвращено.');
      }
    } catch (e) {
      if (context.mounted) {
        showAtelierMessage(context, '$e', isError: true);
      }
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
                    child: InputDecorator(
                      decoration: InputDecoration(isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: BorderSide(color: p.border)), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: BorderSide(color: p.primary))),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          borderRadius: BorderRadius.circular(24),
                          isDense: true,
                          value: _tab,
                          isExpanded: true,
                          items: const [
                            DropdownMenuItem(
                              value: 0,
                              child: Text(
                                'Кладовая',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            DropdownMenuItem(
                              value: 1,
                              child: Text(
                                'Закупки',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            DropdownMenuItem(
                              value: 2,
                              child: Text(
                                'Выпуск',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _tab = value);
                          },
                        ),
                      ),
                    ),
                  ),
                  if (_tab == 0)
                    IconButton(
                      tooltip: 'Правила списания',
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('Правила списания'),
                          content: const Text('Сначала расходуются партии с ближайшим сроком годности. Просроченные партии и отрицательные остатки не используются.'),
                          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Понятно'))],
                        ),
                      ),
                    ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: () {
                      if (_tab == 0) {
                        _openNewInventoryItem(context);
                      } else if (_tab == 1) {
                        _openNewPurchaseDialog(context);
                      } else {
                        _openProductionDialog(context);
                      }
                    },
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              if (_tab == 0) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Поиск...',
                          prefixIcon: Icon(Icons.search, size: 18),
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _search = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 135,
                      child: InputDecorator(
                        decoration: InputDecoration(isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: BorderSide(color: p.border)), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: BorderSide(color: p.primary))),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                          borderRadius: BorderRadius.circular(24),
                          isDense: true,
                            value: _kindFilter?.index ?? -1,
                            isExpanded: true,
                            items: [
                              const DropdownMenuItem(
                                value: -1,
                                child: Text(
                                  'Все',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              for (final kind in InventoryKind.values)
                                DropdownMenuItem(
                                  value: kind.index,
                                  child: Text(
                                    kInventoryKindLabelsRu[kind] ?? kind.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                setState(
                                  () => _kindFilter = value == -1
                                      ? null
                                      : InventoryKind.values[value],
                                );
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                    PopupMenuButton<int>(
                      tooltip: 'Сортировка кладовой',
                      clipBehavior: Clip.antiAlias,
                      initialValue: _inventorySort,
                      onSelected: (value) => setState(() => _inventorySort = value),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 0, child: Text('Без сортировки')),
                        PopupMenuItem(value: 1, child: Text('Срок: сначала ближайший')),
                        PopupMenuItem(value: 2, child: Text('Срок: сначала дальний')),
                        PopupMenuItem(value: 3, child: Text('Цена: по возрастанию')),
                        PopupMenuItem(value: 4, child: Text('Цена: по убыванию')),
                        PopupMenuItem(value: 5, child: Text('По категории')),
                      ],
                      icon: const Icon(Icons.sort),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: _tab == 0
              ? _buildInventoryTab(context, store, p, curr)
              : _tab == 1
              ? _buildPurchasesTab(context, store, p, curr)
              : _buildProductionTab(context, store, p, curr),
        ),
      ],
    );
  }

  Widget _buildInventoryTab(
    BuildContext context,
    StudioStore store,
    dynamic p,
    String curr,
  ) {
    final q = _search.trim().toLowerCase();
    final filtered = store.inventoryItems.where((it) {
      if (_kindFilter != null && it.kind != _kindFilter) return false;
      if (q.isNotEmpty && !it.name.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
    final nearestExpiry = <String, String>{};
    for (final lot in store.stockLots) {
      final date = lot.expiresAt;
      if (lot.status != StockLotStatus.active || lot.remainingQty <= 0 ||
          date == null || DateTime.tryParse(date) == null) {
        continue;
      }
      final current = nearestExpiry[lot.itemId];
      if (current == null || date.compareTo(current) < 0) nearestExpiry[lot.itemId] = date;
    }
    if (_inventorySort != 0) {
      filtered.sort((a, b) {
        var result = 0;
        if (_inventorySort == 1 || _inventorySort == 2) {
          final left = nearestExpiry[a.id];
          final right = nearestExpiry[b.id];
          if (left == null || right == null) {
            result = left == right ? 0 : (left == null ? 1 : -1);
          } else {
            result = left.compareTo(right) * (_inventorySort == 1 ? 1 : -1);
          }
        } else if (_inventorySort == 3 || _inventorySort == 4) {
          result = a.avgCostCents.compareTo(b.avgCostCents) * (_inventorySort == 3 ? 1 : -1);
        } else {
          final left = (a.category?.trim().isNotEmpty == true ? a.category! : kInventoryKindLabelsRu[a.kind] ?? '').toLowerCase();
          final right = (b.category?.trim().isNotEmpty == true ? b.category! : kInventoryKindLabelsRu[b.kind] ?? '').toLowerCase();
          result = left.compareTo(right);
        }
        return result != 0 ? result : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: [
        if (filtered.isEmpty)
          EmptyAtelierState(
            icon: Icons.inventory_2_outlined,
            title: 'В кладовой пока пусто',
            description: '',
            actionLabel: 'Добавить позицию',
            onAction: () => _openNewInventoryItem(context),
          )
        else
          for (final it in filtered) ...[
            AtelierCard(
              onTap: () => _openItemDetails(context, it.id),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          it.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${kInventoryKindLabelsRu[it.kind]} · ср. ${formatMoneyCents(it.avgCostCents, currencySymbol: curr)}/${it.unit}',
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                        if ((_inventorySort == 1 || _inventorySort == 2) && nearestExpiry[it.id] != null)
                          Text('Годен до: ${nearestExpiry[it.id]}', style: TextStyle(fontSize: 12, color: p.textMuted)),
                        if (_inventorySort == 5 && it.category?.trim().isNotEmpty == true)
                          Text('Категория: ${it.category}', style: TextStyle(fontSize: 12, color: p.textMuted)),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        formatQty(it.qtyOnHand, it.unit),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: (it.minQty > 0 && it.qtyOnHand <= it.minQty)
                              ? p.danger
                              : p.textPrimary,
                        ),
                      ),
                      if (it.minQty > 0 && it.qtyOnHand <= it.minQty)
                        StatusBadge(label: 'Мало', color: p.danger),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(
              child: Text(
                'История движений',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (store.stockMovements.isNotEmpty)
              Text(
                '${store.stockMovements.length}',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (store.stockMovements.isEmpty)
          Text(
            'Движений по кладовой пока нет.',
            style: TextStyle(color: p.textMuted),
          )
        else
          for (final movement in store.stockMovements) ...[
            _buildMovementCard(movement, p, curr),
            const SizedBox(height: 6),
          ],
      ],
    );
  }

  Widget _buildPurchasesTab(
    BuildContext context,
    StudioStore store,
    dynamic p,
    String curr,
  ) {
    if (store.purchases.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          EmptyAtelierState(
            icon: Icons.local_shipping_outlined,
            title: 'Закупок пока нет',
            description: 'Планируйте закупки у поставщиков и оприходуйте партии на склад в 1 действие без задвоения расхода.',
            actionLabel: 'Новая закупка',
            onAction: () => _openNewPurchaseDialog(context),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: store.purchases.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final pur = store.purchases[i];
        final total = pur.priceCents + pur.deliveryCents;
        return AtelierCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${pur.itemName} (${formatQty(pur.qty, pur.unit)})',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${pur.supplierName} · ${formatMoneyCents(total, currencySymbol: curr)}',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
              if (pur.status != PurchaseStatus.received)
                FilledButton.tonal(
                  onPressed: () => _receivePurchaseDialog(ctx, store, pur),
                  child: const Text('Оприходовать'),
                )
              else
                StatusBadge(label: 'Оприходовано', color: p.success),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProductionTab(
    BuildContext context,
    StudioStore store,
    dynamic p,
    String curr,
  ) {
    if (store.productionRuns.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          EmptyAtelierState(
            icon: Icons.bakery_dining_outlined,
            title: 'Производственных выпусков нет',
            description: 'Проведите выпуск полуфабриката или готового изделия: сырьё спишется по FEFO, а готовая партия появится в кладовой.',
            actionLabel: 'Провести выпуск',
            onAction: () => _openProductionDialog(context),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: store.productionRuns.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final run = store.productionRuns[i];
        return AtelierCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      run.recipeTitle,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Выход ${run.actualGrams.round()} г (план ${run.plannedGrams.round()} г) · себест. ${formatMoneyCents(run.totalCostCents, currencySymbol: curr)}',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
              if (run.status == ProductionStatus.completed)
                TextButton(
                  onPressed: () => _confirmReverseProduction(ctx, store, run),
                  child: const Text('Сторно'),
                )
              else
                StatusBadge(label: 'Сторнирован', color: p.danger),
            ],
          ),
        );
      },
    );
  }
}
