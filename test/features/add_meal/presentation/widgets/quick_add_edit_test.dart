import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/data/dbo/meal_nutriments_dbo.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/entry_photo.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/add_meal/presentation/widgets/quick_add_bottom_sheet.dart';
import 'package:opennutritracker/features/meal_detail/meal_detail_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';

import '../../../../helpers/test_l10n.dart';

// ⋮ → Edit on a logged Quick add entry opens the Quick add form filled in,
// so its name, calories, macros, photo and meal can all be corrected, on a
// sheet with nothing else on it. (A tap opens its food screen, as for any
// entry.)

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

/// Logged with Quick add: per 100 g, logged as 100 g, so the totals are
/// the typed values. [amount] other than 100 is an entry since scaled.
IntakeEntity _quickAdd({
  double amount = 100,
  double kcal = 550,
  double? carbs = 60,
  double? fat = 20,
  double? protein = 30,
  String name = 'Thunfischbrot',
  String? photo,
}) => IntakeEntity(
  id: 'quick-entry',
  unit: 'g',
  amount: amount,
  type: IntakeTypeEntity.dinner,
  meal: MealEntity(
    code: 'quick-1',
    name: name,
    url: null,
    mealQuantity: '100',
    mealUnit: 'gml',
    servingQuantity: null,
    servingUnit: 'gml',
    servingSize: '',
    nutriments: MealNutrimentsEntity(
      energyKcal100: kcal,
      carbohydrates100: carbs,
      fat100: fat,
      proteins100: protein,
      sugars100: null,
      saturatedFat100: null,
      fiber100: null,
    ),
    source: MealSourceEntity.custom,
    localImagePath: photo,
  ),
  dateTime: DateTime(2026, 12, 6, 19),
);

