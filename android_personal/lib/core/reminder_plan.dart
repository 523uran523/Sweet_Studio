// Pure planning for due-date reminder candidates.
//
// No plugin integration, no I/O, no wall-clock access: every decision is a
// deterministic function of the arguments. The caller owns scheduling/delivery;
// this file only computes *what* should fire *when* and *why something was
// skipped*.

/// Reminder categories that can be toggled on/off by the user.
enum ReminderCategory { order, task }

/// A single candidate input.
///
/// [dueDateIso] must be a `yyyy-MM-dd` calendar date. [completed] marks
/// terminal states (delivered, closed, cancelled, done, ...).
class ReminderCandidate {
  const ReminderCandidate({
    required this.category,
    required this.id,
    required this.dueDateIso,
    this.completed = false,
  });

  final ReminderCategory category;
  final String id;

  /// ISO date `yyyy-MM-dd`; may be malformed or empty.
  final String dueDateIso;

  /// Terminal flag: completed/delivered/cancelled items are skipped.
  final bool completed;

  @override
  String toString() =>
      'ReminderCandidate(${category.name}:$id: $dueDateIso'
      '${completed ? ': completed' : ''})';
}

/// Why a candidate produced no plan entry.
enum ReminderSkipReason {
  /// [ReminderCandidate.category] is not in
  /// `planDueReminders` [enabledCategories].
  categoryDisabled,

  /// [ReminderCandidate.completed] is true.
  completed,

  /// [ReminderCandidate.dueDateIso] is empty or not a valid `yyyy-MM-dd`
  /// calendar date (e.g. `2026-02-30`, `2026-13-01`, `2026-1-5`).
  malformedDate,

  /// The due time is not strictly in the future as of [now]:
  /// - due date strictly before today (local), or
  /// - due date is today but today's 09:00 local time is at or before [now].
  alreadyPassed,
}

/// One scheduled reminder.
class ReminderPlanItem {
  const ReminderPlanItem({
    required this.key,
    required this.category,
    required this.candidateId,
    required this.dueDateIso,
    required this.fireAtLocal,
  });

  /// Stable identity for the same object, even if its due date changes.
  final String key;

  final ReminderCategory category;
  final String candidateId;
  final String dueDateIso;

  /// Local time the reminder should fire: 09:00 on the due day.
  /// Constructed with [DateTime] (local), never `DateTime.utc`.
  final DateTime fireAtLocal;

  @override
  String toString() =>
      'ReminderPlanItem(key: $key, category: ${category.name}, '
      'id: $candidateId, dueDate: $dueDateIso, fireAtLocal: $fireAtLocal)';
}

/// One skipped candidate with the reason.
class ReminderSkip {
  const ReminderSkip({
    required this.category,
    required this.candidateId,
    required this.reason,
  });

  final ReminderCategory category;
  final String candidateId;
  final ReminderSkipReason reason;

  @override
  bool operator ==(Object other) =>
      other is ReminderSkip &&
      other.category == category &&
      other.candidateId == candidateId &&
      other.reason == reason;

  @override
  int get hashCode =>
      Object.hash(category, candidateId, reason);

  @override
  String toString() =>
      'ReminderSkip(${category.name}:$candidateId: $reason)';
}

/// Result of [planDueReminders].
class ReminderPlan {
  const ReminderPlan({this.items = const [], this.skips = const []});

  final List<ReminderPlanItem> items;
  final List<ReminderSkip> skips;

  bool get isEmpty => items.isEmpty;
}

/// A single notification per calendar day avoids ID collisions and duplicates.
class DailyReminder {
  const DailyReminder({required this.date, required this.orders, required this.tasks});
  final String date;
  final int orders;
  final int tasks;

  int get notificationId => 100000000 + int.parse(date.replaceAll('-', ''));
  String get body => 'Заказов к выдаче: $orders · задач на сегодня: $tasks';
}

List<DailyReminder> dailyReminders(ReminderPlan plan, {required DateTime now}) {
  final endExclusive = DateTime(now.year, now.month, now.day + 91);
  final groups = <String, List<int>>{};
  for (final item in plan.items) {
    if (!item.fireAtLocal.isBefore(endExclusive)) continue;
    final counts = groups.putIfAbsent(item.dueDateIso, () => [0, 0]);
    counts[item.category == ReminderCategory.order ? 0 : 1]++;
  }
  final dates = groups.keys.toList()..sort();
  return [for (final date in dates)
    DailyReminder(date: date, orders: groups[date]![0], tasks: groups[date]![1])];
}


/// Deterministic identity for a candidate: `<category>:<id>`.
String reminderKey(ReminderCandidate c) =>
    '${c.category.name}:${c.id}';

/// Internal bookkeeping for dedup: tracks the earliest due time seen for a
/// given (category, id) pair while scanning candidates in input order.
class _PlannedEntry {
  const _PlannedEntry(this.dueAt, this.item);
  final DateTime dueAt;
  final ReminderPlanItem item;
}

