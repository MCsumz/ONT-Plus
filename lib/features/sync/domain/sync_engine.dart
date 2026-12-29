import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:opennutritracker/features/settings/domain/full_backup_extras.dart';
import 'package:opennutritracker/features/fasting/data/data_source/fasting_data_source.dart';
import 'package:opennutritracker/core/data/dbo/water_intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/fasting_session_dbo.dart';
import 'package:opennutritracker/core/data/data_source/water_intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_dbo.dart';
import 'package:opennutritracker/core/data/data_source/favourite_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_dbo.dart';
import 'package:opennutritracker/core/data/dbo/favourite_meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/data/dbo/tracked_day_dbo.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/custom_activity_template_repository.dart';
import 'package:opennutritracker/core/data/repository/favourite_meal_repository.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/data/repository/tracked_day_repository.dart';
import 'package:opennutritracker/core/data/repository/user_activity_repository.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/utils/extensions.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';
import 'package:opennutritracker/core/utils/tracked_day_reconciler.dart';
import 'package:opennutritracker/core/utils/url_const.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/settings/domain/goal_settings_backup.dart';
import 'package:opennutritracker/features/settings/domain/tracked_day_boundary_record.dart';
import 'package:opennutritracker/features/settings/domain/usecase/export_data_usecase.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/export_import_bloc.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/sync_merge.dart';
import 'package:opennutritracker/features/sync/domain/sync_profile.dart';
import 'package:opennutritracker/features/sync/domain/sync_settings.dart';

/// What a sync changed on this phone.
class SyncSummary {
  final int added;
  final int updated;
  final int removed;
  final int conflicts;
  final bool firstSync;
  final bool profileReceived;

  /// A home server sync only: the base to store once the server has taken
  /// the merged data — not before, or a push the server turned down would
  /// read this phone's own unsent entries as deleted there next time.
  final SyncBaseRecord? pendingBase;

  /// A home server sync only: the server already holds every entry as
  /// merged, so there is nothing to send back.
  final bool remoteMatchesMerge;

  /// The profile, app settings, goals, name or picture changed here.
  final bool settingsChanged;

  const SyncSummary({
    required this.added,
    required this.updated,
    required this.removed,
    required this.conflicts,
    required this.firstSync,
    required this.profileReceived,
    this.pendingBase,
    this.remoteMatchesMerge = false,
    this.settingsChanged = false,
  });

  bool get changedLocally =>
      added + updated + removed > 0 || profileReceived || settingsChanged;
}

/// Merging with the home server rather than with another phone: the
/// server's data is the other side, its lineage the base id.
class SyncServerLink {
  /// Changes each time the server's data is replaced wholesale, so a base
  /// from before that is not taken for a common past.
  final String lineage;

  /// Make this phone match the server: its entries, profile and settings
  /// replace this phone's.
  final bool replaceLocal;

  const SyncServerLink({required this.lineage, this.replaceLocal = false});

  /// The partner id the server's base is stored under.
  static const partnerId = 'home-server';
}

/// Why a sync could not be applied, in words the screen can show.
enum SyncFailure {
  /// This phone is new (no profile yet) and the other phone sent none.
  noProfileAnywhere,

  /// The bundle is not one this build understands.
  unreadableBundle,

  /// The profile was switched while the sync ran.
  profileSwitched,

  /// The home server holds no entries, so there is nothing to replace this
  /// phone's with.
  serverEmpty,
}

class SyncException implements Exception {
  final SyncFailure reason;
  const SyncException(this.reason);

  @override
  String toString() => 'SyncException($reason)';
}

/// Settings a brand-new phone needs when it takes the other phone's
/// profile instead of running the first-time setup.
class SyncOnboarding {
  final bool acceptedDataCollection;
  const SyncOnboarding({required this.acceptedDataCollection});
}

/// One kind of entry the sync merges: how it is read, identified, written
/// and removed. The JSON is what the regular export writes, so a bundle is
/// an export archive.
class _Collection<T> {
  final String key;
  final String fileName;
  final String Function(T) idOf;
  final Map<String, dynamic> Function(T) toJson;
  final T Function(Map<String, dynamic>) fromJson;
  final Future<List<T>> Function() readLocal;
  final Future<void> Function(List<T>) upsert;
  final Future<void> Function(T) delete;

