import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/utils/app_const.dart';
import 'package:opennutritracker/features/updates/data/app_update_store.dart';
import 'package:opennutritracker/features/updates/domain/app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

enum AppUpdateProblem {
  /// GitHub could not be reached, or answered with something else.
  offline,

  /// The download is not the file the release lists.
  damaged,

  /// The system would not open the installer.
  installer,
}

/// Finds new ONT+ releases on GitHub and, on Android, downloads them and
/// hands them to the system's installer. Nothing is ever forced: a version
/// can be put off or skipped, and is only downloaded when asked for.
///
/// Once asked for, an update sees itself through: it goes on when its window
/// is closed, picks up where it stopped after a lost connection, another app
/// or a restart, and opens the installer as soon as ONT+ is in front.
///
/// A download is held to the SHA-256 its release lists before it is opened,
/// and Android itself only installs it over ONT+ when it is signed with the
/// same key.
class AppUpdater extends ChangeNotifier {
  static final _log = Logger('AppUpdater');
  static const _channel = MethodChannel('com.opennutritracker/updates');

  /// It looks by itself whenever ONT+ is started, and this often at most while
  /// it is open or when it is come back to.
  static const checkEvery = Duration(minutes: 5);

  /// After it could not, for example as the phone was still connecting.
  static const _checkAgainAfter = Duration(minutes: 1);

  /// How long "Later" puts a version off.
  static const postponeFor = Duration(days: 3);

  /// How long asking for an update holds, should ONT+ be closed meanwhile.
  static const _wantedFor = Duration(hours: 12);

  /// How often a download goes on by itself without getting any further.
  static const _attempts = 5;

  static const _timeout = Duration(seconds: 15);

  static final _latestRelease = Uri.parse(
    '${AppConst.sourceCodeUrl.replaceFirst('//github.com/', '//api.github.com/repos/')}'
    '/releases/latest',
  );
  static final _newestPage = Uri.parse(
    '${AppConst.sourceCodeUrl}/releases/latest',
  );
  static const _downloads = '${AppConst.sourceCodeUrl}/releases/download/';

  final AppUpdateStore _store;
  final http.Client Function() _client;
  final DateTime Function() _now;
  final Future<bool> Function(String path) _install;
  final Duration _pause;

  AppUpdater({
    AppUpdateStore? store,
    http.Client Function()? client,
    DateTime Function()? now,
    Future<bool> Function(String path)? install,
    Duration pause = const Duration(seconds: 1),
  }) : _store = store ?? AppUpdateStore(),
       _client = client ?? http.Client.new,
       _now = now ?? DateTime.now,
       _install = install ?? _openInstaller,
       _pause = pause;

  AppUpdateState _state = const AppUpdateState();
  String? _version;
  Future<void>? _loading;
  Future<bool>? _checking;
  Future<void>? _running;

  /// When it last tried since ONT+ was started, and whether that worked.
  DateTime? _tried;
  bool _reached = false;

  /// The version last brought up since ONT+ was started and closed again.
  String? _closed;
  http.Client? _downloading;
  bool _cancelled = false;
  bool _inFront = true;
  double? _progress;
  bool _isReady = false;
  AppUpdateProblem? _problem;

  bool get automatic => _state.automatic;
  DateTime? get lastCheck => _state.lastCheck;
  String? get currentVersion => _version;
  bool get isChecking => _checking != null;

  /// 0 to 1 while an update downloads.
  double? get progress => _progress;

  /// Downloaded and checked: only the installation is missing.
  bool get isReady => _isReady;
  AppUpdateProblem? get problem => _problem;

  /// Asked for, and the installer has not opened yet.
  bool get isWanted => _isWithin(_state.wantedAt, _wantedFor);

  /// The release newer than this app, if there is one.
  AppUpdate? get available {
    final latest = _state.latest;
    final version = _version;
    return latest != null &&
            version != null &&
            AppUpdate.isNewer(latest.version, version)
        ? latest
        : null;
  }

  /// Whether [time] is less than [span] ago. One in the future is not: the
  /// clock was set back.
  bool _isWithin(DateTime? time, Duration span) {
    if (time == null) return false;
    final age = _now().difference(time);
    return !age.isNegative && age < span;
  }

