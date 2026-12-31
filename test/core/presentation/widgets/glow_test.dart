import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';
import 'package:opennutritracker/core/presentation/widgets/sliding_tabs.dart';

Widget _hole(BuildContext _, double _) =>
    const SizedBox.square(dimension: 180);

Widget _wideHole(BuildContext _, double _) =>
    const SizedBox.square(dimension: 240);

Widget _fullRing(BuildContext _, double shown) => SizedBox.square(
      dimension: 180,
      child: CircularProgressIndicator(
        value: shown,
        color: Colors.green,
        strokeWidth: 16,
        strokeAlign: BorderSide.strokeAlignInside,
      ),
    );

/// How far the ring of [_ring] is filled right now.
double _shown(WidgetTester tester) => double.parse(
      tester
          .widget<Text>(find.textContaining('at '))
          .data!
          .substring('at '.length),
    );

/// How far out the ripples of [_ring] are.
List<double> _ripples(WidgetTester tester) {
  final circles = <double>[];
  for (final element in find.byType(CustomPaint).evaluate()) {
    final painter = (element.widget as CustomPaint).painter;
    if (painter.runtimeType.toString() != '_GlowPainter') continue;
    painter!.paint(_Circles(circles), const Size.square(180));
  }
  // Beyond the ring itself.
  return [for (final radius in circles) if (radius > 90) radius];
}

class _Circles extends Fake implements Canvas {
  final List<double> radii;

  _Circles(this.radii);

  @override
  void drawCircle(Offset centre, double radius, Paint paint) =>
      radii.add(radius);

  @override
  void drawArc(Rect rect, double start, double sweep, bool wedge, Paint p) {}
}

Widget _bare() => const Center(
      child: GlowRing(
        percent: 0.5,
        color: Colors.green,
        track: Colors.grey,
        radius: 82,
        strokeWidth: 16,
        rippleValue: 0,
        builder: _hole,
      ),
    );

