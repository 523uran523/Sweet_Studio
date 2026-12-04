import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/models.dart';

void main() {
  sqfliteFfiInit();
  test('received purchase cannot be reset and received a second time', () async {
    final db = await AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi);
    addTearDown(db.close);
    await db.ensureDefaultCashAccount();
    const purchase = Purchase(id: 'p', supplierName: 'База', itemName: 'Мука',
        qty: 2, unit: 'кг', priceCents: 20000, deliveryCents: 5000);
    await db.upsertPurchase(purchase);
    await db.receivePurchase(purchaseId: 'p', accountId: 'acc_cash', payFromAccount: true);
    await expectLater(() => db.upsertPurchase(purchase), throwsA(isA<StateError>()));
    await expectLater(() => db.receivePurchase(purchaseId: 'p', accountId: 'acc_cash',
        payFromAccount: true), throwsA(isA<StateError>()));
    expect((await db.getPurchases()).single.status, PurchaseStatus.received);
    expect((await db.getInventoryItems()).single.qtyOnHand, 2);
    expect((await db.getAccounts()).single.balanceCents, -25000);
    expect(await db.getMoneyTransactions(), hasLength(1));
  });
  test('received status cannot be forged by ordinary save', () async {
    final db = await AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi);
    addTearDown(db.close);
    const forged = Purchase(id: 'p', supplierName: 'База', itemName: 'Мука',
        qty: 2, unit: 'кг', priceCents: 20000, status: PurchaseStatus.received);
    await expectLater(() => db.upsertPurchase(forged), throwsA(isA<StateError>()));
    expect(await db.getPurchases(), isEmpty);
    expect(await db.getInventoryItems(), isEmpty);
  });
}
