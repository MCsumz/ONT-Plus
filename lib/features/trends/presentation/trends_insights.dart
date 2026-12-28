// The numbers behind the Trends cards, hints and fun facts. Flutter-free so
// they can be tested directly; the page turns them into words and charts.

import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';

DateTime _date(DateTime t) => DateTime(t.year, t.month, t.day);

/// The days of the window, oldest first, ending [today].
List<DateTime> windowDaysEnding(DateTime today, int windowDays) => [
  for (var i = windowDays - 1; i >= 0; i--)
    DateTime(today.year, today.month, today.day - i),
];

/// What a day counts as against its goal.
enum DayRating { none, under, onTarget, over }

/// On target by the Diary calendar's rule: less than
/// [TrackedDayEntity.maxKcalDifferenceOverGoal] over the goal or
/// [TrackedDayEntity.maxKcalDifferenceUnderGoal] under it. Days without
/// entries are [DayRating.none].
DayRating rateDay(TrackedDayEntity? day) {
  if (day == null || day.caloriesTracked <= 0) return DayRating.none;
  if (day.calorieGoal <= 0) return DayRating.onTarget;
  final over = day.caloriesTracked - day.calorieGoal;
  if (over >= TrackedDayEntity.maxKcalDifferenceOverGoal) {
    return DayRating.over;
  }
  if (-over >= TrackedDayEntity.maxKcalDifferenceUnderGoal) {
    return DayRating.under;
  }
  return DayRating.onTarget;
}

/// The window's calories at a glance. Averages are per logged day: a day
/// with nothing logged says nothing about what was eaten.
class CalorieSummary {
  final int windowDays;
  final int loggedDays;
  final double averageKcal;
  final double averageGoalKcal;
  final int underDays;
  final int onTargetDays;
  final int overDays;

  /// Logged days above the goal at all, however little.
  final int aboveGoalDays;
  final ({DateTime day, double kcal})? highest;
  final ({DateTime day, double kcal})? lowest;
  final double totalKcal;

  const CalorieSummary({
    required this.windowDays,
    required this.loggedDays,
    required this.averageKcal,
    required this.averageGoalKcal,
    required this.underDays,
    required this.onTargetDays,
    required this.overDays,
    required this.aboveGoalDays,
    required this.highest,
    required this.lowest,
    required this.totalKcal,
  });

  factory CalorieSummary.of(
    List<TrackedDayEntity> days,
    DateTime today,
    int windowDays,
  ) {
    final byDay = {for (final d in days) _date(d.day): d};
    var logged = 0, under = 0, onTarget = 0, over = 0, above = 0;
    var total = 0.0, goals = 0.0, goalDays = 0;
    ({DateTime day, double kcal})? highest, lowest;
    for (final day in windowDaysEnding(today, windowDays)) {
      final tracked = byDay[day];
      switch (rateDay(tracked)) {
        case DayRating.none:
          continue;
        case DayRating.under:
          under++;
        case DayRating.onTarget:
          onTarget++;
        case DayRating.over:
          over++;
      }
      final kcal = tracked!.caloriesTracked;
      logged++;
      total += kcal;
      if (tracked.calorieGoal > 0) {
        goals += tracked.calorieGoal;
        goalDays++;
        if (kcal > tracked.calorieGoal) above++;
      }
      if (highest == null || kcal > highest.kcal) {
        highest = (day: day, kcal: kcal);
      }
      if (lowest == null || kcal < lowest.kcal) lowest = (day: day, kcal: kcal);
    }
    return CalorieSummary(
      windowDays: windowDays,
      loggedDays: logged,
      averageKcal: logged == 0 ? 0 : total / logged,
      averageGoalKcal: goalDays == 0 ? 0 : goals / goalDays,
      underDays: under,
      onTargetDays: onTarget,
      overDays: over,
      aboveGoalDays: above,
      highest: highest,
      lowest: lowest,
      totalKcal: total,
    );
  }
}

/// Average calories per weekday over logged days, Monday first; null for
/// a weekday with no logged day.
List<double?> weekdayAverages(List<TrackedDayEntity> days) {
  final sums = List<double>.filled(7, 0);
  final counts = List<int>.filled(7, 0);
  for (final d in days) {
    if (d.caloriesTracked <= 0) continue;
    sums[d.day.weekday - 1] += d.caloriesTracked;
    counts[d.day.weekday - 1]++;
  }
  return [
    for (var i = 0; i < 7; i++) counts[i] == 0 ? null : sums[i] / counts[i],
  ];
}

