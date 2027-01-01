import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/haptics.dart';

// The light that belongs to the calorie ring: energy that flies into it, the
// wave when the goal is reached, the macro bars and the water. Everything is
// painted over finished widgets and never changes what they show for long.

/// Section [from] to [to] of [t] as a value of its own from 0 to 1.
double _part(double t, double from, double to, [Curve curve = Curves.linear]) =>
    curve.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

/// How one change of energy is played. The drops, the ring, the figure in its
/// middle and the macro bars all keep to it, so that they are one movement: what
/// fills up does so exactly as the drops arrive.
///
/// The more energy it is, the longer it takes and the more drops there are, in
/// either direction: a bite is quick, a meal takes its time, and a whole day does
/// not race around.
class EnergyPace {
  /// The part of a day's energy that is moved, below 0 if it is taken out.
  final double share;

  /// Energy is taken out: the drops leave the ring.
  bool get back => share < 0;

  /// From the first drop at the ring's end to the last one, in milliseconds.
  final double _fill;

  /// How long the first and the last drop take inside the ring.
  final double _firstInside, _lastInside;
  final int drops;

  const EnergyPace._(
    this.share,
    this._fill,
    this._firstInside,
    this._lastInside,
    this.drops,
  );

  /// For [share] of a day's energy, below 0 if it is taken out, which moves the
  /// ring's end [from] one place [to] another, both 0 to 1.
  factory EnergyPace(double share, {required double from, required double to}) {
    final much = share.abs().clamp(0.0, 1.0);
    // By the root: between a bite and a meal there is as much to tell apart as
    // between a meal and a day.
    final root = math.sqrt(much);
    // A long stream is calm inside the ring too, which is a long way by then.
    double inside(double turns) => 314 + 400 * much * turns;
    return EnergyPace._(
      share,
      300 + 2650 * root,
      inside(from),
      inside(to),
      (10 + 38 * root).round(),
    );
  }

  /// The part of a day's energy that is still on its way when this has run for
  /// [time].
  double restAfter(Duration time) {
    final moved = (time - wait).inMicroseconds / filling.inMicroseconds;
    return share * (1 - curve.transform(moved.clamp(0.0, 1.0)));
  }

  /// A drop's way through the air, in milliseconds.
  static const _air = 400.0;

  /// How it all gathers pace and comes to rest.
  static const Curve curve = Curves.easeInOutSine;

  /// Until the ring's end moves.
  Duration get wait => _ms(back ? 0 : _air + _firstInside);

  /// How long it then moves.
  Duration get filling => _ms(_fill);

  /// [curve] for a ring that has to stay between 0 and 1, when the energy it
  /// shows goes [from] one place [to] another beyond that. It is full as the goal
  /// is reached, and not only when the rest is there too.
  static Curve curveWithin(Curve curve, double from, double to) =>
      _Within(curve, from, to);

  /// All of it, from the first drop to the last.
  Duration get length =>
      _ms(back ? _fill + _lastInside + _air : _air + _firstInside + _fill);

  /// [curve], for something that starts together with the first drop and takes
  /// [wait] and [filling].
  Curve get curveAfterWait =>
      Interval(wait.inMicroseconds / (wait + filling).inMicroseconds, 1,
          curve: curve);

  static Duration _ms(double ms) => Duration(microseconds: (ms * 1000).round());

  /// How long drop [i] takes inside the ring.
  double _inside(int i) =>
      _firstInside + (_lastInside - _firstInside) * i / (drops - 1);

  /// When drop [i] sets off. At the ring's end they are so close together as
  /// this moves fast: each stands for the same part of the energy.
  double _start(int i) {
    final at = _fill * math.acos(1 - 2 * i / (drops - 1)) / math.pi;
    return back ? at : at + _firstInside - _inside(i);
  }
}

class _Within extends Curve {
  final Curve curve;
  final double from, to;

  const _Within(this.curve, this.from, this.to);

  @override
  double transformInternal(double t) {
    final start = from.clamp(0.0, 1.0), way = to.clamp(0.0, 1.0) - start;
    if (way == 0) return curve.transform(t);
    final at = from + (to - from) * curve.transform(t);
    return (at.clamp(0.0, 1.0) - start) / way;
  }
}

