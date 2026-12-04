import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/draft_storage.dart';
import 'package:sweet_studio_personal/data/models.dart';
import 'package:sweet_studio_personal/features/money_analytics_screen.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';
import 'package:sweet_studio_personal/ui/atelier_widgets.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('finance custom period filters both views including cross-period reversal', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('ss_period_')))!;
    final db = (await tester.runAsync(() => AppDatabase.openAtPath(inMemoryDatabasePath, factory: databaseFactoryFfi)))!;
    final store = StudioStore(db: db, mediaStore: MediaStore(temp), drafts: DraftStorage());
    addTearDown(() async { store.dispose(); await db.close(); await temp.delete(recursive: true); });
    await tester.runAsync(() => store.loadAll());
    MoneyTransaction transaction(String id, String date, int amount) => MoneyTransaction(
      id: id, kind: TransactionKind.income, category: 'Тест', amountCents: amount,
      accountId: 'cash', accountName: 'Касса', occurredAt: '${date}T12:00:00',
    );
    Order order(String id, String date, int amount) => Order(
      id: id, orderNumber: id, title: 'Тест', clientName: 'Клиент',
      priceCents: amount, costCents: 0, status: OrderStatus.delivered,
      deliveredAt: '${date}T12:00:00', createdAt: '${date}T09:00:00',
    );
    store.moneyTransactions = [
      MoneyTransaction(id: 'old_expense', kind: TransactionKind.expense, category: 'Расход старый', amountCents: 40000, accountId: 'cash', accountName: 'Касса', occurredAt: '2025-01-01T12:00:00'),
      MoneyTransaction(id: 'reverse', kind: TransactionKind.reversal, category: 'Сторно', amountCents: 40000, accountId: 'cash', accountName: 'Касса', occurredAt: '2025-01-03T12:00:00', reversesId: 'old_expense'),
      transaction('start', '2025-01-02', 11000),
      transaction('end', '2025-01-04', 13000),
      transaction('after', '2025-01-05', 50000),
      transaction('future', '2099-01-01', 90000),
    ];
    store.orders = [
      order('before', '2025-01-01', 40000),
      order('start', '2025-01-02', 10000),
      order('end', '2025-01-04', 20000),
      order('after', '2025-01-05', 50000),
      order('future', '2099-01-01', 90000),
    ];
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: store,
      child: const MaterialApp(
        locale: Locale('ru', 'RU'),
        localizationsDelegates: [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: [Locale('ru', 'RU')],
        home: Scaffold(body: MoneyAnalyticsScreen()),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Свой период').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '02.01.2025');
    await tester.enterText(find.byType(TextField).at(1), '04.01.2025');
    await tester.tap(find.text('Применить').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('03.01.2025'), findsWidgets);
    expect(find.textContaining('01.01.2025'), findsNothing);
    await tester.tap(find.byType(DropdownButton<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Аналитика').last);
    await tester.pumpAndSettle();
    String metric(String label) => tester.widget<MetricTile>(find.byWidgetPredicate((w) => w is MetricTile && w.label == label)).value;
    expect(metric('Денежный поток'), '640 ₽');
    expect(metric('Признанная выручка'), '300 ₽');
  });
}
