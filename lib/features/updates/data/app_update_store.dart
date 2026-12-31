import 'dart:convert';
import 'dart:io';

import 'package:opennutritracker/features/updates/domain/app_update.dart';
import 'package:path_provider/path_provider.dart';

/// What the updater remembers on this phone.
class AppUpdateState {
  /// Look for a new version by itself.
  final bool automatic;
  final DateTime? lastCheck;

  /// [postponedVersion] is not to be brought up again before this.
  final DateTime? postponedUntil;

  /// The one put off. A later one is brought up all the same.
  final String? postponedVersion;

  /// Not to be brought up at all; a later one is.
  final String? skippedVersion;

  /// The newest release as of [lastCheck].
  final AppUpdate? latest;

  /// When its installation was asked for, while that has not opened yet.
  final DateTime? wantedAt;

  const AppUpdateState({
    this.automatic = true,
    this.lastCheck,
    this.postponedUntil,
    this.postponedVersion,
    this.skippedVersion,
    this.latest,
    this.wantedAt,
  });

  AppUpdateState copyWith({
    bool? automatic,
    DateTime? lastCheck,
    DateTime? postponedUntil,
    String? postponedVersion,
    String? skippedVersion,
    AppUpdate? latest,
  }) => AppUpdateState(
    automatic: automatic ?? this.automatic,
    lastCheck: lastCheck ?? this.lastCheck,
    postponedUntil: postponedUntil ?? this.postponedUntil,
    postponedVersion: postponedVersion ?? this.postponedVersion,
    skippedVersion: skippedVersion ?? this.skippedVersion,
    latest: latest ?? this.latest,
    wantedAt: wantedAt,
  );

  AppUpdateState wanted(DateTime? at) => AppUpdateState(
    automatic: automatic,
    lastCheck: lastCheck,
    postponedUntil: postponedUntil,
    postponedVersion: postponedVersion,
    skippedVersion: skippedVersion,
    latest: latest,
    wantedAt: at,
  );

  Map<String, dynamic> toJson() => {
    'automatic': automatic,
    'lastCheck': lastCheck?.toIso8601String(),
    'postponedUntil': postponedUntil?.toIso8601String(),
    'postponedVersion': postponedVersion,
    'skippedVersion': skippedVersion,
    'latest': latest?.toJson(),
    'wantedAt': wantedAt?.toIso8601String(),
  };

  factory AppUpdateState.fromJson(Map<String, dynamic> json) {
    DateTime? date(String key) => DateTime.tryParse(json[key] as String? ?? '');
    return AppUpdateState(
      automatic: json['automatic'] as bool? ?? true,
      lastCheck: date('lastCheck'),
      postponedUntil: date('postponedUntil'),
      postponedVersion: json['postponedVersion'] as String?,
      skippedVersion: json['skippedVersion'] as String?,
      latest: AppUpdate.fromJson(json['latest']),
      wantedAt: date('wantedAt'),
    );
  }
}

/// Keeps [AppUpdateState] in the app's support folder, and downloads in its
/// cache, where the system may clear them.
class AppUpdateStore {
  final Future<Directory> Function() _supportDir;
  final Future<Directory> Function() _cacheDir;

  AppUpdateStore({
    Future<Directory> Function()? supportDir,
    Future<Directory> Function()? cacheDir,
  }) : _supportDir = supportDir ?? getApplicationSupportDirectory,
       _cacheDir = cacheDir ?? getTemporaryDirectory;

  /// The last write, done or not.
  Future<void> _written = Future.value();

  Future<File> get _file async =>
      File('${(await _supportDir()).path}/ont_updates.json');

  Future<AppUpdateState> read() async {
    await _written;
    try {
      return AppUpdateState.fromJson(
        jsonDecode(await (await _file).readAsString()) as Map<String, dynamic>,
      );
    } catch (_) {
      return const AppUpdateState();
    }
  }

  /// One after the other, so that the last one asked for is what stays.
  Future<void> write(AppUpdateState state) {
    final written = _written.then((_) => _write(state));
    _written = written.catchError((_) {});
    return written;
  }

  Future<void> _write(AppUpdateState state) async {
    final file = await _file;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(state.toJson()), flush: true);
    await tmp.rename(file.path);
  }

  Future<Directory> get _downloads async =>
      Directory('${(await _cacheDir()).path}/updates');

  /// Where the APK of [version] is kept. The folder is the one
  /// `update_file_paths.xml` lets the system installer read.
  Future<File> apkOf(String version) async {
    final dir = await _downloads;
    await dir.create(recursive: true);
    return File('${dir.path}/ONT-Plus-$version.apk');
  }

  /// Drops every download but the one of [keep], whole or begun. True when
  /// that one is there as a whole.
  Future<bool> clearDownloads({String? keep}) async {
    final dir = await _downloads;
    if (!await dir.exists()) return false;
    final wanted = 'ONT-Plus-$keep.apk';
    var isWhole = false;
    await for (final file in dir.list()) {
      final name = file.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (keep != null && name == wanted) {
        isWhole = true;
      } else if (keep == null || name != '$wanted.part') {
        await file.delete(recursive: true);
      }
    }
    return isWhole;
  }
}
