import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/presentation/widgets/seen_builder.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/features/home/presentation/widgets/home_day_swiper.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/edit_activity_dialog.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/met_calc.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/features/activity_detail/presentation/bloc/activity_detail_bloc.dart';
import 'package:opennutritracker/core/domain/usecase/undo_delete_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/item_deleted.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_table_calendar.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/day_info_widget.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/features/meal_detail/meal_detail_screen.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_indicator.dart';
import 'package:opennutritracker/generated/l10n.dart';

class DiaryPage extends StatefulWidget {
  const DiaryPage({super.key});

  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage> with WidgetsBindingObserver {
  final log = Logger('DiaryPage');

  late DiaryBloc _diaryBloc;
  late CalendarDayBloc _calendarDayBloc;
  late MealDetailBloc _mealDetailBloc;
  late ActivityDetailBloc _activityDetailBloc;

  // #292: Extended from 356 days (~1 year) to 5 years so old entries are never truncated
  static const _calendarDurationDays = Duration(days: 365 * 5);
  // Derive today from the DiaryBloc so the "jump to today" button and swipe
  // clamp honour the configured day-start offset (otherwise between midnight
  // and e.g. 4 am Home and Diary disagree on which day is "today").
  DateTime get _currentDate => _diaryBloc.currentDay;

  // Null while the Diary is on "today", which is then the logical day the
  // bloc resolved, not the calendar date: with "Day starts at" later than
  // the current time, the calendar date is a day nothing is filed under
  // yet, and the Diary opened on it empty while Home showed the food
  // (#1360). A day the user picked stays picked.
  DateTime? _pickedDate;
  DateTime get _selectedDate => _pickedDate ?? _currentDate;
  DateTime get _focusedDate => _selectedDate;

  // The "today" the day view was last loaded for, so a reload that moves
  // it (a day-boundary change, or a resume past the boundary) moves the
  // day view along with it.
  DateTime? _loadedToday;

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    _diaryBloc = locator<DiaryBloc>();
    _calendarDayBloc = locator<CalendarDayBloc>();
    _mealDetailBloc = locator<MealDetailBloc>();
    _activityDetailBloc = locator<ActivityDetailBloc>();
    if (_diaryBloc.state is DiaryLoadedState) _loadedToday = _currentDate;
    super.initState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<DiaryBloc, DiaryState>(
      bloc: _diaryBloc,
      listener: (context, state) {
        if (state is DiaryLoadedState) _followToday();
      },
      child: SeenBlocBuilder<DiaryBloc, DiaryState>(
      bloc: _diaryBloc,
      ready: (state) => state is DiaryLoadedState,
      builder: (context, state) {
        if (state is DiaryInitial) {
          _diaryBloc.add(const LoadDiaryYearEvent());
        } else if (state is DiaryLoadingState) {
          return _getLoadingContent();
        } else if (state is DiaryLoadedState) {
          return _getLoadedContent(
            context,
            state.trackedDayMap,
            state.usesImperialUnits,
            state.showMealMacros,
            state.showActivityTracking,
            state.daysWithEntries,
          );
        }
        return const SizedBox();
      },
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      log.info('App resumed');
      _refreshPageOnDayChange();
    }
    super.didChangeAppLifecycleState(state);
  }

  Widget _getLoadingContent() =>
      const Center(child: CircularProgressIndicator());

  Widget _getLoadedContent(
    BuildContext context,
    Map<String, TrackedDayEntity> trackedDaysMap,
    bool usesImperialUnits,
    bool showMealMacros,
    bool showActivityTracking,
    Set<String> daysWithEntries,
  ) {
    return ListView(
      padding: EdgeInsets.only(
        // Clear of the glass bar over the page's end.
        bottom: Dimens.spacing16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        const HomeSyncIndicator(),
        DiaryTableCalendar(
          trackedDaysMap: trackedDaysMap,
          daysWithEntries: daysWithEntries,
          onDateSelected: _onDateSelected,
          calendarDurationDays: _calendarDurationDays,
          currentDate: _currentDate,
          selectedDate: _selectedDate,
          focusedDate: _focusedDate,
        ),
        // Always a child of the list, if an empty one: were it added only on
        // other days, the day below would start anew instead of sliding.
        AnimatedSize(
          duration: motionOff(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topRight,
          child: DateUtils.isSameDay(_selectedDate, _currentDate)
              ? const SizedBox(width: double.infinity)
              : Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: Dimens.spacing8),
                    child: IconButton(
                      icon: const Icon(Icons.today_rounded),
                      onPressed: () =>
                          _onDateSelected(_currentDate, trackedDaysMap),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: Dimens.spacing8),
        // Follows the finger to a day back / forward, as on Home.
        SeenBlocBuilder<CalendarDayBloc, CalendarDayState>(
            bloc: _calendarDayBloc,
            ready: (state) => state is CalendarDayLoaded,
            builder: (context, state) {
              if (state is CalendarDayInitial) {
                _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
              } else if (state is CalendarDayLoading) {
                return _getLoadingContent();
              } else if (state is CalendarDayLoaded) {
                return HomeDaySwiper(
                day: state.day,
                onChangeDay: (delta) => _moveDay(delta, trackedDaysMap),
                child: DayInfoWidget(
                trackedDayEntity: state.trackedDayEntity,
                selectedDay: state.day,
                currentDay: _currentDate,
                userActivities: state.userActivityList,
                breakfastIntake: state.breakfastIntakeList,
                lunchIntake: state.lunchIntakeList,
                dinnerIntake: state.dinnerIntakeList,
                snackIntake: state.snackIntakeList,
                onDeleteIntake: _onDeleteIntakeItem,
                onSwipeDeleteIntake: _onSwipeDeleteIntakeItem,
                onDeleteActivity: _onDeleteActivityItem,
                onCopyIntake: _onCopyIntakeItem,
                onCopyActivity: _onCopyActivityItem,
                onEditIntake: _onEditIntakeItem,
                onEditQuickAdd: _onEditQuickAddItem,
                onEditActivity: _onEditActivityItem,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                showActivityTracking: showActivityTracking,
                breakfastKcalTarget: state.breakfastKcalTarget,
                lunchKcalTarget: state.lunchKcalTarget,
                dinnerKcalTarget: state.dinnerKcalTarget,
                snackKcalTarget: state.snackKcalTarget,
                breakfastSharePct: state.breakfastSharePct,
                lunchSharePct: state.lunchSharePct,
                dinnerSharePct: state.dinnerSharePct,
                snackSharePct: state.snackSharePct,
                diarySortPreferences: state.diarySortPreferences,
              ),);
            }
            return const SizedBox();
          },
          ),
      ],
    );
  }

  /// Moves by [delta] days; false when that would leave the calendar's
  /// range: no further back than 5 years, no further forward than today.
  bool _moveDay(int delta, Map<String, TrackedDayEntity> trackedDaysMap) {
    final today = DateUtils.dateOnly(_currentDate);
    final next =
        DateUtils.addDaysToDate(DateUtils.dateOnly(_selectedDate), delta);
    if (next.isAfter(today) ||
        next.isBefore(today.subtract(_calendarDurationDays))) {
      return false;
    }
    _onDateSelected(next, trackedDaysMap);
    return true;
  }

  void _onDeleteIntakeItem(IntakeEntity intakeEntity, DateTime day) async {
    // The day the entry was listed under when it was long-pressed, not
    // `trackedDayEntity?.day ?? DateTime.now()`: on a past day with no
    // tracked-day row that fallback debited today's row for an entry of
    // another day (#1317). Not the current selection either, which moves
    // on with "today" if the boundary passes while the dialog is open
    // (#1360).
    await _calendarDayBloc.deleteIntakeItem(context, intakeEntity, day);
    _diaryBloc.add(const LoadDiaryYearEvent());
    _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
    _diaryBloc.updateHomePage();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context).itemDeletedSnackbar)),
      );
    }
  }

  Future<void> _onSwipeDeleteIntakeItem(
    IntakeEntity intakeEntity,
    DateTime day,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final s = S.of(context);
    final undo = locator<UndoDeleteUsecase>().rememberIntake(intakeEntity);
    // The entry's day, as in _onDeleteIntakeItem.
    await _calendarDayBloc.deleteIntakeItem(context, intakeEntity, day);
    _diaryBloc.add(const LoadDiaryYearEvent());
    _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
    _diaryBloc.updateHomePage();
    showItemDeleted(messenger, s, undo: undo, day: day);
  }

  Future<void> _onDeleteActivityItem(
    UserActivityEntity userActivityEntity,
    DateTime day,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final s = S.of(context);
    final undo =
        locator<UndoDeleteUsecase>().rememberActivity(userActivityEntity);
    // The entry's day, for the same reasons as _onDeleteIntakeItem: the
    // fallback lowered today's goal for a past day's activity (#1317).
    await _calendarDayBloc.deleteUserActivityItem(
      context,
      userActivityEntity,
      day,
    );
    _diaryBloc.add(const LoadDiaryYearEvent());
    _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
    _diaryBloc.updateHomePage();
    showItemDeleted(messenger, s, undo: undo, day: day);
  }

  void _onCopyIntakeItem(
    IntakeEntity intakeEntity,
    TrackedDayEntity? trackedDayEntity,
    AddMealType? type,
  ) async {
    IntakeTypeEntity finalType;
    if (type == null) {
      finalType = intakeEntity.type;
    } else {
      finalType = type.getIntakeType();
    }
    await _mealDetailBloc.addIntake(
      context,
      intakeEntity.unit,
      intakeEntity.amount.toString(),
      finalType,
      intakeEntity.meal,
      DateTime.now(),
    );
    _diaryBloc.updateHomePage();
  }

  void _onCopyActivityItem(
    UserActivityEntity userActivityEntity,
    TrackedDayEntity? trackedDayEntity,
  ) async {
    final activity = userActivityEntity.physicalActivityEntity;
    // Logged by its energy (a Custom activity, or calories typed in): the
    // copy keeps that figure; a minutes estimate would come out as zero.
    if (userActivityEntity.loggedAsEnergy) {
      // Custom activities (#70) store the user-entered kcal directly — the
      // MET formula would just return zero for them, so we pass the saved
      // kcal figure through unchanged so a copied entry keeps its calories.
      final kcal =
          userActivityEntity.userKcal ?? userActivityEntity.burnedKcal;
      await _activityDetailBloc.persistActivity(
        kcal.toString(),
        kcal,
        activity,
        DateTime.now(),
        asEnergy: !activity.isCustom,
      );
    } else {
      final user = await locator<GetUserUsecase>().getUserData();
      final burnedKcal = METCalc.getTotalBurnedKcal(
        user,
        activity,
        userActivityEntity.duration,
      );
      await _activityDetailBloc.persistActivity(
        userActivityEntity.duration.toString(),
        burnedKcal,
        activity,
        DateTime.now(),
      );
    }
    _diaryBloc.updateHomePage();
  }

  void _onEditIntakeItem(
    BuildContext context,
    IntakeEntity intakeEntity,
    bool usesImperialUnits,
  ) => _editIntake(context, intakeEntity, usesImperialUnits);

  /// ⋮ → Edit on a Quick add entry: its name, calories and macros.
  void _onEditQuickAddItem(
    BuildContext context,
    IntakeEntity intakeEntity,
    bool usesImperialUnits,
  ) => _editIntake(
    context,
    intakeEntity,
    usesImperialUnits,
    quickAddForm: true,
  );

  Future<void> _editIntake(
    BuildContext context,
    IntakeEntity intakeEntity,
    bool usesImperialUnits, {
    bool quickAddForm = false,
  }) async {
    // The day the entry is listed under now: "today" can move on while
    // the dialog is open (#1360), and the row to adjust is this one.
    final day = _selectedDate;
    final edit = await openLoggedIntakeEditor(
      context,
      intakeEntity,
      day,
      usesImperialUnits,
      quickAddForm: quickAddForm,
    );
    if (edit != null) {
      await _calendarDayBloc.updateIntakeItem(
        intakeEntity.id,
        edit.toUpdateFields(),
        day,
      );
      _diaryBloc.add(const LoadDiaryYearEvent());
      _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
      _diaryBloc.updateHomePage();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).itemUpdatedSnackbar)),
        );
      }
    }
  }

  void _onEditActivityItem(
    BuildContext context,
    UserActivityEntity activityEntity,
  ) async {
    // As in _onEditIntakeItem: the entry's day, captured before the dialog.
    final day = _selectedDate;
    final newDuration = await showDialog<double>(
      context: context,
      builder: (context) =>
          EditActivityDialog(activityEntity: activityEntity),
    );
    if (newDuration != null) {
      await _calendarDayBloc.updateUserActivityItem(
        activityEntity,
        newDuration,
        day,
      );
      _diaryBloc.add(const LoadDiaryYearEvent());
      _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
      _diaryBloc.updateHomePage();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).itemUpdatedSnackbar)),
        );
      }
    }
  }

  void _onDateSelected(
    DateTime newDate,
    Map<String, TrackedDayEntity> trackedDaysMap,
  ) {
    setState(() {
      _pickedDate =
          DateUtils.isSameDay(newDate, _currentDate) ? null : newDate;
      _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
    });
    if (newDate.isAfter(_currentDate) && !DateUtils.isSameDay(newDate, _currentDate)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context).diaryFutureDateWarning)),
      );
    }
  }

  /// Keeps the day view on "today" when today moves under it, unless the
  /// user has picked a day of their own.
  void _followToday() {
    final today = _currentDate;
    final previous = _loadedToday;
    _loadedToday = today;
    if (previous == null || DateUtils.isSameDay(previous, today)) return;
    if (_pickedDate != null) {
      // The picked day may be the new today; stop treating it as picked.
      if (DateUtils.isSameDay(_pickedDate, today)) _pickedDate = null;
      return;
    }
    _calendarDayBloc.add(LoadCalendarDayEvent(today));
  }

  void _refreshPageOnDayChange() {
    // #139: refresh unconditionally on resume so any day-boundary
    // setting change while the app was backgrounded is picked up.
    // The cost is one extra LoadDiaryYearEvent (already cheap) plus a
    // single CalendarDay refresh; keeping the original isSameDay check
    // would miss the offset case entirely.
    _calendarDayBloc.add(LoadCalendarDayEvent(_selectedDate));
    _diaryBloc.add(const LoadDiaryYearEvent());
  }
}
