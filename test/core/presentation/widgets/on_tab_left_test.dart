import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/sliding_tabs.dart';

void main() {
  var left = 0;
  Widget tabs(int open, {bool still = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: SlidingTabs(
        index: open,
        children: [
          OnTabLeft(onLeft: () => left++, child: const Text('home')),
          const Text('diary'),
          const Text('trends'),
        ],
      ),
    ),
  );
  setUp(() => left = 0);

  testWidgets('tells once the page has slid out, each time', (tester) async {
    await tester.pumpWidget(tabs(0));
    await tester.pumpWidget(tabs(1));
    await tester.pump(const Duration(milliseconds: 150));
    expect(left, 0, reason: 'still in view');
    await tester.pumpAndSettle();
    expect(left, 1);

    await tester.pumpWidget(tabs(2));
    await tester.pumpAndSettle();
    expect(left, 1);
    await tester.pumpWidget(tabs(0));
    await tester.pumpAndSettle();
    expect(left, 1);
    await tester.pumpWidget(tabs(2));
    await tester.pumpAndSettle();
    expect(left, 2);
  });

  testWidgets('not when it starts on another tab', (tester) async {
    await tester.pumpWidget(tabs(1));
    await tester.pumpAndSettle();
    expect(left, 0);
  });

  testWidgets('also with animations off', (tester) async {
    await tester.pumpWidget(tabs(0, still: true));
    await tester.pumpWidget(tabs(1, still: true));
    await tester.pumpAndSettle();
    expect(left, 1);
  });

  testWidgets('not for a page on top of it', (tester) async {
    await tester.pumpWidget(tabs(0));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('x'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('x'), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(left, 0);
  });
}
