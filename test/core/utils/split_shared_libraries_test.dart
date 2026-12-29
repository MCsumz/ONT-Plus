import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_nutriments_dbo.dart';
import 'package:opennutritracker/core/data/dbo/profile_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/switch_profile_usecase.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/profile_bootstrap.dart';
import 'package:opennutritracker/core/utils/secure_app_storage_provider.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/profile_switch_guard.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

MealDBO _meal(String name) => MealDBO(
  code: name,
  name: name,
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
);

/// The real database, as an ONT+ from before 2.8.27 left it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late HiveDBProvider db;
  final storage = SecureAppStorageProvider();
  late ProfileDBO first;
  late ProfileDBO second;

  setUp(() async {
    first = ProfileDBO(
      id: 'first',
      name: 'Marcell',
      createdAt: DateTime(2026),
      boxSuffix: '',
    );
    second = ProfileDBO(
      id: 'second',
      name: 'Anna',
      createdAt: DateTime(2026, 2),
      boxSuffix: 'second',
    );
    dir = Directory.systemTemp.createTempSync('ont_split');
    PathProviderPlatform.instance = _Paths(dir.path);
    FlutterSecureStorage.setMockInitialValues({});
    db = HiveDBProvider();
    await db.initHiveDB(Uint8List.fromList(List.filled(32, 7)));
    await db.profileBox.put(first.id, first);
    await storage.setActiveProfileId(first.id);
  });

  tearDown(() async {
    await Hive.close();
    await locator.reset();
    dir.deleteSync(recursive: true);
  });

  Future<void> sharedLibraries() async {
    final meals = await db.openScopedBox<MealDBO>(
      HiveDBProvider.customMealBoxName,
      '',
    );
    await meals.addAll([_meal('soup'), _meal('bread')]);
    await db.closeScopedBox<MealDBO>(HiveDBProvider.customMealBoxName, '');
    final templates = await db.openScopedBox<CustomActivityTemplateDBO>(
      HiveDBProvider.customActivityTemplateBoxName,
      '',
    );
    await templates.add(
      CustomActivityTemplateDBO('Gym', 300),
    );
    await db.closeScopedBox<CustomActivityTemplateDBO>(
      HiveDBProvider.customActivityTemplateBoxName,
      '',
    );
  }

  List<String?> meals() => [for (final m in db.customMealBox.values) m.name];

  test('everybody keeps the shared foods, from then on their own', () async {
    await db.profileBox.put(second.id, second);
    await sharedLibraries();
    await bootstrapActiveProfile(db, storage);
    expect(meals(), ['soup', 'bread']);

    await db.customMealBox.deleteAt(0);
    await db.switchProfile(second.id, second.boxSuffix);
    expect(meals(), ['soup', 'bread'], reason: 'not deleted from hers');
    expect(db.customActivityTemplateBox.values.single.name, 'Gym');

    await db.customMealBox.clear();
    await db.switchProfile(first.id, first.boxSuffix);
    expect(meals(), ['bread']);
  });

  test('it happens once: an emptied library stays empty', () async {
    await db.profileBox.put(second.id, second);
    await sharedLibraries();
    await bootstrapActiveProfile(db, storage);
    await db.switchProfile(second.id, second.boxSuffix);
    await db.customMealBox.clear();
    await bootstrapActiveProfile(db, storage);
    await db.switchProfile(second.id, second.boxSuffix);
    expect(meals(), isEmpty);
  });

  test('a new profile starts with an empty library', () async {
    await sharedLibraries();
    await bootstrapActiveProfile(db, storage);
    await db.profileBox.put(second.id, second);
    await db.switchProfile(second.id, second.boxSuffix);
    expect(meals(), isEmpty);
  });

  test('each profile has its own theme and units', () async {
    await db.profileBox.put(second.id, second);
    await bootstrapActiveProfile(db, storage);
    final source = ConfigDataSource(db);
    final repository = ConfigRepository(source);
    final add = AddConfigUsecase(repository);
    locator
      ..registerSingleton<HiveDBProvider>(db)
      ..registerSingleton<ConfigDataSource>(source)
      ..registerSingleton<GetConfigUsecase>(GetConfigUsecase(repository))
      ..registerSingleton<AddConfigUsecase>(add);
    await source.initializeConfig();
    final switcher = SwitchProfileUsecase(
      db,
      storage,
      source,
      hooks: ProfileSwitchGuard(HomeSync()),
    );
    final his = ProfileEntity.fromProfileDBO(first);
    final hers = ProfileEntity.fromProfileDBO(second);

    await add.setConfigAppTheme(AppThemeEntity.dark);
    await add.setConfigUsesKilojoules(true);
    await source.setConfigDayStartOffset(3, 30);
    await switcher.switchProfile(hers);
    await add.setConfigAppTheme(AppThemeEntity.light);
    await add.setConfigUsesKilojoules(false);
    await source.setConfigDayStartOffset(0, 0);

    await switcher.switchProfile(his);
    var config = await repository.getConfig();
    expect(config.appTheme, AppThemeEntity.dark);
    expect(config.usesKilojoules, isTrue);
    expect((config.dayStartOffsetHours, config.dayStartOffsetMinutes), (3, 30));
    expect(
      (await repository.getConfigDBO()).trackedDaysOffsetMinutes,
      210,
      reason: 'his rows are keyed by his boundary',
    );

    await switcher.switchProfile(hers);
    config = await repository.getConfig();
    expect(config.appTheme, AppThemeEntity.light);
    expect(config.usesKilojoules, isFalse);
    expect(config.dayStartOffsetHours, 0);
  });
}
