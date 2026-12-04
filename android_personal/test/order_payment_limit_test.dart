import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/models.dart';

void main() {
  sqfliteFfiInit();

  Future<AppDatabase> makeDb() async {
    final db = await AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi);
    await db.ensureDefaultCashAccount();
    await db.upsertClient(const Client(id: 'client', name: 'Клиент', depositCents: 3000));
    await db.upsertOrder(const Order(
      id: 'order', orderNumber: '1', title: 'Торт', clientId: 'client',
      clientName: 'Клиент', priceCents: 10000, costCents: 4000,
      createdAt: '2026-01-01T12:00:00',
    ));
    return db;
  }

  test('competing payments cannot exceed remaining debt', () async {
    final db = await makeDb();
    addTearDown(db.close);
    Future<bool> attempt() async {
      try {
        await db.recordOrderPayment(orderId: 'order', accountId: 'acc_cash', amountCents: 10000);
        return true;
      } on StateError { return false; }
    }
    final outcomes = await Future.wait([attempt(), attempt()]);
    expect(outcomes.where((success) => success), hasLength(1));
    expect((await db.getOrders()).single.paidCents, 10000);
    expect((await db.getAccounts()).single.balanceCents, 10000);
    expect(await db.getMoneyTransactions(), hasLength(1));
  });

  test('partial payment, deposit, refund and repayment respect debt atomically', () async {
    final db = await makeDb();
    addTearDown(db.close);
    await db.recordOrderPayment(orderId: 'order', accountId: 'acc_cash', amountCents: 4000);
    await expectLater(
      () => db.recordOrderPayment(orderId: 'order', accountId: 'acc_cash', amountCents: 6001),
      throwsA(isA<StateError>()),
    );
    expect((await db.getOrders()).single.paidCents, 4000);
    expect((await db.getAccounts()).single.balanceCents, 4000);
    expect(await db.getMoneyTransactions(), hasLength(1));
    await db.payOrderWithDeposit(orderId: 'order');
    expect((await db.getOrders()).single.paidCents, 7000);
    expect((await db.getClients()).single.depositCents, 0);
    await db.recordOrderPayment(orderId: 'order', accountId: 'acc_cash', amountCents: 3000);
    await db.refundOrderPayment(orderId: 'order', accountId: 'acc_cash', amountCents: 2000);
    expect((await db.getOrders()).single.balanceDueCents, 2000);
    await db.recordOrderPayment(orderId: 'order', accountId: 'acc_cash', amountCents: 2000);
    expect((await db.getOrders()).single.paidCents, 10000);
    expect((await db.getAccounts()).single.balanceCents, 7000);
    expect(await db.getMoneyTransactions(), hasLength(4));
  });
  test('explicit deposit amount is never silently clamped', () async {
    final db = await makeDb();
    addTearDown(db.close);
    for (final amount in [-1, 0, 10001, 3001]) {
      await expectLater(
        () => db.payOrderWithDeposit(orderId: 'order', customAmountCents: amount),
        throwsA(isA<StateError>()),
      );
      expect((await db.getOrders()).single.paidCents, 0);
      expect((await db.getClients()).single.depositCents, 3000);
      expect((await db.getAccounts()).single.balanceCents, 0);
      expect(await db.getMoneyTransactions(), isEmpty);
    }
    await db.payOrderWithDeposit(orderId: 'order', customAmountCents: 1200);
    expect((await db.getOrders()).single.paidCents, 1200);
    expect((await db.getClients()).single.depositCents, 1800);
  });

}