  const _Collection({
    required this.key,
    required this.fileName,
    required this.idOf,
    required this.toJson,
    required this.fromJson,
    required this.readLocal,
    required this.upsert,
    required this.delete,
  });

  // The function fields above take a [T]. Every collection is handled as a
  // `_Collection<Object>`, and reading such a field through that type fails
  // Dart's runtime check ("'(IntakeDBO) => …' is not a subtype of
  // '(Object) => …'"), so code outside this class goes through these.
  Map<String, dynamic> jsonOf(Object item) => toJson(item as T);

  Future<void> upsertJson(Iterable<Map<String, dynamic>> records) =>
      upsert([for (final json in records) fromJson(json)]);

  Future<void> deleteItem(Object item) => delete(item as T);

  Future<Map<String, T>> localById() async => {
    for (final item in await readLocal())
      if (idOf(item).trim().isNotEmpty) idOf(item): item,
  };

  /// The remote entries, or null when the bundle has no file for this kind
  /// — then it is left alone rather than read as "everything deleted".
  SyncRecords? remoteRecords(Archive archive) {
    final file = archive.findFile(fileName);
    if (file == null) return null;
    final list = jsonDecode(utf8.decode(file.content as List<int>)) as List;
    final records = <String, Map<String, dynamic>>{};
    for (final raw in list) {
      final json = (raw as Map).cast<String, dynamic>();
      final id = idOf(fromJson(json));
      if (id.trim().isEmpty) continue;
      records[id] = json;
    }
    return records;
  }
}

/// Zips [archive] on a background isolate. Only the files' bytes cross
/// over, so whatever else an [ArchiveFile] may hold stays here.
Future<Uint8List> zipInBackground(Archive archive) {
  final files = [
    for (final file in archive.files)
      if (file.isFile) (file.name, file.content as List<int>),
  ];
  return Isolate.run(() {
    final archive = Archive();
    for (final (name, bytes) in files) {
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  });
}

/// Unzips [bundle] on a background isolate, every file read out in full,
/// so nothing is left to inflate here.
Future<Archive> unzipInBackground(Uint8List bundle) async {
  final files = await Isolate.run(
    () => [
      for (final file in ZipDecoder().decodeBytes(bundle).files)
        if (file.isFile) (file.name, Uint8List.fromList(file.content)),
    ],
  );
  final archive = Archive();
  for (final (name, bytes) in files) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }
  return archive;
}

/// Builds this phone's sync bundle and merges the other phone's into it.
class SyncEngine {
  static const _metaFileName = 'sync_meta.json';
  static const formatVersion = 1;

  final SyncStore store;

  SyncEngine({SyncStore? store}) : store = store ?? SyncStore();

  String get _profileId =>
      locator<GetProfilesUsecase>().getActiveProfile()?.id ?? 'default';

  /// The profile this phone is using now.
  String get activeProfileId => _profileId;

  /// The fingerprints of everything on this phone now, as a base: what the
  /// server holds once this phone's own bundle is all it has.
  Future<SyncBaseRecord> localBase(String baseId) async {
    final settings = await const SyncSettings().captureLocal();
    final records = <String, SyncRecords>{
      for (final collection in _collections)
        collection.key: {
          for (final MapEntry(:key, :value)
              in (await collection.localById()).entries)
            key: collection.jsonOf(value),
        },
    };
    return SyncBaseRecord(baseId, {
      ...await syncFingerprintsInBackground(records),
      if (settings != null) SyncSettings.key: _settingsBase(settings.record),
    });
  }

  /// Whether anything on this phone differs from what it and the home
  /// server agreed on at their last sync: an entry or a setting added,
  /// changed or removed since. A phone that never synced has.
  Future<bool> hasUnsyncedChanges() async {
    final stored = await store.readBase(_profileId, SyncServerLink.partnerId);
    if (stored == null) return true;
    final now = await localBase(stored.baseId);
    for (final kind in {...now.collections.keys, ...stored.collections.keys}) {
      if (!_samePrints(
        now.collections[kind] ?? const {},
        stored.collections[kind] ?? const {},
      )) {
        return true;
      }
    }
    return false;
  }

