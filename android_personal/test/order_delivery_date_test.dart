import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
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

  Order testOrder({
    String id = 'order',
    OrderStatus status = OrderStatus.confirmed,
    String? dueDate = '2026-05-20',
    String? deliveredAt,
    String createdAt = '2026-05-01T09:00:00',
  }) {
    return Order(
      id: id,
      orderNumber: '1',
      title: 'Торт',
      clientName: 'Клиент',
      priceCents: 10000,
      costCents: 4000,
      status: status,
      dueDate: dueDate,
      deliveredAt: deliveredAt,
      createdAt: createdAt,
    );
  }

  test('first delivered transition records actual date and closing preserves it',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await db.upsertOrder(testOrder());

    await db.updateOrderStatus(
      'order',
      OrderStatus.delivered,
      atIso: '2026-05-10T09:30:00',
    );
    expect((await db.getOrders()).single.deliveredAt, '2026-05-10T09:30:00');

    // delivered -> closed must not shift the recognition date.
    await db.updateOrderStatus(
      'order',
      OrderStatus.closed,
      atIso: '2026-05-12T18:00:00',
    );
    expect((await db.getOrders()).single.deliveredAt, '2026-05-10T09:30:00');

    // Re-selecting a recognized status also keeps the first actual date.
    await db.updateOrderStatus(
      'order',
      OrderStatus.delivered,
      atIso: '2026-05-15T08:00:00',
    );
    expect((await db.getOrders()).single.deliveredAt, '2026-05-10T09:30:00');
  });

  test('direct transition to closed records actual date', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await db.upsertOrder(testOrder());
    await db.updateOrderStatus(
      'order', OrderStatus.closed, atIso: '2026-05-16T11:00:00',
    );
    expect((await db.getOrders()).single.deliveredAt, '2026-05-16T11:00:00');
  });

  test('editing an order never overwrites, clears or fabricates actual date',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await db.upsertOrder(testOrder());
    await db.updateOrderStatus(
      'order',
      OrderStatus.delivered,
      atIso: '2026-05-10T09:30:00',
    );

    final original = (await db.getOrders()).single;
    final edited = Order(
      id: original.id,
      orderNumber: original.orderNumber,
      title: 'Торт (исправлен)',
      clientId: original.clientId,
      clientName: original.clientName,
      items: original.items,
      recipeId: original.recipeId,
      recipeTitle: original.recipeTitle,
      weightGrams: original.weightGrams,
      priceCents: original.priceCents,
      costCents: original.costCents,
      prepaymentCents: original.prepaymentCents,
      paidCents: original.paidCents,
      discountCents: original.discountCents,
      status: original.status,
      dueDate: original.dueDate,
      // The order editor does not pass deliveredAt; the DB must preserve it.
      deliveryAddress: original.deliveryAddress,
      wishes: original.wishes,
      allergens: original.allergens,
      stockDeducted: original.stockDeducted,
      favorite: original.favorite,
      createdAt: original.createdAt,
    );
    await db.upsertOrder(edited);
    expect((await db.getOrders()).single.deliveredAt, '2026-05-10T09:30:00');

    // Changing status delivered -> closed in the editor also preserves it.
    final closed = Order(
      id: original.id,
      orderNumber: original.orderNumber,
      title: 'Торт (исправлен)',
      clientId: original.clientId,
      clientName: original.clientName,
      items: original.items,
      recipeId: original.recipeId,
      recipeTitle: original.recipeTitle,
      weightGrams: original.weightGrams,
      priceCents: original.priceCents,
      costCents: original.costCents,
      prepaymentCents: original.prepaymentCents,
      paidCents: original.paidCents,
      discountCents: original.discountCents,
      status: OrderStatus.closed,
      dueDate: original.dueDate,
      deliveryAddress: original.deliveryAddress,
      wishes: original.wishes,
      allergens: original.allergens,
      stockDeducted: original.stockDeducted,
      favorite: original.favorite,
      createdAt: original.createdAt,
    );
    await db.upsertOrder(closed);
    expect((await db.getOrders()).single.deliveredAt, '2026-05-10T09:30:00');

    // A legacy delivered row has NULL. Editing it must not invent "now".
    await db.upsertOrder(testOrder(id: 'legacy'));
    await db.rawDb.update(
      'orders',
      {'status': OrderStatus.delivered.name, 'delivered_at': null},
      where: 'id = ?',
      whereArgs: ['legacy'],
    );
    final legacy = (await db.getOrders()).firstWhere((o) => o.id == 'legacy');
    await db.upsertOrder(Order(
      id: legacy.id,
      orderNumber: legacy.orderNumber,
      title: 'Старый заказ (исправлен)',
      clientName: legacy.clientName,
      priceCents: legacy.priceCents,
      costCents: legacy.costCents,
      status: legacy.status,
      dueDate: legacy.dueDate,
      createdAt: legacy.createdAt,
    ));
    expect(
      (await db.getOrders()).firstWhere((o) => o.id == 'legacy').deliveredAt,
      isNull,
    );
  });

  test('undo clears actual date and redelivery records a fresh date', () async {
    final db = await openTestDb();
    addTearDown(db.close);
    await db.upsertOrder(testOrder());

    await db.updateOrderStatus(
      'order',
      OrderStatus.delivered,
      atIso: '2026-05-10T09:30:00',
    );
    expect((await db.getOrders()).single.deliveredAt, isNotNull);

    // Undo: the order is no longer delivered, so it must not stay recognized
    // in the old period.
    await db.updateOrderStatus('order', OrderStatus.inProgress);
    expect((await db.getOrders()).single.deliveredAt, isNull);

    // A later real delivery gets its own date, not the undone one.
    await db.updateOrderStatus(
      'order',
      OrderStatus.delivered,
      atIso: '2026-06-01T12:00:00',
    );
    expect((await db.getOrders()).single.deliveredAt, '2026-06-01T12:00:00');

    await db.updateOrderStatus('order', OrderStatus.closed);
    expect((await db.getOrders()).single.deliveredAt, '2026-06-01T12:00:00');
  });

  test('saving a new order as delivered or closed records an actual date',
      () async {
    final db = await openTestDb();
    addTearDown(db.close);

    await db.upsertOrder(testOrder(id: 'closed', status: OrderStatus.closed));
    final closed = (await db.getOrders()).firstWhere((o) => o.id == 'closed');
    expect(closed.deliveredAt, isNotNull);

    await db.upsertOrder(testOrder(
      id: 'explicit',
      status: OrderStatus.delivered,
      deliveredAt: '2026-05-05T10:00:00',
    ));
    expect(
      (await db.getOrders())
          .firstWhere((o) => o.id == 'explicit')
          .deliveredAt,
      '2026-05-05T10:00:00',
    );
  });

  test('revenue date prefers actual delivery, then due date, then creation',
      () async {
    final actual = testOrder(
      deliveredAt: '2026-05-20T16:00:00',
      dueDate: '2026-04-01',
      createdAt: '2026-03-01T10:00:00',
      status: OrderStatus.delivered,
    );
    expect(orderRevenueRecognitionDateIso(actual), '2026-05-20');

    final legacyDue = testOrder(
      dueDate: '2026-05-22',
      createdAt: '2026-03-01T10:00:00',
      status: OrderStatus.delivered,
    );
    expect(orderRevenueRecognitionDateIso(legacyDue), '2026-05-22');

    final legacyCreated = testOrder(
      dueDate: null,
      createdAt: '2026-05-24T10:00:00',
      status: OrderStatus.closed,
    );
    expect(orderRevenueRecognitionDateIso(legacyCreated), '2026-05-24');
  });

  test('period recognition uses actual date when available, fallback otherwise',
      () async {
    final actual = testOrder(
      status: OrderStatus.delivered,
      deliveredAt: '2026-05-20T16:00:00',
      dueDate: '2026-04-01', // would put the order outside a 7-day window
      createdAt: '2026-03-01T10:00:00',
    );
    expect(
      isOrderRevenueInPeriod(actual, todayIso: '2026-05-25', periodDays: 7),
      isTrue,
    );
    expect(
      isOrderRevenueInPeriod(actual, todayIso: '2026-05-25', periodDays: 3),
      isFalse,
    );
    expect(
      isOrderRevenueInPeriod(actual, todayIso: '2026-05-25', periodDays: 0),
      isTrue,
    );

    final legacyDue = testOrder(
      status: OrderStatus.closed,
      dueDate: '2026-05-22',
      createdAt: '2026-03-01T10:00:00',
    );
    expect(
      isOrderRevenueInPeriod(legacyDue, todayIso: '2026-05-25', periodDays: 7),
      isTrue,
    );

    final legacyCreated = testOrder(
      status: OrderStatus.delivered,
      dueDate: null,
      createdAt: '2026-05-24T10:00:00',
    );
    expect(
      isOrderRevenueInPeriod(
        legacyCreated,
        todayIso: '2026-05-25',
        periodDays: 3,
      ),
      isTrue,
    );

    // Only delivered/closed revenue is recognized.
    final notDelivered = testOrder(
      status: OrderStatus.inProgress,
      deliveredAt: '2026-05-20T16:00:00',
    );
    expect(
      isOrderRevenueInPeriod(notDelivered,
          todayIso: '2026-05-25', periodDays: 7),
      isFalse,
    );

    // Period boundaries are inclusive of the start day.
    final atBoundary = testOrder(
      status: OrderStatus.delivered,
      deliveredAt: '2026-05-19T23:59:59',
    );
    expect(
      isOrderRevenueInPeriod(atBoundary,
          todayIso: '2026-05-25', periodDays: 7),
      isTrue,
    );
    expect(
      isOrderRevenueInPeriod(atBoundary,
          todayIso: '2026-05-25', periodDays: 6),
      isFalse,
    );

    final futureLegacy = testOrder(
      status: OrderStatus.delivered, dueDate: '2026-05-26',
    );
    expect(isOrderRevenueInPeriod(futureLegacy,
        todayIso: '2026-05-25', periodDays: 7), isFalse);
    expect(isOrderRevenueInPeriod(futureLegacy,
        todayIso: '2026-05-25', periodDays: 0), isTrue);
  });
}
