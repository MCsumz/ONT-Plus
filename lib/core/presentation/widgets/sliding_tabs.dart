import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';

/// Lets the pages of [SlidingTabs] and the lens of the bar below them move
/// together: the pages follow a finger on the lens, and the lens follows the
/// pages when they travel to a tapped tab.
class TabDrag extends ChangeNotifier {
  /// Where the finger is, in pages; null when there is none.
  double? get at => _at;
  double? _at;

  /// The page it was let go over.
  int get to => _to;
  int _to = 0;

  /// Where the pages are while they travel to a tapped tab past others, in
  /// pages; null otherwise. The lens moves at the same pace.
  final passing = ValueNotifier<double?>(null);

  /// Where the pages are, in pages. Does not tell when it changes.
  double get pages => _pages;
  double _pages = 0;

  /// Whether the way to a tapped tab leads past others, so that [passing]
  /// will tell where the pages are.
  bool passesOthers(int to) => (to - _pages).abs() >= 2;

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

  @override
  void dispose() {
    passing.dispose();
    super.dispose();
  }
}

/// Shows one of [children] and keeps the others alive, like an
/// [IndexedStack]. When [index] changes the old page slides out as the new
/// one slides in, from the side its tab lies on, and the pages in between
/// pass by on the way. With [drag] they also follow a finger.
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
  /// Where the pages are, in pages. In between, two are in view.
  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  )..addListener(_onMove);
  late int _target = widget.index;

  /// Pages that only pass by on the way. They show their content at once,
  /// without playing their own animations.
  final _passed = <int>{};

  /// With animations off the target holds at once; see [_settle].
  bool _jump = false;

  /// One per page, told each time that page is opened anew.
  late final List<ValueNotifier<int>> _visits = [
    for (final _ in widget.children) ValueNotifier(0),
  ];

  void _visit(int page) {
    if (page >= 0 && page < _visits.length) _visits[page].value++;
  }

  double get _at => _jump ? _target.toDouble() : _pos.value;

  int get _last => widget.children.length - 1;

  @override
  void initState() {
    super.initState();
    widget.drag?.addListener(_onDrag);
    widget.drag?._pages = _at;
  }

  @override
  void didUpdateWidget(covariant SlidingTabs old) {
    super.didUpdateWidget(old);
    if (old.drag != widget.drag) {
      old.drag?.removeListener(_onDrag);
      widget.drag?.addListener(_onDrag);
      widget.drag?._pages = _at;
    }
    if (widget.index == _target || widget.drag?.at != null) return;
    _target = widget.index;
    _visit(_target);
    _settle(tapped: true);
  }

  @override
  void dispose() {
    widget.drag?.removeListener(_onDrag);
    _pos.dispose();
    for (final visits in _visits) {
      visits.dispose();
    }
    super.dispose();
  }

  void _onMove() {
    final drag = widget.drag;
    drag?._pages = _pos.value;
    if (_passed.isNotEmpty && drag?.at == null) {
      drag?.passing.value = _pos.value;
    }
  }

  void _onDrag() {
    final drag = widget.drag!;
    final at = drag.at;
    if (at == null) {
      setState(() {
        if (drag.to != _target) _visit(drag.to);
        _target = drag.to;
        _settle(tapped: false);
      });
      return;
    }
    if (_passed.isNotEmpty) {
      setState(_passed.clear);
      drag.passing.value = null;
    }
    _jump = false;
    _pos.value = at.clamp(0.0, _last.toDouble());
  }

  /// On to [_target]. Call only from [setState] or before building.
  void _settle({required bool tapped}) {
    final from = _pos.value;
    final way = (_target - from).abs();
    if (motionOff(context) || way == 0) {
      _pos.stop();
      _passed.clear();
      // Set now, the value would report itself in the middle of a build.
      _jump = way != 0;
      widget.drag?._pages = _at;
      return;
    }
    _jump = false;
    _passed.clear();
    for (var i = math.min(from, _target).floor();
        i <= math.max(from, _target).ceil();
        i++) {
      // What is already in view and the target itself do not just pass.
      if (i != _target && (i - from).abs() >= 1) _passed.add(i);
    }
    // Each page further gets a little more time.
    final more = Duration(milliseconds: (170 * math.max(0, way - 1)).round());
    _pos
        .animateTo(
          _target.toDouble(),
          duration: Duration(milliseconds: tapped ? 340 : 300) + more,
          curve: !tapped
              ? Curves.easeOutCubic
              : way > 1
              ? Curves.easeInOutSine
              : Curves.easeInOutCubic,
        )
        .then((_) {
          if (!mounted) return;
          setState(_passed.clear);
          widget.drag?.passing.value = null;
        });
  }

  Widget _page(BuildContext context, int i, Widget page) {
    final noMotion = motionOff(context);
    return AnimatedBuilder(
      animation: _pos,
      builder: (context, child) {
        final off = i - _at;
        return Visibility(
          visible: off.abs() < 1,
          maintainState: true,
          maintainAnimation: true,
          child: FractionalTranslation(
            // Mirrored with the tabs for right-to-left scripts.
            translation: Offset(
              Directionality.of(context) == TextDirection.rtl ? -off : off,
              0,
            ),
            child: child,
          ),
        );
      },
      child: IgnorePointer(
        ignoring: i != _target,
        child: ExcludeSemantics(
          excluding: i != _target,
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: noMotion || _passed.contains(i)),
            child: TabVisits(
              visits: _visits[i],
              // Keeps the page's own paint while it moves.
              child: RepaintBoundary(child: page),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final (i, page) in widget.children.indexed)
              KeyedSubtree(key: ValueKey(i), child: _page(context, i, page)),
          ],
        ),
      );
}

/// Calls [onLeft] each time the page of [SlidingTabs] it is on has gone out
/// of view for another one: what it changes then is not seen changing.
/// Pages pushed on top of it do not count.
class OnTabLeft extends StatefulWidget {
  final VoidCallback onLeft;
  final Widget child;

  const OnTabLeft({super.key, required this.onLeft, required this.child});

  @override
  State<OnTabLeft> createState() => _OnTabLeftState();
}

class _OnTabLeftState extends State<OnTabLeft> {
  bool _inView = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final before = _inView;
    _inView = Visibility.of(context);
    if (before && !_inView) widget.onLeft();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
