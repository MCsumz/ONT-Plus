import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';

/// Lets the pages of [SlidingTabs] follow the finger that slides the lens of
/// the bar below them.
class TabDrag extends ChangeNotifier {
  /// Where the finger is, in pages; null when there is none.
  double? get at => _at;
  double? _at;

  /// The page it was let go over.
  int get to => _to;
  int _to = 0;

  void move(double at) {
    _at = at;
    notifyListeners();
  }

  void release(int to) {
    if (_at == null) return;
    _at = null;
    _to = to;
    notifyListeners();
  }
}

/// Shows one of [children] and keeps the others alive, like an
/// [IndexedStack]. When [index] changes the old page slides out as the new
/// one slides in, from the side its tab lies on; with [drag] they also
/// follow a finger.
class SlidingTabs extends StatefulWidget {
  final int index;
  final TabDrag? drag;
  final List<Widget> children;

  const SlidingTabs({
    super.key,
    required this.index,
    this.drag,
    required this.children,
  });

  @override
  State<SlidingTabs> createState() => _SlidingTabsState();
}

class _SlidingTabsState extends State<SlidingTabs>
    with SingleTickerProviderStateMixin {
  /// Between the two pages in view: 0 shows all of [_first], 1 all of
  /// [_second]. At rest both are the same page.
  late final AnimationController _part = AnimationController(vsync: this);
  late int _first = widget.index;
  late int _second = widget.index;
  late int _target = widget.index;

  @override
  void initState() {
    super.initState();
    widget.drag?.addListener(_onDrag);
  }

  @override
  void didUpdateWidget(covariant SlidingTabs old) {
    super.didUpdateWidget(old);
    if (old.drag != widget.drag) {
      old.drag?.removeListener(_onDrag);
      widget.drag?.addListener(_onDrag);
    }
    if (widget.index == _target || widget.drag?.at != null) return;
    // Straight there, past the pages in between.
    final from = _part.value < 0.5 ? _first : _second;
    _target = widget.index;
    if (_target != _first && _target != _second) {
      _first = math.min(from, _target);
      _second = math.max(from, _target);
      _part.value = from == _first ? 0 : 1;
    }
    _settle(const Duration(milliseconds: 340), Curves.easeInOutCubic);
  }

  @override
  void dispose() {
    widget.drag?.removeListener(_onDrag);
    _part.dispose();
    super.dispose();
  }

  void _onDrag() {
    final at = widget.drag!.at;
    if (at == null) {
      setState(() {
        _target = widget.drag!.to;
        // Flung past the page beside it, which makes room for the target.
        if (_target > _second) _second = _target;
        if (_target < _first) _first = _target;
        _settle(const Duration(milliseconds: 300), Curves.easeOutCubic);
      });
      return;
    }
    final last = widget.children.length - 1;
    final place = at.clamp(0.0, last.toDouble());
    if (_first == _second && place == _first) return;
    // Right on a page the two in view stay as they are.
    final first = _second - _first == 1 && place == _second
        ? _first
        : math.min(place.floor(), last - 1);
    if (first != _first || first + 1 != _second) {
      setState(() {
        _first = first;
        _second = first + 1;
      });
    }
    _part.value = place - _first;
  }

  /// Call only from [setState] or before building.
  void _settle(Duration duration, Curve curve) {
    void rest() => _first = _second = _target;

    final end = _target == _first ? 0.0 : 1.0;
    if (motionOff(context) || _first == _second || _part.value == end) {
      _part.stop();
      rest();
      return;
    }
    _part.animateTo(end, duration: duration, curve: curve).then((_) {
      if (mounted) setState(rest);
    });
  }

  /// Where page [i] is, in page widths from its place.
  double _offsetOf(int i) {
    if (_first == _second) return 0;
    return i == _first ? -_part.value : 1 - _part.value;
  }

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final (i, page) in widget.children.indexed)
              Visibility(
                visible: i == _first || i == _second,
                maintainState: true,
                maintainAnimation: true,
                child: IgnorePointer(
                  ignoring: i != _target,
                  child: ExcludeSemantics(
                    excluding: i != _target,
                    child: AnimatedBuilder(
                      animation: _part,
                      builder: (context, child) => FractionalTranslation(
                        // Mirrored with the tabs for right-to-left scripts.
                        translation: Offset(
                          Directionality.of(context) == TextDirection.rtl
                              ? -_offsetOf(i)
                              : _offsetOf(i),
                          0,
                        ),
                        child: child,
                      ),
                      // Keeps the page's own paint while it moves.
                      child: RepaintBoundary(child: page),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}
