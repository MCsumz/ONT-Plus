import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/glass_nav_bar.dart';
import 'package:opennutritracker/core/presentation/widgets/liquid_glass.dart';
import 'package:opennutritracker/core/presentation/widgets/sliding_tabs.dart';

const _labels = ['Home', 'Diary', 'Trends', 'You'];

/// The bar on an 800 px wide screen: 520 px in its middle, so each tab gets
/// 112 px and the button 64.
Future<List<int>> _pump(
  WidgetTester tester, {
  bool still = false,
  TextDirection direction = TextDirection.ltr,
  TargetPlatform platform = TargetPlatform.android,
  VoidCallback? onAdd,
  ValueChanged<int>? onReselected,
}) async {
  final picked = <int>[];
  var selected = 0;
  final drag = TabDrag();
  addTearDown(drag.dispose);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(platform: platform),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Directionality(
          textDirection: direction,
          child: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              extendBody: true,
              body: SlidingTabs(
                index: selected,
                drag: drag,
                children: [
                  for (final label in _labels)
                    SizedBox.expand(key: ValueKey('page-$label')),
                ],
              ),
              bottomNavigationBar: GlassNavBar(
                selectedIndex: selected,
                drag: drag,
                onSelected: (i) => setState(() {
                  picked.add(i);
                  selected = i;
                }),
                onReselected: onReselected,
                button: IconButton(
                  onPressed: onAdd ?? () {},
                  icon: const Icon(Icons.add),
                ),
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
  ));
  return picked;
}

/// The lens on screen: what the inner of the two clips lets through.
Rect _lens(WidgetTester tester) {
  final clip = find
      .descendant(of: find.byType(GlassNavBar), matching: find.byType(ClipPath))
      .last;
  final box = tester.renderObject<RenderBox>(clip);
  return tester
      .widget<ClipPath>(clip)
      .clipper!
      .getClip(box.size)
      .getBounds()
      .shift(box.localToGlobal(Offset.zero));
}

double _page(WidgetTester tester, String label) =>
    tester.getTopLeft(find.byKey(ValueKey('page-$label'))).dx;

/// A tab itself, not its picture in the lens.
Finder _tab(String label) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.identifier == 'nav-$label',
    );

Matcher _near(double x) => moreOrLessEquals(x, epsilon: 0.5);

