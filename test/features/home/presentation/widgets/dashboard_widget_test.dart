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
}
