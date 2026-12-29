import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';

Widget _ring({
  double percent = 0.5,
  num value = 0,
  Object? scope,
  bool breathing = false,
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
              breathing: breathing,
              child: const SizedBox.square(
                dimension: 180,
                child: Center(child: Text('1200')),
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

  testWidgets('ripples when something is logged, not on another day',
      (tester) async {
    await tester.pumpWidget(_ring(value: 500, scope: 1));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_ring(value: 900, scope: 1));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();

    // Another day with more on it, and an entry removed.
    await tester.pumpWidget(_ring(value: 1500, scope: 2));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpWidget(_ring(value: 700, scope: 2));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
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

  testWidgets('stays still with animations off, even a running fast',
      (tester) async {
    await tester.pumpWidget(_ring(breathing: true, still: true));
    await tester.pumpWidget(_ring(breathing: true, still: true, value: 5));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('stays still with reduce motion on an iPhone', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    await tester.pumpWidget(_ring(breathing: true));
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
