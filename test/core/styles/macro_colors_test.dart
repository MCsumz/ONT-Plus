import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';

void main() {
  for (final palette in [AppPalette.light, AppPalette.dark]) {
    final mode = palette.brightness.name;

    test('carbs are yellow, fat is red and protein blue, $mode', () {
      double hue(Color color) => HSVColor.fromColor(color).hue;
      expect(hue(palette.carbs), inInclusiveRange(40, 60));
      expect(hue(palette.fat), anyOf(lessThan(15), greaterThan(345)));
      expect(hue(palette.protein), inInclusiveRange(200, 230));
    });

    test('figures in their colours can be read on a card, $mode', () {
      for (final color in [palette.carbs, palette.fat, palette.protein]) {
        final text = palette.asText(color).computeLuminance();
        final card = palette.surface.computeLuminance();
        final contrast = text > card
            ? (text + 0.05) / (card + 0.05)
            : (card + 0.05) / (text + 0.05);
        expect(contrast, greaterThanOrEqualTo(4.5), reason: '$color');
      }
    });
  }
}
