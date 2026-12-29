import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/settings/domain/full_backup_extras.dart';
import 'package:opennutritracker/features/settings/domain/goal_settings_backup.dart';
import 'package:opennutritracker/features/sync/domain/sync_merge.dart';
import 'package:opennutritracker/features/sync/domain/sync_profile.dart';
import 'package:pointycastle/digests/sha256.dart';

/// The profile and settings as one synced item: body profile and units,
/// app settings (theme, accent, kJ, display toggles, food sources, day
/// boundary), goals (calorie adjustment, macro split, meal shares, water)
/// and the profile's name and picture.
///
/// It is merged setting by setting (see [SyncSettingsMerge]) against the
/// state both sides had at the last sync, so a change on one phone travels
/// to the others, also when another setting was changed there. The weight is left out: it
/// follows the newest weigh-in on each phone. Per phone stay AI keys,
/// reminders, health import and the language.
class SyncSettings {
  /// The kind of entry in a sync base.
  static const key = 'settings';
  static const id = 'settings';
  static const fileName = 'sync_settings.json';

  /// One part, so never taken for a meal or recipe photo.
  static const avatarFileName = 'sync_avatar.webp';

  const SyncSettings();

  /// This phone's settings as a record, or null before the first-time
  /// setup (nothing to offer yet).
  Future<({Map<String, dynamic> record, Uint8List? avatar})?>
  captureLocal() async {
    final users = locator<UserRepository>();
    if (!await users.hasUserData()) return null;
    final config = await locator<GetConfigUsecase>().getConfig();
    final profile = SyncProfile(
      user: await users.getUserData(),
      usesImperialHeightUnits: config.usesImperialHeightUnits,
      bodyWeightUnit: config.bodyWeightUnit,
      usesImperialFoodUnits: config.usesImperialFoodUnits,
    ).toJson()..remove('weightKG');
    final goals = GoalSettingsBackup.fromConfigDBO(
      await locator<ConfigRepository>().getConfigDBO(),
    ).toJson();
    final active = locator<GetProfilesUsecase>().getActiveProfile();
    final avatar = await _readAvatar(active?.imagePath);
    final record = <String, dynamic>{
      'v': 1,
      'profile': profile,
      'preferences': AppPreferencesBackup.capture(config).values,
      'goals': goals,
      'name': active?.name ?? '',
      'avatar': avatar == null ? null : _hash(avatar),
    };
    // As it will read back from a bundle: plain JSON.
    return (
      record: jsonDecode(jsonEncode(record)) as Map<String, dynamic>,
      avatar: avatar,
    );
  }

  /// Adds this phone's settings, and its picture, to a sync bundle.
  Future<void> addTo(Archive archive) async {
    final local = await captureLocal();
    if (local == null) return;
    final bytes = utf8.encode(jsonEncode(local.record));
    archive.addFile(ArchiveFile(fileName, bytes.length, bytes));
    final avatar = local.avatar;
    if (avatar != null) {
      archive.addFile(ArchiveFile(avatarFileName, avatar.length, avatar));
    }
  }

  /// The other side's settings, or null when its bundle has none (an older
  /// version, or a phone not set up yet).
  static Map<String, dynamic>? readRemote(Archive archive) {
    final file = archive.findFile(fileName);
    if (file == null) return null;
    try {
      final json = jsonDecode(utf8.decode(file.content as List<int>));
      return json is Map<String, dynamic> ? json : null;
    } catch (_) {
      return null;
    }
  }

