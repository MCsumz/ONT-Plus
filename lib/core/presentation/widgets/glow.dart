import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

// Light effects on top of finished widgets: they are painted over them,
// never take touches, and leave nothing behind once they have played.

/// Section [from] to [to] of [t] as a value of its own from 0 to 1.
double _part(double t, double from, double to, [Curve curve = Curves.linear]) =>
    curve.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

/// Gives its [builder] a slow breath to glow with: 0 to 1, over and over
/// without a stop, so 1 has to look like 0. It holds its breath on a tab that
/// is not open and under another page, and stays at 0 with animations off.
class Breathing extends StatefulWidget {
  final Widget Function(BuildContext context, Animation<double> breath) builder;

  const Breathing({super.key, required this.builder});

  @override
  State<Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<Breathing>
    with SingleTickerProviderStateMixin {
  static const _length = Duration(milliseconds: 3400);

  late final AnimationController _breath;

  /// Starts the next breath. Not [AnimationController.repeat]: a test that
  /// waits for the screen to settle would wait forever.
  Timer? _next;

  /// Where this breath began, 0 to 1.
  double _start = 0;

  void _breathe([double from = 0]) {
    _start = from;
    _breath.forward(from: from);
  }

  void _onStatus(AnimationStatus status) {
    if (!status.isCompleted) return;
    // It ends somewhere within a frame and goes on with the next one; without
    // both of them it would stand still for a moment each time.
    final over = (_breath.lastElapsedDuration ?? Duration.zero) -
        _length * (1 - _start) +
        const Duration(milliseconds: 16);
    final from = (over.inMicroseconds / _length.inMicroseconds).clamp(0.0, 0.1);
    _next = Timer(Duration.zero, () => _breathe(from));
  }

  @override
  void initState() {
    super.initState();
    _breath = AnimationController(vsync: this, duration: _length)
      ..addStatusListener(_onStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Visibility.of(context) && !motionOff(context)) {
      if (!_breath.isAnimating && !(_next?.isActive ?? false)) _breathe();
    } else {
      _next?.cancel();
      _breath
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _next?.cancel();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _breath);
}

/// A soft glow that comes and goes around a round [child] while [on].
class BreathingHalo extends StatelessWidget {
  final bool on;
  final Color color;
  final Widget child;

  const BreathingHalo({
    super.key,
    required this.on,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => on
      ? Breathing(
          builder: (context, breath) => CustomPaint(
            painter: _HaloPainter(breath, color),
            child: child,
          ),
        )
      : child;
}

class _HaloPainter extends CustomPainter {
  final Animation<double> breath;
  final Color color;

  _HaloPainter(this.breath, this.color) : super(repaint: breath);

  @override
  void paint(Canvas canvas, Size size) {
    final glow = math.pow(math.sin(breath.value * math.pi), 2).toDouble();
    if (glow < 0.01) return;
    canvas.drawCircle(
      size.center(Offset.zero),
      size.shortestSide / 2,
      Paint()
        ..color = color.withValues(alpha: color.a * glow)
        // Only around it: a hollow circle's figure stays readable.
        ..maskFilter = MaskFilter.blur(BlurStyle.outer, 3 + 3 * glow),
    );
  }

  @override
  bool shouldRepaint(_HaloPainter old) =>
      old.breath != breath || old.color != color;
}

/// The program behind the halo and the light of a [GlowRing], from
/// `shaders/ring.frag`. Until it is loaded, or where it cannot be, the ring
/// has a plain soft halo.
class RingShader {
  static final program = ValueNotifier<ui.FragmentProgram?>(null);

  static Future<void> load({void Function(Object error)? onError}) async {
    if (program.value != null) return;
    try {
      program.value = await ui.FragmentProgram.fromAsset('shaders/ring.frag');
    } catch (e) {
      onError?.call(e);
    }
  }
}

/// Brings a progress ring to life. When first seen the ring is drawn from
/// the top with a glowing head, which is gone once it is there. From then on
/// a new [percent] only slides on from where the ring is, and when
/// [rippleValue] goes up, ripples run outwards and it lights up; when it
/// goes down, they run back into the ring. Otherwise
/// it stands by: an even halo breathes around it, and a light glides along
/// it. Nothing marks its end, so a full ring is a plain circle.
///
/// [builder] makes the ring with whatever stands in its middle, filled as far
/// as it is told, which is on its way during a slide. The
/// middle is shown from the first frame, so its figure is never a wrong one.
class GlowRing extends StatefulWidget {
  /// How far the ring is filled, 0 to 1.
  final double percent;
  final Color color;

  /// The colour of the ring's empty part.
  final Color track;

  /// From the centre to the middle of the ring's line.
  final double radius;
  final double strokeWidth;
  final num rippleValue;

  /// A change of [rippleValue] together with this is another day or fast,
  /// not something logged, and makes no ripples.
  final Object? rippleScope;

  /// Kept up to date with where the ring ends, also while it slides.
  final RingEnd? end;

  /// How it slides to a new [percent].
  final Duration slide;
  final Curve slideCurve;

  final RevealKey? once;
  final Widget Function(BuildContext context, double shown) builder;

  const GlowRing({
    super.key,
    required this.percent,
    required this.color,
    required this.track,
    required this.radius,
    required this.strokeWidth,
    required this.rippleValue,
    this.rippleScope,
    this.end,
    this.slide = const Duration(milliseconds: 800),
    this.slideCurve = AppMotion.emphasized,
    this.once,
    required this.builder,
  });

  /// [percent] as the ring is to show it: whole from where its round ends
  /// meet. Drawn as it is, they would leave a notch in a circle that looks
  /// complete.
  static double closed(
    double percent, {
    required double radius,
    required double strokeWidth,
  }) => percent >= 1 - strokeWidth / (2 * math.pi * radius) ? 1 : percent;

  @override
  State<GlowRing> createState() => _GlowRingState();
}

class _GlowRingState extends State<GlowRing> with TickerProviderStateMixin {
  late final AnimationController _ripple;
  late final AnimationController _move;
  late final CurvedAnimation _moved;
  late double _from;

  /// The way the ripples run.
  bool _inwards = false;

  final _halo = _RingLight(inside: false);
  final _inner = _RingLight(inside: true);

  /// Where the ring ends right now.
  double get _tip => _tipTowards(widget.percent);

  double _tipTowards(double percent) =>
      _from + (percent - _from) * _moved.value;

  @override
  void initState() {
    super.initState();
    _from = widget.percent;
    _move = AnimationController(
      vsync: this,
      duration: widget.slide,
      value: 1,
    );
    _moved = CurvedAnimation(parent: _move, curve: widget.slideCurve);
    _ripple = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
      value: 1,
    );
  }

  @override
  void didUpdateWidget(covariant GlowRing old) {
    super.didUpdateWidget(old);
    if (old.percent != widget.percent) {
      _from = _tipTowards(old.percent);
      _moved.curve = widget.slideCurve;
      _move.duration = widget.slide;
      // A timer's small steps need no slide of their own.
      if (motionOff(context) || (widget.percent - old.percent).abs() < 0.005) {
        _move.value = 1;
      } else {
        _move.forward(from: 0);
      }
    }
    // Less than one is the same sum, added up in another order.
    if ((widget.rippleValue - old.rippleValue).abs() >= 0.5 &&
        widget.rippleScope == old.rippleScope &&
        !motionOff(context)) {
      _inwards = widget.rippleValue < old.rippleValue;
      _ripple.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _moved.dispose();
    _move.dispose();
    _ripple.dispose();
    _halo.dispose();
    _inner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Breathing(
        builder: (context, breath) => Reveal(
        once: widget.once,
        duration: const Duration(milliseconds: 2600),
        delay: const Duration(milliseconds: 150),
        curve: Curves.linear,
        builder: (context, t) => Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            // Boundaries, so that a breath draws only the glow anew.
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _BackPainter(
                    widget,
                    t,
                    _ripple,
                    breath,
                    _move,
                    () => _tip,
                    _halo,
                  ),
                ),
              ),
            ),
            RepaintBoundary(
              child: ClipPath(
                clipper: _RingClipper(widget, t),
                child: AnimatedBuilder(
                  animation: _move,
                  builder: (context, _) {
                    final tip = _tip.clamp(0.0, 1.0);
                    widget.end?.turns = tip;
                    return widget.builder(context, tip);
                  },
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _GlowPainter(
                      widget,
                      t,
                      _ripple,
                      breath,
                      _move,
                      () => _tip,
                      _inner,
                      _inwards,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      );
}

/// Where a [GlowRing] ends right now, 0 to 1 from the top, for whoever draws
/// something that belongs to its end.
class RingEnd {
  double turns = 0;
}

/// The part of the entrance in which the ring is drawn.
double _drawn(double t) => _part(t, 0, 0.46, Curves.easeInOutCubic);

Offset _onRing(Offset centre, double radius, double turns) {
  final angle = -math.pi / 2 + 2 * math.pi * turns;
  return centre + Offset(math.cos(angle), math.sin(angle)) * radius;
}

/// How bright the ring stands by, 0 to 1: never dark between two breaths.
double _standBy(double breath) =>
    0.58 + 0.42 * math.pow(math.sin(breath * math.pi), 2);

/// How bright it is altogether: as it stands by, fully right after it was
/// drawn, and while something was just logged.
double _light(double t, double breath, double ripple) {
  final drawn = _part(t, 0.46, 1);
  return math.max(
    _part(t, 0.46, 0.64) * math.max(_standBy(breath), 1 - drawn),
    ripple < 1 ? math.sin(ripple * math.pi) : 0.0,
  );
}

/// One of the two layers `shaders/ring.frag` draws.
class _RingLight {
  final bool inside;
  ui.FragmentShader? _shader;

  _RingLight({required this.inside});

  /// False where there is no such program.
  bool paint(
    Canvas canvas,
    Offset centre,
    GlowRing ring, {
    required double turns,
    required double glow,
    required double breath,
  }) {
    final program = RingShader.program.value;
    if (program == null) return false;
    if (glow < 0.01) return true;
    final shader = _shader ??= program.fragmentShader();
    var i = 0;
    for (final value in [
      centre.dx,
      centre.dy,
      ring.radius,
      ring.strokeWidth,
      turns,
      ring.color.r,
      ring.color.g,
      ring.color.b,
      glow,
      // The light runs along the ring once with each breath, one round right
      // after the other.
      breath,
      inside ? 1.0 : 0.0,
    ]) {
      shader.setFloat(i++, value);
    }
    canvas.drawRect(
      Rect.fromCircle(
        center: centre,
        radius:
            ring.radius + ring.strokeWidth * (inside ? 0.5 : 2.1) + (inside ? 1 : 0),
      ),
      Paint()..shader = shader,
    );
    return true;
  }

  void dispose() => _shader?.dispose();
}

/// Behind the ring: its empty track while the real one is still covered,
/// and the halo it stands by with.
class _BackPainter extends CustomPainter {
  final GlowRing ring;
  final Animation<double> t;
  final Animation<double> ripple;
  final Animation<double> breath;
  final double Function() tip;
  final _RingLight halo;

  _BackPainter(
    this.ring,
    this.t,
    this.ripple,
    this.breath,
    Listenable move,
    this.tip,
    this.halo,
  ) : super(
        repaint: Listenable.merge([
          t,
          ripple,
          breath,
          move,
          RingShader.program,
        ]),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    if (_drawn(t.value) < 1) {
      canvas.drawCircle(
        centre,
        ring.radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ring.strokeWidth
          ..color = ring.track,
      );
    }
    if (ring.percent <= 0) return;
    final glow = _light(t.value, breath.value, ripple.value);
    if (glow < 0.01 ||
        halo.paint(
          canvas,
          centre,
          ring,
          turns: tip(),
          glow: glow,
          breath: breath.value,
        )) {
      return;
    }
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: ring.radius),
      -math.pi / 2,
      2 * math.pi * tip(),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = ring.strokeWidth * 1.25
        ..color = ring.color
            .withValues(alpha: 0.6 * glow)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, ring.strokeWidth * 0.6),
    );
  }

  @override
  bool shouldRepaint(_BackPainter old) => true;
}

/// Uncovers the ring from the top, clockwise, and its middle at once.
class _RingClipper extends CustomClipper<Path> {
  final GlowRing ring;
  final Animation<double> t;

  _RingClipper(this.ring, this.t) : super(reclip: t);

  @override
  Path getClip(Size size) {
    final drawn = _drawn(t.value);
    if (drawn >= 1) {
      return Path()..addRect((Offset.zero & size).inflate(1000));
    }
    final centre = size.center(Offset.zero);
    final half = ring.strokeWidth / 2;
    final path = Path()
      // A little less than the hole, or the covered ring shows as a hairline.
      ..addOval(
        Rect.fromCircle(center: centre, radius: ring.radius - half - 1),
      );
    if (drawn > 0 && ring.percent > 0) {
      path
        // The round start of the line reaches back over the top.
        ..addOval(Rect.fromCircle(
          center: _onRing(centre, ring.radius, 0),
          radius: half,
        ))
        ..moveTo(centre.dx, centre.dy)
        ..arcTo(
          Rect.fromCircle(center: centre, radius: ring.radius + half + 1),
          -math.pi / 2,
          2 * math.pi * drawn * ring.percent,
          false,
        )
        ..close();
    }
    return path;
  }

  @override
  bool shouldReclip(_RingClipper old) => true;
}

class _GlowPainter extends CustomPainter {
  final GlowRing ring;
  final Animation<double> t;
  final Animation<double> ripple;
  final Animation<double> breath;

  /// Where the ring ends right now.
  final double Function() tip;
  final _RingLight light;

  /// Ripples run into the ring instead of away from it.
  final bool inwards;

  _GlowPainter(
    this.ring,
    this.t,
    this.ripple,
    this.breath,
    Listenable move,
    this.tip,
    this.light,
    this.inwards,
  ) : super(
        repaint: Listenable.merge([
          t,
          ripple,
          breath,
          move,
          RingShader.program,
        ]),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final drawn = _drawn(t.value);
    _paintRipples(canvas, centre);
    final settled = _part(t.value, 0.6, 1);
    var lit = false;
    if (ring.percent > 0) {
      lit = light.paint(
        canvas,
        centre,
        ring,
        turns: tip(),
        glow: _light(t.value, breath.value, ripple.value),
        breath: breath.value,
      );
    }
    // The shader has a light of its own; two would look like pieces.
    if (settled > 0 && (ring.percent <= 0 || !lit)) {
      _paintGlide(canvas, centre, settled);
    }
    if (ring.percent <= 0 || t.value <= 0) return;

    final width = ring.strokeWidth;
    final turns = drawn < 1 ? ring.percent * drawn : tip();
    final head = _onRing(centre, ring.radius, turns);
    if (drawn < 1) {
      _paintTrail(canvas, centre, turns, Colors.white, 0.65);
      // Stands in for the line's round end, which is still covered.
      canvas.drawCircle(head, width / 2, Paint()..color = ring.color);
    }

    // Bright while drawing. Then it goes out for good: a mark left at the
    // end would keep a full ring from being one circle.
    final glow = 1 - _part(t.value, 0.46, 0.64, Curves.easeOutCubic);
    if (glow < 0.01) return;
    canvas
      ..drawCircle(
        head,
        width * (0.7 + 0.45 * glow),
        Paint()
          ..color = ring.color.withValues(alpha: 0.7 * glow)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 0.6),
      )
      ..drawCircle(
        head,
        width * 0.24,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.9 * glow)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * 0.06),
      );
  }

  /// The light that glides along the ring with every breath; around the
  /// whole of it while it is still empty.
  void _paintGlide(Canvas canvas, Offset centre, double settled) {
    final v = _part(breath.value, 0.12, 0.72);
    if (v <= 0 || v >= 1) return;
    final empty = ring.percent <= 0;
    _paintTrail(
      canvas,
      centre,
      (empty ? 1 : tip()) * Curves.easeInOutSine.transform(v),
      empty ? ring.color : Colors.white,
      0.75 * settled * math.sin(v * math.pi),
      soft: true,
    );
  }

  /// Light up to [turns] on the ring, brightest at its front, which
  /// [soft] fades out too.
  void _paintTrail(
    Canvas canvas,
    Offset centre,
    double turns,
    Color color,
    double alpha, {
    bool soft = false,
  }) {
    final sweep = 2 * math.pi * turns;
    final length = math.min(sweep, 1.1);
    if (length <= 0.01) return;
    final from = -math.pi / 2 + sweep - length;
    final box = Rect.fromCircle(center: centre, radius: ring.radius);
    canvas.drawArc(
      box,
      from,
      length,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ring.strokeWidth * 0.55
        ..maskFilter = soft
            ? MaskFilter.blur(BlurStyle.normal, ring.strokeWidth * 0.12)
            : null
        ..shader = SweepGradient(
          endAngle: length,
          colors: [
            color.withValues(alpha: 0),
            color.withValues(alpha: alpha),
            color.withValues(alpha: soft ? 0 : alpha),
          ],
          stops: const [0, 0.7, 1],
          transform: GradientRotation(from),
        ).createShader(box),
    );
  }

  void _paintRipples(Canvas canvas, Offset centre) {
    if (ripple.value >= 1) return;
    for (final start in const [0.0, 0.22]) {
      final v = _part(ripple.value, start, start + 0.78);
      if (v <= 0 || v >= 1) continue;
      // How far out it is, 0 to 1; the further, the fainter.
      final far = inwards ? 1 - v : v;
      final out = Curves.easeOutCubic.transform(far);
      canvas.drawCircle(
        centre,
        ring.radius + ring.strokeWidth / 2 + 30 * out,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3 * (1 - far) + 0.5
          ..color = ring.color.withValues(alpha: 0.5 * (1 - far)),
      );
    }
  }

  @override
  bool shouldRepaint(_GlowPainter old) => true;
}

/// A band of light that runs once across a card when it is first seen.
class Sheen extends StatelessWidget {
  final RevealKey once;
  final BorderRadius borderRadius;
  final Widget child;

