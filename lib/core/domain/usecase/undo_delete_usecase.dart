import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/user_activity_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/utils/calc/macro_calc.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';

/// Puts a deleted entry back, and what it counted for on its [day].
typedef UndoDelete = Future<void> Function(DateTime day);

/// Remembers an entry that is about to be deleted. It comes back at its old
/// place among the others, but under a new id: a sync in between may have
/// passed the deletion of the old one on. Does nothing once another profile
/// is active.
class UndoDeleteUsecase {
  final IntakeRepository _intakes;
  final UserActivityRepository _activities;
  final AddTrackedDayUsecase _trackedDay;

  UndoDeleteUsecase(this._intakes, this._activities, this._trackedDay);

  /// To be called before [intake] is deleted.
  UndoDelete rememberIntake(IntakeEntity intake) {
    final putBack = _intakes.rememberIntake(intake);
    final stamp = ProfileStamp.now();
    return (day) => withTrackedDayLockOnProfile(() async {
      await putBack();
      await _trackedDay.addDayCaloriesTracked(day, intake.totalKcal);
      await _trackedDay.addDayMacrosTracked(
        day,
        carbsTracked: intake.totalCarbsGram,
        fatTracked: intake.totalFatsGram,
        proteinTracked: intake.totalProteinsGram,
      );
    }, startedOn: stamp);
  }

  /// To be called before [activity] is deleted. An imported workout stays
  /// noted as deleted, which only matters while it is not on file.
  UndoDelete rememberActivity(UserActivityEntity activity) {
    final putBack = _activities.rememberUserActivity(activity);
    final stamp = ProfileStamp.now();
    final kcal = activity.burnedKcal;
    return (day) => withTrackedDayLockOnProfile(() async {
      await putBack();
      await _trackedDay.increaseDayCalorieGoal(day, kcal);
      await _trackedDay.increaseDayMacroGoals(
        day,
        carbsAmount: MacroCalc.getTotalCarbsGoal(kcal),
        fatAmount: MacroCalc.getTotalFatsGoal(kcal),
        proteinAmount: MacroCalc.getTotalProteinsGoal(kcal),
      );
    }, startedOn: stamp);
  }
}