/// Fills a ring with drops of light from [source] when a new [value] brings
/// energy in: they fly to the top of the ring, where it starts, run on inside
/// it to its end and push that forward. When energy is taken out, the same
/// runs backwards: the end lets go of them as it draws back. Any other change
/// goes through at once.
///
/// The ring learns of new energy as the first drop is at its end, and is to
/// take [EnergyPace.filling] from there, which is until the last one is.
class EnergyFlow<T> extends StatefulWidget {
  final T value;

  /// How this change is to be played, if it brought energy in or took some out.
  final EnergyPace? Function(T from, T to) pace;

  /// Where the drops come from and go back to, laid out before this.
  final GlobalKey source;
  final Color from;

  /// From the centre to the middle of the ring's line.
  final double radius;
  final double strokeWidth;

  /// Where the ring ends, as it tells. The drops take on its colour.
  final RingEnd end;

  /// The last drop is there, and the ring filled up to the new value.
  final void Function(T from, T to)? onFilled;

  /// Builds the ring with the value to show, and the pace of the drops that
  /// brought or took the difference.
  final Widget Function(BuildContext context, T shown, EnergyPace? pace)
      builder;

  const EnergyFlow({
    super.key,
    required this.value,
    required this.pace,
    required this.source,
    required this.from,
    required this.radius,
    required this.strokeWidth,
    required this.end,
    this.onFilled,
    required this.builder,
  });

  @override
  State<EnergyFlow<T>> createState() => _EnergyFlowState<T>();
}

class _EnergyFlowState<T> extends State<EnergyFlow<T>>
    with SingleTickerProviderStateMixin {
  late T _shown = widget.value;

  /// Of the change that is played, and what the ring showed before it.
  EnergyPace? _pace;
  T? _before;

  /// Of the change the ring shows.
  EnergyPace? _shownPace;
  late final AnimationController _flight =
      AnimationController(vsync: this, value: 1)
        ..addListener(_onFlight)
        ..addStatusListener(_onStatus);

  void _onFlight() {
    final pace = _pace;
    if (pace == null || _shown == widget.value) return;
    if (_flight.value * pace.length.inMicroseconds < pace.wait.inMicroseconds) {
      return;
    }
    setState(() {
      _shown = widget.value;
      _shownPace = pace;
    });
  }

  void _onStatus(AnimationStatus status) {
    if (status.isCompleted) _filled();
  }

  void _filled() {
    final before = _before;
    _before = null;
    if (before != null) widget.onFilled?.call(before, widget.value);
  }

  @override
  void didUpdateWidget(covariant EnergyFlow<T> old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    final pace =
        motionOff(context) ? null : widget.pace(_shown, widget.value);
    if (pace == null) {
      _shown = widget.value;
      _pace = _shownPace = null;
      // Something else changed while they flew: what they brought is there.
      if (_before != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _filled();
        });
      }
      _flight.stop();
      return;
    }
    if (pace.back) {
      _before = null;
      _shown = widget.value;
      _shownPace = pace;
    } else {
      _before ??= _shown;
    }
    _pace = pace;
    _flight
      ..duration = pace.length
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _FlowPainter(_flight, _source, _pace, widget),
        child: widget.builder(context, _shown, _shownPace),
      );

  /// The middle of [EnergyFlow.source], seen from here.
  Offset? _source() {
    final from = widget.source.currentContext?.findRenderObject();
    final here = context.findRenderObject();
    if (from is! RenderBox || here is! RenderBox) return null;
    if (!from.attached || !from.hasSize) return null;
    return here.globalToLocal(
      from.localToGlobal(from.size.center(Offset.zero)),
    );
  }
}

class _FlowPainter extends CustomPainter {
  final Animation<double> flight;
  final Offset? Function() source;
  final EnergyPace? pace;
  final EnergyFlow<Object?> flow;

  _FlowPainter(this.flight, this.source, this.pace, this.flow)
      : super(repaint: flight);