  const Sheen({
    super.key,
    required this.once,
    required this.borderRadius,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Reveal(
        once: once,
        delay: const Duration(milliseconds: 350),
        duration: const Duration(milliseconds: 1100),
        curve: Curves.easeInOut,
        builder: (context, t) => CustomPaint(
          foregroundPainter: _SheenPainter(t, borderRadius),
          child: child,
        ),
      );
}

class _SheenPainter extends CustomPainter {
  final Animation<double> t;
  final BorderRadius borderRadius;

  _SheenPainter(this.t, this.borderRadius) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    if (v <= 0 || v >= 1) return;
    final box = Offset.zero & size;
    // From just outside the left edge to just outside the right one.
    final at = -1.8 + 3.6 * v;
    canvas.drawRRect(
      borderRadius.toRRect(box),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment(at - 0.55, -0.6),
          end: Alignment(at + 0.55, 0.6),
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.32),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(box),
    );
  }

  @override
  bool shouldRepaint(_SheenPainter old) =>
      old.t != t || old.borderRadius != borderRadius;
}

/// Something finished: [child] springs in while rings and sparks in
/// [colors] fly out from behind it.
class SuccessBurst extends StatelessWidget {
  final List<Color> colors;
  final Widget child;

  const SuccessBurst({super.key, required this.colors, required this.child});

