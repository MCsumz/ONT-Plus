import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/copy_day_sheet.dart';
import 'package:opennutritracker/features/home/presentation/widgets/copy_from_day_sheet.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

// Copy a day, on Home and in the Diary: a whole day's foods from any day to
// any other.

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
    locator.registerFactory<MealDetailBloc>(_MealDetailBloc.new);
    locator.registerFactory<HomeBloc>(_HomeBloc.new);
    locator.registerFactory<DiaryBloc>(_DiaryBloc.new);
    locator.registerFactory<CalendarDayBloc>(_CalendarDayBloc.new);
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

  /// Opens the sheet from a screen showing [viewed].
  Future<void> open(WidgetTester tester, DateTime viewed) async {
    tester.view.physicalSize = const Size(400, 900);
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
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => CopyDaySheet.open(
                  context,
                  viewedDay: viewed,
                  usesImperialUnits: false,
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

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  List<String> loggedNames() => [for (final entry in _logged) entry.name];

  final today = DateTime(2026, 12, 28);

  testWidgets('from today it copies yesterday, whole, into its own meals', (
    tester,
  ) async {
    await open(tester, _now);
    expect(source.asked, [_yesterday]);
    expect(find.textContaining('Yesterday'), findsOneWidget);
    expect(find.textContaining('Today'), findsOneWidget);
    await tapAndSettle(tester, find.text('Copy 4 entries'));

    expect(loggedNames(), ['Skyr Müsli', 'Coffee', 'Thunfischbrot', 'Burger']);
    expect(_logged.map((e) => e.type), [
      IntakeTypeEntity.breakfast,
      IntakeTypeEntity.breakfast,
      IntakeTypeEntity.lunch,
      IntakeTypeEntity.dinner,
    ]);
    expect(find.textContaining('4 entries copied to Today'), findsOneWidget);
    expect(_refreshed, containsAll(['home', 'diary', 'calendar']));
  });

  testWidgets('from another day it copies that day to today', (tester) async {
    await open(tester, DateTime(2026, 12, 25));
    expect(source.asked, [DateTime(2026, 12, 25)]);
    expect(find.text('Weihnachtsessen'), findsOneWidget);
    final before = DateTime.now();
    await tapAndSettle(tester, find.text('Copy 1 entry'));

    expect(_logged.single.type, IntakeTypeEntity.dinner);
    // Logged now, not at a midnight that would only name a day.
    expect(_logged.single.day.isBefore(before), isFalse);
  });

  testWidgets('leaves out what is unticked', (tester) async {
    await open(tester, _now);
    await tapAndSettle(tester, find.text('Breakfast'));
    await tapAndSettle(tester, find.text('Burger'));
    await tapAndSettle(tester, find.text('Copy 1 entry'));
    expect(loggedNames(), ['Thunfischbrot']);
  });

  testWidgets('swapped, it copies today to the other day', (tester) async {
    source.days[today] = [_entry('Pancakes', IntakeTypeEntity.breakfast)];
    await open(tester, DateTime(2026, 12, 25));
    await tapAndSettle(tester, find.byTooltip('Swap days'));
    expect(source.asked.last, today);
    await tapAndSettle(tester, find.text('Copy 1 entry'));

    expect(loggedNames(), ['Pancakes']);
    expect(_logged.single.day, DateTime(2026, 12, 25));
    expect(find.textContaining('copied to Fri, Dec 25'), findsOneWidget);
  });

  testWidgets('from a planned day it copies today to it', (tester) async {
    source.days[today] = [_entry('Pancakes', IntakeTypeEntity.breakfast)];
    await open(tester, DateTime(2026, 12, 29));
    await tapAndSettle(tester, find.text('Copy 1 entry'));
    expect(loggedNames(), ['Pancakes']);
    expect(_logged.single.day, DateTime(2026, 12, 29));
  });

  testWidgets('does not copy a day onto itself', (tester) async {
    await open(tester, _now);
    // The day it goes to, back to yesterday too.
    await tapAndSettle(tester, find.byTooltip('Previous day').last);
    expect(find.text('Pick two different days.'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull);
  });
}
