import 'package:flutter_test/flutter_test.dart';
import 'package:sweet_studio_personal/core/reminder_plan.dart';

void main() {
  final enabled = {ReminderCategory.order, ReminderCategory.task};
  final now = DateTime(2026, 5, 15, 10, 30, 0);

  ReminderCandidate c(
    ReminderCategory category,
    String id,
    String due, {
    bool completed = false,
  }) =>
      ReminderCandidate(
        category: category,
        id: id,
        dueDateIso: due,
        completed: completed,
      );

  group('input filtering', () {
    test('skips candidates whose category is disabled', () {
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.order, 'O-1', '2026-06-01'),
          c(ReminderCategory.task, 'T-1', '2026-06-01'),
        ],
        enabledCategories: {ReminderCategory.task},
      );

      expect(plan.items, hasLength(1));
      expect(plan.items.first.candidateId, 'T-1');
      expect(
        plan.skips.single,
        equals(ReminderSkip(
          category: ReminderCategory.order,
          candidateId: 'O-1',
          reason: ReminderSkipReason.categoryDisabled,
        )),
      );
    });

    test('skips completed candidates', () {
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.order, 'O-1', '2026-06-01'),
          c(ReminderCategory.order, 'O-2', '2026-06-01', completed: true),
        ],
        enabledCategories: enabled,
      );

      expect(
        plan.skips.single.reason,
        ReminderSkipReason.completed,
      );
      expect(plan.skips.single.candidateId, 'O-2');
      expect(plan.items.single.candidateId, 'O-1');
    });

    test('skips malformed or non-calendar dates', () {
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.task, 'A', '2026-13-01'), // month 13
          c(ReminderCategory.task, 'B', '2026-02-30'), // Feb 30 never exists
          c(ReminderCategory.task, 'C', '2026-5-01'), // no zero-padded month
          c(ReminderCategory.task, 'D', '26-05-15'), // two-digit year
          c(ReminderCategory.task, 'E', '2026/05/15'), // wrong separators
          c(ReminderCategory.task, 'F', ''), // empty
          c(ReminderCategory.task, 'G', '2026-06-01'), // valid, future
        ],
        enabledCategories: enabled,
      );

      expect(plan.items.single.candidateId, 'G');
      final skippedIds = plan.skips.map((s) => s.candidateId).toSet();
      expect(skippedIds, {'A', 'B', 'C', 'D', 'E', 'F'});
      expect(
        plan.skips.every((s) => s.reason == ReminderSkipReason.malformedDate),
        isTrue,
      );
    });

    test('malformed signed and spaced dates cannot break valid daily reminders', () {
      final plan = planDueReminders(
        now: DateTime(2025, 12, 1, 8),
        candidates: [
          c(ReminderCategory.order, 'signed', '2026-+1-01'),
          c(ReminderCategory.task, 'spaced', '2026- 1-01'),
          c(ReminderCategory.order, 'valid', '2026-01-02'),
        ],
        enabledCategories: enabled,
      );
      expect(plan.items.map((item) => item.candidateId), ['valid']);
      expect(plan.skips.map((skip) => skip.reason), everyElement(ReminderSkipReason.malformedDate));
      expect(dailyReminders(plan, now: DateTime(2025, 12, 1, 8)).single.date, '2026-01-02');
    });

    test('all skipped input yields an empty plan', () {
      final plan = planDueReminders(
        now: now,
        candidates: [c(ReminderCategory.order, 'X', '2026-02-30')],
        enabledCategories: enabled,
      );
      expect(plan.isEmpty, isTrue);
      expect(plan.items, isEmpty);
      expect(plan.skips.single.reason, ReminderSkipReason.malformedDate);
    });
  });

  group('leap dates', () {
    test('accepts a valid leap-day due date in a leap year', () {
      final p = DateTime(2024, 1, 1, 12, 0);
      final plan = planDueReminders(
        now: p,
        candidates: [c(ReminderCategory.order, 'LEAP', '2024-02-29')],
        enabledCategories: enabled,
      );

      expect(plan.items, hasLength(1));
      expect(plan.items.single.fireAtLocal, DateTime(2024, 2, 29, 9, 0, 0));
    });

    test('rejects Feb 29 in a non-leap year as malformed', () {
      final plan = planDueReminders(
        now: DateTime(2026, 1, 1, 12, 0),
        candidates: [c(ReminderCategory.order, 'L29', '2026-02-29')],
        enabledCategories: enabled,
      );

      expect(plan.items, isEmpty);
      expect(
        plan.skips.single.reason,
        ReminderSkipReason.malformedDate,
      );
    });
  });

  group('duplicate IDs', () {
    test('deduplicates the same category and id, keeping the earliest date', () {
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.order, 'O-9', '2026-06-20'),
          c(ReminderCategory.order, 'O-9', '2026-06-05'),
          c(ReminderCategory.order, 'O-9', '2026-06-20'), // exact duplicate
        ],
        enabledCategories: enabled,
      );

      expect(plan.items, hasLength(1));
      final item = plan.items.single;
      expect(item.key, 'order:O-9');
      expect(item.dueDateIso, '2026-06-05');
      expect(item.fireAtLocal, DateTime(2026, 6, 5, 9, 0, 0));
      expect(plan.skips, isEmpty);
    });

    test('keeps different categories with the same id independently', () {
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.order, 'ID-1', '2026-06-01'),
          c(ReminderCategory.task, 'ID-1', '2026-06-02'),
        ],
        enabledCategories: enabled,
      );

      expect(plan.items, hasLength(2));
      expect(
        plan.items.map((i) => i.key),
        unorderedEquals(['order:ID-1', 'task:ID-1']),
      );
    });

    test('moving a due date retains identity and changes its fire time', () {
      final before = planDueReminders(
        now: now,
        candidates: [c(ReminderCategory.order, 'O-9', '2026-06-05')],
        enabledCategories: enabled,
      ).items.single;
      final after = planDueReminders(
        now: now,
        candidates: [c(ReminderCategory.order, 'O-9', '2026-06-20')],
        enabledCategories: enabled,
      ).items.single;
      expect(after.key, before.key);
      expect(after.fireAtLocal, DateTime(2026, 6, 20, 9));
      expect(after.fireAtLocal, isNot(before.fireAtLocal));
    });

    test('keys are unique across the whole plan', () {
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.order, 'O-1', '2026-06-01'),
          c(ReminderCategory.order, 'O-2', '2026-06-01'),
          c(ReminderCategory.task, 'T-1', '2026-06-01'),
        ],
        enabledCategories: enabled,
      );
      expect(plan.items.map((i) => i.key).toSet(), hasLength(3));
    });
  });

  group('local date boundary', () {
    test('fires on due day at 09:00 local when due day is tomorrow', () {
      final plan = planDueReminders(
        now: DateTime(2026, 5, 15, 8, 0),
        candidates: [c(ReminderCategory.order, 'O-T', '2026-05-16')],
        enabledCategories: enabled,
      );

      expect(plan.items, hasLength(1));
      expect(
        plan.items.single.fireAtLocal,
        DateTime(2026, 5, 16, 9, 0, 0),
      );
    });

    test('fires on due day at 09:00 local across the midnight boundary', () {
      // 23:30 on the day before the due date: tomorrow 09:00 is in the
      // future, so it is planned.
      final plan = planDueReminders(
        now: DateTime(2026, 5, 15, 23, 30),
        candidates: [c(ReminderCategory.task, 'T-M', '2026-05-16')],
        enabledCategories: enabled,
      );

      expect(plan.items.single.fireAtLocal, DateTime(2026, 5, 16, 9, 0, 0));
    });

    test('today is skipped once 09:00 local has been reached or passed', () {
      final plan = planDueReminders(
        now: DateTime(2026, 5, 15, 9, 0),
        candidates: [c(ReminderCategory.order, 'O-TODAY', '2026-05-15')],
        enabledCategories: enabled,
      );

      expect(plan.items, isEmpty);
      expect(plan.skips.single.reason, ReminderSkipReason.alreadyPassed);
    });

    test('today is planned when it is still before 09:00 local', () {
      final plan = planDueReminders(
        now: DateTime(2026, 5, 15, 8, 45),
        candidates: [c(ReminderCategory.order, 'O-TODAY', '2026-05-15')],
        enabledCategories: enabled,
      );

      expect(plan.items, hasLength(1));
      expect(
        plan.items.single.fireAtLocal,
        DateTime(2026, 5, 15, 9, 0, 0),
      );
    });
  });

  group('past times', () {
    test('skips due dates strictly before today', () {
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.order, 'P-1', '2026-05-14'), // yesterday
          c(ReminderCategory.task, 'P-2', '2025-05-15'), // last year
        ],
        enabledCategories: enabled,
      );

      expect(plan.items, isEmpty);
      expect(plan.skips, hasLength(2));
      expect(
        plan.skips.every((s) => s.reason == ReminderSkipReason.alreadyPassed),
        isTrue,
      );
    });

    test('a duplicate with an earlier, already-passed date does not clobber '
        'the valid one', () {
      // First occurrence is in the past and would be skipped; the second,
      // future occurrence must still be planned under the same key.
      final plan = planDueReminders(
        now: now,
        candidates: [
          c(ReminderCategory.order, 'O-7', '2026-05-01'),
          c(ReminderCategory.order, 'O-7', '2026-06-10'),
        ],
        enabledCategories: enabled,
      );

      expect(plan.items, hasLength(1));
      expect(plan.items.single.key, 'order:O-7');
      // Only the first occurrence was recorded as a skip.
      expect(
        plan.skips.single,
        equals(ReminderSkip(
          category: ReminderCategory.order,
          candidateId: 'O-7',
          reason: ReminderSkipReason.alreadyPassed,
        )),
      );
    });
  });

  group('determinism', () {
    test('shuffled input yields the same plan', () {
      final batch = [
        c(ReminderCategory.task, 'T-1', '2026-06-01'),
        c(ReminderCategory.order, 'O-1', '2026-06-02'),
        c(ReminderCategory.order, 'O-1', '2026-06-03'),
        c(ReminderCategory.order, 'O-2', '2026-02-30'),
        c(ReminderCategory.order, 'O-3', '2026-06-05', completed: true),
      ];
      final reversed = [...batch].reversed.toList();

      final a = planDueReminders(
        now: now,
        candidates: batch,
        enabledCategories: enabled,
      );
      final b = planDueReminders(
        now: now,
        candidates: reversed,
        enabledCategories: enabled,
      );

      expect(a.items.map((i) => i.key).toList(), b.items.map((i) => i.key));
      expect(
        a.items.map((i) => i.fireAtLocal).toList(),
        b.items.map((i) => i.fireAtLocal),
      );
      // Skips are deduplicated by key, so both plans carry one skip per
      // skipped (category, id) pair in the same deterministic order.
      expect(
        a.skips.map((s) => '${s.category.name}:${s.candidateId}').toList(),
        b.skips.map((s) => '${s.category.name}:${s.candidateId}').toList(),
      );
    });
  });
}
