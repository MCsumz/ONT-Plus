import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/tracked_day_data_source.dart';
import 'package:opennutritracker/core/data/dbo/tracked_day_dbo.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/tracked_day_repository.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_type_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_nutriments_dbo.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/core/utils/tracked_day_reconciler.dart';
import 'package:opennutritracker/features/sync/data/home_sync_change_watcher.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/domain/sync_settings.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../helpers/hive_test_setup.dart';
import '../../helpers/home_sync_test_server.dart';
import '../../helpers/sync_test_phone.dart';

const _passphrase = 'correct horse battery';

class _Keys implements HomeSyncKeyStore {
  HomeSyncKeys? keys;

  @override
  Future<void> clear() async => keys = null;

  @override
  Future<HomeSyncKeys?> read() async => keys;

  @override
  Future<void> write(HomeSyncKeys keys) async => this.keys = keys;
}

/// The real engine; [beforeSettingsSync] sends what 2.8.2 did.
class _Engine extends SyncEngine {
  bool beforeSettingsSync = false;

  /// Runs once the next bundle is built, while it is on its way.
  Future<void> Function()? whileSending;

  _Engine({super.store});

  @override
  Future<Uint8List> buildBundle({
    required String nextBaseId,
    Future<List<ArchiveFile>> Function(List<String> photoPaths)? photosApart,
  }) async {
    final bundle = await super.buildBundle(
      nextBaseId: nextBaseId,
      photosApart: photosApart,
    );
    final during = whileSending;
    whileSending = null;
    await during?.call();
    if (!beforeSettingsSync) return bundle;
    final archive = Archive();
    for (final file in ZipDecoder().decodeBytes(bundle).files) {
      if (file.name != SyncSettings.fileName) archive.addFile(file);
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }
}

/// A phone with the real engine, database and home sync.
class _SyncedPhone {
  final TestPhone phone;
  final _Engine engine;
  final HomeSync _sync;
  HomeSync get service => _sync;

  _SyncedPhone(this.phone, this.engine, this._sync);

  static Future<_SyncedPhone> create(
    Directory root,
    String name,
    int port,
  ) async {
    final phone = await TestPhone.create(root, name);
    Future<Directory> support() async =>
        Directory('${root.path}/$name-support')..createSync();
    final engine = _Engine(store: SyncStore(rootDir: support));
    final sync = HomeSync(
      engine: engine,
      settings: HomeSyncSettingsStore(rootDir: support, keys: _Keys()),
      deviceName: () async => name,
      changeDelay: const Duration(milliseconds: 300),
      serverCheckInterval: const Duration(milliseconds: 200),
      serverRetryInterval: const Duration(milliseconds: 400),
    );
    await sync.saveSettings(
      address: '127.0.0.1:$port',
      autoSync: true,
      passphrase: _passphrase,
    );
    // Phones of one person, all with the server's first diary.
    await sync.linkTo('');
    return _SyncedPhone(phone, engine, sync);
  }

  Future<HomeSyncOutcome> sync([HomeSyncMode mode = HomeSyncMode.sync]) async {
    phone.use();
    return (await _sync.sync(mode: mode)).outcome;
  }

  /// Starts watching for changes, as the Home page does.
  List<HomeSyncOutcome> watch() {
    final outcomes = <HomeSyncOutcome>[];
    final results = _sync.autoResults.listen((r) => outcomes.add(r.outcome));
    final watcher = HomeSyncChangeWatcher(
      phone.db,
      onChange: _sync.noteLocalChange,
    )..start();
    addTearDown(() async {
      watcher.stop();
      await results.cancel();
    });
    return outcomes;
  }

  Future<bool> phoneUnsynced() {
    phone.use();
    return engine.hasUnsyncedChanges();
  }

  Future<List<double>> weights() async {
    phone.use();
    final entries = await locator<WeightLogRepository>().getAllEntriesDBO();
    return [for (final entry in entries) entry.weightKg]..sort();
  }

  Future<void> setSplit(double carbs, double protein, double fat) async {
    phone.use();
    await locator<ConfigRepository>().setConfigGoalSettings(
      kcalAdjustment: null,
      carbGoalPct: carbs,
      proteinGoalPct: protein,
      fatGoalPct: fat,
      mealKcalSharesPct: null,
      dailyWaterGoalMl: null,
    );
  }

  Future<List<double?>> split() async {
    phone.use();
    final config = await locator<ConfigRepository>().getConfigDBO();
    return [
      config.userCarbGoalPct,
      config.userProteinGoalPct,
      config.userFatGoalPct,
    ];
  }

  Future<void> weighIn(DateTime day, double kg) async {
    phone.use();
    await locator<WeightLogRepository>().addAllEntries([
      WeightLogDBO(date: day, weightKg: kg),
    ]);
  }
}

/// Runs [onFirstRead] once, between a merge and its writes.
class _Days extends TrackedDayRepository {
  Future<void> Function()? onFirstRead;

