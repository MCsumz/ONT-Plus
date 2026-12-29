import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
/// A download is held to the SHA-256 its release lists before it is opened,
/// and Android itself only installs it over ONT+ when it is signed with the
/// same key.
class AppUpdater extends ChangeNotifier {
  static final _log = Logger('AppUpdater');
  static const _channel = MethodChannel('com.opennutritracker/updates');

  /// How often it looks by itself, at most.
  static const checkEvery = Duration(hours: 12);

  /// How long "Later" puts a version off.
  static const postponeFor = Duration(days: 1);

  static final _latestRelease = Uri.parse(
    '${AppConst.sourceCodeUrl.replaceFirst('//github.com/', '//api.github.com/repos/')}'
    '/releases/latest',
  );
  static const _downloads = '${AppConst.sourceCodeUrl}/releases/download/';

  final AppUpdateStore _store;
  final http.Client Function() _client;
  final DateTime Function() _now;
  final Future<bool> Function(String path) _install;

  AppUpdater({
    AppUpdateStore? store,
    http.Client Function()? client,
    DateTime Function()? now,
    Future<bool> Function(String path)? install,
  }) : _store = store ?? AppUpdateStore(),
       _client = client ?? http.Client.new,
       _now = now ?? DateTime.now,
       _install = install ?? _openInstaller;

  AppUpdateState _state = const AppUpdateState();
  String? _version;
  Future<void>? _loading;
  Future<bool>? _checking;
  http.Client? _downloading;
  double? _progress;
  AppUpdateProblem? _problem;

  bool get automatic => _state.automatic;
  DateTime? get lastCheck => _state.lastCheck;
  String? get currentVersion => _version;
  bool get isChecking => _checking != null;

  /// 0 to 1 while an update downloads.
  double? get progress => _progress;
  AppUpdateProblem? get problem => _problem;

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

  /// Reads what is remembered and drops downloads no longer needed.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final info = await PackageInfo.fromPlatform();
    // "ONT+ Test" installs beside ONT+ and is not on GitHub.
    if (!info.packageName.endsWith('.synctest')) {
      _version = AppUpdate.versionIn(info.version);
    }
    _state = await _store.read();
    try {
      await _store.clearDownloads(keep: available?.version);
    } on FileSystemException catch (e) {
      _log.fine('Old downloads stay: $e');
    }
    notifyListeners();
  }

  /// Looks for a new version when it is time to. True when there is one to
  /// bring up: not put off, not skipped.
  Future<bool> checkIfDue() async {
    await load();
    if (!automatic || _version == null || _progress != null) return false;
    final last = lastCheck;
    final now = _now();
    // A last check in the future means the clock was set back.
    if (last == null ||
        last.isAfter(now) ||
        now.difference(last) >= checkEvery) {
      await check();
      _problem = null;
    }
    final update = available;
    final until = _state.postponedUntil;
    return update != null &&
        update.version != _state.skippedVersion &&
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
    _problem = null;
    notifyListeners();
    final client = _client();
    try {
      final response = await client
          .get(
            _latestRelease,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': AppConst.userAgentAppName,
            },
          )
          .timeout(const Duration(seconds: 15));
      final update = response.statusCode == 200
          ? AppUpdate.fromRelease(
              jsonDecode(utf8.decode(response.bodyBytes))
                  as Map<String, dynamic>,
              _downloads,
            )
          : null;
      if (update == null) {
        _log.fine('No release in the answer (${response.statusCode})');
        _problem = AppUpdateProblem.offline;
        return false;
      }
      await _remember(_state.copyWith(latest: update, lastCheck: _now()));
      return true;
    } catch (e) {
      _log.fine('Could not ask for the newest release: $e');
      _problem = AppUpdateProblem.offline;
      return false;
    } finally {
      client.close();
    }
  }

  Future<void> setAutomatic(bool on) =>
      _remember(_state.copyWith(automatic: on));

  Future<void> postpone() =>
      _remember(_state.copyWith(postponedUntil: _now().add(postponeFor)));

  Future<void> skip() =>
      _remember(_state.copyWith(skippedVersion: available?.version));

  Future<void> _remember(AppUpdateState state) async {
    _state = state;
    notifyListeners();
    try {
      await _store.write(state);
    } on FileSystemException catch (e) {
      _log.warning('Could not keep the update settings: $e');
    }
  }

  /// Downloads [available] unless it already is, and opens the installer.
  Future<void> downloadAndInstall() async {
    final version = available?.version;
    final apk = available?.apk;
    if (version == null || apk == null || _progress != null) return;
    _problem = null;
    _progress = 0;
    notifyListeners();
    final client = _downloading = _client();
    try {
      final file = await _store.apkOf(version);
      if (!await _isWhole(file, apk)) {
        await _download(client, apk, file);
        if (_downloading != client) return;
        if (!await _isWhole(file, apk)) {
          await file.delete();
          _problem = AppUpdateProblem.damaged;
          return;
        }
      }
      if (_downloading != client) return;
      if (!await _install(file.path)) _problem = AppUpdateProblem.installer;
    } catch (e) {
      // Closing the client to cancel ends up here too.
      _log.fine('Download stopped: $e');
      if (_downloading == client) _problem = AppUpdateProblem.offline;
    } finally {
      client.close();
      if (_downloading == client) {
        _downloading = null;
        _progress = null;
        notifyListeners();
      }
    }
  }

  void cancelDownload() {
    final client = _downloading;
    if (client == null) return;
    _downloading = null;
    _progress = null;
    client.close();
    notifyListeners();
  }

  Future<void> _download(
    http.Client client,
    AppUpdateFile from,
    File to,
  ) async {
    final response = await client
        .send(
          http.Request('GET', from.url)
            ..headers['User-Agent'] = AppConst.userAgentAppName,
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('Status ${response.statusCode}');
    }
    final part = File('${to.path}.part');
    final sink = part.openWrite();
    var received = 0;
    var shown = 0;
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        if (_downloading != client) throw const HttpException('Cancelled');
        received += chunk.length;
        if (received > from.size) throw const HttpException('Too long');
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
      await sink.close();
    }
    await part.rename(to.path);
  }

  static Future<bool> _isWhole(File file, AppUpdateFile expected) async {
    if (!await file.exists() || await file.length() != expected.size) {
      return false;
    }
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == expected.sha256;
  }

  static Future<bool> _openInstaller(String path) async {
    try {
      return await _channel.invokeMethod<bool>('install', {'path': path}) ??
          false;
    } on PlatformException catch (e) {
      _log.warning('Installer did not open: ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
