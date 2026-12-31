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

/// Fills a ring with drops of light from [source] when a new [value] brings
/// energy in: they fly to the top of the ring, where it starts, run on inside
/// it to its end and push that forward. When energy is taken out, the same
/// runs backwards: the end lets go of them as it draws back. Any other change
/// goes through at once.
///
/// The ring learns of new energy as the first drop is at its end, and is to
/// take [filling] from there, which is until the last one is.
class EnergyFlow<T> extends StatefulWidget {
  final T value;

  /// Above 0 if this change brought energy in, below 0 if it took some out.
  final int Function(T from, T to) flow;

  /// Where the drops come from and go back to, laid out before this.
  final GlobalKey source;
  final Color from;
  final Color to;

  /// From the centre to the middle of the ring's line.
  final double radius;
  final double strokeWidth;

  /// Where the ring ends, as it tells.
  final RingEnd end;

  /// The first drops are there and the ring goes on to the new value.
  final void Function(T from, T to)? onArrived;

  /// Builds the ring with the value to show, and whether drops brought or
  /// took the difference.
  final Widget Function(BuildContext context, T shown, bool flowing) builder;

  /// All of it, from the first drop to the last.
  static const length = Duration(milliseconds: 1700);

  /// One drop's way, and when the last one sets off, as parts of [length].
  static const _way = 0.42;
  static const _last = 0.58;

  /// From the first drop at the ring's end to the last one.
  static final filling = length * _last;

  const EnergyFlow({
    super.key,
    required this.value,
    required this.flow,
    required this.source,
    required this.from,
    required this.to,
    required this.radius,
    required this.strokeWidth,
    required this.end,
    this.onArrived,
    required this.builder,
  });

  @override
  State<EnergyFlow<T>> createState() => _EnergyFlowState<T>();
}

class _EnergyFlowState<T> extends State<EnergyFlow<T>>
    with SingleTickerProviderStateMixin {
  /// The drops leave the ring.
  bool _back = false;

  late T _shown = widget.value;
  bool _flowing = false;
  late final AnimationController _flight = AnimationController(
    vsync: this,
    duration: EnergyFlow.length,
    value: 1,
  )..addListener(_onFlight);

  void _onFlight() {
    if (_flight.value >= EnergyFlow._way && _shown != widget.value) {
      final before = _shown;
      setState(() {
        _shown = widget.value;
        _flowing = true;
      });
      widget.onArrived?.call(before, widget.value);
    }
  }

  @override
  void didUpdateWidget(covariant EnergyFlow<T> old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    final flow = motionOff(context) ? 0 : widget.flow(_shown, widget.value);
    if (flow <= 0) {
      _shown = widget.value;
      _flowing = flow < 0;
    }
    if (flow == 0) {
      _flight.value = 1;
    } else {
      _back = flow < 0;
      _flight.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _FlowPainter(_flight, _source, _back, widget),
        child: widget.builder(context, _shown, _flowing),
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
  static const _drops = 20;

  /// The part of a drop's way that is through the air; the rest is inside
  /// the ring.
  static const _air = 0.56;

  final Animation<double> flight;
  final Offset? Function() source;
  final bool back;
  final EnergyFlow<Object?> flow;

  _FlowPainter(this.flight, this.source, this.back, this.flow)
      : super(repaint: flight);

  @override
  void paint(Canvas canvas, Size size) {
    final t = flight.value;
    if (t <= 0 || t >= 1) return;
    final from = source();
    if (from == null) return;
    final centre = size.center(Offset.zero);
    _paintStream(canvas, centre, t);
    final top = centre + Offset(0, -flow.radius);
    final way = top - from;
    final up = Offset(0, -way.distance);
    for (var i = 0; i < _drops; i++) {
      final start = EnergyFlow._last * i / (_drops - 1);
      final v = _part(t, start, start + EnergyFlow._way);
      // Where on its way it is, seen from the source.
      final on = back ? 1 - v : v;
      if (v <= 0 || v >= 1 || on >= _air) continue;
      // Uneven but always the same: a swarm, not a row.
      final bend = from + way * 0.62 + up * (0.12 + 0.3 * _chance(i, 12.9898));
      Offset at(double on) {
        // Gathers speed, as if the ring drew it in.
        final u = math.pow(on / _air, 1.35).toDouble();
        return Offset.lerp(
          Offset.lerp(from, bend, u),
          Offset.lerp(bend, top, u),
          u,
        )!;
      }

      final color = Color.lerp(flow.from, flow.to, on / _air)!;
      final seen = math.min(1.0, math.min(on * 8, (_air - on) * 30));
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
        final behind = on + (back ? 0.013 : -0.013) * k;
        if (behind <= 0 || behind >= _air) continue;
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
  void _paintStream(Canvas canvas, Offset centre, double t) {
    final turns = flow.end.turns;
    const last = EnergyFlow._last;
    const way = EnergyFlow._way;
    // How far a drop that set off at [start] has come inside the ring.
    double inside(double start) => back
        ? 1 - _part(t, start, start + way * (1 - _air))
        : _part(t, start + way * _air, start + way);
    final (low, high) = back
        ? (turns * inside(0), turns * inside(last))
        : (turns * inside(last), turns * inside(0));
    final light = Color.lerp(
      Color.from(
        alpha: 1,
        red: math.min(1, flow.to.r * 1.28),
        green: math.min(1, flow.to.g * 1.28),
        blue: math.min(1, flow.to.b * 1.28),
      ),
      Colors.white,
      // More would look washed out on the dark green of the light mode.
      flow.to.computeLuminance() < 0.35 ? 0.08 : 0.28,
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
    // The end lights up while the stream pushes it on or leaves it.
    final busy = back
        ? _part(t, 0, 0.1) * (1 - _part(t, last, last + 0.15))
        : _part(t, way - 0.06, way + 0.06) * (1 - _part(t, 0.85, 1));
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
      old.back != back ||
      old.flow.end != flow.end ||
      old.flow.from != flow.from ||
      old.flow.to != flow.to;
}

/// 0 to 1, by chance, but the same for every [i] each time.
double _chance(int i, double seed) {
  final v = math.sin((i + 1) * seed) * 43758.5453;
  return v - v.floorToDouble();
}

/// A wave of light that runs from the ring across its card, with sparks, each
/// time [count] goes up.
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
    // The ring closes first.
    duration: const Duration(milliseconds: 2700),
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
    if (wave.value <= 0 || wave.value >= 1) return;
    final t = _part(wave.value, 0.36, 1);
    if (t <= 0) return;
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

  const LivingBar({
    super.key,
    required this.value,
    this.height = 8,
    required this.color,
    required this.track,
    required this.breath,
    required this.from,
    required this.to,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        value: '${(value * 100).round()}%',
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value),
          duration:
              motionOff(context) ? Duration.zero : AppMotion.durationLong,
          curve: AppMotion.emphasized,
          builder: (context, shown, _) => RepaintBoundary(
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
