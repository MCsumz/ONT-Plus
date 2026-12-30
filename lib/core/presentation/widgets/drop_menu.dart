import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

/// Opens [builder]'s menu out of the round button at [button]: a drop rises
/// from it, lets go and spreads into the panel, while the button's plus turns
/// into a cross that closes it. A tap beside it, a swipe down or the back
/// button close it too.
Future<T?> showDropMenu<T>({
  required BuildContext context,
  required Rect button,
  required WidgetBuilder builder,
}) => Navigator.of(context).push(
  _DropRoute<T>(
    button: button,
    builder: builder,
    still: motionOff(context),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  ),
);

/// Between the menu and the screen's edges, and the button below it.
const _margin = 12.0;
const _radius = Dimens.radiusXL;

class _DropRoute<T> extends PopupRoute<T> {
  final Rect button;
  final WidgetBuilder builder;
  final bool still;

  _DropRoute({
    required this.button,
    required this.builder,
    required this.still,
    required this.barrierLabel,
  });

  @override
  final String barrierLabel;

  @override
  Color get barrierColor => Colors.black45;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration =>
      still ? Duration.zero : const Duration(milliseconds: 460);

  @override
  Duration get reverseTransitionDuration =>
      still ? Duration.zero : const Duration(milliseconds: 280);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _DropMenu(route: this, animation: animation);

  /// A finger pulls it down, [by] of the way.
  void pull(double by) => controller?.value -= by;

  void letGo({required bool close}) {
    if (close) {
      navigator?.pop();
    } else {
      controller?.forward();
    }
  }
}

class _DropMenu extends StatelessWidget {
  final _DropRoute<dynamic> route;
  final Animation<double> animation;

  const _DropMenu({required this.route, required this.animation});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final button = route.button;
    final surface = theme.bottomSheetTheme.backgroundColor ??
        theme.colorScheme.surface;
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: safe.top + _margin,
              height: button.top - _margin - safe.top - _margin,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _margin),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: _panel(context, surface),
                  ),
                ),
              ),
            ),
            Positioned.fromRect(
              rect: button,
              child: _CloseButton(animation: animation),
            ),
          ],
        ),
    );
  }

  Widget _panel(BuildContext context, Color surface) {
    final accent = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      onVerticalDragUpdate: (details) =>
          route.pull((details.primaryDelta ?? 0) / 500),
      onVerticalDragEnd: (details) => route.letGo(
        close: (details.primaryVelocity ?? 0) > 500 || animation.value < 0.75,
      ),
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, child) => PhysicalShape(
          clipper: _DropClipper(animation.value, route.button.width),
          clipBehavior: Clip.antiAlias,
          elevation: 8,
          color: Color.lerp(
            accent,
            surface,
            const Interval(0.12, 0.42).transform(animation.value),
          )!,
          shadowColor: Colors.black54,
          child: child,
        ),
        child: FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: const Interval(0.36, 0.72),
          ),
          child: Material(
            type: MaterialType.transparency,
            // Its own bottom edge is not the screen's.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              removeBottom: true,
              child: Builder(builder: route.builder),
            ),
          ),
        ),
      ),
    );
  }
}

/// The menu's shape on its way out of the button: it hangs together with it
/// by a neck, which gets thin and breaks.
class _DropClipper extends CustomClipper<Path> {
  final double t;
  final double button;

  const _DropClipper(this.t, this.button);

  @override
  Path getClip(Size size) {
    final whole = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(_radius),
    );
    if (t >= 1) return Path()..addRRect(whole);
    final half = button / 2;
    final foot = Offset(size.width / 2, size.height + _margin + half);
    // Up out of the button first, then to all sides.
    final rise = Curves.easeOutCubic.transform((t / 0.45).clamp(0.0, 1.0));
    final spread = Curves.easeInOutCubicEmphasized
        .transform(((t - 0.12) / 0.88).clamp(0.0, 1.0));
    final drop = Rect.fromCircle(
      center: Offset(
        foot.dx,
        ui.lerpDouble(foot.dy, size.height - half, rise)!,
      ),
      radius: half,
    );
    final box = Rect.fromLTRB(
      ui.lerpDouble(drop.left, 0, spread)!,
      ui.lerpDouble(drop.top, 0, spread)!,
      ui.lerpDouble(drop.right, size.width, spread)!,
      ui.lerpDouble(drop.bottom, size.height, spread)!,
    );
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          box,
          Radius.circular(
            // Stays round for as long as it can.
            ui.lerpDouble(
              box.shortestSide / 2,
              _radius,
              Curves.easeOut.transform(spread),
            )!,
          ),
        ),
      );
    // The neck.
    final thin = ((t - 0.1) / 0.4).clamp(0.0, 1.0);
    if (thin < 1) {
      final wide = half * 0.92;
      final waist = wide * (1 - thin);
      final top = box.bottom - half * 0.5;
      final middle = (top + foot.dy) / 2;
      path.addPath(
        Path()
          ..moveTo(foot.dx - wide, foot.dy)
          ..quadraticBezierTo(foot.dx - waist, middle, foot.dx - wide, top)
          ..lineTo(foot.dx + wide, top)
          ..quadraticBezierTo(foot.dx + waist, middle, foot.dx + wide, foot.dy)
          ..close(),
        Offset.zero,
      );
    }
    return path;
  }

  @override
  bool shouldReclip(_DropClipper old) => old.t != t || old.button != button;
}

/// Lies over the button that opened the menu.
class _CloseButton extends StatelessWidget {
  final Animation<double> animation;

  const _CloseButton({required this.animation});

  @override
  Widget build(BuildContext context) => Semantics(
        identifier: 'add-menu-close',
        child: FloatingActionButton(
          heroTag: null,
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => Navigator.of(context).maybePop(),
          child: RotationTransition(
            turns: animation.drive(
              Tween(begin: 0.0, end: 0.125)
                  .chain(CurveTween(curve: Curves.easeOutBack)),
            ),
            child: const Icon(Icons.add, size: 30),
          ),
        ),
      );
}
