import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_weight_log_usecase.dart';
import 'package:opennutritracker/core/utils/calc/calendar_day_calc.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';

part 'trends_event.dart';
part 'trends_state.dart';

class TrendsBloc extends Bloc<TrendsEvent, TrendsState> {
  final GetTrackedDayUsecase _getTrackedDayUsecase;
  final GetWeightLogUsecase _getWeightLogUsecase;
  final GetUserUsecase _getUserUsecase;
  final GetConfigUsecase _getConfigUsecase;
  final GetWaterIntakeUsecase _getWaterIntakeUsecase;

  /// For the meal, food and activity cards; without them those stay empty.
  final GetIntakeUsecase? _getIntakeUsecase;
  final GetUserActivityUsecase? _getUserActivityUsecase;

  /// The range of the last [LoadTrendsEvent], so a [RefreshTrendsEvent]
  /// keeps the chip the user picked. Null until the page first loads.
  int? _rangeDays;

  TrendsBloc(
    this._getTrackedDayUsecase,
    this._getWeightLogUsecase,
    this._getUserUsecase,
    this._getConfigUsecase,
    this._getWaterIntakeUsecase, {
    GetIntakeUsecase? getIntakeUsecase,
    GetUserActivityUsecase? getUserActivityUsecase,
  })  : _getIntakeUsecase = getIntakeUsecase,
        _getUserActivityUsecase = getUserActivityUsecase,
        super(const TrendsInitial()) {
    on<RefreshTrendsEvent>((event, emit) {
      final rangeDays = _rangeDays;
      if (rangeDays != null) {
        add(LoadTrendsEvent(rangeDays: rangeDays, quiet: event.quiet));
      }
    });

    on<LoadTrendsEvent>((event, emit) async {
      _rangeDays = event.rangeDays;
      final keepShown = event.quiet && state is TrendsLoaded;
      if (!keepShown) emit(const TrendsLoading());
      try {
        final config = await _getConfigUsecase.getConfig();
        // The day Home and the Diary call today, which before the configured
        // start of the day is still the date before.
        final today = DayBoundaryCalc.currentLogicalDayMinutes(
          config.dayStartOffsetTotalMinutes,
        );
        // Today's tracked day is stamped with the time it was created, so the
        // range end must cover the whole day or today drops out of the result
        // (the range filter is inclusive but compares against this instant).
        final endOfToday = DateTime(
          today.year,
          today.month,
          today.day,
          23,
          59,
          59,
        );
        // rangeDays 0 is the "All" chip: pull a wide window and let the actual
        // span fall out of the earliest data point below.
        final isAll = event.rangeDays == 0;
        final fetchDays = isAll ? 3650 : event.rangeDays;
        final days = await _getTrackedDayUsecase.getTrackedDaysByRange(
          today.subtract(Duration(days: fetchDays - 1)),
          endOfToday,
        );
        // The full weight history; the chart windows it for display. This
        // mirrors the weight-history screen, so a reading from weeks ago
        // still shows once the range is wide enough to include it.
        final weight = await _getWeightLogUsecase.getAllEntries();
        weight.sort((a, b) => a.date.compareTo(b.date));
        // The 7 days before this week, for a week-over-week consistency delta.
        final priorWeek = await _getTrackedDayUsecase.getTrackedDaysByRange(
          today.subtract(const Duration(days: 13)),
          DateTime(today.year, today.month, today.day - 7, 23, 59, 59),
        );
        final user = await _getUserUsecase.getUserData();

        // Water totalled per day as Home does; the card fills missing days
        // with 0.
        final waterEntries = await _getWaterIntakeUsecase.getAllEntries();
        final waterByDay = <DateTime, int>{};
        for (final e in waterEntries) {
          final d = DayBoundaryCalc.logicalDayOfMinutes(
            e.dateTime,
            config.dayStartOffsetTotalMinutes,
          );
          waterByDay[d] = (waterByDay[d] ?? 0) + e.amountMl;
        }

        // For a fixed chip the window is the chip; for "All" it stretches back
        // to exactly the earliest data point (across days, weight, and water)
        // so the charts begin at the first entry rather than padding empty
        // days in front of it. A 2-day floor keeps a single entry renderable.
        int windowDays;
        if (!isAll) {
          windowDays = event.rangeDays;
        } else {
          DateTime? earliest;
          void consider(DateTime d) {
            if (earliest == null || d.isBefore(earliest!)) earliest = d;
          }
          for (final d in days) {
            consider(DateTime(d.day.year, d.day.month, d.day.day));
          }
          for (final w in weight) {
            consider(DateTime(w.date.year, w.date.month, w.date.day));
          }
          for (final k in waterByDay.keys) {
            consider(k);
          }
          // Calendar days, not elapsed 24-hour spans: across a spring-forward
          // `difference().inDays` comes out one short and the window would
          // start the day after the earliest entry (#1207).
          windowDays = earliest == null
              ? 30 // no data yet: a sensible empty-chart width
              : (CalendarDayCalc.daysBetween(earliest!, today) + 1).clamp(
                  2,
                  3650,
                );
        }

        final firstDay = DateTime(
          today.year,
          today.month,
          today.day - (windowDays - 1),
        );
        final hours = config.dayStartOffsetHours;
        final minutes = config.dayStartOffsetMinutes;
        final intakes = await _getIntakeUsecase?.getIntakesBetween(
          firstDay,
          today,
          dayStartOffsetHours: hours,
          dayStartOffsetMinutes: minutes,
        );
        final activities =
            await _getUserActivityUsecase?.getUserActivitiesBetween(
          firstDay,
          today,
          dayStartOffsetHours: hours,
          dayStartOffsetMinutes: minutes,
        );

        emit(TrendsLoaded(
          rangeDays: event.rangeDays,
          windowDays: windowDays,
          days: days,
          priorWeek: priorWeek,
          weight: weight,
          bodyWeightUnit: config.bodyWeightUnit,
          targetWeightKg: user.targetWeightKg,
          waterByDay: waterByDay,
          waterGoalMl: config.effectiveDailyWaterGoalMl(
            user.gender,
            caloriesProfile: user.caloriesProfile,
          ),
          usesImperialFoodUnits: config.usesImperialFoodUnits,
          intakes: intakes ?? const [],
          activities: activities ?? const [],
          bodyWeightKg: user.weightKG > 0 ? user.weightKG : null,
          dayStartMinutes: DayBoundaryCalc.totalMinutesOf(hours, minutes),
        ));
      } catch (e) {
        // A quiet refresh that fails leaves the figures already shown.
        if (!keepShown) emit(TrendsFailed(e.toString()));
      }
    });
  }
}
