import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/haptics.dart';

class GlassNavItem {
  /// Semantics identifier.
  final String id;
  final IconData icon;
  final IconData selectedIcon;

  /// Shown in place of the icon, e.g. the profile's picture.
  final Widget? leading;
  final String label;

  const GlassNavItem({
    required this.id,
    required this.icon,
    required this.selectedIcon,
    this.leading,
    required this.label,
  });
}

/// The main tabs with a glass lens over the open one. The lens glides to a
/// tapped tab; it can also be slid along the bar with a finger, magnifying
/// and lighting up what it passes, and opens the tab it is let go over.
class GlassNavBar extends StatefulWidget {
  final List<GlassNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Room kept free in the middle, for the button docked there.
  final double gap;

  const GlassNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.gap = 64,
  });

  @override
  State<GlassNavBar> createState() => _GlassNavBarState();
}

class _GlassNavBarState extends State<GlassNavBar>
    with TickerProviderStateMixin {
  static const _spring = SpringDescription(mass: 1, stiffness: 320, damping: 27);

  /// Where the middle of the lens is, as a part of the bar's width from
  /// its start.
  late final AnimationController _at;

  /// How far the lens is lifted off the bar, 0 to 1: up while it moves.
  late final AnimationController _lift;
  double _width = 1;

  /// The tab under the lens while a finger slides it.
  int? _over;

  @override
  void initState() {
    super.initState();
    _at = AnimationController.unbounded(vsync: this);
    _lift = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
      reverseDuration: const Duration(milliseconds: 320),
    );
  }

  @override
  void dispose() {
    _at.dispose();
    _lift.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant GlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && _over == null) {
      _glideTo(widget.selectedIndex);
    }
  }

  double get _slot => (_width - widget.gap) / widget.items.length;

  /// The middle of tab [i], in pixels from the bar's start.
  double _middleOf(int i) =>
      _slot * (i + 0.5) + (i * 2 >= widget.items.length ? widget.gap : 0);

  int _nearest(double x) {
    var best = 0;
    for (var i = 1; i < widget.items.length; i++) {
      if ((_middleOf(i) - x).abs() < (_middleOf(best) - x).abs()) best = i;
    }
    return best;
  }

  Future<void> _glideTo(int i, {double velocity = 0}) async {
    final target = _middleOf(i) / _width;
    if (motionOff(context)) {
      _lift.value = 0;
      _at.value = target;
      return;
    }
    _lift.forward();
    try {
      await _at
          .animateWith(SpringSimulation(
            _spring,
            _at.value,
            target,
            velocity / _width,
            tolerance: const Tolerance(distance: 0.0005, velocity: 0.01),
          ))
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    _at.value = target;
    if (_over == null) _lift.reverse();
  }

  double _fromStart(BuildContext context, double dx) =>
      Directionality.of(context) == TextDirection.rtl ? _width - dx : dx;

  void _slideTo(double x) {
    final middle = x.clamp(_middleOf(0), _middleOf(widget.items.length - 1));
    _at.value = middle / _width;
    final over = _nearest(middle);
    if (over != _over) {
      if (_over != null) Haptics.tick();
      setState(() => _over = over);
    }
  }

  void _onSlideStart(BuildContext context, DragStartDetails details) {
    _at.stop();
    if (!motionOff(context)) _lift.forward();
    _slideTo(_fromStart(context, details.localPosition.dx));
  }

  void _letGo({double velocity = 0}) {
    final over = _over;
    if (over == null) return;
    setState(() => _over = null);
    if (over != widget.selectedIndex) widget.onSelected(over);
    _glideTo(over, velocity: velocity);
  }

  void _onSlideCancel() {
    if (_over == null) return;
    setState(() => _over = null);
    _glideTo(widget.selectedIndex);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final resized = size.width != _width;
          _width = size.width;
          // Placed without a glide the first time, and when the phone turns.
          if (resized && _over == null) {
            final target = _middleOf(widget.selectedIndex) / _width;
            _at.stop();
            _at.value = target;
          }
          return GestureDetector(
            onHorizontalDragStart: (d) => _onSlideStart(context, d),
            onHorizontalDragUpdate: (d) =>
                _slideTo(_fromStart(context, d.localPosition.dx)),
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              _letGo(
                velocity:
                    Directionality.of(context) == TextDirection.rtl ? -v : v,
              );
            },
            onHorizontalDragCancel: _onSlideCancel,
            child: Stack(
              children: [
                Positioned.fill(
                  child: _NavRow(
                    items: widget.items,
                    gap: widget.gap,
                    isLit: (i) => i == widget.selectedIndex,
                    onTap: widget.onSelected,
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ExcludeSemantics(child: _lens(context, size)),
                  ),
                ),
              ],
            ),
          );
        },
      );

  Widget _lens(BuildContext context, Size size) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final accent = Theme.of(context).colorScheme.primary;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return AnimatedBuilder(
      animation: Listenable.merge([_at, _lift]),
      builder: (context, everythingLit) {
        final lift = Curves.easeOut.transform(_lift.value);
        // Stretched along its way while it is fast, like a drop.
        final speed = _over == null ? (_at.velocity.abs() / 5).clamp(0.0, 1.0) : 0.0;
        final width = math.min(_slot - 10, 92.0) * (1 + 0.08 * lift + 0.22 * speed);
        final height = (size.height - 14) * (1 - 0.1 * speed);
        final x = _at.value * size.width;
        final centre = Offset(rtl ? size.width - x : x, size.height / 2);
        final box = Rect.fromCenter(center: centre, width: width, height: height);
        final radius = BorderRadius.circular(height / 2);
        final zoom = 1 + 0.24 * lift;
        return Stack(
          children: [
            Positioned.fromRect(
              rect: box,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: radius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: (isDark ? 0.35 : 0.08) + 0.08 * lift,
                      ),
                      blurRadius: 6 + 8 * lift,
                      offset: Offset(0, 1 + 2 * lift),
                    ),
                  ],
                ),
                child: CustomPaint(
                  foregroundPainter: _GlassPainter(
                    accent: accent,
                    isDark: isDark,
                    lift: lift,
                  ),
                  child: ClipRRect(
                    borderRadius: radius,
                    // The whole bar once more, lit and enlarged around the
                    // middle of the lens.
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: size.width,
                      maxWidth: size.width,
                      minHeight: size.height,
                      maxHeight: size.height,
                      child: Transform.translate(
                        offset: -box.topLeft,
                        child: Transform.scale(
                          scale: zoom,
                          origin: centre - size.center(Offset.zero),
                          child: everythingLit,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: _NavRow(
        items: widget.items,
        gap: widget.gap,
        isLit: (_) => true,
      ),
    );
  }
}

/// The glass itself: a breath of colour, light caught by the upper edge and
/// a rim that is brightest at two opposite corners.
class _GlassPainter extends CustomPainter {
  final Color accent;
  final bool isDark;
  final double lift;

  const _GlassPainter({
    required this.accent,
    required this.isDark,
    required this.lift,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(box, Radius.circular(size.height / 2));
    canvas
      ..drawRRect(
        shape,
        Paint()..color = accent.withValues(alpha: isDark ? 0.10 : 0.07),
      )
      ..drawRRect(
        shape,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: (isDark ? 0.10 : 0.35) + 0.06 * lift),
              Colors.white.withValues(alpha: 0),
            ],
            stops: const [0, 0.22],
          ).createShader(box),
      );
    final rim = shape.deflate(0.6);
    final glint = isDark ? Colors.white : accent;
    canvas.drawRRect(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            glint.withValues(alpha: 0.45 + 0.25 * lift),
            glint.withValues(alpha: 0.08),
            glint.withValues(alpha: 0.30 + 0.25 * lift),
          ],
        ).createShader(box),
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.accent != accent || old.isDark != isDark || old.lift != lift;
}

class _NavRow extends StatelessWidget {
  final List<GlassNavItem> items;
  final double gap;
  final bool Function(int i) isLit;
  final ValueChanged<int>? onTap;

  const _NavRow({
    required this.items,
    required this.gap,
    required this.isLit,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => Row(
        children: [
          for (final (i, item) in items.indexed) ...[
            if (i * 2 == items.length) SizedBox(width: gap),
            Expanded(child: _item(context, i, item)),
          ],
        ],
      );

  Widget _item(BuildContext context, int i, GlassNavItem item) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final lit = isLit(i);
    final color =
        lit ? Theme.of(context).colorScheme.primary : palette.textMuted;
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.leading == null)
            Icon(lit ? item.selectedIcon : item.icon, color: color, size: 26)
          else
            // A ring in the tab colour marks the picture as selected.
            Container(
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: lit ? color : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: item.leading,
            ),
          const SizedBox(height: 3),
          Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
          ),
        ],
      ),
    );
    final onTap = this.onTap;
    if (onTap == null) return content;
    return Semantics(
      identifier: item.id,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => onTap(i),
        child: content,
      ),
    );
  }
}