  @override
  Widget build(BuildContext context) => Reveal(
        duration: const Duration(milliseconds: 1700),
        delay: const Duration(milliseconds: 150),
        curve: Curves.linear,
        builder: (context, t) => CustomPaint(
          painter: _BurstPainter(t, colors),
          child: ScaleTransition(
            scale: t.drive(CurveTween(
              curve: const Interval(0, 0.6, curve: ElasticOutCurve(0.6)),
            )),
            child: child,
          ),
        ),
      );
}

class _BurstPainter extends CustomPainter {
  static const _sparks = 22;

  final Animation<double> t;
  final List<Color> colors;

  _BurstPainter(this.t, this.colors) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    if (t.value <= 0 || t.value >= 1) return;
    final centre = size.center(Offset.zero);
    final start = size.shortestSide / 2;
    for (var i = 0; i < 2; i++) {
      final v = _part(t.value, 0.08 + 0.14 * i, 0.7 + 0.14 * i);
      if (v <= 0 || v >= 1) continue;
      canvas.drawCircle(
        centre,
        start + 70 * Curves.easeOutCubic.transform(v),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4 * (1 - v) + 0.5
          ..color = colors[i % colors.length].withValues(alpha: 0.6 * (1 - v)),
      );
    }
    final v = _part(t.value, 0.08, 1);
    final out = Curves.easeOutQuart.transform(v);
    for (var i = 0; i < _sparks; i++) {
      // Fixed but uneven, so it does not look like a clock face.
      final angle = 2 * math.pi * (i + 0.35 * math.sin(i * 7.0)) / _sparks;
      final reach = 60 + 45 * (0.5 + 0.5 * math.sin(i * 12.9));
      final way = Offset(math.cos(angle), math.sin(angle));
      final at = centre + way * (start * 0.8 + reach * out);
      canvas.drawLine(
        at,
        at + way * (9 * (1 - v)),
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 4.5 * (1 - v) + 0.5
          ..color = colors[i % colors.length].withValues(alpha: 1 - v),
      );
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t || old.colors != colors;
}