  _Days(super.dataSource, this.onFirstRead);

  @override
  Future<List<TrackedDayDBO>> getAllTrackedDaysDBO() async {
    final once = onFirstRead;
    onFirstRead = null;
    await once?.call();
    return super.getAllTrackedDaysDBO();
  }
}

void main() {
  final hasPython =
      Process.runSync('python3', ['--version']).exitCode == 0 &&
      homeSyncServerScript.existsSync();

  group('settings of two phones', skip: !hasPython, () {
    late Directory root;
    late PathProviderPlatform originalPaths;
    late HomeSyncTestServer server;
    late _SyncedPhone first;
    late _SyncedPhone second;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('ont_two_phones');
      Hive.init(root.path);
      registerHiveAdaptersOnce();
      originalPaths = PathProviderPlatform.instance;
      server = await HomeSyncTestServer.start(_passphrase);
      first = await _SyncedPhone.create(root, 'first', server.port);
      second = await _SyncedPhone.create(root, 'second', server.port);
    });

    tearDown(() async {
      PathProviderPlatform.instance = originalPaths;
      await locator.reset();
      await Hive.close();
      await server.stop();
      await root.delete(recursive: true);
    });

    test('entries put in order by hand are so on the other phone', () async {
      Future<List<String>> lunch(_SyncedPhone phone) async {
        phone.phone.use();
        return [
          for (final i in await IntakeDataSource(
            phone.phone.db,
          ).getAllIntakesByDate(IntakeTypeDBO.lunch, DateTime(2026, 12, 18)))
            i.id,
        ];
      }

      first.phone.use();
      for (final id in ['soup', 'bread', 'apple']) {
        await first.phone.db.intakeBox.add(
          IntakeDBO(
            id: id,
            unit: 'g',
            amount: 100,
            type: IntakeTypeDBO.lunch,
            dateTime: DateTime(2026, 12, 18, 12),
            meal: MealDBO(
              code: id,
              name: id,
              brands: null,
              thumbnailImageUrl: null,
              mainImageUrl: null,
              url: null,
              mealQuantity: null,
              mealUnit: 'g',
              servingQuantity: null,
              servingUnit: null,
              servingSize: null,
              nutriments: MealNutrimentsDBO.fromJson(const {}),
              source: MealSourceDBO.custom,
            ),
          ),
        );
      }
      await first.sync();
      await second.sync();
      expect(await lunch(second), unorderedEquals(['soup', 'bread', 'apple']));

      second.phone.use();
      await IntakeDataSource(
        second.phone.db,
      ).arrange(['apple', 'soup', 'bread']);
      expect(await second.sync(), isNot(HomeSyncOutcome.upToDate));
      await first.sync();
      expect(await lunch(first), ['apple', 'soup', 'bread']);
      expect(await lunch(second), ['apple', 'soup', 'bread']);
      expect(await first.sync(), HomeSyncOutcome.upToDate);
    });

    test('two people on one server never see each other', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.setSplit(0.60, 0.15, 0.25);
      expect(await first.sync(), HomeSyncOutcome.uploaded);

      second.phone.use();
      await second.service.linkToNew();
      await second.weighIn(DateTime(2026, 12, 18), 62);
      await second.setSplit(0.40, 0.31, 0.29);
      expect(await second.sync(), HomeSyncOutcome.uploaded);
      expect(await first.sync(), HomeSyncOutcome.upToDate);
      expect(await second.sync(), HomeSyncOutcome.upToDate);

      expect(await first.weights(), [80]);
      expect(await second.weights(), [62]);
      expect(await first.split(), [0.60, 0.15, 0.25]);
      expect(await second.split(), [0.40, 0.31, 0.29]);
      first.phone.use();
      expect(first.service.status.serverUploads!.single.device, 'first');
      second.phone.use();
      expect(second.service.status.serverUploads!.single.device, 'second');
    });

