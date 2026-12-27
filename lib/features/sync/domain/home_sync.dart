import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/export_import_bloc.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_photos.dart';
import 'package:opennutritracker/features/sync/domain/sync_cipher.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/domain/sync_profile.dart';

enum HomeSyncMode {
  /// Both ways: what changed on the server comes here, what changed here
  /// goes to the server — additions, edits and deletions.
  sync,

  /// The server's data becomes exactly this phone's.
  replaceServer,

  /// This phone's data becomes exactly the server's.
  replaceLocal,
}

enum HomeSyncOutcome {
  /// Changes went one way or both.
  synced,

  /// Nothing to carry either way.
  upToDate,

  /// The server was empty and now holds this phone's data.
  uploaded,
  replacedServer,
  replacedLocal,
  notConfigured,

  /// Away from home, or the server is off.
  unreachable,
  wrongPassphrase,

  /// The profile in use is not the one set up for home sync.
  otherProfile,

  /// A sync is already running, here or with another phone.
  busy,

  /// Other phones kept pushing while this one merged.
  serverBusy,
  serverEmpty,

  /// The server holds data this version of ONT+ cannot read.
  unreadable,
  failed,
}

class HomeSyncResult {
  final HomeSyncOutcome outcome;
  final SyncSummary? summary;
  final HomeServerState? server;

  const HomeSyncResult(this.outcome, {this.summary, this.server});

  /// Whether entries on this phone changed, so the screens reload.
  bool get changedLocally =>
      outcome == HomeSyncOutcome.replacedLocal ||
      (summary?.changedLocally ?? false);
}

/// Syncs this phone with the ONT+ home server (tools/home_sync_server):
/// pull the server's data, merge it with this phone's three ways — the
/// same merge as the phone-to-phone sync, against the state both had at
/// the last home sync — and push the result back. If another phone pushed
/// in between, the server refuses and this phone merges again.
///
/// Everything sent is sealed with a key from the passphrase; the server
/// stores ciphertext and can neither read nor alter it unnoticed.
class HomeSync extends ChangeNotifier {
  static final _log = Logger('HomeSync');

  /// The phone-to-phone sync is running; a home sync waits its turn.
  static bool phoneSyncActive = false;

  /// How long after the last change on this phone it is sent, so a few
  /// quick edits make one sync.
  static const changeDelay = Duration(seconds: 3);

  /// How often an open app asks the server whether another phone sent
  /// something, and how long it waits after that failed.
  static const serverCheckInterval = Duration(seconds: 10);
  static const serverRetryInterval = Duration(seconds: 60);
  static const _maxAttempts = 3;

  final SyncEngine _engine;
  final HomeSyncSettingsStore _settings;
  final Future<String> Function() _deviceName;
  final DateTime Function() _clock;
  final Duration _connectTimeout;
  final Duration _changeDelay;
  final Duration _serverCheckInterval;
  final Duration _serverRetryInterval;

  HomeSyncConfig _config = const HomeSyncConfig();
  HomeSyncStatus _status = const HomeSyncStatus();
  HomeSyncKeys? _keys;
  bool _loaded = false;
  bool _running = false;

  /// Completes when the sync running now is over.
  Completer<void>? _current;
  Timer? _changeTimer;
  Timer? _serverTimer;
  final _serverWatchers = <Object>{};
  DateTime? _confirmedAt;
  final _autoResults = StreamController<HomeSyncResult>.broadcast();

  HomeSync({
    SyncEngine? engine,
    HomeSyncSettingsStore? settings,
    Future<String> Function()? deviceName,
    DateTime Function()? clock,
    Duration connectTimeout = const Duration(seconds: 3),
    Duration changeDelay = HomeSync.changeDelay,
    Duration serverCheckInterval = HomeSync.serverCheckInterval,
    Duration serverRetryInterval = HomeSync.serverRetryInterval,
  }) : _engine = engine ?? SyncEngine(),
       _settings = settings ?? HomeSyncSettingsStore(),
       _deviceName = deviceName ?? _defaultDeviceName,
       _clock = clock ?? DateTime.now,
       _connectTimeout = connectTimeout,
       _changeDelay = changeDelay,
       _serverCheckInterval = serverCheckInterval,
       _serverRetryInterval = serverRetryInterval;

  HomeSyncConfig get config => _config;
  HomeSyncStatus get status => _status;
  bool get running => _running;
  bool get loaded => _loaded;
  bool get hasPassphrase => _keys != null;
  bool get isConfigured => _config.address.trim().isNotEmpty && _keys != null;