  /// Reads what is remembered and drops downloads no longer needed.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final info = await PackageInfo.fromPlatform();
    // "ONT+ Test" installs beside ONT+ and is not on GitHub.
    if (!info.packageName.endsWith('.synctest')) {
      _version = AppUpdate.versionIn(info.version);
    }
    _state = await _store.read();
    // What was asked for is installed, by hand perhaps.
    if (_state.wantedAt != null && available == null) {
      await _remember(_state.wanted(null));
    }
    await _tidy();
    notifyListeners();
  }

  /// Leaves no download but the one still of use, so they never pile up: none
  /// once it is installed, was skipped or a newer one is out.
  Future<void> _tidy() async {
    final version = available?.version;
    final isSkipped = version == _state.skippedVersion && !isWanted;
    final keep = isSkipped ? null : version;
    try {
      _isReady = await _store.clearDownloads(keep: keep);
    } on FileSystemException catch (e) {
      _log.fine('Old downloads stay: $e');
    }
  }

  /// Looks for a new version when it is time to. True when there is one to
  /// bring up: not put off, not skipped, not on its way already.
  Future<bool> checkIfDue() async {
    await load();
    if (!automatic || _version == null || _progress != null) return false;
    if (!_isWithin(_tried, _reached ? checkEvery : _checkAgainAfter)) {
      await check();
      // In the background a message would only be in the way.
      _problem = null;
      notifyListeners();
    }
    final now = _now();
    final update = available;
    final until = update?.version == _state.postponedVersion
        ? _state.postponedUntil
        : null;
    return update != null &&
        !isWanted &&
        update.version != _state.skippedVersion &&
        update.version != _closed &&
        (until == null ||
            !now.isBefore(until) ||
            until.difference(now) > postponeFor);
  }

  /// Asks GitHub for the newest release. False when that did not work.
  Future<bool> check() => _checking ??= _check().whenComplete(() {
    _checking = null;
    notifyListeners();
  });

  Future<bool> _check() async {
    await load();
    if (_progress != null) return false;
    _tried = _now();
    _reached = false;
    _problem = null;
    notifyListeners();
    final client = _client();
    try {
      final known = _state.latest;
      if (known?.apk != null && known?.version == await _newest(client)) {
        _reached = true;
        await _remember(_state.copyWith(lastCheck: _now()));
        _log.info('The newest release is still ${known?.version}');
        return true;
      }
      final response = await client
          .get(
            _latestRelease,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': AppConst.userAgentAppName,
            },
          )
          .timeout(_timeout);
      // An answer, if only that it was asked too often: no reason to hurry.
      _reached = true;
      if (response.statusCode != 200) {
        throw HttpException('Status ${response.statusCode}');
      }
      final update = AppUpdate.fromRelease(
        jsonDecode(utf8.decode(response.bodyBytes)),
        _downloads,
      );
      if (update == null) throw const FormatException('Not a release');
      final isNew = update.version != _state.latest?.version;
      await _remember(_state.copyWith(latest: update, lastCheck: _now()));
      if (isNew && _progress == null) await _tidy();
      _log.info('The newest release is ${update.version}');
      return true;
    } catch (e) {
      _log.info('Could not ask for the newest release: $e');
      _problem = AppUpdateProblem.offline;
      return false;
    } finally {
      client.close();
    }
  }

  /// The address of the newest release leads on to the one with its version.
  /// It may be asked for as often as one likes, other than GitHub's API: that
  /// answers 60 times an hour for a whole home, and every open app asks it.
  /// Null if it leads somewhere else; the API knows better then.
  Future<String?> _newest(http.Client client) async {
    final request = http.Request('GET', _newestPage)
      ..followRedirects = false
      ..headers['User-Agent'] = AppConst.userAgentAppName;
    final response = await client.send(request).timeout(_timeout);
    // Only where it leads is of use, not the page.
    unawaited(response.stream.listen(null, onError: (_) {}).cancel());
    return AppUpdate.versionOfPage(response.headers['location'] ?? '');
  }

  /// CHANGELOG.md as it is in [available]: it also has the versions between
  /// that one and this app. Null without a connection.
  Future<String?> newestChangelog() async {
    final tag = available?.tag;
    if (tag == null) return null;
    final client = _client();
    try {
      final response = await client
          .get(
            Uri.parse(
              '${AppConst.sourceCodeUrl.replaceFirst('//github.com/', '//raw.githubusercontent.com/')}'
              '/$tag/CHANGELOG.md',
            ),
            headers: const {'User-Agent': AppConst.userAgentAppName},
          )
          .timeout(_timeout);
      return response.statusCode == 200
          ? utf8.decode(response.bodyBytes)
          : null;
    } catch (e) {
      _log.info('Could not get the changelog of $tag: $e');
      return null;
    } finally {
      client.close();
    }
  }

  Future<void> setAutomatic(bool on) =>
      _remember(_state.copyWith(automatic: on));

  /// Puts [available] off, but no version after it.
  ///
  /// Whether asked for before or not, it is not to go on by itself then.
  Future<void> postpone() => _remember(
    _state
        .copyWith(
          postponedUntil: _now().add(postponeFor),
          postponedVersion: available?.version,
        )
        .wanted(null),
  );

  /// Its message was closed without an answer: not again before ONT+ is
  /// started the next time.
  void closed() => _closed = available?.version;

  Future<void> skip() async {
    await _remember(
      _state.copyWith(skippedVersion: available?.version).wanted(null),
    );
    if (_progress == null) await _tidy();
    notifyListeners();
  }

  Future<void> _remember(AppUpdateState state) async {
    _state = state;
    notifyListeners();
    try {
      await _store.write(state);
    } on FileSystemException catch (e) {
      _log.warning('Could not keep the update settings: $e');
    }
  }

  /// Whether ONT+ is open in front. From the background Android does not let
  /// the installer open, and often stops the download too; both are made up
  /// for on the way back.
  Future<void> setInFront(bool inFront) async {
    _inFront = inFront;
    if (!inFront) return;
    await load();
    if (_inFront && isWanted) await _start();
  }

  /// Downloads [available] unless it already is, and opens the installer.
  Future<void> downloadAndInstall() async {
    if (available?.apk == null || _progress != null) return;
    final running = _start();
    await _remember(_state.wanted(_now()));
    await running;
  }

  /// One at a time: a cancelled one is let finish first.
  Future<void> _start() async {
    if (_progress != null) return;
    _progress = 0;
    notifyListeners();
    await _running;
    // Cancelled again meanwhile.
    if (_progress == null) return;
    await (_running = _run());
  }

  Future<void> _run() async {
    final version = available?.version;
    final apk = available?.apk;
    if (version == null || apk == null) {
      _progress = null;
      notifyListeners();
      return;
    }
    _cancelled = false;
    _problem = null;
    try {
      final file = await _store.apkOf(version);
      _isReady = await _isWhole(file, apk);
      if (!_isReady) {
        await _downloadWithRetries(apk, file);
        if (_cancelled) return;
        if (!await _isWhole(file, apk)) {
          await file.delete();
          _log.warning('The download of $version is not the file released');
          _problem = AppUpdateProblem.damaged;
          await _remember(_state.wanted(null));
          return;
        }
        _isReady = true;
      }
      if (_cancelled) return;
      if (!_inFront) {
        _log.info('$version is ready and waits for ONT+ to be opened');
        return;
      }
      _log.info('Opening the installer for $version');
      if (!await _install(file.path)) _problem = AppUpdateProblem.installer;
      await _remember(_state.wanted(null));
    } catch (e) {
      // Still wanted: it goes on the next time ONT+ is opened.
      if (!_cancelled) _problem = AppUpdateProblem.offline;
    } finally {
      // After a cancelled one the progress may be that of the next.
      if (!_cancelled) _progress = null;
      notifyListeners();
    }
  }

  Future<void> cancelDownload() async {
    if (_progress == null) return;
    _cancelled = true;
    _progress = null;
    _downloading?.close();
    _log.info('The download was cancelled');
    await _remember(_state.wanted(null));
  }

  /// Downloads [from], going on by itself after an interruption.
  Future<void> _downloadWithRetries(AppUpdateFile from, File to) async {
    var failed = 0;
    while (true) {
      final before = _progress ?? 0;
      try {
        return await _download(from, to);
      } catch (e) {
        if (_cancelled) rethrow;
        _log.info('The download stopped: $e');
        failed = (_progress ?? 0) > before ? 1 : failed + 1;
        // In the background it would only stop again.
        if (!_inFront || failed > _attempts) rethrow;
        await Future<void>.delayed(_pause * failed);
        if (_cancelled) rethrow;
      }
    }
  }

  /// Downloads [from] to [to] by way of a part file, from where that ends.
  Future<void> _download(AppUpdateFile from, File to) async {
    final part = File('${to.path}.part');
    var received = await part.exists() ? await part.length() : 0;
    if (received > from.size) {
      await part.delete();
      received = 0;
    }
    if (received < from.size) {
      final client = _downloading = _client();
      IOSink? sink;
      try {
        final request = http.Request('GET', from.url)
          ..headers['User-Agent'] = AppConst.userAgentAppName;
        if (received > 0) request.headers['Range'] = 'bytes=$received-';
        final response = await client.send(request).timeout(_timeout);
        final goesOn =
            response.statusCode == 206 &&
            (response.headers['content-range'] ?? '').startsWith(
              'bytes $received-',
            );
        if (!goesOn && response.statusCode != 200) {
          // The part does not fit the file: from the start next time.
          if (received > 0 && response.statusCode < 500) await part.delete();
          throw HttpException('Status ${response.statusCode}');
        }
        if (!goesOn) received = 0;
        sink = part.openWrite(
          mode: goesOn ? FileMode.append : FileMode.write,
        );
        var shown = -1;
        await for (final chunk in response.stream.timeout(_timeout)) {
          if (_cancelled) throw const HttpException('Cancelled');
          received += chunk.length;
          if (received > from.size) break;
          sink.add(chunk);
          final percent = received * 100 ~/ from.size;
          if (percent != shown) {
            shown = percent;
            _progress = received / from.size;
            notifyListeners();
            // Lets the disk keep up with a fast network.
            await sink.flush();
          }
        }
      } finally {
        client.close();
        _downloading = null;
        await sink?.close();
      }
      if (received < from.size) throw const HttpException('Not all of it');
    }
    // Too long is caught by the check that follows.
    await part.rename(to.path);
  }

  static Future<bool> _isWhole(File file, AppUpdateFile expected) async {
    if (!await file.exists() || await file.length() != expected.size) {
      return false;
    }
    final path = file.path;
    // Off the UI's isolate: it is some 110 MB.
    return await Isolate.run(() => _sha256Of(path)) == expected.sha256;
  }

  static Future<String> _sha256Of(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();

  static Future<bool> _openInstaller(String path) async {
    try {
      return await _channel.invokeMethod<bool>('install', {'path': path}) ??
          false;
    } on PlatformException catch (e) {
      _log.warning('The installer did not open: ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
