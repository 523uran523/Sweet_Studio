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
import 'package:sweet_studio_personal/features/dashboard_screen.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';
import 'package:sweet_studio_personal/ui/atelier_widgets.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('dashboard custom period counts inclusive boundaries and cancel preserves selection', (tester) async {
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
      transaction('before', '2025-01-01', 40000),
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
      child: MaterialApp(
        locale: const Locale('ru', 'RU'),
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: const [Locale('ru', 'RU')],
        home: Scaffold(body: DashboardScreen(onOpenInventory: () {}, onOpenFinance: () {}, onOpenAlerts: () {})),
      ),
    ));
    await tester.pumpAndSettle();
    String metric(String label) => tester.widget<MetricTile>(find.byWidgetPredicate((w) => w is MetricTile && w.label == label)).value;
    expect(metric('Денежный поток'), '0 ₽');
    expect(metric('Признанная выручка'), '0 ₽');
    await tester.tap(find.byTooltip('Период показателей'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Свой период').last);
    await tester.pumpAndSettle();
    final inputs = find.byType(TextField);
    expect(inputs, findsNWidgets(2));
    await tester.enterText(inputs.at(0), '02.01.2025');
    await tester.enterText(inputs.at(1), '04.01.2025');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Применить').last);
    await tester.pumpAndSettle();
    expect(metric('Денежный поток'), '240 ₽');
    expect(metric('Признанная выручка'), '300 ₽');
    // Re-opening and cancelling must not change the selected range.
    await tester.tap(find.byTooltip('Период показателей'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Свой период').last);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(metric('Денежный поток'), '240 ₽');
    expect(metric('Признанная выручка'), '300 ₽');
    await tester.tap(find.byTooltip('Период показателей'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Свой период').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '05.01.2025');
    await tester.enterText(find.byType(TextField).at(1), '02.01.2025');
    await tester.tap(find.text('Применить').last);
    await tester.pumpAndSettle();
    expect(find.text('Дата начала должна быть не позже даты конца.'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(metric('Денежный поток'), '240 ₽');
    await tester.tap(find.byTooltip('Период показателей'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Всё время').last);
    await tester.pumpAndSettle();
    expect(metric('Денежный поток'), '2\u00a0040 ₽');
    expect(metric('Признанная выручка'), '2\u00a0100 ₽');
  });
}