    group('the profile picture', () {
      const picture = [1, 2, 3, 4, 5];

      Future<void> give(_SyncedPhone phone) async {
        phone.phone.use();
        final dir = await UserImageStorage.ensureDirectory(
          UserImageKind.profile,
        );
        final id = phone.phone.profileId;
        File('${dir.path}/$id.webp').writeAsBytesSync(picture);
        final active = locator<GetProfilesUsecase>().getActiveProfile()!;
        await locator<UpdateProfileUsecase>().updateProfile(
          ProfileEntity(
            id: id,
            name: active.name,
            createdAt: active.createdAt,
            boxSuffix: active.boxSuffix,
            imagePath: UserImageStorage.relativePathFor(
              UserImageKind.profile,
              id,
            ),
          ),
        );
      }

      Future<List<int>?> of(_SyncedPhone phone) async {
        phone.phone.use();
        final path =
            locator<GetProfilesUsecase>().getActiveProfile()!.imagePath;
        if (path == null) return null;
        return File(await UserImageStorage.absolutePath(path)).readAsBytes();
      }

      test('set later, it reaches the other phone and the list', () async {
        await first.sync();
        await second.sync();
        await give(first);
        expect(await first.service.syncChanges(), isNotNull);
        await second.sync();
        expect(await of(second), picture);
        final found = await second.service.serverProfiles();
        expect(found.profiles.single.picture, picture);
        expect(await first.sync(), HomeSyncOutcome.upToDate);
        expect(await second.sync(), HomeSyncOutcome.upToDate);
      });

      test('is not lost on joining a profile without one', () async {
        await first.sync();
        await give(second);
        await second.sync();
        expect(await of(second), picture);
        await first.sync();
        expect(await of(first), picture);
      });

      test('taken off on one, it goes on the other', () async {
        await give(first);
        await first.sync();
        await second.sync();
        expect(await of(second), picture);
        second.phone.use();
        final active = locator<GetProfilesUsecase>().getActiveProfile()!;
        await locator<UpdateProfileUsecase>().updateProfile(
          ProfileEntity(
            id: active.id,
            name: active.name,
            createdAt: active.createdAt,
            boxSuffix: active.boxSuffix,
          ),
        );
        await second.sync();
        await first.sync();
        expect(await of(first), isNull);
        final found = await first.service.serverProfiles();
        expect(found.profiles.single.picture, isNull);
      });
    });

    test('a phone not set up yet takes over the profile it chose', () async {
      first.phone.use();
      await locator<UpdateProfileUsecase>().updateProfile(
        ProfileEntity(
          id: first.phone.profileId,
          name: 'Anna',
          createdAt: DateTime(2026),
          boxSuffix: '',
        ),
      );
      await first.weighIn(DateTime(2026, 12, 18), 62);
      await first.setSplit(0.40, 0.31, 0.29);
      await first.sync();

      second.phone.use();
      await second.phone.db.userBox.clear();
      final found = await second.service.serverProfiles();
      expect(found.profiles.single.name, 'Anna');
      await second.service.linkTo(found.profiles.single.id);
      final result = await second.service.sync(receiving: true);
      expect(result.changedLocally, isTrue);
      expect(await locator<UserRepository>().hasUserData(), isTrue);
      expect(await second.weights(), [62]);
      expect(await second.split(), [0.40, 0.31, 0.29]);
      expect(locator<GetProfilesUsecase>().getActiveProfile()!.name, 'Anna');
      // Nothing of the empty phone went back.
      await first.sync();
      expect(await first.weights(), [62]);
    });

    group('deleted from the server', () {
      const id = 'anna';

      setUp(() async {
        for (final phone in [first, second]) {
          phone.phone.use();
          await phone.service.linkTo(id);
        }
        await first.weighIn(DateTime(2026, 12, 18), 62);
        await first.sync();
        await second.sync();
        first.phone.use();
      });

      Future<Map<String, dynamic>> stored() async {
        final run = await Process.run('python3', [
          homeSyncServerScript.path,
          'status',
          '--data',
          '${server.data.path}/store',
        ]);
        return jsonDecode(run.stdout as String) as Map<String, dynamic>;
      }

      Future<void> restore() async {
        final run = await Process.run('python3', [
          homeSyncServerScript.path,
          'restore-profile',
          id,
          '--data',
          '${server.data.path}/store',
        ]);
        expect(run.exitCode, 0, reason: '${run.stderr}');
      }

      test('no phone brings it back, and it can be restored', () async {
        await first.service.deleteFromServer(id);
        expect((await first.service.serverProfiles()).profiles, isEmpty);
        expect((await stored())['deleted'], contains(id));
        // Once more does no harm.
        await first.service.deleteFromServer(id);

        expect(await second.sync(), HomeSyncOutcome.deletedOnServer);
        expect((await second.service.serverProfiles()).profiles, isEmpty);
        // Nothing new was here: the backup is as it was.
        final version = ((await stored())['deleted'] as Map)[id]['version'];
        expect(await second.sync(), HomeSyncOutcome.deletedOnServer);
        expect(((await stored())['deleted'] as Map)[id]['version'], version);

        await restore();
        expect((await second.service.serverProfiles()).profiles.single.id, id);
        expect(await second.sync(), HomeSyncOutcome.upToDate);
        expect(await second.weights(), [62]);
      });

      test('what a phone had not sent joins the backup, once', () async {
        await first.service.deleteFromServer(id);
        final version =
            ((await stored())['deleted'] as Map)[id]['version'] as int;
        await second.weighIn(DateTime(2026, 12, 19), 63);
        for (var i = 0; i < 3; i++) {
          expect(await second.sync(), HomeSyncOutcome.deletedOnServer);
        }
        expect(
          ((await stored())['deleted'] as Map)[id]['version'],
          version + 1,
        );

        await restore();
        await first.sync();
        expect((await first.weights()).toSet(), {62, 63});
      });

      test('an open phone finds out by itself', () async {
        await first.service.deleteFromServer(id);
        second.phone.use();
        final heard = second.service.autoResults.first;
        await second.service.autoSync();
        expect((await heard).outcome, HomeSyncOutcome.deletedOnServer);
      });

      test('a backup that fails keeps the profile syncing', () async {
        await first.service.deleteFromServer(id);
        await second.weighIn(DateTime(2026, 12, 19), 63);
        // The server cannot write it.
        final folder = '${server.data.path}/store/deleted/$id';
        await Process.run('chmod', ['-R', 'a-w', folder]);
        addTearDown(() => Process.run('chmod', ['-R', 'u+w', folder]));
        expect(
          await second.sync(),
          isNot(HomeSyncOutcome.deletedOnServer),
        );
        await Process.run('chmod', ['-R', 'u+w', folder]);
        expect(await second.sync(), HomeSyncOutcome.deletedOnServer);
      });
    });