  /// Makes this phone's settings [record]'s: profile and units (the weight
  /// staying with the newest weigh-in here), app settings, goals, name and
  /// picture.
  Future<void> apply(Map<String, dynamic> record, Archive archive) async {
    const extras = FullBackupExtras();
    final profile = record['profile'];
    if (profile is Map<String, dynamic>) {
      final user = await locator<UserRepository>().getUserData();
      await extras.applyProfile(
        SyncProfile.fromJson({...profile, 'weightKG': user.weightKG}),
      );
    }
    final preferences = record['preferences'];
    if (preferences is Map<String, dynamic>) {
      await extras.applyPreferences(AppPreferencesBackup(preferences));
    }

    final goals = GoalSettingsBackup.fromJson(record['goals']);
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

    final active = locator<GetProfilesUsecase>().getActiveProfile();
    if (active == null) return;
    var imagePath = active.imagePath;
    final wanted = record['avatar'] as String?;
    final current = await _readAvatar(active.imagePath);
    if (wanted == null) {
      imagePath = null;
    } else if (current == null || _hash(current) != wanted) {
      final file = archive.findFile(avatarFileName);
      final bytes = file == null ? null : file.content as List<int>;
      if (bytes != null && _hash(bytes) == wanted) {
        imagePath = await _storeAvatar(active.id, wanted, bytes);
      }
    }
    final name = record['name'] as String? ?? active.name;
    if (name == active.name && imagePath == active.imagePath) return;
    await locator<UpdateProfileUsecase>().updateProfile(
      ProfileEntity(
        id: active.id,
        name: name,
        imagePath: imagePath,
        createdAt: active.createdAt,
        boxSuffix: active.boxSuffix,
      ),
    );
    final old = active.imagePath;
    if (old != null && old != imagePath) await UserImageStorage.delete(old);
  }

  /// The picture of the profile in use, small enough for a list of
  /// profiles, and which one it is of. Null when it has none; [small] is
  /// null where it could not be made small enough.
  static Future<({String of, Uint8List? small})?> pictureForList() async {
    final path = locator<GetProfilesUsecase>().getActiveProfile()?.imagePath;
    final full = await _readAvatar(path);
    if (full == null) return null;
    final of = _hash(full).substring(0, 12);
    if (full.length <= _listPictureBytes) return (of: of, small: full);
    final made = _listPicture;
    if (made != null && made.of == of) return made;
    return _listPicture = (of: of, small: await _forList(full));
  }

  /// The one made last: every sync asks for it.
  static ({String of, Uint8List? small})? _listPicture;

  static Future<Uint8List?> _forList(Uint8List full) async {
    const attempts = [(112, 60), (96, 50), (72, 45), (56, 40)];
    for (final (side, quality) in attempts) {
      try {
        final small = await FlutterImageCompress.compressWithList(
          full,
          format: CompressFormat.webp,
          quality: quality,
          minWidth: side,
          minHeight: side,
        );
        if (small.isNotEmpty && small.length <= _listPictureBytes) {
          return small;
        }
      } catch (_) {
        break;
      }
    }
    return null;
  }

  /// What fits beside a name in what the home server keeps per profile.
  static const _listPictureBytes = 2150;

