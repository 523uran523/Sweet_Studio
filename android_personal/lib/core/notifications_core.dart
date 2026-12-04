import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/models.dart';
import 'money_format.dart';
import 'reminder_plan.dart';
import 'reminder_schedule.dart';

enum AlertCategory { orders, tasks, stock, expiry }

enum AlertSeverity { critical, warning, info }

class StudioAlert {
  const StudioAlert({
    required this.id,
    required this.category,
    required this.severity,
    required this.title,
    required this.detail,
  });

  final String id;
  final AlertCategory category;
  final AlertSeverity severity;
  final String title;
  final String detail;
}

List<StudioAlert> buildStudioAlerts({
  required List<Order> orders,
  required List<WorkItem> workItems,
  required List<InventoryItem> inventoryItems,
  required List<StockLot> stockLots,
  required StudioProfile profile,
  String? todayIso,
}) {
  final today = todayIso ?? todayIsoDate();
  final tomorrow = addDaysIso(today, 1);
  final soon = addDaysIso(today, 3);
  final alerts = <StudioAlert>[];

  if (profile.notifyOrders) {
    for (final ord in orders) {
      if (ord.status == OrderStatus.delivered ||
          ord.status == OrderStatus.closed ||
          ord.status == OrderStatus.cancelled ||
          ord.dueDate == null ||
          ord.dueDate!.isEmpty) {
        continue;
      }
      if (ord.dueDate!.compareTo(today) < 0) {
        alerts.add(
          StudioAlert(
            id: 'ord_overdue_${ord.id}',
            category: AlertCategory.orders,
            severity: AlertSeverity.critical,
            title: 'Просрочена выдача ${ord.orderNumber}: ${ord.title}',
            detail: '${ord.clientName} · срок ${ord.dueDate}',
          ),
        );
      } else if (ord.dueDate == today) {
        alerts.add(
          StudioAlert(
            id: 'ord_today_${ord.id}',
            category: AlertCategory.orders,
            severity: AlertSeverity.warning,
            title: 'Выдача сегодня ${ord.orderNumber}: ${ord.title}',
            detail: ord.clientName,
          ),
        );
      } else if (ord.dueDate == tomorrow) {
        alerts.add(
          StudioAlert(
            id: 'ord_tomorrow_${ord.id}',
            category: AlertCategory.orders,
            severity: AlertSeverity.info,
            title: 'Выдача завтра ${ord.orderNumber}: ${ord.title}',
            detail: '${ord.clientName} · ${ord.dueDate}',
          ),
        );
      }
    }
  }

  if (profile.notifyTasks) {
    for (final task in workItems) {
      if (task.stage == WorkStage.done ||
          task.type == WorkItemType.order ||
          task.dueDate == null ||
          task.dueDate!.isEmpty) {
        continue;
      }
      if (task.dueDate!.compareTo(today) < 0) {
        alerts.add(
          StudioAlert(
            id: 'task_overdue_${task.id}',
            category: AlertCategory.tasks,
            severity: AlertSeverity.warning,
            title: 'Просрочена задача: ${task.title}',
            detail: 'Срок ${task.dueDate}',
          ),
        );
      }
    }
  }

  if (profile.notifyStock) {
    for (final item in inventoryItems) {
      if (item.minQty > 0 && item.qtyOnHand <= item.minQty) {
        alerts.add(
          StudioAlert(
            id: 'low_${item.id}',
            category: AlertCategory.stock,
            severity:
                item.qtyOnHand <= 0 ? AlertSeverity.critical : AlertSeverity.warning,
            title: 'Низкий остаток: ${item.name}',
            detail: '${item.qtyOnHand} ${item.unit} (мин. ${item.minQty})',
          ),
        );
      }
    }
  }

  if (profile.notifyExpiry) {
    for (final lot in stockLots) {
      if (lot.status == StockLotStatus.active &&
          lot.remainingQty > 0 &&
          lot.expiresAt != null &&
          lot.expiresAt!.isNotEmpty &&
          lot.expiresAt!.compareTo(soon) <= 0) {
        final expired = lot.expiresAt!.compareTo(today) < 0;
        alerts.add(
          StudioAlert(
            id: 'exp_${lot.id}',
            category: AlertCategory.expiry,
            severity: expired ? AlertSeverity.critical : AlertSeverity.warning,
            title: expired
                ? 'Просрочена партия: ${lot.itemName}'
                : 'Истекает срок партии: ${lot.itemName}',
            detail: '${lot.lotCode} · до ${lot.expiresAt}',
          ),
        );
      }
    }
  }

  int rank(AlertSeverity s) {
    switch (s) {
      case AlertSeverity.critical:
        return 0;
      case AlertSeverity.warning:
        return 1;
      case AlertSeverity.info:
        return 2;
    }
  }

  alerts.sort((a, b) => rank(a.severity).compareTo(rank(b.severity)));
  return alerts;
}

class LocalReminderService {
  LocalReminderService._();
  static final LocalReminderService instance = LocalReminderService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _timeZonesReady = false;
  Future<void> _scheduleTail = Future.value();

