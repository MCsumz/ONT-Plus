import 'package:collection/collection.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/water_intake_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_user_activity_usecase.dart';
import 'package:opennutritracker/core/utils/calc/calorie_goal_calc.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_labels.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_snapshot.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_writer.dart';
import 'package:opennutritracker/core/utils/calc/macro_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';

part 'home_event.dart';

part 'home_state.dart';

class HomeBloc extends Bloc<HomeEvent, HomeState> {
  final GetConfigUsecase _getConfigUsecase;
  final AddConfigUsecase _addConfigUsecase;
  final GetIntakeUsecase _getIntakeUsecase;
  final DeleteIntakeUsecase _deleteIntakeUsecase;
  final UpdateIntakeUsecase _updateIntakeUsecase;
  final GetUserActivityUsecase _getUserActivityUsecase;
  final DeleteUserActivityUsecase _deleteUserActivityUsecase;
  final AddTrackedDayUsecase _addTrackedDayUseCase;
  final GetKcalGoalUsecase _getKcalGoalUsecase;
  final GetMacroGoalUsecase _getMacroGoalUsecase;
  final UpdateUserActivityUsecase _updateUserActivityUsecase;
  final GetUserUsecase _getUserUsecase;
  final GetWaterIntakeUsecase _getWaterIntakeUsecase;
  final AddWaterIntakeUsecase _addWaterIntakeUsecase;
  final DeleteWaterIntakeUsecase _deleteWaterIntakeUsecase;
  final CalorieWidgetStore _calorieWidgetStore;
  final GetTrackedDayUsecase? _trackedDayUsecaseOverride;

  /// Read for a past day's goals; resolved late so a bloc that never leaves
  /// today needs no tracked-day store.
  GetTrackedDayUsecase get _getTrackedDayUsecase =>
      _trackedDayUsecaseOverride ?? locator<GetTrackedDayUsecase>();

  DateTime currentDay = DateTime.now();

  /// The day Home shows when it is not today, as a day label; null follows
  /// the logical today, across the day boundary too.
  DateTime? _viewedDay;

  /// The day label Home shows, or null for today.
  DateTime? get viewedDay => _viewedDay;

  /// How long the app may be away before Home goes back to today. Shorter
  /// trips — the camera or photo picker, a permission prompt, a quick look
  /// at another app while adding to another day — keep the day browsed.
  static const returnToTodayAfter = Duration(minutes: 30);

  /// Wall-clock time, for how long the app was away.
  final DateTime Function() _clock;

  /// When the app last went to the background; null while in front.
  DateTime? _backgroundedAt;

  /// The app left the screen (paused or hidden, not merely inactive).
  void appBackgrounded() {
    _backgroundedAt ??= _clock();
  }

  /// The app is back in front: Home refreshes on the day it was showing,
  /// or returns to today after a long absence (see [returnToTodayAfter]).
  void appResumed() {
    final since = _backgroundedAt;
    _backgroundedAt = null;
    final longAway =
        since != null &&
        _clock().difference(since) >= returnToTodayAfter;
    if (longAway && _viewedDay != null) {
      add(const ChangeHomeDayEvent(null));
    } else {
      // Also picks up a new logical today, and a browsed day that has
      // become today.
      add(const LoadItemsEvent());
    }
  }

