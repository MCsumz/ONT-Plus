import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/dbo/intake_type_dbo.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/domain/usecase/move_intake_usecase.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/presentation/widgets/share_qr_dialog.dart';
import 'package:opennutritracker/features/home/domain/entity/shared_meal_payload.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/intake_card.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_sort_type.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/core/utils/vertical_list_popup_menu_selections.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/intake_vertical_list.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';
import '../../../../helpers/test_l10n.dart';

/// What a drag between meals did, in order (#1317 review).
final _dropLog = <String>[];

/// Holds the add of a drag open, as a slow write would.
Completer<void>? _addGate;

/// Writes like the real blocs: each under the tracked-day lock.
class _FakeMealDetailBloc extends Fake implements MealDetailBloc {
  @override
  Future<void> addIntake(
    BuildContext context,
    String unit,
    String amountText,
    IntakeTypeEntity type,
    MealEntity meal,
    DateTime day,
  ) => withTrackedDayLock(() async {
    await _addGate?.future;
    _dropLog.add('add');
  });
}

/// Stores a move like the real repository; the usecase holds the lock.
class _FakeIntakeRepository extends Fake implements IntakeRepository {
  @override
  Future<IntakeEntity?> updateIntake(
    String intakeId,
    Map<String, dynamic> fields,
  ) async {
    await _addGate?.future;
    _dropLog.add('move to ${(fields['type'] as IntakeTypeDBO).name}');
    return null;
  }
}

class _FakeHomeBloc extends Fake implements HomeBloc {
  @override
  Future<void> deleteIntakeItem(IntakeEntity intakeEntity) =>
      withTrackedDayLock(() async => _dropLog.add('delete'));

  @override
  void add(HomeEvent event) {}
}

class _FakeDiaryBloc extends Fake implements DiaryBloc {
  @override
  void add(DiaryEvent event) {}
}

class _FakeCalendarDayBloc extends Fake implements CalendarDayBloc {
  @override
  void add(CalendarDayEvent event) {}
}

/// Single-profile stub: with only one profile the "Copy to profile" menu
/// item stays hidden, so the section menu matches its pre-multi-profile
/// shape in these tests.
class _SingleProfileGetProfilesUsecase implements GetProfilesUsecase {
  static final _profile = ProfileEntity(
    id: 'p1',
    name: 'Me',
    createdAt: DateTime(2026, 1, 1),
    boxSuffix: '',
  );

  @override
  List<ProfileEntity> getProfiles() => [_profile];

  @override
  String get activeProfileId => 'p1';

  @override
  ProfileEntity? getActiveProfile() => _profile;
}

class _RecipeDataSource extends Fake implements RecipeDataSource {
  final _recipes = <String, RecipeDBO>{};

  @override
  Future<void> saveRecipe(RecipeDBO recipe) async {
    _recipes[recipe.id] = recipe;
  }

  @override
  RecipeDBO? getRecipeById(String id) => _recipes[id];
}

IntakeEntity _buildIntake({
  String id = 'test-intake',
  String name = 'Test Meal',
  required double amount,
  required double kcal100,
  required double carbs100,
  required double fat100,
  required double protein100,
}) {
  return IntakeEntity(
    id: id,
    unit: 'g',
    amount: amount,
    type: IntakeTypeEntity.breakfast,
    dateTime: DateTime(2026, 1, 1),
    meal: MealEntity(
      code: 'test-meal',
      name: name,
      url: null,
      mealQuantity: '100',
      mealUnit: 'g',
      servingQuantity: null,
      servingUnit: 'g',
      servingSize: '100 g',
      nutriments: MealNutrimentsEntity(
        energyKcal100: kcal100,
        carbohydrates100: carbs100,
        fat100: fat100,
        proteins100: protein100,
        sugars100: null,
        saturatedFat100: null,
        fiber100: null,
      ),
      source: MealSourceEntity.custom,
    ),
  );
}

