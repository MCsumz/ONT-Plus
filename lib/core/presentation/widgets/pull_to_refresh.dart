import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/utils/haptics.dart';

/// Pull to refresh that can be taken back. It looks like Flutter's
/// [RefreshIndicator], which locks in once pulled far enough; this one
/// follows the finger both ways, and only what it is let go at counts.
/// Pushing up while [onRefresh] runs puts the indicator away.
class PullToRefresh extends StatefulWidget {
  /// Runs the refresh. The refresh itself goes on when its indicator is put
  /// away; [PullToRefreshRun.dismissed] then tells not to report on it.
  final Future<void> Function(PullToRefreshRun run) onRefresh;
  final bool Function() isEnabled;
  final Widget child;

  const PullToRefresh({
    super.key,
    required this.onRefresh,
    required this.isEnabled,
    required this.child,
  });

  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

/// One refresh, from letting go to its end.
class PullToRefreshRun {
  bool _dismissed = false;

  /// The indicator was pushed away while it ran.
  bool get dismissed => _dismissed;
}

class _PullToRefreshState extends State<PullToRefresh>
    with SingleTickerProviderStateMixin {
  /// Where the indicator rests while refreshing, as a part of the full pull.
  static const _rest = 1 / 1.5;

  /// Let go beyond this, it refreshes.
  static const _enough = 0.9;

  /// Pushed up this far, a running refresh's indicator goes away.
  static const _pushAway = 48.0;

  /// How far it is pulled, 0 to 1.
  late final AnimationController _pull;

  /// The finger's way down in pixels while it pulls; null otherwise.
  double? _dragged;
  double _pushed = 0;
  bool _armed = false;
  PullToRefreshRun? _run;

  @override
  void initState() {
    super.initState();
    _pull = AnimationController(vsync: this);
  }

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axisDirection != AxisDirection.down) {
      return false;
    }
    final (double moved, bool byFinger) = switch (notification) {
      ScrollUpdateNotification(:final scrollDelta, :final dragDetails) => (
          scrollDelta ?? 0,
          dragDetails != null,
        ),
      OverscrollNotification(:final overscroll, :final dragDetails) => (
          overscroll,
          dragDetails != null,
        ),
      _ => (0, true),
    };
    if (_run != null) {
      _onScrollWhileRunning(notification, moved, byFinger);
      return false;
    }
    if (_dragged == null) {
      if (notification is ScrollStartNotification &&
          notification.dragDetails != null &&
          notification.metrics.extentBefore == 0 &&
          widget.isEnabled()) {
        _pull.stop();
        _dragged = 0;
        _armed = false;
      }
      return false;
    }
    // Let go: the page stops, or moves on its own.
    if (notification is ScrollEndNotification || !byFinger) {
      _letGo();
      return false;
    }
    if (moved == 0) return false;
    final full = notification.metrics.viewportDimension * 0.25;
    // No further than a full pull, so that pushing back shows at once.
    final dragged = (_dragged! - moved).clamp(0.0, full);
    _dragged = dragged;
    _pull.value = dragged / full;
    final armed = _pull.value >= _enough;
    if (armed != _armed) {
      _armed = armed;
      Haptics.tick();
    }
    return false;
  }

  void _onScrollWhileRunning(
    ScrollNotification notification,
    double moved,
    bool byFinger,
  ) {
    if (notification is ScrollEndNotification) {
      _pushed = 0;
      _settle(_rest);
    } else if (byFinger && moved != 0) {
      _pushed = math.max(0, _pushed + moved);
      _pull.value = _rest * (1 - 0.6 * (_pushed / _pushAway).clamp(0, 1));
      if (_pushed >= _pushAway) {
        _run!._dismissed = true;
        _run = null;
        _settle(0);
      }
    }
  }

  void _letGo() {
    _dragged = null;
    if (_armed) {
      _armed = false;
      unawaited(_refresh());
    } else {
      _settle(0);
    }
  }

  Future<void> _refresh() async {
    final run = _run = PullToRefreshRun();
    _pushed = 0;
    _settle(_rest);
    try {
      await widget.onRefresh(run);
    } finally {
      if (mounted && identical(_run, run)) {
        _run = null;
        _settle(0);
      }
    }
  }

  void _settle(double to) {
    if (_pull.value == to) {
      // Still shown as running or not, which has changed.
      setState(() {});
      return;
    }
    setState(() {});
    _pull.animateTo(
      to,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: (notification) {
          // The page's own stretch, as long as this shows instead.
          if (notification.depth == 0 &&
              notification.leading &&
              _dragged != null) {
            notification.disallowIndicator();
          }
          return false;
        },
        child: Stack(
          children: [
            widget.child,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _pull,
                  builder: (context, _) {
                    final pull = _pull.value;
                    if (pull <= 0) return const SizedBox.shrink();
                    final shown = (pull / _rest).clamp(0.0, 1.0);
                    return ClipRect(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        heightFactor: pull * 1.5,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 40),
                          child: RefreshProgressIndicator(
                            semanticsLabel: MaterialLocalizations.of(context)
                                .refreshIndicatorSemanticLabel,
                            value: _run != null
                                ? null
                                : 0.8 * (pull / _enough).clamp(0.0, 1.0),
                            valueColor: AlwaysStoppedAnimation(
                              color.withValues(alpha: shown),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
