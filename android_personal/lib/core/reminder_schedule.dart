import 'dart:convert';

import 'reminder_plan.dart';

class PendingDailyReminder {
  const PendingDailyReminder(this.id, this.payload);
  final int id;
  final String? payload;
}

abstract class ReminderScheduleAdapter {
  Future<List<PendingDailyReminder>> pending();
  Future<void> cancel(int id);
  Future<void> schedule(DailyReminder reminder, String zone, String payload);
}

/// Reconcile only this app's reserved daily IDs; preserve unrelated notifications.
Future<void> reconcileDailyReminders({
  required ReminderScheduleAdapter adapter,
  required List<DailyReminder> desired,
  required String zone,
}) async {
  final pending = await adapter.pending();
  final ours = <int, PendingDailyReminder>{
    for (final item in pending)
      if (item.id >= 100000000 && item.id < 200000000) item.id: item,
  };
  final wanted = <int, DailyReminder>{
    for (final item in desired) item.notificationId: item,
  };
  for (final id in ours.keys) {
    if (!wanted.containsKey(id)) await adapter.cancel(id);
  }
  for (final entry in wanted.entries) {
    final value = entry.value;
    final payload = jsonEncode({
      'date': value.date,
      'orders': value.orders,
      'tasks': value.tasks,
      'zone': zone,
    });
    if (ours[entry.key]?.payload != payload) {
      await adapter.schedule(value, zone, payload);
    }
  }
}
