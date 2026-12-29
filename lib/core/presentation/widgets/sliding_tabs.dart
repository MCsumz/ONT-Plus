import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';

/// Shows one of [children] and keeps the others alive, like an
/// [IndexedStack]. When [index] changes the old page slides out as the new
/// one slides in, from the side its tab lies on.
class SlidingTabs extends StatefulWidget {
  final int index;
  final List<Widget> children;

  const SlidingTabs({super.key, required this.index, required this.children});

  @override
  State<SlidingTabs> createState() => _SlidingTabsState();
}

class _SlidingTabsState extends State<SlidingTabs>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _t;

  /// The page sliding out, while it does.
  int? _leaving;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: 1,
    )..addStatusListener((status) {
        if (status.isCompleted && _leaving != null) {
          setState(() => _leaving = null);
        }
      });
    _t = CurvedAnimation(parent: _controller, curve: Curves.easeInOutCubic);
  }

  @override
  void didUpdateWidget(covariant SlidingTabs old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index || motionOff(context)) return;
    _leaving = old.index;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Where page [i] is, in page widths from its place.
  double _offsetOf(int i) {
    final leaving = _leaving;
    if (leaving == null) return 0;
    final side = widget.index > leaving ? 1 : -1;
    if (i == widget.index) return side * (1 - _t.value);
    return i == leaving ? -side * _t.value : 0;
  }

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final (i, page) in widget.children.indexed)
              Visibility(
                visible: i == widget.index || i == _leaving,
                maintainState: true,
                maintainAnimation: true,
                child: IgnorePointer(
                  ignoring: i != widget.index,
                  child: ExcludeSemantics(
                    excluding: i != widget.index,
                    child: AnimatedBuilder(
                      animation: _t,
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