/// Pure planning function for due-date reminders.
///
/// Inputs:
///  * [now] – current local [DateTime] (never read internally),
///  * [candidates] – candidate inputs,
///  * [enabledCategories] – categories whose reminders are active.
///
/// Rules (applied per candidate, in this order):
///  1. Skip if the category is disabled.
///  2. Skip if [ReminderCandidate.completed].
///  3. Skip if the due date is empty or not a valid calendar date
///     (`yyyy-MM-dd`, 1-12 month, valid day for that month including
///     leap years).
///  4. Skip if already passed: due date before today (local), or due date
///     equals today and today's 09:00 local time is at or before [now].
///  5. Otherwise plan an item firing at 09:00 local on the due day.
///
/// Deduplication: candidates sharing the same category and id collapse to a
/// single plan item (the due-day identity). The earliest valid, non-skipped
/// due date for that identity wins. Already-skipped occurrences are recorded
/// in [ReminderPlan.skips]; skipped candidates never override a planned one.
ReminderPlan planDueReminders({
  required DateTime now,
  required List<ReminderCandidate> candidates,
  required Set<ReminderCategory> enabledCategories,
}) {
  final items = <ReminderPlanItem>[];
  final skips = <ReminderSkip>[];
  // identityKey → (dueAt, item) for the earliest valid candidate seen so far.
  final seen = <String, _PlannedEntry>{};

  for (final c in candidates) {
    // 1. Disabled category.
    if (!enabledCategories.contains(c.category)) {
      skips.add(ReminderSkip(
        category: c.category,
        candidateId: c.id,
        reason: ReminderSkipReason.categoryDisabled,
      ));
      continue;
    }

    // 2. Terminal / completed.
    if (c.completed) {
      skips.add(ReminderSkip(
        category: c.category,
        candidateId: c.id,
        reason: ReminderSkipReason.completed,
      ));
      continue;
    }

    // 3. Malformed / not a real calendar date.
    final parsed = _parseIsoDate(c.dueDateIso);
    if (parsed == null) {
      skips.add(ReminderSkip(
        category: c.category,
        candidateId: c.id,
        reason: ReminderSkipReason.malformedDate,
      ));
      continue;
    }

    // 4. Already passed.
    final dueAt = DateTime(parsed.year, parsed.month, parsed.day, 9, 0, 0);
    final todayStart = DateTime(now.year, now.month, now.day);
    if (dueAt.isBefore(todayStart) ||
        (parsed == todayStart && !dueAt.isAfter(now))) {
      skips.add(ReminderSkip(
        category: c.category,
        candidateId: c.id,
        reason: ReminderSkipReason.alreadyPassed,
      ));
      continue;
    }

    // 5. Plan it; dedupe by (category, id) keeping the earliest due date.
    final identityKey = '${c.category.name}:${c.id}';
    final existing = seen[identityKey];
    if (existing == null || dueAt.isBefore(existing.dueAt)) {
      final item = ReminderPlanItem(
        key: reminderKey(c),
        category: c.category,
        candidateId: c.id,
        dueDateIso: c.dueDateIso,
        fireAtLocal: dueAt,
      );
      seen[identityKey] = _PlannedEntry(dueAt, item);
      if (existing == null) {
        items.add(item);
      } else {
        // Replace the earlier entry in the list with the better one.
        items[items.indexOf(existing.item)] = item;
      }
    }
  }

  items.sort((a, b) => a.key.compareTo(b.key));
  // Deduplicate skips: one skip record per (category, id, reason).
  final seenSkips = <String, ReminderSkip>{};
  final uniqueSkips = <ReminderSkip>[];
  for (final s in skips) {
    final skipKey = '${s.category.name}:${s.candidateId}:${s.reason.name}';
    if (!seenSkips.containsKey(skipKey)) {
      seenSkips[skipKey] = s;
      uniqueSkips.add(s);
    }
  }
  uniqueSkips.sort(
    (a, b) =>
        '${a.category.name}:${a.candidateId}:${a.reason.name}'.compareTo(
          '${b.category.name}:${b.candidateId}:${b.reason.name}',
        ),
  );
  return ReminderPlan(items: items, skips: uniqueSkips);
}

/// Parses a strict `yyyy-MM-dd` string into a [DateTime] or null.
///
/// Validates the shape with a fixed pattern (no 2-digit years, no single
/// digit month/day) and that the date exists on the calendar (handles
/// leap years, e.g. `2024-02-29` is valid, `2026-02-29` is not).
DateTime? _parseIsoDate(String s) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return null;
  final y = int.tryParse(s.substring(0, 4));
  final m = int.tryParse(s.substring(5, 7));
  final d = int.tryParse(s.substring(8, 10));
  if (y == null || m == null || d == null) return null;
  if (y < 1 || y > 9999) return null;
  if (m < 1 || m > 12) return null;
  if (d < 1) return null;
  // DateTime throws RangeError for impossible dates such as Feb 30,
  // which also covers the leap-year day-of-month check for Feb 29.
  try {
    final probe = DateTime(y, m, d);
    if (probe.year != y || probe.month != m || probe.day != d) return null;
    return probe;
  } on RangeError {
    return null;
  }
}
