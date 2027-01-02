import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/data/dbo/config_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/water_intake_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_user_activity_usecase.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_labels.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_snapshot.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_writer.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';

import '../../../../fixture/user_entity_fixtures.dart';
import '../../../../helpers/fake_hive_db_provider.dart';
import '../../../../helpers/hive_test_setup.dart';

/// Today's intake, read meal by meal. [duringLoad] runs at the first read,
/// standing in for whatever happens while the load is still reading.
class _Intake extends Fake implements GetIntakeUsecase {
  final void Function() duringLoad;

  _Intake(this.duringLoad);

  @override
  Future<List<IntakeEntity>> getTodayBreakfastIntake({
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async {
    duringLoad();
    return [];
  }

  @override
  Future<List<IntakeEntity>> getTodayLunchIntake({
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];

  @override
  Future<List<IntakeEntity>> getTodayDinnerIntake({
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];

  @override
  Future<List<IntakeEntity>> getTodaySnackIntake({
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];

  // Home reads the day it shows, today included, by day.
  @override
  Future<List<IntakeEntity>> getBreakfastIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async {
    duringLoad();
    return [];
  }

  @override
  Future<List<IntakeEntity>> getLunchIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];

  @override
  Future<List<IntakeEntity>> getDinnerIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];

  @override
  Future<List<IntakeEntity>> getSnackIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];
}

class _NoActivities extends Fake implements GetUserActivityUsecase {
  @override
  Future<List<UserActivityEntity>> getTodayUserActivity({
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];

  @override
  Future<List<UserActivityEntity>> getUserActivityByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];
}

class _NoWater extends Fake implements GetWaterIntakeUsecase {
  @override
  Future<List<WaterIntakeEntity>> getTodayEntries({
    required int dayStartOffsetTotalMinutes,
  }) async => [];

  @override
  Future<List<WaterIntakeEntity>> getEntriesForDay(
    DateTime logicalDayStart, {
    required int dayStartOffsetTotalMinutes,
  }) async => [];
}

class _User extends Fake implements GetUserUsecase {
  @override
  Future<UserEntity> getUserData() async =>
      UserEntityFixtures.youngSedentaryMaleWantingToMaintainWeight;
}

class _KcalGoal extends Fake implements GetKcalGoalUsecase {
  @override
  Future<double> getKcalGoal({
    UserEntity? userEntity,
    double? totalKcalActivitiesParam,
    double? kcalUserAdjustment,
    DateTime? day,
  }) async => 2000;
}

class _MacroGoal extends Fake implements GetMacroGoalUsecase {
  @override
  Future<double> getCarbsGoal(double totalCalorieGoal) async => 0;

  @override
  Future<double> getFatsGoal(double totalCalorieGoal) async => 0;

  @override
  Future<double> getProteinsGoal(double totalCalorieGoal) async => 0;
}

/// Drops a write from before a clear, as [HomeWidgetCalorieStore] does.
class _RecordingStore implements CalorieWidgetStore {
  final written = <CalorieWidgetSnapshot>[];

  @override
  int generation = 0;

  @override
  Future<void> write(
    CalorieWidgetSnapshot snapshot,
    CalorieWidgetLabels labels, {
    int? generation,
  }) async {
    if (generation != null && generation != this.generation) return;
    written.add(snapshot);
  }

  @override
  Future<void> clear() async => generation++;

  @override
  Future<void> relabel(S s) async {}
}

void main() {
  setUpAll(registerHiveAdaptersOnce);

  tearDown(() => DayBoundaryCalc.clock = DateTime.now);

  var boxTag = 0;

  /// A Home whose load runs [duringLoad] at its first intake read.
  Future<HomeBloc> home(
    CalorieWidgetStore store, {
    void Function()? duringLoad,
    DateTime Function()? clock,
  }) async {
    final db = FakeHiveDBProvider(
      configBox: await Hive.openBox<ConfigDBO>(
        'home_widget_config_${boxTag++}',
        bytes: Uint8List(0),
      ),
    );
    final configs = ConfigDataSource(db);
    await configs.initializeConfig();
    await configs.setConfigDayStartOffsetHours(4);
    final configRepository = ConfigRepository(configs);

    final bloc = HomeBloc(
      GetConfigUsecase(configRepository),
      AddConfigUsecase(configRepository),
      _Intake(duringLoad ?? () {}),
      _UnusedDeleteIntakeUsecase(),
      _UnusedUpdateIntakeUsecase(),
      _NoActivities(),
      _UnusedDeleteUserActivityUsecase(),
      _UnusedAddTrackedDayUsecase(),
      _KcalGoal(),
      _MacroGoal(),
      _UnusedUpdateUserActivityUsecase(),
      _User(),
      _NoWater(),
      _UnusedAddWaterIntakeUsecase(),
      _UnusedDeleteWaterIntakeUsecase(),
      calorieWidgetStore: store,
      getTrackedDayUsecase: _NoTrackedDay(),
      clock: clock,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<void> load(HomeBloc bloc) async {
    bloc.add(const LoadItemsEvent());
    // A reload that changes nothing emits no new state (Home refreshes
    // without a spinner in between), so wait for the load itself to run
    // through rather than for a state.
    await pumpEventQueue(times: 200);
    expect(bloc.state, isA<HomeLoadedState>());
  }

  test('a load that crosses the day boundary stamps the widget with the day '
      'it read, not the one it finished in', () async {
    // Starts at 03:59:59 under a 04:00 boundary, still reading at 04:00.
    DayBoundaryCalc.clock = () => DateTime(2026, 10, 5, 3, 59, 59);
    final store = _RecordingStore();
    final bloc = await home(
      store,
      duringLoad: () =>
          DayBoundaryCalc.clock = () => DateTime(2026, 10, 5, 4, 0, 1),
    );

    await load(bloc);

    final snapshot = store.written.single;
    expect(snapshot.dayId, '2026-10-04');
    expect(
      snapshot.isCurrentAt(DayBoundaryCalc.clock()),
      isFalse,
      reason: 'the extension must expire it, not show it as the 5th',
    );
  });

  test('a load that read its figures before the widget was cleared does '
      'not write them back', () async {
    // An empty-profile switch or a delete-all clearing the widget while
    // Home is still reading the outgoing profile's totals.
    final store = _RecordingStore();
    var cleared = false;
    final bloc = await home(
      store,
      duringLoad: () {
        if (cleared) return;
        cleared = true;
        unawaited(store.clear());
      },
    );

    await load(bloc);
    expect(store.written, isEmpty);

    await load(bloc);
    expect(store.written, hasLength(1), reason: 'the next load still writes');
  });

  // Home stays on the day being browsed through short trips out of the
  // app — the camera, the photo picker, a permission prompt — so adding to
  // another day does not land back on today; a long absence returns it.
  group('coming back to the app', () {
    late DateTime now;
    final yesterday = DateTime(2026, 10, 4);

    Future<HomeBloc> browsingYesterday() async {
      DayBoundaryCalc.clock = () => DateTime(2026, 10, 5, 13);
      now = DateTime(2026, 10, 5, 13);
      final bloc = await home(_RecordingStore(), clock: () => now);
      await load(bloc);
      bloc.add(ChangeHomeDayEvent(yesterday));
      await pumpEventQueue(times: 200);
      expect(bloc.viewedDay, yesterday);
      return bloc;
    }

    Future<void> resume(HomeBloc bloc) async {
      bloc.appResumed();
      await pumpEventQueue(times: 200);
    }

    test('after a short trip, Home is still on the day browsed', () async {
      final bloc = await browsingYesterday();

      bloc.appBackgrounded();
      now = now.add(const Duration(minutes: 5));
      await resume(bloc);

      expect(bloc.viewedDay, yesterday);
      expect((bloc.state as HomeLoadedState).viewedDay, yesterday);
      expect((bloc.state as HomeLoadedState).isToday, isFalse);
    });

    test('a prompt over the app (never backgrounded) keeps the day', () async {
      final bloc = await browsingYesterday();

      now = now.add(const Duration(hours: 2));
      await resume(bloc);

      expect(bloc.viewedDay, yesterday);
    });

    test('after a long absence, Home is back on today', () async {
      final bloc = await browsingYesterday();

      bloc.appBackgrounded();
      now = now.add(HomeBloc.returnToTodayAfter);
      await resume(bloc);

      expect(bloc.viewedDay, isNull);
      expect((bloc.state as HomeLoadedState).isToday, isTrue);
    });

    test('only the latest absence counts', () async {
      final bloc = await browsingYesterday();

      bloc.appBackgrounded();
      now = now.add(const Duration(minutes: 1));
      await resume(bloc);
      now = now.add(const Duration(hours: 1));
      bloc.appBackgrounded();
      now = now.add(const Duration(minutes: 1));
      await resume(bloc);

      expect(bloc.viewedDay, yesterday);
    });
  });
}

class _NoTrackedDay extends Fake implements GetTrackedDayUsecase {
  @override
  Future<TrackedDayEntity?> getTrackedDay(DateTime day) async => null;
}

class _UnusedDeleteIntakeUsecase extends Fake implements DeleteIntakeUsecase {}

class _UnusedUpdateIntakeUsecase extends Fake implements UpdateIntakeUsecase {}

class _UnusedDeleteUserActivityUsecase extends Fake implements DeleteUserActivityUsecase {}

class _UnusedAddTrackedDayUsecase extends Fake implements AddTrackedDayUsecase {}

class _UnusedUpdateUserActivityUsecase extends Fake implements UpdateUserActivityUsecase {}

class _UnusedAddWaterIntakeUsecase extends Fake implements AddWaterIntakeUsecase {}

class _UnusedDeleteWaterIntakeUsecase extends Fake implements DeleteWaterIntakeUsecase {}
