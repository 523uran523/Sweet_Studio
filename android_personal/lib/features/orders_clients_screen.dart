import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/money_format.dart';
import '../core/orders_core.dart';
import '../core/pack_variant_core.dart';
import '../core/pdf_exporter.dart';
import '../data/draft_storage.dart';
import '../data/models.dart';
import '../state/studio_store.dart';
import '../ui/atelier_widgets.dart';
import '../ui/damaged_draft_dialog.dart';

class OrdersClientsScreen extends StatefulWidget {
  const OrdersClientsScreen({super.key});

  @override
  State<OrdersClientsScreen> createState() => _OrdersClientsScreenState();
}

class _OrdersClientsScreenState extends State<OrdersClientsScreen> {
  int _tab = 0; // 0 = Заказы, 1 = Клиенты
  int _orderFilter = 0; // 0 = Все, 1 = Активные, 2 = Готовые, 3 = Завершённые
  String _search = '';
  final Set<String> _depositPaymentAttempts = <String>{};
  bool _orderOpeningScheduled = false;

  Future<void> _openOrderEditor(BuildContext context, {Order? existing}) async {
    final store = context.read<StudioStore>();
    Map<String, dynamic>? savedDraft;
    String? originalDraftRaw;
    if (existing == null) {
      Future<bool> discardDamagedDraft(String original) async {
        if (!context.mounted || !await confirmDiscardDamagedDraft(context, label: 'заказа')) return false;
        try {
          if (!await store.drafts.clearIfUnchanged(DraftStorage.orderDraftKey, original)) {
            if (context.mounted) showAtelierMessage(context, 'Черновик изменился. Он не был удалён.', isError: true);
            return false;
          }
          return true;
        } catch (_) {
          if (context.mounted) {
            showAtelierMessage(context, 'Не удалось удалить черновик заказа. Он сохранён.', isError: true);
          }
          return false;
        }
      }

      try {
        final contents = await store.drafts.loadContents(DraftStorage.orderDraftKey);
        savedDraft = contents?.json;
        originalDraftRaw = contents?.raw;
      } on FormatException catch (error) {
        final original = error.source;
        if (original is! String || !await discardDamagedDraft(original)) return;
      } catch (_) {
        if (context.mounted) showAtelierMessage(context, 'Не удалось открыть черновик заказа.', isError: true);
        return;
      }
      if (savedDraft != null) {
        try {
          for (final key in ['clientId', 'clientName', 'orderNumber', 'dueDate',
              'deliveryAddress', 'wishes', 'allergens', 'editorOrderId']) {
            if (savedDraft[key] != null && savedDraft[key] is! String) {
              throw const FormatException('Некорректное поле черновика');
            }
          }
          final discount = savedDraft['discountCents'];
          if (discount != null && (discount is! num || !discount.isFinite)) {
            throw const FormatException('Некорректная скидка');
          }
          final draftItems = savedDraft['items'];
          if (draftItems != null) {
            if (draftItems is! List || draftItems.any((e) => e is! Map<String, dynamic>)) {
              throw const FormatException('Некорректные позиции');
            }
            for (final item in draftItems) {
              try {
                OrderItem.fromJson(item as Map<String, dynamic>);
              } catch (_) {
                throw const FormatException('Некорректная позиция');
              }
            }
          }
        } on FormatException {
          if (originalDraftRaw == null || !await discardDamagedDraft(originalDraftRaw)) return;
          savedDraft = null;
        }
      }
      if (savedDraft != null) {
        try {
          final id = savedDraft['editorOrderId'] as String?;
          if (id != null && (await store.db.getOrders()).any((order) => order.id == id)) {
            if (!context.mounted) return;
            final discard = await showDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Заказ уже сохранён'),
                content: const Text('Черновик относится к существующему заказу. Сначала проверьте его в списке: в черновике могут остаться изменения. Удалить черновик и начать новый заказ?'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
                  TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Удалить черновик')),
                ],
              ),
            );
            if (discard != true) return;
            if (originalDraftRaw == null || !await store.drafts.clearIfUnchanged(DraftStorage.orderDraftKey, originalDraftRaw)) {
              if (context.mounted) showAtelierMessage(context, 'Черновик изменился. Он не был удалён.', isError: true);
              return;
            }
            savedDraft = null;
          }
        } catch (_) {
          if (context.mounted) showAtelierMessage(context, 'Не удалось проверить черновик заказа.', isError: true);
          return;
        }
      }
    }

    String clientId = existing?.clientId ??
        (savedDraft?['clientId'] as String? ??
            (store.clients.isNotEmpty ? store.clients.first.id : ''));
    final clientNameCtrl = TextEditingController(
      text: existing?.clientName ??
          (savedDraft?['clientName'] as String? ??
              (store.clients.isNotEmpty ? store.clients.first.name : '')),
    );
    final orderNumberCtrl = TextEditingController(
      text: existing?.orderNumber ??
          (savedDraft?['orderNumber'] as String? ??
              '№${store.orders.length + 101}'),
    );
    var dueDate = existing?.dueDate ??
        (savedDraft?['dueDate'] as String? ?? addDaysIso(todayIsoDate(), 2));
    final addressCtrl = TextEditingController(
      text: existing?.deliveryAddress ??
          (savedDraft?['deliveryAddress'] as String? ?? ''),
    );
    final wishesCtrl = TextEditingController(
      text: existing?.wishes ?? (savedDraft?['wishes'] as String? ?? ''),
    );
    final allergensCtrl = TextEditingController(
      text: existing?.allergens ?? (savedDraft?['allergens'] as String? ?? ''),
    );
    final discountCtrl = TextEditingController(
      text: centsToRubInput(existing?.discountCents ??
          ((savedDraft?['discountCents'] as num?)?.toInt() ?? 0)),
    );
    var status = existing?.status ?? OrderStatus.confirmed;
    final editorOrderId = existing?.id ?? (savedDraft?['editorOrderId'] as String?) ?? newId('ord');
    var savingOrder = false;

    List<OrderItem> items = existing != null
        ? List<OrderItem>.from(getOrderItemsNormalized(existing))
        : (savedDraft?['items'] is List
            ? (savedDraft!['items'] as List)
                .whereType<Map<String, dynamic>>()
                .map(OrderItem.fromJson)
                .toList()
            : <OrderItem>[]);

    if (items.isEmpty && store.recipes.isNotEmpty && existing == null && savedDraft == null) {
      final firstRec = store.recipes.first;
      items.add(
        OrderItem(
          id: newId('oi'),
          recipeId: firstRec.id,
          recipeTitle: firstRec.title,
          qty: 1,
          weightGrams: firstRec.yieldGrams,
          priceCents: firstRec.recommendedPriceCents,
          costCents: firstRec.costCents,
        ),
      );
    }

    Map<String, dynamic> draftData() => {
        'editorOrderId': editorOrderId,
        'clientId': clientId,
        'clientName': clientNameCtrl.text,
        'orderNumber': orderNumberCtrl.text,
        'dueDate': dueDate,
        'deliveryAddress': addressCtrl.text,
        'wishes': wishesCtrl.text,
        'allergens': allergensCtrl.text,
        'discountCents': parseRubToCents(discountCtrl.text),
        'items': items.map((e) => e.toJson()).toList(),
      };

    void persistDraft() {
      if (existing != null || savingOrder) return;
      unawaited(store.drafts.saveJson(DraftStorage.orderDraftKey, draftData()).catchError((Object _) {
        if (context.mounted) {
          showAtelierMessage(context, 'Не удалось сохранить черновик заказа.', isError: true);
        }
      }));
    }

    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final totals = computeOrderItemsTotals(items);
          final discount = parseRubToCents(discountCtrl.text);
          final finalPrice =
              (totals.basePriceCents - discount) < 0 ? 0 : (totals.basePriceCents - discount);

          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: AbsorbPointer(
              absorbing: savingOrder,
              child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          existing == null ? 'Новый заказ' : 'Редактировать заказ',
                          style: Theme.of(ctx)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (existing == null && savedDraft != null)
                        TextButton(
                          onPressed: () async {
                            await store.drafts.clearKey(DraftStorage.orderDraftKey);
                            clientNameCtrl.clear();
                            addressCtrl.clear();
                            wishesCtrl.clear();
                            allergensCtrl.clear();
                            discountCtrl.text = '0';
                            setModalState(() => items = []);
                          },
                          child: const Text('Сбросить черновик'),
                        ),
                    ],
                  ),
                  if (existing == null && savedDraft != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'Черновик восстановлен автоматически — сохраняется на устройстве при каждом изменении.',
                        style: TextStyle(fontSize: 12, color: store.palette.primary),
                      ),
                    ),
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: orderNumberCtrl,
                          decoration: const InputDecoration(labelText: 'Номер'),
                          onChanged: (_) => persistDraft(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: DateTime.tryParse(dueDate) ?? DateTime.now(),
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setModalState(() => dueDate = todayIsoDate(picked));
                              persistDraft();
                            }
                          },
                          icon: const Icon(Icons.event, size: 16),
                          label: Text('Выдача: $dueDate'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (store.clients.isNotEmpty)
                    DropdownButtonFormField<String>(
                      initialValue:
                          store.clients.any((c) => c.id == clientId) ? clientId : '',
                      decoration: const InputDecoration(labelText: 'Клиент из базы'),
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem(
                            value: '', child: Text('Указать вручную', overflow: TextOverflow.ellipsis)),
                        ...store.clients.map((c) => DropdownMenuItem(
                              value: c.id,
                              child: Text(c.name, overflow: TextOverflow.ellipsis),
                            )),
                      ],
                      onChanged: (v) {
                        setModalState(() {
                          clientId = v ?? '';
                          final found = store.clients
                              .cast<Client?>()
                              .firstWhere((c) => c!.id == clientId, orElse: () => null);
                          if (found != null) {
                            clientNameCtrl.text = found.name;
                            if ((found.address ?? '').isNotEmpty &&
                                addressCtrl.text.isEmpty) {
                              addressCtrl.text = found.address!;
                            }
                            if ((found.allergens ?? '').isNotEmpty &&
                                allergensCtrl.text.isEmpty) {
                              allergensCtrl.text = found.allergens!;
                            }
                          }
                        });
                        persistDraft();
                      },
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: clientNameCtrl,
                    decoration: const InputDecoration(labelText: 'Имя заказчика *'),
                    onChanged: (_) => persistDraft(),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'Позиции заказа',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          final defaultRec = store.recipes.isNotEmpty
                              ? store.recipes.first
                              : null;
                          setModalState(() {
                            items.add(
                              OrderItem(
                                id: newId('oi'),
                                recipeId: defaultRec?.id ?? '',
                                recipeTitle: defaultRec?.title ?? 'Десерт на заказ',
                                qty: 1,
                                weightGrams: defaultRec?.yieldGrams ?? 1000,
                                priceCents: defaultRec?.recommendedPriceCents ?? 350000,
                                costCents: defaultRec?.costCents ?? 180000,
                              ),
                            );
                          });
                          persistDraft();
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Добавить позицию'),
                      ),
                    ],
                  ),
                  for (var idx = 0; idx < items.length; idx++) ...[
                    _OrderItemRowEditor(
                      key: ValueKey(items[idx].id),
                      item: items[idx],
                      recipes: store.recipes,
                      inventory: store.inventoryItems,
                      currency: store.profile.currencySymbol,
                      onChanged: (next) {
                        setModalState(() => items[idx] = next);
                        persistDraft();
                      },
                      onRemove: () {
                        setModalState(() => items.removeAt(idx));
                        persistDraft();
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: discountCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Скидка (₽)'),
                          onChanged: (_) {
                            setModalState(() {});
                            persistDraft();
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<OrderStatus>(
                          initialValue: status,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Статус'),
                          items: OrderStatus.values
                              .map((s) => DropdownMenuItem(
                                    value: s,
                                    child: Text(kOrderStatusLabelsRu[s] ?? s.name,
                                        maxLines: 1, overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setModalState(() => status = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(labelText: 'Доставка / Самовывоз'),
                    onChanged: (_) => persistDraft(),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: wishesCtrl,
                    decoration: const InputDecoration(labelText: 'Пожелания и надпись'),
                    onChanged: (_) => persistDraft(),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: allergensCtrl,
                    decoration: const InputDecoration(labelText: 'Аллергены'),
                    onChanged: (_) => persistDraft(),
                  ),
                  const SizedBox(height: 12),
                  AtelierCard(
                    color: store.palette.surfaceAlt,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Вес / объём: ${totals.totalWeightGrams.round()} г'),
                        Text(
                          'Себест.: ${formatMoneyCents(totals.baseCostCents, currencySymbol: store.profile.currencySymbol)}',
                        ),
                        const SizedBox(height: 4),
                        const Text('Итого по заказу:', style: TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                          formatMoneyCents(finalPrice, currencySymbol: store.profile.currencySymbol),
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: store.palette.primary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: savingOrder ? null : () async {
                      if (clientNameCtrl.text.trim().isEmpty || items.isEmpty) {
                        showAtelierMessage(
                          ctx,
                          'Укажите заказчика и хотя бы одну позицию.',
                          isError: true,
                        );
                        return;
                      }
                      final existingItemIds = existing == null
                          ? const <String>{}
                          : getOrderItemsNormalized(existing)
                              .map((e) => e.id)
                              .toSet();
                      late final List<OrderItem> savedItems;
                      try {
                        savedItems = ensureOrderItemSnapshots(
                          items: items,
                          recipes: store.recipes,
                          existingItemIds: existingItemIds,
                          isNewOrder: existing == null,
                        );
                      } on StateError catch (error) {
                        showAtelierMessage(ctx, error.message, isError: true);
                        return;
                      }
                      FocusScope.of(ctx).unfocus();
                      setModalState(() => savingOrder = true);
                      if (existing == null) {
                        try {
                          // Persist the stable ID before committing, so a failed clear
                          // cannot turn the same draft into a second order.
                          await store.drafts.saveJson(DraftStorage.orderDraftKey, draftData());
                        } catch (_) {
                          if (ctx.mounted) {
                            setModalState(() => savingOrder = false);
                            showAtelierMessage(ctx, 'Не удалось защитить черновик. Заказ не сохранён.', isError: true);
                          }
                          return;
                        }
                      }
                      final summaryTitle = buildOrderSummaryTitle(savedItems);
                      final ord = Order(
                        id: editorOrderId,
                        orderNumber: orderNumberCtrl.text.trim().isEmpty
                            ? '№${store.orders.length + 101}'
                            : orderNumberCtrl.text.trim(),
                        title: summaryTitle,
                        clientId: clientId.isNotEmpty ? clientId : null,
                        clientName: clientNameCtrl.text.trim(),
                        items: savedItems,
                        recipeId: savedItems.first.recipeId,
                        recipeTitle: savedItems.first.recipeTitle,
                        weightGrams: totals.totalWeightGrams,
                        priceCents: finalPrice,
                        costCents: totals.baseCostCents,
                        prepaymentCents: existing?.prepaymentCents ?? 0,
                        paidCents: existing?.paidCents ?? 0,
                        discountCents: discount,
                        status: status,
                        dueDate: dueDate,
                        deliveryAddress: addressCtrl.text.trim(),
                        wishes: wishesCtrl.text.trim(),
                        allergens: allergensCtrl.text.trim(),
                        stockDeducted: existing?.stockDeducted ?? false,
                        favorite: existing?.favorite ?? false,
                        createdAt: existing?.createdAt ??
                            DateTime.now().toIso8601String(),
                      );
                      try {
                        await store.saveOrder(ord);
                      } catch (_) {
                        if (ctx.mounted) {
                          if (existing != null) setModalState(() => savingOrder = false);
                          showAtelierMessage(ctx, 'Результат сохранения неизвестен. Закройте форму и проверьте список заказов; черновик сохранён.', isError: true);
                        }
                        return;
                      }
                      if (existing == null) {
                        try {
                          await store.drafts.clearKey(DraftStorage.orderDraftKey);
                        } catch (_) {
                          if (ctx.mounted) {
                            showAtelierMessage(ctx, 'Заказ сохранён, но черновик не удалось очистить.', isError: true);
                          }
                        }
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: Text(existing == null ? 'Сохранить заказ' : 'Обновить заказ'),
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

  Future<void> _openOrderDetails(BuildContext context, String orderId) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Consumer<StudioStore>(
        builder: (ctx, store, _) {
          final order = store.orders
              .cast<Order?>()
              .firstWhere((o) => o!.id == orderId, orElse: () => null);
          if (order == null) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Заказ удалён.'),
            );
          }
          final p = store.palette;
          final curr = store.profile.currencySymbol;
          final items = getOrderItemsNormalized(order);
          final hasLegacyItems =
              items.any((it) => it.recipeSnapshot == null && !it.hasCorruptRecipeSnapshot);
          final hasCorruptItems = items.any((it) => it.hasCorruptRecipeSnapshot);
          final hasCorruptPackaging =
              items.any((it) => it.hasCorruptPackagingLines);
          final stockWriteOffBlocked = hasCorruptItems || hasCorruptPackaging;
          final client = order.clientId != null
              ? store.clients
                  .cast<Client?>()
                  .firstWhere((c) => c!.id == order.clientId, orElse: () => null)
              : null;

          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${order.orderNumber} · ${order.clientName}',
                          style: Theme.of(ctx)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: order.stockDeducted || order.paidCents > 0 || store.moneyTransactions.any((tx) => tx.orderId == order.id)
                            ? 'Редактирование недоступно после списания или оплаты'
                            : 'Редактировать',
                        onPressed: order.stockDeducted || order.paidCents > 0 || store.moneyTransactions.any((tx) => tx.orderId == order.id) ? null : () {
                          Navigator.pop(ctx);
                          _openOrderEditor(context, existing: order);
                        },
                        icon: const Icon(Icons.edit_outlined),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      StatusBadge(
                        label: kOrderStatusLabelsRu[order.status] ?? '',
                        color: p.primary,
                      ),
                      if (order.dueDate != null && order.dueDate!.isNotEmpty)
                        StatusBadge(label: 'Выдача: ${order.dueDate}', color: p.secondary),
                      StatusBadge(
                        label: order.stockDeducted
                            ? 'Склад списан'
                            : 'Склад не списан',
                        color: order.stockDeducted ? p.success : p.warning,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  AtelierCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Состав заказа',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                            ),
                            IconButton(
                              tooltip: 'О составе заказа',
                              icon: Icon(Icons.info_outline, size: 18, color: p.secondary),
                              onPressed: () => showDialog<void>(
                                context: ctx,
                                builder: (dialogContext) => AlertDialog(
                                  title: const Text('Состав заказа'),
                                  content: const Text('Цены зафиксированы на момент создания заказа.'),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(dialogContext),
                                      child: const Text('Понятно'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (hasLegacyItems) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Есть позиции без снимка состава: для них при списании будет использован текущий рецепт.',
                            style: TextStyle(fontSize: 11, color: p.warning),
                          ),
                        ],
                        if (hasCorruptItems) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Снимок состава повреждён. Списание заблокировано; восстановите заказ из исправной копии.',
                            style: TextStyle(fontSize: 11, color: p.warning),
                          ),
                        ],
                        if (hasCorruptPackaging) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Снимок упаковки повреждён. Списание заблокировано; восстановите заказ из исправной копии.',
                            style: TextStyle(fontSize: 11, color: p.warning),
                          ),
                        ],
                        const SizedBox(height: 8),
                        for (final it in items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${it.recipeTitle} × ${it.qty} (${(it.weightGrams * it.qty).round()} г)'
                                    '${it.hasCorruptRecipeSnapshot ? ' · снимок повреждён' : it.recipeSnapshot != null ? ' · снимок v${it.recipeSnapshot!.version}' : ' · текущий рецепт'}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                                Text(
                                  formatMoneyCents(it.priceCents * it.qty,
                                      currencySymbol: curr),
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        const Divider(),
                        Wrap(
                          spacing: 16,
                          runSpacing: 6,
                          children: [
                            for (final value in [
                              ('Итого', order.priceCents),
                              ('Оплачено', order.paidCents),
                              ('Долг', order.balanceDueCents),
                            ])
                              Text.rich(TextSpan(children: [
                                TextSpan(text: '${value.$1}: '),
                                TextSpan(
                                  text: formatMoneyCents(value.$2, currencySymbol: curr),
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ])),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<OrderStatus>(
                    initialValue: order.status,
                    decoration: const InputDecoration(labelText: 'Изменить статус'),
                    items: OrderStatus.values
                        .map((s) => DropdownMenuItem(
                              value: s,
                              child: Text(kOrderStatusLabelsRu[s] ?? s.name),
                            ))
                        .toList(),
                    onChanged: (v) async {
                      if (v != null) await store.updateOrderStatus(order.id, v);
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _showOrderPaymentDialog(ctx, store, order),
                        icon: const Icon(Icons.payments_outlined, size: 18),
                        label: const Text('Принять оплату'),
                      ),
                      OutlinedButton.icon(
                        onPressed: (order.stockDeducted || stockWriteOffBlocked)
                            ? null
                            : () async {
                                final confirmed = await showDialog<bool>(
                                  context: ctx,
                                  builder: (dialogContext) => AlertDialog(
                                    title: const Text('Списать ингредиенты?'),
                                    content: const Text('Списание идёт по снимку состава, сохранённому при создании заказа, включая вложенные рецепты. Для старых позиций без снимка используется текущий рецепт — проверьте остатки перед продолжением.'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
                                      FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Списать')),
                                    ],
                                  ),
                                );
                                if (confirmed != true || !ctx.mounted) return;
                                try {
                                  await store.deductOrderStockFefo(order.id);
                                  if (ctx.mounted) {
                                    showAtelierMessage(
                                        ctx, 'Остатки списаны по FEFO.');
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    showAtelierMessage(ctx, '$e', isError: true);
                                  }
                                }
                              },
                        icon: const Icon(Icons.inventory_2_outlined, size: 18),
                        label: Text(
                          order.stockDeducted
                              ? 'Сырьё списано'
                              : stockWriteOffBlocked
                                  ? 'Списание заблокировано'
                                  : 'Списать по FEFO',
                        ),
                      ),
                      if (order.stockDeducted)
                        OutlinedButton.icon(
                          onPressed: () async {
                            final confirmed = await showDialog<bool>(
                              context: ctx,
                              builder: (dialogContext) => AlertDialog(
                                title: const Text('Вернуть сырьё на склад?'),
                                content: const Text(
                                  'Все точные движения списания по заказу будут восстановлены на склад. '
                                  'Для старых заказов без сохранённых связей операция недоступна.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext, false),
                                    child: const Text('Отмена'),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext, true),
                                    child: const Text('Вернуть'),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed != true || !ctx.mounted) return;
                            try {
                              await store.reverseOrderStockFefo(order.id);
                              if (ctx.mounted) {
                                showAtelierMessage(
                                    ctx, 'Сырьё возвращено на склад.');
                              }
                            } catch (e) {
                              if (ctx.mounted) {
                                showAtelierMessage(ctx, '$e', isError: true);
                              }
                            }
                          },
                          icon: const Icon(Icons.undo, size: 18),
                          label: const Text('Вернуть на склад'),
                        ),
                      if ((client != null &&
                              client.depositCents > 0 &&
                              order.balanceDueCents > 0) ||
                          order.paidCents > 0)
                        MenuAnchor(
                          builder: (menuCtx, controller, _) =>
                              OutlinedButton.icon(
                            onPressed: () => controller.isOpen
                                ? controller.close()
                                : controller.open(),
                            icon: const Icon(Icons.more_horiz, size: 18),
                            label: const Text('Ещё'),
                          ),
                          menuChildren: [
                            if (client != null &&
                                client.depositCents > 0 &&
                                order.balanceDueCents > 0)
                              MenuItemButton(
                                leadingIcon: const Icon(
                                    Icons.savings_outlined,
                                    size: 18),
                                onPressed: () async {
                                  if (!_depositPaymentAttempts.add(order.id)) {
                                    return;
                                  }
                                  try {
                                    await store.payOrderWithDeposit(
                                        orderId: order.id);
                                    _depositPaymentAttempts.remove(order.id);
                                    if (ctx.mounted) {
                                      showAtelierMessage(ctx,
                                          'Оплата зачтена с депозита клиента.');
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      showAtelierMessage(
                                          ctx,
                                          'Результат операции неизвестен. Проверьте историю и остаток депозита: $e',
                                          isError: true);
                                    }
                                  }
                                },
                                child: Text(
                                  'С депозита (${formatMoneyCents(client.depositCents, currencySymbol: curr)})',
                                ),
                              ),
                            if (order.paidCents > 0)
                              MenuItemButton(
                                leadingIcon:
                                    const Icon(Icons.undo, size: 18),
                                onPressed: () =>
                                    _showOrderRefundDialog(ctx, store, order),
                                child: const Text('Возврат'),
                              ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Tooltip(
                        message: 'PDF A4, кириллица',
                        child: MenuAnchor(
                          builder: (menuCtx, controller, _) =>
                              OutlinedButton.icon(
                            onPressed: () => controller.isOpen
                                ? controller.close()
                                : controller.open(),
                            icon: const Icon(Icons.description_outlined,
                                size: 18),
                            label: const Text('Документы'),
                          ),
                          menuChildren: [
                            MenuItemButton(
                              leadingIcon: const Icon(
                                  Icons.picture_as_pdf_outlined,
                                  size: 18),
                              onPressed: () => _exportAndSharePdf(
                                ctx,
                                store,
                                order,
                                client,
                                PdfDocKind.invoice,
                              ),
                              child: const Text('Счёт-смета PDF'),
                            ),
                            MenuItemButton(
                              leadingIcon: const Icon(
                                  Icons.assignment_turned_in_outlined,
                                  size: 18),
                              onPressed: () => _exportAndSharePdf(
                                ctx,
                                store,
                                order,
                                client,
                                PdfDocKind.act,
                              ),
                              child: const Text('Акт PDF'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _exportAndSharePdf(
    BuildContext context,
    StudioStore store,
    Order order,
    Client? client,
    PdfDocKind kind,
  ) async {
    try {
      final file = await PdfExporter.saveOrderPdfToFile(
        order: order,
        profile: store.profile,
        client: client,
        kind: kind,
      );
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(kind == PdfDocKind.invoice
              ? 'Счёт-смета сформирована'
              : 'Акт сформирован'),
          content: const Text('Документ создан во временной папке. Чтобы сохранить его надолго, выберите «Поделиться» и сохраните файл в нужное место.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Закрыть'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await PdfExporter.openPdfFile(file);
              },
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Открыть'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await PdfExporter.sharePdfFile(
                  file,
                  title: '${order.orderNumber} · ${order.clientName}',
                );
              },
              icon: const Icon(Icons.share, size: 18),
              label: const Text('Поделиться'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (context.mounted) {
        showAtelierMessage(context, 'Ошибка PDF: $e', isError: true);
      }
    }
  }

  Future<void> _showOrderPaymentDialog(
    BuildContext context,
    StudioStore store,
    Order order,
  ) async {
    final defaultAmt =
        order.balanceDueCents > 0 ? order.balanceDueCents : order.priceCents;
    final amountCtrl = TextEditingController(text: centsToRubInput(defaultAmt));
    var accountId = store.accounts.isNotEmpty ? store.accounts.first.id : '';
    var attempted = false;
    var inFlight = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => PopScope(
          canPop: !inFlight,
          child: AlertDialog(
          title: const Text('Принять оплату'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Сумма (₽)'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: accountId,
                decoration: const InputDecoration(labelText: 'Счёт поступления'),
                items: store.accounts
                    .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                    .toList(),
                onChanged: (v) => setDlg(() => accountId = v ?? accountId),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: inFlight ? null : () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: attempted ? null : () async {
                if (attempted) return;
                setDlg(() { attempted = true; inFlight = true; });
                try {
                  await store.recordOrderPayment(
                    orderId: order.id,
                    accountId: accountId,
                    amountCents: parseRubToCents(amountCtrl.text),
                  );
                  if (ctx.mounted) {
                    setDlg(() => inFlight = false);
                    Navigator.pop(ctx);
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    setDlg(() => inFlight = false);
                    showAtelierMessage(ctx, 'Результат операции неизвестен. Закройте окно и проверьте историю: $e', isError: true);
                  }
                }
              },
              child: const Text('Провести'),
            ),
          ],
          ),
        ),
      ),
    );
  }

  Future<void> _showOrderRefundDialog(
    BuildContext context,
    StudioStore store,
    Order order,
  ) async {
    final amountCtrl =
        TextEditingController(text: centsToRubInput(order.paidCents));
    final reasonCtrl = TextEditingController();
    var accountId = store.accounts.isNotEmpty ? store.accounts.first.id : '';
    var attempted = false;
    var inFlight = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => PopScope(
          canPop: !inFlight,
          child: AlertDialog(
          title: const Text('Возврат клиенту'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Сумма возврата (₽)'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: accountId,
                decoration: const InputDecoration(labelText: 'Счёт списания'),
                items: store.accounts
                    .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                    .toList(),
                onChanged: (v) => setDlg(() => accountId = v ?? accountId),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(labelText: 'Причина'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: inFlight ? null : () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: attempted ? null : () async {
                if (attempted) return;
                setDlg(() { attempted = true; inFlight = true; });
                try {
                  await store.refundOrderPayment(
                    orderId: order.id,
                    accountId: accountId,
                    amountCents: parseRubToCents(amountCtrl.text),
                    reason: reasonCtrl.text,
                  );
                  if (ctx.mounted) {
                    setDlg(() => inFlight = false);
                    Navigator.pop(ctx);
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    setDlg(() => inFlight = false);
                    showAtelierMessage(ctx, 'Результат операции неизвестен. Закройте окно и проверьте историю: $e', isError: true);
                  }
                }
              },
              child: const Text('Вернуть'),
            ),
          ],
          ),
        ),
      ),
    );
  }

  Future<void> _openClientEditor(BuildContext context, {Client? existing}) async {
    final store = context.read<StudioStore>();
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
    final addrCtrl = TextEditingController(text: existing?.address ?? '');
    final prefCtrl = TextEditingController(text: existing?.preferences ?? '');
    final allCtrl = TextEditingController(text: existing?.allergens ?? '');

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(ctx).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                existing == null ? 'Новый клиент' : 'Карточка клиента',
                style: Theme.of(ctx)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Имя клиента *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Телефон'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: addrCtrl,
                decoration: const InputDecoration(labelText: 'Адрес доставки'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: prefCtrl,
                decoration: const InputDecoration(labelText: 'Предпочтения'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: allCtrl,
                decoration: const InputDecoration(labelText: 'Аллергены'),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) return;
                  await store.saveClient(
                    Client(
                      id: existing?.id ?? newId('cli'),
                      name: nameCtrl.text.trim(),
                      phone: phoneCtrl.text.trim(),
                      address: addrCtrl.text.trim(),
                      preferences: prefCtrl.text.trim(),
                      allergens: allCtrl.text.trim(),
                      depositCents: existing?.depositCents ?? 0,
                      favorite: existing?.favorite ?? false,
                    ),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Сохранить клиента'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showTopUpDepositDialog(
    BuildContext context,
    StudioStore store,
    Client client,
  ) async {
    final amountCtrl = TextEditingController(text: '1000');
    var accountId = store.accounts.isNotEmpty ? store.accounts.first.id : '';
    var attempted = false;
    var inFlight = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => PopScope(
          canPop: !inFlight,
          child: AlertDialog(
        title: Text('Пополнить депозит: ${client.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Сумма (₽)'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: accountId,
              decoration: const InputDecoration(labelText: 'Счёт'),
              items: store.accounts
                  .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
                  .toList(),
              onChanged: (v) => accountId = v ?? accountId,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: inFlight ? null : () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: attempted ? null : () async {
                if (attempted) return;
                setDlg(() { attempted = true; inFlight = true; });
              try {
                await store.topUpClientDeposit(
                  clientId: client.id,
                  accountId: accountId,
                  amountCents: parseRubToCents(amountCtrl.text),
                );
                if (ctx.mounted) {
                  setDlg(() => inFlight = false);
                  Navigator.pop(ctx);
                }
              } catch (e) {
                if (ctx.mounted) {
                    setDlg(() => inFlight = false);
                    showAtelierMessage(ctx, 'Результат операции неизвестен. Закройте окно и проверьте историю: $e', isError: true);
                  }
              }
            },
            child: const Text('Пополнить'),
          ),
        ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<StudioStore>();
    if (store.hasPendingOrder && !_orderOpeningScheduled) {
      _orderOpeningScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _orderOpeningScheduled = false;
        if (!mounted) return;
        final id = store.takePendingOrder();
        if (id == null) return;
        setState(() => _tab = 0);
        _openOrderDetails(context, id);
      });
    }
    final p = store.palette;
    final curr = store.profile.currencySymbol;
    final q = _search.trim().toLowerCase();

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
                          label: Text('Заказы (${store.orders.length})'),
                        ),
                        ButtonSegment(
                          value: 1,
                          label: Text('Клиенты (${store.clients.length})'),
                        ),
                      ],
                      selected: {_tab},
                      onSelectionChanged: (s) => setState(() => _tab = s.first),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: () => _tab == 0
                        ? _openOrderEditor(context)
                        : _openClientEditor(context),
                    tooltip: _tab == 0 ? 'Новый заказ' : 'Новый клиент',
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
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
                  if (_tab == 0) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 116,
                      child: PopupMenuButton<int>(
                      clipBehavior: Clip.antiAlias,
                        tooltip: 'Фильтр заказов',
                        initialValue: _orderFilter,
                        onSelected: (value) => setState(() => _orderFilter = value),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 0, child: Text('Все')),
                          PopupMenuItem(value: 1, child: Text('Активные')),
                          PopupMenuItem(value: 2, child: Text('Готовые')),
                          PopupMenuItem(value: 3, child: Text('Закрытые')),
                        ],
                        child: Material(
                          color: Theme.of(context).colorScheme.surface,
                          shape: StadiumBorder(side: BorderSide(color: Theme.of(context).colorScheme.outline)),
                          child: SizedBox(
                            height: 48,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Row(children: [
                                Expanded(child: Text(['Все', 'Активные', 'Готовые', 'Закрытые'][_orderFilter], maxLines: 1, overflow: TextOverflow.ellipsis)),
                                const Icon(Icons.arrow_drop_down),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: _tab == 0
              ? _buildOrdersList(context, store, q, p, curr)
              : _buildClientsList(context, store, q, p, curr),
        ),
      ],
    );
  }

  Widget _buildOrdersList(
    BuildContext context,
    StudioStore store,
    String q,
    dynamic p,
    String curr,
  ) {
    final filtered = store.orders.where((o) {
      if (q.isNotEmpty) {
        final hay = '${o.orderNumber} ${o.clientName} ${o.title}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      if (_orderFilter == 1) {
        return o.status != OrderStatus.delivered &&
            o.status != OrderStatus.closed &&
            o.status != OrderStatus.cancelled;
      }
      if (_orderFilter == 2) return o.status == OrderStatus.ready;
      if (_orderFilter == 3) {
        return o.status == OrderStatus.delivered ||
            o.status == OrderStatus.closed ||
            o.status == OrderStatus.cancelled;
      }
      return true;
    }).toList();

    if (filtered.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          EmptyAtelierState(
            icon: Icons.shopping_bag_outlined,
            title: 'Заказов пока нет',
            description: '',
            actionLabel: 'Создать заказ',
            onAction: () => _openOrderEditor(context),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final o = filtered[i];
        final summary = summarizeOrderItems(o);
        return AtelierCard(
          onTap: () => _openOrderDetails(ctx, o.id),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${o.orderNumber} · ${o.clientName}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  Text(
                    formatMoneyCents(
                      o.priceCents,
                      hide: store.hideBalances,
                      currencySymbol: curr,
                    ),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: p.primary,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                summary.summaryText.isNotEmpty ? summary.summaryText : o.title,
                style: TextStyle(fontSize: 13, color: p.textMuted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StatusBadge(
                    label: kOrderStatusLabelsRu[o.status] ?? '',
                    color: p.primary,
                  ),
                  if (o.dueDate != null && o.dueDate!.isNotEmpty)
                    StatusBadge(label: 'Срок ${o.dueDate}', color: p.secondary),
                  if (o.balanceDueCents > 0)
                    StatusBadge(
                      label:
                          'Долг ${formatMoneyCents(o.balanceDueCents, hide: store.hideBalances, currencySymbol: curr)}',
                      color: p.warning,
                    )
                  else
                    StatusBadge(label: 'Оплачен', color: p.success),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildClientsList(
    BuildContext context,
    StudioStore store,
    String q,
    dynamic p,
    String curr,
  ) {
    final filtered = store.clients.where((c) {
      if (q.isEmpty) return true;
      return '${c.name} ${c.phone ?? ''}'.toLowerCase().contains(q);
    }).toList();

    if (filtered.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          EmptyAtelierState(
            icon: Icons.people_outline,
            title: 'Список клиентов пуст',
            description:
                'Добавляйте постоянных клиентов, их аллергены, адреса и депозиты.',
            actionLabel: 'Добавить клиента',
            onAction: () => _openClientEditor(context),
          ),
        ],
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final c = filtered[i];
        final clientOrders = store.orders
            .where((o) =>
                o.clientId == c.id ||
                o.clientName.toLowerCase() == c.name.toLowerCase())
            .toList();
        return AtelierCard(
          onTap: () => _openClientEditor(ctx, existing: c),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      c.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  StatusBadge(
                    label:
                        'Депозит: ${formatMoneyCents(c.depositCents, hide: store.hideBalances, currencySymbol: curr)}',
                    color: c.depositCents > 0 ? p.success : p.secondary,
                  ),
                ],
              ),
              if (c.phone != null && c.phone!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(c.phone!, style: TextStyle(fontSize: 12, color: p.textMuted)),
                ),
              if (c.allergens != null && c.allergens!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    'Аллергены: ${c.allergens}',
                    style: TextStyle(fontSize: 12, color: p.danger),
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    pluralOrders(clientOrders.length),
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                  TextButton.icon(
                    onPressed: () => _showTopUpDepositDialog(ctx, store, c),
                    icon: const Icon(Icons.add_card, size: 16),
                    label: const Text('Пополнить депозит'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OrderItemRowEditor extends StatefulWidget {
  const _OrderItemRowEditor({
    super.key,
    required this.item,
    required this.recipes,
    required this.inventory,
    required this.currency,
    required this.onChanged,
    required this.onRemove,
  });

  final OrderItem item;
  final List<Recipe> recipes;
  final List<InventoryItem> inventory;
  final String currency;
  final ValueChanged<OrderItem> onChanged;
  final VoidCallback onRemove;

  @override
  State<_OrderItemRowEditor> createState() => _OrderItemRowEditorState();
}

class _OrderItemRowEditorState extends State<_OrderItemRowEditor> {
  int _packDropdownRevision = 0;
  late TextEditingController _titleCtrl;
  late TextEditingController _qtyCtrl;
  late TextEditingController _weightCtrl;
  late TextEditingController _priceCtrl;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.item.recipeTitle);
    _qtyCtrl = TextEditingController(text: widget.item.qty.toString());
    _weightCtrl =
        TextEditingController(text: widget.item.weightGrams.round().toString());
    _priceCtrl =
        TextEditingController(text: centsToRubInput(widget.item.priceCents));
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _qtyCtrl.dispose();
    _weightCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  void _emit(OrderItem next) => widget.onChanged(next);

  void _selectPack(Recipe rec, RecipePackVariant variant) {
    if (variant.id.trim().isEmpty || variant.label.trim().isEmpty) {
      showAtelierMessage(context, 'У фасовки нет названия или идентификатора. Исправьте её в рецепте.', isError: true);
      return;
    }
    if (!variant.qtyOrGrams.isFinite || variant.qtyOrGrams <= 0 || variant.qtyOrGrams > 1000000) {
      showAtelierMessage(context, 'Проверьте размер фасовки в рецепте.', isError: true);
      return;
    }
    if (variant.mode == 'pieces' &&
        (!variant.qtyOrGrams.isFinite || variant.qtyOrGrams != variant.qtyOrGrams.roundToDouble())) {
      showAtelierMessage(context, 'Укажите целое количество штук в фасовке.', isError: true);
      return;
    }
    final batchProductionCost = recipeBatchProductionCostCents(rec);
    if (batchProductionCost == null) {
      showAtelierMessage(context, 'Себестоимость не совпадает с составом и тарифами рецепта. Проверьте расчёт рецепта.', isError: true);
      return;
    }
    final inventoryById = {
      for (final item in widget.inventory) item.id: item,
    };
    final linkedPackagingCost = resolvePackagingCostCents(
      link: variant.packaging,
      manualCents: variant.packagingCents,
      inventoryById: inventoryById,
    );
    if (linkedPackagingCost == null) {
      showAtelierMessage(context, 'Упаковка фасовки не найдена на складе или единицы несовместимы. Исправьте привязку в рецепте.', isError: true);
      return;
    }
    final calculation = calculatePackVariant(
      recipe: rec,
      variant: variant,
      batchProductionCostCents: batchProductionCost,
      packagingCostCents: linkedPackagingCost,
    );
    if (calculation == null) {
      showAtelierMessage(context, 'Не удалось рассчитать фасовку. Проверьте выход рецепта и размер фасовки.', isError: true);
      return;
    }
    final packagingLines = <PackagingUsageSnapshot>[];
    if (variant.packaging != null) {
      final line = buildPackagingUsageSnapshot(
        link: variant.packaging,
        manualCents: 0,
        label: variant.label,
        inventoryById: inventoryById,
      );
      if (line == null) {
        showAtelierMessage(context, 'Упаковка фасовки не найдена на складе или единицы несовместимы.', isError: true);
        return;
      }
      packagingLines.add(line);
    } else if (variant.packagingCents > 0) {
      packagingLines.add(PackagingUsageSnapshot(
        name: variant.label,
        qty: 0,
        unit: '',
        manualCostCents: variant.packagingCents,
      ));
    }
    RecipeSnapshot snapshot;
    try {
      snapshot = buildRecipeSnapshot(rec, allRecipes: widget.recipes);
    } on StateError catch (error) {
      showAtelierMessage(context, error.message, isError: true);
      return;
    }
    final margin = rec.marginPercent.isFinite ? rec.marginPercent.clamp(0, 10000) : 0;
    final price = calculation.priceCents ?? (calculation.costCents * (1 + margin / 100)).round();
    final title = '${rec.title} · ${variant.label}';
    _titleCtrl.text = title;
    _weightCtrl.text = calculation.unitWeightGrams
        .toStringAsFixed(3)
        .replaceFirst(RegExp(r'\.?0+$'), '');
    _priceCtrl.text = centsToRubInput(price);
    _emit(widget.item.copyWith(
      recipeId: rec.id,
      recipeTitle: title,
      weightGrams: calculation.unitWeightGrams,
      costCents: calculation.costCents,
      priceCents: price,
      packVariantId: variant.id,
      packVariantLabel: variant.label,
      packVariantMode: variant.mode,
      packVariantQuantity: variant.qtyOrGrams,
      packagingLines: packagingLines,
      recipeSnapshot: snapshot,
    ));
    if (calculation.priceCents == null) {
      showAtelierMessage(context, 'Цена рассчитана по наценке рецепта. Её можно изменить.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedRecipe = widget.recipes.cast<Recipe?>().firstWhere(
      (recipe) => recipe!.id == widget.item.recipeId, orElse: () => null,
    );
    return AtelierCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: widget.recipes.isNotEmpty
                    ? DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: widget.recipes
                                .any((r) => r.id == widget.item.recipeId)
                            ? widget.item.recipeId
                            : '',
                        decoration: const InputDecoration(
                          labelText: 'Рецепт',
                          isDense: true,
                        ),
                        items: [
                          const DropdownMenuItem(
                              value: '', child: Text('Свободная позиция')),
                          ...widget.recipes.map((r) => DropdownMenuItem(
                                value: r.id,
                                child: Text(r.title, overflow: TextOverflow.ellipsis),
                              )),
                        ],
                        onChanged: (val) {
                          final rec = widget.recipes
                              .cast<Recipe?>()
                              .firstWhere((r) => r!.id == val, orElse: () => null);
                          if (rec != null) {
                            RecipeSnapshot? selectedSnapshot;
                            try {
                              selectedSnapshot = buildRecipeSnapshot(rec, allRecipes: widget.recipes);
                            } on StateError catch (error) {
                              showAtelierMessage(context, error.message, isError: true);
                              return;
                            }
                            _titleCtrl.text = rec.title;
                            _weightCtrl.text = rec.yieldGrams.round().toString();
                            _priceCtrl.text =
                                centsToRubInput(rec.recommendedPriceCents);
                            _emit(widget.item.copyWith(
                              recipeId: rec.id,
                              recipeTitle: rec.title,
                              weightGrams: rec.yieldGrams,
                              priceCents: rec.recommendedPriceCents,
                              costCents: rec.costCents,
                              clearPackVariant: true,
                              recipeSnapshot: selectedSnapshot,
                            ));
                          } else {
                            _emit(widget.item.copyWith(
                              recipeId: '',
                              recipeTitle: _titleCtrl.text,
                              clearPackVariant: true,
                              clearRecipeSnapshot: true,
                            ));
                          }
                        },
                      )
                    : TextField(
                        controller: _titleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Название позиции',
                          isDense: true,
                        ),
                        onChanged: (v) => _emit(
                          widget.item.copyWith(recipeTitle: v),
                        ),
                      ),
              ),
              IconButton(
                onPressed: widget.onRemove,
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
            ],
          ),
          if (selectedRecipe != null && (selectedRecipe.packVariants.isNotEmpty || widget.item.packVariantId != null)) ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: DropdownButtonFormField<String>(
                key: ValueKey('pack-${widget.item.id}-${widget.item.packVariantId ?? 'none'}-${widget.item.packVariantLabel ?? ''}-$_packDropdownRevision'),
                isExpanded: true,
                initialValue: widget.item.packVariantId == null ? '' : 'saved',
                decoration: const InputDecoration(labelText: 'Фасовка', isDense: true),
                items: [
                  DropdownMenuItem(value: widget.item.packVariantId == null ? '' : 'saved',
                    child: Text(widget.item.packVariantLabel ?? 'Без фасовки', overflow: TextOverflow.ellipsis)),
                  if (widget.item.packVariantId != null)
                    const DropdownMenuItem(value: 'batch', child: Text('Без фасовки')),
                  for (var index = 0; index < selectedRecipe.packVariants.length; index++)
                    DropdownMenuItem(value: 'pick:$index', child: Text(selectedRecipe.packVariants[index].label, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (value) {
                  setState(() => _packDropdownRevision++);
                  if (value == 'batch') {
                    try {
                      final snapshot = buildRecipeSnapshot(selectedRecipe, allRecipes: widget.recipes);
                      _titleCtrl.text = selectedRecipe.title;
                      _weightCtrl.text = selectedRecipe.yieldGrams.toString();
                      _priceCtrl.text = centsToRubInput(selectedRecipe.recommendedPriceCents);
                      _emit(widget.item.copyWith(
                        recipeTitle: selectedRecipe.title,
                        weightGrams: selectedRecipe.yieldGrams,
                        priceCents: selectedRecipe.recommendedPriceCents,
                        costCents: selectedRecipe.costCents,
                        recipeSnapshot: snapshot,
                        clearPackVariant: true,
                      ));
                    } on StateError catch (error) {
                      showAtelierMessage(context, error.message, isError: true);
                    }
                    return;
                  }
                  if (value == null || !value.startsWith('pick:')) return;
                  final index = int.tryParse(value.substring(5));
                  if (index == null || index < 0 || index >= selectedRecipe.packVariants.length) return;
                  _selectPack(selectedRecipe, selectedRecipe.packVariants[index]);
                },
              )),
              const Tooltip(
                message: 'Упаковка фасовки входит в себестоимость. Если она привязана к позиции склада, при списании заказа она расходуется по FEFO один раз.',
                child: Padding(padding: EdgeInsets.all(8), child: Icon(Icons.info_outline, size: 18)),
              ),
            ]),
          ] else if (widget.item.packVariantLabel != null) ...[
            const SizedBox(height: 8),
            Text('Фасовка: ${widget.item.packVariantLabel}'),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 70,
                child: TextField(
                  controller: _qtyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Шт', isDense: true),
                  onChanged: (v) {
                    final q = (int.tryParse(v) ?? 1).clamp(1, 999);
                    _emit(widget.item.copyWith(
                      recipeTitle: _titleCtrl.text,
                      qty: q,
                    ));
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _weightCtrl,
                  readOnly: widget.item.packVariantId != null,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Вес, г', isDense: true),
                  onChanged: (v) {
                    final w = double.tryParse(v.replaceAll(',', '.')) ?? 0;
                    _emit(widget.item.copyWith(
                      recipeTitle: _titleCtrl.text,
                      weightGrams: w,
                    ));
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _priceCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Цена, ₽', isDense: true),
                  onChanged: (v) {
                    final p = parseRubToCents(v);
                    _emit(widget.item.copyWith(
                      recipeTitle: _titleCtrl.text,
                      priceCents: p,
                    ));
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
