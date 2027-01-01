import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/seen_builder.dart';
import 'package:opennutritracker/core/presentation/widgets/standing.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/app_theme.dart';

/// Below 1 the page has nothing to show yet.
class _Food extends Cubit<int> {
  _Food(super.initialState);

  void log() => emit(state + 1);
}

void main() {
  late _Food food;
  late List<int> built;

  setUp(() {
    food = _Food(1);
    built = [];
  });
  tearDown(() => food.close());

  Widget page({required bool seen, bool moving = false}) => MaterialApp(
    home: Column(
      children: [
        if (moving) const CircularProgressIndicator(),
        Visibility(
          visible: seen,
          maintainState: true,
          child: SeenBlocBuilder<_Food, int>(
            bloc: food,
            ready: (state) => state > 0,
            builder: (context, state) {
              built.add(state);
              return Text('$state');
            },
          ),
        ),
      ],
    ),
  );

  testWidgets('in sight each change is shown at once', (tester) async {
    await tester.pumpWidget(page(seen: true));
    food.log();
    await tester.pump();
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('out of sight nothing is built, and it is there when seen', (
    tester,
  ) async {
    await tester.pumpWidget(page(seen: true));
    await tester.pumpWidget(page(seen: false));
    built.clear();
    food
      ..log()
      ..log();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(built, isEmpty);
    await tester.pumpWidget(page(seen: true));
    expect(find.text('3'), findsOneWidget);
    expect(built.toSet(), {3});
  });

  testWidgets('left alone it catches up by itself, once nothing moves', (
    tester,
  ) async {
    await tester.pumpWidget(page(seen: true));
    await tester.pumpWidget(page(seen: false, moving: true));
    built.clear();
    food.log();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(built, isEmpty, reason: 'something still moves');
    await tester.pumpWidget(page(seen: false));
    built.clear();
    food.log();
    await tester.pump(SeenBlocBuilder.later);
    await tester.pump();
    await tester.pump();
    expect(built, [3]);
  });

  testWidgets('the breathing ring beside it does not keep it waiting', (
    tester,
  ) async {
    Widget home() => Column(
      children: [
        Breathing(builder: (_, breath) => FadeTransition(opacity: breath)),
        Expanded(child: page(seen: false)),
      ],
    );
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: home()),
    );
    built.clear();
    food.log();
    await tester.pump(SeenBlocBuilder.later);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(built, [2]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('what has nothing to show yet does not wait', (tester) async {
    food.emit(0);
    await tester.pumpWidget(page(seen: false));
    built.clear();
    food.log();
    await tester.pump();
    await tester.pump();
    expect(built, [1]);
  });

  test('a theme is made once for each accent colour', () {
    final themes = AppThemes();
    final light = themes.of(AppPalette.light, isDark: false);
    final dark = themes.of(AppPalette.dark, isDark: true);
    expect(themes.of(AppPalette.light, isDark: false), same(light));
    expect(themes.of(AppPalette.dark, isDark: true), same(dark));
    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    final red = AppPalette.light.withAccent(const Color(0xFFB00020));
    final other = themes.of(red, isDark: false);
    expect(other, isNot(same(light)));
    expect(other.colorScheme.primary, red.accent);
    expect(
      themes.of(
        AppPalette.light.withAccent(const Color(0xFFB00020)),
        isDark: false,
      ),
      same(other),
    );
  });
}
