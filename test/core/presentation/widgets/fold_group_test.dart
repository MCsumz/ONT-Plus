import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/fold_group.dart';

void main() {
  Widget app(Widget child, {bool still = false}) => MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Scaffold(body: ListView(children: [child])),
      ),
    ),
  );

  FoldGroup group({
    bool badge = false,
    String? subtitle,
    VoidCallback? onTap,
    List<Widget> children = const [],
  }) => FoldGroup(
    id: 'test',
    icon: Icons.info_rounded,
    color: Colors.indigo,
    title: 'About',
    subtitle: subtitle,
    badge: badge,
    onTap: onTap,
    children: children,
  );

  testWidgets('without anything in it, it is a setting to tap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      app(group(subtitle: 'Connected', onTap: () => taps++)),
    );
    expect(find.text('Connected'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    expect(find.byIcon(Icons.expand_more_rounded), findsNothing);
    await tester.tap(find.text('About'));
    expect(taps, 1);
  });

  testWidgets('a dot tells that there is something new in it', (tester) async {
    Badge badge() => tester.widget(find.byType(Badge));
    await tester.pumpWidget(app(group(children: const [Text('row')])));
    expect(badge().isLabelVisible, isFalse);
    await tester.pumpWidget(
      app(group(badge: true, children: const [Text('row')])),
    );
    expect(badge().isLabelVisible, isTrue);
  });

  testWidgets('opens and closes at once without animations', (tester) async {
    await tester.pumpWidget(
      app(group(children: const [Text('row')]), still: true),
    );
    await tester.pump();
    for (final shown in [findsOneWidget, findsNothing]) {
      await tester.tap(find.text('About'));
      await tester.pump();
      expect(find.text('row'), shown);
      final size = tester.getSize(find.byType(FoldGroup));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(FoldGroup)), size);
    }
  });
}
