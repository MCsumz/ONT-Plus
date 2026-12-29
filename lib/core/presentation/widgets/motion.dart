import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

// The app's small animations. All of them only change how something is
// painted or how much room it takes, never what it shows, and none of them
// play with the phone's "remove animations" setting on.

/// Whether the phone asks for no animations: "remove animations" on
/// Android, "reduce motion" on an iPhone, which Flutter reports apart.
bool motionOff(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

/// What a [Reveal] shows only the first time: [group] so that a set of them
/// can be played again together, [id] within it.
typedef RevealKey = ({String group, Object id});

/// Plays once when it can actually be seen: its tab is the open one and it
/// is scrolled into view. The pages of the main screen are all built at the
/// start, so an animation that simply starts on build is over before its
/// tab is opened.
class Reveal extends StatefulWidget {
  /// Built once; the animation runs from 0 to 1 and stays there.
  final Widget Function(BuildContext context, Animation<double> t) builder;
  final Duration duration;
  final Duration delay;
  final Curve curve;

  /// Shown at once, without playing, when already played in this run of the
  /// app; null plays for every new instance.
  final RevealKey? once;

  /// Also wait until it is scrolled into view, not only for its tab.
  final bool awaitScroll;

  const Reveal({
    super.key,
    required this.builder,
    this.duration = AppMotion.durationMedium,
    this.delay = Duration.zero,
    this.curve = Curves.easeOutCubic,
    this.once,
    this.awaitScroll = true,
  });

  static final Set<RevealKey> _played = {};

  /// Lets every reveal of [group] play again when next built.
  static void replay(String group) =>
      _played.removeWhere((key) => key.group == group);

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _t;
  ScrollPosition? _position;
  bool _visible = false;
  bool _started = false;
  bool _checkPending = false;

  @override
  void initState() {
    super.initState();
    final total = widget.delay + widget.duration;
    _controller = AnimationController(vsync: this, duration: total);
    _t = CurvedAnimation(
      parent: _controller,
      curve: Interval(
        total == Duration.zero
            ? 0
            : widget.delay.inMicroseconds / total.inMicroseconds,
        1,
        curve: widget.curve,
      ),
    );
    if (widget.once != null && Reveal._played.contains(widget.once)) {
      _started = true;
      _controller.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    if (motionOff(context)) {
      _started = true;
      _controller.value = 1;
      return;
    }
    // A turned phone can bring it into view without a scroll.
    MediaQuery.sizeOf(context);
    _visible = Visibility.of(context);
    final position =
        widget.awaitScroll ? Scrollable.maybeOf(context)?.position : null;
    if (position != _position) {
      _position?.removeListener(_onScroll);
      _position = position?..addListener(_onScroll);
    }
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(covariant Reveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    // What is above it may have shrunk and brought it into view.
    _scheduleCheck();
  }

  void _onScroll() => _scheduleCheck(scrolled: true);

  /// After the frame, when the positions on screen are known. What is
  /// scrolled to starts at once: the delay only staggers a page that opens.
  void _scheduleCheck({bool scrolled = false}) {
    if (_started || !_visible || _checkPending) return;
    _checkPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkPending = false;
      if (mounted && !_started && _visible && _isInView()) {
        _start(skipDelay: scrolled);
      }
    });
  }

  bool _isInView() {
    if (_position == null) return true;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport is! RenderBox) return true;
    final view = viewport as RenderBox;
    final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    return top < view.size.height && top + box.size.height > 0;
  }

  void _start({required bool skipDelay}) {
    _started = true;
    _position?.removeListener(_onScroll);
    _position = null;
    final once = widget.once;
    if (once != null) Reveal._played.add(once);
    final total = widget.delay + widget.duration;
    _controller.forward(
      from: skipDelay ? widget.delay.inMicroseconds / total.inMicroseconds : 0,
    );
  }

  @override
  void dispose() {
    _position?.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _t);
}

/// Eases a card in, fading and rising a little. The first few of a page
/// follow each other in [order].
class Appear extends StatelessWidget {
  final int order;

  /// See [Reveal.once].
  final RevealKey? once;
  final Widget child;

  const Appear({super.key, required this.order, this.once, required this.child});