  @override
  void paint(Canvas canvas, Size size) {
    final pace = this.pace;
    if (pace == null || flight.value <= 0 || flight.value >= 1) return;
    final back = pace.back;
    // In milliseconds since the first drop set off.
    final t = flight.value * pace.length.inMicroseconds / 1000;
    final from = source();
    if (from == null) return;
    final to = flow.end.color;
    final centre = size.center(Offset.zero);
    _paintStream(canvas, centre, pace, t);
    final top = centre + Offset(0, -flow.radius);
    final way = top - from;
    final up = Offset(0, -way.distance);
    for (var i = 0; i < pace.drops; i++) {
      final start = pace._start(i) + (back ? pace._inside(i) : 0);
      final v = _part(t, start, start + EnergyPace._air);
      if (v <= 0 || v >= 1) continue;
      // Where on its way through the air it is, seen from the source.
      final on = back ? 1 - v : v;
      // Uneven but always the same: a swarm, not a row.
      final bend = from + way * 0.62 + up * (0.12 + 0.3 * _chance(i, 12.9898));
      Offset at(double on) {
        // Gathers speed, as if the ring drew it in.
        final u = math.pow(on, 1.35).toDouble();
        return Offset.lerp(
          Offset.lerp(from, bend, u),
          Offset.lerp(bend, top, u),
          u,
        )!;
      }

      final color = Color.lerp(flow.from, to, on)!;
      final seen = math.min(1.0, math.min(on * 4.5, (1 - on) * 17));
      final width = 2.2 + 2.2 * _chance(i, 78.233);
      // Its light, a tail that thins out, and the bright drop itself.
      canvas.drawCircle(
        at(on),
        width * 2.4,
        Paint()
          ..color = color.withValues(alpha: 0.5 * seen)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 1.3),
      );
      for (var k = 5; k >= 1; k--) {
        final behind = on + (back ? 0.023 : -0.023) * k;
        if (behind <= 0 || behind >= 1) continue;
        canvas.drawCircle(
          at(behind),
          width * (1 - k / 7),
          Paint()..color = color.withValues(alpha: 0.35 * seen * (1 - k / 6)),
        );
      }
      canvas.drawCircle(
        at(on),
        width,
        Paint()..color = color.withValues(alpha: seen),
      );
      // Bright in its middle. A dark one on a white card would look hollow.
      if (color.computeLuminance() < 0.35) continue;
      canvas.drawCircle(
        at(on),
        width * 0.45,
        Paint()..color = Colors.white.withValues(alpha: 0.8 * seen),
      );
    }
  }

  /// Inside the ring the drops are one stream of light, from where the last
  /// of them is to where the first one is.
  void _paintStream(Canvas canvas, Offset centre, EnergyPace pace, double t) {
    final back = pace.back;
    final turns = flow.end.turns;
    final to = flow.end.color;
    final last = pace.drops - 1;
    // How far drop [i] has come inside the ring.
    double inside(int i) {
      final start = pace._start(i) + (back ? 0 : EnergyPace._air);
      final v = _part(t, start, start + pace._inside(i));
      return back ? 1 - v : v;
    }

    final (low, high) = back
        ? (turns * inside(0), turns * inside(last))
        : (turns * inside(last), turns * inside(0));
    final light = Color.lerp(
      Color.from(
        alpha: 1,
        red: math.min(1, to.r * 1.28),
        green: math.min(1, to.g * 1.28),
        blue: math.min(1, to.b * 1.28),
      ),
      Colors.white,
      // More would look washed out on the dark green of the light mode.
      to.computeLuminance() < 0.35 ? 0.08 : 0.28,
    )!;
    final box = Rect.fromCircle(center: centre, radius: flow.radius);
    if (high - low > 0.002) {
      // Whole at the ring's own ends, soft where it is on its way.
      final atStart = 1 - _part(low, 0, 0.04);
      final atEnd = 1 - _part(turns - high, 0, 0.04);
      final soft = math.min(0.09, (high - low) / 2);
      // Room for the round start, which reaches back over the top.
      const pad = 0.03;
      Color shade(double alpha) => light.withValues(alpha: 0.85 * alpha);
      canvas.drawArc(
        box,
        -math.pi / 2 + 2 * math.pi * low,
        2 * math.pi * (high - low),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = flow.strokeWidth
          ..shader = SweepGradient(
            colors: [shade(atStart), shade(1), shade(1), shade(atEnd)],
            stops: [
              for (final at in [low, low + soft, high - soft, high])
                math.min(1, at + pad),
            ],
            transform: const GradientRotation(
              -math.pi / 2 - 2 * math.pi * pad,
            ),
          ).createShader(box),
      );
    }
    final wait = pace.wait.inMicroseconds / 1000;
    // The end lights up while the stream pushes it on or leaves it.
    final busy = back
        ? _part(t, 0, 170) * (1 - _part(t, pace._fill, pace._fill + 255))
        : _part(t, wait - 100, wait + 100) *
            (1 - _part(t, wait + pace._fill - 255, wait + pace._fill));
    if (busy <= 0) return;
    final angle = 2 * math.pi * turns;
    canvas.drawCircle(
      centre + Offset(math.sin(angle), -math.cos(angle)) * flow.radius,
      flow.strokeWidth * 0.6,
      Paint()
        ..color = light.withValues(alpha: 0.7 * busy)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, flow.strokeWidth / 3),
    );
  }

  @override
  bool shouldRepaint(_FlowPainter old) =>
      old.pace != pace ||
      old.flow.end != flow.end ||
      old.flow.from != flow.from;
}

