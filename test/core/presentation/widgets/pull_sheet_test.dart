import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/pull_sheet.dart';

void main() {
  var saved = 0;

  Future<void> open(
    WidgetTester t, {
    int rows = 40,
    bool mayClose = true,
    bool handle = true,
    bool tall = true,
  }) async {
    saved = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPullSheet<void>(
                context,
                handle: handle,
                tall: tall,
                builder: (_) => PopScope(
                  canPop: mayClose,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            const TextField(keyboardType: TextInputType.number),
                            for (var i = 0; i < rows; i++)
                              SizedBox(height: 50, child: Text('row $i')),
                          ],
                        ),
                      ),
                      FilledButton(
                        onPressed: () => saved++,
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  double top(WidgetTester t) => t
      .getTopLeft(find.byType(PullSheet))
      .translate(
        0,
        t
            .widget<Transform>(
              find
                  .descendant(
                    of: find.byType(PullSheet),
                    matching: find.byType(Transform),
                  )
                  .first,
            )
            .transform
            .getTranslation()
            .y,
      )
      .dy;
  final sheet = find.byType(PullSheet);

  Future<void> slow(WidgetTester t, TestGesture finger, double by) async {
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(Offset(0, by / 10));
      await t.pump(const Duration(milliseconds: 50));
    }
    // Comes to rest, so that it is no flick.
    await t.pump(const Duration(milliseconds: 300));
    await finger.moveBy(Offset.zero);
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'pulled down on the list it follows the finger and closes',
      (t) async {
        await open(t);
        final before = top(t);
        final finger = await t.startGesture(t.getCenter(find.text('row 3')));
        await slow(t, finger, 320);
        expect(top(t) - before, closeTo(300, 25));
        await finger.up();
        await t.pumpAndSettle();
        expect(sheet, findsNothing);
      },
      variant: TargetPlatformVariant.only(platform),
    );

    testWidgets(
      'a little pull, or one taken back, leaves it open',
      (t) async {
        await open(t);
        final before = top(t);
        var finger = await t.startGesture(t.getCenter(find.text('row 3')));
        await slow(t, finger, 100);
        expect(top(t), greaterThan(before + 50));
        await finger.up();
        await t.pumpAndSettle();
        expect(top(t), before);

        finger = await t.startGesture(t.getCenter(find.text('row 3')));
        await slow(t, finger, 300);
        final row = t.getTopLeft(find.text('row 3')).dy;
        await slow(t, finger, -280);
        // The sheet goes back first, the list waits.
        expect(t.getTopLeft(find.text('row 3')).dy, closeTo(row - 280, 1));
        await finger.up();
        await t.pumpAndSettle();
        expect(sheet, findsOneWidget);
      },
      variant: TargetPlatformVariant.only(platform),
    );

    testWidgets(
      'a flick closes it, one that scrolls up to the top does not',
      (t) async {
        await open(t);
        await t.drag(find.text('row 5'), const Offset(0, -300));
        await t.pumpAndSettle();
        expect(find.text('row 0'), findsNothing);
        await t.fling(find.text('row 8'), const Offset(0, 500), 3000);
        await t.pumpAndSettle();
        expect(find.text('row 0'), findsOneWidget);
        expect(sheet, findsOneWidget);
        await t.fling(find.text('row 3'), const Offset(0, 120), 2000);
        await t.pumpAndSettle();
        expect(sheet, findsNothing);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets('also where nothing scrolls, and beside the list', (t) async {
    await open(t, rows: 3);
    await t.fling(find.text('row 1'), const Offset(0, 120), 2000);
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
    await open(t);
    await t.fling(find.text('Save'), const Offset(0, 120), 2000);
    await t.pumpAndSettle();
    expect((sheet.evaluate().length, saved), (0, 0));
  });

  testWidgets('one that has to stay goes back to its place', (t) async {
    await open(t, mayClose: false);
    final before = top(t);
    await t.fling(find.text('row 3'), const Offset(0, 120), 2000);
    await t.pumpAndSettle();
    expect(top(t), before);
  });

  testWidgets('without a handle, and low, it can be pulled all the same', (
    t,
  ) async {
    await open(t, handle: false, tall: false);
    final screen = t.view.physicalSize.height / t.view.devicePixelRatio;
    expect(t.getSize(sheet).height, closeTo(screen * 9 / 16, 1));
    expect(t.getTopLeft(find.byType(ListView)).dy, top(t));
    await t.fling(find.text('row 1'), const Offset(0, 120), 2000);
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
  });
}
