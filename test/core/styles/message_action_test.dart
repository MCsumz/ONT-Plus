import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

void main() {
  test('the button in a message can be read with every accent', () {
    for (final base in [AppPalette.light, AppPalette.dark]) {
      final accents = [
        for (var hue = 0; hue < 360; hue += 15)
          for (final saturation in [0.0, 0.4, 0.8, 1.0])
            for (final lightness in [0.05, 0.3, 0.45, 0.6, 0.95])
              HSLColor.fromAHSL(
                1,
                hue.toDouble(),
                saturation,
                lightness,
              ).toColor(),
      ];
      for (final palette in [
        base,
        for (final accent in accents) base.withAccent(accent),
      ]) {
        final scheme = palette.colorScheme;
        expect(
          _contrast(scheme.inversePrimary, scheme.inverseSurface),
          greaterThanOrEqualTo(4.5),
          reason: '${palette.accent} on ${base.brightness}',
        );
      }
    }
  });
}
