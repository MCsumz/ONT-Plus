import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/fasting/presentation/fasting_stages.dart';
import 'package:opennutritracker/features/fasting/presentation/widgets/fasting_stage_widgets.dart';
import 'package:opennutritracker/generated/l10n.dart';

Widget _app(Widget child, {double width = 400}) => MaterialApp(
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: S.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(width: width, child: SingleChildScrollView(child: child)),
        ),
      ),
    );

void main() {
  group('FastingStage', () {
    test('at() names the stage for the time fasted', () {
      expect(FastingStage.at(Duration.zero), FastingStage.digesting);
      expect(FastingStage.at(const Duration(hours: 3, minutes: 59)),
          FastingStage.digesting);
      expect(FastingStage.at(const Duration(hours: 4)), FastingStage.storedSugar);
      expect(FastingStage.at(const Duration(hours: 13)),
          FastingStage.switchingToFat);
      expect(FastingStage.at(const Duration(hours: 16)), FastingStage.fatBurning);
      expect(FastingStage.at(const Duration(hours: 30)), FastingStage.deeperFast);
      expect(FastingStage.at(const Duration(hours: 50)), FastingStage.longFast);
    });

    test('within() lists what a fast reaches, the stage at its end included',
        () {
      expect(FastingStage.within(const Duration(hours: 13)), [
        FastingStage.digesting,
        FastingStage.storedSugar,
        FastingStage.switchingToFat,
      ]);
      expect(FastingStage.within(const Duration(hours: 16)).last,
          FastingStage.fatBurning);
      expect(FastingStage.within(const Duration(hours: 36)),
          FastingStage.values);
      expect(FastingStage.within(const Duration(hours: 2)),
          [FastingStage.digesting]);
    });

    test('progressAt() runs from the stage start to the next one', () {
      expect(FastingStage.storedSugar.progressAt(const Duration(hours: 2)), 0);
      expect(FastingStage.storedSugar.progressAt(const Duration(hours: 8)), 0.5);
      expect(FastingStage.storedSugar.progressAt(const Duration(hours: 20)), 1);
      expect(FastingStage.longFast.progressAt(const Duration(hours: 40)), 1);
    });

    test('the wait to the next stage reads naturally', () {
      expect(fastingWaitLabel(const Duration(hours: 2, minutes: 15)),
          '2 h 15 min');
      expect(fastingWaitLabel(const Duration(minutes: 45)), '45 min');
      expect(fastingWaitLabel(const Duration(hours: 3)), '3 h');
      // Rounds up: 30 seconds left is "1 min", not "0 min".
      expect(fastingWaitLabel(const Duration(seconds: 30)), '1 min');
    });
  });

  testWidgets('the timeline marks done, now and still to come', (tester) async {
    await tester.pumpWidget(_app(const FastingStagesCard(
      elapsed: Duration(hours: 13, minutes: 30),
      target: Duration(hours: 16),
    )));

    expect(find.text('Fasting stages'), findsOneWidget);
    for (final name in [
      'Digesting',
      'Running on stored sugar',
      'Switching to fat',
      'Fat burning',
    ]) {
      expect(find.textContaining(name), findsOneWidget, reason: name);
    }
    expect(find.textContaining('Deeper fast'), findsNothing);
    expect(find.text('Now'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
    expect(find.text('in 2 h 30 min'), findsOneWidget);
    expect(find.textContaining('rough guide'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long fast on a narrow phone still fits', (tester) async {
    await tester.pumpWidget(_app(
      const FastingStagesCard(
        elapsed: Duration(hours: 1),
        target: Duration(hours: 36),
      ),
      width: 300,
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('Now'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('the stage chip names the stage', (tester) async {
    await tester.pumpWidget(
      _app(const FastingStageChip(stage: FastingStage.fatBurning)),
    );
    expect(find.text('Fat burning'), findsOneWidget);
    expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
  });
}
