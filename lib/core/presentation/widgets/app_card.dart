import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/thin_outline.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

/// The one card surface of the friendly-flat design: a rounded tile with a
/// hairline border and a single soft, low shadow. Quiet depth — enough to lift
/// content off the warm canvas without the heaviness of clay or stacked elevation.
///
/// Pass [color] for a tinted tile (e.g. a macro card); the border and shadow
/// adapt to the active light/dark palette.
class AppCard extends StatelessWidget {
  final Widget? child;
  final Color? color;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;
  final VoidCallback? onTap;
  final bool bordered;

  /// Keeps [child] and its touch ripples within the round corners. Costly on
  /// a card taller than the screen, so off where nothing reaches into them.
  final bool clipped;

  const AppCard({
    super.key,
    this.child,
    this.color,
    this.borderRadius = Dimens.radiusL,
    this.padding,
    this.width,
    this.height,
    this.onTap,
    this.bordered = true,
    this.clipped = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final radius = BorderRadius.circular(borderRadius);
    final fill = color ?? palette.surface;
    final shadow =
        BoxShadow(color: palette.shadow, blurRadius: 18, offset: const Offset(0, 6));
    final isOpaque = fill.a == 1;
    final box = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: bordered ? ThinOutline(palette.border, Dimens.hairline) : null,
        // A see-through card shows the shadow below it, so it needs all of it.
        boxShadow: isOpaque ? null : [shadow],
      ),
      // A transparent Material directly below the colored decoration so any
      // descendant ListTile/InkWell paints on this ancestor rather than
      // reaching past the decoration for one further up the tree. Clipped to
      // the card radius so descendant ink splashes/highlights stay within the
      // rounded corners instead of painting square past them.
      //
      // The Material must span the whole card, with [padding] applied inside
      // it — not on the Container around it. Padding the Container instead
      // shrinks the Material to the content box while the clip keeps the
      // card's full radius, so the corner arc curves in over the content and
      // takes a bite out of anything flush against the edge. That clipped the
      // first glyph of left-aligned text sitting in a card corner, e.g. the
      // "374/428 g" totals in the home macro tiles.
      child: child == null
          ? null
          : Material(
              color: Colors.transparent,
              borderRadius: radius,
              clipBehavior: clipped ? Clip.antiAlias : Clip.none,
              child: Padding(
                padding: padding ?? EdgeInsets.zero,
                child: child,
              ),
            ),
    );
    final tile = isOpaque
        ? CustomPaint(painter: _EdgeShadow(shadow, borderRadius), child: box)
        : box;
    if (onTap == null) return tile;
    return PressScale(
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(borderRadius: radius, onTap: onTap, child: tile),
      ),
    );
  }
}

/// The shadow of an opaque card, without what the card covers. Drawing it is
/// among the dearest things on a page of cards, and scrolling did it for each
/// of them on every frame: blurred anew, and most of it then painted over.
///
/// So it is blurred once, into a small image. Of that only the rim that can
/// be seen is drawn, as one mesh; the straight edges between the corners are
/// stretched to the card's size.
class _EdgeShadow extends CustomPainter {
  final BoxShadow shadow;
  final double radius;

