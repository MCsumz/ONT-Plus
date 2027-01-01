import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/export_import_bloc.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_photos.dart';
import 'package:opennutritracker/features/sync/domain/sync_cipher.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/domain/sync_settings.dart';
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

  /// Away from home without an address for there, or the server is off.
  unreachable,

  /// The address for away from home does not know this phone.
  refused,
  wrongPassphrase,

  /// The server holds diaries, and nobody has said yet which of them, or a
  /// new one, is that of the profile in use.
  chooseProfile,

  /// The profile was deleted from the server, which has a backup of it with
  /// all this phone had. It is to be removed here too.
  deletedOnServer,

  /// The server is from before profiles and holds someone else's diary.
  serverTooOld,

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

/// A profile the home server holds a diary of.
class HomeServerProfile {
  /// Empty for the diary from before the server knew profiles.
  final String id;

  /// As its phones named it; empty when they did not.
  final String name;

  /// Its picture, small; null without one, or while no phone sent it.
  final Uint8List? picture;
  final HomeServerState state;

  const HomeServerProfile({
    required this.id,
    required this.name,
    this.picture,
    required this.state,
  });
}

/// A profile's picture for a list of them: [small], and which one it is of.
typedef ProfilePicture = ({String of, Uint8List? small});

/// The server's profiles, and whether it can take another.
typedef HomeServerProfiles = ({
  List<HomeServerProfile> profiles,
  bool canAdd,
});

/// The profile a sync runs for. It has to stay the one in use throughout:
/// everything read and written meanwhile is that of the profile in use.
class _Run {
  final String profileId;
  final ProfileStamp _stamp = ProfileStamp.now();

  _Run(this.profileId);

  void check(SyncEngine engine) {
    if (!_stamp.isCurrent || engine.activeProfileId != profileId) {
      throw const SyncException(SyncFailure.profileSwitched);
    }
  }
}