  Future<void> load() async {
    if (_loaded) return;
    _config = await _settings.readConfig();
    _status = await _settings.readStatus();
    _keys = await _settings.keys.read();
    _loaded = true;
    notifyListeners();
  }

  /// Saves the server address and switches; a non-empty [passphrase]
  /// replaces the stored keys. The profile in use becomes the one that
  /// syncs with the server.
  Future<void> saveSettings({
    required String address,
    required bool autoSync,
    String? passphrase,
  }) async {
    await load();
    if (passphrase != null && passphrase.isNotEmpty) {
      final keys = await HomeSyncKeys.derive(passphrase);
      await _settings.keys.write(keys);
      _keys = keys;
    }
    _config = HomeSyncConfig(
      address: address.trim(),
      autoSync: autoSync,
      profileId: _engine.activeProfileId,
    );
    await _settings.writeConfig(_config);
    notifyListeners();
  }

  /// Turns home sync off and forgets the address and passphrase.
  Future<void> clearSettings() async {
    await load();
    await _settings.keys.clear();
    _keys = null;
    _config = const HomeSyncConfig();
    _status = const HomeSyncStatus();
    await _settings.writeConfig(_config);
    await _settings.writeStatus(_status);
    notifyListeners();
  }

  /// What every sync that ran by itself ended with, so the screens can
  /// reload when it changed something here.
  Stream<HomeSyncResult> get autoResults => _autoResults.stream;

  /// Whether syncing by itself is set up, switched on and meant for the
  /// profile in use.
  bool get _syncsByItself =>
      isConfigured &&
      _config.autoSync &&
      (_config.profileId == null ||
          _config.profileId == _engine.activeProfileId);

  /// When this phone was last known to hold what the server holds: the last
  /// sync, or the last look that found nothing newer.
  DateTime? get confirmedAt {
    final synced = _status.lastSuccess;
    final confirmed = _confirmedAt;
    if (synced == null || confirmed == null) return synced;
    return confirmed.isAfter(synced) ? confirmed : synced;
  }

  /// The quiet sync on opening the app and coming back to it. Null when it
  /// did not run. One still running is waited for, not relied on: the
  /// system may have frozen it when the app was left, and it then fails.
  Future<HomeSyncResult?> autoSync() async {
    await load();
    if (!_syncsByItself) return null;
    await _current?.future;
    if (phoneSyncActive) return null;
    return _quietSync();
  }

  /// Something stored on this phone changed: it is sent once nothing else
  /// has changed for a moment. Cheap, and safe to call for any change —
  /// [syncChanges] finds out whether there is something to send.
  void noteLocalChange() {
    if (!_syncsByItself) return;
    _changeTimer?.cancel();
    _changeTimer = Timer(_changeDelay, () => unawaited(syncChanges()));
  }

  /// Syncs now if this phone holds anything the server has not seen: after
  /// a change, and when the app is left. Waits for a sync already running,
  /// which may have started before the change. Null when it did not run.
  ///
  /// A sync's own writes match what it agreed on with the server, so they
  /// never lead to another one.
  Future<HomeSyncResult?> syncChanges() async {
    _changeTimer?.cancel();
    _changeTimer = null;
    try {
      await load();
      if (!_syncsByItself) return null;
      await _current?.future;
      if (phoneSyncActive) {
        noteLocalChange();
        return null;
      }
      if (!await _engine.hasUnsyncedChanges()) return null;
      return await _quietSync();
    } catch (e, st) {
      // E.g. the profile was switched meanwhile. The change is still there
      // for the next sync to find.
      _log.warning('Could not sync the latest changes', e, st);
      return null;
    }
  }

  /// The sync the user asks for: after one already running, rather than
  /// refused because of it.
  Future<HomeSyncResult> syncNow() async {
    await _current?.future;
    return sync();
  }

  /// While the app is open: picks up what other phones send. Without it, a
  /// change sent just after this phone opened would wait for the next time
  /// it does.
  ///
  /// [watcher] is the screen asking. A screen replaced by a new one stops
  /// only its own watching.
  void watchServer(Object watcher) {
    _serverWatchers.add(watcher);
    _scheduleServerCheck(_serverCheckInterval);
  }

  void stopWatchingServer(Object watcher) {
    _serverWatchers.remove(watcher);
    if (_serverWatchers.isNotEmpty) return;
    _serverTimer?.cancel();
    _serverTimer = null;
  }

