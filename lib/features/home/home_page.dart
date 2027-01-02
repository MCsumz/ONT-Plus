import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/features/home/presentation/widgets/copy_day_sheet.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/sliding_tabs.dart';
import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/empty_hint.dart';
import 'package:opennutritracker/core/presentation/widgets/low_kcal_warning_card.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/calorie_goal_calc.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/activity_vertial_list.dart';
import 'package:opennutritracker/core/presentation/widgets/edit_activity_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/disclaimer_dialog.dart';
import 'package:opennutritracker/core/domain/usecase/import_workouts_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/undo_delete_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/item_deleted.dart';
import 'package:opennutritracker/core/utils/background_time.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/presentation/deleted_on_server.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_indicator.dart';
import 'package:opennutritracker/features/sync/presentation/sync_refresh.dart';
import 'package:opennutritracker/features/sync/data/home_sync_change_watcher.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/dashboard_widget.dart';
import 'package:opennutritracker/features/home/presentation/widgets/intake_vertical_list.dart';
import 'package:opennutritracker/features/home/presentation/widgets/fasting_home_chip.dart';
import 'package:opennutritracker/features/home/presentation/widgets/home_date_bar.dart';
import 'package:opennutritracker/features/home/presentation/widgets/home_day_swiper.dart';
import 'package:opennutritracker/features/home/presentation/widgets/quick_water_widget.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/features/home/presentation/widgets/quick_weight_widget.dart';
import 'package:opennutritracker/features/meal_detail/meal_detail_screen.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/diary_day_boundary_dialog.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final log = Logger('HomePage');

  late HomeBloc _homeBloc;
  HomeSyncChangeWatcher? _homeSyncChanges;
  StreamSubscription<HomeSyncResult>? _homeSyncResults;
  StreamSubscription<HomeState>? _homeStates;
  Timer? _newDay;

  /// An app left open over the start of the next day goes on to it by itself.
  /// One that was away then does so when it comes back.
  void _awaitNewDay(HomeState state) {
    if (state is! HomeLoadedState) return;
    _newDay?.cancel();
    final today = _today;
    final next = DateTime(
      today.year,
      today.month,
      today.day + 1,
      0,
      state.dayStartMinutes,
    );
    _watchFor(next);
  }

  /// Looks at the clock every minute, and not only once at the end: it may be
  /// set to another time or zone meanwhile, which a timer does not notice.
  void _watchFor(DateTime next) {
    const most = Duration(minutes: 1);
    // A little after it, so that a clock read then is on the new day.
    final left =
        next.difference(DayBoundaryCalc.now) + const Duration(seconds: 1);
    _newDay = Timer(left < most ? left : most, () {
      if (DayBoundaryCalc.now.isBefore(next)) return _watchFor(next);
      _homeBloc.add(const LoadItemsEvent());
      locator<DiaryBloc>().add(const LoadDiaryYearEvent());
      locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
      locator<TrendsBloc>().add(const RefreshTrendsEvent(quiet: true));
    });
  }

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    _homeBloc = locator<HomeBloc>();
    // Workouts that landed in the health store while the app was closed. Run
    // from here rather than from bootstrap so a launch import reaches the
    // same diary refresh a resume import does.
    unawaited(_importHealthWorkouts());
    _startHomeServerSync();
    _homeStates = _homeBloc.stream.listen(_awaitNewDay);
    _awaitNewDay(_homeBloc.state);
    super.initState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (locator.isRegistered<HomeSync>()) {
      locator<HomeSync>().stopWatchingServer(this);
    }
    _homeSyncChanges?.stop();
    _newDay?.cancel();
    unawaited(_homeStates?.cancel());
    unawaited(_homeSyncResults?.cancel());
    super.dispose();
  }

  /// Another day is only browsed while Home is open: whoever comes back from
  /// another tab finds today.
  void _backToToday() {
    if (_homeBloc.viewedDay != null) {
      _homeBloc.add(const ChangeHomeDayEvent(null));
    }
  }

  @override
  Widget build(BuildContext context) =>
      OnTabLeft(onLeft: _backToToday, child: _buildPage(context));

  Widget _buildPage(BuildContext context) {
    return BlocBuilder<HomeBloc, HomeState>(
      bloc: _homeBloc,
      builder: (context, state) {
        if (state is HomeInitial) {
          _homeBloc.add(const LoadItemsEvent());
          return _getLoadingContent();
        } else if (state is HomeLoadingState) {
          return _getLoadingContent();
        } else if (state is HomeLoadedState) {
          return _getLoadedContent(
            context,
            state.showDisclaimerDialog,
            state.totalKcalDaily,
            state.userGender,
            state.userCaloriesProfile,
            state.totalKcalLeft,
            state.totalKcalSupplied,
            state.totalKcalBurned,
            state.totalCarbsIntake,
            state.totalFatsIntake,
            state.totalProteinsIntake,
            state.totalCarbsGoal,
            state.totalFatsGoal,
            state.totalProteinsGoal,
            state.breakfastIntakeList,
            state.lunchIntakeList,
            state.dinnerIntakeList,
            state.snackIntakeList,
            state.userActivityList,
            state.usesImperialUnits,
            state.bodyWeightUnit,
            state.showActivityTracking,
            state.showMealMacros,
            state.userWeightKg,
            state.breakfastKcalTarget,
            state.lunchKcalTarget,
            state.dinnerKcalTarget,
            state.snackKcalTarget,
            state.breakfastSharePct,
            state.lunchSharePct,
            state.dinnerSharePct,
            state.snackSharePct,
            state.waterMlToday,
            state.waterGoalMl,
            state.viewedDay,
            state.isToday,
            state.dayStartMinutes,
          );
        } else {
          return _getLoadingContent();
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _homeBloc.appBackgrounded();
      // What was logged in the last seconds goes to the home server before
      // the app sleeps; earlier changes went as they were made.
      if (state == AppLifecycleState.paused &&
          locator.isRegistered<HomeSync>()) {
        locator<HomeSync>().stopWatchingServer(this);
        unawaited(BackgroundTime.during(locator<HomeSync>().syncChanges));
      }
    }
    if (state == AppLifecycleState.resumed) {
      log.info('App resumed');
      // Home stays on the day being browsed; only another tab or a long
      // absence brings it back to today (HomeBloc.appResumed).
      _homeBloc.appResumed();
      unawaited(_importHealthWorkouts());
      unawaited(_homeServerSync());
    }
    super.didChangeAppLifecycleState(state);
  }

  /// The quiet home server sync (Settings → Home server sync), only when
  /// set up: on opening the app, on coming back to it, shortly after
  /// anything on this phone changes, and while it is open when another
  /// phone sent something. Away from home it gives up after a few
  /// seconds without a word.
  void _startHomeServerSync() {
    if (!locator.isRegistered<HomeSync>()) return;
    final homeSync = locator<HomeSync>();
    _homeSyncResults = homeSync.autoResults.listen((result) {
      if (!mounted) return;
      if (result.outcome == HomeSyncOutcome.deletedOnServer) {
        unawaited(leaveProfileDeletedOnServer(context));
        return;
      }
      unawaited(refreshAfterSync(context, changed: result.changedLocally));
    });
    _homeSyncChanges = HomeSyncChangeWatcher(
      locator<HiveDBProvider>(),
      onChange: homeSync.noteLocalChange,
    )..start();
    unawaited(_homeServerSync());
  }

  Future<void> _homeServerSync() async {
    if (!locator.isRegistered<HomeSync>()) return;
    try {
      locator<HomeSync>().watchServer(this);
      await locator<HomeSync>().autoSync();
    } catch (e, st) {
      log.warning('Home server sync failed', e, st);
    }
  }

  Widget _getLoadingContent() {
    return const Center(child: CircularProgressIndicator());
  }

  Widget _getLoadedContent(
    BuildContext context,
    bool showDisclaimerDialog,
    double totalKcalDaily,
    UserGenderEntity userGender,
    CaloriesProfileEntity? userCaloriesProfile,
    double totalKcalLeft,
    double totalKcalSupplied,
    double totalKcalBurned,
    double totalCarbsIntake,
    double totalFatsIntake,
    double totalProteinsIntake,
    double totalCarbsGoal,
    double totalFatsGoal,
    double totalProteinsGoal,
    List<IntakeEntity> breakfastIntakeList,
    List<IntakeEntity> lunchIntakeList,
    List<IntakeEntity> dinnerIntakeList,
    List<IntakeEntity> snackIntakeList,
    List<UserActivityEntity> userActivities,
    bool usesImperialUnits,
    BodyWeightUnit bodyWeightUnit,
    bool showActivityTracking,
    bool showMealMacros,
    double userWeightKg,
    double breakfastKcalTarget,
    double lunchKcalTarget,
    double dinnerKcalTarget,
    double snackKcalTarget,
    int breakfastSharePct,
    int lunchSharePct,
    int dinnerSharePct,
    int snackSharePct,
    int waterMlToday,
    int waterGoalMl,
    DateTime? viewedDay,
    bool isToday,
    int dayStartMinutes,
  ) {
    if (showDisclaimerDialog) {
      _showDisclaimerDialog(context);
    }
    final today = _today;
    final shownDay = viewedDay ?? today;
    // What adding to a section files under: now for today, the day's
    // label for another day (the Diary does the same).
    final entryDay = isToday ? DateTime.now() : shownDay;
    final isFuture = shownDay.isAfter(today);
    return Column(
      children: [
        HomeDateBar(
          day: shownDay,
          today: today,
          dayStartMinutes: dayStartMinutes,
          onDayStart: _changeDayStart,
          canGoBack: shownDay.isAfter(_firstDay),
          canGoForward: shownDay.isBefore(_lastDay),
          onPrevious: () => _moveDay(-1),
          onNext: () => _moveDay(1),
          onToday: () => _homeBloc.add(const ChangeHomeDayEvent(null)),
          onPick: _showDay,
          onCopyDay: () => CopyDaySheet.open(
            context,
            viewedDay: entryDay,
            usesImperialUnits: usesImperialUnits,
          ),
          firstDay: _firstDay,
          lastDay: _lastDay,
        ),
        Expanded(
          child: HomeDaySwiper(
            day: shownDay,
            onChangeDay: _moveDay,
            child: _buildDayContent(
              context,
              isToday: isToday,
              isFuture: isFuture,
              shownDay: shownDay,
              entryDay: entryDay,
              totalKcalDaily: totalKcalDaily,
              userGender: userGender,
              userCaloriesProfile: userCaloriesProfile,
              totalKcalLeft: totalKcalLeft,
              totalKcalSupplied: totalKcalSupplied,
              totalKcalBurned: totalKcalBurned,
              totalCarbsIntake: totalCarbsIntake,
              totalFatsIntake: totalFatsIntake,
              totalProteinsIntake: totalProteinsIntake,
              totalCarbsGoal: totalCarbsGoal,
              totalFatsGoal: totalFatsGoal,
              totalProteinsGoal: totalProteinsGoal,
              breakfastIntakeList: breakfastIntakeList,
              lunchIntakeList: lunchIntakeList,
              dinnerIntakeList: dinnerIntakeList,
              snackIntakeList: snackIntakeList,
              userActivities: userActivities,
              usesImperialUnits: usesImperialUnits,
              bodyWeightUnit: bodyWeightUnit,
              showActivityTracking: showActivityTracking,
              showMealMacros: showMealMacros,
              userWeightKg: userWeightKg,
              breakfastKcalTarget: breakfastKcalTarget,
              lunchKcalTarget: lunchKcalTarget,
              dinnerKcalTarget: dinnerKcalTarget,
              snackKcalTarget: snackKcalTarget,
              breakfastSharePct: breakfastSharePct,
              lunchSharePct: lunchSharePct,
              dinnerSharePct: dinnerSharePct,
              snackSharePct: snackSharePct,
              waterMlToday: waterMlToday,
              waterGoalMl: waterGoalMl,
            ),
          ),
        ),
      ],
    );
  }

  void _changeDayStart() => showDialog<void>(
        context: context,
        builder: (_) => DiaryDayBoundaryDialog(
          settingsBloc: locator<SettingsBloc>(),
          homeBloc: _homeBloc,
          diaryBloc: locator<DiaryBloc>(),
          calendarDayBloc: locator<CalendarDayBloc>(),
        ),
      );

  /// The logical today Home last loaded.
  DateTime get _today => DateUtils.dateOnly(_homeBloc.currentDay);

  /// How far back and ahead Home can browse: the Diary's five years back,
  /// and a year ahead for planning.
  DateTime get _firstDay => DateTime(_today.year - 5, _today.month, _today.day);
  DateTime get _lastDay => DateTime(_today.year + 1, _today.month, _today.day);

  bool _moveDay(int delta) {
    final from = _homeBloc.viewedDay ?? _today;
    final target = DateUtils.addDaysToDate(from, delta);
    if (target.isBefore(_firstDay) || target.isAfter(_lastDay)) return false;
    _showDay(target);
    return true;
  }

  void _showDay(DateTime day) {
    final date = DateUtils.dateOnly(day);
    _homeBloc.add(
      ChangeHomeDayEvent(DateUtils.isSameDay(date, _today) ? null : date),
    );
  }

  Widget _buildDayContent(
    BuildContext context, {
    required bool isToday,
    required bool isFuture,
    required DateTime shownDay,
    required DateTime entryDay,
    required double totalKcalDaily,
    required UserGenderEntity userGender,
    required CaloriesProfileEntity? userCaloriesProfile,
    required double totalKcalLeft,
    required double totalKcalSupplied,
    required double totalKcalBurned,
    required double totalCarbsIntake,
    required double totalFatsIntake,
    required double totalProteinsIntake,
    required double totalCarbsGoal,
    required double totalFatsGoal,
    required double totalProteinsGoal,
    required List<IntakeEntity> breakfastIntakeList,
    required List<IntakeEntity> lunchIntakeList,
    required List<IntakeEntity> dinnerIntakeList,
    required List<IntakeEntity> snackIntakeList,
    required List<UserActivityEntity> userActivities,
    required bool usesImperialUnits,
    required BodyWeightUnit bodyWeightUnit,
    required bool showActivityTracking,
    required bool showMealMacros,
    required double userWeightKg,
    required double breakfastKcalTarget,
    required double lunchKcalTarget,
    required double dinnerKcalTarget,
    required double snackKcalTarget,
    required int breakfastSharePct,
    required int lunchSharePct,
    required int dinnerSharePct,
    required int snackSharePct,
    required int waterMlToday,
    required int waterGoalMl,
  }) {
    return Stack(
      children: [
        ListView(
          children: [
            const HomeSyncIndicator(),
            // Weight, water and fasting record "now", so they show on today
            // only; other days show what was logged on them.
            if (isToday)
              Appear(
                order: 0,
                once: const (group: 'home', id: 'chips'),
                child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Dimens.spacing16,
                  Dimens.spacing16,
                  Dimens.spacing16,
                  Dimens.spacing4,
                ),
                // Wrap rather than Row so the two chips drop onto a second line
                // at large text scale instead of overflowing off the edge.
                child: Wrap(
                  spacing: Dimens.spacing12,
                  runSpacing: Dimens.spacing8,
                  children: [
                    QuickWeightWidget(
                      weightKg: userWeightKg,
                      bodyWeightUnit: bodyWeightUnit,
                    ),
                    QuickWaterWidget(
                      waterMlToday: waterMlToday,
                      waterGoalMl: waterGoalMl,
                      usesImperialUnits: usesImperialUnits,
                    ),
                  ],
                ),
              ),
              ),
            if (isToday) const FastingHomeChip(),
            if (isFuture)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Dimens.spacing16,
                  Dimens.spacing12,
                  Dimens.spacing16,
                  0,
                ),
                child: Text(
                  S.of(context).homePlanningHint,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            const SizedBox(height: Dimens.spacing8),
            Appear(
              key: const ValueKey('home-dashboard'),
              order: 1,
              once: const (group: 'home', id: 'dashboard'),
              child: DashboardWidget(
              // Not the clock's date: before the configured start of the day
              // that is tomorrow's already.
              day: shownDay,
              totalKcalDaily: totalKcalDaily,
              totalKcalLeft: totalKcalLeft,
              totalKcalSupplied: totalKcalSupplied,
              totalKcalBurned: totalKcalBurned,
              totalCarbsIntake: totalCarbsIntake,
              totalFatsIntake: totalFatsIntake,
              totalProteinsIntake: totalProteinsIntake,
              totalCarbsGoal: totalCarbsGoal,
              totalFatsGoal: totalFatsGoal,
              totalProteinsGoal: totalProteinsGoal,
            ),
            ),
            // Day-one / empty-day guidance: when nothing is logged yet, point
            // the way to the centre + rather than leaving a silent dashboard.
            if (breakfastIntakeList.isEmpty &&
                lunchIntakeList.isEmpty &&
                dinnerIntakeList.isEmpty &&
                snackIntakeList.isEmpty &&
                userActivities.isEmpty)
              EmptyHint(
                icon: Icons.add_circle_outline_rounded,
                title: S.of(context).homeFirstMealHint,
              ),
            if (CalorieGoalCalc.isBelowRecommendedDailyKcalFloor(
              goalKcal: totalKcalDaily,
              gender: userGender,
              caloriesProfile: userCaloriesProfile,
            ))
              LowKcalWarningCard(
                thresholdKcal: CalorieGoalCalc.recommendedDailyKcalFloor(
                  gender: userGender,
                  caloriesProfile: userCaloriesProfile,
                ),
              ),
            if (showActivityTracking)
              Appear(
              key: const ValueKey('home-activity'),
              order: 2,
              once: const (group: 'home', id: 'activity'),
              child: ActivityVerticalList(
                day: entryDay,
                title: S.of(context).activityLabel,
                userActivityList: userActivities,
                onItemTappedCallback: onActivityItemTapped,
                onSwipeDeleteCallback: _onSwipeDeleteActivity,
              ),
            ),
            // #150 follow-up: a 0% share (e.g. OMAD sets snack to 0) hides an
            // empty section so the home view doesn't carry a header the user
            // explicitly opted out of. A section that holds intakes always
            // shows, so they stay editable and deletable (#1305).
            if (IntakeVerticalList.isShown(
              sharePct: breakfastSharePct,
              intakes: breakfastIntakeList,
            ))
              Appear(
              key: const ValueKey('home-breakfast'),
              order: 3,
              once: const (group: 'home', id: 'breakfast'),
              child: IntakeVerticalList(
                day: entryDay,
                title: S.of(context).breakfastLabel,
                listIcon: IntakeTypeEntity.breakfast.getIconData(),
                addMealType: AddMealType.breakfastType,
                intakeList: breakfastIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onSwipeDeleteCallback: _onSwipeDeleteIntake,
                onItemTappedCallback: onIntakeItemTapped,
                onEditQuickAddCallback: onQuickAddEdit,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: breakfastKcalTarget,
              ),
            ),
            if (IntakeVerticalList.isShown(
              sharePct: lunchSharePct,
              intakes: lunchIntakeList,
            ))
              Appear(
              key: const ValueKey('home-lunch'),
              order: 4,
              once: const (group: 'home', id: 'lunch'),
              child: IntakeVerticalList(
                day: entryDay,
                title: S.of(context).lunchLabel,
                listIcon: IntakeTypeEntity.lunch.getIconData(),
                addMealType: AddMealType.lunchType,
                intakeList: lunchIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onSwipeDeleteCallback: _onSwipeDeleteIntake,
                onItemTappedCallback: onIntakeItemTapped,
                onEditQuickAddCallback: onQuickAddEdit,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: lunchKcalTarget,
              ),
            ),
            if (IntakeVerticalList.isShown(
              sharePct: dinnerSharePct,
              intakes: dinnerIntakeList,
            ))
              Appear(
              key: const ValueKey('home-dinner'),
              order: 5,
              once: const (group: 'home', id: 'dinner'),
              child: IntakeVerticalList(
                day: entryDay,
                title: S.of(context).dinnerLabel,
                addMealType: AddMealType.dinnerType,
                listIcon: IntakeTypeEntity.dinner.getIconData(),
                intakeList: dinnerIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onSwipeDeleteCallback: _onSwipeDeleteIntake,
                onItemTappedCallback: onIntakeItemTapped,
                onEditQuickAddCallback: onQuickAddEdit,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: dinnerKcalTarget,
              ),
            ),
            if (IntakeVerticalList.isShown(
              sharePct: snackSharePct,
              intakes: snackIntakeList,
            ))
              Appear(
              key: const ValueKey('home-snack'),
              order: 6,
              once: const (group: 'home', id: 'snack'),
              child: IntakeVerticalList(
                day: entryDay,
                title: S.of(context).snackLabel,
                listIcon: IntakeTypeEntity.snack.getIconData(),
                addMealType: AddMealType.snackType,
                intakeList: snackIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onSwipeDeleteCallback: _onSwipeDeleteIntake,
                onItemTappedCallback: onIntakeItemTapped,
                onEditQuickAddCallback: onQuickAddEdit,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: snackKcalTarget,
              ),
            ),
            const SizedBox(height: 48.0),
          ],
        ),
      ],
    );
  }

  void onIntakeItemLongPressed(
    BuildContext context,
    IntakeEntity intakeEntity,
  ) async {
    final deleteIntake = await showDialog<bool>(
      context: context,
      builder: (context) => const DeleteDialog(),
    );

    if (deleteIntake != null) {
      // The write can wait for the tracked-day lock (#1317), and Home
      // reloads only once it is stored, so it does not show the old totals.
      await _homeBloc.deleteIntakeItem(intakeEntity);
      _homeBloc.add(const LoadItemsEvent());
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).itemDeletedSnackbar)),
        );
      }
    }
  }

  void onActivityItemTapped(
    BuildContext context,
    UserActivityEntity activityEntity,
  ) async {
    final newDuration = await showDialog<double>(
      context: context,
      builder: (context) => EditActivityDialog(activityEntity: activityEntity),
    );
    if (newDuration != null) {
      await _homeBloc.updateUserActivityItem(activityEntity, newDuration);
      _homeBloc.add(const LoadItemsEvent());
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).itemUpdatedSnackbar)),
        );
      }
    }
  }

  void onIntakeItemTapped(
    BuildContext context,
    IntakeEntity intakeEntity,
    bool usesImperialUnits,
  ) => _editIntake(context, intakeEntity, usesImperialUnits);

  /// ⋮ → Edit on a Quick add entry: its name, calories and macros.
  void onQuickAddEdit(
    BuildContext context,
    IntakeEntity intakeEntity,
    bool usesImperialUnits,
  ) =>
      _editIntake(context, intakeEntity, usesImperialUnits, quickAddForm: true);

  Future<void> _editIntake(
    BuildContext context,
    IntakeEntity intakeEntity,
    bool usesImperialUnits, {
    bool quickAddForm = false,
  }) async {
    // The full food screen, pre-filled with the entry: amount, unit and
    // meal can all change, with the nutrients updating as they do.
    final edit = await openLoggedIntakeEditor(
      context,
      intakeEntity,
      _homeBloc.viewedDay ?? DateTime.now(),
      usesImperialUnits,
      quickAddForm: quickAddForm,
    );
    if (edit != null) {
      await _homeBloc.updateIntakeItem(intakeEntity.id, edit.toUpdateFields());
      _homeBloc.add(const LoadItemsEvent());
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).itemUpdatedSnackbar)),
        );
      }
    }
  }

  Future<void> onDeleteIntake(
    IntakeEntity intake,
    TrackedDayEntity? trackedDayEntity,
  ) async {
    await _homeBloc.deleteIntakeItem(intake);
    _homeBloc.add(const LoadItemsEvent());
  }

  Future<void> _onSwipeDeleteIntake(IntakeEntity intake) async {
    final messenger = ScaffoldMessenger.of(context);
    final s = S.of(context);
    final undo = locator<UndoDeleteUsecase>().rememberIntake(intake);
    final day = await _homeBloc.deleteIntakeItem(intake);
    _homeBloc.add(const LoadItemsEvent());
    if (day != null) showItemDeleted(messenger, s, undo: undo, day: day);
  }

  Future<void> _onSwipeDeleteActivity(UserActivityEntity activity) async {
    final messenger = ScaffoldMessenger.of(context);
    final s = S.of(context);
    final undo = locator<UndoDeleteUsecase>().rememberActivity(activity);
    final day = await _homeBloc.deleteUserActivityItem(activity);
    if (day != null) showItemDeleted(messenger, s, undo: undo, day: day);
  }

  bool _disclaimerShown = false;

  /// Shows the disclaimer after the build that asked for it. Only one at a
  /// time: Home is built again for every change, a sync's included, and each
  /// of those would have put another on top.
  void _showDisclaimerDialog(BuildContext context) {
    if (_disclaimerShown) return;
    _disclaimerShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!context.mounted) {
        _disclaimerShown = false;
        return;
      }
      final dialogConfirmed = await showDialog<bool>(
        context: context,
        builder: (context) => const DisclaimerDialog(),
      );
      if (dialogConfirmed != null) {
        _homeBloc.saveConfigData(dialogConfirmed);
        // Asked again only once Home has read that it was accepted.
        if (!dialogConfirmed) _disclaimerShown = false;
        _homeBloc.add(const LoadItemsEvent());
      } else {
        _disclaimerShown = false;
      }
    });
  }

  /// Picks up workouts that landed in the platform health store while the app
  /// was away — at launch and on every resume. Debounced, serialized and
  /// opt-in inside the use case, so this costs nothing on an ordinary resume;
  /// the diary only reloads when something actually came in. Failures are
  /// swallowed by [ImportWorkoutsUsecase.importIfDue]: there is no user
  /// waiting on this and nowhere to show an error.
  Future<void> _importHealthWorkouts() async {
    final imported = await locator<ImportWorkoutsUsecase>().importIfDue();
    if (imported == 0 || !mounted) return;
    _homeBloc.add(const LoadItemsEvent());
    locator<DiaryBloc>().add(const LoadDiaryYearEvent());
    locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
  }
}
