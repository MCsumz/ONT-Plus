import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/water_intake_data_source.dart';
import 'package:opennutritracker/core/data/dbo/fasting_session_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/water_intake_dbo.dart';
import 'package:opennutritracker/features/fasting/data/data_source/fasting_data_source.dart';
import 'package:opennutritracker/core/data/data_source/profile_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_data_source.dart';
import 'package:opennutritracker/core/data/data_source/weight_log_data_source.dart';
import 'package:opennutritracker/core/data/dbo/config_dbo.dart';
import 'package:opennutritracker/core/data/dbo/profile_dbo.dart';
import 'package:opennutritracker/core/data/dbo/user_dbo.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/profile_repository.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/settings/domain/full_backup_extras.dart';
import 'package:opennutritracker/features/sync/domain/sync_merge.dart';
import 'package:opennutritracker/features/sync/domain/sync_settings.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../helpers/fake_hive_db_provider.dart';
import '../../helpers/hive_test_setup.dart';

class _Documents extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Documents(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// One phone: its own database, files and profile (each install has its own
/// profile id, as a real second phone does).
class _Phone {
  final FakeHiveDBProvider db;
  final Directory documents;
  final String profileId;

  _Phone(this.db, this.documents, this.profileId);

  static Future<_Phone> create(Directory root, String name) async {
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
    );
    final documents = Directory('${root.path}/$name')..createSync();
    final phone = _Phone(db, documents, profileId);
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

void main() {
  late Directory root;
  late PathProviderPlatform originalPaths;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ont_sync_settings');
    Hive.init(root.path);
    registerHiveAdaptersOnce();
    originalPaths = PathProviderPlatform.instance;
  });

  tearDown(() async {
    PathProviderPlatform.instance = originalPaths;
    await locator.reset();
    await Hive.close();
    await root.delete(recursive: true);
  });

  test('name, picture, settings, goals and profile reach the other '
      'phone', () async {
    final a = await _Phone.create(root, 'a');
    final b = await _Phone.create(root, 'b');
    expect(await a.fingerprint(), await b.fingerprint());

    // Phone A: a name and picture, dark theme, an accent, kJ, a calorie
    // adjustment, a new height.
    a.use();
    final picture = File('${root.path}/me.webp')
      ..writeAsBytesSync(Uint8List.fromList(List.generate(500, (i) => i % 7)));
    final dir = await UserImageStorage.ensureDirectory(UserImageKind.profile);
    picture.copySync('${dir.path}/${a.profileId}.webp');
    await locator<UpdateProfileUsecase>().updateProfile(
      ProfileEntity(
        id: a.profileId,
        name: 'Marci',
        imagePath: UserImageStorage.relativePathFor(
          UserImageKind.profile,
          a.profileId,
        ),
        createdAt: DateTime(2026, 1, 1),
        boxSuffix: '',
      ),
    );
    final config = locator<AddConfigUsecase>();
    await config.setConfigAppTheme(AppThemeEntity.dark);
    await config.setConfigAccentColor(0xFF2E7D32);
    await config.setConfigUsesKilojoules(true);
    await locator<ConfigRepository>().setConfigGoalSettings(
      kcalAdjustment: -300,
      carbGoalPct: null,
      proteinGoalPct: null,
      fatGoalPct: null,
      mealKcalSharesPct: null,
      dailyWaterGoalMl: 2500,
    );
    final user = await locator<UserRepository>().getUserData();
    await locator<UserRepository>().updateUserData(
      UserEntity(
        birthday: user.birthday,
        heightCM: 183,
        weightKG: user.weightKG,
        gender: user.gender,
        goal: user.goal,
        pal: user.pal,
      ),
    );
    expect(await a.fingerprint(), isNot(await b.fingerprint()));

    // Phone B takes A's settings item.
    final fromA = await a.bundle();
    final record = SyncSettings.readRemote(fromA)!;
    b.use();
    await const SyncSettings().apply(record, fromA);

    final profile = locator<GetProfilesUsecase>().getActiveProfile()!;
    expect(profile.id, b.profileId, reason: 'B keeps its own profile');
    expect(profile.name, 'Marci');
    expect(profile.imagePath, startsWith('profile_images/${b.profileId}_'));
    final stored = File(
      await UserImageStorage.absolutePath(profile.imagePath!),
    );
    expect(stored.readAsBytesSync(), picture.readAsBytesSync());
    final applied = await locator<GetConfigUsecase>().getConfig();
    expect(applied.appTheme, AppThemeEntity.dark);
    expect(applied.accentColor, 0xFF2E7D32);
    expect(applied.usesKilojoules, isTrue);
    expect(applied.userKcalAdjustment, -300);
    expect(applied.dailyWaterGoalMl, 2500);
    expect((await locator<UserRepository>().getUserData()).heightCM, 183);

    // Both now hold the same settings: the next sync has nothing to do.
    expect(await b.fingerprint(), await a.fingerprint());
  });

  test('the weight stays with the newest weigh-in on each phone', () async {
    final a = await _Phone.create(root, 'a');
    final b = await _Phone.create(root, 'b');
    b.use();
    await locator<WeightLogRepository>().addAllEntries([
      WeightLogDBO(date: DateTime(2026, 12, 20), weightKg: 77.5),
    ]);
    // A weighs in differently; its profile weight alone is no change.
    a.use();
    final user = await locator<UserRepository>().getUserData();
    await locator<UserRepository>().updateUserData(
      UserEntity(
        birthday: user.birthday,
        heightCM: user.heightCM,
        weightKG: 90,
        gender: user.gender,
        goal: user.goal,
        pal: user.pal,
      ),
    );
    expect(await a.fingerprint(), await b.fingerprint());

    final fromA = await a.bundle();
    b.use();
    await const SyncSettings().apply(SyncSettings.readRemote(fromA)!, fromA);
    expect((await locator<UserRepository>().getUserData()).weightKG, 77.5);
  });

  test('a picture removed on one phone goes on the other', () async {
    final a = await _Phone.create(root, 'a');
    final b = await _Phone.create(root, 'b');
    b.use();
    final dir = await UserImageStorage.ensureDirectory(UserImageKind.profile);
    File('${dir.path}/${b.profileId}.webp').writeAsBytesSync([1, 2, 3]);
    final path = UserImageStorage.relativePathFor(
      UserImageKind.profile,
      b.profileId,
    );
    await locator<UpdateProfileUsecase>().updateProfile(
      ProfileEntity(
        id: b.profileId,
        name: '',
        imagePath: path,
        createdAt: DateTime(2026, 1, 1),
        boxSuffix: '',
      ),
    );

    final fromA = await a.bundle();
    expect(fromA.findFile(SyncSettings.avatarFileName), isNull);
    b.use();
    await const SyncSettings().apply(SyncSettings.readRemote(fromA)!, fromA);
    expect(locator<GetProfilesUsecase>().getActiveProfile()!.imagePath, isNull);
    expect(File('${dir.path}/${b.profileId}.webp').existsSync(), isFalse);
  });
}
