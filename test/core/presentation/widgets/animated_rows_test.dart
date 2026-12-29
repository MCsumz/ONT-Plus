import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/animated_rows.dart';

final _today = DateTime(2026, 12, 29);

Widget _host(
  List<String> items, {
  Key? rows,
  DateTime? day,
  bool Function(String)? wasMoved,
  bool still = false,
}) =>
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: SingleChildScrollView(
            child: AnimatedRows<String>(
              key: rows,
              items: items,
              idOf: (item) => item,
              day: day ?? _today,
              wasMoved: wasMoved,
              builder: (context, item) =>
                  SizedBox(height: 80, width: 800, child: Text(item)),
            ),
          ),
        ),
      ),
    );

Offset _at(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text));

void main() {
  testWidgets('a deleted row slides out, then the rows below slide up',
      (tester) async {
    await tester.pumpWidget(_host(['a', 'b', 'c']));
    expect(_at(tester, 'c').dy, 160);

    await tester.pumpWidget(_host(['a', 'c']));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_at(tester, 'b').dx, lessThan(0));
    expect(_at(tester, 'c').dy, 160);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_at(tester, 'c').dy, inExclusiveRange(80, 160));
    await tester.pumpAndSettle();
    expect(find.text('b'), findsNothing);
    expect(_at(tester, 'c').dy, 80);
  });

  testWidgets('pasted rows make room, then slide in after each other',
      (tester) async {
    await tester.pumpWidget(_host(['a', 'd']));
    await tester.pumpWidget(_host(['a', 'b', 'c', 'd']));
    expect(_at(tester, 'd').dy, 80);
    expect(_at(tester, 'b').dx, lessThan(-700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(_at(tester, 'd').dy, inExclusiveRange(80, 240));
    final b = _at(tester, 'b').dx;
    expect(b, inExclusiveRange(-700, 0));
    expect(_at(tester, 'c').dx, lessThan(b));
    await tester.pumpAndSettle();
    expect(_at(tester, 'b'), const Offset(0, 80));
    expect(_at(tester, 'c'), const Offset(0, 160));
    expect(_at(tester, 'd'), const Offset(0, 240));
  });

  testWidgets('a moved entry only closes its row', (tester) async {
    await tester.pumpWidget(_host(['a', 'b']));
    await tester.pumpWidget(_host(['b'], wasMoved: (id) => id == 'a'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_at(tester, 'a').dx, 0);
    await tester.pumpAndSettle();
    expect(find.text('a'), findsNothing);
    expect(_at(tester, 'b').dy, 0);
  });

  testWidgets('another day, or a whole new list, is simply there',
      (tester) async {
    await tester.pumpWidget(_host(['a', 'b']));
    await tester.pumpWidget(_host(['a'], day: DateTime(2026, 12, 28)));
    expect(find.text('b'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);

    await tester.pumpWidget(_host(['x', 'y', 'z']));
    await tester.pumpWidget(_host([]));
    expect(find.byType(AnimatedRow), findsNothing);
  });

  testWidgets('a swiped row leaves before the list drops it, and stays gone',
      (tester) async {
    final rows = GlobalKey<AnimatedRowsState<String>>();
    await tester.pumpWidget(_host(['a', 'b'], rows: rows));
    var done = false;
    rows.currentState!.leave('a').then((_) => done = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(done, isFalse);
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(find.text('a'), findsNothing);
    expect(_at(tester, 'b').dy, 0);

    await tester.pumpWidget(_host(['b'], rows: rows));
    expect(find.text('a'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the list may drop a row while it slides out', (tester) async {
    final rows = GlobalKey<AnimatedRowsState<String>>();
    await tester.pumpWidget(_host(['a', 'b'], rows: rows));
    var done = false;
    rows.currentState!.leave('a').then((_) => done = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final x = _at(tester, 'a').dx;
    await tester.pumpWidget(_host(['b'], rows: rows));
    expect(_at(tester, 'a').dx, x);
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(find.text('a'), findsNothing);
  });

  testWidgets('goes at once with animations off', (tester) async {
    final rows = GlobalKey<AnimatedRowsState<String>>();
    await tester.pumpWidget(_host(['a', 'b'], rows: rows, still: true));
    await rows.currentState!.leave('a');
    await tester.pump();
    expect(find.text('a'), findsNothing);
    await tester.pumpWidget(_host([], rows: rows, still: true));
    expect(find.text('b'), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