void main() {
  late Directory documents;
  late List<String> picked;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('ont_quick_edit_');
    PathProviderPlatform.instance = _FakePathProvider(documents.path);
    picked = [];
    EntryPhoto.pick = (source, ownerId) async {
      picked.add(ownerId);
      final relative = 'meal_images/$ownerId.webp';
      File('${documents.path}/$relative')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      return relative;
    };
  });

  tearDown(() async {
    await GetIt.instance.reset();
    if (documents.existsSync()) documents.deleteSync(recursive: true);
  });

  Future<LoggedIntakeEdit? Function()> openEditor(
    WidgetTester tester,
    IntakeEntity entry, {
    bool usesKj = false,
  }) async {
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    LoggedIntakeEdit? result;
    await tester.pumpWidget(
      ChangeNotifierProvider<EnergyUnitProvider>(
        create: (_) => EnergyUnitProvider(usesKilojoules: usesKj),
        child: MaterialApp(
          localizationsDelegates: const [S.delegate],
          supportedLocales: S.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await openLoggedIntakeEditor(
                  context,
                  entry,
                  DateTime(2026, 12, 6),
                  false,
                  quickAddForm: true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return () => result;
  }

  Finder field(String identifier) => find.descendant(
    of: find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.identifier == identifier,
    ),
    matching: find.byType(TextField),
  );

  String text(WidgetTester tester, String identifier) =>
      tester.widget<TextField>(field(identifier)).controller!.text;

  Future<void> type(WidgetTester tester, String identifier, String value) async {
    await tester.enterText(field(identifier), value);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    final button = find.text(l10nEn.saveChangesLabel);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// The file calls finish on the real clock and resume on the test's.
  Future<void> settleFiles(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  testWidgets('opens filled in, with Save changes and no keyboard', (
    tester,
  ) async {
    await openEditor(tester, _quickAdd());

    expect(text(tester, 'quick-add-title'), 'Thunfischbrot');
    expect(text(tester, 'quick-add-energy'), '550');
    expect(text(tester, 'quick-add-carbs'), '60');
    expect(text(tester, 'quick-add-fat'), '20');
    expect(text(tester, 'quick-add-protein'), '30');
    expect(find.text(l10nEn.saveChangesLabel), findsOneWidget);
    expect(find.text(l10nEn.quickAddSubmitLabel), findsNothing);
    expect(
      tester.widget<TextField>(field('quick-add-title')).autofocus,
      isFalse,
      reason: 'the whole entry shows, not a keyboard over it',
    );
    // Not the food screen with its amount and unit.
    expect(find.byType(MealDetailScreen), findsNothing);
  });

  testWidgets('saving untouched changes nothing', (tester) async {
    final result = await openEditor(tester, _quickAdd(amount: 150));

    await save(tester);

    final edit = result()!;
    expect(edit.amount, 150);
    expect(edit.nutriments, isNull);
    expect(edit.name, isNull);
    expect(edit.photoChanged, isFalse);
    expect(edit.type, IntakeTypeEntity.dinner);
    expect(
      edit.toUpdateFields().keys,
      unorderedEquals(['amount', 'unit', 'type']),
    );
  });

  testWidgets('corrected calories and macros are saved as typed', (
    tester,
  ) async {
    final result = await openEditor(tester, _quickAdd());

    await type(tester, 'quick-add-energy', '610');
    await type(tester, 'quick-add-protein', '42,5');
    await save(tester);

    final edit = result()!;
    expect(edit.amount, 100);
    expect(edit.unit, 'g');
    final n = edit.nutriments!;
    expect(n.energyKcal100, 610);
    expect(n.carbohydrates100, 60);
    expect(n.fat100, 20);
    expect(n.proteins100, 42.5);
    expect(edit.name, isNull, reason: 'the name was left alone');
    expect(edit.toUpdateFields()['nutriments'], isA<MealNutrimentsDBO>());
  });

  testWidgets('a scaled entry opens with its totals and saves them', (
    tester,
  ) async {
    // 150 g of 200 kcal / 10 g carbs per 100 g.
    final result = await openEditor(
      tester,
      _quickAdd(amount: 150, kcal: 200, carbs: 10, fat: null, protein: 4),
    );

    expect(text(tester, 'quick-add-energy'), '300');
    expect(text(tester, 'quick-add-carbs'), '15');
    expect(text(tester, 'quick-add-fat'), '', reason: 'never given');
    expect(text(tester, 'quick-add-protein'), '6');

    await type(tester, 'quick-add-carbs', '20');
    await save(tester);

    final edit = result()!;
    expect(edit.amount, 100, reason: 'back to 100 g holding the totals');
    expect(edit.nutriments!.energyKcal100, 300);
    expect(edit.nutriments!.carbohydrates100, 20);
    expect(edit.nutriments!.fat100, isNull);
    expect(edit.nutriments!.proteins100, 6);
  });

  testWidgets('a cleared macro is saved as not given', (tester) async {
    final result = await openEditor(tester, _quickAdd());

    await type(tester, 'quick-add-fat', '');
    await save(tester);

    expect(result()!.nutriments!.fat100, isNull);
  });

  testWidgets('calories are edited in kJ when the app shows kJ', (
    tester,
  ) async {
    final result = await openEditor(tester, _quickAdd(kcal: 500), usesKj: true);

    expect(text(tester, 'quick-add-energy'), '2092');
    await type(tester, 'quick-add-energy', '4184');
    await save(tester);

    expect(result()!.nutriments!.energyKcal100, closeTo(1000, 0.01));
  });

  testWidgets('no calories, no saving', (tester) async {
    final result = await openEditor(tester, _quickAdd());

    await type(tester, 'quick-add-energy', '');
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text(l10nEn.saveChangesLabel),
        matching: find.byType(FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
    expect(result(), isNull);
  });

  testWidgets('a new name is saved, a cleared one becomes "Quick add"', (
    tester,
  ) async {
    var result = await openEditor(tester, _quickAdd());
    await type(tester, 'quick-add-title', '  Tuna sandwich ');
    await save(tester);
    expect(result()!.name, 'Tuna sandwich');
    expect(result()!.nutriments, isNull);

    result = await openEditor(tester, _quickAdd(photo: 'meal_images/q.webp'));
    await type(tester, 'quick-add-title', '');
    await save(tester);
    expect(result()!.name, l10nEn.quickAddDefaultName);
  });

  testWidgets('the entry can move to another meal', (tester) async {
    final result = await openEditor(tester, _quickAdd());

    await tester.tap(find.text(l10nEn.lunchLabel));
    await tester.pumpAndSettle();
    await save(tester);

    expect(result()!.type, IntakeTypeEntity.lunch);
  });

  group('photo', () {
    Future<void> tapButton(WidgetTester tester, String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('a photo added later is saved under a fresh name', (
      tester,
    ) async {
      final result = await openEditor(tester, _quickAdd());

      await tapButton(tester, l10nEn.mealImageTakePhoto);
      await save(tester);
      await settleFiles(tester);

      final edit = result()!;
      expect(picked.single, startsWith('entry_quick-entry_'));
      expect(edit.photoChanged, isTrue);
      expect(edit.localImagePath, 'meal_images/${picked.single}.webp');
      expect(
        File('${documents.path}/meal_images/${picked.single}.webp')
            .existsSync(),
        isTrue,
      );
    });

    testWidgets("removing the entry's own photo keeps its file", (
      tester,
    ) async {
      final original = File('${documents.path}/meal_images/quick-1.webp')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
      final result = await openEditor(
        tester,
        _quickAdd(photo: 'meal_images/quick-1.webp'),
      );

      await tester.tap(find.byTooltip(l10nEn.mealImageRemove));
      await tester.pumpAndSettle();
      await save(tester);
      await settleFiles(tester);

      expect(result()!.photoChanged, isTrue);
      expect(result()!.localImagePath, isNull);
      expect(original.existsSync(), isTrue);
    });

    testWidgets('a photo taken and backed out of is deleted', (tester) async {
      final result = await openEditor(tester, _quickAdd());

      await tapButton(tester, l10nEn.mealImagePickFromGallery);
      final file = File('${documents.path}/meal_images/${picked.single}.webp');
      expect(file.existsSync(), isTrue);
      // Dragged away, as a sheet is closed.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await settleFiles(tester);

      expect(result(), isNull);
      expect(file.existsSync(), isFalse);
    });

    Future<void> openNew(WidgetTester tester) async {
      tester.view.physicalSize = const Size(600, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<EnergyUnitProvider>(
          create: (_) => EnergyUnitProvider(),
          child: MaterialApp(
            localizationsDelegates: const [S.delegate],
            supportedLocales: S.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => QuickAddBottomSheet(
                      intakeType: IntakeTypeEntity.lunch,
                      day: DateTime(2026, 12, 6),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    File stored(String ownerId) =>
        File('${documents.path}/meal_images/$ownerId.webp');

    testWidgets('another photo takes the place of the first in a new entry', (
      tester,
    ) async {
      await openNew(tester);
      String shown() {
        final image = tester
            .widget<Image>(
              find.descendant(
                of: find.byWidgetPredicate(
                  (w) =>
                      w is Semantics &&
                      w.properties.identifier == 'quick-add-photo-preview',
                ),
                matching: find.byType(Image),
              ),
            )
            .image;
        final file = image is ResizeImage ? image.imageProvider : image;
        return (file as FileImage).file.path;
      }

      await tapButton(tester, l10nEn.mealImagePickFromGallery);
      expect(shown(), endsWith('${picked.single}.webp'));
      await tapButton(tester, l10nEn.mealImagePickFromGallery);

      // Under the same name the first stayed on screen.
      expect(picked.toSet(), hasLength(2));
      expect(shown(), endsWith('${picked.last}.webp'));

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await settleFiles(tester);
      for (final owner in picked) {
        expect(stored(owner).existsSync(), isFalse);
      }
    });
  });
}
