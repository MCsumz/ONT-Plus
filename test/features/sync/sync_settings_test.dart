import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/sync/domain/sync_settings.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../helpers/hive_test_setup.dart';
import '../../helpers/sync_test_phone.dart';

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
    final a = await TestPhone.create(root, 'a');
    final b = await TestPhone.create(root, 'b');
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
    final a = await TestPhone.create(root, 'a');
    final b = await TestPhone.create(root, 'b');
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
    final a = await TestPhone.create(root, 'a');
    final b = await TestPhone.create(root, 'b');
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