void main() {
  testWidgets('the lens lies over the open tab and flows to a tapped one',
      (tester) async {
    final picked = await _pump(tester);
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('Home')).dx));
    final width = _lens(tester).width;

    await tester.tap(_tab('Diary'));
    await tester.pump();
    var widest = 0.0;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (_lens(tester).width > widest) widest = _lens(tester).width;
    }
    // Stretched like a drop on the way, a little even to the next tab.
    expect(widest, greaterThan(width * 1.15));
    await tester.pumpAndSettle();
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('Diary')).dx));
    expect(_lens(tester).width, _near(width));

    // Further, it keeps to the pages passing by.
    await tester.tap(_tab('You'));
    await tester.pump();
    // Halfway through the 510 ms over two pages.
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final lensAt = (_lens(tester).center.dx - tester.getCenter(_tab('Diary')).dx) /
        (tester.getCenter(_tab('You')).dx - tester.getCenter(_tab('Diary')).dx);
    final pagesAt = -_page(tester, 'Trends') / 800;
    expect(lensAt, inExclusiveRange(0.2, 0.8));
    expect(pagesAt, inExclusiveRange(-0.25, 0.25));
    await tester.pumpAndSettle();
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('You')).dx));
    expect(picked, [1, 3]);
    expect(_page(tester, 'You'), 0);
  });

  testWidgets('the pages follow the lens, and one opens on letting go',
      (tester) async {
    final picked = await _pump(tester);
    final finger = await tester.startGesture(tester.getCenter(_tab('Home')));
    await finger.moveBy(const Offset(30, 0));
    final middle = Offset.lerp(
      tester.getCenter(_tab('Home')),
      tester.getCenter(_tab('Diary')),
      0.5,
    )!;
    for (var i = 0; i < 30; i++) {
      await finger.moveTo(middle + Offset(i.isEven ? 0.5 : -0.5, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    // Half of each page.
    expect(_page(tester, 'Home'), moreOrLessEquals(-400, epsilon: 25));
    expect(_page(tester, 'Diary'), moreOrLessEquals(400, epsilon: 25));

    // On past it: nothing opens on the way.
    for (var i = 0; i < 30; i++) {
      await finger.moveTo(
        tester.getCenter(_tab('You')) + Offset(i.isEven ? 0.5 : -0.5, 0),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(picked, isEmpty);
    expect(_lens(tester).center.dx, moreOrLessEquals(
        tester.getCenter(_tab('You')).dx, epsilon: 3));
    await finger.up();
    await tester.pumpAndSettle();
    expect(picked, [3]);
    expect(_page(tester, 'You'), 0);
    expect(find.byKey(const ValueKey('page-Home')), findsNothing);
  });

  testWidgets('a tab further off brings the pages between along, in order',
      (tester) async {
    final picked = await _pump(tester);
    await tester.tap(_tab('You'));
    final seen = <String>{};
    final places = <double>[];
    for (var frame = 0; frame < 90; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      for (final (i, label) in _labels.indexed) {
        if (find.byKey(ValueKey('page-$label')).evaluate().isEmpty) continue;
        final x = _page(tester, label);
        if (x.abs() >= 800) continue;
        seen.add(label);
        // Where the pages are, in pages: never back again on the way.
        if (x <= 0) places.add(i - x / 800);
      }
    }
    expect(seen, ['Home', 'Diary', 'Trends', 'You']);
    for (var i = 1; i < places.length; i++) {
      expect(places[i], greaterThanOrEqualTo(places[i - 1] - 0.05));
    }
    await tester.pumpAndSettle();
    expect(picked, [3]);
    expect(_page(tester, 'You'), 0);
    expect(find.byKey(const ValueKey('page-Trends')), findsNothing);

    // And back, over the same pages.
    seen.clear();
    await tester.tap(_tab('Diary'));
    for (var frame = 0; frame < 90; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      for (final label in _labels) {
        if (find.byKey(ValueKey('page-$label')).evaluate().isNotEmpty &&
            _page(tester, label).abs() < 800) {
          seen.add(label);
        }
      }
    }
    expect(seen, containsAll(['You', 'Trends', 'Diary']));
    expect(seen, isNot(contains('Home')));
    await tester.pumpAndSettle();
    expect(_page(tester, 'Diary'), 0);
  });

  // Sent off to the tab first and called back to the pages a frame later, it
  // leapt ahead: the further the tab and the slower that frame, the more.
  for (final (from, to) in [(0, 3), (3, 0), (0, 2), (3, 1), (0, 1)]) {
    for (final first in [16, 50]) {
      testWidgets(
          'the lens goes from ${_labels[from]} to ${_labels[to]} without '
          'leaping, after a frame of $first ms', (tester) async {
        await _pump(tester);
        if (from != 0) {
          await tester.tap(_tab(_labels[from]));
          await tester.pumpAndSettle();
        }
        final start = tester.getCenter(_tab(_labels[from])).dx;
        final way = tester.getCenter(_tab(_labels[to])).dx - start;
        final finger = await tester.startGesture(Offset(start + way,
            tester.getCenter(_tab(_labels[to])).dy));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 50));
        await finger.up();
        await tester.pump();
        final along = <double>[0];
        for (var i = 0; i < 70; i++) {
          await tester.pump(Duration(milliseconds: i == 0 ? first : 16));
          along.add((_lens(tester).center.dx - start) / way);
        }
        // Never back again on the way, but for the give of the spring.
        for (var i = 1; i < along.length; i++) {
          expect(along[i], greaterThan(along[i - 1] - 0.004),
              reason: 'frame $i of ${along.take(16).map((x) => x.toStringAsFixed(3)).join(' ')}');
        }
        expect(along.last, moreOrLessEquals(1, epsilon: 0.01));
      });
    }
  }

  testWidgets('sent back on the way, the lens turns round with the pages',
      (tester) async {
    await _pump(tester);
    double lens() =>
        (_lens(tester).center.dx - tester.getCenter(_tab('Home')).dx) /
        (tester.getCenter(_tab('You')).dx - tester.getCenter(_tab('Home')).dx);
    await tester.tap(_tab('You'));
    await tester.pump();
    for (var i = 0; i < 28; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final turned = lens();
    expect(turned, greaterThan(0.6));
    await tester.tap(_tab('Home'));
    await tester.pump();
    final along = <double>[turned];
    for (var i = 0; i < 70; i++) {
      await tester.pump(Duration(milliseconds: i == 0 ? 50 : 16));
      along.add(lens());
    }
    // It may swing on a little, then only goes back: one turn, no leap.
    final top = along.indexOf(along.reduce((a, b) => a > b ? a : b));
    final way = along.map((x) => x.toStringAsFixed(3)).join(' ');
    expect(top, lessThan(8), reason: way);
    expect(along[top] - turned, lessThan(0.2), reason: way);
    for (var i = top + 1; i < along.length; i++) {
      expect(along[i], lessThan(along[i - 1] + 0.004), reason: '$i of $way');
      expect(along[i - 1] - along[i], lessThan(0.06), reason: '$i of $way');
    }
    final before = along.last;
    expect(before, moreOrLessEquals(0, epsilon: 0.01));
    await tester.pumpAndSettle();
    expect(_page(tester, 'Home'), 0);
  });

  testWidgets('let go where it was, it goes back and opens nothing',
      (tester) async {
    final picked = await _pump(tester);
    await tester.timedDragFrom(
      tester.getCenter(_tab('Home')),
      const Offset(45, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('Home')).dx));
    expect(_page(tester, 'Home'), 0);
  });

  testWidgets('tells when the open tab is tapped, not when the lens is let go '
      'over it', (tester) async {
    final handle = tester.ensureSemantics();
    final again = <int>[];
    final picked = await _pump(tester, onReselected: again.add);
    await tester.tap(_tab('Home'));
    await tester.pumpAndSettle();
    expect(again, [0]);
    tester.semantics.tap(find.semantics.byLabel('Home'));
    await tester.pumpAndSettle();
    expect(again, [0, 0]);

    await tester.timedDragFrom(
      tester.getCenter(_tab('Home')),
      const Offset(45, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(again, [0, 0]);
    expect(picked, isEmpty);

    await tester.tap(_tab('Diary'));
    await tester.pumpAndSettle();
    expect(again, [0, 0]);
    expect(picked, [1]);
    handle.dispose();
  });

  testWidgets('held still it stays up, without drawing on', (tester) async {
    await _pump(tester);
    final height = _lens(tester).height;
    final finger = await tester.startGesture(tester.getCenter(_tab('Home')));
    await tester.pumpAndSettle();
    expect(_lens(tester).height, greaterThan(height + 5));
    await finger.up();
    await tester.pumpAndSettle();
    expect(_lens(tester).height, _near(height));
  });

  testWidgets('the button in the middle is a button, not a tab',
      (tester) async {
    var added = 0;
    final picked = await _pump(tester, onAdd: () => added++);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(added, 1);
    // Just beside it, still within its gap.
    await tester.tapAt(
      tester.getCenter(find.byIcon(Icons.add)) + const Offset(28, 0),
    );
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
  });

  testWidgets('follows the tabs in a right-to-left script', (tester) async {
    final picked = await _pump(tester, direction: TextDirection.rtl);
    expect(tester.getCenter(_tab('Home')).dx, greaterThan(400));
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('Home')).dx));
    await tester.tap(_tab('Diary'));
    await tester.pumpAndSettle();
    final finger = await tester.startGesture(tester.getCenter(_tab('Diary')));
    await finger.moveBy(const Offset(-30, 0));
    await finger.moveTo(tester.getCenter(_tab('You')));
    await tester.pump(const Duration(milliseconds: 16));
    await finger.moveBy(const Offset(-1, 0));
    await finger.up();
    await tester.pumpAndSettle();
    expect(picked, [1, 3]);
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('You')).dx));
  });

  testWidgets('jumps with animations off, and can still be slid',
      (tester) async {
    final picked = await _pump(tester, still: true);
    await tester.tap(_tab('You'));
    await tester.pump();
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('You')).dx));
    expect(_page(tester, 'You'), 0);
    expect(find.byKey(const ValueKey('page-Diary')), findsNothing);
    await tester.dragFrom(
      tester.getCenter(_tab('You')),
      const Offset(-450, 0),
    );
    await tester.pump();
    expect(picked, [3, 0]);
    expect(_lens(tester).center.dx, _near(tester.getCenter(_tab('Home')).dx));
    expect(_page(tester, 'Home'), 0);
  });

  testWidgets('each tab is read out once, with the open one marked',
      (tester) async {
    final handle = tester.ensureSemantics();
    final picked = await _pump(tester);
    expect(find.bySemanticsLabel('Diary'), findsOneWidget);
    expect(
      tester.getSemantics(_tab('Home')),
      isSemantics(isSelected: true, isButton: true, hasTapAction: true),
    );
    tester.semantics.tap(find.semantics.byLabel('Diary'));
    await tester.pumpAndSettle();
    expect(picked, [1]);
    handle.dispose();
  });

  testWidgets('without Impeller the bar stays solid', (tester) async {
    // Tests run without it, as older Android phones do.
    expect(GlassShader.supported, isFalse);
    await _pump(tester);
    expect(find.byType(GlassBackdrop), findsNothing);
  });

  testWidgets('only the iPhone blurs the page behind it', (tester) async {
    await _pump(tester);
    expect(find.byType(BackdropFilter), findsNothing);
    await _pump(tester, platform: TargetPlatform.iOS);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('ticks for every tab it passes', (tester) async {
    var ticks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') ticks++;
        return null;
      },
    );
    await _pump(tester);
    final finger = await tester.startGesture(tester.getCenter(_tab('Home')));
    await finger.moveBy(const Offset(30, 0));
    for (final label in ['Diary', 'Trends', 'You']) {
      for (var i = 0; i < 20; i++) {
        await finger.moveTo(
          tester.getCenter(_tab(label)) + Offset(i.isEven ? 0.5 : -0.5, 0),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
    }
    expect(ticks, 3);
    await finger.up();
    await tester.pumpAndSettle();
  });
}