  static Future<Uint8List?> _readAvatar(String? imagePath) async {
    if (imagePath == null) return null;
    final sanitized = UserImageStorage.sanitizeRelative(imagePath);
    if (sanitized == null) return null;
    final file = File(await UserImageStorage.absolutePath(sanitized));
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  /// A file named after the picture, so the screens, which cache pictures
  /// by file, show the new one at once.
  static Future<String> _storeAvatar(
    String profileId,
    String hash,
    List<int> bytes,
  ) async {
    final dir = await UserImageStorage.ensureDirectory(UserImageKind.profile);
    final owner = '${profileId}_${hash.substring(0, 12)}';
    await File('${dir.path}/$owner.webp').writeAsBytes(bytes, flush: true);
    return UserImageStorage.relativePathFor(UserImageKind.profile, owner);
  }

  static String _hash(List<int> bytes) => SHA256Digest()
      .process(Uint8List.fromList(bytes))
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

/// The settings of both sides merged one by one, three ways, like the
/// diary's entries: a setting changed on one side since the last sync wins
/// over one that was not, whatever else changed.
class SyncSettingsMerge {
  /// Settings that only make sense together.
  static const _together = {
    'goals.carbGoalPct': 'goals.macros',
    'goals.proteinGoalPct': 'goals.macros',
    'goals.fatGoalPct': 'goals.macros',
    'preferences.useMaterialYou': 'preferences.accent',
    'preferences.accentColor': 'preferences.accent',
    'preferences.dayStartOffsetHours': 'preferences.dayStart',
    'preferences.dayStartOffsetMinutes': 'preferences.dayStart',
    // The food unit and the older switch it is mirrored to.
    'profile.usesImperialFoodUnits': 'units.food',
    'preferences.usesImperialUnits': 'units.food',
  };

  /// Sent since 2.8.6; an earlier record of the same settings lacks them.
  static const _newerPreferences = {
    'diarySortPreferences',
    'scannerPortraitLock',
  };

  /// The merged settings.
  final Map<String, dynamic> record;

  /// Their fingerprints, for the next sync.
  final SyncBase base;

  /// Whether this phone's settings change.
  final bool changesLocal;

  /// Whether the other side lacks something of the merged settings.
  final bool changesRemote;

  const SyncSettingsMerge._({
    required this.record,
    required this.base,
    required this.changesLocal,
    required this.changesRemote,
  });

  /// What a sync base holds for [record]: a fingerprint per setting.
  static SyncBase baseOf(Map<String, dynamic> record) => {
    for (final MapEntry(:key, :value) in _split(record).entries)
      key: syncFingerprint(value),
  };

  /// Merges [local] with [remote] against [base]. Where both changed the
  /// same setting, or there is no base, [localWins] decides.
  static SyncSettingsMerge merge({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required SyncBase? base,
    required bool localWins,
  }) {
    final ours = _split(local);
    final theirs = _split(remote);
    final known = _upgraded(base, local, remote);
    final merged = <String, Map<String, dynamic>>{};
    var changesLocal = false;
    var changesRemote = false;
    for (final id in {...ours.keys, ...theirs.keys}) {
      final l = ours[id];
      final r = theirs[id];
      final lPrint = l == null ? null : syncFingerprint(l);
      final rPrint = r == null ? null : syncFingerprint(r);
      final b = known[id];
      if (b == null && id == 'avatar' && l != null && r != null &&
          lPrint != rPrint &&
          (l[id] == null) != (r[id] == null)) {
        // Never synced before, and only one side has a picture: having none
        // is then nothing anybody chose, and must not take the other's away.
        merged[id] = l[id] == null ? r : l;
        l[id] == null ? changesLocal = true : changesRemote = true;
      } else if (r == null) {
        // A version of ONT+ that does not know this setting: nothing to
        // take, and no reason to send it over and over.
        merged[id] = l!;
        if (lPrint != b) changesRemote = true;
      } else if (l == null) {
        merged[id] = r;
      } else if (lPrint == rPrint) {
        merged[id] = l;
      } else if (b != null && lPrint == b || (rPrint != b && !localWins)) {
        merged[id] = r;
        changesLocal = true;
      } else {
        merged[id] = l;
        changesRemote = true;
      }
    }
    return SyncSettingsMerge._(
      record: _join(merged),
      base: {
        for (final MapEntry(:key, :value) in merged.entries)
          key: syncFingerprint(value),
      },
      changesLocal: changesLocal,
      changesRemote: changesRemote,
    );
  }

  /// Until 2.8.5 a base held one fingerprint of all settings. It still
  /// tells which side is unchanged since.
  static SyncBase _upgraded(
    SyncBase? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    if (base == null) return const {};
    final whole = base[SyncSettings.id];
    if (whole == null) return base;
    for (final record in [local, remote]) {
      final preferences = record['preferences'];
      final asBefore = {
        ...record,
        if (preferences is Map)
          'preferences': {
            for (final MapEntry(:key, :value) in preferences.entries)
              if (!_newerPreferences.contains(key)) key: value,
          },
      };
      if (syncFingerprint(asBefore) == whole) return baseOf(asBefore);
    }
    return const {};
  }

  /// [record] as separate settings: each a map of paths to values.
  static Map<String, Map<String, dynamic>> _split(Map<String, dynamic> record) {
    final settings = <String, Map<String, dynamic>>{};
    void add(String path, Object? value) =>
        (settings[_together[path] ?? path] ??= {})[path] = value;
    for (final MapEntry(:key, :value) in record.entries) {
      if (key == 'v') continue;
      if (value is Map) {
        for (final MapEntry(key: inner, value: setting) in value.entries) {
          add('$key.$inner', setting);
        }
      } else {
        add(key, value);
      }
    }
    return settings;
  }

  static Map<String, dynamic> _join(
    Map<String, Map<String, dynamic>> settings,
  ) {
    final record = <String, dynamic>{'v': 1};
    for (final setting in settings.values) {
      for (final MapEntry(key: path, :value) in setting.entries) {
        final dot = path.indexOf('.');
        if (dot < 0) {
          record[path] = value;
        } else {
          final section =
              (record[path.substring(0, dot)] ??= <String, dynamic>{})
                  as Map<String, dynamic>;
          section[path.substring(dot + 1)] = value;
        }
      }
    }
    return record;
  }
}
