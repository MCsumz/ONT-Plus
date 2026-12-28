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

  testWidgets('a new row opens; the others are simply there', (tester) async {
    Widget row(bool animate) => _host(Column(children: [
          RowEntrance(animate: animate, child: const SizedBox(height: 80)),
        ]));
    await tester.pumpWidget(row(false));
    expect(tester.getSize(find.byType(RowEntrance)).height, 80);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(row(true));
    expect(tester.getSize(find.byType(RowEntrance)).height, 0);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(RowEntrance)).height, 80);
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

  testWidgets('a day slides in from its side once its content is there',
      (tester) async {
    Widget day(int d, String content) => _host(DaySlide(
          day: DateTime(2026, 12, d),
          content: content,
          child: Text(content),
        ));
    double x() => tester.getTopLeft(find.byType(Text)).dx;

    await tester.pumpWidget(day(10, 'ten'));
    expect(x(), 0);
    // Picked, not loaded yet: still the old day's content, so no slide.
    await tester.pumpWidget(day(11, 'ten'));
    expect(x(), 0);
    await tester.pumpWidget(day(11, 'eleven'));
    expect(x(), greaterThan(0));
    await tester.pumpAndSettle();
    expect(x(), 0);
    // The same day loaded again.
    await tester.pumpWidget(day(11, 'eleven, edited'));
    expect(x(), 0);
    // An earlier day comes from the left.
    await tester.pumpWidget(day(9, 'nine'));
    expect(x(), lessThan(0));
    await tester.pumpAndSettle();
  });
}