  HomeBloc(
    this._getConfigUsecase,
    this._addConfigUsecase,
    this._getIntakeUsecase,
    this._deleteIntakeUsecase,
    this._updateIntakeUsecase,
    this._getUserActivityUsecase,
    this._deleteUserActivityUsecase,
    this._addTrackedDayUseCase,
    this._getKcalGoalUsecase,
    this._getMacroGoalUsecase,
    this._updateUserActivityUsecase,
    this._getUserUsecase,
    this._getWaterIntakeUsecase,
    this._addWaterIntakeUsecase,
    this._deleteWaterIntakeUsecase, {
    CalorieWidgetStore? calorieWidgetStore,
    GetTrackedDayUsecase? getTrackedDayUsecase,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _calorieWidgetStore = calorieWidgetStore ?? HomeWidgetCalorieStore(),
       _trackedDayUsecaseOverride = getTrackedDayUsecase,
       super(HomeInitial()) {
    on<ChangeHomeDayEvent>((event, emit) async {
      final day = event.day;
      _viewedDay = day == null ? null : DateTime(day.year, day.month, day.day);
      // No loading state in between: the swipe keeps the old day on screen
      // until the new one is ready.
      await _load(emit);
    });
    on<LoadItemsEvent>((event, emit) async {
      // A refresh after an edit keeps the page on screen and swaps the new
      // figures in; a spinner in between flashed the whole page and lost
      // the scroll position on every add, edit and delete.
      if (state is! HomeLoadedState) emit(HomeLoadingState());
      await _load(emit);
    });
  }

  Future<void> _load(Emitter<HomeState> emit) async {
    // A profile switch or delete-all may clear the widget while this
    // load is still reading; the store then drops what it read.
    final widgetGeneration = _calorieWidgetStore.generation;

    final configData = await _getConfigUsecase.getConfig();
    final dayStartOffsetHours = configData.dayStartOffsetHours;
    final dayStartOffsetMinutes = configData.dayStartOffsetMinutes;
    // #139: the bloc's "current day" is the logical day, so day-change
    // detection on app resume respects the user's configured boundary.
    // The follow-up to #139 routes the boundary through total minutes
    // so a 04:30 setting is honoured exactly.
    final loadDay = DayBoundaryCalc.currentLogicalDayMinutes(
      configData.dayStartOffsetTotalMinutes,
    );
    currentDay = loadDay;
    // Back on today's date is today again, so Home follows the boundary.
    if (_viewedDay != null &&
        _viewedDay!.year == loadDay.year &&
        _viewedDay!.month == loadDay.month &&
        _viewedDay!.day == loadDay.day) {
      _viewedDay = null;
    }
    final isToday = _viewedDay == null;
    final day = _viewedDay ?? loadDay;
    final usesImperialUnits = configData.usesImperialFoodUnits;
    final bodyWeightUnit = configData.bodyWeightUnit;
    final showDisclaimerDialog = !configData.hasAcceptedDisclaimer;
    final showMealMacros = configData.showMealMacros;
    final showActivityTracking = configData.showActivityTracking;

    final breakfastIntakeList = await _getIntakeUsecase.getBreakfastIntakeByDay(
      day,
      dayStartOffsetHours: dayStartOffsetHours,
      dayStartOffsetMinutes: dayStartOffsetMinutes,
    );
    final totalBreakfastKcal = getTotalKcal(breakfastIntakeList);
    final totalBreakfastCarbs = getTotalCarbs(breakfastIntakeList);
    final totalBreakfastFats = getTotalFats(breakfastIntakeList);
    final totalBreakfastProteins = getTotalProteins(breakfastIntakeList);

    final lunchIntakeList = await _getIntakeUsecase.getLunchIntakeByDay(
      day,
      dayStartOffsetHours: dayStartOffsetHours,
      dayStartOffsetMinutes: dayStartOffsetMinutes,
    );
    final totalLunchKcal = getTotalKcal(lunchIntakeList);
    final totalLunchCarbs = getTotalCarbs(lunchIntakeList);
    final totalLunchFats = getTotalFats(lunchIntakeList);
    final totalLunchProteins = getTotalProteins(lunchIntakeList);

    final dinnerIntakeList = await _getIntakeUsecase.getDinnerIntakeByDay(
      day,
      dayStartOffsetHours: dayStartOffsetHours,
      dayStartOffsetMinutes: dayStartOffsetMinutes,
    );
    final totalDinnerKcal = getTotalKcal(dinnerIntakeList);
    final totalDinnerCarbs = getTotalCarbs(dinnerIntakeList);
    final totalDinnerFats = getTotalFats(dinnerIntakeList);
    final totalDinnerProteins = getTotalProteins(dinnerIntakeList);

    final snackIntakeList = await _getIntakeUsecase.getSnackIntakeByDay(
      day,
      dayStartOffsetHours: dayStartOffsetHours,
      dayStartOffsetMinutes: dayStartOffsetMinutes,
    );
    final totalSnackKcal = getTotalKcal(snackIntakeList);
    final totalSnackCarbs = getTotalCarbs(snackIntakeList);
    final totalSnackFats = getTotalFats(snackIntakeList);
    final totalSnackProteins = getTotalProteins(snackIntakeList);

    final totalKcalIntake =
        totalBreakfastKcal + totalLunchKcal + totalDinnerKcal + totalSnackKcal;
    final totalCarbsIntake =
        totalBreakfastCarbs +
        totalLunchCarbs +
        totalDinnerCarbs +
        totalSnackCarbs;
    final totalFatsIntake =
        totalBreakfastFats + totalLunchFats + totalDinnerFats + totalSnackFats;
    final totalProteinsIntake =
        totalBreakfastProteins +
        totalLunchProteins +
        totalDinnerProteins +
        totalSnackProteins;

    final userActivities = await _getUserActivityUsecase.getUserActivityByDay(
      day,
      dayStartOffsetHours: dayStartOffsetHours,
      dayStartOffsetMinutes: dayStartOffsetMinutes,
    );
    final totalKcalActivities = userActivities
        .map((activity) => activity.burnedKcal)
        .toList()
        .sum;

    final waterIntakes = await _getWaterIntakeUsecase.getEntriesForDay(
      day,
      dayStartOffsetTotalMinutes: configData.dayStartOffsetTotalMinutes,
    );
    final totalWaterMl = waterIntakes
        .map((entry) => entry.amountMl)
        .fold<int>(0, (sum, ml) => sum + ml);

    final user = await _getUserUsecase.getUserData();
    // Today and days ahead: the goal from the profile as it is now, with
    // that day's activities. A past day: the goal it was tracked against,
    // as the Diary shows it.
    final trackedDay = isToday || !day.isBefore(loadDay)
        ? null
        : await _getTrackedDayUsecase.getTrackedDay(day);
    final totalKcalGoal =
        trackedDay?.calorieGoal ??
        await _getKcalGoalUsecase.getKcalGoal(
          userEntity: user,
          totalKcalActivitiesParam: isToday ? null : totalKcalActivities,
        );
    final totalCarbsGoal =
        trackedDay?.carbsGoal ??
        await _getMacroGoalUsecase.getCarbsGoal(totalKcalGoal);
    final totalFatsGoal =
        trackedDay?.fatGoal ??
        await _getMacroGoalUsecase.getFatsGoal(totalKcalGoal);
    final totalProteinsGoal =
        trackedDay?.proteinGoal ??
        await _getMacroGoalUsecase.getProteinsGoal(totalKcalGoal);

    final totalKcalLeft = CalorieGoalCalc.getDailyKcalLeft(
      totalKcalGoal,
      totalKcalIntake,
    );

    // #150: derive recommended per-meal kcal targets from the saved share.
    final breakfastKcalTarget = configData.targetKcalForMeal(
      ConfigEntity.mealKeyBreakfast,
      totalKcalGoal,
    );
    final lunchKcalTarget = configData.targetKcalForMeal(
      ConfigEntity.mealKeyLunch,
      totalKcalGoal,
    );
    final dinnerKcalTarget = configData.targetKcalForMeal(
      ConfigEntity.mealKeyDinner,
      totalKcalGoal,
    );
    final snackKcalTarget = configData.targetKcalForMeal(
      ConfigEntity.mealKeySnack,
      totalKcalGoal,
    );

    emit(
      HomeLoadedState(
        showDisclaimerDialog: showDisclaimerDialog,
        totalKcalDaily: totalKcalGoal,
        totalKcalLeft: totalKcalLeft,
        totalKcalSupplied: totalKcalIntake,
        totalKcalBurned: totalKcalActivities,
        totalCarbsIntake: totalCarbsIntake,
        totalFatsIntake: totalFatsIntake,
        totalCarbsGoal: totalCarbsGoal,
        totalFatsGoal: totalFatsGoal,
        totalProteinsGoal: totalProteinsGoal,
        totalProteinsIntake: totalProteinsIntake,
        breakfastIntakeList: breakfastIntakeList,
        lunchIntakeList: lunchIntakeList,
        dinnerIntakeList: dinnerIntakeList,
        snackIntakeList: snackIntakeList,
        userActivityList: userActivities,
        usesImperialUnits: usesImperialUnits,
        bodyWeightUnit: bodyWeightUnit,
        showActivityTracking: showActivityTracking,
        showMealMacros: showMealMacros,
        userWeightKg: user.weightKG,
        breakfastKcalTarget: breakfastKcalTarget,
        lunchKcalTarget: lunchKcalTarget,
        dinnerKcalTarget: dinnerKcalTarget,
        snackKcalTarget: snackKcalTarget,
        breakfastSharePct:
            configData.mealKcalSharesPct[ConfigEntity.mealKeyBreakfast] ?? 0,
        lunchSharePct:
            configData.mealKcalSharesPct[ConfigEntity.mealKeyLunch] ?? 0,
        dinnerSharePct:
            configData.mealKcalSharesPct[ConfigEntity.mealKeyDinner] ?? 0,
        snackSharePct:
            configData.mealKcalSharesPct[ConfigEntity.mealKeySnack] ?? 0,
        userGender: user.gender,
        userCaloriesProfile: user.caloriesProfile,
        waterMlToday: totalWaterMl,
        waterGoalMl: configData.effectiveDailyWaterGoalMl(
          user.gender,
          caloriesProfile: user.caloriesProfile,
        ),
        waterIntakes: waterIntakes,
        viewedDay: day,
        isToday: isToday,
        dayStartMinutes: configData.dayStartOffsetTotalMinutes,
      ),
    );
    // The home-screen widget always shows today.
    if (!isToday) return;
    await _publishCalorieWidget(
      consumedKcal: totalKcalIntake,
      goalKcal: totalKcalGoal,
      // The day this load read, not the one it finishes in: a load that
      // crosses the day boundary publishes the old day's figures under
      // the old day, which the widget expires at once instead of
      // showing them as the new day's.
      offsetMinutes: configData.dayStartOffsetTotalMinutes,
      logicalDay: loadDay,
      generation: widgetGeneration,
      macros: CalorieWidgetMacros(
        proteinIntakeG: totalProteinsIntake.round(),
        proteinGoalG: totalProteinsGoal.round(),
        carbsIntakeG: totalCarbsIntake.round(),
        carbsGoalG: totalCarbsGoal.round(),
        fatsIntakeG: totalFatsIntake.round(),
        fatsGoalG: totalFatsGoal.round(),
      ),
    );
  }

  Future<void> _publishCalorieWidget({
    required double consumedKcal,
    required double goalKcal,
    required int offsetMinutes,
    required DateTime logicalDay,
    required int generation,
    CalorieWidgetMacros? macros,
  }) async {
    final snapshot = CalorieWidgetSnapshot.fromHome(
      consumedKcal: consumedKcal,
      goalKcal: goalKcal,
      offsetMinutes: offsetMinutes,
      logicalDay: logicalDay,
      macros: macros,
    );
    try {
      await _calorieWidgetStore.write(
        snapshot,
        CalorieWidgetLabels.forAppLocale(snapshot),
        generation: generation,
      );
    } catch (_) {
      // A widget write must not block the home screen.
    }
  }

  double getTotalKcal(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalKcal).toList().sum;

  double getTotalCarbs(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalCarbsGram).toList().sum;

  double getTotalFats(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalFatsGram).toList().sum;

  double getTotalProteins(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalProteinsGram).toList().sum;

  void saveConfigData(bool acceptedDisclaimer) async {
    _addConfigUsecase.setConfigDisclaimer(acceptedDisclaimer);
  }

  Future<void> updateIntakeItem(
    String intakeId,
    Map<String, dynamic> fields,
  ) async {
    // The day, the entry and its row under one lock, so no boundary move
    // or reconciliation lands between them (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      final dateTime = _viewedDay ?? await _currentLogicalDay();
      // Get old intake values
      final oldIntakeObject = await _getIntakeUsecase.getIntakeById(intakeId);
      if (oldIntakeObject == null) return null;
      final newIntakeObject = await _updateIntakeUsecase.updateIntake(
        intakeId,
        fields,
      );
      if (newIntakeObject == null) return null;
      await _updateIntakeTotals(dateTime, oldIntakeObject, newIntakeObject);
      return dateTime;
    });
    if (dateTime == null) return;
    _updateDiaryPage(dateTime);
  }