/// 0 to 1, by chance, but the same for every [i] each time.
double _chance(int i, double seed) {
  final v = math.sin((i + 1) * seed) * 43758.5453;
  return v - v.floorToDouble();
}

/// A wave of light that runs from the ring across its card, with sparks, each
/// time [count] goes up, which is to be as the ring closes.
class GoalWave extends StatefulWidget {
  final int count;
  final Color color;
  final double borderRadius;

  /// The ring's centre, up from the middle of the card's lower edge.
  final double ringUp;
  final double radius;
  final double strokeWidth;
  final Widget child;

  const GoalWave({
    super.key,
    required this.count,
    required this.color,
    required this.borderRadius,
    required this.ringUp,
    required this.radius,
    required this.strokeWidth,
    required this.child,
  });

  @override
  State<GoalWave> createState() => _GoalWaveState();
}

class _GoalWaveState extends State<GoalWave>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1730),
    value: 1,
  );

  @override
  void didUpdateWidget(covariant GoalWave old) {
    super.didUpdateWidget(old);
    if (widget.count > old.count && !motionOff(context)) {
      _wave.forward(from: 0);
      Haptics.saved();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _WavePainter(_wave, widget),
        child: widget.child,
      );
}

class _WavePainter extends CustomPainter {
  static const _sparks = 26;

  final Animation<double> wave;
  final GoalWave goal;

  _WavePainter(this.wave, this.goal) : super(repaint: wave);

