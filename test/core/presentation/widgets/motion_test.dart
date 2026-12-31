import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';

Widget _host(Widget child, {bool still = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(800, 600), disableAnimations: still),
        child: Scaffold(body: child),
      ),
    );

/// A reveal that shows how far it has played.
Widget _probe({RevealKey? once}) => Reveal(
      once: once,
      builder: (context, t) => AnimatedBuilder(
        animation: t,
        builder: (context, _) =>
            SizedBox(height: 50, child: Text(t.value.toStringAsFixed(2))),
      ),
    );

double _scaleOf(WidgetTester tester) => tester
    .widget<ScaleTransition>(find.descendant(
      of: find.byType(BounceOnIncrease),
      matching: find.byType(ScaleTransition),
    ))
    .scale
    .value;

class _KeptAlive extends StatefulWidget {
  final Widget child;

  const _KeptAlive({required this.child});

  @override
  State<_KeptAlive> createState() => _KeptAliveState();
}

class _KeptAliveState extends State<_KeptAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

void main() {
  group('Reveal', () {
    testWidgets('waits until its tab is opened', (tester) async {
      Widget app(int index) => _host(IndexedStack(
            index: index,
            children: [const Text('home'), _probe()],
          ));
      await tester.pumpWidget(app(0));
      await tester.pumpAndSettle();
      expect(find.text('0.00', skipOffstage: false), findsOneWidget);

      await tester.pumpWidget(app(1));
      await tester.pumpAndSettle();
      expect(find.text('1.00'), findsOneWidget);
    });

    testWidgets('waits until it is scrolled into view', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(_host(SingleChildScrollView(
        controller: scroll,
        child: Column(children: [const SizedBox(height: 1500), _probe()]),
      )));
      await tester.pumpAndSettle();
      expect(find.text('0.00'), findsOneWidget);

      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('1.00'), findsOneWidget);
    });

    testWidgets('plays once, and again after replay', (tester) async {
      const once = (group: 'motion-test', id: 'a');
      await tester.pumpWidget(_host(_probe(once: once)));
      expect(find.text('0.00'), findsOneWidget);
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(_probe(once: once)));
      expect(find.text('1.00'), findsOneWidget);

      Reveal.replay('motion-test');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(_probe(once: once)));
      expect(find.text('0.00'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('is there at once with animations off', (tester) async {
      await tester.pumpWidget(_host(_probe(), still: true));
      expect(find.text('1.00'), findsOneWidget);
    });
  });

  group('HoldUntilSeen', () {
    Widget held(int value) => HoldUntilSeen(
          value: value,
          builder: (_, shown) =>
              SizedBox(height: 200, child: Center(child: Text('at $shown'))),
        );
    // Past the time it has to be in view for.
    Future<void> wait(WidgetTester tester) async {
      await tester.pumpAndSettle();
      await tester.pump(HoldUntilSeen.settle);
      await tester.pumpAndSettle();
    }

    testWidgets('lets a value through at once while it is in view',
        (tester) async {
      await tester.pumpWidget(_host(held(1)));
      await wait(tester);
      await tester.pumpWidget(_host(held(2)));
      expect(find.text('at 2'), findsOneWidget);
    });

    testWidgets('does not hold back another scope', (tester) async {
      Widget page(int value, String day, {required bool open}) => _host(
            Visibility(
              visible: open,
              maintainState: true,
              maintainAnimation: true,
              child: HoldUntilSeen(
                value: value,
                scope: day,
                builder: (_, shown) => Text('at $shown'),
              ),
            ),
          );
      Finder at(int value) => find.text('at $value', skipOffstage: false);
      await tester.pumpWidget(page(1, 'mon', open: true));
      await wait(tester);
      await tester.pumpWidget(page(1, 'mon', open: false));
      await tester.pumpWidget(page(2, 'mon', open: false));
      await wait(tester);
      expect(at(1), findsOneWidget);
      await tester.pumpWidget(page(3, 'tue', open: false));
      expect(at(3), findsOneWidget);
    });

    testWidgets('waits until most of it is scrolled into view',
        (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      Widget page(int value) => _host(
            ListView(
              controller: scroll,
              children: [
                // Kept alive as the ring of the dashboard is.
                _KeptAlive(child: held(value)),
                const SizedBox(height: 3000),
              ],
            ),
          );
      Finder at(int value) => find.text('at $value', skipOffstage: false);
      await tester.pumpWidget(page(1));
      await wait(tester);

      for (final away in [120.0, 1500.0]) {
        await tester.pumpWidget(page(1));
        scroll.jumpTo(0);
        await wait(tester);
        scroll.jumpTo(away);
        await wait(tester);
        // Two things logged add up to one change.
        await tester.pumpWidget(page(2));
        await tester.pumpWidget(page(3));
        await wait(tester);
        expect(at(1), findsOneWidget, reason: 'scrolled by $away');
        scroll.jumpTo(40);
        await tester.pump();
        expect(at(1), findsOneWidget, reason: 'only just in view');
        await wait(tester);
        expect(at(3), findsOneWidget);
      }
    });

    testWidgets('waits while a page or a sheet lies over it', (tester) async {
      late StateSetter set;
      var value = 1;
      await tester.pumpWidget(_host(StatefulBuilder(builder: (_, setState) {
        set = setState;
        return held(value);
      })));
      await wait(tester);
      Finder at(int value) => find.text('at $value', skipOffstage: false);
      final context = tester.element(at(1));

      final open = <void Function()>[
        () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const Text('over')),
            ),
        () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => const Text('over'),
            ),
      ];
      for (final show in open) {
        final before = value;
        show();
        await wait(tester);
        set(() => value++);
        await wait(tester);
        expect(at(before), findsOneWidget);
        Navigator.of(context).pop();
        // Still on its way out.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(at(before), findsOneWidget);
        await wait(tester);
        expect(at(value), findsOneWidget);
      }
    });

    testWidgets('waits until its tab is opened', (tester) async {
      Widget app(int index, int value) => _host(IndexedStack(
            index: index,
            children: [held(value), const Text('other')],
          ));
      Finder at(int value) => find.text('at $value', skipOffstage: false);
      await tester.pumpWidget(app(0, 1));
      await wait(tester);
      await tester.pumpWidget(app(1, 1));
      await tester.pumpWidget(app(1, 2));
      await wait(tester);
      expect(at(1), findsOneWidget);
      await tester.pumpWidget(app(0, 2));
      await wait(tester);
      expect(at(2), findsOneWidget);
    });

    testWidgets('holds nothing back with animations off', (tester) async {
      Widget app(int value) => _host(
            IndexedStack(index: 1, children: [held(value), const Text('b')]),
            still: true,
          );
      await tester.pumpWidget(app(1));
      await tester.pumpWidget(app(2));
      expect(find.text('at 2', skipOffstage: false), findsOneWidget);
    });
  });

  testWidgets('a pressed card gives, still taps, and lets go on a drag',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(Center(
      child: PressScale(
        child: GestureDetector(
          onTap: () => taps++,
          child: const SizedBox.square(dimension: 100, child: Text('card')),
        ),
      ),
    )));
    double scale() =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;

    var finger = await tester.startGesture(tester.getCenter(find.text('card')));
    await tester.pump();
    expect(scale(), lessThan(1));
    await finger.up();
    await tester.pumpAndSettle();
    expect(scale(), 1);
    expect(taps, 1);

    finger = await tester.startGesture(tester.getCenter(find.text('card')));
    await finger.moveBy(const Offset(0, 30));
    await tester.pumpAndSettle();
    expect(scale(), 1);
    await finger.up();
  });

  testWidgets('bounces when the value goes up, not when it goes down',
      (tester) async {
    Widget drop(int ml) =>
        _host(BounceOnIncrease(value: ml, child: const Text('drop')));
    await tester.pumpWidget(drop(250));
    await tester.pumpWidget(drop(500));
    await tester.pump(const Duration(milliseconds: 120));
    expect(_scaleOf(tester), greaterThan(1));
    await tester.pumpAndSettle();
    expect(_scaleOf(tester), 1);

    await tester.pumpWidget(drop(250));
    await tester.pump(const Duration(milliseconds: 120));
    expect(_scaleOf(tester), 1);
  });
}
