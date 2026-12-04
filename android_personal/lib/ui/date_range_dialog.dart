import 'package:flutter/material.dart';

/// Returns an inclusive local-date range, or null when the user cancels.
Future<DateTimeRange?> showCompactDateRangeDialog(
  BuildContext context, {
  required DateTimeRange initialRange,
}) => showDialog<DateTimeRange>(
  context: context,
  builder: (_) => _CompactDateRangeDialog(initialRange: initialRange),
);

class _CompactDateRangeDialog extends StatefulWidget {
  const _CompactDateRangeDialog({required this.initialRange});
  final DateTimeRange initialRange;

  @override
  State<_CompactDateRangeDialog> createState() => _CompactDateRangeDialogState();
}

class _CompactDateRangeDialogState extends State<_CompactDateRangeDialog> {
  late final TextEditingController _start;
  late final TextEditingController _end;
  String? _error;

  String _format(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year.toString().padLeft(4, '0')}';

  DateTime? _parse(String raw) {
    final match = RegExp(r'^(\d{2})\.(\d{2})\.(\d{4})$').firstMatch(raw.trim());
    if (match == null) return null;
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    if (year < 1900 || year > 2100 || month < 1 || month > 12 || day < 1) return null;
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day) return null;
    return date;
  }

  @override
  void initState() {
    super.initState();
    _start = TextEditingController(text: _format(widget.initialRange.start));
    _end = TextEditingController(text: _format(widget.initialRange.end));
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  Future<void> _chooseCalendar() async {
    final start = _parse(_start.text);
    final end = _parse(_end.text);
    final initial = start != null && end != null && !start.isAfter(end)
        ? DateTimeRange(start: start, end: end)
        : widget.initialRange;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: initial,
      helpText: 'Выберите период',
      saveText: 'Выбрать',
    );
    if (!mounted || picked == null) return;
    setState(() {
      _start.text = _format(picked.start);
      _end.text = _format(picked.end);
      _error = null;
    });
  }

  void _apply() {
    final start = _parse(_start.text);
    final end = _parse(_end.text);
    if (start == null || end == null) {
      setState(() => _error = 'Введите даты в формате дд.мм.гггг.');
      return;
    }
    if (start.isAfter(end)) {
      setState(() => _error = 'Дата начала должна быть не позже даты конца.');
      return;
    }
    Navigator.of(context).pop(DateTimeRange(start: start, end: end));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(children: [
      const Expanded(child: Text('Свой период')),
      IconButton(tooltip: 'Выбрать в календаре', onPressed: _chooseCalendar, icon: const Icon(Icons.calendar_month_outlined)),
    ]),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _start, keyboardType: TextInputType.text, decoration: const InputDecoration(labelText: 'Дата начала', hintText: 'дд.мм.гггг')),
      const SizedBox(height: 12),
      TextField(controller: _end, keyboardType: TextInputType.text, decoration: const InputDecoration(labelText: 'Дата конца', hintText: 'дд.мм.гггг')),
      if (_error != null) ...[const SizedBox(height: 10), Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
      FilledButton(onPressed: _apply, child: const Text('Применить')),
    ],
  );
}