  void _scheduleServerCheck(Duration delay) {
    _serverTimer?.cancel();
    _serverTimer = Timer(delay, () async {
      var ok = false;
      try {
        ok = await _checkServer();
      } catch (e, st) {
        _log.warning('Could not check the home server', e, st);
      }
      if (_serverWatchers.isNotEmpty) {
        _scheduleServerCheck(ok ? _serverCheckInterval : _serverRetryInterval);
      }
    });
  }

  /// Asks only for the server's version, and syncs when it is not the one
  /// this phone last saw, or when the last sync failed. False when the
  /// server could not be reached or the sync failed.
  Future<bool> _checkServer() async {
    await load();
    if (!_syncsByItself || _running || phoneSyncActive) return true;
    final keys = _keys;
    final address = HomeSyncClient.parseAddress(_config.address);
    if (keys == null || address == null) return true;
    final HomeServerState state;
    try {
      state = await HomeSyncClient(
        host: address.host,
        port: address.port,
        authKey: keys.auth,
        connectTimeout: _connectTimeout,
      ).status();
    } on HomeSyncClientException {
      return false;
    }
    if (_serverWatchers.isEmpty || _running) return true;
    if (state.version == _status.serverVersion && _succeeded(_status.outcome)) {
      _confirmedAt = _clock();
      // A server updated since the last sync now lists its uploads.
      if (!listEquals(state.uploads, _status.serverUploads)) {
        _status = _status.withUploads(state.uploads);
        await _settings.writeStatus(_status);
      }
      notifyListeners();
      return true;
    }
    final result = await _quietSync();
    return _succeeded(result.outcome.name) ||
        result.outcome == HomeSyncOutcome.busy;
  }

  static bool _succeeded(String? outcome) =>
      outcome == HomeSyncOutcome.synced.name ||
      outcome == HomeSyncOutcome.upToDate.name ||
      outcome == HomeSyncOutcome.uploaded.name ||
      outcome == HomeSyncOutcome.replacedServer.name ||
      outcome == HomeSyncOutcome.replacedLocal.name;

  Future<HomeSyncResult> _quietSync() async {
    final result = await sync(quick: true);
    _autoResults.add(result);
    return result;
  }

  /// [quick] saves fetching and merging data this phone already has: when
  /// the server still holds the version of the last sync, only what changed
  /// here is left to do.
  Future<HomeSyncResult> sync({
    HomeSyncMode mode = HomeSyncMode.sync,
    bool quick = false,
  }) async {
    await load();
    if (_running || phoneSyncActive) {
      return const HomeSyncResult(HomeSyncOutcome.busy);
    }
    final keys = _keys;
    final address = HomeSyncClient.parseAddress(_config.address);
    if (keys == null || address == null) {
      return const HomeSyncResult(HomeSyncOutcome.notConfigured);
    }
    if (_config.profileId != null &&
        _config.profileId != _engine.activeProfileId) {
      return const HomeSyncResult(HomeSyncOutcome.otherProfile);
    }
    _running = true;
    final current = _current = Completer<void>();
    notifyListeners();
    HomeSyncResult result;
    try {
      final client = HomeSyncClient(
        host: address.host,
        port: address.port,
        authKey: keys.auth,
        connectTimeout: _connectTimeout,
      );
      final cipher = SyncCipher(keys.encryption);
      result = switch (mode) {
        HomeSyncMode.sync =>
          (quick ? await _syncKnownVersion(client, cipher) : null) ??
              await _sync(client, cipher),
        HomeSyncMode.replaceServer => await _replaceServer(client, cipher),
        HomeSyncMode.replaceLocal => await _replaceLocal(client, cipher),
      };
    } on HomeSyncClientException catch (e) {
      result = HomeSyncResult(switch (e.error) {
        HomeSyncError.unreachable => HomeSyncOutcome.unreachable,
        HomeSyncError.wrongPassphrase => HomeSyncOutcome.wrongPassphrase,
        HomeSyncError.conflict => HomeSyncOutcome.serverBusy,
        HomeSyncError.protocol => HomeSyncOutcome.failed,
      });
    } on SyncCipherException {
      // The server let this phone in, but its data was sealed with another
      // passphrase.
      result = const HomeSyncResult(HomeSyncOutcome.wrongPassphrase);
    } on SyncException catch (e) {
      result = HomeSyncResult(switch (e.reason) {
        SyncFailure.serverEmpty => HomeSyncOutcome.serverEmpty,
        SyncFailure.unreadableBundle => HomeSyncOutcome.unreadable,
        _ => HomeSyncOutcome.failed,
      });
    } catch (e, st) {
      _log.warning('Home sync failed', e, st);
      result = const HomeSyncResult(HomeSyncOutcome.failed);
    } finally {
      _running = false;
      _current = null;
      current.complete();
    }
    await _record(result);
    return result;
  }