/// Syncs this phone with the ONT+ home server (tools/home_sync_server):
/// pull the server's data, merge it with this phone's three ways — the
/// same merge as the phone-to-phone sync, against the state both had at
/// the last home sync — and push the result back. If another phone pushed
/// in between, the server refuses and this phone merges again.
///
/// Everything sent is sealed with a key from the passphrase; the server
/// stores ciphertext and can neither read nor alter it unnoticed.
///
/// Each profile on this phone syncs with a profile of its own on the server
/// ([HomeSyncConfig.profiles]), while it is the one in use. Which one is
/// never guessed: a profile without one gets a new one only when it was
/// made here or the server is empty, and otherwise waits for the user to
/// choose ([HomeSyncOutcome.chooseProfile]).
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

  /// How often away from home, which costs battery and mobile data.
  static const serverAwayInterval = Duration(seconds: 60);
  static const _maxAttempts = 3;

  final SyncEngine _engine;
  final HomeSyncSettingsStore _settings;
  final Future<String> Function() _deviceName;
  final String Function() _profileName;
  final Future<ProfilePicture?> Function() _profilePicture;
  final DateTime Function() _clock;
  final Duration _connectTimeout;
  final Duration _changeDelay;
  final Duration _serverCheckInterval;
  final Duration _serverRetryInterval;
  final HomeSyncRoute _route;

  HomeSyncConfig _config = const HomeSyncConfig();
  final _statuses = <String, HomeSyncStatus>{};
  HomeSyncKeys? _keys;
  bool _loaded = false;
  bool _running = false;

  /// The profile is being switched: no sync starts.
  bool _switching = false;

  /// Completes when the sync running now is over.
  Completer<void>? _current;
  Timer? _changeTimer;
  Timer? _serverTimer;
  final _serverWatchers = <Object>{};
  final _confirmedAt = <String, DateTime>{};
  final _autoResults = StreamController<HomeSyncResult>.broadcast();

  HomeSync({
    SyncEngine? engine,
    HomeSyncSettingsStore? settings,
    Future<String> Function()? deviceName,
    String Function()? profileName,
    Future<ProfilePicture?> Function()? profilePicture,
    DateTime Function()? clock,
    Duration connectTimeout = const Duration(seconds: 3),
    Duration changeDelay = HomeSync.changeDelay,
    Duration serverCheckInterval = HomeSync.serverCheckInterval,
    Duration serverRetryInterval = HomeSync.serverRetryInterval,
  }) : _engine = engine ?? SyncEngine(),
       _settings = settings ?? HomeSyncSettingsStore(),
       _deviceName = deviceName ?? _defaultDeviceName,
       _profileName = profileName ?? _defaultProfileName,
       _profilePicture = profilePicture ?? _defaultProfilePicture,
       _clock = clock ?? DateTime.now,
       _connectTimeout = connectTimeout,
       _changeDelay = changeDelay,
       _serverCheckInterval = serverCheckInterval,
       _serverRetryInterval = serverRetryInterval,
       _route = HomeSyncRoute(now: clock ?? DateTime.now);

  HomeSyncConfig get config => _config;

  /// Of the profile in use.
  HomeSyncStatus get status =>
      _statuses[_engine.activeProfileId] ?? const HomeSyncStatus();

  /// The server profile of the profile in use; null while there is none.
  String? get serverProfileId => _config.profiles[_engine.activeProfileId];
  bool get running => _running;

  /// Whether the server was last reached through the address for away from
  /// home.
  bool get isAway => _route.isAway;
  bool get loaded => _loaded;
  bool get hasPassphrase => _keys != null;
  bool get isConfigured => _config.address.trim().isNotEmpty && _keys != null;

  Future<void> load() async {
    if (_loaded) return;
    _config = await _settings.readConfig();
    _statuses.addAll(
      await _settings.readStatuses(_config.firstDiaryProfileId),
    );
    _keys = await _settings.keys.read();
    _loaded = true;
    notifyListeners();
  }

  /// Saves the server address and switches; a non-empty [passphrase]
  /// replaces the stored keys. [publicAddress] is where the server answers
  /// away from home, empty for nowhere; null leaves it as it is.
  Future<void> saveSettings({
    required String address,
    String? publicAddress,
    required bool autoSync,
    String? passphrase,
  }) async {
    await load();
    _lastFound = null;
    if (passphrase != null && passphrase.isNotEmpty) {
      final keys = await HomeSyncKeys.derive(passphrase);
      await _settings.keys.write(keys);
      _keys = keys;
    }
    _route.startAfresh();
    _config = _config.copyWith(
      address: address.trim(),
      publicAddress: publicAddress?.trim(),
      autoSync: autoSync,
    );
    await _settings.writeConfig(_config);
    notifyListeners();
  }

  HomeServerProfiles? _lastFound;

  /// The profiles on the server that no profile on this phone syncs with,
  /// as last seen: shown at once, while [serverProfiles] asks again.
  List<HomeServerProfile> get profilesNotHere => notHere(_lastFound);

  /// Those of [found] that no profile on this phone syncs with. None while
  /// the profile in use has no place there: one of them may be its own.
  List<HomeServerProfile> notHere(HomeServerProfiles? found) => [
    if (found != null && serverProfileId != null)
      for (final profile in found.profiles)
        if (profile.id != serverProfileId && !usedByAnother(profile.id))
          profile,
  ];

  /// Which profiles the server holds, to choose from. Throws a
  /// [HomeSyncClientException] when it cannot be asked.
  Future<HomeServerProfiles> serverProfiles() async {
    _route.startAfresh();
    return _serverProfiles();
  }

  Future<HomeServerProfiles> _serverProfiles() async {
    await load();
    final (client, keys) = _clientFor('');
    final found = await client.profiles();
    final cipher = SyncCipher(keys.encryption);
    return _lastFound = (
      profiles: [
        for (final (:id, :state) in found)
          _described(id, state, cipher),
      ],
      canAdd: client.features.contains(HomeSyncClient.profilesFeature),
    );
  }

  (HomeSyncClient, HomeSyncKeys) _clientFor(String serverId) =>
      _clientOrNull(serverId) ??
      (throw const HomeSyncClientException(HomeSyncError.unreachable));

  /// Null while address or passphrase are missing.
  (HomeSyncClient, HomeSyncKeys)? _clientOrNull(String serverId) {
    final keys = _keys;
    final address = HomeSyncClient.parseAddress(_config.address);
    if (keys == null || address == null) return null;
    final client = HomeSyncClient(
      host: address.host,
      port: address.port,
      authKey: keys.auth,
      profile: serverId,
      connectTimeout: _connectTimeout,
      publicAddress: HomeSyncClient.parsePublicAddress(_config.publicAddress),
      route: _route,
    );
    return (client, keys);
  }

  /// The server profile that [profileId], a profile on this phone, syncs
  /// with; null while there is none.
  String? serverProfileOf(String profileId) => _config.profiles[profileId];

  /// Whether [serverId] can be deleted there. Not the diary from before
  /// there were profiles: all else lies in its folder.
  static bool canDeleteFromServer(String? serverId) =>
      serverId != null && serverId.isNotEmpty;

  /// Deletes [serverId] from the server, which keeps a backup. A phone that
  /// still syncs with it removes it at its next sync. Throws a
  /// [HomeSyncClientException] when that did not work.
  Future<void> deleteFromServer(String serverId) async {
    await load();
    await _current?.future;
    _route.startAfresh();
    final (client, _) = _clientFor(serverId);
    await client.deleteProfile(device: await _deviceName());
    if (_lastFound case (:final profiles, :final canAdd)?) {
      _lastFound = (
        profiles: [
          for (final profile in profiles)
            if (profile.id != serverId) profile,
        ],
        canAdd: canAdd,
      );
    }
    notifyListeners();
  }

  /// Whether another profile on this phone already syncs with [serverId].
  bool usedByAnother(String serverId) => _config.profiles.entries.any(
    (e) => e.value == serverId && e.key != _engine.activeProfileId,
  );

  /// [profileId], or the profile in use, syncs with the server's [serverId]
  /// from now on. The first sync adds what either side lacks and deletes
  /// nothing.
  Future<void> linkTo(String serverId, [String? profileId]) async {
    await load();
    await _current?.future;
    await _link(profileId ?? _engine.activeProfileId, serverId);
  }

  /// [profileId], or the profile in use, gets a new profile on the server.
  Future<void> linkToNew([String? profileId]) async {
    await load();
    await _current?.future;
    await _link(
      profileId ?? _engine.activeProfileId,
      IdGenerator.getUniqueID(),
    );
  }

  Future<void> _link(String profileId, String serverId) async {
    // A base from another server profile must not count as a common past.
    await _engine.forgetServerBase(profileId);
    _statuses.remove(profileId);
    _confirmedAt.remove(profileId);
    await _settings.writeStatuses(_statuses);
    _config = _config.copyWith(
      profiles: {..._config.profiles, profileId: serverId},
    );
    await _settings.writeConfig(_config);
    notifyListeners();
  }

  /// The profile in use is about to be emptied: it no longer syncs with its
  /// profile on the server, which keeps its diary.
  Future<void> leaveServerProfile() async {
    await _current?.future;
    await forgetProfile(_engine.activeProfileId);
  }

  /// [profileId] was deleted from this phone. The server keeps its diary.
  Future<void> forgetProfile(String profileId) async {
    await load();
    if (!_config.profiles.containsKey(profileId)) return;
    _statuses.remove(profileId);
    _confirmedAt.remove(profileId);
    await _settings.writeStatuses(_statuses);
    _config = _config.copyWith(
      profiles: {..._config.profiles}..remove(profileId),
    );
    await _settings.writeConfig(_config);
    notifyListeners();
  }

  /// Before the profile in use changes: sends what it has not sent yet, if
  /// the server is there, lets a sync under way finish, and starts no other
  /// until [resumeAfterSwitch].
  Future<void> pauseForSwitch() async {
    _changeTimer?.cancel();
    _changeTimer = null;
    try {
      if (_loaded && _succeeded(status.outcome)) {
        await syncChanges().timeout(const Duration(seconds: 4));
      }
    } on TimeoutException {
      // It goes on; waited for below.
    }
    _switching = true;
    try {
      await _current?.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // It notices the switch itself and stops ([_Run.check]).
    }
  }

  void resumeAfterSwitch() {
    _switching = false;
    notifyListeners();
  }

  /// Turns home sync off and forgets the address and passphrase.
  Future<void> clearSettings() async {
    _lastFound = null;
    _route.startAfresh();
    await load();
    await _settings.keys.clear();
    _keys = null;
    _config = const HomeSyncConfig();
    _statuses.clear();
    _confirmedAt.clear();
    await _settings.writeConfig(_config);
    await _settings.writeStatuses(_statuses);
    notifyListeners();
  }

  /// What every sync that ran by itself ended with, so the screens can
  /// reload when it changed something here.
  Stream<HomeSyncResult> get autoResults => _autoResults.stream;

  /// Whether syncing by itself is set up, switched on, and the profile in
  /// use has its place on the server.
  bool get _syncsByItself =>
      isConfigured && _config.autoSync && serverProfileId != null;

  /// When this phone was last known to hold what the server holds: the last
  /// sync, or the last look that found nothing newer.
  DateTime? get confirmedAt {
    final synced = status.lastSuccess;
    final confirmed = _confirmedAt[_engine.activeProfileId];
    if (synced == null || confirmed == null) return synced;
    return confirmed.isAfter(synced) ? confirmed : synced;
  }

  /// The quiet sync on opening the app and coming back to it. Null when it
  /// did not run. One still running is waited for, not relied on: the
  /// system may have frozen it when the app was left, and it then fails.
  Future<HomeSyncResult?> autoSync() async {
    await load();
    // Also without a place on the server: the sync finds one or asks.
    if (!isConfigured || !_config.autoSync) return null;
    _route.lookForHome();
    await _current?.future;
    if (phoneSyncActive || _switching) return null;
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
        _scheduleServerCheck(
          !ok
              ? _serverRetryInterval
              : isAway && _serverCheckInterval < serverAwayInterval
              ? serverAwayInterval
              : _serverCheckInterval,
        );
      }
    });
  }

  /// Asks only for the server's version, and syncs when it is not the one
  /// this phone last saw, or when the last sync failed. False when the
  /// server could not be reached or the sync failed.
  Future<bool> _checkServer() async {
    await load();
    if (!_syncsByItself || _running || _switching || phoneSyncActive) {
      return true;
    }
    final profileId = _engine.activeProfileId;
    final way = _clientOrNull(serverProfileId!);
    if (way == null) return true;
    final HomeServerState state;
    try {
      state = await way.$1.status();
    } on HomeSyncClientException catch (e) {
      if (e.error != HomeSyncError.deleted) return false;
      await _quietSync();
      return true;
    }
    if (_serverWatchers.isEmpty || _running) return true;
    if (_engine.activeProfileId != profileId) return true;
    if (state.version == status.serverVersion && _succeeded(status.outcome)) {
      _confirmedAt[profileId] = _clock();
      // A server updated since the last sync now lists its uploads.
      if (!listEquals(state.uploads, status.serverUploads)) {
        _statuses[profileId] = status.withUploads(state.uploads);
        await _settings.writeStatuses(_statuses);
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
  /// here is left to do. [receiving] is for a profile not set up here yet,
  /// which takes everything from the server and has nothing to give;
  /// [onboarding] for doing so in place of the first-time setup.
  Future<HomeSyncResult> sync({
    HomeSyncMode mode = HomeSyncMode.sync,
    bool quick = false,
    bool receiving = false,
    SyncOnboarding? onboarding,
  }) async {
    await load();
    if (_running || _switching || phoneSyncActive) {
      return const HomeSyncResult(HomeSyncOutcome.busy);
    }
    if (_clientOrNull('') == null) {
      return const HomeSyncResult(HomeSyncOutcome.notConfigured);
    }
    // Asked for by hand.
    if (!quick) _route.startAfresh();
    final run = _Run(_engine.activeProfileId);
    _running = true;
    final current = _current = Completer<void>();
    notifyListeners();
    HomeSyncResult result;
    try {
      final place = _config.profiles[run.profileId] ?? await _findPlace(run);
      if (place == null) {
        result = const HomeSyncResult(HomeSyncOutcome.chooseProfile);
      } else {
        final (client, keys) = _clientFor(place);
        final cipher = SyncCipher(keys.encryption);
        try {
          result = switch (mode) {
            HomeSyncMode.sync =>
              (quick ? await _syncKnownVersion(run, client, cipher) : null) ??
                  await _sync(run, client, cipher, receiving, onboarding),
            HomeSyncMode.replaceServer => await _replaceServer(
              run,
              client,
              cipher,
            ),
            HomeSyncMode.replaceLocal => await _replaceLocal(
              run,
              client,
              cipher,
            ),
          };
        } on HomeSyncClientException catch (e) {
          if (e.error != HomeSyncError.deleted) rethrow;
          // What fails here leaves the profile alone, until the next sync.
          if (!receiving) await _addToBackup(run, client, cipher);
          result = const HomeSyncResult(HomeSyncOutcome.deletedOnServer);
        }
      }
    } on HomeSyncClientException catch (e) {
      result = HomeSyncResult(switch (e.error) {
        HomeSyncError.unreachable => HomeSyncOutcome.unreachable,
        HomeSyncError.refused => HomeSyncOutcome.refused,
        HomeSyncError.wrongPassphrase => HomeSyncOutcome.wrongPassphrase,
        HomeSyncError.conflict => HomeSyncOutcome.serverBusy,
        HomeSyncError.serverTooOld => HomeSyncOutcome.serverTooOld,
        // Refused also for the backup: nothing is certain, so nothing goes.
        HomeSyncError.deleted => HomeSyncOutcome.failed,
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
    await _record(run, result);
    return result;
  }

  /// Before a profile deleted from the server goes from this phone too: what
  /// the server has not seen joins the backup it keeps, as one more version,
  /// with the photos inside.
  Future<void> _addToBackup(
    _Run run,
    HomeSyncClient client,
    SyncCipher cipher,
  ) async {
    run.check(_engine);
    if (!await _engine.hasUnsyncedChanges()) return;
    final sent = await _engine.localBase('');
    final built = await _build(run, null);
    final saved = await client.push(
      await cipher.encryptInBackground(built.bundle),
      baseVersion: 0,
      lineage: null,
      device: await _deviceName(),
      replace: true,
      photos: const [],
      label: built.label(cipher),
      toBackup: true,
    );
    // Not once more, should the profile stay here for now.
    await _storeBase(
      run,
      SyncBaseRecord(saved.lineage ?? '', sent.collections),
    );
  }

  /// A new profile on the server for the profile in use, which has none yet,
  /// if the server is still empty. Null when it holds any diary: whether
  /// that is this person's only they know.
  Future<String?> _findPlace(_Run run) async {
    final found = await _serverProfiles();
    if (found.profiles.isNotEmpty) return null;
    run.check(_engine);
    if (found.canAdd) {
      await _link(run.profileId, IdGenerator.getUniqueID());
    } else if (_config.firstDiaryProfileId == null) {
      await _link(run.profileId, '');
    } else {
      throw const HomeSyncClientException(HomeSyncError.serverTooOld);
    }
    return _config.profiles[run.profileId];
  }

  /// Only for the profile the sync ran for.
  Future<void> _storeBase(_Run run, SyncBaseRecord base) {
    run.check(_engine);
    return _engine.storeServerBase(base);
  }

  /// The sync when nothing is new on the server: nothing to merge, so this
  /// phone's data is either the same or replaces the server's as its next
  /// version. Null when the server moved on, or that cannot be told.
  Future<HomeSyncResult?> _syncKnownVersion(
    _Run run,
    HomeSyncClient client,
    SyncCipher cipher,
  ) async {
    if (!_succeeded(status.outcome)) return null;
    final state = await client.status();
    if (state.isEmpty ||
        state.version != status.serverVersion ||
        state.lineage != await _engine.serverLineage()) {
      return null;
    }
    if (!await _engine.hasUnsyncedChanges()) {
      return HomeSyncResult(HomeSyncOutcome.upToDate, server: state);
    }
    try {
      return await _upload(
        run,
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

  Future<HomeSyncResult> _sync(
    _Run run,
    HomeSyncClient client,
    SyncCipher cipher,
    bool receiving,
    SyncOnboarding? onboarding,
  ) async {
    for (var attempt = 0; attempt < _maxAttempts; attempt++) {
      final pulled = await client.pull();
      final serverBundle = pulled.bundle;
      if (pulled.state.isEmpty || serverBundle == null) {
        if (receiving) {
          return const HomeSyncResult(HomeSyncOutcome.serverEmpty);
        }
        return _upload(
          run,
          client,
          cipher,
          baseVersion: 0,
          lineage: null,
          replace: false,
          outcome: HomeSyncOutcome.uploaded,
        );
      }
      final remote = await cipher.decryptInBackground(serverBundle);
      run.check(_engine);
      final summary = await _engine.apply(
        remote,
        localIsHost: true,
        localNextBaseId: '',
        onboarding: onboarding,
        server: SyncServerLink(lineage: pulled.state.lineage ?? ''),
      );
      final photos = _photosOn(client);
      await photos?.download(client, remote);
      final built = await _build(run, photos);
      final local = built.bundle;
      if (summary.remoteMatchesMerge &&
          // An older server keeps no name or picture to bring up to date.
          (!client.features.contains(HomeSyncClient.profilesFeature) ||
              built.isDescribedBy(_labelOf(pulled.state, cipher))) &&
          await Isolate.run(() => _sameExtras(remote, local))) {
        await _storeBase(run, summary.pendingBase!);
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
          label: built.label(cipher),
        );
        // Only now is the merge what the server holds too.
        await _storeBase(run, summary.pendingBase!);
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
    _Run run,
    HomeSyncClient client,
    SyncCipher cipher,
  ) => _upload(
    run,
    client,
    cipher,
    baseVersion: 0,
    lineage: null,
    replace: true,
    outcome: HomeSyncOutcome.replacedServer,
  );

  Future<HomeSyncResult> _upload(
    _Run run,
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
    final built = await _build(run, photos);
    await photos?.upload(client, built.photos!);
    final saved = await client.push(
      await cipher.encryptInBackground(built.bundle),
      baseVersion: baseVersion,
      lineage: lineage,
      device: await _deviceName(),
      replace: replace,
      photos: built.photos?.values.toSet().toList(),
      label: built.label(cipher),
    );
    await _storeBase(
      run,
      SyncBaseRecord(saved.lineage ?? '', sent.collections),
    );
    return HomeSyncResult(outcome, server: saved);
  }

  Future<HomeSyncResult> _replaceLocal(
    _Run run,
    HomeSyncClient client,
    SyncCipher cipher,
  ) async {
    final pulled = await client.pull();
    final serverBundle = pulled.bundle;
    if (pulled.state.isEmpty || serverBundle == null) {
      return const HomeSyncResult(HomeSyncOutcome.serverEmpty);
    }
    final remote = await cipher.decryptInBackground(serverBundle);
    run.check(_engine);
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
    await _storeBase(run, summary.pendingBase!);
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
  /// Never one mixed from two profiles: the profile in use is still the
  /// run's when it is done.
  Future<_Built> _build(_Run run, HomeSyncPhotos? photos) async {
    run.check(_engine);
    final Uint8List bundle;
    Map<String, String>? listed;
    if (photos == null) {
      bundle = await _engine.buildBundle(nextBaseId: SyncStore.newId());
    } else {
      final built = await photos.buildBundle();
      bundle = built.bundle;
      listed = built.photos;
    }
    final name = _profileName();
    final picture = await _profilePicture();
    run.check(_engine);
    return _Built(bundle, listed, name, picture);
  }

  /// The profile as a phone sealed its name and picture, or for a diary no
  /// phone has sent them for yet, with the name its uploads carry
  /// ("Name · Android").
  static HomeServerProfile _described(
    String id,
    HomeServerState state,
    SyncCipher cipher,
  ) {
    final label = _labelOf(state, cipher);
    Uint8List? picture;
    if (label?['picture'] case final String encoded) {
      try {
        picture = base64.decode(encoded);
      } on FormatException {
        // Shown without.
      }
    }
    final by = state.updatedBy ?? '';
    final dot = by.lastIndexOf(' · ');
    final sender = dot > 0 ? by.substring(0, dot) : '';
    return HomeServerProfile(
      id: id,
      name: switch (label?['name']) {
        final String name => name,
        // How a phone without a name signs.
        _ => sender == 'ONT+' ? '' : sender,
      },
      picture: picture,
      state: state,
    );
  }

  /// What a phone sealed about the profile; null when none did, or with
  /// another passphrase.
  static Map<String, dynamic>? _labelOf(
    HomeServerState state,
    SyncCipher cipher,
  ) {
    final label = state.label;
    if (label == null) return null;
    try {
      final json = jsonDecode(
        utf8.decode(cipher.decrypt(base64.decode(label))),
      );
      return json is Map<String, dynamic> ? json : null;
    } catch (_) {
      return null;
    }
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

  Future<void> _record(_Run run, HomeSyncResult result) async {
    final now = _clock();
    final ok = _succeeded(result.outcome.name);
    // A sync that never started leaves the status as it was.
    if (result.outcome == HomeSyncOutcome.busy ||
        result.outcome == HomeSyncOutcome.notConfigured) {
      return;
    }
    final server = result.server;
    final summary = result.summary;
    final before = _statuses[run.profileId] ?? const HomeSyncStatus();
    _statuses[run.profileId] = HomeSyncStatus(
      lastAttempt: now,
      lastSuccess: ok ? now : before.lastSuccess,
      outcome: result.outcome.name,
      serverVersion: server?.version ?? before.serverVersion,
      serverUpdatedBy: server?.updatedBy ?? before.serverUpdatedBy,
      serverUpdatedAt: server?.updatedAt ?? before.serverUpdatedAt,
      serverUploads: server == null ? before.serverUploads : server.uploads,
      added: ok ? summary?.added ?? 0 : before.added,
      updated: ok ? summary?.updated ?? 0 : before.updated,
      removed: ok ? summary?.removed ?? 0 : before.removed,
    );
    await _settings.writeStatuses(_statuses);
    notifyListeners();
  }

  static Future<ProfilePicture?> _defaultProfilePicture() async =>
      locator.isRegistered<GetProfilesUsecase>()
      ? SyncSettings.pictureForList()
      : null;

  static String _defaultProfileName() {
    try {
      return locator<GetProfilesUsecase>().getActiveProfile()?.name.trim() ??
          '';
    } catch (_) {
      return '';
    }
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

/// What a sync sends: the bundle, the photos it lists by path, and whose
/// diary it is.
class _Built {
  final Uint8List bundle;
  final Map<String, String>? photos;
  final String _name;
  final ProfilePicture? _picture;

  const _Built(this.bundle, this.photos, this._name, this._picture);

  /// What the server takes at most.
  static const _mostLabel = 4096;

  /// Sealed, so the server can neither read the name nor see the picture.
  String label(SyncCipher cipher) {
    String sealed(Map<String, dynamic> about) =>
        base64.encode(cipher.encrypt(utf8.encode(jsonEncode(about))));
    final about = {'name': _name, 'of': ?_picture?.of};
    if (_picture?.small case final small?) {
      final whole = sealed({...about, 'picture': base64.encode(small)});
      if (whole.length <= _mostLabel) return whole;
    }
    return sealed(about);
  }

  /// Whether the server's [label] tells this name and picture. It is told
  /// by which picture it is of: two phones make it small differently.
  bool isDescribedBy(Map<String, dynamic>? label) =>
      label != null && label['name'] == _name && label['of'] == _picture?.of;
}
