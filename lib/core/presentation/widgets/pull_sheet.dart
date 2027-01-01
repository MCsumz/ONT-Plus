import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';

/// A sheet from below that can be pulled down to close wherever one touches it, also
/// on a list in it: as soon as that is at its top. With `showModalBottomSheet` the
/// list keeps the finger, and only the handle is left.
///
/// Without a [handle] it can be pulled just the same. One that is not [tall] takes
/// up no more than about half of the screen.
Future<T?> showPullSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool handle = true,
  bool tall = true,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: tall,
  useSafeArea: true,
  // All of that is done by [PullSheet].
  enableDrag: false,
  showDragHandle: false,
  backgroundColor: Colors.transparent,
  elevation: 0,
  builder: (context) => PullSheet(
    handle: handle,
    child: Builder(builder: builder),
  ),
);

/// What [showPullSheet] shows: the sheet itself, with its handle if it has one.
class PullSheet extends StatefulWidget {
  const PullSheet({super.key, required this.child, this.handle = true});
  final Widget child;
  final bool handle;

  @override
  State<PullSheet> createState() => _PullSheetState();
}

class _PullSheetState extends State<PullSheet>
    with SingleTickerProviderStateMixin {
  /// How far it is pulled down.
  late final _pulled = AnimationController.unbounded(vsync: this, value: 0);

  /// Whether the finger on a list went down while that was at its top. One that
  /// scrolls up to there does not go on to close the sheet.
  bool _fromTop = false;
  bool _closing = false;

  static const _flick = 700.0;

  @override
  void dispose() {
    _pulled.dispose();
    super.dispose();
  }

  /// Gives back what the sheet did not need of it.
  double _pull(double delta) {
    if (_closing) return 0;
    final to = math.max(0.0, _pulled.value + delta);
    final rest = delta - (to - _pulled.value);
    _pulled.value = to;
    return rest;
  }

  Future<void> _letGo(double velocity) async {
    if (_closing || _pulled.value == 0) return;
    final height = context.size?.height ?? 0;
    final closes =
        velocity > _flick ||
        velocity > -_flick && _pulled.value > math.min(height / 3, 220);
    if (closes) {
      _closing = true;
      final route = ModalRoute.of(context);
      await Navigator.of(context).maybePop();
      if (!mounted || !(route?.isCurrent ?? false)) return;
      // Someone wants it to stay.
      _closing = false;
    }
    if (motionOff(context)) {
      _pulled.value = 0;
    } else {
      _pulled
          .animateTo(
            0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          )
          .ignore();
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollStartNotification) {
      _fromTop =
          n.dragDetails != null &&
          n.metrics.pixels <= n.metrics.minScrollExtent;
    } else if (n is ScrollEndNotification) {
      _letGo(n.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheet = theme.bottomSheetTheme;
    final scheme = theme.colorScheme;
    final lists = ScrollConfiguration.of(context);
    return AnimatedBuilder(
      animation: _pulled,
      builder: (context, child) =>
          Transform.translate(offset: Offset(0, _pulled.value), child: child),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onVerticalDragUpdate: (d) => _pull(d.primaryDelta!),
        onVerticalDragEnd: (d) => _letGo(d.primaryVelocity!),
        onVerticalDragCancel: () => _letGo(0),
        child: Material(
          color:
              sheet.modalBackgroundColor ??
              sheet.backgroundColor ??
              scheme.surfaceContainerLow,
          shape:
              sheet.shape ??
              const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.handle)
                Semantics(
                  button: true,
                  label: MaterialLocalizations.of(
                    context,
                  ).modalBarrierDismissLabel,
                  onTap: () => Navigator.of(context).maybePop(),
                  child: SizedBox(
                    height: kMinInteractiveDimension,
                    child: Center(
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color:
                              sheet.dragHandleColor ?? scheme.onSurfaceVariant,
                          shape: const StadiumBorder(),
                        ),
                        child: SizedBox.fromSize(
                          size: sheet.dragHandleSize ?? const Size(32, 4),
                        ),
                      ),
                    ),
                  ),
                ),
              Flexible(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: ScrollConfiguration(
                    behavior: lists.copyWith(
                      physics: _PullPhysics(
                        this,
                        parent: lists.getScrollPhysics(context),
                      ),
                    ),
                    child: widget.child,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A list at its top hands what pulls it further down on to the sheet.
class _PullPhysics extends ScrollPhysics {
  const _PullPhysics(this.sheet, {super.parent});
  final _PullSheetState sheet;

  @override
  _PullPhysics applyTo(ScrollPhysics? ancestor) =>
      _PullPhysics(sheet, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final top = position.pixels <= position.minScrollExtent;
    if (position.axis == Axis.vertical &&
        sheet._fromTop &&
        top &&
        (offset > 0 || sheet._pulled.value > 0)) {
      offset = sheet._pull(offset);
      if (offset == 0) return 0;
    }
    return super.applyPhysicsToUserOffset(position, offset);
  }

  /// No bouncing at the top: there the sheet moves.
  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    final top = position.minScrollExtent;
    if (position.axis == Axis.vertical &&
        value < top &&
        value < position.pixels) {
      return value - math.min(position.pixels, top);
    }
    return super.applyBoundaryConditions(position, value);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) => position.axis == Axis.vertical && sheet._pulled.value > 0
      ? null
      : super.createBallisticSimulation(position, velocity);
}