  /// The sync when nothing is new on the server: nothing to merge, so this
  /// phone's data is either the same or replaces the server's as its next
  /// version. Null when the server moved on, or that cannot be told.
  Future<HomeSyncResult?> _syncKnownVersion(
    HomeSyncClient client,
    SyncCipher cipher,
  ) async {
    if (!_succeeded(_status.outcome)) return null;
    final state = await client.status();
    if (state.isEmpty ||
        state.version != _status.serverVersion ||
        state.lineage != await _engine.serverLineage()) {
      return null;
    }
    if (!await _engine.hasUnsyncedChanges()) {
      return HomeSyncResult(HomeSyncOutcome.upToDate, server: state);
    }
    try {
      return await _upload(
        client,
        cipher,
        baseVersion: state.version,
        lineage: state.lineage,
        replace: false,
        outcome: HomeSyncOutcome.synced,
      );
    } on HomeSyncClientException catch (e) {
      if (e.error != HomeSyncError.conflict) rethrow;
      // Another phone was quicker: merge with what it sent.
      return null;
    }
  }

  Future<HomeSyncResult> _sync(HomeSyncClient client, SyncCipher cipher) async {
    for (var attempt = 0; attempt < _maxAttempts; attempt++) {
      final pulled = await client.pull();
      final serverBundle = pulled.bundle;
      if (pulled.state.isEmpty || serverBundle == null) {
        return _upload(
          client,
          cipher,
          baseVersion: 0,
          lineage: null,
          replace: false,
          outcome: HomeSyncOutcome.uploaded,
        );
      }
      final remote = await cipher.decryptInBackground(serverBundle);
      final summary = await _engine.apply(
        remote,
        localIsHost: true,
        localNextBaseId: '',
        server: SyncServerLink(lineage: pulled.state.lineage ?? ''),
      );
      final photos = _photosOn(client);
      await photos?.download(client, remote);
      final built = await _build(photos);
      final local = built.bundle;
      if (summary.remoteMatchesMerge &&
          await Isolate.run(() => _sameExtras(remote, local))) {
        await _engine.storeServerBase(summary.pendingBase!);
        return HomeSyncResult(
          summary.changedLocally
              ? HomeSyncOutcome.synced
              : HomeSyncOutcome.upToDate,
          summary: summary,
          server: pulled.state,
        );
      }
      try {
        await photos?.upload(client, built.photos!);
        final saved = await client.push(
          await cipher.encryptInBackground(local),
          baseVersion: pulled.state.version,
          lineage: pulled.state.lineage,
          device: await _deviceName(),
          photos: built.photos?.values.toSet().toList(),
        );
        // Only now is the merge what the server holds too.
        await _engine.storeServerBase(summary.pendingBase!);
        return HomeSyncResult(
          HomeSyncOutcome.synced,
          summary: summary,
          server: saved,
        );
      } on HomeSyncClientException catch (e) {
        if (e.error != HomeSyncError.conflict) rethrow;
        // Another phone was quicker: merge with what it sent, then retry.
      }
    }
    return const HomeSyncResult(HomeSyncOutcome.serverBusy);
  }

  Future<HomeSyncResult> _replaceServer(
    HomeSyncClient client,
    SyncCipher cipher,
  ) => _upload(
    client,
    cipher,
    baseVersion: 0,
    lineage: null,
    replace: true,
    outcome: HomeSyncOutcome.replacedServer,
  );

  Future<HomeSyncResult> _upload(
    HomeSyncClient client,
    SyncCipher cipher, {
    required int baseVersion,
    required String? lineage,
    required bool replace,
    required HomeSyncOutcome outcome,
  }) async {
    // Taken before the bundle: an entry logged while it is on its way must
    // not count as sent, or the next sync would read it as deleted on the
    // server and remove it here.
    final sent = await _engine.localBase('');
    if (client.features.isEmpty) await client.status();
    final photos = _photosOn(client);
    final built = await _build(photos);
    await photos?.upload(client, built.photos!);
    final saved = await client.push(
      await cipher.encryptInBackground(built.bundle),
      baseVersion: baseVersion,
      lineage: lineage,
      device: await _deviceName(),
      replace: replace,
      photos: built.photos?.values.toSet().toList(),
    );
    await _engine.storeServerBase(
      SyncBaseRecord(saved.lineage ?? '', sent.collections),
    );
    return HomeSyncResult(outcome, server: saved);
  }

