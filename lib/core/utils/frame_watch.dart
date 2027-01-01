import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

/// Notes in the log how smoothly each screen ran: how many frames missed the
/// display's pace, and whether building or drawing them took too long. This
/// is what tells a slow screen on one phone from a slow phone.
class FrameWatch extends NavigatorObserver {
  static final FrameWatch instance = FrameWatch();
  static final _log = Logger('Frames');

  /// Fewer than this say nothing about a screen.
  static const _enough = 120;
  static const _most = 6000;

  final _screens = <Route<dynamic>>[];
  String _tab = 'Home';

  /// By screen. One with few frames so far waits until it is shown again.
  final _seen = <String, _Frames>{};

  void start() {
    SchedulerBinding.instance.addTimingsCallback(
      (timings) => add(timings, _refreshRate),
    );
    // Before the pause, at which the log is written down.
    AppLifecycleListener(onHide: report);
  }

  double get _refreshRate {
    final views = PlatformDispatcher.instance.views;
    final rate = views.isEmpty ? 0.0 : views.first.display.refreshRate;
    return rate > 0 ? rate : 60;
  }

  /// The tab the main screen shows.
  set tab(String name) {
    if (name == _tab) return;
    report();
    _tab = name;
  }

  String get _screen {
    final name = _screens.isEmpty ? null : _screens.last.settings.name;
    return _screens.length < 2 ? '$_tab tab' : name ?? 'a screen';
  }

  double _rate = 60;

  void add(List<FrameTiming> timings, double refreshRate) {
    _rate = refreshRate;
    final budget = 1000000 / refreshRate;
    final frames = _seen[_screen] ??= _Frames();
    for (final timing in timings) {
      final build = timing.buildDuration.inMicroseconds;
      final draw = timing.rasterDuration.inMicroseconds;
      frames.build.add(build);
      frames.draw.add(draw);
      if (math.max(build, draw) > budget) frames.late++;
    }
    if (frames.build.length >= _most) report();
  }

  /// Writes down the frames of each screen that has enough of them.
  void report() {
    _seen.removeWhere((screen, seen) {
      final frames = seen.build.length;
      if (frames < _enough) return false;
      final share = (100 * seen.late / frames).toStringAsFixed(1);
      _log.info(
        '$screen: $frames frames at ${_rate.round()} Hz, ${seen.late} late '
        '($share %), build ${_of(seen.build)}, draw ${_of(seen.draw)}',
      );
      return true;
    });
  }

  /// "2.1 ms, slowest 1 % 9.0, worst 14.2": a typical frame and the bad ones.
  static String _of(List<int> micros) {
    final sorted = [...micros]..sort();
    String ms(int i) => (sorted[i] / 1000).toStringAsFixed(1);
    return '${ms(sorted.length ~/ 2)} ms, slowest 1 % '
        '${ms(sorted.length * 99 ~/ 100)}, worst ${ms(sorted.length - 1)}';
  }

  // Sheets and dialogs count as the screen below them.

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return;
    report();
    _screens.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _leave(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _leave(route);

  void _leave(Route<dynamic> route) {
    if (route is! PageRoute) return;
    report();
    _screens.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    report();
    _screens.remove(oldRoute);
    if (newRoute is PageRoute) _screens.add(newRoute);
  }
}

class _Frames {
  final build = <int>[];
  final draw = <int>[];
  int late = 0;
}
