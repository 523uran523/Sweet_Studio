import 'package:flutter_test/flutter_test.dart';
import 'package:sweet_studio_personal/core/reminder_plan.dart';
import 'package:sweet_studio_personal/core/reminder_schedule.dart';

class _FakeAdapter implements ReminderScheduleAdapter {
  final Map<int, String?> entries = {};
  final List<int> cancelled = [];
  int scheduled = 0;

  @override
  Future<List<PendingDailyReminder>> pending() async => [
    for (final e in entries.entries) PendingDailyReminder(e.key, e.value),
  ];
  @override
  Future<void> cancel(int id) async { cancelled.add(id); entries.remove(id); }
  @override
  Future<void> schedule(DailyReminder reminder, String zone, String payload) async {
    scheduled++;
    entries[reminder.notificationId] = payload;
  }
}

void main() {
  test('orders and tasks on one day become one notification within the horizon', () {
    final now = DateTime(2026, 5, 1, 8);
    final plan = planDueReminders(now: now, enabledCategories: ReminderCategory.values.toSet(), candidates: [
      const ReminderCandidate(category: ReminderCategory.order, id: 'a', dueDateIso: '2026-05-02'),
      const ReminderCandidate(category: ReminderCategory.task, id: 'b', dueDateIso: '2026-05-02'),
      const ReminderCandidate(category: ReminderCategory.order, id: 'c', dueDateIso: '2026-12-01'),
    ]);
    final days = dailyReminders(plan, now: now);
    expect(days, hasLength(1));
    expect(days.single.orders, 1);
    expect(days.single.tasks, 1);
    expect(days.single.date, '2026-05-02');
  });
  test('moving or deleting a due date cancels stale reminders without duplicates', () async {
    final adapter = _FakeAdapter()..entries[1001] = 'unrelated';
    const first = DailyReminder(date: '2026-06-01', orders: 1, tasks: 0);
    const next = DailyReminder(date: '2026-06-02', orders: 1, tasks: 0);
    await reconcileDailyReminders(adapter: adapter, desired: [first], zone: 'Europe/Moscow');
    await reconcileDailyReminders(adapter: adapter, desired: [first], zone: 'Europe/Moscow');
    expect(adapter.scheduled, 1);
    await reconcileDailyReminders(adapter: adapter, desired: [next], zone: 'Europe/Moscow');
    expect(adapter.entries.containsKey(first.notificationId), isFalse);
    expect(adapter.entries.containsKey(next.notificationId), isTrue);
    expect(adapter.entries[1001], 'unrelated');
    await reconcileDailyReminders(adapter: adapter, desired: [], zone: 'Europe/Moscow');
    expect(adapter.entries.keys, [1001]);
  });

  test('changes to counts or time zone replace the same daily reminder', () async {
    final adapter = _FakeAdapter();
    const one = DailyReminder(date: '2026-06-01', orders: 1, tasks: 0);
    const two = DailyReminder(date: '2026-06-01', orders: 2, tasks: 0);
    await reconcileDailyReminders(adapter: adapter, desired: [one], zone: 'Europe/Moscow');
    await reconcileDailyReminders(adapter: adapter, desired: [two], zone: 'Europe/Moscow');
    await reconcileDailyReminders(adapter: adapter, desired: [two], zone: 'Asia/Tokyo');
    expect(adapter.scheduled, 3);
    expect(adapter.entries, hasLength(1));
  });
}
