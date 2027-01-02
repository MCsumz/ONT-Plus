import 'package:animated_flip_counter/animated_flip_counter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/kcal_goal_breakdown_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_breakdown_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/energy.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/home/presentation/widgets/dashboard_widget.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/kcal_goal_info_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:percent_indicator/circular_percent_indicator.dart';
import 'package:provider/provider.dart';

import '../../../../fixture/user_entity_fixtures.dart';

class _FakeBreakdownUsecase extends Fake implements GetKcalGoalBreakdownUsecase {
  final KcalGoalBreakdownEntity breakdown;

  _FakeBreakdownUsecase(this.breakdown);

  @override
  Future<KcalGoalBreakdownEntity> getBreakdown() async => breakdown;
}

Widget _wrap(Widget child) {
  return ChangeNotifierProvider(
    create: (_) => EnergyUnitProvider(usesKilojoules: false),
    child: MaterialApp(
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: S.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  setUp(() {
    // The gauge navigates to KcalGoalInfoScreen, which pulls its usecase
    // from the locator when none is injected.
    locator.registerSingleton<GetKcalGoalBreakdownUsecase>(
      _FakeBreakdownUsecase(KcalGoalBreakdownEntity.compute(
        user: UserEntityFixtures.youngSedentaryMaleWantingToMaintainWeight,
        totalKcalActivities: 0,
      )),
    );
  });

  tearDown(() {
    GetIt.instance.reset();
  });

  DashboardWidget dashboardWidget({required double totalKcalLeft}) {
    return DashboardWidget(
      totalKcalSupplied: 2800,
      totalKcalBurned: 200,
      totalKcalDaily: 2500,
      totalKcalLeft: totalKcalLeft,
      totalCarbsIntake: 100,
      totalFatsIntake: 30,
      totalProteinsIntake: 60,
      totalCarbsGoal: 375,
      totalFatsGoal: 69,
      totalProteinsGoal: 93,
    );
  }

  testWidgets('the gauge glides on from its old value when food is logged',
      (tester) async {
    double shown() {
      final painter = tester
          .widgetList<CustomPaint>(find.descendant(
            of: find.byType(CircularPercentIndicator),
            matching: find.byType(CustomPaint),
          ))
          .map((paint) => paint.painter)
          .whereType<CustomPainter>()
          .first;
      // The package's painter is private; its progress is in degrees.
      return (painter as dynamic).progress as double;
    }

    await tester.pumpWidget(_wrap(dashboardWidget(totalKcalLeft: 1250)));
    await tester.pumpAndSettle();
    final before = shown();
    expect(before, greaterThan(0));

    await tester.pumpWidget(_wrap(dashboardWidget(totalKcalLeft: 1000)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(shown(), greaterThanOrEqualTo(before));
    await tester.pumpAndSettle();
    expect(shown(), greaterThan(before));
  });

  testWidgets('reaching the goal is celebrated once a day, passing it is not',
      (tester) async {
    Future<int> eat(double supplied, {int day = 1}) async {
      await tester.pumpWidget(_wrap(DashboardWidget(
        day: DateTime(2026, 1, day),
        totalKcalSupplied: supplied,
        totalKcalBurned: 0,
        totalKcalDaily: 2000,
        totalKcalLeft: 2000 - supplied,
        totalCarbsIntake: 100,
        totalFatsIntake: 30,
        totalProteinsIntake: 60,
        totalCarbsGoal: 375,
        totalFatsGoal: 69,
        totalProteinsGoal: 93,
      )));
      await tester.pumpAndSettle();
      // The drops set off once the ring was in view for a moment.
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return tester.widget<GoalWave>(find.byType(GoalWave)).count;
    }

    expect(await eat(1000), 0);
    expect(await eat(1990), 1);
    // Removed and logged again.
    expect(await eat(1000), 1);
    expect(await eat(1990), 1);
    // Another day that is full already, then one that is passed at once.
    expect(await eat(1995, day: 2), 1);
    expect(await eat(500, day: 3), 1);
    expect(await eat(2600, day: 3), 1);
  });

  testWidgets('figure, ring and macro bars go on together, and red at the goal',
      (tester) async {
    Widget day(double part) => _wrap(DashboardWidget(
          day: DateTime(2026),
          totalKcalSupplied: 2000 * part,
          totalKcalBurned: 0,
          totalKcalDaily: 2000,
          totalKcalLeft: 2000 - 2000 * part,
          totalCarbsIntake: 200 * part,
          totalFatsIntake: 30 * part,
          totalProteinsIntake: 60 * part,
          totalCarbsGoal: 400,
          totalFatsGoal: 60,
          totalProteinsGoal: 120,
        ));
    await tester.pumpWidget(day(0));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    for (final to in [1.25, 0.0]) {
      await tester.pumpWidget(day(to));
      var between = 0;
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        final ring = tester.widget<CircularPercentIndicator>(
          find.byType(CircularPercentIndicator),
        );
        final figure = tester
            .widget<AnimatedFlipCounter>(find.byType(AnimatedFlipCounter))
            .value;
        final over = ring.progressColor == AppPalette.light.ringOver;
        final eaten = (over ? 2000 + figure : 2000 - figure) / 2000;
        expect(ring.percent, closeTo(eaten.clamp(0, 1), 0.035));
        final carbs = tester
            .widgetList<Text>(find.textContaining('/400 g'))
            .single
            .data!;
        expect(int.parse(carbs.split('/').first) / 200, closeTo(eaten, 0.03));
        if (eaten > 0.02 && eaten < 1.23) between++;
      }
      // A day and a quarter does not rush past.
      expect(between, greaterThan(30));
      expect(
        tester.widget<LivingBar>(find.byType(LivingBar).first).value,
        closeTo(to / 2, 0.001),
      );
    }
  });

  testWidgets('two meals removed one after the other take as long as both',
      (tester) async {
    Widget eaten(double kcal) => _wrap(DashboardWidget(
          day: DateTime(2026),
          totalKcalSupplied: kcal,
          totalKcalBurned: 0,
          totalKcalDaily: 2000,
          totalKcalLeft: 2000 - kcal,
          totalCarbsIntake: kcal / 10,
          totalFatsIntake: 30,
          totalProteinsIntake: 60,
          totalCarbsGoal: 200,
          totalFatsGoal: 60,
          totalProteinsGoal: 120,
        ));
    double ring() => tester
        .widget<CircularPercentIndicator>(find.byType(CircularPercentIndicator))
        .percent;
    Future<int> until(double percent) async {
      var ms = 0;
      while ((ring() - percent).abs() > 0.002 && ms < 9000) {
        await tester.pump(const Duration(milliseconds: 20));
        ms += 20;
      }
      return ms;
    }

    await tester.pumpWidget(eaten(1800));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpWidget(eaten(1200));
    final one = await until(0.6);
    expect(one, greaterThan(1400));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // The second one as the first has hardly begun to leave.
    await tester.pumpWidget(eaten(800));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpWidget(eaten(200));
    await tester.pump();
    final both = await until(0.1);
    expect(both, greaterThan(one + 200));
    final bar = tester.widget<LivingBar>(find.byType(LivingBar).first);
    expect(bar.value, closeTo(0.1, 0.001));
    expect(
      bar.pace!.filling.inMilliseconds,
      closeTo(EnergyPace(-0.5, from: 1, to: 0).filling.inMilliseconds, 60),
    );
  });

  testWidgets(
    'kcal gauge turns red when intake exceeds the daily goal',
    (tester) async {
      await tester.pumpWidget(_wrap(dashboardWidget(totalKcalLeft: -300)));
      await tester.pumpAndSettle();

      final gauge = tester.widget<CircularPercentIndicator>(
        find.byType(CircularPercentIndicator),
      );

      expect(gauge.progressColor, AppPalette.light.ringOver);
    },
  );

  testWidgets(
    'kcal gauge exposes a semantic tap action that opens the goal screen '
    '(regression: excludeSemantics stripped the GestureDetector tap, so '
    'screen readers announced a button that could not be activated)',
    (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      await tester.binding.setSurfaceSize(const Size(500, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_wrap(dashboardWidget(totalKcalLeft: 1900)));
      await tester.pumpAndSettle();

      final gauge = tester.widget<CircularPercentIndicator>(
        find.byType(CircularPercentIndicator),
      );
      expect(gauge.progressColor, ThemeData().colorScheme.primary);

      final gaugeFinder = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.identifier == 'home-kcal-gauge',
      );
      expect(gaugeFinder, findsOneWidget);

      final node = tester.getSemantics(gaugeFinder);
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
        reason: 'excludeSemantics drops the GestureDetector\'s tap action, '
            'so the Semantics node must register its own onTap',
      );

      // Activate the node the way TalkBack/VoiceOver do — via the semantic
      // action, not a pointer tap.
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pumpAndSettle();

      expect(find.byType(KcalGoalInfoScreen), findsOneWidget);

      semanticsHandle.dispose();
    },
  );

  testWidgets('macros are rounded, as in the Diary', (tester) async {
    await tester.pumpWidget(_wrap(const DashboardWidget(
      totalKcalSupplied: 2800,
      totalKcalBurned: 0,
      totalKcalDaily: 2500,
      totalKcalLeft: 500,
      totalCarbsIntake: 404,
      totalFatsIntake: 88.99,
      totalProteinsIntake: 99.4,
      totalCarbsGoal: 496.54,
      totalFatsGoal: 91.95,
      totalProteinsGoal: 124.14,
    )));
    await tester.pumpAndSettle();
    for (final grams in ['404/497 g', '89/92 g', '99/124 g']) {
      expect(find.text(grams), findsOneWidget);
    }
  });
}