Widget _wrapWithMaterial(Widget child) {
  return ChangeNotifierProvider<EnergyUnitProvider>(
    create: (_) => EnergyUnitProvider(),
    child: MaterialApp(
      localizationsDelegates: const [S.delegate],
      supportedLocales: S.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  setUpAll(() {
    final locator = GetIt.instance;
    locator.registerSingleton<RecipeRepository>(
      RecipeRepository(_RecipeDataSource()),
    );
    locator.registerFactory<MealDetailBloc>(_FakeMealDetailBloc.new);
    locator.registerFactory<HomeBloc>(_FakeHomeBloc.new);
    locator.registerSingleton<MoveIntakeUsecase>(
      MoveIntakeUsecase(_FakeIntakeRepository()),
    );
    locator.registerFactory<DiaryBloc>(_FakeDiaryBloc.new);
    locator.registerFactory<CalendarDayBloc>(_FakeCalendarDayBloc.new);
    locator.registerFactory<GetProfilesUsecase>(
      _SingleProfileGetProfilesUsecase.new,
    );
  });

  tearDownAll(() {
    GetIt.instance.reset();
  });

  // 100 g intake of food with 200 kcal/100g, 20 g carbs/100g, 10 g fat/100g, 5 g protein/100g
  // → totals: 200 kcal, 20 g C, 10 g F, 5 g P
  final intakes = [
    _buildIntake(
      amount: 100,
      kcal100: 200,
      carbs100: 20,
      fat100: 10,
      protein100: 5,
    ),
  ];

  String headerWithMacros() =>
      '200 ${l10nEn.kcalLabel}\n'
      '20 ${l10nEn.carbsLabelShort}  '
      '10 ${l10nEn.fatLabelShort}  '
      '5 ${l10nEn.proteinLabelShort}';

  String headerKcalOnly() => '200 ${l10nEn.kcalLabel}';

  // A tap opens every entry's food screen; ⋮ → Edit is for Quick add
  // entries only, whose name, calories and macros are their own.
  group('Edit in the menu', () {
    Future<(List<String>, List<String>)> pump(
      WidgetTester tester,
      IntakeEntity entry,
    ) async {
      final tapped = <String>[];
      final edited = <String>[];
      await tester.pumpWidget(
        _wrapWithMaterial(
          IntakeVerticalList(
            day: DateTime(2026, 1, 1),
            title: 'Breakfast',
            listIcon: Icons.bakery_dining_outlined,
            addMealType: AddMealType.breakfastType,
            intakeList: [entry],
            usesImperialUnits: false,
            onDeleteIntakeCallback: (_, _) {},
            onItemTappedCallback: (_, intake, _) => tapped.add(intake.id),
            onEditQuickAddCallback: (_, intake, _) => edited.add(intake.id),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (tapped, edited);
    }

    Future<void> openMenu(WidgetTester tester, String id) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey(id)),
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a Quick add entry has Edit first, opening its form', (
      tester,
    ) async {
      final entry = _buildIntake(
        id: 'quick',
        amount: 100,
        kcal100: 200,
        carbs100: 20,
        fat100: 10,
        protein100: 5,
      );
      final (tapped, edited) = await pump(tester, entry);

      await openMenu(tester, 'quick');
      final labels = [
        l10nEn.editEntryLabel,
        l10nEn.moveToMealLabel,
        l10nEn.shareFoodLabel,
      ];
      for (var i = 1; i < labels.length; i++) {
        expect(
          tester.getTopLeft(find.text(labels[i])).dy,
          greaterThan(tester.getTopLeft(find.text(labels[i - 1])).dy),
          reason: '${labels[i - 1]} comes first',
        );
      }
      await tester.tap(find.text(l10nEn.editEntryLabel));
      await tester.pumpAndSettle();

      expect(edited, ['quick']);
      expect(tapped, isEmpty);
    });

    testWidgets('a tap on a Quick add entry opens its food screen', (
      tester,
    ) async {
      final entry = _buildIntake(
        id: 'quick',
        name: 'Quick lunch',
        amount: 100,
        kcal100: 200,
        carbs100: 20,
        fat100: 10,
        protein100: 5,
      );
      final (tapped, edited) = await pump(tester, entry);

      await tester.tap(find.text('Quick lunch'));
      await tester.pumpAndSettle();

      expect(tapped, ['quick']);
      expect(edited, isEmpty);
    });

    testWidgets('a database food has no Edit', (tester) async {
      final custom = _buildIntake(
        id: 'db',
        amount: 100,
        kcal100: 200,
        carbs100: 20,
        fat100: 10,
        protein100: 5,
      );
      final entry = IntakeEntity(
        id: custom.id,
        unit: custom.unit,
        amount: custom.amount,
        type: custom.type,
        dateTime: custom.dateTime,
        meal: MealEntity(
          code: '4001234567890',
          name: 'Skyr',
          url: null,
          mealQuantity: '100',
          mealUnit: 'g',
          servingQuantity: null,
          servingUnit: 'g',
          servingSize: null,
          nutriments: custom.meal.nutriments,
          source: MealSourceEntity.off,
        ),
      );
      await pump(tester, entry);

      await openMenu(tester, 'db');

      expect(find.text(l10nEn.editEntryLabel), findsNothing);
      expect(find.text(l10nEn.moveToMealLabel), findsOneWidget);
    });
  });

  testWidgets('sharing one food exports only its logged portion', (
    tester,
  ) async {
    final selected = _buildIntake(
      id: 'selected',
      name: 'Selected food',
      amount: 60,
      kcal100: 200,
      carbs100: 20,
      fat100: 10,
      protein100: 5,
    );
    await tester.pumpWidget(
      _wrapWithMaterial(
        IntakeVerticalList(
          day: DateTime(2026, 1, 1),
          title: 'Breakfast',
          listIcon: Icons.bakery_dining_outlined,
          addMealType: AddMealType.breakfastType,
          intakeList: [intakes.single, selected],
          usesImperialUnits: false,
          onDeleteIntakeCallback: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('selected')),
        matching: find.byIcon(Icons.more_vert_rounded),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share food'));
    await tester.pumpAndSettle();

    final dialog = tester.widget<ShareQrDialog>(find.byType(ShareQrDialog));
    expect(dialog.title, 'Share food');
    final shared = SharedMealPayload.fromJsonString(dialog.code);
    expect(shared.totalCount, 1);
    expect(shared.items.single.name, 'Selected food');
    expect(shared.items.single.amount, 60);
    expect(shared.items.single.unit, 'g');
    expect(shared.items.single.energyKcal100, 200);
    expect(shared.items.single.carbohydrates100, 20);
    expect(shared.items.single.fat100, 10);
    expect(shared.items.single.proteins100, 5);

    await tester.tap(find.text(l10nEn.dialogOKLabel));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byType(PopupMenuButton<VerticalListPopupMenuSelections>),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10nEn.shareMealLabel));
    await tester.pumpAndSettle();

    final mealDialog = tester.widget<ShareQrDialog>(find.byType(ShareQrDialog));
    expect(mealDialog.title, l10nEn.shareMealLabel);
    final wholeMeal = SharedMealPayload.fromJsonString(mealDialog.code);
    expect(wholeMeal.totalCount, 2);
    expect(wholeMeal.items.map((item) => item.name), [
      'Test Meal',
      'Selected food',
    ]);
  });

  testWidgets('sharing one recipe keeps its ingredients and logged portion', (
    tester,
  ) async {
    final recipe = RecipeEntity(
      id: 'recipe',
      name: 'Homemade soup',
      description: null,
      ingredients: [
        RecipeIngredientEntity(
          snapshotMeal: intakes.single.meal,
          amount: 100,
          unit: 'g',
          convertedAmountG: 100,
        ),
      ],
      totalWeightG: 100,
      aggregatedNutrimentsPer100: intakes.single.meal.nutriments,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      servingsCount: null,
    );
    await GetIt.instance<RecipeRepository>().saveRecipe(recipe);
    final selected = IntakeEntity(
      id: 'recipe-intake',
      unit: 'g',
      amount: 75,
      type: IntakeTypeEntity.breakfast,
      meal: recipe.toMealEntity(),
      dateTime: DateTime(2026, 1, 1),
    );
    await tester.pumpWidget(
      _wrapWithMaterial(
        IntakeVerticalList(
          day: DateTime(2026, 1, 1),
          title: 'Breakfast',
          listIcon: Icons.bakery_dining_outlined,
          addMealType: AddMealType.breakfastType,
          intakeList: [intakes.single, selected],
          usesImperialUnits: false,
          onDeleteIntakeCallback: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('recipe-intake')),
        matching: find.byIcon(Icons.more_vert_rounded),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share food'));
    await tester.pumpAndSettle();

    final dialog = tester.widget<ShareQrDialog>(find.byType(ShareQrDialog));
    final shared = SharedMealPayload.fromJsonString(dialog.code);
    expect(shared.totalCount, 1);
    expect(shared.items, isEmpty);
    expect(shared.recipes.single.amount, 75);
    expect(shared.recipes.single.unit, 'g');
    final importedRecipe = shared.recipes.single.recipe.toRecipeEntity();
    expect(importedRecipe.name, 'Homemade soup');
    expect(importedRecipe.ingredients.single.snapshotMeal.name, 'Test Meal');
    expect(importedRecipe.ingredients.single.convertedAmountG, 100);
    expect(importedRecipe.aggregatedNutrimentsPer100.energyKcal100, 200);
  });

  testWidgets('a logged food opens its row; another day is simply there',
      (tester) async {
    Widget list(DateTime day, List<IntakeEntity> logged) =>
        _wrapWithMaterial(IntakeVerticalList(
          day: day,
          title: 'Breakfast',
          listIcon: Icons.bakery_dining_outlined,
          addMealType: AddMealType.breakfastType,
          intakeList: logged,
          usesImperialUnits: false,
          showMealMacros: false,
          onDeleteIntakeCallback: (_, _) {},
        ));
    double height() => tester.getSize(find.byType(RowEntrance).first).height;
    final first = DateTime(2026, 1, 1);
    final second = DateTime(2026, 1, 2);

    await tester.pumpWidget(list(first, const []));
    await tester.pumpWidget(list(first, intakes));
    expect(height(), 0);
    await tester.pumpAndSettle();
    final open = height();
    expect(open, greaterThan(0));

    // The day is picked first and its food follows a moment later.
    await tester.pumpWidget(list(first, const []));
    await tester.pumpWidget(list(second, const []));
    await tester.pumpWidget(list(second, intakes));
    expect(height(), open);
  });

  testWidgets('passes macro sort to rows and drag feedback', (tester) async {
    await tester.pumpWidget(_wrapWithMaterial(IntakeVerticalList(
      day: DateTime(2026, 1, 1),
      title: 'Breakfast',
      listIcon: Icons.bakery_dining_outlined,
      addMealType: AddMealType.breakfastType,
      intakeList: intakes,
      usesImperialUnits: false,
      showMealMacros: false,
      sortType: DiarySortType.protein,
      onDeleteIntakeCallback: (_, _) {},
    )));
    await tester.pump();
    final card = find.byType(IntakeCard);
    expect(find.text('5.0 g protein'), findsOneWidget);
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    expect(find.text('5.0 g protein'), findsOneWidget);
    expect(tester.widget<IntakeCard>(find.byType(IntakeCard)).sortType,
        DiarySortType.protein);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shows kcal + macro breakdown when showMealMacros is true',
    (WidgetTester tester) async {
      await tester.pumpWidget(_wrapWithMaterial(IntakeVerticalList(
        day: DateTime(2026, 1, 1),
        title: 'Breakfast',
        listIcon: Icons.bakery_dining_outlined,
        addMealType: AddMealType.breakfastType,
        intakeList: intakes,
        usesImperialUnits: false,
        showMealMacros: true,
        onDeleteIntakeCallback: (_, _) {},
      )));
      await tester.pump();

      expect(find.text(headerWithMacros()), findsOneWidget);
    },
  );

  testWidgets(
    'shows only kcal when showMealMacros is false',
    (WidgetTester tester) async {
      await tester.pumpWidget(_wrapWithMaterial(IntakeVerticalList(
        day: DateTime(2026, 1, 1),
        title: 'Breakfast',
        listIcon: Icons.bakery_dining_outlined,
        addMealType: AddMealType.breakfastType,
        intakeList: intakes,
        usesImperialUnits: false,
        showMealMacros: false,
        onDeleteIntakeCallback: (_, _) {},
      )));
      await tester.pump();

      expect(find.text(headerWithMacros()), findsNothing);
    },
  );

  testWidgets(
    'defaults to showing macro breakdown when showMealMacros is omitted',
    (WidgetTester tester) async {
      await tester.pumpWidget(_wrapWithMaterial(IntakeVerticalList(
        day: DateTime(2026, 1, 1),
        title: 'Breakfast',
        listIcon: Icons.bakery_dining_outlined,
        addMealType: AddMealType.breakfastType,
        intakeList: intakes,
        usesImperialUnits: false,
        onDeleteIntakeCallback: (_, _) {},
      )));
      await tester.pump();

      expect(find.text(headerWithMacros()), findsOneWidget);
    },
  );

  testWidgets(
    'shows no header text when intake list is empty',
    (WidgetTester tester) async {
      await tester.pumpWidget(_wrapWithMaterial(IntakeVerticalList(
        day: DateTime(2026, 1, 1),
        title: 'Breakfast',
        listIcon: Icons.bakery_dining_outlined,
        addMealType: AddMealType.breakfastType,
        intakeList: const [],
        usesImperialUnits: false,
        showMealMacros: true,
        onDeleteIntakeCallback: (_, _) {},
      )));
      await tester.pump();

      expect(find.text(headerWithMacros()), findsNothing);
      expect(find.text(headerKcalOnly()), findsNothing);
    },
  );

  // Regression: the QR-share/import options were dropped from the popup
  // menu when the macros toggle PR landed on a stale base. Lock in the
  // expected items so it can't happen again silently.
  testWidgets(
    'popup menu shows Copy/Delete/Share/Import for non-empty section',
    (WidgetTester tester) async {
      await tester.pumpWidget(_wrapWithMaterial(IntakeVerticalList(
        day: DateTime(2026, 1, 1),
        title: 'Breakfast',
        listIcon: Icons.bakery_dining_outlined,
        addMealType: AddMealType.breakfastType,
        intakeList: intakes,
        usesImperialUnits: false,
        showMealMacros: true,
        onCopyIntakeCallback: (_, _, _) {},
        onDeleteIntakeCallback: (_, _) {},
      )));
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<VerticalListPopupMenuSelections>));
      await tester.pumpAndSettle();

      expect(find.text(l10nEn.dialogCopyLabel), findsOneWidget);
      expect(find.text(l10nEn.deleteAllLabel), findsOneWidget);
      expect(find.text(l10nEn.shareMealLabel), findsOneWidget);
      expect(find.text(l10nEn.importMealLabel), findsOneWidget);
      expect(find.text(l10nEn.pasteCodeLabel), findsOneWidget);
    },
  );

  testWidgets(
    'popup menu shows only Import when section is empty',
    (WidgetTester tester) async {
      await tester.pumpWidget(_wrapWithMaterial(IntakeVerticalList(
        day: DateTime(2026, 1, 1),
        title: 'Breakfast',
        listIcon: Icons.bakery_dining_outlined,
        addMealType: AddMealType.breakfastType,
        intakeList: const [],
        usesImperialUnits: false,
        showMealMacros: true,
        onDeleteIntakeCallback: (_, _) {},
      )));
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<VerticalListPopupMenuSelections>));
      await tester.pumpAndSettle();

      // Empty section: no Copy/Delete/Share — nothing to act on. Import is
      // always available so the user can scan a QR to populate the section.
      expect(find.text(l10nEn.dialogCopyLabel), findsNothing);
      expect(find.text(l10nEn.deleteAllLabel), findsNothing);
      expect(find.text(l10nEn.shareMealLabel), findsNothing);
      expect(find.text(l10nEn.importMealLabel), findsOneWidget);
      expect(find.text(l10nEn.pasteCodeLabel), findsOneWidget);
    },
  );

  // Regression: at a phone-width header the title used to be starved of space
  // by a Spacer competing with the kcal summary for flex, so "Breakfast"
  // wrapped onto a second line ("Breakfas" / "t"). The title now takes an
  // Expanded and shrinks to fit, so it must stay on exactly one line.
  testWidgets(
    'meal title stays on a single line beside the kcal summary',
    (WidgetTester tester) async {
      await tester.pumpWidget(_wrapWithMaterial(
        Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 360,
            child: IntakeVerticalList(
              day: DateTime(2026, 1, 1),
              title: 'Breakfast',
              listIcon: Icons.bakery_dining_outlined,
              addMealType: AddMealType.breakfastType,
              intakeList: intakes,
              usesImperialUnits: false,
              showMealMacros: false,
              mealKcalTarget: 583,
              onDeleteIntakeCallback: (_, _) {},
            ),
          ),
        ),
      ));
      await tester.pump();

      // No RenderFlex overflow from the header competing for width.
      expect(tester.takeException(), isNull);

      final titleFinder = find.text('Breakfast');
      expect(titleFinder, findsOneWidget);
      // A single line of titleLarge (21px) renders around one line-height tall;
      // the old wrapped layout produced two lines (~double). Anything under
      // this threshold can only be a single line.
      final paragraph = tester.renderObject<RenderParagraph>(titleFinder);
      expect(paragraph.size.height, lessThan(35));
    },
  );

  testWidgets('a drop moves the entry in place, and a profile switch queued '
      'during it waits for it', (WidgetTester tester) async {
    await tester.pumpWidget(
      _wrapWithMaterial(
        IntakeVerticalList(
          day: DateTime(2026, 1, 1),
          title: 'Lunch',
          listIcon: Icons.lunch_dining_outlined,
          addMealType: AddMealType.lunchType,
          intakeList: const [],
          usesImperialUnits: false,
          onDeleteIntakeCallback: (_, _) {},
        ),
      ),
    );
    _dropLog.clear();
    _addGate = Completer<void>();
    addTearDown(() => _addGate = null);

    final target = tester.widget<DragTarget<IntakeEntity>>(
      find.byType(DragTarget<IntakeEntity>),
    );
    // A breakfast entry dropped on Lunch.
    target.onAcceptWithDetails!(
      DragTargetDetails(data: intakes.single, offset: Offset.zero),
    );
    await tester.pump();
    // The switch takes the lock from the box swap on.
    final switched = withTrackedDayLock(() async => _dropLog.add('switch'));
    _addGate!.complete();
    await tester.pump();
    await switched;
    await tester.pump();

    // One write that changes only the meal: no re-add, and no delete that
    // could debit another day's totals.
    expect(_dropLog, ['move to lunch', 'switch']);
  });

  testWidgets('an entry is not dropped on its own meal', (tester) async {
    await tester.pumpWidget(
      _wrapWithMaterial(
        IntakeVerticalList(
          day: DateTime(2026, 1, 1),
          title: 'Breakfast',
          listIcon: Icons.bakery_dining_outlined,
          addMealType: AddMealType.breakfastType,
          intakeList: const [],
          usesImperialUnits: false,
          onDeleteIntakeCallback: (_, _) {},
        ),
      ),
    );
    final target = tester.widget<DragTarget<IntakeEntity>>(
      find.byType(DragTarget<IntakeEntity>),
    );
    expect(
      target.onWillAcceptWithDetails!(
        DragTargetDetails(data: intakes.single, offset: Offset.zero),
      ),
      isFalse,
    );
  });
}
