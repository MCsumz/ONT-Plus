import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_dbo.dart';
import 'package:opennutritracker/core/data/data_source/custom_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/favourite_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_dbo.dart';
import 'package:opennutritracker/core/data/data_source/user_data_source.dart';
import 'package:opennutritracker/core/data/data_source/water_intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/weight_log_data_source.dart';
import 'package:opennutritracker/core/data/dbo/fasting_session_dbo.dart';
import 'package:opennutritracker/core/data/dbo/favourite_meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/data/dbo/water_intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/custom_activity_template_repository.dart';
import 'package:opennutritracker/core/data/repository/favourite_meal_repository.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/data/repository/user_activity_repository.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/fasting/data/data_source/fasting_data_source.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/domain/sync_merge.dart';

import '../../helpers/fake_hive_db_provider.dart';

class _Intakes extends IntakeRepository {
  _Intakes() : super(IntakeDataSource(FakeHiveDBProvider()));

  @override
  Future<List<IntakeDBO>> getAllIntakesDBO() async => [];
}

class _Activities extends UserActivityRepository {
  _Activities() : super(UserActivityDataSource(FakeHiveDBProvider()));

  @override
  Future<List<UserActivityDBO>> getAllUserActivityDBO() async => [];
}

class _Weights extends WeightLogRepository {
  _Weights(this.entries) : super(WeightLogDataSource(FakeHiveDBProvider()));

  final List<WeightLogDBO> entries;

  @override
  Future<List<WeightLogDBO>> getAllEntriesDBO() async => entries;
}

class _Recipes extends RecipeRepository {
  _Recipes() : super(RecipeDataSource(FakeHiveDBProvider()));

  @override
  List<RecipeDBO> getAllRecipesDBO() => [];
}

class _Favourites extends FavouriteMealRepository {
  _Favourites()
    : super(
        FavouriteMealDataSource(FakeHiveDBProvider()),
        CustomMealDataSource(FakeHiveDBProvider()),
        RecipeDataSource(FakeHiveDBProvider()),
      );

  @override
  Future<List<FavouriteMealDBO>> getAllFavouritesDBO() async => [];
}

class _Templates extends CustomActivityTemplateRepository {
  _Templates() : super(CustomActivityTemplateDataSource(FakeHiveDBProvider()));

  @override
  Future<List<CustomActivityTemplateDBO>> allTemplateDBOs() async => [];
}

class _Water extends WaterIntakeDataSource {
  _Water(this.entries) : super(FakeHiveDBProvider());

  final List<WaterIntakeDBO> entries;

  @override
  Future<List<WaterIntakeDBO>> allEntries() async => entries;
}

class _Fasting extends FastingDataSource {
  _Fasting(this.sessions) : super(FakeHiveDBProvider());

  final List<FastingSessionDBO> sessions;

  @override
  Future<List<FastingSessionDBO>> allSessions() async => sessions;
}

class _CustomMeals extends CustomMealDataSource {
  _CustomMeals() : super(FakeHiveDBProvider());

  @override
  List<MealDBO> getAllCustomMeals() => [];
}

/// Before the first-time setup: no settings to record.
class _NoUser extends UserRepository {
  _NoUser() : super(UserDataSource(FakeHiveDBProvider()));

  @override
  Future<bool> hasUserData() async => false;
}

void main() {
  final weight = WeightLogDBO(date: DateTime(2026, 12, 19), weightKg: 72.4);
  final water = WaterIntakeDBO(
    id: 'w1',
    dateTime: DateTime(2026, 12, 19, 9),
    amountMl: 250,
  );
  final fast = FastingSessionDBO(
    id: 'f1',
    startedAt: DateTime(2026, 12, 18, 20),
    targetDurationMinutes: 16 * 60,
  );

  setUp(() {
    locator.registerSingleton<UserRepository>(_NoUser());
    locator.registerSingleton<IntakeRepository>(_Intakes());
    locator.registerSingleton<UserActivityRepository>(_Activities());
    locator.registerSingleton<WeightLogRepository>(_Weights([weight]));
    locator.registerSingleton<RecipeRepository>(_Recipes());
    locator.registerSingleton<FavouriteMealRepository>(_Favourites());
    locator.registerSingleton<CustomActivityTemplateRepository>(_Templates());
    locator.registerSingleton<WaterIntakeDataSource>(_Water([water]));
    locator.registerSingleton<FastingDataSource>(_Fasting([fast]));
    locator.registerSingleton<CustomMealDataSource>(_CustomMeals());
  });

  tearDown(() => locator.reset());

  // Every kind of entry is handled as a `_Collection<Object>`; reading a
  // collection's typed functions through that type used to fail Dart's
  // runtime check as soon as the kind had an entry — the first home server
  // sync on a phone with data stopped there.
  test('fingerprints every kind of entry this phone holds', () async {
    final dir = await Directory.systemTemp.createTemp('ont_engine');
    addTearDown(() => dir.delete(recursive: true));
    final engine = SyncEngine(store: SyncStore(rootDir: () async => dir));

    final base = await engine.localBase('lineage-1');

    expect(base.baseId, 'lineage-1');
    expect(
      base.collections.keys,
      containsAll(['weightLog', 'water', 'fasting']),
    );
    expect(base.collections['weightLog'], {
      '2026-12-19': syncFingerprint(weight.toJson()),
    });
    expect(base.collections['water'], {'w1': syncFingerprint(water.toJson())});
    expect(base.collections['fasting'], {'f1': syncFingerprint(fast.toJson())});
    expect(base.collections['intakes'], isEmpty);
  });
}
