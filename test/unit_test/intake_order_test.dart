import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_type_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_nutriments_dbo.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/usecase/move_intake_usecase.dart';

import '../helpers/fake_hive_db_provider.dart';
import '../helpers/hive_test_setup.dart';

IntakeDBO _intake(
  String id, {
  IntakeTypeDBO type = IntakeTypeDBO.breakfast,
  int? position,
}) => IntakeDBO(
  id: id,
  unit: 'g',
  amount: 100,
  type: type,
  dateTime: DateTime(2026, 12, 29, 9),
  position: position,
  meal: MealDBO(
    code: id,
    name: id,
    brands: null,
    thumbnailImageUrl: null,
    mainImageUrl: null,
    url: null,
    mealQuantity: null,
    mealUnit: 'g',
    servingQuantity: null,
    servingUnit: null,
    servingSize: null,
    nutriments: MealNutrimentsDBO.fromJson(const {}),
    source: MealSourceDBO.custom,
  ),
);

void main() {
  late Directory dir;
  late Box<IntakeDBO> box;
  late IntakeDataSource source;
  late MoveIntakeUsecase move;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerHiveAdaptersOnce();
  });

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ont_order');
    Hive.init(dir.path);
    box = await Hive.openBox<IntakeDBO>('order');
    source = IntakeDataSource(FakeHiveDBProvider(intakeBox: box));
    move = MoveIntakeUsecase(IntakeRepository(source));
  });

  tearDown(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  Future<List<String>> meal([
    IntakeTypeDBO type = IntakeTypeDBO.breakfast,
  ]) async => [
    for (final i in await source.getAllIntakesByDate(type, DateTime(2026, 12, 29)))
      i.id,
  ];

  Future<IntakeEntity> entity(String id) async =>
      IntakeEntity.fromIntakeDBO((await source.getIntakeById(id))!);

  test('kept as put, with later ones at the end', () async {
    for (final id in ['a', 'b', 'c']) {
      await source.addIntake(_intake(id));
    }
    expect(await meal(), ['a', 'b', 'c']);
    await move.moveIntake(
      await entity('c'),
      IntakeTypeEntity.breakfast,
      order: ['c', 'a', 'b'],
    );
    expect(await meal(), ['c', 'a', 'b']);
    await source.addIntake(_intake('d'));
    await source.addIntake(_intake('e'));
    expect(await meal(), ['c', 'a', 'b', 'd', 'e']);

    await box.close();
    box = await Hive.openBox<IntakeDBO>('order');
    source = IntakeDataSource(FakeHiveDBProvider(intakeBox: box));
    expect(await meal(), ['c', 'a', 'b', 'd', 'e'], reason: 'stored');
  });

  test('moved to a place in another meal, or to its end', () async {
    await source.addIntake(_intake('a'));
    await source.addIntake(_intake('b'));
    await source.addIntake(_intake('x', type: IntakeTypeDBO.lunch));
    await source.addIntake(_intake('y', type: IntakeTypeDBO.lunch));
    await move.moveIntake(
      await entity('a'),
      IntakeTypeEntity.lunch,
      order: ['x', 'a', 'y'],
    );
    expect(await meal(IntakeTypeDBO.lunch), ['x', 'a', 'y']);
    // Its place there says nothing about breakfast.
    await move.moveIntake(await entity('x'), IntakeTypeEntity.breakfast);
    expect((await source.getIntakeById('x'))!.position, isNull);
    expect(await meal(), ['b', 'x']);
  });

  test('editing an entry keeps its place', () async {
    await source.addIntake(_intake('a', position: 1));
    await source.addIntake(_intake('b', position: 0));
    await source.updateIntake('b', {'amount': 50.0});
    expect(await meal(), ['b', 'a']);
  });

  test('an entry nobody moved reads as it always did', () {
    // Else every entry would look changed to a phone on an older ONT+.
    expect(_intake('a').toJson(), isNot(contains('position')));
    final json = _intake('a', position: 2).toJson();
    expect(json['position'], 2);
  });
}
