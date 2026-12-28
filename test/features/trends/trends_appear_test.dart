import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/trends/presentation/widgets/trends_cards.dart';

class _CardA extends StatelessWidget {
  const _CardA();
  @override
  Widget build(BuildContext context) => const Text('A');
}

class _CardB extends StatelessWidget {
  const _CardB();
  @override
  Widget build(BuildContext context) => const Text('B');
}

class _CardC extends StatelessWidget {
  const _CardC();
  @override
  Widget build(BuildContext context) => const Text('C');
}

Widget _host(Widget child, {bool still = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Scaffold(body: child),
      ),
    );

/// The card's own fade, inside its [TrendsAppear] (the route has fades of
/// its own further up).
Finder _fadeOf(String text) => find.descendant(
      of: find.ancestor(of: find.text(text), matching: find.byType(TrendsAppear)),
      matching: find.byType(FadeTransition),
    );

double _opacityOf(WidgetTester tester, String text) {
  final fade = _fadeOf(text);
  if (fade.evaluate().isEmpty) return 1;
  return tester.widget<FadeTransition>(fade.first).opacity.value;
}

void main() {
  testWidgets('a card eases in the first time, and is shown at once after',
      (tester) async {
    await tester.pumpWidget(_host(
      Column(children: TrendsAppear.wrapAll(const [_CardA(), SizedBox(), _CardB()])),
    ));
    expect(_opacityOf(tester, 'A'), lessThan(0.1));
    // Starts once the frame shows it is in view.
    await tester.pump();
    // The second card starts a little after the first.
    await tester.pump(const Duration(milliseconds: 160));
    expect(_opacityOf(tester, 'A'), greaterThan(_opacityOf(tester, 'B')));
    await tester.pumpAndSettle();
    expect(_opacityOf(tester, 'A'), 1);
    expect(_opacityOf(tester, 'B'), 1);
    // The spacer is left alone.
    expect(find.byType(TrendsAppear), findsNWidgets(2));

    // Shown again (another range, scrolled back): no second fade.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_host(
      Column(children: TrendsAppear.wrapAll(const [_CardA()])),
    ));
    expect(_opacityOf(tester, 'A'), 1);
  });

  testWidgets('with animations turned off on the phone, nothing moves',
      (tester) async {
    await tester.pumpWidget(_host(
      Column(children: TrendsAppear.wrapAll(const [_CardC()])),
      still: true,
    ));
    expect(_opacityOf(tester, 'C'), 1);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
