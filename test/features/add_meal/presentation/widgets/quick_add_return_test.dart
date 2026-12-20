import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/add_meal/presentation/widgets/quick_add_bottom_sheet.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

import '../../../../helpers/test_l10n.dart';

// Logging with Quick add goes back to the main screen as it was — the same
// tab, and the day being browsed on Home or in the Diary — not to a fresh
// main screen, which opened on Home's today.

class _MainScreen extends StatefulWidget {
  const _MainScreen();

  static var created = 0;

  @override
  State<_MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<_MainScreen> {
  /// Stands in for the tab and day the user had picked.
  String browsing = 'Diary · yesterday';

  @override
  void initState() {
    super.initState();
    _MainScreen.created++;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        Text(browsing),
        TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => QuickAddBottomSheet(
                      intakeType: IntakeTypeEntity.lunch,
                      day: DateTime(2026, 12, 19),
                    ),
                  ),
                  child: const Text('quick add'),
                ),
              ),
            ),
          ),
          child: const Text('add food'),
        ),
      ],
    ),
  );
}

void main() {
  late List<IntakeEntity> logged;

  setUp(() {
    _MainScreen.created = 0;
    logged = [];
    GetIt.instance
      ..registerSingleton<AddIntakeUsecase>(_RecordingAddIntake(logged))
      ..registerSingleton<AddTrackedDayUsecase>(_TrackedDay())
      ..registerSingleton<HomeBloc>(_FakeHomeBloc())
      ..registerSingleton<DiaryBloc>(_FakeDiaryBloc())
      ..registerSingleton<CalendarDayBloc>(_FakeCalendarDayBloc());
  });

  tearDown(() => GetIt.instance.reset());

  testWidgets('back on the same main screen, still on the day browsed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<EnergyUnitProvider>(
        create: (_) => EnergyUnitProvider(),
        child: MaterialApp(
          localizationsDelegates: const [S.delegate],
          supportedLocales: S.supportedLocales,
          home: const _MainScreen(),
        ),
      ),
    );
    await tester.tap(find.text('add food'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('quick add'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.identifier == 'quick-add-title',
        ),
        matching: find.byType(TextField),
      ),
      'Toast',
    );
    await tester.enterText(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) =>
              w is Semantics && w.properties.identifier == 'quick-add-energy',
        ),
        matching: find.byType(TextField),
      ),
      '250',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10nEn.quickAddSubmitLabel));
    await tester.pumpAndSettle();

    expect(logged.single.meal.name, 'Toast');
    expect(logged.single.dateTime, DateTime(2026, 12, 19));
    expect(find.text('Diary · yesterday'), findsOneWidget);
    expect(find.text('add food'), findsOneWidget, reason: 'add screen closed');
    expect(find.text('quick add'), findsNothing);
    expect(_MainScreen.created, 1, reason: 'not a fresh main screen');
  });
}

class _RecordingAddIntake extends Fake implements AddIntakeUsecase {
  final List<IntakeEntity> logged;

  _RecordingAddIntake(this.logged);

  @override
  Future<void> addIntake(IntakeEntity intakeEntity) async =>
      logged.add(intakeEntity);
}

class _TrackedDay extends Fake implements AddTrackedDayUsecase {
  @override
  Future<bool> hasTrackedDay(DateTime day) async => true;

  @override
  Future<void> addDayCaloriesTracked(DateTime day, double kcal) async {}

  @override
  Future<void> addDayMacrosTracked(
    DateTime day, {
    double? carbsTracked,
    double? fatTracked,
    double? proteinTracked,
  }) async {}
}

class _FakeHomeBloc extends Fake implements HomeBloc {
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
