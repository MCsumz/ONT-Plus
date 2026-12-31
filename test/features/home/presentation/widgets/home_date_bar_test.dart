import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/home_date_bar.dart';
import 'package:opennutritracker/generated/l10n.dart';

import '../../../../helpers/test_l10n.dart';

// Before the configured start of the day, today is still the date before.
// Home says why, and leads to the setting.
void main() {
  tearDown(() => DayBoundaryCalc.clock = DateTime.now);

  Future<void> pump(
    WidgetTester tester, {
    required DateTime now,
    required DateTime today,
    DateTime? day,
    int dayStartMinutes = 240,
    VoidCallback? onDayStart,
  }) {
    DayBoundaryCalc.clock = () => now;
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: S.supportedLocales,
        home: Scaffold(
          body: HomeDateBar(
            day: day ?? today,
            today: today,
            dayStartMinutes: dayStartMinutes,
            onDayStart: onDayStart,
            canGoBack: true,
            canGoForward: true,
            onPrevious: () {},
            onNext: () {},
            onToday: () {},
            onPick: (_) {},
            onCopyDay: () {},
            firstDay: DateTime(2020),
            lastDay: DateTime(2030),
          ),
        ),
      ),
    );
  }

  final hint = find.text(l10nEn.homeDayStartHint('04:00'));
  final the30th = DateTime(2026, 12, 30);
  final the31st = DateTime(2026, 12, 31);

  testWidgets('at night it says when the new day starts, and changes it', (
    tester,
  ) async {
    var taps = 0;
    await pump(
      tester,
      now: DateTime(2026, 12, 31, 2, 7),
      today: the30th,
      onDayStart: () => taps++,
    );
    expect(hint, findsOneWidget);
    await tester.tap(hint);
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.byType(DatePickerDialog), findsNothing);
  });

  testWidgets('says nothing once it has started, or on another day', (
    tester,
  ) async {
    await pump(tester, now: DateTime(2026, 12, 31, 4, 7), today: the31st);
    expect(hint, findsNothing);
    await pump(
      tester,
      now: DateTime(2026, 12, 31, 2, 7),
      today: the30th,
      day: the31st,
    );
    expect(hint, findsNothing);
  });
}
