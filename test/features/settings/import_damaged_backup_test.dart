import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/dbo/tracked_day_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/custom_activity_template_repository.dart';
import 'package:opennutritracker/core/data/repository/favourite_meal_repository.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/data/repository/tracked_day_repository.dart';
import 'package:opennutritracker/core/data/repository/user_activity_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/settings/domain/export_import_failure.dart';
import 'package:opennutritracker/features/settings/domain/full_backup_extras.dart';
import 'package:opennutritracker/features/settings/domain/usecase/import_data_usecase.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/export_import_bloc.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../helpers/hive_test_setup.dart';
import '../../helpers/sync_test_phone.dart';

void main() {
  late Directory root;
  late PathProviderPlatform originalPaths;

  setUp(() {
    root = Directory.systemTemp.createTempSync('ont_damaged_backup');
    Hive.init(root.path);
    registerHiveAdaptersOnce();
    originalPaths = PathProviderPlatform.instance;
  });
  tearDown(() async {
    PathProviderPlatform.instance = originalPaths;
    await locator.reset();
    await Hive.close();
    root.deleteSync(recursive: true);
  });

  Future<bool> import(Archive archive) => ImportDataUsecase(
    locator<UserActivityRepository>(),
    locator<IntakeRepository>(),
    locator<TrackedDayRepository>(),
    locator<RecipeRepository>(),
    locator<WeightLogRepository>(),
    locator<CustomActivityTemplateRepository>(),
    locator<ConfigRepository>(),
    locator<FavouriteMealRepository>(),
    extras: const FullBackupExtras(),
  ).importArchive(
    archive,
    ExportImportBloc.userActivityJsonFileName,
    ExportImportBloc.userIntakeJsonFileName,
    ExportImportBloc.trackedDayJsonFileName,
    ExportImportBloc.recipeJsonFileName,
    ExportImportBloc.weightLogJsonFileName,
    ExportImportBloc.customActivityTemplateJsonFileName,
  );

  test('a backup with one damaged file changes nothing at all', () async {
    final phone = await TestPhone.create(root, 'a');
    final whole = {
      ExportImportBloc.userActivityJsonFileName: '[]',
      ExportImportBloc.userIntakeJsonFileName: '[]',
      ExportImportBloc.trackedDayJsonFileName: jsonEncode([
        TrackedDayDBO(
          day: DateTime(2027),
          calorieGoal: 2000,
          caloriesTracked: 600,
        ).toJson(),
      ]),
      for (final file in (await phone.bundle()).files)
        file.name: utf8.decode(file.content as List<int>),
      FullBackupExtras.waterFileName: jsonEncode([
        {'id': 'w', 'dateTime': '2027-01-01T12:00:00.000', 'amountMl': 250},
      ]),
    };
    Archive archive([String? damaged]) {
      final archive = Archive();
      for (final MapEntry(:key, :value) in whole.entries) {
        final text = key == damaged
            ? value.substring(0, value.length ~/ 2)
            : value;
        final bytes = utf8.encode(text);
        archive.addFile(ArchiveFile(key, bytes.length, bytes));
      }
      return archive;
    }

    for (final damaged in [
      FullBackupExtras.waterFileName,
      FullBackupExtras.fastingFileName,
      FullBackupExtras.customMealsFileName,
      FullBackupExtras.profileFileName,
      FullBackupExtras.preferencesFileName,
    ]) {
      expect(whole, contains(damaged));
      await expectLater(
        import(archive(damaged)),
        throwsA(
          isA<ExportImportFailure>().having(
            (failure) => failure.reason,
            'reason',
            ExportImportFailureReason.unreadableOrWrongFormat,
          ),
        ),
        reason: damaged,
      );
      expect(phone.db.trackedDayBox.values, isEmpty, reason: damaged);
      expect(phone.db.waterIntakeBox.values, isEmpty, reason: damaged);
    }

    expect(await import(archive()), isTrue);
    expect(phone.db.trackedDayBox.values.single.caloriesTracked, 600);
    expect(phone.db.waterIntakeBox.values.single.amountMl, 250);
  });
}
