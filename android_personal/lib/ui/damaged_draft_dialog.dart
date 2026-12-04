import 'package:flutter/material.dart';

/// Спрашивает у пользователя, что делать с повреждённым черновиком.
///
/// Возвращает `true` только если пользователь явно подтвердил удаление
/// во втором диалоге. Любое закрытие любого из диалогов (тап по фону,
/// кнопка «назад», «Отмена», «Сохранить») возвращает `false` — черновик
/// остаётся на месте.
Future<bool> confirmDiscardDamagedDraft(
  BuildContext context, {
  required String label,
}) async {
  final shouldDelete = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Черновик повреждён'),
      content: Text(
        'Черновик «$label» повреждён и не может быть открыт. '
        'Его можно сохранить как есть или удалить. При отмене данные сохранятся.',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Сохранить'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Удалить черновик'),
        ),
      ],
    ),
  );

  if (!context.mounted) return false;
  if (shouldDelete != true) return false;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Удалить черновик?'),
      content: Text(
        'Черновик «$label» будет удалён безвозвратно. '
        'Отменить это действие нельзя, восстановить данные не получится.',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Удалить'),
        ),
      ],
    ),
  );

  if (!context.mounted) return false;
  return confirmed == true;
}