Widget _ring({
  double percent = 0.5,
  num value = 0,
  Object? scope,
  bool still = false,
}) =>
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: Center(
            child: GlowRing(
              percent: percent,
              color: Colors.green,
              track: Colors.grey,
              radius: 82,
              strokeWidth: 16,
              rippleValue: value,
              rippleScope: scope,
              builder: (_, shown) => SizedBox.square(
                dimension: 180,
                child: FittedBox(
                  child: Column(
                    children: [
                      const Text('1200'),
                      Text('at ${shown.toStringAsFixed(3)}'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('its figure can be read and tapped from the first frame',
      (tester) async {
    await tester.pumpWidget(_ring());
    expect(find.text('1200').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('1200').hitTestable(), findsOneWidget);
  });

  testWidgets('stands by without a pause, only while its tab is open', (
    tester,
  ) async {
    Widget tab(int open) => MaterialApp(
      home: SlidingTabs(index: open, children: [_bare(), const Text('other')]),
    );
    double breath() {
      for (final element in find.byType(CustomPaint).evaluate()) {
        final painter = (element.widget as CustomPaint).painter;
        if (painter.runtimeType.toString() == '_GlowPainter') {
          // ignore: avoid_dynamic_calls
          return (painter as dynamic).breath.value as double;
        }
      }
      return -1;
    }

    await tester.pumpWidget(tab(0));
    await tester.pumpAndSettle();
    // From here on it breathes on and on.
    var last = breath();
    for (var i = 0; i < 500; i++) {
      await tester.pump(const Duration(milliseconds: 17));
      expect(breath(), isNot(last));
      last = breath();
    }

    await tester.pumpWidget(tab(1));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isFalse);
    }
    await tester.pumpWidget(tab(0));
    await tester.pumpAndSettle();
    last = breath();
    await tester.pump(const Duration(milliseconds: 17));
    expect(breath(), isNot(last));
  });

  testWidgets('slides on from where it is, without starting over',
      (tester) async {
    await tester.pumpWidget(_ring(percent: 0.8));
    await tester.pumpAndSettle();
    expect(_shown(tester), 0.8);

    // One day after the other, faster than the slide.
    await tester.pumpWidget(_ring(percent: 0.2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final between = _shown(tester);
    expect(between, inExclusiveRange(0.2, 0.8));
    await tester.pumpWidget(_ring(percent: 0.9));
    await tester.pump();
    expect(_shown(tester), closeTo(between, 0.01));
    await tester.pumpAndSettle();
    expect(_shown(tester), 0.9);
  });

  testWidgets('tells where it ends, also on its way there', (tester) async {
    final end = RingEnd();
    Widget ring(double percent) => MaterialApp(
          home: Center(
            child: GlowRing(
              percent: percent,
              color: Colors.green,
              track: Colors.grey,
              radius: 82,
              strokeWidth: 16,
              rippleValue: 0,
              end: end,
              slide: const Duration(seconds: 1),
              slideCurve: Curves.linear,
              builder: _hole,
            ),
          ),
        );
    await tester.pumpWidget(ring(0.2));
    expect(end.turns, 0.2);
    await tester.pumpWidget(ring(0.6));
    await tester.pump(const Duration(milliseconds: 500));
    expect(end.turns, closeTo(0.4, 0.01));
    await tester.pump(const Duration(milliseconds: 500));
    expect(end.turns, closeTo(0.6, 0.001));
  });

  testWidgets('ripples when something is logged, not on another day',
      (tester) async {
    await tester.pumpWidget(_ring(value: 500, scope: 1));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_ring(value: 900, scope: 1));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();

    // Another day with more on it.
    await tester.pumpWidget(_ring(value: 1500, scope: 2));
    await tester.pump();
    expect(_ripples(tester), isEmpty);
  });

  testWidgets('ripples run back into it when something is removed',
      (tester) async {
    await tester.pumpWidget(_ring(value: 900, scope: 1));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_ring(value: 500, scope: 1));
    await tester.pump(const Duration(milliseconds: 300));
    final before = _ripples(tester).first;
    await tester.pump(const Duration(milliseconds: 300));
    expect(_ripples(tester).first, lessThan(before));
    await tester.pumpWidget(_ring(value: 900, scope: 1));
    await tester.pump(const Duration(milliseconds: 100));
    final out = _ripples(tester).first;
    await tester.pump(const Duration(milliseconds: 300));
    expect(_ripples(tester).first, greaterThan(out));
  });

  testWidgets('its breath goes on from one to the next without a stop',
      (tester) async {
    late Animation<double> breath;
    await tester.pumpWidget(
      MaterialApp(
        home: Breathing(
          builder: (_, value) {
            breath = value;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    var last = breath.value;
    for (var i = 0; i < 700; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final step = (breath.value - last) % 1;
      expect(step * 3400, closeTo(16, 16.5), reason: 'frame $i');
      last = breath.value;
    }
  });

  testWidgets('draws an empty and a full ring', (tester) async {
    for (final percent in [0.0, 1.0]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_ring(percent: percent));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(tester.takeException(), isNull);
    }
  });

  test('is whole from where its round ends meet', () {
    double closed(double percent) =>
        GlowRing.closed(percent, radius: 82, strokeWidth: 16);
    expect(closed(0), 0);
    expect(closed(0.96), 0.96);
    expect(closed(1770 / 1800), 1);
    expect(closed(1), 1);
  });

  // It had a light at its end once, which kept a full ring from looking
  // like one circle.
  for (final shader in [false, true]) {
    testWidgets('a full ring has no mark at its end, shader: $shader',
        (tester) async {
      Object? error;
      if (shader) {
        await tester.runAsync(
          () => RingShader.load(onError: (e) => error = e),
        );
        expect(error, isNull);
        expect(RingShader.program.value, isNotNull);
        addTearDown(() => RingShader.program.value = null);
      }
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: const ColoredBox(
                color: Colors.white,
                child: GlowRing(
                  percent: 1,
                  color: Colors.green,
                  track: Colors.grey,
                  radius: 82,
                  strokeWidth: 16,
                  rippleValue: 0,
                  builder: _fullRing,
                ),
              ),
            ),
          ),
        ),
      );
      // Drawn, and resting between two breaths.
      await tester.pumpAndSettle();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage();
        return image.toByteData();
      });
      // Across the top, where the ring starts and ends.
      final reds = [
        for (var x = 78; x <= 102; x++) pixels!.getUint8((8 * 180 + x) * 4),
      ]..sort();
      expect(reds.last - reds.first, lessThan(24));
    });
  }

  // Made of noise once, whose cells looked like separate pieces.
  testWidgets('its glow is in one piece all the way round', (tester) async {
    await tester.runAsync(RingShader.load);
    addTearDown(() => RingShader.program.value = null);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: const ColoredBox(
              color: Colors.white,
              child: GlowRing(
                percent: 1,
                color: Colors.green,
                track: Colors.grey,
                radius: 82,
                strokeWidth: 16,
                rippleValue: 0,
                builder: _wideHole,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The next breath, at its height.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 1700));
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final pixels = (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      return image.toByteData();
    }))!;
    double red(int x, int y) => pixels.getUint8((y * 480 + x) * 4).toDouble();
    // Beside the ring, between the pixels.
    final around = [
      for (var i = 0; i < 120; i++)
        () {
          final angle = 2 * math.pi * i / 120;
          final x = 239.5 + 194 * math.sin(angle);
          final y = 239.5 - 194 * math.cos(angle);
          final (left, top) = (x.floor(), y.floor());
          final (u, v) = (x - left, y - top);
          return (red(left, top) * (1 - u) + red(left + 1, top) * u) * (1 - v) +
              (red(left, top + 1) * (1 - u) + red(left + 1, top + 1) * u) * v;
        }(),
    ];
    final brightest = around.indexOf(around.reduce(math.max));
    expect(around.reduce(math.max), lessThan(240), reason: 'it glows');
    // From its faintest place it only gets stronger, then only fainter.
    var turns = 0;
    var rising = false;
    var last = around[brightest];
    for (var i = 1; i <= 120; i++) {
      final value = around[(brightest + i) % 120];
      if ((value - last).abs() < 4) continue;
      if ((value > last) != rising) turns++;
      rising = value > last;
      last = value;
    }
    expect(turns, lessThanOrEqualTo(1));
  });

  // The empty part cut off what reached past the ends.
  testWidgets('its glow ends where the ring does', (tester) async {
    await tester.runAsync(RingShader.load);
    addTearDown(() => RingShader.program.value = null);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: const ColoredBox(
              color: Colors.white,
              child: GlowRing(
                percent: 0.5,
                color: Colors.green,
                track: Colors.grey,
                radius: 82,
                strokeWidth: 16,
                rippleValue: 0,
                builder: _wideHole,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 1700));
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final pixels = (await tester.runAsync(() async {
      final image = await boundary.toImage();
      return image.toByteData();
    }))!;
    // Just outside the ring, [turn] of the way round from the top.
    int red(double turn) {
      final x = (120 + 94 * math.sin(2 * math.pi * turn)).floor();
      final y = (120 - 94 * math.cos(2 * math.pi * turn)).floor();
      return pixels.getUint8((y * 240 + x) * 4);
    }

    expect(red(0.25), lessThan(200), reason: 'beside the ring');
    for (final past in [-0.03, 0.53, 0.75]) {
      expect(red(past), greaterThan(250), reason: 'at $past');
    }
  });

  testWidgets('stays still with animations off, even standing by',
      (tester) async {
    await tester.pumpWidget(_ring(still: true));
    await tester.pumpWidget(_ring(still: true, value: 5));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('stays still with reduce motion on an iPhone', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    await tester.pumpWidget(_ring());
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a burst ends with its child in place', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(
        child: SuccessBurst(
          colors: [Colors.green, Colors.blue],
          child: SizedBox.square(dimension: 100, child: Text('done')),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('done').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