  static SyncBase _settingsBase(Map<String, dynamic> record) =>
      SyncSettingsMerge.baseOf(record);

  /// The lineage of the server data this phone last agreed on.
  Future<String?> serverLineage() async =>
      (await store.readBase(_profileId, SyncServerLink.partnerId))?.baseId;

  /// Stores the base of a home server sync the server has accepted.
  Future<void> storeServerBase(SyncBaseRecord base) =>
      store.writeBase(_profileId, SyncServerLink.partnerId, base);

  /// Forgets the home server's base of [profileId]: its next sync adds what
  /// is missing on either side and deletes nothing.
  Future<void> forgetServerBase(String profileId) => store.writeBase(
    profileId,
    SyncServerLink.partnerId,
    const SyncBaseRecord('', {}),
  );

  List<_Collection<Object>> get _collections {
    final intakes = locator<IntakeRepository>();
    final activities = locator<UserActivityRepository>();
    final weights = locator<WeightLogRepository>();
    final recipes = locator<RecipeRepository>();
    final favourites = locator<FavouriteMealRepository>();
    final templates = locator<CustomActivityTemplateRepository>();
    final water = locator<WaterIntakeDataSource>();
    final fasting = locator<FastingDataSource>();
    final customMeals = locator<CustomMealDataSource>();
    return [
      _Collection<IntakeDBO>(
        key: 'intakes',
        fileName: ExportImportBloc.userIntakeJsonFileName,
        idOf: (d) => d.id,
        toJson: (d) => d.toJson(),
        fromJson: IntakeDBO.fromJson,
        readLocal: intakes.getAllIntakesDBO,
        upsert: intakes.upsertAllIntakeDBOs,
        delete: (d) => intakes.deleteIntake(IntakeEntity.fromIntakeDBO(d)),
      ),
      _Collection<UserActivityDBO>(
        key: 'activities',
        fileName: ExportImportBloc.userActivityJsonFileName,
        idOf: (d) => d.id,
        toJson: (d) => d.toJson(),
        fromJson: UserActivityDBO.fromJson,
        readLocal: activities.getAllUserActivityDBO,
        upsert: activities.upsertAllUserActivityDBOs,
        delete: (d) => activities.deleteUserActivity(
          UserActivityEntity.fromUserActivityDBO(d),
        ),
      ),
      _Collection<WeightLogDBO>(
        key: 'weightLog',
        fileName: ExportImportBloc.weightLogJsonFileName,
        idOf: (d) => d.date.toParsedDay(),
        toJson: (d) => d.toJson(),
        fromJson: WeightLogDBO.fromJson,
        readLocal: weights.getAllEntriesDBO,
        upsert: weights.addAllEntries,
        delete: (d) => weights.deleteEntry(d.date),
      ),
      _Collection<RecipeDBO>(
        key: 'recipes',
        fileName: ExportImportBloc.recipeJsonFileName,
        idOf: (d) => d.id,
        toJson: (d) => d.toJson(),
        fromJson: RecipeDBO.fromJson,
        readLocal: () async => recipes.getAllRecipesDBO(),
        upsert: recipes.addAllRecipeDBOs,
        delete: (d) => recipes.deleteRecipe(d.id),
      ),
      _Collection<FavouriteMealDBO>(
        key: 'favourites',
        fileName: ExportImportBloc.favouriteJsonFileName,
        idOf: (d) => d.mealKey,
        toJson: (d) => d.toJson(),
        fromJson: FavouriteMealDBO.fromJson,
        readLocal: favourites.getAllFavouritesDBO,
        upsert: favourites.addAllFavouriteDBOs,
        delete: (d) =>
            locator<FavouriteMealDataSource>().deleteFavourite(d.mealKey),
      ),
      _Collection<CustomActivityTemplateDBO>(
        key: 'activityTemplates',
        fileName: ExportImportBloc.customActivityTemplateJsonFileName,
        idOf: (d) => d.name,
        toJson: (d) => d.toJson(),
        fromJson: CustomActivityTemplateDBO.fromJson,
        readLocal: templates.allTemplateDBOs,
        upsert: templates.upsertAllTemplateDBOs,
        delete: (d) => templates.deleteTemplate(d.name),
      ),
      _Collection<WaterIntakeDBO>(
        key: 'water',
        fileName: FullBackupExtras.waterFileName,
        idOf: (d) => d.id,
        toJson: (d) => d.toJson(),
        fromJson: WaterIntakeDBO.fromJson,
        readLocal: water.allEntries,
        upsert: water.addAllEntries,
        delete: (d) => water.deleteEntry(d.id),
      ),
      _Collection<FastingSessionDBO>(
        key: 'fasting',
        fileName: FullBackupExtras.fastingFileName,
        idOf: (d) => d.id,
        toJson: (d) => d.toJson(),
        fromJson: FastingSessionDBO.fromJson,
        readLocal: fasting.allSessions,
        upsert: (sessions) async {
          for (final session in sessions) {
            await fasting.updateSession(session);
          }
        },
        delete: (d) => FullBackupExtras.deleteFastingSession(d.id),
      ),
      _Collection<MealDBO>(
        key: 'customMeals',
        fileName: FullBackupExtras.customMealsFileName,
        idOf: (d) => d.code ?? d.name ?? '',
        toJson: (d) => d.toJson(),
        fromJson: MealDBO.fromJson,
        readLocal: () async => customMeals.getAllCustomMeals(),
        upsert: (meals) async {
          for (final meal in meals) {
            await customMeals.saveCustomMeal(meal);
          }
        },
        delete: (d) => customMeals.deleteCustomMeal(d.code ?? d.name ?? ''),
      ),
    ].cast<_Collection<Object>>();
  }

