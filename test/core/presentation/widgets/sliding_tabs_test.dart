import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/sliding_tabs.dart';

class _Counter extends StatefulWidget {
  final String name;
  const _Counter(this.name);
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  var _taps = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _taps++),
        child: SizedBox.expand(child: Text('${widget.name}$_taps')),
      );
}

Widget _host(int index, {bool still = false}) => MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: SlidingTabs(
            index: index,
            children: const [_Counter('a'), _Counter('b'), _Counter('c')],
          ),
        ),
      ),
    );

double _x(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dx;

void main() {
  testWidgets('a later tab comes from the right, an earlier from the left',
      (tester) async {
    await tester.pumpWidget(_host(0));
    expect(find.text('a0'), findsOneWidget);
    expect(find.text('b0'), findsNothing);

    await tester.pumpWidget(_host(2));
    // Past the page in between, calmly.
    await tester.pump(const Duration(milliseconds: 255));
    expect(_x(tester, 'b0'), inExclusiveRange(-200, 200));
    await tester.pump(const Duration(milliseconds: 150));
    expect(_x(tester, 'c0'), greaterThan(0));
    expect(_x(tester, 'b0'), lessThan(0));
    await tester.pumpAndSettle();
    expect(_x(tester, 'c0'), 0);
    expect(find.text('a0'), findsNothing);

    await tester.pumpWidget(_host(1));
    await tester.pump(const Duration(milliseconds: 170));
    expect(_x(tester, 'b0'), lessThan(0));
    expect(_x(tester, 'c0'), greaterThan(0));
    await tester.pumpAndSettle();
  });

  testWidgets('pages keep their state, and only the open one takes taps',
      (tester) async {
    await tester.pumpWidget(_host(0));
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(find.text('a1'), findsOneWidget);

    await tester.pumpWidget(_host(1));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(400, 300));
    await tester.pump();
    expect(find.text('b1'), findsOneWidget);

    await tester.pumpWidget(_host(0));
    await tester.pumpAndSettle();
    expect(find.text('a1'), findsOneWidget);
  });

  testWidgets('switching again mid-slide ends on the last tab', (tester) async {
    await tester.pumpWidget(_host(0));
    await tester.pumpWidget(_host(1));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(_host(2));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(_host(0));
    await tester.pumpAndSettle();
    expect(_x(tester, 'a0'), 0);
    expect(find.text('b0'), findsNothing);
    expect(find.text('c0'), findsNothing);
  });

  testWidgets('the further, the longer, but never long', (tester) async {
    Future<int> time(int to) async {
      await tester.pumpWidget(_host(to));
      var ms = 0;
      while (tester.hasRunningAnimations) {
        await tester.pump(const Duration(milliseconds: 10));
        ms += 10;
      }
      return ms;
    }

    await tester.pumpWidget(_host(0));
    final one = await time(1);
    await tester.pumpWidget(_host(0));
    await tester.pumpAndSettle();
    final two = await time(2);
    expect(one, inInclusiveRange(330, 360));
    expect(two, inInclusiveRange(500, 530));
  });

  testWidgets('switches at once with animations off', (tester) async {
    await tester.pumpWidget(_host(0, still: true));
    await tester.pumpWidget(_host(1, still: true));
    expect(_x(tester, 'b0'), 0);
    expect(find.text('a0'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('an entrance plays again each time its tab opens, not before',
      (tester) async {
    final shown = <double>[];
    Widget host(int index, {double value = 0}) => MaterialApp(
          home: SlidingTabs(
            index: index,
            children: [
              Reveal(
                replays: true,
                awaitScroll: false,
                duration: const Duration(milliseconds: 400),
                builder: (context, t) => AnimatedBuilder(
                  animation: t,
                  builder: (context, _) {
                    shown.add(t.value);
                    return Text('ring $value');
                  },
                ),
              ),
              const Text('diary'),
            ],
          ),
        );
    double now() => shown.last;

    await tester.pumpWidget(host(0));
    await tester.pumpAndSettle();
    expect(now(), 1);

    // A new value while the tab stays open: no replay.
    await tester.pumpWidget(host(0, value: 5));
    await tester.pump(const Duration(milliseconds: 100));
    expect(now(), 1);

    await tester.pumpWidget(host(1));
    await tester.pumpAndSettle();
    await tester.pumpWidget(host(0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(now(), lessThan(0.9));
    await tester.pumpAndSettle();
    expect(now(), 1);
  });
}
