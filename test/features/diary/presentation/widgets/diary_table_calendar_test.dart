import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_table_calendar.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

Widget _app({
  double textScale = 1.0,
  Locale locale = const Locale('en'),
  Map<String, TrackedDayEntity> trackedDaysMap = const {},
  Set<String> daysWithEntries = const {},
}) =>
    ChangeNotifierProvider<EnergyUnitProvider>(
      create: (_) => EnergyUnitProvider(),
      child: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: S.supportedLocales,
        home: Scaffold(
          body: DiaryTableCalendar(
            onDateSelected: (_, _) {},
            calendarDurationDays: const Duration(days: 365),
            focusedDate: DateTime(2026, 8, 24),
            currentDate: DateTime(2026, 8, 24),
            selectedDate: DateTime(2026, 8, 24),
            trackedDaysMap: trackedDaysMap,
            daysWithEntries: daysWithEntries,
          ),
        ),
      ),
    ),
    );

void main() {
  testWidgets('the weekday headings are not clipped at large font sizes',
      (tester) async {
    // #766. `TableCalendar`'s `daysOfWeekHeight` defaults to a flat 16.0,
    // and the headings are `labelSmall` — 11sp on a 1.45 line height, which
    // is exactly 16 logical pixels. The row therefore has *no* slack at the
    // default text size, and every step above it is clipped. Nothing throws
    // and no overflow stripes appear, because a fixed-height box clipping
    // its child is not a RenderFlex overflowing.
    for (final scale in const [1.0, 1.3, 1.5, 2.0]) {
      await tester.pumpWidget(_app(textScale: scale));
      await tester.pumpAndSettle();

      // The painted size cannot show this. Each heading sits in a
      // `SizedBox(height: daysOfWeekHeight)`, which is a *tight* constraint,
      // so the paragraph is squeezed to whatever the box allows and reports
      // that as its size however much it actually needs. Ask what it wants.
      final heading = tester.renderObject<RenderParagraph>(
        find.text('Mon').first,
      );
      final wanted = heading.getMaxIntrinsicHeight(heading.size.width);
      final given = tester
          .getSize(
            find
                .ancestor(of: find.text('Mon'), matching: find.byType(SizedBox))
                .first,
          )
          .height;

      expect(
        given,
        greaterThanOrEqualTo(wanted),
        reason: 'at ${scale}x a heading needs ${wanted}px and its row gives '
            '${given}px, so the top and bottom of the label are cut off',
      );
    }
  });

  // #1442. `table_calendar` with no `locale:` falls back to `en_US`, so the
  // month header and the day-of-week headings stayed English even when the
  // rest of the Diary followed the app locale. The header and the headings
  // both come from the same formatter, so the header is the one we check.
  testWidgets(
    'the month header follows the app locale (German August → "August")',
    (tester) async {
      await tester.pumpWidget(_app(locale: const Locale('de')));
      await tester.pumpAndSettle();

      expect(find.text('August 2026'), findsOneWidget);
    },
  );

  testWidgets(
    'the month header follows the app locale (Spanish August → "agosto")',
    (tester) async {
      await tester.pumpWidget(_app(locale: const Locale('es')));
      await tester.pumpAndSettle();

      expect(find.text('agosto de 2026'), findsOneWidget);
    },
  );

  testWidgets('the month header stays English when the app is English',
      (tester) async {
    await tester.pumpWidget(_app(locale: const Locale('en')));
    await tester.pumpAndSettle();

    expect(find.text('August 2026'), findsOneWidget);
  });

  // A day-boundary move keeps the row of a day it left with no entries,
  // for its goals (#1440). The marker follows what is logged on a day, not
  // the row's totals, which say neither thing reliably.
  TrackedDayEntity row(int date, double tracked) => TrackedDayEntity(
        day: DateTime(2026, 8, date),
        calorieGoal: 2000,
        caloriesTracked: tracked,
        carbsTracked: tracked / 10,
        fatTracked: 0,
        proteinTracked: 0,
      );
  // A logged day is marked with its net value: "+200" left, "\u2212300" over.
  final markers = find.byWidgetPredicate(
    (w) => w is Text && RegExp(r'^[+\u2212]\d+$').hasMatch(w.data ?? ''),
  );

  testWidgets('a logged day shows what was left or went over its goal',
      (tester) async {
    await tester.pumpWidget(_app(
      trackedDaysMap: {'2026-08-20': row(20, 1800), '2026-08-21': row(21, 2300)},
      daysWithEntries: {'2026-08-20', '2026-08-21'},
    ));
    await tester.pumpAndSettle();

    expect(find.text('+200'), findsOneWidget);
    expect(find.text('\u2212300'), findsOneWidget);
  });

  testWidgets('a row kept with no entries gets no marker (#1440)',
      (tester) async {
    await tester.pumpWidget(_app(
      trackedDaysMap: {'2026-08-20': row(20, 1800), '2026-08-21': row(21, 0)},
      daysWithEntries: {'2026-08-20'},
    ));
    await tester.pumpAndSettle();

    expect(markers, findsOneWidget);
  });

  testWidgets('a day of only zero-calorie entries is still marked',
      (tester) async {
    // Black coffee, water, a food with no nutrients filled in: nothing
    // counted, but something was logged.
    await tester.pumpWidget(_app(
      trackedDaysMap: {'2026-08-20': row(20, 0)},
      daysWithEntries: {'2026-08-20'},
    ));
    await tester.pumpAndSettle();

    expect(markers, findsOneWidget);
  });

  testWidgets('a rounding residue on an emptied day leaves no marker',
      (tester) async {
    // Deleting an entry subtracts it from the row's running totals, which
    // can stop just short of zero.
    final residue = row(20, 0.1 + 0.2 - 0.3);
    expect(residue.hasConsumed, isTrue);

    await tester.pumpWidget(_app(trackedDaysMap: {'2026-08-20': residue}));
    await tester.pumpAndSettle();

    expect(markers, findsNothing);
  });

  // The logged days are filled by their calories so a month reads at a
  // glance: green at or under the goal, red over it.
  Color? fillOf(WidgetTester tester, int date) {
    final cell = find.byKey(ValueKey('rated-day-2026-8-$date'));
    if (cell.evaluate().isEmpty) return null;
    final inner = tester
        .widgetList<Container>(
          find.descendant(of: cell, matching: find.byType(Container)),
        )
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((d) => d.color != null);
    return inner.color;
  }

  testWidgets('logged days are filled green under and red over the goal',
      (tester) async {
    await tester.pumpWidget(_app(
      trackedDaysMap: {
        '2026-08-19': row(19, 2000), // exactly the goal
        '2026-08-20': row(20, 1800),
        '2026-08-21': row(21, 2300),
        '2026-08-22': row(22, 900),
      },
      daysWithEntries: {'2026-08-19', '2026-08-20', '2026-08-21'},
    ));
    await tester.pumpAndSettle();

    const green = Color(0xFF16A34A);
    const red = Color(0xFFDC2626);
    expect(fillOf(tester, 19), green);
    expect(fillOf(tester, 20), green);
    expect(fillOf(tester, 21), red);
    // A row with no entries is not filled, nor a day with no row.
    expect(fillOf(tester, 22), isNull);
    expect(fillOf(tester, 23), isNull);
    // The net value under the day matches its fill.
    final over = tester.widget<Text>(find.text('\u2212300'));
    expect(over.style?.color, red);
    final under = tester.widget<Text>(find.text('+200'));
    expect(under.style?.color, green);
  });

  testWidgets('only today breathes, logged or not', (tester) async {
    Finder breathing(String day) => find.descendant(
          of: find.byType(Breathing),
          matching: find.text(day),
        );
    // The 24th is today.
    for (final logged in [
      <int>[],
      [23, 24, 25],
    ]) {
      final rows = {for (final d in logged) '2026-08-$d': row(d, 1500)};
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(trackedDaysMap: rows, daysWithEntries: rows.keys.toSet()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Breathing), findsOneWidget);
      expect(breathing('24'), findsOneWidget);
    }
  });

  testWidgets('a logged today and the selected day keep a ring', (
    tester,
  ) async {
    await tester.pumpWidget(_app(
      trackedDaysMap: {'2026-08-24': row(24, 2500)},
      daysWithEntries: {'2026-08-24'},
    ));
    await tester.pumpAndSettle();

    final cell = tester.widget<Container>(
      find.byKey(const ValueKey('rated-day-2026-8-24')),
    );
    final ring = cell.decoration as BoxDecoration;
    expect(ring.border, isNotNull);
    expect(fillOf(tester, 24), const Color(0xFFDC2626));
    expect(find.text('24'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