  /// This phone's data as a zip: the regular JSON export, its body profile
  /// and the sync bookkeeping the other phone needs.
  ///
  /// With [photosApart] the photos stay out of the bundle: it gets their
  /// paths and returns what to add in their place (the home server keeps
  /// photos apart).
  Future<Uint8List> buildBundle({
    required String nextBaseId,
    Future<List<ArchiveFile>> Function(List<String> photoPaths)? photosApart,
  }) async {
    final photoPaths = photosApart == null ? null : <String>[];
    final archive = await locator<ExportDataUsecase>().assembleArchive(
      format: ExportFormat.json,
      userActivityJsonFileName: ExportImportBloc.userActivityJsonFileName,
      userIntakeJsonFileName: ExportImportBloc.userIntakeJsonFileName,
      trackedDayJsonFileName: ExportImportBloc.trackedDayJsonFileName,
      recipeJsonFileName: ExportImportBloc.recipeJsonFileName,
      weightLogJsonFileName: ExportImportBloc.weightLogJsonFileName,
      customActivityTemplateJsonFileName:
          ExportImportBloc.customActivityTemplateJsonFileName,
      goalSettingsJsonFileName: ExportImportBloc.goalSettingsJsonFileName,
      favouriteJsonFileName: ExportImportBloc.favouriteJsonFileName,
      userImagePathsInstead: photoPaths,
    );
    if (photosApart != null) {
      for (final file in await photosApart(photoPaths!)) {
        archive.addFile(file);
      }
    }

    void addJson(String name, Object json) {
      final bytes = utf8.encode(jsonEncode(json));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    // The profile, preferences, water, fasting and custom foods come with
    // the export itself (FullBackupExtras); the settings as one synced item
    // (name and picture included) are added here.
    await const SyncSettings().addTo(archive);
    addJson(_metaFileName, {
      'v': formatVersion,
      'device': await store.deviceId(),
      'bases': await store.baseIdsFor(_profileId),
      'nextBase': nextBaseId,
    });
    return zipInBackground(archive);
  }

  /// Merges [remoteBundle] into this phone and records the new base. Both
  /// phones call this with each other's bundle; the host's `nextBase` id
  /// becomes the shared base id.
  ///
  /// With [server], [remoteBundle] is the home server's data: the base is
  /// the one kept for the server (valid while its lineage holds), a
  /// conflict goes to this phone once it shares that base and to the
  /// server on a first sync, and the new base is handed back in the summary
  /// instead of stored (see [SyncSummary.pendingBase]).
  Future<SyncSummary> apply(
    Uint8List remoteBundle, {
    required bool localIsHost,
    required String localNextBaseId,
    SyncOnboarding? onboarding,
    SyncServerLink? server,
  }) async {
    final startedOn = ProfileStamp.now();
    final Archive archive;
    final Map<String, dynamic> meta;
    try {
      archive = await unzipInBackground(remoteBundle);
      final metaFile = archive.findFile(_metaFileName);
      meta =
          jsonDecode(utf8.decode(metaFile!.content as List<int>))
              as Map<String, dynamic>;
      if ((meta['v'] as int) > formatVersion) {
        throw const SyncException(SyncFailure.unreadableBundle);
      }
    } on SyncException {
      rethrow;
    } catch (_) {
      throw const SyncException(SyncFailure.unreadableBundle);
    }

    final profileId = _profileId;
    final localDevice = await store.deviceId();
    final remoteDevice = server != null
        ? SyncServerLink.partnerId
        : meta['device'] as String;
    final remoteBases = (meta['bases'] as Map? ?? {}).cast<String, String>();
    final sharedBaseId = server != null
        ? server.lineage
        : localIsHost
        ? localNextBaseId
        : meta['nextBase'] as String;

    // The stored base counts only if both phones hold the same one;
    // otherwise (a reinstall, a sync that failed half-way) this sync is a
    // union and deletes nothing. With the server, it counts while the
    // server's data is the same lineage it was taken from.
    final stored = await store.readBase(profileId, remoteDevice);
    final baseAgreed = server != null
        ? stored != null && stored.baseId == server.lineage
        : stored != null && remoteBases[localDevice] == stored.baseId;

    final remoteProfileFile = archive.findFile(SyncProfile.fileName);
    final remoteProfile = remoteProfileFile == null
        ? null
        : SyncProfile.fromJson(
            jsonDecode(utf8.decode(remoteProfileFile.content as List<int>))
                as Map<String, dynamic>,
          );
    final users = locator<UserRepository>();
    final hasLocalUser = await users.hasUserData();
    if (!hasLocalUser && remoteProfile == null) {
      throw const SyncException(SyncFailure.noProfileAnywhere);
    }

    // Decide every change before writing any.
    final collections = _collections;
    final plans =
        <
          ({
            _Collection<Object> collection,
            Map<String, Object> local,
            SyncMergeResult result,
            SyncRecords? remote,
          })
        >[];
    var remoteIsEmpty = true;
    final remoteByCollection = <String, SyncRecords?>{};
    for (final collection in collections) {
      final records = collection.remoteRecords(archive);
      remoteByCollection[collection.key] = records;
      if (records != null && records.isNotEmpty) remoteIsEmpty = false;
    }
    final replaceLocal = server?.replaceLocal ?? false;
    // Replacing this phone with an empty server would wipe it.
    if (replaceLocal && remoteIsEmpty) {
      throw const SyncException(SyncFailure.serverEmpty);
    }
    // A phone that sends nothing at all has been wiped or is new; never
    // let that delete everything here.
    final useBase = baseAgreed && !remoteIsEmpty;
    final merging = <(_Collection<Object>, Map<String, Object>, SyncRecords)>[];
    final inputs = <SyncMergeInput>[];
    for (final collection in collections) {
      final remote = remoteByCollection[collection.key];
      if (remote == null) continue;
      final local = await collection.localById();
      merging.add((collection, local, remote));
      inputs.add((
        local: {
          for (final MapEntry(:key, :value) in local.entries)
            key: collection.jsonOf(value),
        },
        remote: remote,
        // Replacing this phone: everything here counts as unchanged since
        // the base, so the server's version of each entry wins and what
        // the server does not have goes.
        localIsBase: replaceLocal,
        base: useBase ? stored.collections[collection.key] : null,
        // With the server: once this phone shares a base with it, this
        // phone's newer edit wins a clash. On a first sync (a new phone, a
        // reinstall, a server that was replaced) the server's copy wins —
        // the server holds the diary everyone agreed on, and a phone that
        // just went through onboarding must not overwrite, say, today's
        // weigh-in with the one it was set up with.
        localIsHost: server != null ? !replaceLocal && useBase : localIsHost,
      ));
    }
    // Hashing and comparing thousands of entries happens off the screen's
    // thread; reading and writing them stays here, with the database.
    final results = await mergeSyncRecordsInBackground(inputs);
    for (var i = 0; i < merging.length; i++) {
      final (collection, local, remote) = merging[i];
      plans.add((
        collection: collection,
        local: local,
        result: results[i],
        remote: remote,
      ));
    }

    final remoteRows = _decodeList(
      archive,
      ExportImportBloc.trackedDayJsonFileName,
      TrackedDayDBO.fromJson,
    );
    final remoteActivities = _decodeList(
      archive,
      ExportImportBloc.userActivityJsonFileName,
      UserActivityDBO.fromJson,
    );
    final boundaryFile = archive.findFile(
      TrackedDayBoundaryRecord.jsonFileName,
    );
    final remoteKeyedBy = boundaryFile == null
        ? null
        : TrackedDayBoundaryRecord.fromJson(
            utf8.decode(boundaryFile.content as List<int>),
          );

    // The profile and settings, merged one by one like the entries.
    const settings = SyncSettings();
    final remoteSettings = SyncSettings.readRemote(archive);
    final localSettings = await settings.captureLocal();
    SyncSettingsMerge? settingsPlan;
    // Unlike the entries' base, this one holds for an empty diary too:
    // settings are sent whether or not anything was logged.
    final settingsBase = baseAgreed
        ? stored.collections[SyncSettings.key]
        : null;
    if (remoteSettings != null && localSettings != null) {
      settingsPlan = SyncSettingsMerge.merge(
        local: localSettings.record,
        remote: remoteSettings,
        base: replaceLocal ? _settingsBase(localSettings.record) : settingsBase,
        // Settings this phone never synced give way to the server's, even
        // when its entries were synced before (by a version without
        // settings sync).
        localWins: server != null
            ? !replaceLocal && settingsBase != null
            : localIsHost,
      );
    }

    final latestWeightBefore = await _latestWeightDate();

    final applied = await withTrackedDayLockOnProfile(() async {
      final localRowKeys = {
        for (final row
            in await locator<TrackedDayRepository>().getAllTrackedDaysDBO())
          row.day.toParsedDay(),
      };
      // Days only the other phone has rows for come with their goals.
      final newRows = [
        for (final row in remoteRows)
          if (!localRowKeys.contains(row.day.toParsedDay())) row,
      ];

      Future<void> write() async {
        for (final plan in plans) {
          final collection = plan.collection;
          final touched = {...plan.result.upserts.keys, ...plan.result.deletes};
          if (touched.isEmpty) continue;
          // The merge ran beside the screen, so an entry may have been
          // edited or removed here meanwhile. That one is left as it is:
          // it now differs from the base, so the next sync carries it over
          // as this phone's change.
          final editedMeanwhile = <String>{};
          if (!replaceLocal) {
            final now = await collection.localById();
            for (final id in touched) {
              final item = now[id];
              final print = item == null
                  ? null
                  : syncFingerprint(collection.jsonOf(item));
              if (print != plan.result.localPrints[id]) editedMeanwhile.add(id);
            }
          }
          final upserts = [
            for (final MapEntry(:key, :value) in plan.result.upserts.entries)
              if (!editedMeanwhile.contains(key)) value,
          ];
          if (upserts.isNotEmpty) await collection.upsertJson(upserts);
          for (final id in plan.result.deletes) {
            if (editedMeanwhile.contains(id)) continue;
            final local = plan.local[id];
            if (local != null) await collection.deleteItem(local);
          }
        }
        if (newRows.isNotEmpty) {
          await locator<TrackedDayRepository>().addAllTrackedDays(newRows);
        }
      }

      await restoreTrackedDays(
        locator<HiveDBProvider>(),
        locator<ConfigDataSource>(),
        write: write,
        importedDayKeys: {for (final row in newRows) row.day.toParsedDay()},
        importedActivities: remoteActivities,
        keyedByOffsetMinutes: remoteKeyedBy,
      );
      await _writeImages(archive);
      return true;
    }, startedOn: startedOn);
    if (applied == null) {
      throw const SyncException(SyncFailure.profileSwitched);
    }

    var profileReceived = false;
    var settingsChanged = false;
    if (!hasLocalUser && remoteProfile != null) {
      await _takeProfile(remoteProfile, archive, onboarding);
      profileReceived = true;
      if (remoteSettings != null) {
        await settings.apply(remoteSettings, archive);
        settingsChanged = true;
      }
    } else if (settingsPlan != null) {
      await _followNewerWeight(latestWeightBefore);
      if (settingsPlan.changesLocal) {
        await settings.apply(settingsPlan.record, archive);
        settingsChanged = true;
      }
    } else if (replaceLocal) {
      // An older server bundle without the settings item: its body profile
      // and settings, as a restore does.
      const extras = FullBackupExtras();
      profileReceived = await extras.restoreProfile(archive);
      await extras.restorePreferences(archive);
      await _restoreGoals(archive);
    } else {
      await _followNewerWeight(latestWeightBefore);
    }

    // The settings both sides hold after this sync. When the server had
    // none, they are this phone's, which the push now takes there: left
    // out, this phone would read its own old settings as a newer change
    // next time and overwrite everybody else's.
    final SyncBase? newSettingsBase;
    if (settingsPlan != null) {
      newSettingsBase = settingsPlan.base;
    } else if (remoteSettings != null) {
      newSettingsBase = _settingsBase(remoteSettings);
    } else if (server != null) {
      final sent = await settings.captureLocal();
      newSettingsBase = sent == null ? null : _settingsBase(sent.record);
    } else {
      newSettingsBase = null;
    }

    final newBase = SyncBaseRecord(sharedBaseId, {
      for (final plan in plans) plan.collection.key: plan.result.mergedBase,
      // Kinds the other phone did not send keep their previous base.
      if (stored != null)
        for (final MapEntry(:key, :value) in stored.collections.entries)
          if (!plans.any((p) => p.collection.key == key) &&
              (key != SyncSettings.key || newSettingsBase == null))
            key: value,
      SyncSettings.key: ?newSettingsBase,
    });
    if (server == null) {
      await store.writeBase(profileId, remoteDevice, newBase);
    }

    // Whether the server already holds every kind exactly as merged.
    var remoteMatchesMerge = server != null;
    if (server != null) {
      for (final collection in collections) {
        final plan = plans.where((p) => p.collection.key == collection.key);
        if (plan.isEmpty) {
          // The server has no file for this kind: it matches only while
          // this phone has none of it either.
          if ((await collection.localById()).isNotEmpty) {
            remoteMatchesMerge = false;
          }
          continue;
        }
        final result = plan.single.result;
        if (!_samePrints(result.remotePrints, result.mergedBase)) {
          remoteMatchesMerge = false;
        }
      }
      // The server needs the settings item when it lacks it or holds an
      // older one.
      if (settingsPlan != null) {
        if (settingsPlan.changesRemote) remoteMatchesMerge = false;
      } else if (remoteSettings == null && localSettings != null) {
        remoteMatchesMerge = false;
      }
    }

    int sum(int Function(SyncMergeResult) f) =>
        plans.fold(0, (total, plan) => total + f(plan.result));
    return SyncSummary(
      added: sum((r) => r.added),
      updated: sum((r) => r.updated),
      removed: sum((r) => r.removed),
      conflicts: sum((r) => r.conflicts),
      firstSync: !useBase,
      profileReceived: profileReceived,
      pendingBase: server != null ? newBase : null,
      remoteMatchesMerge: remoteMatchesMerge,
      settingsChanged: settingsChanged,
    );
  }

  static bool _samePrints(SyncBase a, SyncBase b) {
    if (a.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      if (b[key] != value) return false;
    }
    return true;
  }

  List<T> _decodeList<T>(
    Archive archive,
    String name,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    final file = archive.findFile(name);
    if (file == null) return [];
    return [
      for (final raw
          in jsonDecode(utf8.decode(file.content as List<int>)) as List)
        fromJson((raw as Map).cast<String, dynamic>()),
    ];
  }

  /// Which of the photo [paths] this phone does not have.
  Future<List<String>> missingPhotos(Iterable<String> paths) async => [
    for (final path in paths)
      if (UserImageStorage.sanitizeRelative(path) case final safe?)
        if (!await File(await UserImageStorage.absolutePath(safe)).exists())
          safe,
  ];

  /// Stores photos, by path, that this phone does not have yet.
  Future<void> writePhotos(Map<String, List<int>> byPath) {
    final archive = Archive();
    for (final MapEntry(key: path, value: bytes) in byPath.entries) {
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }
    return _writeImages(archive);
  }

  /// Photos the other phone has and this one does not.
  Future<void> _writeImages(Archive archive) async {
    final recipeDir = await UserImageStorage.ensureDirectory(
      UserImageKind.recipe,
    );
    final mealDir = await UserImageStorage.ensureDirectory(UserImageKind.meal);
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final sanitized = UserImageStorage.sanitizeRelative(entry.name);
      if (sanitized == null) continue;
      final parts = sanitized.split('/');
      final dir = parts[0] == UserImageKind.recipe.subdir ? recipeDir : mealDir;
      final file = File('${dir.path}/${parts[1]}');
      if (await file.exists()) continue;
      await file.writeAsBytes(entry.content as List<int>, flush: true);
    }
  }