  @override
  void paint(Canvas canvas, Size size) {
    final t = wave.value;
    if (t <= 0 || t >= 1) return;
    final box = Offset.zero & size;
    final centre = Offset(size.width / 2, size.height - goal.ringUp);
    canvas
      ..save()
      ..clipRRect(
        RRect.fromRectAndRadius(box, Radius.circular(goal.borderRadius)),
      );
    // The flash of the ring as it closes.
    final flash = 1 - _part(t, 0, 0.4, Curves.easeOut);
    if (flash > 0) {
      canvas.drawCircle(
        centre,
        goal.radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = goal.strokeWidth
          ..color = Colors.white.withValues(alpha: 0.75 * flash)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 5),
      );
    }
    // The wave, out to the far corner.
    final v = Curves.easeOutCubic.transform(_part(t, 0.02, 0.9));
    final reach = goal.radius + v * (centre.distance + 40);
    const width = 90.0;
    final light = goal.color.withValues(alpha: 0.42 * (1 - v));
    final outer = reach + width / 2;
    canvas.drawCircle(
      centre,
      outer,
      Paint()
        ..shader = RadialGradient(
          colors: [
            light.withValues(alpha: 0),
            light.withValues(alpha: 0),
            light,
            light.withValues(alpha: 0),
          ],
          stops: [0, math.max(0, (reach - width / 2) / outer), reach / outer, 1],
        ).createShader(Rect.fromCircle(center: centre, radius: outer)),
    );
    for (var i = 0; i < _sparks; i++) {
      final s = _part(t, 0, 0.55 + 0.45 * _chance(i, 5.3));
      if (s >= 1) continue;
      final angle = 2 * math.pi * _chance(i, 12.9898);
      final far = 25 + 75 * _chance(i, 78.233);
      final at = centre +
          Offset(math.cos(angle), math.sin(angle)) *
              (goal.radius + far * Curves.easeOutQuart.transform(s));
      final size = (1.6 + 2.6 * _chance(i, 37.719)) * (1 - 0.6 * s);
      final fade = 1 - s * s;
      canvas
        ..drawCircle(
          at,
          size * 2.4,
          Paint()
            ..color = goal.color.withValues(alpha: 0.5 * fade)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, size * 1.3),
        )
        ..drawCircle(
          at,
          size,
          Paint()
            ..color = Color.lerp(goal.color, Colors.white, 0.35)!
                .withValues(alpha: fade),
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.goal != goal;
}

/// Builds with [value], and slides to each new one: with [pace], in step with the
/// ring it belongs to.
class PacedValue extends StatelessWidget {
  final double value;
  final EnergyPace? pace;
  final Widget Function(BuildContext context, double shown) builder;

  const PacedValue({
    super.key,
    required this.value,
    this.pace,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final pace = this.pace;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value),
      duration: motionOff(context)
          ? Duration.zero
          : pace == null
              ? AppMotion.durationLong
              : pace.wait + pace.filling,
      curve: pace?.curveAfterWait ?? AppMotion.emphasized,
      builder: (context, shown, _) => builder(context, shown),
    );
  }
}

/// A bar that slides to a new [value], with a light that glides along its
/// filled part from [from] to [to] of each [breath].
class LivingBar extends StatelessWidget {
  final double value;
  final double height;
  final Color color;
  final Color track;
  final Animation<double> breath;
  final double from;
  final double to;
  final EnergyPace? pace;

  const LivingBar({
    super.key,
    required this.value,
    this.height = 8,
    required this.color,
    required this.track,
    required this.breath,
    required this.from,
    required this.to,
    this.pace,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        value: '${(value * 100).round()}%',
        child: PacedValue(
          value: value,
          pace: pace,
          builder: (context, shown) => RepaintBoundary(
            child: CustomPaint(
              size: Size(double.infinity, height),
              painter: _BarPainter(
                this,
                shown,
                Directionality.of(context) == TextDirection.rtl,
              ),
            ),
          ),
        ),
      );
}

class _BarPainter extends CustomPainter {
  final LivingBar bar;
  final double shown;
  final bool rtl;

  _BarPainter(this.bar, this.shown, this.rtl) : super(repaint: bar.breath);

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final round = Radius.circular(size.height / 2);
    final whole = RRect.fromRectAndRadius(Offset.zero & size, round);
    canvas
      ..clipRRect(whole)
      ..drawRRect(whole, Paint()..color = bar.track);
    final width = size.width * shown;
    if (width <= 0) return;
    final filled = Offset.zero & Size(width, size.height);
    canvas.drawRect(filled, Paint()..color = bar.color);

