import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/profile_dbo.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/secure_app_storage_provider.dart';

final _log = Logger('ProfileBootstrap');

/// Resolves which profile is active at startup and opens its box-set.
///
/// On a fresh install — or the first launch after upgrading from a
/// single-user build — the registry is empty, so a default profile is
/// created with an empty box suffix. That empty suffix is the whole trick:
/// the default profile's boxes resolve to the original, unsuffixed names
/// already sitting on disk, so a long-time user's meals, weight history and
/// settings come across untouched, with nothing copied or migrated.
///
/// Must run after [HiveDBProvider.initHiveDB] (which opens the global
/// profile registry) and before any per-profile data is read.
Future<void> bootstrapActiveProfile(
  HiveDBProvider hiveDBProvider,
  SecureAppStorageProvider secureAppStorageProvider,
) async {
  final profileBox = hiveDBProvider.profileBox;

  if (profileBox.isEmpty) {
    _log.info('No profiles found — creating the default profile');
    final id = IdGenerator.getUniqueID();
    final defaultProfile = ProfileDBO(
      id: id,
      name: '',
      createdAt: DateTime.now(),
      boxSuffix: '',
    );
    await profileBox.put(id, defaultProfile);
    await secureAppStorageProvider.setActiveProfileId(id);
  }

  var activeId = await secureAppStorageProvider.getActiveProfileId();
  var activeProfile = activeId == null ? null : profileBox.get(activeId);

  // Pointer dangles (profile deleted, storage cleared, downgrade): fall
  // back to the first registered profile and repair the pointer.
  if (activeProfile == null) {
    activeProfile = profileBox.values.first;
    activeId = activeProfile.id;
    await secureAppStorageProvider.setActiveProfileId(activeId);
    _log.info('Active profile pointer was stale — fell back to $activeId');
  }

  if (!await secureAppStorageProvider.librariesSplit()) {
    await splitSharedLibraries(hiveDBProvider);
    await secureAppStorageProvider.setLibrariesSplit();
  }

  await hiveDBProvider.openProfileBoxes(
    activeProfile.id,
    activeProfile.boxSuffix,
  );
}

/// Custom meals, recipes and activity templates were shared by every profile
/// until 2.8.27. Gives each profile its own copy of them, so nobody misses
/// anything. The default profile, whose boxes have the original names, simply
/// keeps them.
///
/// Runs once, before any profile's boxes are open. Cut off halfway, it goes
/// on at the next start: a library is filled in one write, and one that has
/// anything in it is left alone.
Future<void> splitSharedLibraries(HiveDBProvider db) async {
  final suffixes = [
    for (final profile in db.profileBox.values)
      if (profile.boxSuffix.isNotEmpty) profile.boxSuffix,
  ];
  if (suffixes.isEmpty) return;
  await _copyLibrary<MealDBO>(
    db,
    HiveDBProvider.customMealBoxName,
    suffixes,
    (meal) => MealDBO.fromJson(_plain(meal.toJson())),
  );
  await _copyLibrary<RecipeDBO>(
    db,
    HiveDBProvider.recipeBoxName,
    suffixes,
    (recipe) => RecipeDBO.fromJson(_plain(recipe.toJson())),
  );
  await _copyLibrary<CustomActivityTemplateDBO>(
    db,
    HiveDBProvider.customActivityTemplateBoxName,
    suffixes,
    (template) => CustomActivityTemplateDBO.fromJson(_plain(template.toJson())),
  );
  _log.info('Gave ${suffixes.length} profiles libraries of their own');
}

/// A stored object belongs to its box, so the copies are new ones.
Map<String, dynamic> _plain(Map<String, dynamic> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

Future<void> _copyLibrary<T>(
  HiveDBProvider db,
  String name,
  List<String> suffixes,
  T Function(T) copy,
) async {
  final shared = await db.openScopedBox<T>(name, '');
  try {
    for (final suffix in suffixes) {
      final own = await db.openScopedBox<T>(name, suffix);
      if (own.isEmpty && shared.isNotEmpty) {
        await own.addAll([for (final item in shared.values) copy(item)]);
      }
      await db.closeScopedBox<T>(name, suffix);
    }
  } finally {
    await db.closeScopedBox<T>(name, '');
  }
}