  Future<HomeSyncResult> _replaceLocal(
    HomeSyncClient client,
    SyncCipher cipher,
  ) async {
    final pulled = await client.pull();
    final serverBundle = pulled.bundle;
    if (pulled.state.isEmpty || serverBundle == null) {
      return const HomeSyncResult(HomeSyncOutcome.serverEmpty);
    }
    final remote = await cipher.decryptInBackground(serverBundle);
    final summary = await _engine.apply(
      remote,
      localIsHost: false,
      localNextBaseId: '',
      server: SyncServerLink(
        lineage: pulled.state.lineage ?? '',
        replaceLocal: true,
      ),
    );
    await _photosOn(client)?.download(client, remote);
    await _engine.storeServerBase(summary.pendingBase!);
    return HomeSyncResult(
      HomeSyncOutcome.replacedLocal,
      summary: summary,
      server: pulled.state,
    );
  }

  /// Photos apart from the diary, on a server that keeps them so; null on
  /// an older one, which gets them inside the diary as before.
  HomeSyncPhotos? _photosOn(HomeSyncClient client) {
    final keys = _keys;
    if (keys == null ||
        !client.features.contains(HomeSyncClient.photosFeature)) {
      return null;
    }
    return HomeSyncPhotos(_engine, _settings, keys.encryption);
  }

  /// This phone's bundle; with [photos], without the photos themselves.
  Future<({Uint8List bundle, Map<String, String>? photos})> _build(
    HomeSyncPhotos? photos,
  ) async {
    if (photos == null) {
      return (
        bundle: await _engine.buildBundle(nextBaseId: SyncStore.newId()),
        photos: null,
      );
    }
    final built = await photos.buildBundle();
    return (bundle: built.bundle, photos: built.photos);
  }

  /// Whether the server lacks nothing of the parts of a bundle that are not
  /// merged entry by entry: a body profile, and the days with goals. The
  /// profile only has to be there — like the phone-to-phone sync, profiles
  /// are not merged, and two phones whose profiles differ would otherwise
  /// upload on every sync. It is refreshed with every upload. App settings
  /// are left out: phones may differ in theme or units.
  static bool _sameExtras(Uint8List serverBundle, Uint8List localBundle) {
    final server = ZipDecoder().decodeBytes(serverBundle);
    final local = ZipDecoder().decodeBytes(localBundle);
    Object? read(Archive archive, String name) {
      final file = archive.findFile(name);
      if (file == null) return null;
      try {
        return jsonDecode(utf8.decode(file.content as List<int>));
      } catch (_) {
        return null;
      }
    }

    if (read(server, SyncProfile.fileName) == null &&
        read(local, SyncProfile.fileName) != null) {
      return false;
    }
    Set<String> days(Archive archive) {
      final rows = read(archive, ExportImportBloc.trackedDayJsonFileName);
      if (rows is! List) return const {};
      return {
        for (final row in rows)
          if (row is Map) jsonEncode(row['day']),
      };
    }

    return setEquals(days(server), days(local));
  }

  Future<void> _record(HomeSyncResult result) async {
    final now = _clock();
    final ok = _succeeded(result.outcome.name);
    // A sync that never started leaves the status as it was.
    if (result.outcome == HomeSyncOutcome.busy ||
        result.outcome == HomeSyncOutcome.notConfigured) {
      return;
    }
    final server = result.server;
    final summary = result.summary;
    _status = HomeSyncStatus(
      lastAttempt: now,
      lastSuccess: ok ? now : _status.lastSuccess,
      outcome: result.outcome.name,
      serverVersion: server?.version ?? _status.serverVersion,
      serverUpdatedBy: server?.updatedBy ?? _status.serverUpdatedBy,
      serverUpdatedAt: server?.updatedAt ?? _status.serverUpdatedAt,
      serverUploads: server == null ? _status.serverUploads : server.uploads,
      added: ok ? summary?.added ?? 0 : _status.added,
      updated: ok ? summary?.updated ?? 0 : _status.updated,
      removed: ok ? summary?.removed ?? 0 : _status.removed,
    );
    await _settings.writeStatus(_status);
    notifyListeners();
  }

  static Future<String> _defaultDeviceName() async {
    final platform = Platform.isIOS
        ? 'iPhone'
        : Platform.isAndroid
        ? 'Android'
        : Platform.operatingSystem;
    String? name;
    try {
      name = locator<GetProfilesUsecase>().getActiveProfile()?.name;
    } catch (_) {}
    final trimmed = name?.trim();
    return trimmed == null || trimmed.isEmpty
        ? 'ONT+ · $platform'
        : '$trimmed · $platform';
  }
}
