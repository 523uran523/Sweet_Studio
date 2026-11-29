import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sweet_studio_personal/core/media_store.dart';
import 'package:sweet_studio_personal/data/app_database.dart';
import 'package:sweet_studio_personal/data/draft_storage.dart';
import 'package:sweet_studio_personal/main.dart';
import 'package:sweet_studio_personal/state/studio_store.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('onboarding -> clean workspace -> shell navigation at 1.5x text scale',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final tmpDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('ss_widget_test_'),
    );
    expect(tmpDir, isNotNull);
    addTearDown(() async {
      if (await tmpDir!.exists()) await tmpDir.delete(recursive: true);
    });

    final db = (await tester.runAsync(
      () => AppDatabase.openAtPath(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      ),
    ))!;
    addTearDown(db.close);

    final store = StudioStore(
      db: db,
      mediaStore: MediaStore(tmpDir!),
      drafts: DraftStorage(),
    );
    await tester.runAsync(store.loadAll);

    await tester.pumpWidget(SweetStudioPersonalApp(store: store));
    await tester.pumpAndSettle();

    expect(find.text('SweetStudio Personal'), findsOneWidget);
    expect(find.text('Начать с чистой базы'), findsOneWidget);

    await tester.ensureVisible(find.text('Начать с чистой базы'));

    // Tapping the button persists onboarding through sqflite_ffi, which
    // completes on the real event loop. Widget tests run on a fake clock, so
    // this work must happen inside runAsync or pumpAndSettle never settles.
    var storeNotified = false;
    void onStoreChanged() => storeNotified = true;
    store.addListener(onStoreChanged);
    addTearDown(() => store.removeListener(onStoreChanged));

    await tester.runAsync(() async {
      await tester.tap(find.text('Начать с чистой базы'));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while ((!store.profile.onboardingCompleted || !storeNotified) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(store.profile.onboardingCompleted, isTrue);
    await tester.pumpAndSettle();

    expect(find.text('Денежный поток'), findsOneWidget);
    expect(find.text('Заказы'), findsOneWidget);

    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Заказов пока нет'), findsOneWidget);

    await tester.tap(find.text('Рецепты').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Техкарты не найдены'), findsOneWidget);
  });
}
