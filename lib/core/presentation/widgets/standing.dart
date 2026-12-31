import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'package:opennutritracker/core/presentation/widgets/motion.dart';

// Motion that never ends is what costs battery and smoothness: an ordinary
// ticker makes a 120 Hz phone draw 120 times a second for as long as the
// page is open. Here there is a gap between two pictures, and what cannot be
// seen stands still.
// From Cycle Tracker (github.com/MCsumz/cycle-tracker), by the same author.

/// Runs [onTime] with the time of the frame while it can be seen.
class _Pace {
  _Pace(this.gap, this.isInView, this.onTime);

  static const _lookAgain = Duration(milliseconds: 400);

  final Duration gap;
  final bool Function() isInView;
  final void Function(Duration now) onTime;
  bool _on = false;
  Timer? _wait;
  int? _frame;

  set on(bool on) {
    if (on == _on) return;
    _on = on;
    on ? _next() : _stop();
  }

  void _next() =>
      _frame = SchedulerBinding.instance.scheduleFrameCallback((now) {
        _frame = null;
        final seen = isInView();
        if (seen) onTime(now);
        _wait = Timer(seen ? gap : _lookAgain, _next);
      });

  void _stop() {
    _wait?.cancel();
    if (_frame case final frame?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
      _frame = null;
    }
  }

  void dispose() => _stop();
}

/// Whether any of it lies in the visible part of its list.
bool inView(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return false;
  final viewport = RenderAbstractViewport.maybeOf(box);
  if (viewport is! RenderBox) return true;
  final view = viewport as RenderBox;
  final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
  return top < view.size.height && top + box.size.height > 0;
}

/// Its tab is open, no page lies over it, and animations are on.
bool _mayMove(BuildContext context) =>
    TickerMode.valuesOf(context).enabled &&
    Visibility.of(context) &&
    !motionOff(context);

/// Gives its [builder] a slow breath to glow with: 0 to 1, over and over
/// without a stop, so 1 has to look like 0. It holds its breath where it
/// cannot be seen, and stays at 0 with animations off.
class Breathing extends StatefulWidget {
  final Widget Function(BuildContext context, Animation<double> breath) builder;
  final Duration length;

  /// The least time between two pictures: 10 ms make 60 a second at most.
  final Duration gap;

  const Breathing({
    super.key,
    required this.builder,
    this.length = const Duration(milliseconds: 3400),
    this.gap = const Duration(milliseconds: 10),
  });

  @override
  State<Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<Breathing>
    with SingleTickerProviderStateMixin {
  /// Never runs by itself, it only carries the value.
  late final _breath = AnimationController(vsync: this);
  late final _pace = _Pace(widget.gap, () => inView(context), _onTime);
  Duration? _last;

  void _onTime(Duration now) {
    // After a while out of view it goes on where it was, without a jump.
    final passed = min(
      (now - (_last ?? now)).inMicroseconds,
      const Duration(milliseconds: 100).inMicroseconds,
    );
    _last = now;
    _breath.value = (_breath.value + passed / widget.length.inMicroseconds) % 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on = _mayMove(context);
    if (!on) {
      _last = null;
      _breath.value = 0;
    }
    _pace.on = on;
  }

  @override
  void dispose() {
    _pace.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _breath);
}
