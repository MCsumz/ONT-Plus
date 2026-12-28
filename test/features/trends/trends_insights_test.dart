import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/data/repository/user_activity_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/physical_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_activity_usecase.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/trends/presentation/trends_insights.dart';

import '../../fixture/physical_activity_entity_fixtures.dart';
import '../../helpers/fake_hive_db_provider.dart';

MealEntity meal(
  String name,
  double kcal100, {
  double carbs = 0,
  double fat = 0,
  double protein = 0,
  double? fiber,
  double? sugar,
  double? sodiumMg,
}) => MealEntity(
  code: null,
  name: name,
  url: null,
  mealQuantity: '100',
  mealUnit: 'g',
  servingQuantity: 100,
  servingUnit: 'g',
  servingSize: '',
  nutriments: MealNutrimentsEntity(
    energyKcal100: kcal100,
    carbohydrates100: carbs,
    fat100: fat,
    proteins100: protein,
    sugars100: sugar,
    saturatedFat100: null,
    fiber100: fiber,
    sodium100: sodiumMg,
  ),
  source: MealSourceEntity.custom,
);

IntakeEntity intake(
  String id,
  MealEntity meal,
  DateTime at, {
  double grams = 100,
  IntakeTypeEntity type = IntakeTypeEntity.lunch,
}) => IntakeEntity(
  id: id,
  unit: 'g',
  amount: grams,
  type: type,
  meal: meal,
  dateTime: at,
);

TrackedDayEntity day(DateTime d, double kcal, {double goal = 2000}) =>
    TrackedDayEntity(
      day: d,
      calorieGoal: goal,
      caloriesTracked: kcal,
      carbsGoal: 250,
      fatGoal: 70,
      proteinGoal: 100,
      carbsTracked: kcal / 10,
      fatTracked: kcal / 40,
      proteinTracked: kcal / 25,
    );

UserActivityEntity activity(
  String id,
  DateTime at,
  double kcal, {
  double minutes = 30,
  PhysicalActivityEntity type = PhysicalActivityFixtures.vigorousRunning,
  String? externalId,
}) => UserActivityEntity(id, minutes, kcal, at, type, externalId: externalId);

class _StubIntakeRepository extends IntakeRepository {
  _StubIntakeRepository(this._intakes)
    : super(IntakeDataSource(FakeHiveDBProvider()));
  final List<IntakeEntity> _intakes;

  @override
  Future<List<IntakeDBO>> getAllIntakesDBO() async => [
    for (final i in _intakes) IntakeDBO.fromIntakeEntity(i),
  ];
}

class _StubActivityRepository extends UserActivityRepository {
  _StubActivityRepository(this._activities)
    : super(UserActivityDataSource(FakeHiveDBProvider()));
  final List<UserActivityEntity> _activities;

  @override
  Future<List<UserActivityDBO>> getAllUserActivityDBO() async => [
    for (final a in _activities) UserActivityDBO.fromUserActivityEntity(a),
  ];
}

