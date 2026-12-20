import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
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
import 'package:opennutritracker/features/sync/domain/sync_profile.dart';
import 'package:pointycastle/digests/sha256.dart';

/// The profile and settings as one synced item: body profile and units,
/// app settings (theme, accent, kJ, display toggles, food sources, day
/// boundary), goals (calorie adjustment, macro split, meal shares, water)
/// and the profile's name and picture.
///
/// It is merged like any entry — against the state both sides had at the
/// last sync — so a change on one phone travels to the others, and a phone
/// that changed nothing takes the other's. The weight is left out: it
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
    await extras.restoreProfile(archive);
    await extras.restorePreferences(archive);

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