/// Average macros per logged day, in grams, and their goals.
class MacroAverages {
  final double carbs, fat, protein;
  final double carbsGoal, fatGoal, proteinGoal;

  const MacroAverages({
    required this.carbs,
    required this.fat,
    required this.protein,
    required this.carbsGoal,
    required this.fatGoal,
    required this.proteinGoal,
  });

  factory MacroAverages.of(List<TrackedDayEntity> days) {
    final logged = [
      for (final d in days)
        if (d.caloriesTracked > 0) d,
    ];
    double avg(double? Function(TrackedDayEntity d) pick) {
      if (logged.isEmpty) return 0;
      return logged.fold(0.0, (sum, d) => sum + (pick(d) ?? 0)) / logged.length;
    }

    return MacroAverages(
      carbs: avg((d) => d.carbsTracked),
      fat: avg((d) => d.fatTracked),
      protein: avg((d) => d.proteinTracked),
      carbsGoal: avg((d) => d.carbsGoal),
      fatGoal: avg((d) => d.fatGoal),
      proteinGoal: avg((d) => d.proteinGoal),
    );
  }

  /// The share of energy from carbs, fat and protein (4 / 9 / 4 kcal per
  /// gram), as fractions adding up to 1; all 0 with nothing eaten.
  ({double carbs, double fat, double protein}) get energyShare =>
      _share(carbs, fat, protein);

  ({double carbs, double fat, double protein}) get goalShare =>
      _share(carbsGoal, fatGoal, proteinGoal);

  static ({double carbs, double fat, double protein}) _share(
    double carbs,
    double fat,
    double protein,
  ) {
    final c = carbs * 4, f = fat * 9, p = protein * 4;
    final total = c + f + p;
    if (total <= 0) return (carbs: 0, fat: 0, protein: 0);
    return (carbs: c / total, fat: f / total, protein: p / total);
  }

  bool get isEmpty => carbs + fat + protein <= 0;
}

/// Calories per meal over the window.
Map<IntakeTypeEntity, double> mealTotals(List<IntakeEntity> intakes) {
  final totals = {for (final type in IntakeTypeEntity.values) type: 0.0};
  for (final intake in intakes) {
    totals[intake.type] = totals[intake.type]! + intake.totalKcal;
  }
  return totals;
}

/// A food as often as it was logged.
typedef FoodCount = ({String name, int count, double kcal});

/// The foods logged most often, ties broken by calories; foods are the
/// same when their names are, whatever the case.
List<FoodCount> topFoods(List<IntakeEntity> intakes, {int limit = 5}) {
  final byName = <String, FoodCount>{};
  for (final intake in intakes) {
    final name = intake.meal.name?.trim();
    if (name == null || name.isEmpty) continue;
    final key = name.toLowerCase();
    final before = byName[key];
    byName[key] = (
      name: before?.name ?? name,
      count: (before?.count ?? 0) + 1,
      kcal: (before?.kcal ?? 0) + intake.totalKcal,
    );
  }
  final foods = byName.values.toList()
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : b.kcal.compareTo(a.kcal);
    });
  return foods.take(limit).toList();
}

int distinctFoods(List<IntakeEntity> intakes) => {
  for (final intake in intakes)
    if (intake.meal.name?.trim() case final name? when name.isNotEmpty)
      name.toLowerCase(),
}.length;

/// When the first and last entries of a day are logged, on average, in
/// minutes after midnight: by the clock of logging, which is when most
/// people eat. Entries filed under a day without a time of their own (a
/// past day filled in later) are left out. Null with fewer than two days
/// of at least two entries.
({int firstMinute, int lastMinute, int days})? loggingWindow(
  List<IntakeEntity> intakes,
  int dayStartMinutes,
) {
  final byDay = <DateTime, List<int>>{};
  for (final intake in intakes) {
    final at = intake.dateTime;
    if (DayBoundaryCalc.isDayLabel(at)) continue;
    final day = DayBoundaryCalc.dayLabelOf(at, dayStartMinutes);
    // Counted from the start of the day, so 00:30 after a late dinner is
    // later than 23:00, not earlier.
    final minute = (at.hour * 60 + at.minute - dayStartMinutes) % 1440;
    (byDay[_date(day)] ??= []).add(minute);
  }
  var first = 0, last = 0, days = 0;
  for (final minutes in byDay.values) {
    if (minutes.length < 2) continue;
    minutes.sort();
    first += minutes.first;
    last += minutes.last;
    days++;
  }
  if (days < 2) return null;
  int clock(int sinceStart) => (sinceStart ~/ days + dayStartMinutes) % 1440;
  return (firstMinute: clock(first), lastMinute: clock(last), days: days);
}