  const _EdgeShadow(this.shadow, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (debugDisableShadows) {
      // For tests: the plain outline, as everywhere.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          shadow.offset & size,
          Radius.circular(radius),
        ),
        shadow.toPaint(),
      );
      return;
    }
    final blurred = _BlurredCard.of(shadow, radius, size);
    canvas.drawVertices(
      _rim(size, blurred),
      BlendMode.srcOver,
      Paint()..shader = blurred.shader,
    );
  }

  ui.Vertices _rim(Size size, _BlurredCard blurred) {
    final outer = (shadow.offset & size).inflate(blurred.reach);
    // Between its round corners the card covers its whole width and height;
    // a pixel less, as its edge can fall inside one.
    final bend = math.min(radius, size.shortestSide / 2);
    final xs = blurred.across.cuts(outer.left, outer.right, [
      1,
      bend,
      size.width - bend,
      size.width - 1,
    ]);
    final ys = blurred.down.cuts(outer.top, outer.bottom, [
      1,
      bend,
      size.height - bend,
      size.height - 1,
    ]);
    bool covered(double x, double y) =>
        x > 1 &&
        x < size.width - 1 &&
        y > 1 &&
        y < size.height - 1 &&
        (x > bend && x < size.width - bend ||
            y > bend && y < size.height - bend);

    final positions = <double>[];
    final texture = <double>[];
    final indices = <int>[];
    for (final y in ys) {
      for (final x in xs) {
        positions
          ..add(x)
          ..add(y);
        texture
          ..add(blurred.across.inImage(x, outer.left, outer.right))
          ..add(blurred.down.inImage(y, outer.top, outer.bottom));
      }
    }
    for (var row = 0; row < ys.length - 1; row++) {
      for (var column = 0; column < xs.length - 1; column++) {
        if (covered(
          (xs[column] + xs[column + 1]) / 2,
          (ys[row] + ys[row + 1]) / 2,
        )) {
          continue;
        }
        final a = row * xs.length + column;
        final c = a + xs.length;
        indices.addAll([a, a + 1, c, a + 1, c + 1, c]);
      }
    }
    return ui.Vertices.raw(
      VertexMode.triangles,
      Float32List.fromList(positions),
      textureCoordinates: Float32List.fromList(texture),
      indices: Uint16List.fromList(indices),
    );
  }

  @override
  bool shouldRepaint(_EdgeShadow old) =>
      old.shadow != shadow || old.radius != radius;
}

/// One direction of a [_BlurredCard]: as long as the card, or shorter with
/// a middle to stretch.
class _Side {
  /// The card's length in the image, without the rim.
  final double card;
  final double reach;

  /// How much at each end keeps its size; null when all of it does.
  final double? end;

  const _Side(this.card, this.reach, this.end);

  double get length => card + 2 * reach;

  /// Where [at], between [from] and [to] on the page, is in the image.
  double inImage(double at, double from, double to) {
    final end = this.end;
    if (end == null) return (at - from) / (to - from) * length;
    if (at <= from + end) return at - from;
    if (at >= to - end) return length - (to - at);
    return end + (at - from - end) / (to - from - 2 * end) * (length - 2 * end);
  }

  /// [from], [to], what is [between] and where the stretching starts and
  /// ends, in order.
  List<double> cuts(double from, double to, List<double> between) => {
    from,
    to,
    for (final at in between)
      if (at > from && at < to) at,
    if (end case final end?) ...[from + end, to - end],
  }.toList()..sort();
}

/// A card's blurred outline as an image, one pixel to a point: blurred this
/// far, more would not show.
class _BlurredCard {
  /// The latest ones, in the order they were used. Cards of one height
  /// share theirs, so a page needs only a few.
  static final _kept = <Object, _BlurredCard>{};
  static const _most = 48;

  final ui.Image image;
  final ui.Shader shader;

  /// How far the shadow is drawn beyond its outline. What is left of it
  /// there is less than one step of colour.
  final double reach;
  final _Side across;
  final _Side down;

  _BlurredCard._(this.image, this.reach, this.across, this.down)
    : shader = ImageShader(
        image,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.low,
      );

  static _BlurredCard of(BoxShadow shadow, double radius, Size card) {
    final reach = shadow.blurRadius * 1.5;
    // From here on inwards a straight edge looks the same all along.
    final bend = radius + shadow.blurRadius * 2;
    _Side side(double length) => length > 2 * bend + 2
        ? _Side(2 * bend + 2, reach, reach + bend)
        : _Side(length.ceilToDouble(), reach, null);
    final across = side(card.width);
    final down = side(card.height);
    final key = (
      shadow.color,
      shadow.blurRadius,
      radius,
      across.card,
      down.card,
    );
    // Taken out and put back, so that the first is the one longest unused.
    final kept = _kept.remove(key);
    if (kept != null) return _kept[key] = kept;

    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(reach, reach, across.card, down.card),
        Radius.circular(radius),
      ),
      shadow.toPaint(),
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      across.length.ceil(),
      down.length.ceil(),
    );
    picture.dispose();
    if (_kept.length >= _most) {
      _kept.remove(_kept.keys.first)!
        ..shader.dispose()
        ..image.dispose();
    }
    return _kept[key] = _BlurredCard._(image, reach, across, down);
  }
}
