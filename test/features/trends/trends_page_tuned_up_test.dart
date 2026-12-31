import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_weight_log_usecase.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';
import 'package:opennutritracker/features/trends/presentation/trends_page.dart';
import 'package:opennutritracker/features/trends/presentation/widgets/trends_cards.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/weight_trend_chart.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

import '../../fixture/physical_activity_entity_fixtures.dart';
import 'trends_insights_test.dart' show intake, meal;

class _FakeGetTrackedDayUsecase extends Fake implements GetTrackedDayUsecase {}

class _FakeGetWeightLogUsecase extends Fake implements GetWeightLogUsecase {}

class _FakeGetUserUsecase extends Fake implements GetUserUsecase {}

class _FakeGetConfigUsecase extends Fake implements GetConfigUsecase {}

class _FakeGetWaterIntakeUsecase extends Fake
    implements GetWaterIntakeUsecase {}

class _SeededTrendsBloc extends TrendsBloc {
  _SeededTrendsBloc(TrendsLoaded seeded)
    : super(
        _FakeGetTrackedDayUsecase(),
        _FakeGetWeightLogUsecase(),
        _FakeGetUserUsecase(),
        _FakeGetConfigUsecase(),
        _FakeGetWaterIntakeUsecase(),
      ) {
    emit(seeded);
  }

  @override
  void add(TrendsEvent event) {}
}

DateTime _today() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

/// A month of real-looking data: most days logged, bigger weekends, a
/// few favourite foods, evening runs, water and weigh-ins.
TrendsLoaded _month({BodyWeightUnit unit = BodyWeightUnit.kg}) {
  final today = _today();
  final days = <TrackedDayEntity>[];
  final intakes = <IntakeEntity>[];
  final activities = <UserActivityEntity>[];
  final water = <DateTime, int>{};
  final oats = meal(
    'Overnight oats',
    380,
    carbs: 60,
    fat: 7,
    protein: 13,
    fiber: 10,
    sugar: 12,
  );
  final chicken = meal(
    'Chicken & rice bowl with a very long name for wrapping',
    160,
    carbs: 18,
    fat: 4,
    protein: 14,
    fiber: 1,
    sodiumMg: 300,
  );
  final pizza = meal(
    'Pizza',
    270,
    carbs: 33,
    fat: 10,
    protein: 11,
    sugar: 4,
    sodiumMg: 600,
  );
  final apple = meal('Apple', 52, carbs: 14, fiber: 2.4, sugar: 10);
  for (var i = 0; i < 30; i++) {
    final d = DateTime(today.year, today.month, today.day - i);
    if (i % 9 == 4) continue; // a few unlogged days
    final weekend = d.weekday >= DateTime.saturday;
    final kcal = weekend ? 2700.0 : 1900.0 + (i % 3) * 120;
    days.add(
      TrackedDayEntity(
        day: d,
        calorieGoal: 2100,
        caloriesTracked: kcal,
        carbsGoal: 260,
        fatGoal: 70,
        proteinGoal: 110,
        carbsTracked: kcal * 0.5 / 4,
        fatTracked: kcal * 0.3 / 9,
        proteinTracked: kcal * 0.2 / 4,
      ),
    );
    intakes
      ..add(
        intake(
          'o$i',
          oats,
          DateTime(d.year, d.month, d.day, 7, 30),
          grams: 200,
          type: IntakeTypeEntity.breakfast,
        ),
      )
      ..add(
        intake(
          'c$i',
          chicken,
          DateTime(d.year, d.month, d.day, 12, 45),
          grams: 400,
        ),
      )
      ..add(
        intake(
          'a$i',
          apple,
          DateTime(d.year, d.month, d.day, 16),
          grams: 150,
          type: IntakeTypeEntity.snack,
        ),
      );
    if (weekend) {
      intakes.add(
        intake(
          'p$i',
          pizza,
          DateTime(d.year, d.month, d.day, 22, 10),
          grams: 350,
          type: IntakeTypeEntity.dinner,
        ),
      );
    }
    if (i % 2 == 0) {
      activities.add(
        UserActivityEntity(
          'r$i',
          35,
          380,
          DateTime(d.year, d.month, d.day, 18),
          PhysicalActivityFixtures.vigorousRunning,
        ),
      );
    }
    water[d] = i % 3 == 0 ? 1200 : 2200;
  }
  return TrendsLoaded(
    rangeDays: 30,
    windowDays: 30,
    days: days,
    priorWeek: days.take(5).toList(),
    weight: [
      for (var i = 0; i < 5; i++)
        WeightLogEntity(
          date: DateTime(today.year, today.month, today.day - 28 + i * 7),
          weightKg: 82 - i * 0.6,
        ),
    ],
    bodyWeightUnit: unit,
    targetWeightKg: 75,
    waterByDay: water,
    waterGoalMl: 2000,
    intakes: intakes,
    activities: activities,
    bodyWeightKg: 80,
  );
}