  /// A new phone takes the other phone's profile, unit choices and goal
  /// settings in place of the first-time setup.
  Future<void> _takeProfile(
    SyncProfile profile,
    Archive archive,
    SyncOnboarding? onboarding,
  ) async {
    const extras = FullBackupExtras();
    await extras.restoreProfile(archive);
    await extras.restorePreferences(archive);
    await _restoreGoals(archive);
    if (onboarding != null) {
      // What finishing the first-time setup records; the welcome page
      // required the policy before offering the sync.
      final config = locator<AddConfigUsecase>();
      await config.setConfigHasAcceptedPolicy(true);
      await config.setConfigPolicyNoticeRevisionSeen(URLConst.policyRevision);
      await config.setConfigHasAcceptedAnonymousData(
        onboarding.acceptedDataCollection,
      );
      await config.setConfigIsDemoData(false);
    }
  }

  /// Calorie adjustment, macro split, meal shares and water goal.
  Future<void> _restoreGoals(Archive archive) async {
    final goalFile = archive.findFile(
      ExportImportBloc.goalSettingsJsonFileName,
    );
    final goals = goalFile == null
        ? null
        : GoalSettingsBackup.fromJson(
            jsonDecode(utf8.decode(goalFile.content as List<int>)),
          );
    if (goals != null) {
      await locator<ConfigRepository>().setConfigGoalSettings(
        kcalAdjustment: goals.kcalAdjustment,
        carbGoalPct: goals.carbGoalPct,
        proteinGoalPct: goals.proteinGoalPct,
        fatGoalPct: goals.fatGoalPct,
        mealKcalSharesPct: goals.mealKcalSharesPct,
        dailyWaterGoalMl: goals.dailyWaterGoalMl,
      );
    }
  }

  Future<DateTime?> _latestWeightDate() async {
    final entries = await locator<WeightLogRepository>().getAllEntriesDBO();
    if (entries.isEmpty) return null;
    return entries.map((e) => e.date).reduce((a, b) => a.isAfter(b) ? a : b);
  }

  /// The profile weight follows a newer weigh-in from the other phone, so
  /// both phones compute the goal from the same current weight.
  Future<void> _followNewerWeight(DateTime? latestBefore) async {
    final entries = await locator<WeightLogRepository>().getAllEntriesDBO();
    if (entries.isEmpty) return;
    final latest = entries.reduce((a, b) => a.date.isAfter(b.date) ? a : b);
    if (latestBefore != null && !latest.date.isAfter(latestBefore)) return;
    final users = locator<UserRepository>();
    final user = await users.getUserData();
    if ((user.weightKG - latest.weightKg).abs() < 0.001) return;
    await users.updateUserData(SyncProfile.withWeight(user, latest.weightKg));
  }
}
