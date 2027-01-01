import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/energy.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';

void main() {
  Widget app(Widget child, {bool still = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 800),
            disableAnimations: still,
          ),
          child: Scaffold(body: child),
        ),
      );

  group('energy flow', () {
    final filled = <(int, int)>[];
    setUp(filled.clear);

    Widget flow(int value, {bool still = false}) {
      return app(
        still: still,
        _Flow(value: value, onFilled: (a, b) => filled.add((a, b))),
      );
    }

    testWidgets('the ring learns of new food as the first drops arrive',
        (tester) async {
      await tester.pumpWidget(flow(1));
      await tester.pumpWidget(flow(5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('5'), findsOneWidget);
      // It is not full before the last one is there.
      expect(filled, isEmpty);
      await tester.pumpAndSettle();
      expect(filled, [(1, 5)]);
    });

    testWidgets('the ring fills from the first drop there to the last',
        (tester) async {
      var flowing = false;
      await tester.pumpWidget(flow(1));
      await tester.pumpWidget(flow(5));
      var arrived = Duration.zero;
      var ended = Duration.zero;
      const step = Duration(milliseconds: 20);
      for (var at = step; tester.hasRunningAnimations; at += step) {
        await tester.pump(step);
        flowing = find.text('5').evaluate().isNotEmpty;
        if (flowing && arrived == Duration.zero) arrived = at;
        ended = at;
      }
      expect(
        (ended - arrived - _pace(1, 5)!.filling).inMilliseconds.abs(),
        lessThan(120),
      );
    });

    testWidgets('for removed food the ring goes down while drops flow back',
        (tester) async {
      await tester.pumpWidget(flow(5));
      await tester.pumpWidget(flow(2));
      expect(find.text('2'), findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      expect(filled, isEmpty);
    });

    testWidgets('more food while drops fly is one change in the end',
        (tester) async {
      await tester.pumpWidget(flow(1));
      await tester.pumpWidget(flow(5));
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(flow(8));
      await tester.pumpAndSettle();
      expect(find.text('8'), findsOneWidget);
      expect(filled, [(1, 8)]);
    });

    testWidgets('what the drops brought counts if something else changes',
        (tester) async {
      await tester.pumpWidget(flow(1));
      await tester.pumpWidget(flow(5));
      await tester.pump(const Duration(milliseconds: 300));
      // By 100: nothing eaten, as with an activity.
      await tester.pumpWidget(flow(105));
      await tester.pumpAndSettle();
      expect(find.text('105'), findsOneWidget);
      expect(filled, [(1, 105)]);
    });

    testWidgets('food removed while drops fly is not shown too late',
        (tester) async {
      await tester.pumpWidget(flow(5));
      await tester.pumpWidget(flow(9));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(flow(3));
      expect(find.text('3'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('3'), findsOneWidget);
      expect(filled, isEmpty);
    });

    testWidgets('with animations off everything shows at once',
        (tester) async {
      await tester.pumpWidget(flow(1, still: true));
      for (final value in [5, 2]) {
        await tester.pumpWidget(flow(value, still: true));
        expect(find.text('$value'), findsOneWidget);
        expect(tester.hasRunningAnimations, isFalse);
      }
    });
  });

  group('energy pace', () {
    EnergyPace pace(double share, {double from = 0}) => EnergyPace(
          share,
          from: from,
          to: (from + share).clamp(0.0, 1.0),
        );

    test('a bite is quick, a meal takes its time, a day the longest', () {
      int ms(double share) => pace(share).filling.inMilliseconds;
      expect(ms(0.03), lessThan(800));
      expect(ms(0.1), inInclusiveRange(1000, 1250));
      expect(ms(0.3), inInclusiveRange(1600, 1900));
      expect(ms(0.5), inInclusiveRange(2000, 2300));
      expect(ms(1), inInclusiveRange(2700, 3200));
      // Three days at once are no longer than one.
      expect(ms(3), ms(1));
    });

    test('the more it is, the longer it takes and the more drops come', () {
      var before = pace(0.02);
      for (final share in [0.05, 0.1, 0.2, 0.4, 0.6, 0.8, 1.0]) {
        final more = pace(share);
        expect(more.filling, greaterThan(before.filling));
        expect(more.drops, greaterThan(before.drops));
        before = more;
      }
    });

    test('removing takes as long as adding the same', () {
      for (final share in [0.05, 0.3, 0.6, 1.0]) {
        final gone = pace(-share, from: 1);
        expect(gone.back, isTrue);
        expect(gone.wait, Duration.zero);
        expect(gone.filling, pace(share).filling);
        expect(gone.drops, pace(share).drops);
      }
    });

    test('knows how much is still on its way', () {
      final meal = pace(0.4);
      expect(meal.restAfter(Duration.zero), 0.4);
      expect(meal.restAfter(meal.wait), 0.4);
      expect(
        meal.restAfter(meal.wait + meal.filling ~/ 2),
        closeTo(0.2, 0.01),
      );
      expect(meal.restAfter(meal.length * 2), 0);
      final gone = pace(-0.4, from: 1);
      expect(gone.restAfter(gone.filling ~/ 2), closeTo(-0.2, 0.01));
    });

    test('a ring is full as the goal is reached, not once the rest is there',
        () {
      final over = EnergyPace.curveWithin(Curves.linear, 0.5, 1.5);
      expect(over.transform(0.25), closeTo(0.5, 0.001));
      expect(over.transform(0.5), closeTo(1, 0.001));
      expect(over.transform(0.8), 1);
      // The other way round it stays full for as long.
      final back = EnergyPace.curveWithin(Curves.linear, 1.5, 0.5);
      expect(back.transform(0.4), 0);
      expect(back.transform(0.75), closeTo(0.5, 0.001));
      final inside = EnergyPace.curveWithin(Curves.linear, 0.2, 0.6);
      expect(inside.transform(0.3), closeTo(0.3, 0.001));
    });
  });

  testWidgets('a bar fills up together with the ring, not before',
      (tester) async {
    final pace = EnergyPace(1, from: 0, to: 1);
    late double shown;
    Widget bar(double value, EnergyPace? pace) => app(
          PacedValue(
            value: value,
            pace: pace,
            builder: (context, v) {
              shown = v;
              return const SizedBox();
            },
          ),
        );
    await tester.pumpWidget(bar(0, null));
    await tester.pumpWidget(bar(1, pace));
    await tester.pump();
    await tester.pump(pace.wait);
    expect(shown, lessThan(0.01));
    await tester.pump(pace.filling ~/ 2);
    expect(shown, closeTo(0.5, 0.03));
    await tester.pump(pace.filling ~/ 2 - const Duration(milliseconds: 40));
    expect(shown, inExclusiveRange(0.98, 1));
    await tester.pump(const Duration(milliseconds: 60));
    expect(shown, 1);
  });

  testWidgets('a macro bar says how full it is and slides there',
      (tester) async {
    final handle = tester.ensureSemantics();
    Widget bar(double value) => app(
          LivingBar(
            value: value,
            color: Colors.red,
            track: Colors.grey,
            breath: const AlwaysStoppedAnimation(0.3),
            from: 0,
            to: 1,
          ),
        );
    await tester.pumpWidget(bar(0.2));
    await tester.pumpWidget(bar(0.75));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.byType(LivingBar)),
      matchesSemantics(value: '75%'),
    );
    handle.dispose();
  });

  testWidgets('water never changes the size of what it stands behind',
      (tester) async {
    Widget water(double level) => app(
          still: true,
          Center(
            child: LiquidLevel(
              level: level,
              color: Colors.teal,
              borderRadius: BorderRadius.circular(12),
              child: const SizedBox(width: 120, height: 40),
            ),
          ),
        );
    for (final level in [0.0, 0.5, 1.0]) {
      await tester.pumpWidget(water(level));
      expect(tester.getSize(find.byType(LiquidLevel)), const Size(120, 40));
      expect(tester.takeException(), isNull);
    }
  });
}

EnergyPace? _pace(int from, int to) => (to - from).abs() >= 100
    ? null
    : EnergyPace((to - from) / 10, from: from / 10, to: to / 10);

class _Flow extends StatefulWidget {
  final int value;
  final void Function(int, int) onFilled;

  const _Flow({required this.value, required this.onFilled});

  @override
  State<_Flow> createState() => _FlowState();
}

class _FlowState extends State<_Flow> {
  final _source = GlobalKey();
  final _end = RingEnd();

  @override
  Widget build(BuildContext context) => Column(
        children: [
          SizedBox(key: _source, width: 20, height: 20),
          EnergyFlow<int>(
            value: widget.value,
            pace: _pace,
            source: _source,
            from: Colors.teal,
            radius: 80,
            strokeWidth: 16,
            end: _end,
            onFilled: widget.onFilled,
            builder: (context, shown, _) =>
                SizedBox.square(dimension: 180, child: Text('$shown')),
          ),
        ],
      );
}
