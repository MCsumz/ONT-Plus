import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/drop_menu.dart';

void main() {
  const button = Rect.fromLTWH(174, 720, 52, 52);

  Future<void> open(WidgetTester tester, {int rows = 3}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDropMenu<void>(
                context: context,
                button: button,
                builder: (_) => SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < rows; i++)
                        ListTile(title: Text('row $i')),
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
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('opens above its button and never past the screen',
      (tester) async {
    await open(tester, rows: 40);
    final panel = tester.getRect(find.byType(PhysicalShape).first);
    expect(panel.bottom, lessThan(button.top));
    expect(panel.top, greaterThanOrEqualTo(0));
    expect(panel.left, greaterThan(0));
    expect(panel.right, lessThan(400));
  });

  testWidgets('its button closes it', (tester) async {
    await open(tester);
    await tester.tapAt(button.center);
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing);
  });

  testWidgets('a tap beside it closes it', (tester) async {
    await open(tester);
    await tester.tapAt(const Offset(200, 40));
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing);
  });

  testWidgets('a swipe down closes it, a short pull does not',
      (tester) async {
    await open(tester);
    await tester.timedDrag(
      find.text('row 0'),
      const Offset(0, 40),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsOneWidget);
    await tester.fling(find.text('row 0'), const Offset(0, 150), 1200);
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing);
  });

  testWidgets('the back button closes it', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('row 0'), findsNothing);
  });
}
