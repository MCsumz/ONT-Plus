import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/glass_nav_bar.dart';

const _labels = ['Home', 'Diary', 'Trends', 'You'];

/// The bar as wide as the test's 800 px; each tab gets 184, the gap 64.
Future<List<int>> _pump(
  WidgetTester tester, {
  bool still = false,
  TextDirection direction = TextDirection.ltr,
}) async {
  final picked = <int>[];
  var selected = 0;
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Directionality(
          textDirection: direction,
          child: Scaffold(
            bottomNavigationBar: SizedBox(
              height: 78,
              child: StatefulBuilder(
                builder: (context, setState) => GlassNavBar(
                  selectedIndex: selected,
                  onSelected: (i) => setState(() {
                    picked.add(i);
                    selected = i;
                  }),
                  items: [
                    for (final label in _labels)
                      GlassNavItem(
                        id: 'nav-$label',
                        icon: Icons.circle_outlined,
                        selectedIcon: Icons.circle,
                        label: label,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  ));
  return picked;
}

/// The middle of the lens on screen.
double _lens(WidgetTester tester) =>
    tester.getCenter(find.byType(ClipRRect)).dx;

/// The label of a tab, not its picture in the lens.
Finder _tab(String label) => find.descendant(
      of: find.byType(InkWell),
      matching: find.text(label),
    );

void main() {
  testWidgets('the lens glides to a tapped tab', (tester) async {
    final picked = await _pump(tester);
    expect(_lens(tester), 92);
    await tester.tap(_tab('Trends'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(_lens(tester), inExclusiveRange(92, 524));
    await tester.pumpAndSettle();
    expect(_lens(tester), moreOrLessEquals(524, epsilon: 0.5));
    expect(picked, [2]);
  });

  testWidgets('sliding it opens the tab it is let go over, once',
      (tester) async {
    final picked = await _pump(tester);
    final finger = await tester.startGesture(tester.getCenter(_tab('Home')));
    await finger.moveBy(const Offset(30, 0));
    await finger.moveTo(tester.getCenter(_tab('Diary')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(_lens(tester), moreOrLessEquals(276, epsilon: 0.5));
    // On past it: nothing opens on the way.
    await finger.moveTo(tester.getCenter(_tab('You')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(picked, isEmpty);
    await finger.up();
    await tester.pumpAndSettle();
    expect(picked, [3]);
    expect(_lens(tester), moreOrLessEquals(708, epsilon: 0.5));
  });

  testWidgets('let go where it was, it springs back and opens nothing',
      (tester) async {
    final picked = await _pump(tester);
    await tester.timedDragFrom(
      tester.getCenter(_tab('Home')),
      const Offset(60, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
    expect(_lens(tester), moreOrLessEquals(92, epsilon: 0.5));
  });

  testWidgets('follows the tabs in a right-to-left script', (tester) async {
    final picked = await _pump(tester, direction: TextDirection.rtl);
    expect(_lens(tester), 708);
    final finger = await tester.startGesture(tester.getCenter(_tab('Home')));
    await finger.moveBy(const Offset(-30, 0));
    await finger.moveTo(tester.getCenter(_tab('You')));
    await finger.up();
    await tester.pumpAndSettle();
    expect(picked, [3]);
    expect(_lens(tester), moreOrLessEquals(92, epsilon: 0.5));
  });

  testWidgets('jumps with animations off, and can still be slid',
      (tester) async {
    final picked = await _pump(tester, still: true);
    await tester.tap(_tab('You'));
    await tester.pump();
    expect(_lens(tester), moreOrLessEquals(708, epsilon: 0.5));
    await tester.dragFrom(
      tester.getCenter(_tab('You')),
      const Offset(-600, 0),
    );
    await tester.pump();
    expect(picked, [3, 0]);
    expect(_lens(tester), moreOrLessEquals(92, epsilon: 0.5));
  });

  testWidgets('its picture in the lens is not read out twice', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    expect(find.bySemanticsLabel('Diary'), findsOneWidget);
    handle.dispose();
  });
}