/// Daily averages of the nutrients that tell most about a diet, per logged
/// day, from the foods that list them.
class NutrientAverages {
  final double fiberG, sugarG, saturatedFatG, sodiumMg;

  /// Whether any food listed fibre, so a 0 is not mistaken for no data.
  final bool hasFiber, hasSugar, hasSaturatedFat, hasSodium;

  const NutrientAverages({
    required this.fiberG,
    required this.sugarG,
    required this.saturatedFatG,
    required this.sodiumMg,
    required this.hasFiber,
    required this.hasSugar,
    required this.hasSaturatedFat,
    required this.hasSodium,
  });

  factory NutrientAverages.of(List<IntakeEntity> intakes, int loggedDays) {
    final days = loggedDays <= 0 ? 1 : loggedDays;
    ({double total, bool listed}) sum(double? Function(IntakeEntity i) pick) {
      var total = 0.0;
      var listed = false;
      for (final intake in intakes) {
        final per100 = pick(intake);
        if (per100 == null) continue;
        listed = true;
        total += intake.amount * per100 / 100;
      }
      return (total: total / days, listed: listed);
    }

    final fiber = sum((i) => i.meal.nutriments.fiber100);
    final sugar = sum((i) => i.meal.nutriments.sugars100);
    final satFat = sum((i) => i.meal.nutriments.saturatedFat100);
    final sodium = sum((i) => i.meal.nutriments.sodium100);
    return NutrientAverages(
      fiberG: fiber.total,
      sugarG: sugar.total,
      saturatedFatG: satFat.total,
      sodiumMg: sodium.total,
      hasFiber: fiber.listed,
      hasSugar: sugar.listed,
      hasSaturatedFat: satFat.listed,
      hasSodium: sodium.listed,
    );
  }

  bool get isEmpty => !hasFiber && !hasSugar && !hasSaturatedFat && !hasSodium;
}

/// The window's activities: energy burned, active days and minutes.
class ActivitySummary {
  final double burnedKcal;
  final int activeDays;
  final double minutes;
  final Map<DateTime, double> burnedByDay;

  /// The activity logged most often, null without any.
  final UserActivityEntity? favourite;
  final int favouriteCount;

  const ActivitySummary({
    required this.burnedKcal,
    required this.activeDays,
    required this.minutes,
    required this.burnedByDay,
    required this.favourite,
    required this.favouriteCount,
  });

  factory ActivitySummary.of(
    List<UserActivityEntity> activities,
    int dayStartMinutes,
  ) {
    final byDay = <DateTime, double>{};
    final byCode = <String, List<UserActivityEntity>>{};
    var burned = 0.0, minutes = 0.0;
    for (final activity in activities) {
      final day = _date(
        DayBoundaryCalc.dayLabelOf(
          activity.date,
          dayStartMinutes,
          clockReading: activity.externalId != null,
        ),
      );
      final kcal = activity.effectiveBurnedKcal;
      byDay[day] = (byDay[day] ?? 0) + kcal;
      burned += kcal;
      if (!activity.loggedAsEnergy) minutes += activity.duration;
      (byCode[activity.physicalActivityEntity.code] ??= []).add(activity);
    }
    List<UserActivityEntity>? favourite;
    for (final group in byCode.values) {
      if (favourite == null || group.length > favourite.length) {
        favourite = group;
      }
    }
    return ActivitySummary(
      burnedKcal: burned,
      activeDays: byDay.length,
      minutes: minutes,
      burnedByDay: byDay,
      favourite: favourite?.first,
      favouriteCount: favourite?.length ?? 0,
    );
  }

  bool get isEmpty => burnedByDay.isEmpty;
}

/// Water goal met on how many of the window's days.
int waterGoalDays(
  Map<DateTime, int> waterByDay,
  int goalMl,
  DateTime today,
  int windowDays,
) {
  if (goalMl <= 0) return 0;
  return windowDaysEnding(
    today,
    windowDays,
  ).where((day) => (waterByDay[day] ?? 0) >= goalMl).length;
}

