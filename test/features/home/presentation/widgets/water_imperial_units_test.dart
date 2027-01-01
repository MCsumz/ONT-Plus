import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/water_intake_entity.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/log_water_dialog.dart';
import 'package:opennutritracker/features/home/presentation/widgets/quick_water_widget.dart';
import 'package:opennutritracker/generated/l10n.dart';

import '../../../../helpers/test_l10n.dart';

class _RecordingHomeBloc extends Fake implements HomeBloc {
  final List<int> addedMl = [];

  @override
  Future<void> addWaterIntake(int amountMl) async => addedMl.add(amountMl);

  int cleared = 0;
  List<WaterIntakeEntity> restored = const [];

  @override
  Future<List<WaterIntakeEntity>> clearWaterIntake() async {
    cleared++;
    return [
      for (final ml in [500, 250])
        WaterIntakeEntity(id: '$ml', dateTime: DateTime(2026), amountMl: ml),
    ];
  }

  @override
  Future<void> restoreWaterIntake(List<WaterIntakeEntity> entries) async =>
      restored = entries;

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

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: const [S.delegate],
  supportedLocales: S.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

Widget _dialogLauncher(bool usesImperialUnits) => Builder(
  builder: (context) => ElevatedButton(
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => LogWaterDialog(usesImperialUnits: usesImperialUnits),
    ),
    child: const Text('Open'),
  ),
);

void main() {
  late _RecordingHomeBloc homeBloc;

  setUp(() {
    homeBloc = _RecordingHomeBloc();
    locator
      ..registerSingleton<HomeBloc>(homeBloc)
      ..registerSingleton<DiaryBloc>(_FakeDiaryBloc())
      ..registerSingleton<CalendarDayBloc>(_FakeCalendarDayBloc());
  });

  tearDown(() async => locator.reset());

  group('water chip (#1306)', () {
    testWidgets('shows fl oz with imperial food units', (tester) async {
      await tester.pumpWidget(
        _app(
          const QuickWaterWidget(
            waterMlToday: 1500,
            waterGoalMl: 2000,
            usesImperialUnits: true,
          ),
        ),
      );

      expect(find.text(l10nEn.waterChipLabelFlOz(51, 68)), findsOneWidget);
    });

    testWidgets('keeps ml with metric food units', (tester) async {
      await tester.pumpWidget(
        _app(const QuickWaterWidget(waterMlToday: 1500, waterGoalMl: 2000)),
      );

      expect(find.text(l10nEn.waterChipLabel(1500, 2000)), findsOneWidget);
    });
  });

  group('setting the water back to 0', () {
    Widget chip(int ml) =>
        _app(QuickWaterWidget(waterMlToday: ml, waterGoalMl: 2000));

    testWidgets('removes the whole day and can be undone', (tester) async {
      await tester.pumpWidget(chip(750));
      await tester.tap(find.byType(QuickWaterWidget));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.logWaterClearLabel));
      await tester.pumpAndSettle();

      expect(homeBloc.cleared, 1);
      expect(find.byType(LogWaterDialog), findsNothing);
      expect(find.text(l10nEn.logWaterClearedLabel(750)), findsOneWidget);
      await tester.tap(find.text(l10nEn.logWaterClearedUndoLabel));
      expect(homeBloc.restored.map((e) => e.amountMl), [500, 250]);
    });

    testWidgets('its message goes away by itself', (tester) async {
      await tester.pumpWidget(chip(750));
      await tester.tap(find.byType(QuickWaterWidget));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.logWaterClearLabel));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SnackBar), findsNothing);
      expect(homeBloc.restored, isEmpty);
    });

    testWidgets('is not offered while there is none', (tester) async {
      await tester.pumpWidget(chip(0));
      await tester.tap(find.byType(QuickWaterWidget));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.logWaterClearLabel), findsNothing);
      expect(find.text(l10nEn.logWaterUndoLabel), findsOneWidget);
    });
  });

  group('log water dialog (#1306)', () {
    testWidgets('starts on a cup in fl oz and stores the amount in ml', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_dialogLauncher(true)));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text(l10nEn.logWaterAmountLabelFlOz(8)), findsOneWidget);

      await tester.tap(find.text(l10nEn.dialogOKLabel));
      await tester.pumpAndSettle();

      // 8 fl oz = 236.6 ml
      expect(homeBloc.addedMl, [237]);
    });

    testWidgets('metric still starts on 250 ml', (tester) async {
      await tester.pumpWidget(_app(_dialogLauncher(false)));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text(l10nEn.logWaterAmountLabel(250)), findsOneWidget);

      await tester.tap(find.text(l10nEn.dialogOKLabel));
      await tester.pumpAndSettle();

      expect(homeBloc.addedMl, [250]);
    });
  });
}