    test('the diary from before profiles cannot be deleted', () async {
      await first.sync();
      expect(HomeSync.canDeleteFromServer(''), isFalse);
      await expectLater(
        first.service.deleteFromServer(''),
        throwsA(isA<HomeSyncClientException>()),
      );
      expect((await first.service.serverProfiles()).profiles, hasLength(1));
    });

    // 2.8.3: the phone that first put its settings on the server did not
    // record them as synced, so at its next sync it took its own, unchanged
    // settings for the newer ones and overwrote everybody else's.
    test('the first uploader does not undo a later change', () async {
      await first.setSplit(0.60, 0.15, 0.25);
      await first.weighIn(DateTime(2026, 12, 18), 80);
      expect(await first.sync(), HomeSyncOutcome.uploaded);
      await second.sync();

      await second.setSplit(0.40, 0.31, 0.29);
      await second.sync();
      await first.sync();
      expect(await first.split(), [0.40, 0.31, 0.29]);
      await second.sync();
      expect(await second.split(), [0.40, 0.31, 0.29]);
    });

    test('nor does a phone that replaced the server', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.setSplit(0.60, 0.15, 0.25);
      await first.sync(HomeSyncMode.replaceServer);
      await second.sync();
      await second.setSplit(0.40, 0.31, 0.29);
      await second.sync();
      await first.sync();
      expect(await first.split(), [0.40, 0.31, 0.29]);
    });

    test('updating from a version without settings sync', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.setSplit(0.40, 0.31, 0.29);
      first.engine.beforeSettingsSync = true;
      await first.sync();

      // Making a phone match such a server brings the goals too.
      expect(
        await second.sync(HomeSyncMode.replaceLocal),
        HomeSyncOutcome.replacedLocal,
      );
      expect(await second.split(), [0.40, 0.31, 0.29]);

      // The first to update sends its settings; a change made elsewhere
      // after that stays.
      await second.sync();
      first.engine.beforeSettingsSync = false;
      await first.sync();
      await first.setSplit(0.45, 0.30, 0.25);
      await first.sync();
      await second.sync();
      expect(await second.split(), [0.45, 0.30, 0.25]);
      await first.sync();
      expect(await first.split(), [0.45, 0.30, 0.25]);
    });

    test('settings alone travel while the diary is still empty', () async {
      await first.sync();
      await second.sync();
      await second.setSplit(0.40, 0.31, 0.29);
      await second.sync();
      expect(await second.split(), [0.40, 0.31, 0.29]);
      await first.sync();
      expect(await first.split(), [0.40, 0.31, 0.29]);
    });

    for (final mode in [HomeSyncMode.sync, HomeSyncMode.replaceServer]) {
      test('an entry logged during an upload (${mode.name}) stays', () async {
        await first.weighIn(DateTime(2026, 12, 18), 80);
        first.engine.whileSending = () =>
            first.weighIn(DateTime(2026, 12, 19), 79);
        await first.sync(mode);
        await first.sync();
        await second.sync();
        for (final each in [first, second]) {
          each.phone.use();
          expect(
            await locator<WeightLogRepository>().getAllEntriesDBO(),
            hasLength(2),
          );
        }
      });
    }

    test('a change is sent by itself, once', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.sync();
      await second.sync();
      expect(await second.phoneUnsynced(), isFalse);
      final outcomes = first.watch();
      await first.weighIn(DateTime(2026, 12, 19), 79);
      await first.weighIn(DateTime(2026, 12, 20), 78);
      expect(await first.phoneUnsynced(), isTrue);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(outcomes, [HomeSyncOutcome.synced]);
      expect(await first.phoneUnsynced(), isFalse);

      // What a sync itself writes is nothing new to send.
      final received = second.watch();
      second.phone.use();
      await second.service.autoSync();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(received, [HomeSyncOutcome.synced]);
      expect(await second.weights(), [78, 79, 80]);
      expect(await second.phoneUnsynced(), isFalse);
    });

    test('a changed setting is sent by itself', () async {
      await first.sync();
      await second.sync();
      first.watch();
      await first.setSplit(0.40, 0.31, 0.29);
      await Future<void>.delayed(const Duration(seconds: 3));
      await second.sync();
      expect(await second.split(), [0.40, 0.31, 0.29]);
    });

    Future<int?> accent(_SyncedPhone phone) async {
      phone.phone.use();
      return (await locator<ConfigRepository>().getConfigDBO()).accentColor;
    }

    // Switching apps: one sends its change while the other, just opened,
    // has already fetched.
    Future<Map<String, dynamic>> record(_SyncedPhone phone) async {
      phone.phone.use();
      return (await const SyncSettings().captureLocal())!.record;
    }

    // Every synced setting, changed on its own as its screen does, reaches
    // the other phone with the automatic sync alone, in both directions.
    test(
      'each setting travels by itself, both ways',
      () async {
        AddConfigUsecase config() => locator<AddConfigUsecase>();
        Future<void> user(UserEntity Function(UserEntity) change) async {
          final users = locator<UserRepository>();
          await users.updateUserData(change(await users.getUserData()));
        }

        UserEntity copy(
          UserEntity u, {
          DateTime? birthday,
          double? heightCM,
          UserGenderEntity? gender,
          UserWeightGoalEntity? goal,
          UserPALEntity? pal,
          double? weekly,
          CaloriesProfileEntity? calories,
          double? target,
          bool? taper,
        }) => UserEntity(
          birthday: birthday ?? u.birthday,
          heightCM: heightCM ?? u.heightCM,
          weightKG: u.weightKG,
          gender: gender ?? u.gender,
          goal: goal ?? u.goal,
          pal: pal ?? u.pal,
          weeklyWeightGoalKg: weekly ?? u.weeklyWeightGoalKg,
          caloriesProfile: calories ?? u.caloriesProfile,
          targetWeightKg: target ?? u.targetWeightKg,
          caloriesTaperEnabled: taper ?? u.caloriesTaperEnabled,
        );
        Future<void> goals({
          double? kcal,
          double? carbs,
          double? protein,
          double? fat,
          Map<String, int>? shares,
          int? water,
        }) => locator<ConfigRepository>().setConfigGoalSettings(
          kcalAdjustment: kcal,
          carbGoalPct: carbs,
          proteinGoalPct: protein,
          fatGoalPct: fat,
          mealKcalSharesPct: shares,
          dailyWaterGoalMl: water,
        );
        final changes = <String, Future<void> Function()>{
          'preferences.appTheme': () =>
              config().setConfigAppTheme(AppThemeEntity.dark),
          'preferences.accentColor': () =>
              config().setConfigAccentColor(0xFF3366CC),
          'preferences.useMaterialYou': () =>
              config().setConfigUseMaterialYou(false),
          'preferences.usesKilojoules': () =>
              config().setConfigUsesKilojoules(true),
          'preferences.showActivityTracking': () =>
              config().setConfigShowActivityTracking(false),
          'preferences.showMealMacros': () =>
              config().setConfigShowMealMacros(false),
          'preferences.showMicronutrients': () =>
              config().setConfigShowMicronutrients(true),
          'preferences.defaultToRawFoodUnits': () =>
              config().setConfigDefaultToRawFoodUnits(true),
          'preferences.nutrientPanelVisibility': () =>
              config().setConfigNutrientPanelVisibility({'fiber': false}),
          'preferences.foodSourceToggles': () =>
              config().setConfigFoodSourceToggles({'fdc': false}),
          'preferences.diarySortPreferences': () =>
              config().setDiarySortPreference('lunch', 2),
          'preferences.scannerPortraitLock': () =>
              config().setConfigScannerPortraitLock(true),
          'preferences.dayStartOffsetHours': () => moveDayBoundary(
            locator<HiveDBProvider>(),
            locator<ConfigDataSource>(),
            3,
            30,
          ),
          'profile.usesImperialHeightUnits': () =>
              config().setConfigUsesImperialHeightUnits(true),
          'profile.bodyWeightUnit': () =>
              config().setConfigBodyWeightUnit(BodyWeightUnit.lb),
          'profile.usesImperialFoodUnits': () =>
              config().setConfigUsesImperialFoodUnits(true),
          'profile.birthday': () =>
              user((u) => copy(u, birthday: DateTime(1991, 2, 3))),
          'profile.heightCM': () => user((u) => copy(u, heightCM: 183)),
          'profile.gender': () =>
              user((u) => copy(u, gender: UserGenderEntity.female)),
          'profile.goal': () =>
              user((u) => copy(u, goal: UserWeightGoalEntity.gainWeight)),
          'profile.pal': () =>
              user((u) => copy(u, pal: UserPALEntity.sedentary)),
          'profile.caloriesProfile': () =>
              user((u) => copy(u, calories: CaloriesProfileEntity.values.last)),
          'profile.weeklyWeightGoalKg': () => user((u) => copy(u, weekly: 0.4)),
          'profile.targetWeightKg': () => user((u) => copy(u, target: 75)),
          'profile.caloriesTaperEnabled': () =>
              user((u) => copy(u, taper: true)),
          'goals.kcalAdjustment': () => goals(kcal: -300),
          'goals.carbGoalPct': () =>
              goals(kcal: -300, carbs: 0.4, protein: 0.31, fat: 0.29),
          'goals.dailyWaterGoalMl': () => goals(
            kcal: -300,
            carbs: 0.4,
            protein: 0.31,
            fat: 0.29,
            water: 2600,
          ),
          'goals.mealKcalSharesPct': () => goals(
            kcal: -300,
            carbs: 0.4,
            protein: 0.31,
            fat: 0.29,
            water: 2600,
            shares: {'breakfast': 20, 'lunch': 40, 'dinner': 30, 'snack': 10},
          ),
          'name': () async {
            final profile = locator<GetProfilesUsecase>().getActiveProfile()!;
            await locator<UpdateProfileUsecase>().updateProfile(
              ProfileEntity(
                id: profile.id,
                name: 'Marci',
                createdAt: profile.createdAt,
                boxSuffix: profile.boxSuffix,
              ),
            );
          },
        };
        Object? at(Map<String, dynamic> record, String path) {
          Object? value = record;
          for (final part in path.split('.')) {
            value = (value as Map?)?[part];
          }
          return value;
        }

        await first.weighIn(DateTime(2026, 12, 18), 80);
        await first.sync();
        await second.sync();
        first.watch();
        second.watch();
        var fromFirst = true;
        for (final MapEntry(key: path, value: change) in changes.entries) {
          final from = fromFirst ? first : second;
          final to = fromFirst ? second : first;
          fromFirst = !fromFirst;
          final before = at(await record(from), path);
          from.phone.use();
          await change();
          final after = at(await record(from), path);
          expect('$after', isNot('$before'), reason: '$path did not change');
          // Sent by itself, no sync asked for.
          for (var i = 0; i < 40 && await from.phoneUnsynced(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          expect(await from.phoneUnsynced(), isFalse, reason: '$path not sent');
          // The other phone is opened.
          to.phone.use();
          await to.service.autoSync();
          expect('${at(await record(to), path)}', '$after', reason: path);
          expect(await to.phoneUnsynced(), isFalse, reason: path);
          expect(await record(to), await record(from), reason: path);
        }
        // None of the record's settings was forgotten above.
        const covered = {
          'preferences.dayStartOffsetMinutes',
          'preferences.usesImperialUnits',
          'goals.proteinGoalPct',
          'goals.fatGoalPct',
          'goals.version',
          'profile.caloriesProfile',
          'avatar',
          'v',
        };
        final all = <String>{};
        for (final MapEntry(:key, :value) in (await record(first)).entries) {
          if (value is Map) {
            all.addAll([for (final inner in value.keys) '$key.$inner']);
          } else {
            all.add(key);
          }
        }
        expect(all.difference({...changes.keys, ...covered}), isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('two settings changed on two phones both stay', () async {
      await first.sync();
      await second.sync();
      first.phone.use();
      await locator<ConfigRepository>().setConfigAccentColor(0xFF3366CC);
      await second.setSplit(0.40, 0.31, 0.29);
      await first.sync();
      await second.sync();
      await first.sync();
      for (final phone in [first, second]) {
        expect(await accent(phone), 0xFF3366CC);
        expect(await phone.split(), [0.40, 0.31, 0.29]);
      }
    });

    // 2.8.5: a sync the system froze when the app was left still counted as
    // running on the way back, so opening the app did nothing.
    test('coming back syncs although an old sync hangs', () async {
      await first.sync();
      await second.sync();
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      silent.listen((_) {}); // Accepts and never answers.
      first.phone.use();
      await first.service.saveSettings(
        address: '127.0.0.1:${silent.port}',
        autoSync: true,
      );
      await locator<ConfigRepository>().setConfigAccentColor(0xFF3366CC);
      final frozen = first.service.sync();
      while (!first.service.running) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await first.service.saveSettings(
        address: '127.0.0.1:${server.port}',
        autoSync: true,
      );
      final back = await first.service.autoSync();
      expect((await frozen).outcome, HomeSyncOutcome.unreachable);
      expect(back?.outcome, HomeSyncOutcome.synced);
      await second.sync();
      expect(await accent(second), 0xFF3366CC);
    });

    test('an open phone picks up what is sent after it opened', () async {
      await first.sync();
      await second.sync();
      first.watch();
      first.phone.use();
      await locator<ConfigRepository>().setConfigAccentColor(0xFF3366CC);
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(await accent(second), isNull);

      final outcomes = second.watch();
      second.service.watchServer('test');
      addTearDown(() => second.service.stopWatchingServer('test'));
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(await accent(second), 0xFF3366CC);
      // Many checks, one sync: only a new version is fetched.
      expect(outcomes, [HomeSyncOutcome.synced]);
    });

    test('the last uploads are kept, and follow the server', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.sync();
      final uploads = first.service.status.serverUploads!;
      expect(uploads, hasLength(1));

      // The same version, listed anew: a server just updated.
      final file = File('${server.data.path}/store/state.json');
      final state = jsonDecode(file.readAsStringSync()) as Map;
      state['uploads'] = [
        ...state['uploads'] as List,
        ['2026-12-17T10:00:00+00:00', 'Earlier phone'],
      ];
      file.writeAsStringSync(jsonEncode(state));
      first.service.watchServer('test');
      addTearDown(() => first.service.stopWatchingServer('test'));
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(first.service.status.serverUploads, [
        uploads.single,
        HomeSyncUpload(DateTime.utc(2026, 12, 17, 10), 'Earlier phone'),
      ]);

      // Out of the server's reach they are still there.
      first.service.stopWatchingServer('test');
      await first.service.saveSettings(address: '127.0.0.1:1', autoSync: true);
      await first.sync();
      expect(first.service.status.serverUploads, hasLength(2));
    });

    test('an open phone catches up once the server is back', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.sync();
      final port = server.port;
      await first.service.saveSettings(address: '127.0.0.1:1', autoSync: true);
      await first.weighIn(DateTime(2026, 12, 19), 79);
      expect(
        (await first.service.syncChanges())?.outcome,
        HomeSyncOutcome.unreachable,
      );
      first.service.watchServer('test');
      addTearDown(() => first.service.stopWatchingServer('test'));
      await Future<void>.delayed(const Duration(seconds: 1));
      await first.service.saveSettings(
        address: '127.0.0.1:$port',
        autoSync: true,
      );
      await Future<void>.delayed(const Duration(seconds: 2));
      first.service.stopWatchingServer('test');
      expect(await first.phoneUnsynced(), isFalse);
      await second.sync();
      expect(await second.weights(), [79, 80]);
    });

    test('a sync asked for during another one follows it', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      final running = first.service.sync();
      while (!first.service.running) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final asked = await first.service.syncNow();
      expect((await running).outcome, HomeSyncOutcome.uploaded);
      expect(asked.outcome, HomeSyncOutcome.upToDate);
    });

    test('closing while the opening sync runs sends the change', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.sync();
      await first.weighIn(DateTime(2026, 12, 20), 78);
      first.engine.whileSending = () =>
          first.weighIn(DateTime(2026, 12, 19), 79);
      final opening = first.service.autoSync();
      while (!first.service.running) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final closing = await first.service.syncChanges();
      expect((await opening)?.outcome, isNotNull);
      expect(closing?.outcome, HomeSyncOutcome.synced);
      expect(await first.service.syncChanges(), isNull);
      await second.sync();
      expect(await second.weights(), [78, 79, 80]);
    });

    test('an entry edited during the merge keeps the edit', () async {
      final day = DateTime(2026, 12, 18);
      await first.weighIn(day, 80);
      await first.sync();
      await second.sync();
      await second.weighIn(day, 70);
      await second.sync();

      first.phone.use();
      locator.registerSingleton<TrackedDayRepository>(
        _Days(TrackedDayDataSource(first.phone.db), () async {
          await locator<WeightLogRepository>().addAllEntries([
            WeightLogDBO(date: day, weightKg: 81),
          ]);
        }),
      );
      await first.service.sync();
      expect(await first.weights(), [81]);
      await first.sync();
      await second.sync();
      expect(await second.weights(), [81]);
      expect(await first.weights(), [81]);
    });

    group('photos', () {
      // Like a real photo, it does not compress.
      final random = Random(1);
      final photo = List.generate(60000, (_) => random.nextInt(256));

      Future<void> logWithPhoto(_SyncedPhone phone, String id) async {
        phone.phone.use();
        final dir = Directory('${phone.phone.documents.path}/meal_images')
          ..createSync(recursive: true);
        File('${dir.path}/$id.webp').writeAsBytesSync([...photo, id.length]);
        await locator<IntakeRepository>().addIntake(
          IntakeEntity.fromIntakeDBO(
            IntakeDBO(
              id: id,
              unit: 'g',
              amount: 100,
              type: IntakeTypeDBO.lunch,
              meal: MealDBO(
                code: id,
                name: 'Plate $id',
                brands: null,
                thumbnailImageUrl: null,
                mainImageUrl: null,
                url: null,
                mealQuantity: '100',
                mealUnit: 'g',
                servingQuantity: null,
                servingUnit: 'g',
                servingSize: null,
                nutriments: MealNutrimentsDBO(
                  energyKcal100: 100,
                  carbohydrates100: 10,
                  fat100: 2,
                  proteins100: 5,
                  sugars100: null,
                  saturatedFat100: null,
                  fiber100: null,
                ),
                source: MealSourceDBO.custom,
                localImagePath: 'meal_images/$id.webp',
                dataVersion: 1,
              ),
              dateTime: DateTime(2026, 12, 18, 12),
            ),
          ),
        );
      }

      File photoOn(_SyncedPhone phone, String id) =>
          File('${phone.phone.documents.path}/meal_images/$id.webp');

      test('travel apart from the diary, once', () async {
        await logWithPhoto(first, 'lunch');
        await first.sync();
        expect(server.photos(), hasLength(1));
        expect(server.bundleSize(), lessThan(photo.length));

        await second.sync();
        expect(photoOn(second, 'lunch').readAsBytesSync(), [...photo, 5]);

        // Sent once: another change leaves the stored photo as it was.
        final stored = File(
          '${server.data.path}/store/photos/${server.photos().single}',
        );
        final before = stored.lastModifiedSync();
        await second.weighIn(DateTime(2026, 12, 19), 79);
        await second.sync();
        await first.sync();
        expect(stored.lastModifiedSync(), before);
        expect(server.photos(), hasLength(1));
      });

      test('a photo that replaced another reaches the other phone', () async {
        // As the custom food and recipe screens store a picked photo.
        Future<void> pickPhoto(int marker) async {
          first.phone.use();
          final picked = File('${first.phone.documents.path}/picked.jpg')
            ..writeAsBytesSync([...photo, marker]);
          final path = await UserImageStorage.importFrom(
            kind: UserImageKind.meal,
            ownerId: UserImageStorage.newOwnerId('lunch'),
            sourcePath: picked.path,
          );
          await locator<IntakeRepository>().updateIntake('lunch', {
            'localImagePath': path,
          });
        }

        Future<List<int>> shownOnSecond() async {
          second.phone.use();
          final lunch = await locator<IntakeRepository>().getIntakeById(
            'lunch',
          );
          return File(
            await UserImageStorage.absolutePath(lunch!.meal.localImagePath!),
          ).readAsBytesSync();
        }

        await logWithPhoto(first, 'lunch');
        await pickPhoto(1);
        await first.sync();
        await second.sync();
        expect(await shownOnSecond(), [...photo, 1]);

        await pickPhoto(2);
        await first.sync();
        await second.sync();
        expect(await shownOnSecond(), [...photo, 2]);
      });

      test('the server lets go of photos no version uses', () async {
        await server.stop();
        server = await HomeSyncTestServer.start(
          _passphrase,
          photoGraceSeconds: 0,
        );
        for (final phone in [first, second]) {
          phone.phone.use();
          await phone.service.saveSettings(
            address: '127.0.0.1:${server.port}',
            autoSync: true,
          );
        }
        await logWithPhoto(first, 'lunch');
        await first.sync();
        first.phone.use();
        await locator<IntakeRepository>().deleteIntake(
          IntakeEntity.fromIntakeDBO(
            (await locator<IntakeRepository>().getAllIntakesDBO()).single,
          ),
        );
        await first.sync();
        expect(server.photos(), hasLength(1), reason: 'history still has it');
        for (var day = 1; day <= 11; day++) {
          await first.weighIn(DateTime(2026, 11, day), 80);
          await first.sync();
        }
        expect(server.photos(), isEmpty);
      });

      test('an older server gets them inside the diary', () async {
        await server.stop();
        server = await HomeSyncTestServer.start(
          _passphrase,
          script: File('test/fixtures/home_sync_server_without_photos.py'),
        );
        for (final phone in [first, second]) {
          phone.phone.use();
          await phone.service.saveSettings(
            address: '127.0.0.1:${server.port}',
            autoSync: true,
          );
        }
        await logWithPhoto(first, 'lunch');
        await first.sync();
        expect(server.bundleSize(), greaterThan(photo.length ~/ 2));
        await second.sync();
        expect(photoOn(second, 'lunch').readAsBytesSync(), [...photo, 5]);
      });
    });

    test('a joining phone takes the settings and adds its entries', () async {
      await first.setSplit(0.40, 0.31, 0.29);
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.sync();
      await second.setSplit(0.60, 0.15, 0.25);
      await second.weighIn(DateTime(2026, 12, 19), 79);
      await second.sync();
      expect(await second.split(), [0.40, 0.31, 0.29]);
      await first.sync();
      expect(await first.split(), [0.40, 0.31, 0.29]);
      first.phone.use();
      expect(
        await locator<WeightLogRepository>().getAllEntriesDBO(),
        hasLength(2),
      );
      expect(await first.sync(), HomeSyncOutcome.upToDate);
      expect(await second.sync(), HomeSyncOutcome.upToDate);
    });
  });
}
