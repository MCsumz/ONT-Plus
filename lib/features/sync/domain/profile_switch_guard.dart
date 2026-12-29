import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/switch_profile_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/sync_profile.dart';
import 'package:path_provider/path_provider.dart';

/// Each profile's theme, units and other app preferences while another one
/// is in use. The app keeps one set of them for the whole phone; they sync
/// with the profile, though, so without this one person's theme would reach
/// the other's phones.
///
/// In the app's support folder: no diary content, no secrets.
class ProfilePreferencesStore {
  final Future<Directory> Function() _folder;

  ProfilePreferencesStore({Future<Directory> Function()? folder})
    : _folder = folder ?? getApplicationSupportDirectory;

  Future<File> get _file async =>
      File('${(await _folder()).path}/profile_preferences.json');

  Future<Map<String, dynamic>> _read() async {
    final file = await _file;
    if (!await file.exists()) return {};
    try {
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, dynamic> ? json : {};
    } on FormatException {
      return {};
    }
  }

  Future<void> _write(Map<String, dynamic> json) async {
    final file = await _file;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(file.path);
  }

  Future<void> save(String profileId, Map<String, dynamic> preferences) async =>
      _write({...await _read(), profileId: preferences});

  Future<Map<String, dynamic>?> of(String profileId) async {
    final preferences = (await _read())[profileId];
    return preferences is Map<String, dynamic> ? preferences : null;
  }

  Future<void> forget(String profileId) async {
    final all = await _read();
    if (all.remove(profileId) != null) await _write(all);
  }
}

/// Keeps the home sync away while the profile changes, and gives each
/// profile its own app preferences back.
///
/// None of it may keep the user off the other profile, so what fails is
/// logged and left.
class ProfileSwitchGuard implements ProfileSwitchHooks {
  static final _log = Logger('ProfileSwitchGuard');

  final HomeSync _homeSync;
  final ProfilePreferencesStore _store;

  ProfileSwitchGuard(this._homeSync, {ProfilePreferencesStore? store})
    : _store = store ?? ProfilePreferencesStore();

  @override
  Future<void> beforeSwitch() =>
      _try('finish syncing', _homeSync.pauseForSwitch);

  @override
  void afterSwitch() => _homeSync.resumeAfterSwitch();

  @override
  Future<void> leaving(String profileId) => _try('keep preferences', () async {
    final config = await locator<GetConfigUsecase>().getConfig();
    await _store.save(profileId, {
      'preferences': AppPreferencesBackup.capture(config).values,
      'usesImperialHeightUnits': config.usesImperialHeightUnits,
      'bodyWeightUnit': config.bodyWeightUnit.name,
      'usesImperialFoodUnits': config.usesImperialFoodUnits,
    });
  });

  @override
  Future<void> entered(String profileId) => _try('restore preferences', () async {
    // A new profile starts with what the phone is set to.
    final kept = await _store.of(profileId);
    if (kept == null) return;
    final config = locator<AddConfigUsecase>();
    final preferences = kept['preferences'];
    if (preferences is Map<String, dynamic>) {
      final backup = AppPreferencesBackup(preferences);
      await backup.applyTo(config);
      // Only the setting: the switch then moves this profile's rows to it.
      if (backup.dayStartOffset case (final hours, final minutes)) {
        await locator<ConfigDataSource>().setConfigDayStartOffset(
          hours,
          minutes,
        );
      }
    }
    if (kept['usesImperialHeightUnits'] case final bool imperial) {
      await config.setConfigUsesImperialHeightUnits(imperial);
    }
    for (final unit in BodyWeightUnit.values) {
      if (unit.name == kept['bodyWeightUnit']) {
        await config.setConfigBodyWeightUnit(unit);
      }
    }
    if (kept['usesImperialFoodUnits'] case final bool imperial) {
      await config.setConfigUsesImperialFoodUnits(imperial);
    }
  });

  Future<void> _try(String what, Future<void> Function() action) async {
    try {
      await action();
    } catch (e, st) {
      _log.warning('Could not $what on a profile switch', e, st);
    }
  }
}
