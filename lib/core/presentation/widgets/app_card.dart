import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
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
        border: bordered ? Border.all(color: palette.border, width: Dimens.hairline) : null,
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

/// The shadow of an opaque card, without the part the card covers. Blurring
/// is among the dearest things to draw, and on a card taller than the screen
/// all of it was: every pixel of every frame, then painted over.
class _EdgeShadow extends CustomPainter {
  final BoxShadow shadow;
  final double radius;

  const _EdgeShadow(this.shadow, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final card = Offset.zero & size;
    final paint = shadow.toPaint();
    final shape = RRect.fromRectAndRadius(
      card.shift(shadow.offset).inflate(shadow.spreadRadius),
      Radius.circular(radius),
    );
    // Between the round corners the card covers its whole width; a pixel
    // less, as its edge can fall inside one.
    final covered = Rect.fromLTRB(1, radius, size.width - 1, size.height - radius);
    if (covered.height < radius || covered.width <= 0) {
      canvas.drawRRect(shape, paint);
      return;
    }
    final reach = shape.outerRect.inflate(shadow.blurRadius * 2);
    for (final strip in [
      Rect.fromLTRB(reach.left, reach.top, reach.right, covered.top),
      Rect.fromLTRB(reach.left, covered.top, covered.left, covered.bottom),
      Rect.fromLTRB(covered.right, covered.top, reach.right, covered.bottom),
      Rect.fromLTRB(reach.left, covered.bottom, reach.right, reach.bottom),
    ]) {
      canvas
        ..save()
        ..clipRect(strip, doAntiAlias: false)
        ..drawRRect(shape, paint)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_EdgeShadow old) =>
      old.shadow != shadow || old.radius != radius;
}
