import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/calculator_core.dart';
import '../core/money_format.dart';
import '../core/notifications_core.dart';
import '../data/models.dart';
import '../state/studio_store.dart';
import '../ui/atelier_widgets.dart';
import '../ui/date_range_dialog.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.onOpenInventory,
    required this.onOpenFinance,
    required this.onOpenAlerts,
  });

  final VoidCallback onOpenInventory;
  final VoidCallback onOpenFinance;
  final VoidCallback onOpenAlerts;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _periodDays = 30; // -1 = custom, 0 = all, otherwise trailing days
  DateTimeRange? _customPeriod;

  bool _inPeriod(String iso) {
    if (_periodDays == 0) return true;
    final dateOnly = iso.length >= 10 ? iso.substring(0, 10) : iso;
    if (_periodDays == -1) {
      final range = _customPeriod;
      if (range == null) return false;
      return dateOnly.compareTo(todayIsoDate(range.start)) >= 0 &&
          dateOnly.compareTo(todayIsoDate(range.end)) <= 0;
    }
    final today = todayIsoDate();
    final start = addDaysIso(today, -(_periodDays - 1));
    return dateOnly.compareTo(start) >= 0 && dateOnly.compareTo(today) <= 0;
  }

  String get _periodLabel {
    switch (_periodDays) {
      case 1: return 'Сегодня';
      case 7: return '7 дней';
      case 30: return '30 дней';
      case -1:
        final range = _customPeriod;
        if (range == null) return 'Свой период';
        String date(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
        return '${date(range.start)} – ${date(range.end)}';
      default: return 'Всё время';
    }
  }

  Future<void> _selectPeriod(int value) async {
    if (value != -1) {
      setState(() => _periodDays = value);
      return;
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showCompactDateRangeDialog(
      context,
      initialRange: _customPeriod ?? DateTimeRange(start: today.subtract(const Duration(days: 29)), end: today),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _customPeriod = picked;
      _periodDays = -1;
    });
  }

  String _formatDuration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<StudioStore>();
    final p = store.palette;
    final hide = store.hideBalances;
    final curr = store.profile.currencySymbol;
    final today = todayIsoDate();
    final soonDate = addDaysIso(today, 3);

    final periodTx =
        store.moneyTransactions.where((t) => _inPeriod(t.occurredAt)).toList();
    final cashSummary = netCashTotals(periodTx, history: store.moneyTransactions);

    final recognizedOrders = store.orders.where((o) {
      if (!isOrderRevenueRecognized(o)) return false;
      final date = orderRevenueRecognitionDateIso(o);
      return date != null && _inPeriod(date);
    });
    final recognizedRevenue =
        recognizedOrders.fold<int>(0, (s, o) => s + o.priceCents);

    final accountsTotal =
        store.accounts.fold<int>(0, (s, a) => s + a.balanceCents);

    final receivables = store.orders
        .where((o) =>
            o.status != OrderStatus.cancelled && o.balanceDueCents > 0)
        .fold<int>(0, (s, o) => s + o.balanceDueCents);

    final upcomingPickups = store.orders
        .where((o) =>
            o.status != OrderStatus.delivered &&
            o.status != OrderStatus.closed &&
            o.status != OrderStatus.cancelled &&
            o.dueDate != null &&
            o.dueDate!.isNotEmpty &&
            o.dueDate!.compareTo(soonDate) <= 0)
        .toList()
      ..sort((a, b) => (a.dueDate ?? '').compareTo(b.dueDate ?? ''));

    final todayMinutes = store.timeEntries
        .where((e) => e.date == today)
        .fold<int>(0, (s, e) => s + e.minutes);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        if (store.profile.isDemoMode) ...[
          AtelierCard(
            color: p.surfaceAlt,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome, color: p.primary, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Включены демо-данные',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Вы можете изучать тестовый набор. При очистке удалятся все данные этой базы, включая добавленные вами записи и фотографии.',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    await store.updateProfile(store.profile.copyWith(isDemoMode: false));
                    if (context.mounted) {
                      showAtelierMessage(context, 'Все записи и фотографии сохранены.');
                    }
                  },
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Оставить все данные'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Очистить демо-данные?'),
                        content: const Text(
                          'Будут удалены все рецепты, заказы, клиенты, операции и фотографии в этой базе, в том числе добавленные вами. Сначала сохраните резервную копию. Останется чистая база с кассой «Наличные».',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Отмена'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Очистить'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true && context.mounted) {
                      await store.switchToCleanWorkspace();
                      if (context.mounted) {
                        showAtelierMessage(context, 'Чистая база готова к работе.');
                      }
                    }
                  },
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: const Text('Очистить демо и начать с нуля'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Period selector
        Align(
          alignment: Alignment.centerLeft,
          child: PopupMenuButton<int>(
            tooltip: 'Период показателей',
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            initialValue: _periodDays,
            onSelected: _selectPeriod,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 1, child: Text('Сегодня')),
              PopupMenuItem(value: 7, child: Text('7 дней')),
              PopupMenuItem(value: 30, child: Text('30 дней')),
              PopupMenuItem(value: -1, child: Text('Свой период')),
              PopupMenuItem(value: 0, child: Text('Всё время')),
            ],
            child: Material(
              color: p.surface,
              shape: StadiumBorder(side: BorderSide(color: p.border)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(_periodLabel, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 8),
                    const Icon(Icons.arrow_drop_down),
                  ]),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),

        // 2x2 metrics grid
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'Денежный поток',
                value: cashSummary.unresolvedReversalCount > 0
                    ? 'Нет данных'
                    : formatMoneyCents(cashSummary.netCents, hide: hide, currencySymbol: curr),
                hint: cashSummary.unresolvedReversalCount > 0
                    ? 'Не найдена исходная операция для сторно.'
                    : 'Приход: ${formatMoneyCents(cashSummary.incomeCents, hide: hide, currencySymbol: curr)}',
                icon: Icons.account_balance_wallet_outlined,
                accentColor: cashSummary.unresolvedReversalCount > 0
                    ? p.warning
                    : (cashSummary.netCents >= 0 ? p.success : p.danger),
                onTap: widget.onOpenFinance,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'Признанная выручка',
                value: formatMoneyCents(
                  recognizedRevenue,
                  hide: hide,
                  currencySymbol: curr,
                ),
                hint: pluralOrders(recognizedOrders.length),
                icon: Icons.receipt_long_outlined,
                accentColor: p.primary,
                onTap: () => store.setTab(2),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: MetricTile(
                label: 'На счетах',
                value: formatMoneyCents(
                  accountsTotal,
                  hide: hide,
                  currencySymbol: curr,
                ),
                hint: '${store.accounts.length} сч.',
                icon: Icons.savings_outlined,
                onTap: widget.onOpenFinance,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricTile(
                label: 'К доплате',
                value: formatMoneyCents(
                  receivables,
                  hide: hide,
                  currencySymbol: curr,
                ),
                hint: 'Заказы с долгом',
                icon: Icons.schedule_outlined,
                accentColor: receivables > 0 ? p.warning : p.success,
                onTap: () => store.setTab(2),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Work Timer card
        AtelierCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.timer_outlined, color: p.primary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Таймер работы на кухне',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              Text(
                'Сегодня: ${pluralMinutes(todayMinutes)}',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _formatDuration(store.totalTimerSeconds),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: store.timerRunning ? p.primary : null,
                        ),
                  ),
                  if (!store.timerRunning)
                    FilledButton.icon(
                      onPressed: () => store.startTimer(),
                      icon: const Icon(Icons.play_arrow, size: 18),
                      label: Text(
                        store.accumulatedSeconds > 0 ? 'Продолжить' : 'Старт',
                      ),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: () => store.pauseTimer(),
                      icon: const Icon(Icons.pause, size: 18),
                      label: const Text('Пауза'),
                    ),
                  if (store.totalTimerSeconds > 0) ...[
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Сохранить время',
                      onPressed: () async {
                        final mins = await store.stopAndSaveTimer();
                        if (context.mounted) {
                          showAtelierMessage(
                            context,
                            mins > 0
                                ? 'Записано в табель: ${pluralMinutes(mins)}'
                                : 'Таймер сброшен',
                          );
                        }
                      },
                      icon: const Icon(Icons.stop),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Alerts preview
        if (store.alerts.isNotEmpty) ...[
          SectionHeader(
            title: 'Требует внимания (${store.alerts.length})',
            trailing: TextButton(
              onPressed: widget.onOpenAlerts,
              child: const Text('Все'),
            ),
          ),
          const SizedBox(height: 8),
          AtelierCard(
            onTap: widget.onOpenAlerts,
            child: Column(
              children: [
                for (var i = 0;
                    i < (store.alerts.length > 3 ? 3 : store.alerts.length);
                    i++) ...[
                  if (i > 0) const Divider(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        store.alerts[i].severity == AlertSeverity.critical
                            ? Icons.error_outline
                            : Icons.notifications_active_outlined,
                        size: 18,
                        color: store.alerts[i].severity == AlertSeverity.critical
                            ? p.danger
                            : p.warning,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              store.alerts[i].title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              store.alerts[i].detail,
                              style: TextStyle(fontSize: 12, color: p.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Upcoming pickups
        SectionHeader(
          title: 'Ближайшие выдачи',
          subtitle: 'Заказы со сроком сегодня и в ближайшие 3 дня',
          trailing: TextButton(
            onPressed: () => store.setTab(2),
            child: const Text('К заказам'),
          ),
        ),
        const SizedBox(height: 8),
        if (upcomingPickups.isEmpty)
          EmptyAtelierState(
            icon: Icons.event_available_outlined,
            title: 'Ближайших выдач нет',
            description:
                'Добавьте заказ во вкладке «Заказы», чтобы видеть график выдач на главной.',
            actionLabel: 'Перейти к заказам',
            onAction: () => store.setTab(2),
          )
        else
          for (final ord in upcomingPickups.take(5)) ...[
            AtelierCard(
              onTap: () => store.setTab(2),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '${ord.orderNumber} · ${ord.clientName}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (ord.dueDate != null &&
                                ord.dueDate!.compareTo(today) < 0)
                              StatusBadge(label: 'Просрочен', color: p.danger)
                            else if (ord.dueDate == today)
                              StatusBadge(label: 'Сегодня', color: p.warning),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          ord.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        ord.dueDate ?? '',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        formatMoneyCents(ord.priceCents,
                            hide: hide, currencySymbol: curr),
                        style: TextStyle(fontSize: 12, color: p.primary),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],

        const SizedBox(height: 10),
        SectionHeader(title: 'Быстрый переход'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              avatar: const Icon(Icons.kitchen_outlined, size: 18),
              label: const Text('Кладовая и Производство'),
              onPressed: widget.onOpenInventory,
            ),
            ActionChip(
              avatar: const Icon(Icons.analytics_outlined, size: 18),
              label: const Text('Финансы и Аналитика'),
              onPressed: widget.onOpenFinance,
            ),
            ActionChip(
              avatar: const Icon(Icons.calculate_outlined, size: 18),
              label: const Text('Рецепты и Калькулятор'),
              onPressed: () => store.setTab(3),
            ),
          ],
        ),
      ],
    );
  }
}