/// One hint on the Trends page, worked out from the window's data.
sealed class TrendsHint {
  const TrendsHint();
}

/// Nothing logged on some days: the averages miss them.
class LoggingGapsHint extends TrendsHint {
  final int logged, window;
  const LoggingGapsHint(this.logged, this.window);
}

/// Every day of the window logged.
class LoggingPerfectHint extends TrendsHint {
  final int days;
  const LoggingPerfectHint(this.days);
}

/// Weekends differ from weekdays by [kcal] a day (more when positive).
class WeekendHint extends TrendsHint {
  final double kcal;
  const WeekendHint(this.kcal);
}

/// Over the goal on most logged days.
class OverGoalHint extends TrendsHint {
  final int over, logged;
  const OverGoalHint(this.over, this.logged);
}

/// Protein per kilogram of body weight a day.
class ProteinHint extends TrendsHint {
  final double gramsPerKg;
  const ProteinHint(this.gramsPerKg);

  bool get low => gramsPerKg < 0.8;
}

/// Fibre a day below the usual 25–30 g.
class FiberHint extends TrendsHint {
  final double grams;
  const FiberHint(this.grams);
}

/// Water goal met on few days.
class WaterHint extends TrendsHint {
  final int met, window;
  const WaterHint(this.met, this.window);
}

/// The last entry of the day comes late.
class LateEatingHint extends TrendsHint {
  final int minute;
  const LateEatingHint(this.minute);
}

/// Active on many days.
class ActiveHint extends TrendsHint {
  final int days, window;
  const ActiveHint(this.days, this.window);
}

/// The hints worth showing, most useful first, at most [limit].
List<TrendsHint> trendsHints({
  required CalorieSummary calories,
  required MacroAverages macros,
  required List<TrackedDayEntity> days,
  required NutrientAverages nutrients,
  required ActivitySummary activity,
  required int waterMetDays,
  required bool waterLogged,
  required ({int firstMinute, int lastMinute, int days})? window,
  required double? bodyWeightKg,
  int limit = 4,
}) {
  final hints = <TrendsHint>[];
  final logged = calories.loggedDays;
  final windowDays = calories.windowDays;
  if (logged == 0) return hints;

  if (logged >= 3 && calories.aboveGoalDays * 2 > logged) {
    hints.add(OverGoalHint(calories.aboveGoalDays, logged));
  }

  if (bodyWeightKg != null && bodyWeightKg > 0 && macros.protein > 0) {
    final perKg = macros.protein / bodyWeightKg;
    if (perKg < 0.8 || perKg >= 1.2) hints.add(ProteinHint(perKg));
  }

  final weekend = <double>[], weekday = <double>[];
  for (final d in days) {
    if (d.caloriesTracked <= 0) continue;
    (d.day.weekday >= DateTime.saturday ? weekend : weekday).add(
      d.caloriesTracked,
    );
  }
  if (weekend.isNotEmpty && weekday.length >= 2) {
    double avg(List<double> v) => v.reduce((a, b) => a + b) / v.length;
    final gap = avg(weekend) - avg(weekday);
    if (gap.abs() >= 150) hints.add(WeekendHint(gap));
  }

  if (nutrients.hasFiber && nutrients.fiberG < 20) {
    hints.add(FiberHint(nutrients.fiberG));
  }

  if (window != null && window.lastMinute >= 21 * 60 + 30) {
    hints.add(LateEatingHint(window.lastMinute));
  }

  if (waterLogged && windowDays <= 90 && waterMetDays * 2 < windowDays) {
    hints.add(WaterHint(waterMetDays, windowDays));
  }

  if (windowDays <= 90 && logged < windowDays) {
    hints.add(LoggingGapsHint(logged, windowDays));
  } else if (windowDays >= 7 && logged == windowDays) {
    hints.add(LoggingPerfectHint(logged));
  }

  if (windowDays >= 7 && activity.activeDays * 7 >= windowDays * 3) {
    hints.add(ActiveHint(activity.activeDays, windowDays));
  }

  return hints.take(limit).toList();
}

/// The tip shown on [day]: the same all day, a different one tomorrow.
int tipIndexFor(DateTime day, int tipCount) {
  final dayOfYear = _date(day).difference(DateTime(day.year)).inDays;
  return (dayOfYear + day.year) % tipCount;
}
