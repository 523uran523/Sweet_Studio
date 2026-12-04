import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sweet_studio_personal/core/money_format.dart';
import 'package:sweet_studio_personal/core/notifications_core.dart';
import 'package:sweet_studio_personal/data/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Android scheduling replaces old day and avoids duplicate requests', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    const timezone = MethodChannel('sweet_studio/timezone');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final scheduled = <int, Map<String, Object?>>{};
    var scheduleCalls = 0;
    var notificationsEnabled = true;
    var zone = 'Europe/Moscow';
    messenger.setMockMethodCallHandler(timezone, (call) async => zone);
    messenger.setMockMethodCallHandler(plugin, (call) async {
      switch (call.method) {
        case 'initialize': return true;
        case 'areNotificationsEnabled': return notificationsEnabled;
        case 'pendingNotificationRequests': return scheduled.values.toList();
        case 'cancel': scheduled.remove((call.arguments as Map)['id'] as int); return null;
        case 'zonedSchedule':
          final args = Map<String, Object?>.from(call.arguments as Map);
          scheduled[args['id'] as int] = {
            'id': args['id'], 'title': args['title'],
            'body': args['body'], 'payload': args['payload'],
          };
          scheduleCalls++;
          return null;
        default: throw StateError('Unexpected plugin call: ${call.method}');
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(plugin, null);
      messenger.setMockMethodCallHandler(timezone, null);
      debugDefaultTargetPlatformOverride = null;
    });
    final due = addDaysIso(todayIsoDate(), 3);
    final moved = addDaysIso(todayIsoDate(), 4);
    Order order(String date) => Order(
      id: 'order', orderNumber: '1', title: 'Торт', clientName: 'Клиент',
      priceCents: 100, costCents: 20, dueDate: date, createdAt: todayIsoDate(),
    );
    const profile = StudioProfile(localNotificationsEnabled: true);
    final service = LocalReminderService.instance;
    await service.syncScheduledReminders(profile: profile, orders: [order(due)], workItems: []);
    await service.syncScheduledReminders(profile: profile, orders: [order(due)], workItems: []);
    expect(scheduleCalls, 1);
    expect(scheduled, hasLength(1));
    await service.syncScheduledReminders(profile: profile, orders: [order(moved)], workItems: []);
    expect(scheduleCalls, 2);
    expect(scheduled.keys.single, 100000000 + int.parse(moved.replaceAll('-', '')));
    notificationsEnabled = false;
    await expectLater(
      () => service.syncScheduledReminders(profile: profile, orders: [order(moved)], workItems: []),
      throwsA(isA<StateError>()),
    );
    expect(scheduled, isEmpty);
    notificationsEnabled = true;
    await service.syncScheduledReminders(profile: profile, orders: [order(moved)], workItems: []);
    zone = 'Not/A_Timezone';
    await expectLater(
      () => service.syncScheduledReminders(profile: profile, orders: [order(moved)], workItems: []),
      throwsA(anything),
    );
    expect(scheduled, isEmpty);
    zone = 'Europe/Moscow';
    await Future.wait([
      service.syncScheduledReminders(profile: profile, orders: [order(due)], workItems: []),
      service.syncScheduledReminders(profile: profile, orders: [order(moved)], workItems: []),
    ]);
    expect(scheduled.keys.single, 100000000 + int.parse(moved.replaceAll('-', '')));
    await service.syncScheduledReminders(
      profile: profile.copyWith(localNotificationsEnabled: false),
      orders: [order(moved)], workItems: [],
    );
    expect(scheduled, isEmpty);
  });
}
