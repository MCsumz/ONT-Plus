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
    final arrivals = <(int, int)>[];
    setUp(arrivals.clear);

    Widget flow(int value, {bool still = false}) {
      return app(
        still: still,
        _Flow(value: value, onArrived: (a, b) => arrivals.add((a, b))),
      );
    }

    testWidgets('the ring learns of new food as the first drops arrive',
        (tester) async {
      await tester.pumpWidget(flow(1));
      await tester.pumpWidget(flow(5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1'), findsOneWidget);
      expect(arrivals, isEmpty);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('5'), findsOneWidget);
      expect(arrivals, [(1, 5)]);
      await tester.pumpAndSettle();
      expect(arrivals, hasLength(1));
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
        (ended - arrived - EnergyFlow.filling).inMilliseconds.abs(),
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
      expect(arrivals, isEmpty);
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
      expect(arrivals, isEmpty);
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

class _Flow extends StatefulWidget {
  final int value;
  final void Function(int, int) onArrived;

  const _Flow({required this.value, required this.onArrived});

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
            flow: (from, to) => to.compareTo(from),
            source: _source,
            from: Colors.teal,
            to: Colors.green,
            radius: 80,
            strokeWidth: 16,
            end: _end,
            onArrived: widget.onArrived,
            builder: (context, shown, _) =>
                SizedBox.square(dimension: 180, child: Text('$shown')),
          ),
        ],
      );
}
