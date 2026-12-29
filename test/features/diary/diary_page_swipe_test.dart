import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/features/activity_detail/presentation/bloc/activity_detail_bloc.dart';
import 'package:opennutritracker/features/diary/diary_page.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/day_info_widget.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_table_calendar.dart';
import 'package:provider/provider.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';

final _today = DateTime(2026, 10, 11);

class _Config extends Fake implements GetConfigUsecase {
  @override
  Future<ConfigEntity> getConfig() async =>
      ConfigEntity(true, true, false, AppThemeEntity.system);
}

class _NoIntakes extends Fake implements GetIntakeUsecase {
  @override
  Future<Set<String>> getDayKeysWithIntakes(int offsetTotalMinutes) async => {};
}

class _NoTrackedDays extends Fake implements GetTrackedDayUsecase {
  @override
  Future<List<TrackedDayEntity>> getTrackedDaysByRange(
    DateTime start,
    DateTime end,
  ) async => [];
}

/// Answers every day with nothing logged, and like the real one emits
/// nothing for a state equal to the one it is in.
class _EmptyDays extends Fake implements CalendarDayBloc {
  final _states = StreamController<CalendarDayState>.broadcast();

  @override
  CalendarDayState state = CalendarDayInitial();

  @override
  Stream<CalendarDayState> get stream => _states.stream;

  @override
  void add(CalendarDayEvent event) {
    if (event is! LoadCalendarDayEvent) return;
    final day = DateTime(event.day.year, event.day.month, event.day.day);
    final next = CalendarDayLoaded(
      day, null, const [], const [], const [], const [], const [], //
      0, 0, 0, 0, 25, 25, 25, 25,
    );
    if (next == state) return;
    state = next;
    scheduleMicrotask(() => _states.add(next));
  }
}

class _FakeMealDetailBloc extends Fake implements MealDetailBloc {}

class _FakeActivityDetailBloc extends Fake implements ActivityDetailBloc {}

void main() {
  final locator = GetIt.instance;

  tearDown(() async {
    DayBoundaryCalc.clock = DateTime.now;
    await locator.reset();
  });

  Future<void> pumpDiary(WidgetTester tester) async {
    DayBoundaryCalc.clock = () => _today.add(const Duration(hours: 12));
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final diaryBloc = DiaryBloc(_NoTrackedDays(), _Config(), _NoIntakes());
    addTearDown(diaryBloc.close);
    locator
      ..registerSingleton<DiaryBloc>(diaryBloc)
      ..registerSingleton<CalendarDayBloc>(_EmptyDays())
      ..registerSingleton<MealDetailBloc>(_FakeMealDetailBloc())
      ..registerSingleton<ActivityDetailBloc>(_FakeActivityDetailBloc());
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => EnergyUnitProvider(),
        child: const MaterialApp(
          localizationsDelegates: [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: S.supportedLocales,
          home: Scaffold(body: DiaryPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final info = find.byType(DayInfoWidget);
  double x(WidgetTester tester) => tester.getTopLeft(info).dx;
  DateTime shown(WidgetTester tester) =>
      tester.widget<DayInfoWidget>(info).selectedDay;
  DateTime selected(WidgetTester tester) => tester
      .widget<DiaryTableCalendar>(find.byType(DiaryTableCalendar))
      .selectedDate;

  testWidgets('the day follows the finger, and the next slides in after it, '
      'even between two empty days', (tester) async {
    await pumpDiary(tester);
    expect(shown(tester), _today);

    final finger = await tester.startGesture(
      tester.getTopLeft(info) + const Offset(60, 30),
    );
    await finger.moveBy(const Offset(30, 0));
    await finger.moveBy(const Offset(150, 0));
    await tester.pump();
    expect(x(tester), greaterThan(100));
    await finger.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 230));
    await tester.pump();
    // Out to the right, and the day before comes in from the left.
    await tester.pump(const Duration(milliseconds: 60));
    expect(x(tester), lessThan(0));
    await tester.pumpAndSettle();
    expect(x(tester), 0);
    expect(shown(tester), DateTime(2026, 10, 10));
    expect(DateUtils.isSameDay(selected(tester), DateTime(2026, 10, 10)), true);
  });

  testWidgets('springs back instead of going past today', (tester) async {
    await pumpDiary(tester);
    await tester.flingFrom(
      tester.getTopLeft(info) + const Offset(300, 30),
      const Offset(-250, 0),
      1500,
    );
    await tester.pumpAndSettle();
    expect(x(tester), 0);
    expect(shown(tester), _today);
  });

  testWidgets('a day picked in the calendar slides in too', (tester) async {
    await pumpDiary(tester);
    tester
        .widget<DiaryTableCalendar>(find.byType(DiaryTableCalendar))
        .onDateSelected(DateTime.utc(2026, 10, 3), const {});
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(x(tester), lessThan(0));
    await tester.pumpAndSettle();
    expect(shown(tester), DateTime(2026, 10, 3));
  });
}
