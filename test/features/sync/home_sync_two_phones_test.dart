import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/tracked_day_data_source.dart';
import 'package:opennutritracker/core/data/dbo/tracked_day_dbo.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/tracked_day_repository.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/data/home_sync_change_watcher.dart';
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
  Future<Uint8List> buildBundle({required String nextBaseId}) async {
    final bundle = await super.buildBundle(nextBaseId: nextBaseId);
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
    );
    await sync.saveSettings(
      address: '127.0.0.1:$port',
      autoSync: true,
      passphrase: _passphrase,
    );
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

    test('closing while the opening sync runs sends the change', () async {
      await first.weighIn(DateTime(2026, 12, 18), 80);
      await first.sync();
      first.phone.use();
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
      expect(await second.weights(), [79, 80]);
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