  @override
  Widget build(BuildContext context) => Reveal(
        once: once,
        delay: const Duration(milliseconds: 55) * math.min(order, 7),
        duration: const Duration(milliseconds: 420),
        builder: (context, t) => FadeTransition(
          opacity: t,
          alwaysIncludeSemantics: true,
          child: AnimatedBuilder(
            animation: t,
            builder: (context, child) => Transform.translate(
              // A tap already lands where the card comes to rest.
              transformHitTests: false,
              offset: Offset(0, 26 * (1 - t.value)),
              child: child,
            ),
            child: child,
          ),
        ),
      );
}

/// One of many small things that pop up in a wave: number [index] of
/// [count] within the shared animation [t].
class WavePop extends StatelessWidget {
  final Animation<double> t;
  final int index;
  final int count;
  final Widget child;

  const WavePop({
    super.key,
    required this.t,
    required this.index,
    required this.count,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final start = count < 2 ? 0.0 : 0.65 * index / (count - 1);
    return ScaleTransition(
      scale: t.drive(CurveTween(
        curve: Interval(start, start + 0.35, curve: Curves.easeOutBack),
      )),
      child: child,
    );
  }
}

/// How a chart comes in: its bars rise, its line is drawn from the left, or
/// its ring sweeps open from the top.
enum ChartEntrance { rise, draw, sweep }

/// Uncovers a chart when it is scrolled into view. Only a clip over the
/// finished chart, so its figures, tooltips and labels are the real ones
/// from the first frame.
class ChartReveal extends StatelessWidget {
  static const group = 'chart';

  final String id;
  final ChartEntrance entrance;
  final Widget child;

  const ChartReveal({
    super.key,
    required this.id,
    required this.entrance,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Reveal(
        once: (group: group, id: id),
        duration: const Duration(milliseconds: 800),
        delay: const Duration(milliseconds: 80),
        curve: Curves.easeInOutCubic,
        builder: (context, t) => ClipPath(
          clipper: _ChartClipper(t, entrance),
          child: child,
        ),
      );
}

class _ChartClipper extends CustomClipper<Path> {
  final Animation<double> t;
  final ChartEntrance entrance;

  _ChartClipper(this.t, this.entrance) : super(reclip: t);

  @override
  Path getClip(Size size) {
    final v = t.value;
    // Done: well past the edges, so tooltips can reach out of the chart.
    if (v >= 1) return Path()..addRect((Offset.zero & size).inflate(2000));
    switch (entrance) {
      case ChartEntrance.rise:
        return Path()
          ..addRect(Rect.fromLTRB(0, size.height * (1 - v), size.width,
              size.height));
      case ChartEntrance.draw:
        return Path()..addRect(Rect.fromLTRB(0, 0, size.width * v, size.height));
      case ChartEntrance.sweep:
        final centre = size.center(Offset.zero);
        return Path()
          ..moveTo(centre.dx, centre.dy)
          ..arcTo(
            Rect.fromCircle(center: centre, radius: size.longestSide),
            -math.pi / 2,
            2 * math.pi * v,
            false,
          )
          ..close();
    }
  }

  @override
  bool shouldReclip(_ChartClipper old) =>
      old.t != t || old.entrance != entrance;
}

/// A progress bar that fills up from empty when it is scrolled into view.
class RevealedBar extends StatelessWidget {
  final String id;
  final double value;
  final double minHeight;
  final Color backgroundColor;
  final Animation<Color?> valueColor;

  const RevealedBar({
    super.key,
    required this.id,
    required this.value,
    required this.minHeight,
    required this.backgroundColor,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) => Reveal(
        once: (group: ChartReveal.group, id: id),
        duration: const Duration(milliseconds: 700),
        delay: const Duration(milliseconds: 80),
        builder: (context, t) => AnimatedBuilder(
          animation: t,
          builder: (context, _) => LinearProgressIndicator(
            value: value * t.value,
            minHeight: minHeight,
            backgroundColor: backgroundColor,
            valueColor: valueColor,
          ),
        ),
      );
}

/// A progress bar that slides to a new [value]. It starts at its value
/// rather than at empty, which would read as the day's figures being wrong
/// for a moment.
class SmoothProgressBar extends StatelessWidget {
  final double value;
  final double minHeight;
  final Color backgroundColor;
  final Animation<Color?> valueColor;

  const SmoothProgressBar({
    super.key,
    required this.value,
    required this.minHeight,
    required this.backgroundColor,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value),
        duration: motionOff(context)
            ? Duration.zero
            : AppMotion.durationLong,
        curve: AppMotion.emphasized,
        builder: (context, shown, _) => LinearProgressIndicator(
          value: shown,
          minHeight: minHeight,
          backgroundColor: backgroundColor,
          valueColor: valueColor,
        ),
      );
}

/// Opens a row that was just added to a list: the rows below make room
/// while it fades in. Without [animate] it is simply there.
class RowEntrance extends StatefulWidget {
  final bool animate;
  final Widget child;

  const RowEntrance({super.key, required this.animate, required this.child});

  @override
  State<RowEntrance> createState() => _RowEntranceState();
}

class _RowEntranceState extends State<RowEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.durationMedium,
    value: widget.animate ? 0 : 1,
  );
  late final Animation<double> _t =
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isCompleted) return;
    if (motionOff(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        builder: (context, child) => ClipRect(
          // Off once open, or it would cut the card's shadow.
          clipBehavior: _t.value < 1 ? Clip.hardEdge : Clip.none,
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: _t.value,
            child: child,
          ),
        ),
        child: FadeTransition(
          opacity: _t,
          alwaysIncludeSemantics: true,
          child: widget.child,
        ),
      );
}

/// Gives a little under the finger. It only watches the touch, so taps,
/// long presses and drags work as before; it lets go when a scroll starts.
class PressScale extends StatefulWidget {
  final Widget child;

