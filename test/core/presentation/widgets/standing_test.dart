import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/standing.dart';

/// Counts the pictures of one second on a phone with [hz].
Future<int> _pictures(
  WidgetTester tester,
  int hz,
  double Function() now,
) async {
  final frame = Duration(microseconds: 1000000 ~/ hz);
  await tester.pump(frame);
  var last = now(), count = 0;
  for (var i = 0; i < hz; i++) {
    await tester.pump(frame);
    if (now() != last) count++;
    last = now();
  }
  return count;
}

void main() {
  late Animation<double> breath;
  Widget page({double above = 0, bool still = false, ScrollController? c}) =>
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(800, 600),
            disableAnimations: still,
          ),
          child: ListView(
            controller: c,
            children: [
              SizedBox(height: above),
              Breathing(
                builder: (_, b) {
                  breath = b;
                  return const SizedBox(height: 50);
                },
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      );

  testWidgets('draws no more than 60 pictures a second', (tester) async {
    await tester.pumpWidget(page());
    expect(await _pictures(tester, 60, () => breath.value), 60);
    expect(
      await _pictures(tester, 120, () => breath.value),
      inInclusiveRange(55, 62),
    );
  });

  testWidgets('stands still out of view and goes on in view', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(page(above: 700, c: scroll));
    expect(await _pictures(tester, 60, () => breath.value), 0);
    scroll.jumpTo(300);
    await tester.pump();
    // It looks again every 400 ms.
    await tester.pump(const Duration(milliseconds: 400));
    expect(await _pictures(tester, 60, () => breath.value), greaterThan(50));

    final before = breath.value;
    scroll.jumpTo(850);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    scroll.jumpTo(300);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // On from where it was, not from where it would be by now.
    expect((breath.value - before).abs(), lessThan(.06));
  });

  testWidgets('stays at 0 with animations off', (tester) async {
    await tester.pumpWidget(page(still: true));
    expect(await _pictures(tester, 60, () => breath.value), 0);
    expect(breath.value, 0);
    await tester.pumpAndSettle();
  });
}