  /// Serializes reconciliations so an older plan cannot overwrite a newer one.
  Future<void> syncScheduledReminders({
    required StudioProfile profile,
    required List<Order> orders,
    required List<WorkItem> workItems,
  }) {
    final orderCopy = List<Order>.of(orders);
    final taskCopy = List<WorkItem>.of(workItems);
    final next = _scheduleTail.catchError((Object _) {}).then((_) async {
      await init();
      if (!_initialized) throw StateError('Не удалось запустить планировщик уведомлений.');
      final now = DateTime.now();
      final plan = planDueReminders(
        now: now,
        enabledCategories: {
          if (profile.localNotificationsEnabled && profile.notifyOrders) ReminderCategory.order,
          if (profile.localNotificationsEnabled && profile.notifyTasks) ReminderCategory.task,
        },
        candidates: [
          for (final order in orderCopy)
            ReminderCandidate(
              category: ReminderCategory.order,
              id: order.id,
              dueDateIso: order.dueDate ?? '',
              completed: order.status == OrderStatus.delivered ||
                  order.status == OrderStatus.closed || order.status == OrderStatus.cancelled,
            ),
          for (final task in taskCopy)
            if (task.type != WorkItemType.order)
              ReminderCandidate(
                category: ReminderCategory.task,
                id: task.id,
                dueDateIso: task.dueDate ?? '',
                completed: task.stage == WorkStage.done,
              ),
        ],
      );
      final desired = dailyReminders(plan, now: now);
      final adapter = _AndroidDailyReminderAdapter(_plugin);
      var zone = '';
      if (desired.isNotEmpty) {
        if (!await areNotificationsEnabled()) {
          await reconcileDailyReminders(adapter: adapter, desired: [], zone: '');
          throw StateError('Системные уведомления отключены.');
        }
        if (!_timeZonesReady) {
          tzdata.initializeTimeZones();
          _timeZonesReady = true;
        }
        try {
          zone = await const MethodChannel('sweet_studio/timezone')
                  .invokeMethod<String>('getTimeZone') ?? '';
          // Fail visibly rather than schedule for the wrong time zone.
          tz.getLocation(zone);
        } catch (_) {
          await reconcileDailyReminders(adapter: adapter, desired: [], zone: '');
          rethrow;
        }
      }
      await reconcileDailyReminders(
        adapter: adapter, desired: desired, zone: zone,
      );
    });
    _scheduleTail = next;
    return next;
  }

  Future<void> init() async {
    if (_initialized) return;
    const androidSettings =
        AndroidInitializationSettings('@mipmap/launcher_icon');
    const settings = InitializationSettings(android: androidSettings);
    try {
      await _plugin.initialize(settings);
      _initialized = true;
    } catch (_) {
      // Safe no-op in headless unit tests where platform channels don't exist
    }
  }

  Future<bool> requestPermission() async {
    await init();
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await androidImpl?.requestNotificationsPermission();
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> areNotificationsEnabled() async {
    await init();
    try {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final enabled = await androidImpl?.areNotificationsEnabled();
      return enabled ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> showSummaryNotification({
    required String studioName,
    required List<StudioAlert> alerts,
  }) async {
    if (alerts.isEmpty) return false;
    await init();
    try {
      final enabled = await areNotificationsEnabled();
      if (!enabled) return false;

      const androidDetails = AndroidNotificationDetails(
        'sweet_studio_reminders',
        'Напоминания SweetStudio',
        channelDescription:
            'Выдачи заказов, просроченные задачи и остатки на устройстве',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );
      const details = NotificationDetails(android: androidDetails);
      final first = alerts.first;
      final body = alerts.length == 1
          ? '${first.title} (${first.detail})'
          : '${first.title} и ещё ${alerts.length - 1} напоминаний';
      await _plugin.show(
        1001,
        'SweetStudio · $studioName',
        body,
        details,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> showTestNotification(String studioName) async {
    await init();
    try {
      final enabled = await areNotificationsEnabled();
      if (!enabled) return false;
      const androidDetails = AndroidNotificationDetails(
        'sweet_studio_reminders',
        'Напоминания SweetStudio',
        channelDescription:
            'Выдачи заказов, просроченные задачи и остатки на устройстве',
        importance: Importance.high,
        priority: Priority.high,
      );
      await _plugin.show(
        1002,
        'SweetStudio · $studioName',
        'Локальные напоминания работают на этом устройстве',
        const NotificationDetails(android: androidDetails),
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}

class _AndroidDailyReminderAdapter implements ReminderScheduleAdapter {
  _AndroidDailyReminderAdapter(this.plugin);
  final FlutterLocalNotificationsPlugin plugin;

  @override
  Future<List<PendingDailyReminder>> pending() async => [
    for (final item in await plugin.pendingNotificationRequests())
      PendingDailyReminder(item.id, item.payload),
  ];

  @override
  Future<void> cancel(int id) => plugin.cancel(id);

  @override
  Future<void> schedule(DailyReminder reminder, String zone, String payload) async {
    final date = DateTime.parse(reminder.date);
    final when = tz.TZDateTime(tz.getLocation(zone), date.year, date.month, date.day, 9);
    const details = NotificationDetails(android: AndroidNotificationDetails(
      'sweet_studio_scheduled', 'Напоминания о заказах и задачах',
      channelDescription: 'Выдачи и задачи на сегодняшний день',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ));
    await plugin.zonedSchedule(
      reminder.notificationId, 'SweetStudio · напоминание', reminder.body, when, details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      payload: payload,
    );
  }
}
