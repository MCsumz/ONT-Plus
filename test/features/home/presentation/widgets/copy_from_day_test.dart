import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/copy_from_day_sheet.dart';
import 'package:opennutritracker/features/home/presentation/widgets/intake_vertical_list.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

// A meal's ⋮ → Copy from another day logs entries of another day again on
// the day the section shows.

typedef _Logged = ({
  String name,
  String unit,
  String amount,
  IntakeTypeEntity type,
  DateTime day,
});

final _logged = <_Logged>[];
final _refreshed = <String>[];

class _MealDetailBloc extends Fake implements MealDetailBloc {
  @override
  Future<void> addIntake(
    BuildContext context,
    String unit,
    String amountText,
    IntakeTypeEntity type,
    MealEntity meal,
    DateTime day,
  ) async => _logged.add((
    name: meal.name!,
    unit: unit,
    amount: amountText,
    type: type,
    day: day,
  ));
}

class _HomeBloc extends Fake implements HomeBloc {
  @override
  void add(HomeEvent event) => _refreshed.add('home');
}

class _DiaryBloc extends Fake implements DiaryBloc {
  @override
  void add(DiaryEvent event) => _refreshed.add('diary');
}

class _CalendarDayBloc extends Fake implements CalendarDayBloc {
  @override
  void add(CalendarDayEvent event) => _refreshed.add('calendar');
}

class _Profiles implements GetProfilesUsecase {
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

class _Recipes extends Fake implements RecipeDataSource {}

/// A diary in memory, by day.
class _Source extends CopyFromDaySource {
  final Map<DateTime, List<IntakeEntity>> days;
  final asked = <DateTime>[];

  _Source(this.days);

  @override
  Future<int> dayStartMinutes() async => 0;

