import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sweet_studio_personal/ui/date_range_dialog.dart';

void main() {
  testWidgets('compact range rejects invalid dates and returns inclusive range', (tester) async {
    DateTimeRange? selected;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ru', 'RU'),
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      supportedLocales: const [Locale('ru', 'RU')],
      home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () async { selected = await showCompactDateRangeDialog(context, initialRange: DateTimeRange(start: DateTime(2025, 1, 1), end: DateTime(2025, 1, 5))); },
        child: const Text('Открыть'),
      ))),
    ));
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Выбрать в календаре'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).first, '31.02.2025');
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(find.text('Введите даты в формате дд.мм.гггг.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '06.01.2025');
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(find.text('Дата начала должна быть не позже даты конца.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '02.01.2025');
    await tester.enterText(find.byType(TextField).last, '04.01.2025');
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(selected?.start, DateTime(2025, 1, 2));
    expect(selected?.end, DateTime(2025, 1, 4));
  });
}