void main() {
  final today = DateTime(2026, 12, 27); // a Sunday

  group('rateDay follows the Diary calendar', () {
    test('no entries is none', () {
      expect(rateDay(null), DayRating.none);
      expect(rateDay(day(today, 0)), DayRating.none);
    });

    test('up to 500 kcal over and 1000 under is on track', () {
      expect(rateDay(day(today, 2499)), DayRating.onTarget);
      expect(rateDay(day(today, 1001)), DayRating.onTarget);
      expect(rateDay(day(today, 2500)), DayRating.over);
      expect(rateDay(day(today, 1000)), DayRating.under);
    });
  });

  test('CalorieSummary averages logged days only and finds the extremes', () {
    final days = [
      day(DateTime(2026, 12, 21), 1800),
      day(DateTime(2026, 12, 22), 2100),
      day(DateTime(2026, 12, 24), 2700),
      day(DateTime(2026, 12, 25), 0), // opened, nothing logged
      // Before the window: ignored.
      day(DateTime(2026, 12, 1), 5000),
    ];
    final summary = CalorieSummary.of(days, today, 7);

    expect(summary.windowDays, 7);
    expect(summary.loggedDays, 3);
    expect(summary.averageKcal, closeTo(2200, 0.001));
    expect(summary.averageGoalKcal, 2000);
    expect(summary.onTargetDays, 2);
    expect(summary.overDays, 1);
    expect(summary.aboveGoalDays, 2);
    expect(summary.highest!.day, DateTime(2026, 12, 24));
    expect(summary.lowest!.kcal, 1800);
    expect(summary.totalKcal, 6600);
  });

  test('an empty window has no averages or extremes', () {
    final summary = CalorieSummary.of(const [], today, 30);
    expect(summary.loggedDays, 0);
    expect(summary.averageKcal, 0);
    expect(summary.highest, isNull);
  });

  test('weekdayAverages is Monday first and skips unlogged days', () {
    final averages = weekdayAverages([
      day(DateTime(2026, 12, 21), 1800), // Monday
      day(DateTime(2026, 12, 14), 2200), // Monday
      day(DateTime(2026, 12, 26), 3000), // Saturday
      day(DateTime(2026, 12, 23), 0), // Wednesday, nothing logged
    ]);
    expect(averages[0], 2000);
    expect(averages[5], 3000);
    expect(averages[2], isNull);
    expect(averages.length, 7);
  });

  test('MacroAverages splits energy 4/9/4', () {
    final macros = MacroAverages.of([
      TrackedDayEntity(
        day: today,
        calorieGoal: 2000,
        caloriesTracked: 2000,
        carbsTracked: 200,
        fatTracked: 80,
        proteinTracked: 120,
        carbsGoal: 250,
        fatGoal: 70,
        proteinGoal: 100,
      ),
    ]);
    final share = macros.energyShare;
    // 800 + 720 + 480 = 2000 kcal.
    expect(share.carbs, closeTo(0.40, 0.0001));
    expect(share.fat, closeTo(0.36, 0.0001));
    expect(share.protein, closeTo(0.24, 0.0001));
    expect(share.carbs + share.fat + share.protein, closeTo(1, 1e-9));
    expect(MacroAverages.of(const []).isEmpty, isTrue);
  });

  test('mealTotals adds up each meal', () {
    final bread = meal('Bread', 250);
    final totals = mealTotals([
      intake('a', bread, today, type: IntakeTypeEntity.breakfast),
      intake('b', bread, today, grams: 200, type: IntakeTypeEntity.dinner),
      intake('c', bread, today, type: IntakeTypeEntity.dinner),
    ]);
    expect(totals[IntakeTypeEntity.breakfast], 250);
    expect(totals[IntakeTypeEntity.dinner], 750);
    expect(totals[IntakeTypeEntity.snack], 0);
  });

  test('topFoods counts by name, any case, ties broken by energy', () {
    final foods = topFoods([
      intake('1', meal('Banana', 90), today),
      intake('2', meal('banana ', 90), today),
      intake('3', meal('Pizza', 270), today),
      intake('4', meal('Apple', 50), today),
      intake('5', meal('', 50), today),
    ], limit: 2);
    expect(foods.map((f) => f.name), ['Banana', 'Pizza']);
    expect(foods.first.count, 2);
    expect(foods.first.kcal, 180);
    expect(
      distinctFoods([
        intake('1', meal('Banana', 90), today),
        intake('2', meal('BANANA', 90), today),
        intake('3', meal('Kiwi', 60), today),
      ]),
      2,
    );
  });

  group('loggingWindow', () {
    final food = meal('Soup', 50);

    test('averages the first and last entry of days with two or more', () {
      final window = loggingWindow([
        intake('a', food, DateTime(2026, 12, 25, 8)),
        intake('b', food, DateTime(2026, 12, 25, 20)),
        intake('c', food, DateTime(2026, 12, 26, 9)),
        intake('d', food, DateTime(2026, 12, 26, 13)),
        intake('e', food, DateTime(2026, 12, 26, 21)),
        // A single entry says nothing about a window.
        intake('f', food, DateTime(2026, 12, 27, 6)),
      ], 0);
      expect(window, isNotNull);
      expect(window!.firstMinute, 8 * 60 + 30);
      expect(window.lastMinute, 20 * 60 + 30);
      expect(window.days, 2);
    });

    test('leaves out entries filed under a bare day label', () {
      final window = loggingWindow([
        intake('a', food, DateTime(2026, 12, 25)),
        intake('b', food, DateTime(2026, 12, 25, 12)),
        intake('c', food, DateTime(2026, 12, 26)),
        intake('d', food, DateTime(2026, 12, 26, 12)),
      ], 0);
      expect(window, isNull);
    });

    test('a snack after midnight is late, not early, with a day boundary', () {
      // Day starts at 04:00: 00:30 still belongs to the evening before.
      final window = loggingWindow([
        intake('a', food, DateTime(2026, 12, 25, 9)),
        intake('b', food, DateTime(2026, 12, 26, 0, 30)),
        intake('c', food, DateTime(2026, 12, 26, 9)),
        intake('d', food, DateTime(2026, 12, 27, 0, 30)),
      ], 240);
      expect(window!.firstMinute, 9 * 60);
      expect(window.lastMinute, 30);
    });
  });

  test('NutrientAverages divides by logged days and knows what is listed', () {
    final oats = meal('Oats', 380, fiber: 10, sugar: 1);
    final nutrients = NutrientAverages.of([
      intake('a', oats, today, grams: 80),
      intake('b', oats, today, grams: 40),
    ], 2);
    expect(nutrients.fiberG, closeTo(6, 0.0001));
    expect(nutrients.sugarG, closeTo(0.6, 0.0001));
    expect(nutrients.hasFiber, isTrue);
    expect(nutrients.hasSodium, isFalse);
    expect(
      NutrientAverages.of([intake('a', meal('Plain', 10), today)], 1).isEmpty,
      isTrue,
    );
  });

  test('ActivitySummary totals by day and finds the favourite', () {
    final summary = ActivitySummary.of([
      activity('1', DateTime(2026, 12, 25, 18), 300),
      activity('2', DateTime(2026, 12, 26, 7), 250),
      activity(
        '3',
        DateTime(2026, 12, 26, 19),
        120,
        minutes: 45,
        type: PhysicalActivityFixtures.lightDancing,
      ),
    ], 0);
    expect(summary.burnedKcal, 670);
    expect(summary.activeDays, 2);
    expect(summary.minutes, 105);
    expect(summary.burnedByDay[DateTime(2026, 12, 26)], 370);
    expect(
      summary.favourite!.physicalActivityEntity,
      PhysicalActivityFixtures.vigorousRunning,
    );
    expect(summary.favouriteCount, 2);
    expect(ActivitySummary.of(const [], 0).isEmpty, isTrue);
  });

  test('waterGoalDays counts days in the window at or above the goal', () {
    expect(
      waterGoalDays(
        {
          DateTime(2026, 12, 27): 2000,
          DateTime(2026, 12, 26): 1999,
          DateTime(2026, 12, 25): 2500,
          DateTime(2026, 12, 1): 3000, // outside the window
        },
        2000,
        today,
        7,
      ),
      2,
    );
    expect(waterGoalDays({today: 3000}, 0, today, 7), 0);
  });

  group('trendsHints', () {
    List<TrendsHint> hintsFor(
      List<TrackedDayEntity> days, {
      int window = 7,
      double? weightKg,
      List<IntakeEntity> intakes = const [],
      List<UserActivityEntity> activities = const [],
      int waterMet = 7,
      bool waterLogged = false,
      ({int firstMinute, int lastMinute, int days})? eating,
      int limit = 10,
    }) {
      final calories = CalorieSummary.of(days, today, window);
      return trendsHints(
        calories: calories,
        macros: MacroAverages.of(days),
        days: days,
        nutrients: NutrientAverages.of(intakes, calories.loggedDays),
        activity: ActivitySummary.of(activities, 0),
        waterMetDays: waterMet,
        waterLogged: waterLogged,
        window: eating,
        bodyWeightKg: weightKg,
        limit: limit,
      );
    }

    final week = [
      for (var i = 0; i < 7; i++)
        day(DateTime(2026, 12, 21 + i), 2000, goal: 2000),
    ];

    test('nothing logged, nothing to say', () {
      expect(hintsFor(const []), isEmpty);
    });

    test('a full week is celebrated', () {
      expect(hintsFor(week).whereType<LoggingPerfectHint>().single.days, 7);
    });

    test('gaps are pointed out', () {
      final hint = hintsFor(
        week.take(4).toList(),
      ).whereType<LoggingGapsHint>().single;
      expect((hint.logged, hint.window), (4, 7));
    });

    test('weekends noticeably higher than weekdays', () {
      final days = [
        for (final d in week)
          day(d.day, d.day.weekday >= DateTime.saturday ? 2600 : 1900),
      ];
      final hint = hintsFor(days).whereType<WeekendHint>().single;
      expect(hint.kcal, closeTo(700, 0.001));
    });

    test('over the goal on most days', () {
      final days = [for (final d in week) day(d.day, 2200)];
      final hint = hintsFor(days).whereType<OverGoalHint>().single;
      expect((hint.over, hint.logged), (7, 7));
    });

    test('protein per kg, low or high, not in between', () {
      // 2000 kcal days log 80 g protein.
      expect(
        hintsFor(week, weightKg: 120).whereType<ProteinHint>().single.low,
        isTrue,
      );
      expect(hintsFor(week, weightKg: 90).whereType<ProteinHint>(), isEmpty);
      expect(
        hintsFor(week, weightKg: 60).whereType<ProteinHint>().single.low,
        isFalse,
      );
    });

    test('low fibre, late eating, little water, many active days', () {
      final hints = hintsFor(
        week,
        intakes: [intake('a', meal('Toast', 250, fiber: 3), today)],
        eating: (firstMinute: 600, lastMinute: 22 * 60 + 15, days: 5),
        waterLogged: true,
        waterMet: 2,
        activities: [
          for (var i = 0; i < 4; i++)
            activity('$i', DateTime(2026, 12, 21 + i, 18), 200),
        ],
      );
      expect(hints.whereType<FiberHint>(), isNotEmpty);
      expect(hints.whereType<LateEatingHint>().single.minute, 22 * 60 + 15);
      expect(hints.whereType<WaterHint>().single.met, 2);
      expect(hints.whereType<ActiveHint>().single.days, 4);
    });

    test('at most the limit, most useful first', () {
      final days = [for (final d in week.take(5)) day(d.day, 2300)];
      final hints = hintsFor(days, weightKg: 150, limit: 2);
      expect(hints, hasLength(2));
      expect(hints.first, isA<OverGoalHint>());
    });
  });

  test('tipIndexFor stays in range and changes day to day', () {
    final first = tipIndexFor(DateTime(2026, 3, 1, 8), 12);
    expect(tipIndexFor(DateTime(2026, 3, 1, 22), 12), first);
    expect(tipIndexFor(DateTime(2026, 3, 2), 12), (first + 1) % 12);
    for (var i = 0; i < 400; i++) {
      final index = tipIndexFor(DateTime(2026, 1, 1 + i), 12);
      expect(index, inInclusiveRange(0, 11));
    }
  });

  group('range loaders file by the Diary day', () {
    final soup = meal('Soup', 100);

    test(
      'getIntakesBetween keeps the window and honours the boundary',
      () async {
        final usecase = GetIntakeUsecase(
          _StubIntakeRepository([
            intake('before', soup, DateTime(2026, 12, 20, 12)),
            intake('first', soup, DateTime(2026, 12, 21, 12)),
            // 02:00 on the 21st belongs to the 20th with a 04:00 boundary.
            intake('night', soup, DateTime(2026, 12, 21, 2)),
            intake('label', soup, DateTime(2026, 12, 27)),
            intake('after', soup, DateTime(2026, 12, 28, 9)),
          ]),
          RecipeRepository(RecipeDataSource(FakeHiveDBProvider())),
        );
        final found = await usecase.getIntakesBetween(
          DateTime(2026, 12, 21),
          today,
          dayStartOffsetHours: 4,
        );
        expect(found.map((i) => i.id), unorderedEquals(['first', 'label']));
      },
    );

    test('getUserActivitiesBetween does the same for activities', () async {
      final usecase = GetUserActivityUsecase(
        _StubActivityRepository([
          activity('in', DateTime(2026, 12, 22, 18), 200),
          activity('night', DateTime(2026, 12, 28, 1), 200),
          activity('old', DateTime(2026, 11, 1, 18), 200),
        ]),
      );
      final found = await usecase.getUserActivitiesBetween(
        DateTime(2026, 12, 21),
        today,
        dayStartOffsetHours: 4,
      );
      // 01:00 on the 28th is still the 27th with a 04:00 boundary.
      expect(found.map((a) => a.id), unorderedEquals(['in', 'night']));
    });
  });
}
