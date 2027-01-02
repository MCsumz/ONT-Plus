import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/data/data_source/remote_search_cache_data_source.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/utils/app_locale.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/food_book.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/sp_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/data/dto/sp/sp_const.dart';
import 'package:opennutritracker/features/add_meal/data/dto/sp/sp_food_dto.dart';
import 'package:opennutritracker/features/add_meal/data/repository/products_repository.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/presentation/bloc/favourite_toggle_bloc.dart';
import 'package:opennutritracker/features/add_meal/presentation/log_tray.dart';
import 'package:opennutritracker/features/add_meal/util/portion_unit.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/meal_detail/meal_detail_screen.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_favourites.dart';
import '../../helpers/test_l10n.dart';

/// What the real foods file says, looked up before the screens are built.
final _withSizes = <String?, MealEntity Function(MealEntity)>{};

const _apple = 2709215, _egg = 171287, _cottageCheese = 'Cheese, cottage, dry curd';

void main() {
  final getIt = GetIt.instance;
  final book = FoodBook(
    load: () async =>
        File(FoodBook.asset).readAsBytesSync().buffer.asByteData(),
  );
  late MealDetailBloc bloc;
  late MealEntity apple, egg;

  Future<MealEntity> food(int id) async => MealEntity.fromSpFood(
    SpFoodDTO.fromJson(
      (await book.ask(SPConst.foodSummaryByIdsFn, {
        'ids': [id],
      })).single,
    ),
  );

  setUpAll(() async {
    AppLocale.select('en');
    getIt.registerSingleton<FoodBook>(book);
    final foods = SpFoodDataSource();
    apple = await food(_apple);
    egg = await food(_egg);
    for (final id in [_apple, _egg]) {
      final sizes = (await foods.fetchSizes([id]))![id]!;
      _withSizes['$id'] = (meal) =>
          meal.withPortions(ownServingFirst(meal, sizes));
    }
    await getIt.reset();
  });

  tearDownAll(() => AppLocale.select(null));

  setUp(() {
    getIt.registerLazySingleton<MealDetailBloc>(
      () => bloc = MealDetailBloc(
        _FakeAddIntakeUsecase(),
        _FakeAddTrackedDayUsecase(),
        _FakeGetKcalGoalUsecase(),
        _FakeGetMacroGoalUsecase(),
        _FakeGetTrackedDayUsecase(),
        _FakeProductsRepository(),
        _FakeRemoteSearchCacheDataSource(),
      ),
    );
    getIt.registerLazySingleton<GetConfigUsecase>(_FakeGetConfigUsecase.new);
    getIt.registerLazySingleton<GetIntakeUsecase>(_FakeGetIntakeUsecase.new);
    getIt.registerLazySingleton<CacheManager>(_FakeCacheManager.new);
    final favourites = FakeFavourites();
    getIt.registerFactory<FavouriteToggleBloc>(
      () => FavouriteToggleBloc(favourites.get, favourites.toggle),
    );
    getIt.registerLazySingleton<HomeBloc>(_FakeHomeBloc.new);
    getIt.registerLazySingleton<DiaryBloc>(_FakeDiaryBloc.new);
    getIt.registerLazySingleton<CalendarDayBloc>(_FakeCalendarDayBloc.new);
  });

  tearDown(() => getIt.reset());

  /// What the page hands back to whoever opened it.
  Object? result;

  Future<void> open(
    WidgetTester tester,
    MealEntity meal, {
    LogTray? tray,
    IntakeEntity? editing,
  }) async {
    result = null;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<EnergyUnitProvider>(
        create: (_) => EnergyUnitProvider(),
        child: MaterialApp(
          localizationsDelegates: const [S.delegate],
          supportedLocales: S.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              child: const Text('open'),
              onPressed: () async => result = await Navigator.of(context).push(
                MaterialPageRoute<Object>(
                  settings: RouteSettings(
                    name: NavigationOptions.mealDetailRoute,
                    arguments: MealDetailScreenArguments(
                      meal,
                      IntakeTypeEntity.snack,
                      DateTime(2027),
                      false,
                      logTray: tray,
                      editingIntake: editing,
                    ),
                  ),
                  builder: (_) => const MealDetailScreen(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String size) async {
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(size).last);
    await tester.pumpAndSettle();
  }

  double grams() => double.parse(bloc.state.totalQuantityConverted);

  testWidgets('an apple comes in all its sizes', (tester) async {
    await open(tester, apple);
    expect(find.text('1 small (165 g)'), findsOneWidget);
    expect(grams(), 165);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    for (final size in ['1 medium (200 g)', '1 large (242 g)']) {
      expect(find.text(size), findsOneWidget);
    }
    await tester.tap(find.text('1 medium (200 g)').last);
    await tester.pumpAndSettle();
    expect(grams(), 200);
    expect(bloc.state.totalKcal, closeTo(122, 0.01));
    expect(find.textContaining('serving#'), findsNothing);
    expect(find.textContaining('UnitDropdownItem'), findsNothing);

    // Of the size that is chosen, not of the first one.
    await tester.tap(find.text('2×'));
    await tester.pumpAndSettle();
    expect(grams(), 400);
    expect(find.text('1 medium (200 g)'), findsOneWidget);
  });

  testWidgets('a size named only by its unit is offered too', (tester) async {
    await open(tester, egg);
    expect(grams(), 50);
    await pick(tester, '1 medium (44 g)');
    expect(grams(), 44);
  });

  testWidgets('it is logged in the size that was chosen', (tester) async {
    final tray = LogTray();
    await open(tester, apple, tray: tray);
    await pick(tester, '1 large (242 g)');
    await tester.tap(find.text(l10nEn.addToListLabel));
    await tester.pumpAndSettle();

    final item = tray.items.single;
    expect(item.amount, 242);
    expect(item.unit, UnitDropdownItem.serving.toString());
    expect(item.meal.servingSize, '1 large (242 g)');
    expect(item.meal.servingQuantity, 242);
    expect(item.meal.nutriments.energyKcal100, 61);
  });

  testWidgets('from Recently it opens in that size, with all the others', (
    tester,
  ) async {
    // As it comes back from storage: its serving, and no list of sizes.
    final logged = _withSizes['$_apple']!(
      apple,
    ).withServing(_withSizes['$_apple']!(apple).portions[2]).withPortions([]);
    await open(tester, logged);
    expect(find.text('1 large (242 g)'), findsOneWidget);
    expect(grams(), 242);
    await pick(tester, '1 small (165 g)');
    expect(grams(), 165);
  });

  testWidgets('an entry changed to another size is kept as its weight', (
    tester,
  ) async {
    final entry = IntakeEntity(
      id: 'a',
      unit: UnitDropdownItem.serving.toString(),
      amount: 330,
      type: IntakeTypeEntity.snack,
      meal: apple,
      dateTime: DateTime(2027),
    );
    await open(tester, apple, editing: entry);
    expect(grams(), 330);
    expect(find.text('1 small (165 g)'), findsOneWidget);
    await pick(tester, '1 medium (200 g)');
    await tester.tap(find.text(l10nEn.saveChangesLabel));
    await tester.pumpAndSettle();
    final edit = result! as LoggedIntakeEdit;
    expect(edit.amount, 400);
    expect(edit.unit, UnitDropdownItem.g.toString());
  });

  testWidgets('an entry left as it was is not touched', (tester) async {
    final entry = IntakeEntity(
      id: 'a',
      unit: UnitDropdownItem.serving.toString(),
      amount: 165,
      type: IntakeTypeEntity.snack,
      meal: apple,
      dateTime: DateTime(2027),
    );
    await open(tester, apple, editing: entry);
    await tester.tap(find.text(l10nEn.saveChangesLabel));
    await tester.pumpAndSettle();
    final edit = result! as LoggedIntakeEdit;
    expect(edit.amount, 165);
    expect(edit.unit, UnitDropdownItem.serving.toString());
  });

  test('what is shown is what is counted, in every food', () async {
    final pages = FoodPages.of(File(FoodBook.asset).readAsBytesSync());
    final ids = [
      for (final row in pages.search('cheese', most: 1000)) row['food_id'] as int,
      for (final row in pages.search('milk', most: 1000)) row['food_id'] as int,
      for (final row in pages.search('beef', most: 2000)) row['food_id'] as int,
    ];
    expect(ids.length, greaterThan(1500));
    for (final id in ids) {
      final row = pages.byIds([id]).single;
      final sizes = pages.portions([id], all: true);
      if (sizes.isEmpty) continue;
      expect(row['serving_gram_weight'], sizes.first['gram_weight']);
      expect(row['serving_size'], sizes.first['label']);
      expect(sizes.map((size) => size['label']).toSet(), hasLength(sizes.length));
    }
    final cheese = pages
        .search(_cottageCheese, most: 5)
        .firstWhere((row) => row['name'] == _cottageCheese);
    expect(cheese['serving_gram_weight'], 145);
  });
}

class _FakeGetConfigUsecase implements GetConfigUsecase {
  @override
  Future<ConfigEntity> getConfig() async =>
      const ConfigEntity(true, true, false, AppThemeEntity.system);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeAddIntakeUsecase implements AddIntakeUsecase {
  @override
  Future<void> addIntake(IntakeEntity intakeEntity) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeAddTrackedDayUsecase implements AddTrackedDayUsecase {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeGetKcalGoalUsecase implements GetKcalGoalUsecase {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeGetMacroGoalUsecase implements GetMacroGoalUsecase {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeGetTrackedDayUsecase implements GetTrackedDayUsecase {
  @override
  Future<TrackedDayEntity?> getTrackedDay(DateTime day) async =>
      TrackedDayEntity(
        day: day,
        calorieGoal: 2200,
        caloriesTracked: 800,
        carbsGoal: 250,
        carbsTracked: 100,
        fatGoal: 70,
        fatTracked: 30,
        proteinGoal: 120,
        proteinTracked: 50,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

/// Hydration answers with whatever future the test hands it, so a test can
/// hold the full record back until the screen has rendered the thin one.
class _FakeProductsRepository implements ProductsRepository {
  @override
  Future<MealEntity?> withAllSizes(MealEntity meal) async =>
      _withSizes[meal.code]?.call(meal);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeRemoteSearchCacheDataSource implements RemoteSearchCacheDataSource {
  @override
  MealDBO? getDetailedByBarcode(String barcode) => null;

  @override
  Future<void> cache(MealDBO meal) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeGetIntakeUsecase implements GetIntakeUsecase {
  @override
  Future<List<IntakeEntity>> getSnackIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeHomeBloc implements HomeBloc {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeDiaryBloc implements DiaryBloc {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

class _FakeCalendarDayBloc implements CalendarDayBloc {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}

/// The screen renders a [CachedNetworkImage] for the product photo; an
/// empty stream sends it straight to its placeholder.
class _FakeCacheManager implements CacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => const Stream<FileResponse>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected call: ${invocation.memberName}');
}
