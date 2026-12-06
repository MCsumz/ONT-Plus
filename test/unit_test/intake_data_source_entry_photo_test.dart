import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_type_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_nutriments_dbo.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';

import '../helpers/fake_hive_db_provider.dart';
import '../helpers/hive_test_setup.dart';

// A photo can be added to a logged entry (a Quick add above all) after it
// was logged: the edit stores it on the entry's own copy of the food.

MealDBO _meal({String? photo}) => MealDBO(
  code: 'quick-1',
  name: 'Lunch plate',
  brands: null,
  thumbnailImageUrl: null,
  mainImageUrl: null,
  url: null,
  mealQuantity: '1',
  mealUnit: 'g',
  servingQuantity: null,
  servingUnit: 'g',
  servingSize: null,
  nutriments: MealNutrimentsDBO(
    energyKcal100: 100,
    carbohydrates100: 10,
    fat100: 2,
    proteins100: 5,
    sugars100: null,
    saturatedFat100: null,
    fiber100: null,
  ),
  source: MealSourceDBO.custom,
  localImagePath: photo,
  dataVersion: 1,
);

IntakeDBO _intake({String? photo}) => IntakeDBO(
  id: 'entry-1',
  unit: 'g',
  amount: 550,
  type: IntakeTypeDBO.lunch,
  meal: _meal(photo: photo),
  dateTime: DateTime.utc(2026, 12, 5, 12),
);

void main() {
  late Box<IntakeDBO> box;
  late IntakeDataSource dataSource;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Hive.init('.');
    registerHiveAdaptersOnce();
  });

  setUp(() async {
    box = await Hive.openBox<IntakeDBO>(
      'entry_photo_${DateTime.now().microsecondsSinceEpoch}',
    );
    dataSource = IntakeDataSource(FakeHiveDBProvider(intakeBox: box));
  });

  tearDown(() async {
    await box.deleteFromDisk();
  });

  test('adds a photo to an entry logged without one', () async {
    await box.add(_intake());

    final updated = await dataSource.updateIntake('entry-1', {
      'localImagePath': 'meal_images/entry_entry-1_a.webp',
    });

    expect(updated!.meal.localImagePath, 'meal_images/entry_entry-1_a.webp');
    final stored = box.values.single;
    expect(stored.meal.localImagePath, 'meal_images/entry_entry-1_a.webp');
    // Everything else about the entry and its food stays as it was.
    expect(stored.amount, 550);
    expect(stored.type, IntakeTypeDBO.lunch);
    expect(stored.meal.code, 'quick-1');
    expect(stored.meal.name, 'Lunch plate');
    expect(stored.meal.nutriments.energyKcal100, 100);
    expect(stored.meal.source, MealSourceDBO.custom);
    expect(stored.meal.dataVersion, 1);
  });

  test('null takes the photo off', () async {
    await box.add(_intake(photo: 'meal_images/quick-1.webp'));

    await dataSource.updateIntake('entry-1', {'localImagePath': null});

    expect(box.values.single.meal.localImagePath, isNull);
  });

  test('an edit without the key leaves the photo alone', () async {
    await box.add(_intake(photo: 'meal_images/quick-1.webp'));

    await dataSource.updateIntake('entry-1', {'amount': 300.0});

    final stored = box.values.single;
    expect(stored.amount, 300);
    expect(stored.meal.localImagePath, 'meal_images/quick-1.webp');
  });

  test('renames a Quick add entry, keeping its photo and nutrients', () async {
    await box.add(_intake(photo: 'meal_images/quick-1.webp'));

    await dataSource.updateIntake('entry-1', {'name': 'Chicken bowl'});

    final stored = box.values.single;
    expect(stored.meal.name, 'Chicken bowl');
    expect(stored.meal.localImagePath, 'meal_images/quick-1.webp');
    expect(stored.meal.code, 'quick-1');
    expect(stored.meal.nutriments.energyKcal100, 100);
    expect(stored.amount, 550);
  });

  test('an edit without a name keeps the name', () async {
    await box.add(_intake());

    await dataSource.updateIntake('entry-1', {'amount': 200.0});

    expect(box.values.single.meal.name, 'Lunch plate');
  });

  test('entries differing only in their name are not equal', () {
    final renamed = IntakeDBO(
      id: 'entry-1',
      unit: 'g',
      amount: 550,
      type: IntakeTypeDBO.lunch,
      meal: _meal().withName('Chicken bowl'),
      dateTime: DateTime.utc(2026, 12, 5, 12),
    );

    expect(
      IntakeEntity.fromIntakeDBO(renamed),
      isNot(IntakeEntity.fromIntakeDBO(_intake())),
    );
  });

  test('entries differing only in their photo are not equal', () {
    final without = IntakeEntity.fromIntakeDBO(_intake());
    final withPhoto = IntakeEntity.fromIntakeDBO(
      _intake(photo: 'meal_images/quick-1.webp'),
    );

    expect(without, isNot(withPhoto));
    expect(without, IntakeEntity.fromIntakeDBO(_intake()));
  });
}
