import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
  return x > y ? x / y : y / x;
}

void main() {
  test('red is strong in the dark, and messages are not on white', () {
    final dark = AppPalette.dark.colorScheme;
    for (final red in [dark.error, dark.errorContainer]) {
      expect(HSVColor.fromColor(red).saturation, greaterThan(0.65));
    }
    expect(dark.inverseSurface.computeLuminance(), lessThan(0.1));
    expect(
      dark.inverseSurface.computeLuminance(),
      greaterThan(dark.surface.computeLuminance()),
    );
  });

  test('everything on them can be read', () {
    for (final palette in [AppPalette.light, AppPalette.dark]) {
      for (final accent in [
        palette.accent,
        const Color(0xFF7C3AED),
        const Color(0xFFE11D48),
        const Color(0xFFFFC107),
      ]) {
        final c = palette.withAccent(accent).colorScheme;
        for (final (on, under) in [
          (c.error, c.surface),
          (c.onError, c.error),
          (c.onErrorContainer, c.errorContainer),
          (c.onInverseSurface, c.inverseSurface),
          (c.inversePrimary, c.inverseSurface),
        ]) {
          expect(_contrast(on, under), greaterThan(4.5), reason: '$on $under');
        }
      }
    }
  });
}
