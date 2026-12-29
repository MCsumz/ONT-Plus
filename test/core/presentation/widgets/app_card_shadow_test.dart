import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/thin_outline.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

// AppCard draws its shadow only where the card does not cover it. That must
// not be visible: the pixels are those of a plain decoration with a shadow.
void main() {
  Future<List<int>> pixelsOf(
    WidgetTester tester,
    Widget card,
    Size? size,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: AppPalette.light.surface,
            // Off the pixel grid, where edges are the most delicate.
            child: Padding(
              padding: const EdgeInsets.fromLTRB(50.3, 60.6, 50.4, 60.2),
              child: size == null
                  ? card
                  : Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox.fromSize(size: size, child: card),
                    ),
            ),
          ),
        ),
      ),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
  }

  for (final (name, color, size) in [
    ('an opaque card', AppPalette.light.surface, null),
    ('a low card', AppPalette.light.surface, const Size(360.4, 61.3)),
    ('a narrow card', AppPalette.light.surface, const Size(104.6, 300.2)),
    ('a small card', AppPalette.light.surface, const Size(90, 74.5)),
    (
      'a see-through card',
      AppPalette.light.surface.withValues(alpha: 0.4),
      null,
    ),
  ]) {
    testWidgets('$name has its whole shadow', (tester) async {
      final palette = AppPalette.light;
      // Tests draw shadows without their blur otherwise.
      debugDisableShadows = false;
      final plain = await pixelsOf(
        tester,
        Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: Dimens.borderRadiusL,
            border: ThinOutline(palette.border, Dimens.hairline),
            boxShadow: [
              BoxShadow(
                color: palette.shadow,
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: const SizedBox.expand(),
        ),
        size,
      );
      final card = await pixelsOf(
        tester,
        AppCard(color: color, child: const SizedBox.expand()),
        size,
      );
      debugDisableShadows = true;
      var worst = 0;
      for (var i = 0; i < plain.length; i++) {
        final off = (plain[i] - card[i]).abs();
        if (off > worst) worst = off;
      }
      // One step of 255 for rounding.
      expect(worst, lessThanOrEqualTo(1));
    });
  }

  for (final (name, size) in [
    ('tall', null),
    ('low', const Size(360.4, 61.3)),
    ('small', const Size(90, 74.5)),
  ]) {
    testWidgets('the outline of a $name card looks like a border', (
      tester,
    ) async {
      final palette = AppPalette.light;
      Future<List<int>> outlined(Border? border) => pixelsOf(
        tester,
        Container(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: Dimens.borderRadiusL,
            border: border,
          ),
          child: const SizedBox.expand(),
        ),
        size,
      );
      final none = await outlined(null);
      final plain = await outlined(
        Border.all(color: palette.border, width: Dimens.hairline),
      );
      final thin = await outlined(ThinOutline(palette.border, Dimens.hairline));
      var worst = 0;
      var total = 0;
      var line = 0;
      for (var i = 0; i < plain.length; i++) {
        final off = (plain[i] - thin[i]).abs();
        line += (plain[i] - none[i]).abs();
        total += off;
        if (off > worst) worst = off;
      }
      // Only the smoothing of the round corners differs, by a trace.
      expect(worst, lessThanOrEqualTo(32));
      expect(total / line, lessThan(0.08));
    });
  }
}