  @override
  Future<Map<IntakeTypeEntity, List<IntakeEntity>>> entriesOn(
    DateTime day,
    int dayStartMinutes,
  ) async {
    asked.add(day);
    final entries = days[day] ?? const <IntakeEntity>[];
    return {
      for (final type in IntakeTypeEntity.values)
        type: [
          for (final entry in entries)
            if (entry.type == type) entry,
        ],
    };
  }
}

IntakeEntity _entry(
  String name,
  IntakeTypeEntity type, {
  double amount = 100,
  DateTime? day,
}) => IntakeEntity(
  id: '$name-${day ?? ''}',
  unit: 'g',
  amount: amount,
  type: type,
  dateTime: day ?? DateTime(2026, 12, 27, 8),
  meal: MealEntity(
    code: name,
    name: name,
    url: null,
    mealQuantity: '100',
    mealUnit: 'g',
    servingQuantity: null,
    servingUnit: 'g',
    servingSize: null,
    nutriments: MealNutrimentsEntity(
      energyKcal100: 200,
      carbohydrates100: 20,
      fat100: 10,
      proteins100: 5,
      sugars100: null,
      saturatedFat100: null,
      fiber100: null,
    ),
    source: MealSourceEntity.custom,
  ),
);

final _yesterday = DateTime(2026, 12, 27);
final _now = DateTime(2026, 12, 28, 9, 30);

void main() {
  late _Source source;

  setUpAll(() {
    final locator = GetIt.instance;
    locator.registerSingleton<RecipeRepository>(RecipeRepository(_Recipes()));
    locator.registerFactory<MealDetailBloc>(_MealDetailBloc.new);
    locator.registerFactory<HomeBloc>(_HomeBloc.new);
    locator.registerFactory<DiaryBloc>(_DiaryBloc.new);
    locator.registerFactory<CalendarDayBloc>(_CalendarDayBloc.new);
    locator.registerFactory<GetProfilesUsecase>(_Profiles.new);
  });

  tearDownAll(() => GetIt.instance.reset());

  setUp(() {
    _logged.clear();
    _refreshed.clear();
    DayBoundaryCalc.clock = () => _now;
    source = _Source({
      _yesterday: [
        _entry('Skyr Müsli', IntakeTypeEntity.breakfast),
        _entry('Coffee', IntakeTypeEntity.breakfast, amount: 250),
        _entry('Thunfischbrot', IntakeTypeEntity.lunch),
        _entry('Burger', IntakeTypeEntity.dinner),
      ],
      DateTime(2026, 12, 25): [
        _entry('Weihnachtsessen', IntakeTypeEntity.dinner),
      ],
    });
    CopyFromDaySheet.defaultSource = source;
  });

  tearDown(() {
    DayBoundaryCalc.clock = DateTime.now;
    CopyFromDaySheet.defaultSource = const CopyFromDaySource();
  });

  Future<void> openSheet(
    WidgetTester tester, {
    AddMealType meal = AddMealType.breakfastType,
    DateTime? day,
  }) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<EnergyUnitProvider>(
        create: (_) => EnergyUnitProvider(),
        child: MaterialApp(
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: Scaffold(
            body: ListView(
              children: [
                IntakeVerticalList(
                  day: day ?? _now,
                  title: meal.name,
                  listIcon: Icons.bakery_dining_outlined,
                  addMealType: meal,
                  intakeList: const [],
                  usesImperialUnits: false,
                  onDeleteIntakeCallback: (_, _) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy from another day'));
    await tester.pumpAndSettle();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  List<String> loggedNames() => [for (final entry in _logged) entry.name];

  testWidgets('is in an empty meal\'s menu too, and opens on yesterday', (
    tester,
  ) async {
    await openSheet(tester);

    expect(source.asked, [_yesterday]);
    expect(find.textContaining('Yesterday'), findsOneWidget);
    expect(find.text('Skyr Müsli'), findsOneWidget);
    expect(find.text('Burger'), findsOneWidget);
    // The meal it was opened from starts ticked.
    expect(find.text('Copy 2 entries'), findsOneWidget);
  });

  testWidgets('copies the ticked entries into this meal on this day', (
    tester,
  ) async {
    await openSheet(tester);
    await tapAndSettle(tester, find.text('Burger'));
    await tapAndSettle(tester, find.text('Copy 3 entries'));

    expect(loggedNames(), ['Skyr Müsli', 'Coffee', 'Burger']);
    expect(_logged.map((e) => e.type).toSet(), {IntakeTypeEntity.breakfast});
    expect(_logged.map((e) => e.day).toSet(), {_now});
    expect(_logged[1].amount, '250.0');
    expect(_logged[1].unit, 'g');
    expect(_refreshed, containsAll(['home', 'diary', 'calendar']));
    expect(find.text('3 entries copied'), findsOneWidget);
  });

  testWidgets('or into the meals they were in then', (tester) async {
    await openSheet(tester, meal: AddMealType.lunchType);
    await tapAndSettle(tester, find.text('Burger'));
    await tapAndSettle(tester, find.text('Same meals as then'));
    await tapAndSettle(tester, find.text('Copy 2 entries'));

    expect(loggedNames(), ['Thunfischbrot', 'Burger']);
    expect(_logged.map((e) => e.type), [
      IntakeTypeEntity.lunch,
      IntakeTypeEntity.dinner,
    ]);
  });

  testWidgets('copies the whole day into its own meals in one tap', (
    tester,
  ) async {
    await openSheet(tester, meal: AddMealType.snackType);
    await tapAndSettle(tester, find.text('Copy whole day'));

    expect(loggedNames(), ['Skyr Müsli', 'Coffee', 'Thunfischbrot', 'Burger']);
    expect(_logged.map((e) => e.type), [
      IntakeTypeEntity.breakfast,
      IntakeTypeEntity.breakfast,
      IntakeTypeEntity.lunch,
      IntakeTypeEntity.dinner,
    ]);
    expect(find.text('4 entries copied'), findsOneWidget);
  });

  testWidgets('a meal\'s box ticks and unticks it whole', (tester) async {
    await openSheet(tester);
    await tapAndSettle(tester, find.text('Breakfast'));
    expect(find.text('Copy'), findsOneWidget);
    await tapAndSettle(tester, find.text('Lunch'));
    expect(find.text('Copy 1 entry'), findsOneWidget);
  });

  testWidgets('goes back to any day', (tester) async {
    await openSheet(tester);
    await tapAndSettle(tester, find.byTooltip('Previous day'));
    expect(find.text('Nothing logged on this day.'), findsOneWidget);
    expect(find.text('Copy whole day'), findsNothing);
    await tapAndSettle(tester, find.byTooltip('Previous day'));
    await tapAndSettle(tester, find.text('Weihnachtsessen'));
    await tapAndSettle(tester, find.text('Copy 1 entry'));

    expect(loggedNames(), ['Weihnachtsessen']);
    expect(_logged.single.type, IntakeTypeEntity.breakfast);
    expect(source.asked.last, DateTime(2026, 12, 25));
  });

  testWidgets('not past today', (tester) async {
    await openSheet(tester);
    await tapAndSettle(tester, find.byTooltip('Next day'));
    expect(find.textContaining('Today'), findsOneWidget);
    final next = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.chevron_right_rounded),
        matching: find.byType(IconButton),
      ),
    );
    expect(next.onPressed, isNull);
  });

  testWidgets('on a past Diary day it copies onto that day', (tester) async {
    await openSheet(tester, day: DateTime(2026, 12, 26));

    expect(source.asked, [DateTime(2026, 12, 25)]);
    await tapAndSettle(tester, find.text('Copy whole day'));
    expect(_logged.single.day, DateTime(2026, 12, 26));
  });

  testWidgets('closing the sheet copies nothing', (tester) async {
    await openSheet(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(_logged, isEmpty);
    expect(_refreshed, isEmpty);
  });
}
