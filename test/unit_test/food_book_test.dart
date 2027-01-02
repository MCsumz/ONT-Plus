import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/utils/app_locale.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/food_book.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/sp_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/data/dto/sp/sp_const.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';

class _Config implements ConfigDataSource {
  Map<String, bool>? toggles;

  @override
  Future<Map<String, bool>?> getFoodSourceToggles() async => toggles;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The foods ONT+ carries with it, the real file, without any server.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Config config;
  var loads = 0;
  final book = FoodBook(
    load: () async {
      loads++;
      return File(FoodBook.asset).readAsBytesSync().buffer.asByteData();
    },
  );

  setUp(() {
    AppLocale.select('en');
    config = _Config();
    locator.registerSingleton<ConfigDataSource>(config);
    locator.registerSingleton<FoodBook>(book);
  });

  tearDown(() async {
    AppLocale.select(null);
    await locator.reset();
  });

  Future<List<String?>> names(String term) async => [
    for (final food in await SpFoodDataSource().fetchSearchWordResults(term))
      food.localizedName ?? food.name,
  ];

  test('plain foods are found, the plainest first', () async {
    expect((await names('apple')).first, 'Apple, raw');
    expect((await names('Milk')).take(4), contains('Milk, whole'));
    expect((await names('banana')).first, 'Banana, raw');
    expect((await names('olive oil')).first, 'Olive oil');
    expect(await names('rice white cooked'), isNotEmpty);
    expect((await names('with boiled eggs')).first, contains('boiled'));
    expect(loads, 1, reason: 'the file is read once');
  });

  test('words are found while they are being typed', () async {
    expect((await names('bana')).join(), contains('Banana'));
    expect(await names('zzsearchtermzz'), isEmpty);
    expect(await names('  ,. '), isEmpty);
  });

  test('in German by their German names, umlaut or not', () async {
    AppLocale.select('de');
    expect((await names('Apfel')).first, 'Apfel roh');
    expect((await names('Äpfel')).first, 'Apfel roh');
    expect((await names('Milch')).first, startsWith('Milch'));
    expect((await names('vollmilch')).first, startsWith('Vollmilch'));
    // One that has no German name is still found by its English one.
    expect(await names('cheddar cheese'), isNotEmpty);
  });

  test('a database that is switched off is left out', () async {
    config.toggles = {
      for (final source in SPConst.settingsSelectableFoodSources)
        source: source == SPConst.blsSourceCode,
    };
    final foods = await SpFoodDataSource().fetchSearchWordResults('apple');
    expect(foods, isNotEmpty);
    expect(foods.map((food) => food.source).toSet(), {SPConst.blsSourceCode});
  });

  test('every source on offer is in the book, and the other way round', () async {
    final found = <String?>{};
    for (final source in SPConst.settingsSelectableFoodSources) {
      config.toggles = {
        for (final code in SPConst.foodSourceDisplayNames.keys)
          code: code == source,
      };
      final foods = await SpFoodDataSource().fetchSearchWordResults('apple');
      found.addAll(foods.map((food) => food.source));
    }
    expect(found, SPConst.settingsSelectableFoodSources.toSet());
  });

  test('amounts and portions are those of the source', () async {
    final source = SpFoodDataSource();
    final apple = (await source.fetchSearchWordResults('apple')).first;
    expect(apple.energyKcal100, 61);
    expect(apple.carbohydrates100, 14.8);
    expect(apple.sodium100, 0);
    expect(apple.hasPortion, isTrue);
    expect(apple.servingGramWeight, 165);

    final meal = MealEntity.fromSpFood(apple);
    expect(meal.nutriments.energyKcal100, 61);

    final portions = (await source.fetchPortions([apple.foodId!]))!;
    final medium = portions[apple.foodId]!.firstWhere(
      (portion) => portion.label == '1 medium',
    );
    expect(medium.gramWeight, 200);
    // A food without a portion is no failure.
    expect(await source.fetchPortions([10000236]), isEmpty);
    expect(await source.fetchPortionLabels([apple.foodId!]), isEmpty);
  });

  test('a file that cannot be read is tried again the next time', () async {
    var broken = true;
    final other = FoodBook(
      load: () async {
        if (broken) throw const FileSystemException('not now');
        return File(FoodBook.asset).readAsBytesSync().buffer.asByteData();
      },
    );
    final question = {'term': 'apple', 'sources': null, 'max_rows': 5};
    await expectLater(
      other.ask(SPConst.searchFoodSummaryFn, question),
      throwsA(isA<FileSystemException>()),
    );
    broken = false;
    final rows = await other.ask(SPConst.searchFoodSummaryFn, question);
    expect(rows, hasLength(5));
  });
}
