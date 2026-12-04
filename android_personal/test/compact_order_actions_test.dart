import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/draft_storage.dart';
import 'package:sweet_studio_personal/data/models.dart';
import 'package:sweet_studio_personal/main.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('order menus preserve payment and documents actions and stock warning', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_compact_order_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(
      inMemoryDatabasePath, factory: databaseFactoryFfi,
    )))!;
    final store = StudioStore(db: db, mediaStore: MediaStore(temp), drafts: DraftStorage());
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() async {
      await store.loadAll();
      await store.completeOnboarding(studioName: 'Тест', slogan: '', themeIndex: 0, withDemoData: true);
      await db.upsertClient(const Client(id: 'compact_client', name: 'Клиент меню', depositCents: 3000));
      await db.upsertOrder(const Order(
        id: 'compact_order', orderNumber: '№ ТЕСТ', title: 'Тестовый торт',
        clientId: 'compact_client', clientName: 'Клиент меню', priceCents: 10000,
        costCents: 4000, createdAt: '2099-01-01T12:00:00',
      ));
      await db.recordOrderPayment(orderId: 'compact_order', accountId: 'acc_cash', amountCents: 1000);
      await store.loadAll();
    });
    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('№ ТЕСТ · Клиент меню').first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Принять оплату'), findsOneWidget);

    final more = find.widgetWithText(OutlinedButton, 'Ещё');
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Возврат'), findsOneWidget);
    expect(find.textContaining('С депозита ('), findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();

    final documents = find.widgetWithText(OutlinedButton, 'Документы');
    await tester.ensureVisible(documents);
    await tester.tap(documents);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Счёт-смета PDF'), findsOneWidget);
    expect(find.widgetWithText(MenuItemButton, 'Акт PDF'), findsOneWidget);
    await tester.tap(documents);
    await tester.pumpAndSettle();

    final stock = find.widgetWithText(OutlinedButton, 'Списать по FEFO');
    await tester.ensureVisible(stock);
    await tester.tap(stock);
    await tester.pumpAndSettle();
    expect(find.text('Списать ингредиенты?'), findsOneWidget);
    expect(find.textContaining('Для старых позиций без снимка используется текущий рецепт'), findsOneWidget);
    await tester.tap(find.text('Отмена').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
