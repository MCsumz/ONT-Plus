import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/usecase/move_intake_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/entry_drag.dart';
import 'package:opennutritracker/core/presentation/widgets/intake_card.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_sort_type.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/intake_vertical_list.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

IntakeEntity _entry(String name, IntakeTypeEntity type) => IntakeEntity(
  id: name,
  unit: 'g',
  amount: 100,
  type: type,
  dateTime: DateTime(2026),
  meal: MealEntity(
    code: name,
    name: name,
    url: null,
    mealQuantity: '100',
    mealUnit: 'g',
    servingQuantity: null,
    servingUnit: 'g',
    servingSize: '100 g',
    nutriments: const MealNutrimentsEntity(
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

/// What is stored, and the pages showing it.
class _Store extends Fake implements MoveIntakeUsecase {
  Map<IntakeTypeEntity, List<IntakeEntity>> meals = {
    IntakeTypeEntity.breakfast: [
      for (final n in ['egg', 'toast', 'milk'])
        _entry(n, IntakeTypeEntity.breakfast),
    ],
    IntakeTypeEntity.lunch: [
      for (final n in ['soup', 'salad']) _entry(n, IntakeTypeEntity.lunch),
    ],
  };
  int writes = 0;
  bool fails = false;
  VoidCallback reload = () {};

  List<String> names(IntakeTypeEntity type) => [
    for (final e in meals[type]!) e.id,
  ];

  @override
  Future<IntakeEntity?> moveIntake(
    IntakeEntity intake,
    IntakeTypeEntity targetType, {
    List<String>? order,
  }) async {
    writes++;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (fails) return null;
    final moved = _entry(intake.id, targetType);
    final all = {
      for (final entries in meals.values)
        for (final e in entries) e.id: e,
      intake.id: moved,
    };
    meals = {
      for (final MapEntry(:key, :value) in meals.entries)
        key: key == targetType
            ? [for (final id in order!) all[id]!]
            : [for (final e in value) if (e.id != intake.id) e],
    };
    return moved;
  }
}

class _HomeBloc extends Fake implements HomeBloc {
  @override
  void add(HomeEvent event) => _store.reload();
}

class _CalendarDayBloc extends Fake implements CalendarDayBloc {
  @override
  void add(CalendarDayEvent event) {}
}

late _Store _store;

class _Day extends StatefulWidget {
  final DiarySortType? sort;
  final ValueChanged<DiarySortType>? onSort;

  const _Day({this.sort, this.onSort});

  @override
  State<_Day> createState() => _DayState();
}

class _DayState extends State<_Day> {
  @override
  void initState() {
    super.initState();
    _store.reload = () => setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      for (final (type, title) in [
        (AddMealType.breakfastType, 'Breakfast'),
        (AddMealType.lunchType, 'Lunch'),
      ])
        IntakeVerticalList(
          key: ValueKey(title),
          day: DateTime(2026),
          title: title,
          listIcon: Icons.abc,
          addMealType: type,
          intakeList: _store.meals[type.getIntakeType()]!,
          usesImperialUnits: false,
          onDeleteIntakeCallback: (_, _) {},
          sortType: widget.sort,
          onSortTypeChanged: widget.onSort,
        ),
    ],
  );
}

void main() {
  const breakfast = IntakeTypeEntity.breakfast;
  const lunch = IntakeTypeEntity.lunch;

  setUp(() {
    _store = _Store();
    GetIt.instance
      ..registerSingleton<MoveIntakeUsecase>(_store)
      ..registerSingleton<HomeBloc>(_HomeBloc())
      ..registerSingleton<CalendarDayBloc>(_CalendarDayBloc());
  });
  tearDown(() async {
    EntryDrag.instance.end();
    await GetIt.instance.reset();
  });

  Future<void> show(
    WidgetTester tester, {
    DiarySortType? sort,
    ValueChanged<DiarySortType>? onSort,
    bool still = false,
  }) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<EnergyUnitProvider>(
        create: (_) => EnergyUnitProvider(),
        child: MaterialApp(
          localizationsDelegates: const [S.delegate],
          supportedLocales: S.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Scaffold(body: _Day(sort: sort, onSort: onSort)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder card(String name) => find.byWidgetPredicate(
    (w) => w is IntakeCard && w.intake.id == name && w.key == ValueKey(name),
  );

  double y(WidgetTester tester, String name) => tester.getCenter(card(name)).dy;

  /// The entries from top to bottom, as seen.
  List<String> seen(WidgetTester tester) {
    final names = [
      for (final w in tester.widgetList<IntakeCard>(find.byType(IntakeCard)))
        w.intake.id,
    ]..sort((a, b) => y(tester, a).compareTo(y(tester, b)));
    return names;
  }

  Future<TestGesture> pickUp(WidgetTester tester, String name) async {
    final gesture = await tester.startGesture(tester.getCenter(card(name)));
    await tester.pump(const Duration(milliseconds: 600));
    return gesture;
  }

  Future<void> carry(WidgetTester tester, TestGesture finger, double dy) async {
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(Offset(0, dy / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('an entry goes to another place in its meal', (tester) async {
    await show(tester);
    final step = y(tester, 'toast') - y(tester, 'egg');
    final places = [for (final n in seen(tester)) y(tester, n)];
    final finger = await pickUp(tester, 'egg');
    // Nothing jumps as it is lifted: its place stays open.
    expect(y(tester, 'toast'), moreOrLessEquals(places[1], epsilon: 0.5));

    await carry(tester, finger, step * 1.2);
    // Toast made way, milk did not have to.
    expect(y(tester, 'toast'), moreOrLessEquals(places[0], epsilon: 0.5));
    expect(y(tester, 'milk'), moreOrLessEquals(places[2], epsilon: 0.5));
    expect(_store.writes, 0);

    await finger.up();
    await tester.pump();
    // Still under the finger as it is let go, then it glides into place.
    expect(
      y(tester, 'egg'),
      moreOrLessEquals(places[0] + step * 1.2, epsilon: 4),
    );
    await tester.pumpAndSettle();
    expect(seen(tester), ['toast', 'egg', 'milk', 'soup', 'salad']);
    expect([for (final n in seen(tester)) y(tester, n)], places);
    expect(_store.names(breakfast), ['toast', 'egg', 'milk']);
    expect(_store.writes, 1);
    expect(find.byType(SnackBar), findsNothing);
    expect(EntryDrag.instance.entry, isNull);
  });

  testWidgets('to the end and back up again', (tester) async {
    await show(tester);
    final step = y(tester, 'toast') - y(tester, 'egg');
    var finger = await pickUp(tester, 'egg');
    await carry(tester, finger, step * 2);
    await finger.up();
    await tester.pumpAndSettle();
    expect(_store.names(breakfast), ['toast', 'milk', 'egg']);

    finger = await pickUp(tester, 'egg');
    await carry(tester, finger, -step * 2);
    await finger.up();
    await tester.pumpAndSettle();
    expect(_store.names(breakfast), ['egg', 'toast', 'milk']);
    expect(seen(tester).take(3), ['egg', 'toast', 'milk']);
  });

  testWidgets('it lands where it is dropped in another meal', (tester) async {
    await show(tester);
    // Between soup and salad, once Breakfast has closed up behind it.
    final way = y(tester, 'soup') + 20 - y(tester, 'egg');
    final finger = await pickUp(tester, 'egg');
    await carry(tester, finger, way);
    await finger.up();
    await tester.pump();
    // There at once, without waiting for the storage.
    expect(card('egg'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(seen(tester), ['toast', 'milk', 'soup', 'egg', 'salad']);
    expect(_store.names(breakfast), ['toast', 'milk']);
    expect(_store.names(lunch), ['soup', 'egg', 'salad']);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('let go where it was, or nowhere, nothing changes', (
    tester,
  ) async {
    await show(tester);
    final places = [for (final n in seen(tester)) y(tester, n)];
    var finger = await pickUp(tester, 'toast');
    await carry(tester, finger, 10);
    await finger.up();
    await tester.pumpAndSettle();
    // Below both meals.
    final way = 900 - y(tester, 'toast');
    finger = await pickUp(tester, 'toast');
    await carry(tester, finger, way);
    await finger.up();
    await tester.pumpAndSettle();
    expect(_store.writes, 0);
    expect([for (final n in seen(tester)) y(tester, n)], places);
  });

  testWidgets('what could not be stored goes back', (tester) async {
    await show(tester);
    _store.fails = true;
    final step = y(tester, 'toast') - y(tester, 'egg');
    final finger = await pickUp(tester, 'egg');
    await carry(tester, finger, step * 2);
    await finger.up();
    await tester.pumpAndSettle();
    expect(seen(tester).take(3), ['egg', 'toast', 'milk']);
  });

  testWidgets('placing by hand ends a sorting', (tester) async {
    final sorts = <DiarySortType>[];
    await show(tester, sort: DiarySortType.kcal, onSort: sorts.add);
    final step = y(tester, 'toast') - y(tester, 'egg');
    final finger = await pickUp(tester, 'egg');
    await carry(tester, finger, step);
    await finger.up();
    await tester.pumpAndSettle();
    expect(sorts, [DiarySortType.timeAdded]);
  });

  testWidgets('works without animations too', (tester) async {
    await show(tester, still: true);
    final step = y(tester, 'toast') - y(tester, 'egg');
    final finger = await pickUp(tester, 'egg');
    await carry(tester, finger, step);
    await finger.up();
    await tester.pump();
    expect(seen(tester).take(3), ['toast', 'egg', 'milk']);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(_store.names(breakfast), ['toast', 'egg', 'milk']);
  });

  test('the place follows the edges of what is held', () {
    int at(double y) => EntryDrag.slotAt(y, [80, 80, 80], 80);
    expect(at(40), 0);
    expect(at(79), 0);
    expect(at(81), 1);
    expect(at(161), 2);
    expect(at(1000), 3);
    expect(at(-50), 0);
    expect(EntryDrag.slotAt(10, const [], 80), 0);
  });
}