  const PressScale({super.key, required this.child});

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  Offset? _downAt;

  void _release() {
    // The finger is still followed after a row picked up for a drag has
    // been replaced by its placeholder.
    if (mounted && _downAt != null) setState(() => _downAt = null);
  }

  @override
  Widget build(BuildContext context) {
    if (motionOff(context)) return widget.child;
    return Listener(
      onPointerDown: (event) => setState(() => _downAt = event.position),
      onPointerMove: (event) {
        final at = _downAt;
        if (at != null && (event.position - at).distance > 8) _release();
      },
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedScale(
        scale: _downAt == null ? 1 : 0.97,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Bounces its child once each time [value] goes up.
class BounceOnIncrease extends StatefulWidget {
  final num value;

  /// How large it gets at the top of the bounce.
  final double peak;
  final Widget child;

  const BounceOnIncrease({
    super.key,
    required this.value,
    this.peak = 1.45,
    required this.child,
  });

  @override
  State<BounceOnIncrease> createState() => _BounceOnIncreaseState();
}

class _BounceOnIncreaseState extends State<BounceOnIncrease>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.durationLong,
  );
  late final Animation<double> _scale = TweenSequence([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: widget.peak)
          .chain(CurveTween(curve: Curves.easeOut)),
      weight: 30,
    ),
    TweenSequenceItem(
      tween: Tween(begin: widget.peak, end: 1.0)
          .chain(CurveTween(curve: Curves.elasticOut)),
      weight: 70,
    ),
  ]).animate(_controller);

  @override
  void didUpdateWidget(covariant BounceOnIncrease oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value > oldWidget.value &&
        !motionOff(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _scale, child: widget.child);
}

/// Slides a day's content in from the side it lies on: a later day from the
/// right, an earlier one from the left.
///
/// The day is picked before its [content] has loaded, so it waits for both
/// to change; reloading the same day (a food logged, a sync) does not play.
class DaySlide extends StatefulWidget {
  final DateTime day;

  /// The loaded content [child] shows, compared by identity.
  final Object content;
  final Widget child;

  const DaySlide({
    super.key,
    required this.day,
    required this.content,
    required this.child,
  });

  @override
  State<DaySlide> createState() => _DaySlideState();
}

class _DaySlideState extends State<DaySlide>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: 1,
  );
  late final Animation<double> _t =
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
  late DateTime _shownDay;
  double _from = 1;

  @override
  void initState() {
    super.initState();
    _shownDay = widget.day;
  }

  @override
  void didUpdateWidget(covariant DaySlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.content, oldWidget.content) ||
        DateUtils.isSameDay(widget.day, _shownDay)) {
      return;
    }
    _from = widget.day.isAfter(_shownDay) ? 1 : -1;
    _shownDay = widget.day;
    if (!motionOff(context)) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _t,
        alwaysIncludeSemantics: true,
        child: SlideTransition(
          position:
              Tween(begin: Offset(0.06 * _from, 0), end: Offset.zero).animate(_t),
          child: widget.child,
        ),
      );
}
