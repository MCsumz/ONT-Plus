import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

export 'package:opennutritracker/core/presentation/widgets/tab_visits.dart';
import 'package:opennutritracker/core/presentation/widgets/tab_visits.dart';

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

  /// Plays again from the start each time its tab is opened anew, as told by
  /// the nearest [TabVisits]. Changes while the tab stays open do not replay
  /// it.
  final bool replays;

  const Reveal({
    super.key,
    required this.builder,
    this.duration = AppMotion.durationMedium,
    this.delay = Duration.zero,
    this.curve = Curves.easeOutCubic,
    this.once,
    this.awaitScroll = true,
    this.replays = false,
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
  Listenable? _visits;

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
    if (widget.replays) {
      final visits = TabVisits.maybeOf(context);
      if (visits != _visits) {
        _visits?.removeListener(_onVisit);
        _visits = visits?..addListener(_onVisit);
      }
    }
    if (_started) {
      // Kept up to date for a replay, which waits for its tab as well.
      _visible = Visibility.of(context);
      return;
    }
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

  /// Its tab was opened anew: back to the start, to play once it is seen.
  void _onVisit() {
    if (!mounted || !_started || motionOff(context)) return;
    _started = false;
    _controller.value = 0;
    _visible = Visibility.of(context);
    final position =
        widget.awaitScroll ? Scrollable.maybeOf(context)?.position : null;
    _position?.removeListener(_onScroll);
    _position = position?..addListener(_onScroll);
    _scheduleCheck();
  }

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
    _visits?.removeListener(_onVisit);
    _position?.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _t);
}

/// Holds back a new [value] until it can be seen, so that the animation it
/// sets off is not over by then: its tab is open, no page or sheet lies over
/// it, and most of it is scrolled into view. What changes in between adds up
/// to one change. In view already, a new value goes through at once.
class HoldUntilSeen<T> extends StatefulWidget {
  final T value;

  /// Builds with the value to show, for now an older one.
  final Widget Function(BuildContext context, T shown) builder;

  /// What the value is about, such as the day. The first one of another scope
  /// is no change to show, so it goes through at once, seen or not.
  final Object? scope;

  const HoldUntilSeen({
    super.key,
    required this.value,
    this.scope,
    required this.builder,
  });

  /// How long it has to be in view first: a page needs that long to slide
  /// away, a sheet to close.
  static const settle = Duration(milliseconds: 350);

  /// The same after a scroll, where nothing is in the way any more.
  static const settleScrolled = Duration(milliseconds: 90);

  /// How much of it, so that a figure in its middle is never read while it
  /// is still the old one.
  static const share = 0.6;

  @override
  State<HoldUntilSeen<T>> createState() => _HoldUntilSeenState<T>();
}

class _HoldUntilSeenState<T> extends State<HoldUntilSeen<T>> {
  late T _shown = widget.value;

  /// Its tab is open and nothing lies over that page.
  bool _open = false;

  /// In view for long enough.
  bool _seen = false;
  Timer? _settling;

  /// Only the scroll position kept it out of view.
  bool _scrolledAway = false;
  bool _checkPending = false;
  ScrollPosition? _position;

  /// Runs while another page slides over this one or away from it.
  Animation<double>? _cover;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A turned phone can bring it into view without a scroll.
    MediaQuery.sizeOf(context);
    _open = Visibility.of(context) && (ModalRoute.isCurrentOf(context) ?? true);
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_checkLater);
      _position = position?..addListener(_checkLater);
    }
    final cover = ModalRoute.of(context)?.secondaryAnimation;
    if (cover != _cover) {
      _cover?.removeStatusListener(_onCover);
      _cover = cover?..addStatusListener(_onCover);
    }
    if (motionOff(context)) _shown = widget.value;
    _checkLater();
  }

  @override
  void didUpdateWidget(covariant HoldUntilSeen<T> old) {
    super.didUpdateWidget(old);
    if (_seen || widget.scope != old.scope || motionOff(context)) {
      _shown = widget.value;
    }
    // What is above it may have changed its height.
    _checkLater();
  }

  void _onCover(AnimationStatus _) => _checkLater();

  /// After the frame, when the positions on screen are known.
  void _checkLater() {
    if (_checkPending) return;
    _checkPending = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _checkPending = false;
        if (mounted) _check();
      })
      ..ensureVisualUpdate();
  }

  void _check() {
    final clear = _open && (_cover?.isDismissed ?? true);
    if (!clear || !_isInView()) {
      _seen = false;
      _scrolledAway = clear;
      _settling?.cancel();
      _settling = null;
      return;
    }
    if (_seen) return;
    final settle =
        _scrolledAway ? HoldUntilSeen.settleScrolled : HoldUntilSeen.settle;
    _settling ??= Timer(settle, () {
      _settling = null;
      _seen = true;
      if (_shown != widget.value) setState(() => _shown = widget.value);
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
    final height = box.size.height;
    // Not a number while a list only keeps it alive, which is not in view.
    return math.min(top + height, view.size.height) - math.max(top, 0) >=
        HoldUntilSeen.share * height;
  }

  @override
  void dispose() {
    _settling?.cancel();
    _position?.removeListener(_checkLater);
    _cover?.removeStatusListener(_onCover);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _shown);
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