Future<void> _pump(
  WidgetTester tester,
  TrendsLoaded state, {
  Size size = const Size(400, 9000),
  ThemeMode mode = ThemeMode.light,
  bool kilojoules = false,
}) async {
  locator.registerSingleton<TrendsBloc>(_SeededTrendsBloc(state));
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => EnergyUnitProvider(usesKilojoules: kilojoules),
      child: MaterialApp(
        theme: ThemeData.light(),
        darkTheme: ThemeData.dark(),
        themeMode: mode,
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: S.supportedLocales,
        home: const Scaffold(body: TrendsPage()),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  tearDown(() async => locator.reset());

  testWidgets('a month of data shows every card, with no overflow', (
    tester,
  ) async {
    await _pump(tester, _month());

    for (final card in [
      TrendsHeroCard,
      TrendsHintsCard,
      TrendsCaloriesCard,
      TrendsDayMapCard,
      TrendsWeekdayCard,
      TrendsMacrosCard,
      TrendsMealsCard,
      TrendsTopFoodsCard,
      TrendsNutrientsCard,
      TrendsActivityCard,
      TrendsFunFactsCard,
    ]) {
      expect(find.byType(card), findsOneWidget, reason: '$card');
    }
    expect(tester.takeException(), isNull);

    // Hints from the data: bigger weekends and late weekend pizza.
    expect(find.textContaining('Weekends run'), findsOneWidget);
    // The favourites, most logged first.
    expect(find.text('Overnight oats'), findsOneWidget);
    // Fun facts and a tip.
    expect(find.text('Fun facts'), findsOneWidget);
    expect(find.text('Tip of the day'), findsOneWidget);
    // Donuts for the energy split and the meals.
    expect(find.byType(PieChart), findsNWidgets(2));
    // Water: the goal met on the days with 2.2 l.
    expect(find.textContaining('Goal met on'), findsOneWidget);
    // Weight change over the range: 82.0 → 79.6 kg.
    expect(find.text('-2.4 kg in this range'), findsOneWidget);
  });

  testWidgets('the 7-day view shows the weight of a month', (tester) async {
    final month = _month();
    await _pump(
      tester,
      TrendsLoaded(
        rangeDays: 7,
        windowDays: 7,
        days: month.days.sublist(month.days.length - 7),
        priorWeek: const [],
        weight: month.weight,
        bodyWeightUnit: month.bodyWeightUnit,
        targetWeightKg: month.targetWeightKg,
        waterByDay: const {},
        waterGoalMl: 2000,
      ),
    );
    final chart = tester.widget<LineChart>(
      find.descendant(
        of: find.byType(WeightTrendChart),
        matching: find.byType(LineChart),
      ),
    );
    expect(chart.data.lineBarsData.first.spots, hasLength(5));
    final first = DateFormat.MMMd('en').format(month.weight.first.date);
    expect(find.text('-2.4 kg since $first'), findsOneWidget);
  });

  testWidgets('dark, in kJ, on a narrow phone: still no overflow', (
    tester,
  ) async {
    await _pump(
      tester,
      _month(unit: BodyWeightUnit.st),
      size: const Size(320, 9000),
      mode: ThemeMode.dark,
      kilojoules: true,
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(TrendsActivityCard), findsOneWidget);
    expect(find.textContaining('kJ'), findsWidgets);
  });

  testWidgets('the 7-day view: big day squares and weekday labels fit', (
    tester,
  ) async {
    final month = _month();
    final week = TrendsLoaded(
      rangeDays: 7,
      windowDays: 7,
      days: month.days,
      priorWeek: month.priorWeek,
      weight: month.weight,
      bodyWeightUnit: month.bodyWeightUnit,
      targetWeightKg: month.targetWeightKg,
      waterByDay: month.waterByDay,
      waterGoalMl: month.waterGoalMl,
      intakes: month.intakes,
      activities: month.activities,
      bodyWeightKg: month.bodyWeightKg,
    );
    await _pump(tester, week, size: const Size(320, 9000));
    expect(tester.takeException(), isNull);
    expect(find.text('LAST 7 DAYS'), findsOneWidget);
    final bars = tester.widgetList<BarChart>(find.byType(BarChart)).first;
    expect(bars.data.barGroups, hasLength(7));
  });

  testWidgets('nothing logged yet: only what makes sense, no crash', (
    tester,
  ) async {
    await _pump(
      tester,
      const TrendsLoaded(
        rangeDays: 7,
        windowDays: 7,
        days: [],
        priorWeek: [],
        weight: [],
        bodyWeightUnit: BodyWeightUnit.kg,
        targetWeightKg: null,
        waterByDay: {},
        waterGoalMl: 2000,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(TrendsHeroCard), findsOneWidget);
    expect(find.byType(TrendsCaloriesCard), findsOneWidget);
    for (final hidden in [
      TrendsHintsCard,
      TrendsWeekdayCard,
      TrendsMealsCard,
      TrendsTopFoodsCard,
      TrendsNutrientsCard,
      TrendsActivityCard,
    ]) {
      expect(find.byType(hidden), findsNothing, reason: '$hidden');
    }
    // The tip is there from day one.
    expect(find.text('Tip of the day'), findsOneWidget);
  });
}
