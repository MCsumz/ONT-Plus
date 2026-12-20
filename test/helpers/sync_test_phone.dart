import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_dbo.dart';
import 'package:opennutritracker/core/data/data_source/custom_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/favourite_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/profile_data_source.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/data_source/tracked_day_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_dbo.dart';
import 'package:opennutritracker/core/data/data_source/user_data_source.dart';
import 'package:opennutritracker/core/data/data_source/water_intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/weight_log_data_source.dart';
import 'package:opennutritracker/core/data/dbo/config_dbo.dart';
import 'package:opennutritracker/core/data/dbo/fasting_session_dbo.dart';
import 'package:opennutritracker/core/data/dbo/favourite_meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/profile_dbo.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/data/dbo/tracked_day_dbo.dart';
import 'package:opennutritracker/core/data/dbo/user_dbo.dart';
import 'package:opennutritracker/core/data/dbo/water_intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/custom_activity_template_repository.dart';
import 'package:opennutritracker/core/data/repository/favourite_meal_repository.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/profile_repository.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/data/repository/tracked_day_repository.dart';
import 'package:opennutritracker/core/data/repository/user_activity_repository.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/fasting/data/data_source/fasting_data_source.dart';
import 'package:opennutritracker/features/settings/domain/full_backup_extras.dart';
import 'package:opennutritracker/features/settings/domain/usecase/export_data_usecase.dart';
import 'package:opennutritracker/features/sync/domain/sync_merge.dart';
import 'package:opennutritracker/features/sync/domain/sync_settings.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'fake_hive_db_provider.dart';

class _Documents extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Documents(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// One phone: its own database, files and profile (each install has its own
/// profile id, as a real second phone does).
class TestPhone {
  final FakeHiveDBProvider db;
  final Directory documents;
  final String profileId;

  TestPhone(this.db, this.documents, this.profileId);

  static Future<TestPhone> create(Directory root, String name) async {
    Future<Box<T>> open<T>(String box) => Hive.openBox<T>('${name}_$box');
    final profileId = 'profile-$name';
    final db = FakeHiveDBProvider(
      activeProfileId: profileId,
      configBox: await open<ConfigDBO>('config'),
      userBox: await open<UserDBO>('user'),
      weightLogBox: await open<WeightLogDBO>('weight'),
      profileBox: await open<ProfileDBO>('profile'),
      waterIntakeBox: await open<WaterIntakeDBO>('water'),
      fastingBox: await open<FastingSessionDBO>('fasting'),
      customMealBox: await open<MealDBO>('custom_meal'),
      intakeBox: await open<IntakeDBO>('intake'),
      userActivityBox: await open<UserActivityDBO>('activity'),
      trackedDayBox: await open<TrackedDayDBO>('tracked'),
      recipeBox: await open<RecipeDBO>('recipe'),
      customActivityTemplateBox: await open<CustomActivityTemplateDBO>(
        'template',
      ),
      favouriteMealBox: await open<FavouriteMealDBO>('favourite'),
    );
    final documents = Directory('${root.path}/$name')..createSync();
    final phone = TestPhone(db, documents, profileId);
    phone.use();
    await locator<UserRepository>().updateUserData(
      UserEntity(
        birthday: DateTime(1990, 5, 1),
        heightCM: 180,
        weightKG: 80,
        gender: UserGenderEntity.male,
        goal: UserWeightGoalEntity.loseWeight,
        pal: UserPALEntity.active,
      ),
    );
    await locator<UpdateProfileUsecase>().updateProfile(
      ProfileEntity(
        id: profileId,
        name: '',
        createdAt: DateTime(2026, 1, 1),
        boxSuffix: '',
      ),
    );
    return phone;
  }

  /// Points the app's services at this phone.
  void use() {
    locator.allowReassignment = true;
    final config = ConfigRepository(ConfigDataSource(db));
    final profiles = ProfileRepository(ProfileDataSource(db));
    locator.registerSingleton<UserRepository>(
      UserRepository(UserDataSource(db)),
    );
    locator.registerSingleton<ConfigRepository>(config);
    locator.registerSingleton<GetConfigUsecase>(GetConfigUsecase(config));
    locator.registerSingleton<AddConfigUsecase>(AddConfigUsecase(config));
    locator.registerSingleton<GetProfilesUsecase>(
      GetProfilesUsecase(profiles, db),
    );
    locator.registerSingleton<UpdateProfileUsecase>(
      UpdateProfileUsecase(profiles),
    );
    locator.registerSingleton<WeightLogRepository>(
      WeightLogRepository(WeightLogDataSource(db)),
    );
    locator.registerSingleton<WaterIntakeDataSource>(WaterIntakeDataSource(db));
    locator.registerSingleton<FastingDataSource>(FastingDataSource(db));
    locator.registerSingleton<CustomMealDataSource>(CustomMealDataSource(db));
    final customMeals = CustomMealDataSource(db);
    final recipes = RecipeDataSource(db);
    final favourites = FavouriteMealDataSource(db);
    final intakes = IntakeRepository(IntakeDataSource(db));
    final activities = UserActivityRepository(UserActivityDataSource(db));
    final days = TrackedDayRepository(TrackedDayDataSource(db));
    final templates = CustomActivityTemplateRepository(
      CustomActivityTemplateDataSource(db),
    );
    final recipeRepository = RecipeRepository(recipes);
    final favouriteRepository = FavouriteMealRepository(
      favourites,
      customMeals,
      recipes,
    );
    locator.registerSingleton<HiveDBProvider>(db);
    locator.registerSingleton<ConfigDataSource>(ConfigDataSource(db));
    locator.registerSingleton<IntakeRepository>(intakes);
    locator.registerSingleton<UserActivityRepository>(activities);
    locator.registerSingleton<TrackedDayRepository>(days);
    locator.registerSingleton<CustomActivityTemplateRepository>(templates);
    locator.registerSingleton<RecipeRepository>(recipeRepository);
    locator.registerSingleton<FavouriteMealDataSource>(favourites);
    locator.registerSingleton<FavouriteMealRepository>(favouriteRepository);
    locator.registerSingleton<ExportDataUsecase>(
      ExportDataUsecase(
        activities,
        intakes,
        days,
        recipeRepository,
        customMeals,
        locator<WeightLogRepository>(),
        templates,
        config,
        favouriteRepository,
        extras: const FullBackupExtras(),
      ),
    );
    PathProviderPlatform.instance = _Documents(documents.path);
  }

  /// What this phone sends: the backup extras and the settings item.
  Future<Archive> bundle() async {
    use();
    final archive = Archive();
    await const FullBackupExtras().addTo(archive);
    await const SyncSettings().addTo(archive);
    return archive;
  }

  Future<String> fingerprint() async {
    use();
    return syncFingerprint((await const SyncSettings().captureLocal())!.record);
  }
}