    final v = _part(bar.breath.value, bar.from, bar.to, Curves.easeInOutSine);
    if (v <= 0 || v >= 1) return;
    // As on the ring: a brighter shade of the same colour, with a tail.
    final bright = Color.lerp(
      Color.from(
        alpha: 1,
        red: math.min(1, bar.color.r * 1.28),
        green: math.min(1, bar.color.g * 1.28),
        blue: math.min(1, bar.color.b * 1.28),
      ),
      Colors.white,
      0.35,
    )!;
    const tail = 34.0, head = 12.0;
    final at = v * width;
    final light = Rect.fromLTRB(at - tail, 0, at + head, size.height);
    final alpha = 0.9 * math.sin(v * math.pi);
    canvas.drawRect(
      light.intersect(filled),
      Paint()
        ..shader = LinearGradient(
          colors: [
            bright.withValues(alpha: 0),
            bright.withValues(alpha: alpha),
            bright.withValues(alpha: 0),
          ],
          stops: const [0, tail / (tail + head), 1],
        ).createShader(light),
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.shown != shown ||
      old.rtl != rtl ||
      old.bar.color != bar.color ||
      old.bar.track != bar.track ||
      old.bar.breath != bar.breath;
}

/// Water that stands behind [child], [level] of its height, 0 to 1. Its
/// surface moves a little with a breath and sloshes when some is added.
class LiquidLevel extends StatelessWidget {
  final double level;
  final Color color;
  final BorderRadius borderRadius;
  final Widget child;

  const LiquidLevel({
    super.key,
    required this.level,
    required this.color,
    required this.borderRadius,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => HoldUntilSeen(
        value: level,
        builder: (context, shown) => Breathing(
          builder: (context, breath) => RepaintBoundary(
            child: _Liquid(
              level: shown,
              breath: breath,
              color: color,
              borderRadius: borderRadius,
              child: child,
            ),
          ),
        ),
      );
}

class _Liquid extends StatefulWidget {
  final double level;
  final Animation<double> breath;
  final Color color;
  final BorderRadius borderRadius;
  final Widget child;

  const _Liquid({
    required this.level,
    required this.breath,
    required this.color,
    required this.borderRadius,
    required this.child,
  });

  @override
  State<_Liquid> createState() => _LiquidState();
}

class _LiquidState extends State<_Liquid> with SingleTickerProviderStateMixin {
  late double _from = widget.level;
  late final AnimationController _pour = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
    value: 1,
  );

  double _levelTowards(double level) =>
      _from +
      (level - _from) * _part(_pour.value, 0, 0.45, Curves.easeInOutCubic);

  @override
  void didUpdateWidget(covariant _Liquid old) {
    super.didUpdateWidget(old);
    if (widget.level == old.level) return;
    _from = _levelTowards(old.level);
    if (motionOff(context)) {
      _pour.value = 1;
    } else {
      _pour.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pour.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _LiquidPainter(
          _pour,
          widget.breath,
          () => _levelTowards(widget.level),
          widget.color,
          widget.borderRadius,
        ),
        child: widget.child,
      );
}

class _LiquidPainter extends CustomPainter {
  final Animation<double> pour;
  final Animation<double> breath;
  final double Function() level;
  final Color color;
  final BorderRadius borderRadius;

  _LiquidPainter(
    this.pour,
    this.breath,
    this.level,
    this.color,
    this.borderRadius,
  ) : super(repaint: Listenable.merge([pour, breath]));

  @override
  void paint(Canvas canvas, Size size) {
    final full = level().clamp(0.0, 1.0);
    if (full <= 0) return;
    canvas
      ..save()
      ..clipRRect(borderRadius.toRRect(Offset.zero & size));
    // It leans from side to side, less each time, and comes to rest.
    final p = pour.value;
    final slosh = p < 1
        ? math.sin(p * math.pi * 7) * math.pow(1 - p, 2) * size.height * 0.2
        : 0.0;
    final swell = math.pow(math.sin(breath.value * math.pi), 2);
    for (final (shift, alpha) in [(0.0, 0.16), (2.1, 0.2)]) {
      final path = Path()..moveTo(0, size.height);
      for (var i = 0; i <= 24; i++) {
        final x = i / 24;
        final wave = math.sin(
              x * math.pi * 2.6 + shift + breath.value * math.pi * 2,
            ) *
            (0.6 + 1.4 * swell + (slosh.abs() * 0.25));
        path.lineTo(
          x * size.width,
          size.height * (1 - full) + wave + slosh * (x - 0.5) * 2,
        );
      }
      path
        ..lineTo(size.width, size.height)
        ..close();
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: alpha));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LiquidPainter old) =>
      old.color != color ||
      old.borderRadius != borderRadius ||
      old.breath != breath ||
      old.pour != pour;
}