  Future<void> _updateIntakeTotals(
    DateTime dateTime,
    IntakeEntity oldIntakeObject,
    IntakeEntity newIntakeObject,
  ) async {
    if (oldIntakeObject.amount > newIntakeObject.amount) {
      // Amounts shrunk
      await _addTrackedDayUseCase.removeDayCaloriesTracked(
        dateTime,
        oldIntakeObject.totalKcal - newIntakeObject.totalKcal,
      );
      await _addTrackedDayUseCase.removeDayMacrosTracked(
        dateTime,
        carbsTracked:
            oldIntakeObject.totalCarbsGram - newIntakeObject.totalCarbsGram,
        fatTracked:
            oldIntakeObject.totalFatsGram - newIntakeObject.totalFatsGram,
        proteinTracked:
            oldIntakeObject.totalProteinsGram -
            newIntakeObject.totalProteinsGram,
      );
    } else if (newIntakeObject.amount > oldIntakeObject.amount) {
      // Amounts gained
      await _addTrackedDayUseCase.addDayCaloriesTracked(
        dateTime,
        newIntakeObject.totalKcal - oldIntakeObject.totalKcal,
      );
      await _addTrackedDayUseCase.addDayMacrosTracked(
        dateTime,
        carbsTracked:
            newIntakeObject.totalCarbsGram - oldIntakeObject.totalCarbsGram,
        fatTracked:
            newIntakeObject.totalFatsGram - oldIntakeObject.totalFatsGram,
        proteinTracked:
            newIntakeObject.totalProteinsGram -
            oldIntakeObject.totalProteinsGram,
      );
    } else {
      await _addNutrientChange(dateTime, oldIntakeObject, newIntakeObject);
    }
  }

  /// The same amount with other nutrients (a Quick add entry's calories or
  /// macros corrected): the day's totals move by the difference, which may
  /// go either way per nutrient.
  Future<void> _addNutrientChange(
    DateTime day,
    IntakeEntity oldIntake,
    IntakeEntity newIntake,
  ) async {
    final kcal = newIntake.totalKcal - oldIntake.totalKcal;
    final carbs = newIntake.totalCarbsGram - oldIntake.totalCarbsGram;
    final fat = newIntake.totalFatsGram - oldIntake.totalFatsGram;
    final protein = newIntake.totalProteinsGram - oldIntake.totalProteinsGram;
    if (kcal == 0 && carbs == 0 && fat == 0 && protein == 0) return;
    await _addTrackedDayUseCase.addDayCaloriesTracked(day, kcal);
    await _addTrackedDayUseCase.addDayMacrosTracked(
      day,
      carbsTracked: carbs,
      fatTracked: fat,
      proteinTracked: protein,
    );
  }

  /// Returns the day it was deleted on; null if another profile came first.
  Future<DateTime?> deleteIntakeItem(IntakeEntity intakeEntity) async {
    // Held across the day, the entry and its row (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      final dateTime = _viewedDay ?? await _currentLogicalDay();
      await _deleteIntakeUsecase.deleteIntake(intakeEntity);
      await _addTrackedDayUseCase.removeDayCaloriesTracked(
        dateTime,
        intakeEntity.totalKcal,
      );
      await _addTrackedDayUseCase.removeDayMacrosTracked(
        dateTime,
        carbsTracked: intakeEntity.totalCarbsGram,
        fatTracked: intakeEntity.totalFatsGram,
        proteinTracked: intakeEntity.totalProteinsGram,
      );
      return dateTime;
    });

    if (dateTime == null) return null;
    _updateDiaryPage(dateTime);
    return dateTime;
  }

  /// Returns the day it was deleted on; null if another profile came first.
  Future<DateTime?> deleteUserActivityItem(UserActivityEntity activityEntity) async {
    // Held across the day, the entry and its goal (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      final dateTime = _viewedDay ?? await _currentLogicalDay();
      await _deleteUserActivityUsecase.deleteUserActivity(activityEntity);
      await _addTrackedDayUseCase.reduceDayCalorieGoal(
        dateTime,
        activityEntity.burnedKcal,
      );

      final carbsAmount = MacroCalc.getTotalCarbsGoal(
        activityEntity.burnedKcal,
      );
      final fatAmount = MacroCalc.getTotalFatsGoal(activityEntity.burnedKcal);
      final proteinAmount = MacroCalc.getTotalProteinsGoal(
        activityEntity.burnedKcal,
      );

      await _addTrackedDayUseCase.reduceDayMacroGoals(
        dateTime,
        carbsAmount: carbsAmount,
        fatAmount: fatAmount,
        proteinAmount: proteinAmount,
      );
      return dateTime;
    });
    if (dateTime == null) return null;
    _updateDiaryPage(dateTime);
    add(
      const LoadItemsEvent(),
    ); // #208: Reload home page to remove activity indicator
    return dateTime;
  }

  Future<void> updateUserActivityItem(
    UserActivityEntity activityEntity,
    double newDuration,
  ) async {
    // Held across the day, the entry and its goal (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      final dateTime = _viewedDay ?? await _currentLogicalDay();
      final newActivity = await _updateUserActivityUsecase.updateUserActivity(
        activityEntity,
        newDuration,
      );
      assert(newActivity != null);
      final kcalDiff = newActivity!.burnedKcal - activityEntity.burnedKcal;
      if (kcalDiff > 0) {
        await _addTrackedDayUseCase.increaseDayCalorieGoal(dateTime, kcalDiff);
        await _addTrackedDayUseCase.increaseDayMacroGoals(
          dateTime,
          carbsAmount: MacroCalc.getTotalCarbsGoal(kcalDiff),
          fatAmount: MacroCalc.getTotalFatsGoal(kcalDiff),
          proteinAmount: MacroCalc.getTotalProteinsGoal(kcalDiff),
        );
      } else if (kcalDiff < 0) {
        await _addTrackedDayUseCase.reduceDayCalorieGoal(
          dateTime,
          kcalDiff.abs(),
        );
        await _addTrackedDayUseCase.reduceDayMacroGoals(
          dateTime,
          carbsAmount: MacroCalc.getTotalCarbsGoal(kcalDiff.abs()),
          fatAmount: MacroCalc.getTotalFatsGoal(kcalDiff.abs()),
          proteinAmount: MacroCalc.getTotalProteinsGoal(kcalDiff.abs()),
        );
      }
      return dateTime;
    });
    if (dateTime == null) return;
    _updateDiaryPage(dateTime);
  }

  Future<void> _updateDiaryPage(DateTime day) async {
    locator<DiaryBloc>().add(const LoadDiaryYearEvent());
    locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
  }

  /// Logs a single water intake entry and reloads the home view so the
  /// chip updates immediately. The dialog itself only owns the slider
  /// value; persistence and recomputation flow back through the bloc.
  Future<void> addWaterIntake(int amountMl) async {
    if (amountMl <= 0) return;
    final entry = WaterIntakeEntity(
      id: 'water-${DateTime.now().microsecondsSinceEpoch}',
      dateTime: DateTime.now(),
      amountMl: amountMl,
    );
    await _addWaterIntakeUsecase.addEntry(entry);
    add(const LoadItemsEvent());
  }

  /// Rolls back the most recent water entry for the configured logical
  /// day. Returns whether anything was deleted, so the dialog can react
  /// without re-reading state.
  Future<bool> undoLastWaterIntake() async {
    final config = await _getConfigUsecase.getConfig();
    final entries = await _getWaterIntakeUsecase.getTodayEntries(
      dayStartOffsetTotalMinutes: config.dayStartOffsetTotalMinutes,
    );
    if (entries.isEmpty) return false;
    entries.sort((a, b) => a.dateTime.compareTo(b.dateTime));
    await _deleteWaterIntakeUsecase.deleteEntry(entries.last.id);
    add(const LoadItemsEvent());
    return true;
  }

  /// Removes every water entry of the configured logical day. Returns them for
  /// [restoreWaterIntake].
  Future<List<WaterIntakeEntity>> clearWaterIntake() async {
    final config = await _getConfigUsecase.getConfig();
    final entries = await _getWaterIntakeUsecase.getTodayEntries(
      dayStartOffsetTotalMinutes: config.dayStartOffsetTotalMinutes,
    );
    for (final entry in entries) {
      await _deleteWaterIntakeUsecase.deleteEntry(entry.id);
    }
    add(const LoadItemsEvent());
    return entries;
  }

  /// Puts back what [clearWaterIntake] removed. Under new ids: a sync in
  /// between may have noted the old ones as deleted.
  Future<void> restoreWaterIntake(List<WaterIntakeEntity> entries) async {
    for (final entry in entries) {
      await _addWaterIntakeUsecase.addEntry(
        WaterIntakeEntity(
          id: '${entry.id}-r',
          dateTime: entry.dateTime,
          amountMl: entry.amountMl,
        ),
      );
    }
    add(const LoadItemsEvent());
  }

  /// #139: tracked-day deltas (calories, macros) must land on the
  /// user's logical "today" — for someone on a 04:30 boundary, a 02:00
  /// edit still updates yesterday's totals. We resolve the offset on
  /// each call so the most recent setting wins without needing the
  /// bloc to cache it explicitly. The follow-up to #139 reads the
  /// total-minutes value so the minute component (0-59) is honoured.
  Future<DateTime> _currentLogicalDay() async {
    final config = await _getConfigUsecase.getConfig();
    return DayBoundaryCalc.currentLogicalDayMinutes(
      config.dayStartOffsetTotalMinutes,
    );
  }
}
