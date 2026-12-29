import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/sliding_tabs.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/haptics.dart';

class GlassNavItem {
  /// Semantics identifier.
  final String id;
  final IconData icon;
  final IconData selectedIcon;

  /// Shown in place of the icon, e.g. the profile's picture.
  final Widget? leading;
  final String label;

  const GlassNavItem({
    required this.id,
    required this.icon,
    required this.selectedIcon,
    this.leading,
    required this.label,
  });
}

/// The main tabs on a bar of glass that floats over the page, for a
/// [Scaffold] with `extendBody`.
///
/// A lens lies over the open tab. It flows to a tapped one like a drop, and
/// can be slid along the bar with a finger: it lights up and enlarges what it
/// passes, takes the pages along by [drag] and opens the tab it is let go
/// over.
class GlassNavBar extends StatefulWidget {
  final List<GlassNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Lies in the middle, between the tabs. The lens passes under it.
  final Widget? button;

  /// Room kept free for [button].
  final double gap;

  final TabDrag? drag;

  const GlassNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.button,
    this.gap = 64,
    this.drag,
  });

  @override
  State<GlassNavBar> createState() => _GlassNavBarState();
}

const _height = 66.0;
const _margin = 12.0;
const _maxWidth = 520.0;

class _GlassNavBarState extends State<GlassNavBar>
    with SingleTickerProviderStateMixin {
  late final _lens = _Lens(widget.selectedIndex.toDouble());
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  _Track _track = const _Track(width: 1, gap: 0, count: 1, rtl: false);

  /// How far the lens was from the finger when touched; it closes up as the
  /// finger moves.
  double _grab = 0;
  int _over = 0;

  /// The pages follow the lens to another tab, past the ones in between, as
  /// they do when it is slid.
  bool _leads = false;

  /// Where the pages were when they started to follow.
  double _leadFrom = 0;

  int get _end => widget.items.length - 1;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _lens.addListener(() {
      if (_lens.held) {
        widget.drag?.move(_lens.centre);
      } else if (_leads) {
        // The lens may swing a hair past its tab, the pages stop there.
        final to = _lens.target;
        widget.drag?.move(
          _lens.centre.clamp(math.min(_leadFrom, to), math.max(_leadFrom, to)),
        );
      }
    });
  }

  @override
  void didUpdateWidget(covariant GlassNavBar old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex && !_lens.held) {
      _lens.target = widget.selectedIndex.toDouble();
      _leadFrom = widget.drag?.at ?? _lens.centre;
      _leads = widget.drag != null && !motionOff(context);
      _move();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _lens.dispose();
    super.dispose();
  }

  void _move() {
    if (motionOff(context)) {
      _lens.jump();
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration now) {
    final dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (!_lens.advance(math.min(dt, 0.05))) return;
    _ticker.stop();
    if (_leads) {
      _leads = false;
      widget.drag?.release(_lens.target.round());
    }
  }

  void _press(bool down) {
    _lens.pressed = down;
    _move();
  }

  void _select(int i) {
    if (i != widget.selectedIndex) widget.onSelected(i);
  }

  void _onSlideStart(DragStartDetails details) {
    _leads = false;
    _lens.held = true;
    _grab = _lens.centre - _track.tabAt(details.localPosition.dx);
    _over = _lens.centre.round().clamp(0, _end);
  }

  void _onSlide(DragUpdateDetails details) {
    _grab *= 0.85;
    _lens.target = (_track.tabAt(details.localPosition.dx) + _grab)
        .clamp(-0.1, _end + 0.1);
    final over = _lens.target.round().clamp(0, _end);
    if (over != _over) {
      _over = over;
      Haptics.tick();
    }
    _move();
  }

  void _letGo(int i) {
    _lens
      ..held = false
      ..target = i.toDouble();
    widget.drag?.release(i);
    _press(false);
    _select(i);
  }

  void _onSlideEnd(DragEndDetails details) {
    final velocity = (details.primaryVelocity ?? 0) * (_track.rtl ? -1 : 1);
    _letGo(
      (_lens.target + velocity / _track.slot * 0.08).round().clamp(0, _end),
    );
  }

  void _onSlideCancel() {
    if (_lens.held) _letGo(widget.selectedIndex);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final page = theme.scaffoldBackgroundColor;
    final isIOS = theme.platform == TargetPlatform.iOS;
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    return Stack(
      children: [
        // The page fades out towards the edge.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    page.withValues(alpha: 0),
                    page.withValues(alpha: 0.9),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            _margin,
            10,
            _margin,
            math.max(12, isIOS ? safe - 12 : safe + 6),
          ),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxWidth),
              child: SizedBox(
                height: _height,
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: LayoutBuilder(builder: _bar),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _bar(BuildContext context, BoxConstraints constraints) {
    _track = _Track(
      width: constraints.maxWidth,
      gap: widget.gap,
      count: widget.items.length,
      rtl: Directionality.of(context) == TextDirection.rtl,
    );
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        Listener(
          onPointerDown: (_) => _press(true),
          onPointerUp: (_) => _press(false),
          onPointerCancel: (_) => _press(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapUp: (details) {
              final i = _track.tapped(details.localPosition.dx);
              if (i != null) _select(i);
            },
            onHorizontalDragStart: _onSlideStart,
            onHorizontalDragUpdate: _onSlide,
            onHorizontalDragEnd: _onSlideEnd,
            onHorizontalDragCancel: _onSlideCancel,
            child: RepaintBoundary(child: _glass(context)),
          ),
        ),
        if (widget.button case final button?) Center(child: button),
      ],
    );
  }

  Widget _glass(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final accent = theme.colorScheme.primary;
    // Blurring the page behind it anew in every frame is what makes many
    // Android phones stutter. There the glass is not see-through.
    final blurred = theme.platform == TargetPlatform.iOS;
    const radius = BorderRadius.all(Radius.circular(_height / 2));
    final tint = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        for (final color in isDark
            ? [
                Color.lerp(const Color(0xFF45423C), accent, 0.05)!,
                Color.lerp(const Color(0xFF2A2824), accent, 0.03)!,
              ]
            : [Colors.white, Color.lerp(Colors.white, accent, 0.07)!])
          color.withValues(alpha: !blurred ? 1 : (isDark ? 0.62 : 0.7)),
      ],
    );
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.16),
                blurRadius: 22,
                offset: const Offset(0, 6),
                blurStyle: BlurStyle.outer,
              ),
            ],
          ),
        ),
        if (blurred)
          ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: DecoratedBox(decoration: BoxDecoration(gradient: tint)),
            ),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(gradient: tint, borderRadius: radius),
          ),
        CustomPaint(painter: _RimPainter(isDark)),
        // Left out under the lens, which shows its own.
        ClipPath(
          clipper: _LensClip(_lens, _track, outside: true),
          child: _row(palette.textMuted, inLens: false),
        ),
        IgnorePointer(
          child: ExcludeSemantics(
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                CustomPaint(
                  painter: _LensPainter(_lens, _track, accent, isDark),
                ),
                ClipPath(
                  clipper: _LensClip(_lens, _track),
                  child: AnimatedBuilder(
                    animation: _lens,
                    builder: (context, row) => Transform.scale(
                      scale: 1.05 + 0.1 * _lens.lift,
                      origin: Offset(
                        _track.middleOf(_lens) - _track.width / 2,
                        0,
                      ),
                      child: row,
                    ),
                    child: _row(accent, inLens: true),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(Color color, {required bool inLens}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: _Track.inset),
    child: Row(
      children: [
        for (final (i, item) in widget.items.indexed) ...[
          if (i * 2 == widget.items.length) SizedBox(width: widget.gap),
          Expanded(
            child: inLens
                ? _tab(item, color, lit: true)
                : Semantics(
                    identifier: item.id,
                    container: true,
                    button: true,
                    inMutuallyExclusiveGroup: true,
                    selected: i == widget.selectedIndex,
                    label: item.label,
                    excludeSemantics: true,
                    onTap: () => _select(i),
                    child: _tab(item, color, lit: false),
                  ),
          ),
        ],
      ],
    ),
  );

  Widget _tab(GlassNavItem item, Color color, {required bool lit}) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      SizedBox(
        height: 27,
        child: item.leading == null
            ? Icon(lit ? item.selectedIcon : item.icon, color: color, size: 25)
            // A ring in the tab colour marks the picture as selected.
            : FittedBox(
                child: Container(
                  padding: const EdgeInsets.all(1),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: lit ? color : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: item.leading,
                ),
              ),
      ),
      const SizedBox(height: 1),
      // A long word shrinks a little before it is cut off.
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _track.slot * 1.15),
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Where the tabs lie on the bar: evenly, but for the gap in the middle, and
/// from the right in a right-to-left script.
class _Track {
  static const inset = 4.0;

  final double width;
  final double gap;
  final int count;
  final bool rtl;

  const _Track({
    required this.width,
    required this.gap,
    required this.count,
    required this.rtl,
  });

  double get slot => (width - 2 * inset - gap) / count;

  /// The last tab before the gap.
  int get _before => (count + 1) ~/ 2 - 1;

  /// Pixels from the bar's start to where tab [i] begins. Between tabs it is
  /// in between, so the lens crosses the gap on the way over it.
  double _startOf(double i) =>
      inset + i * slot + (i - _before).clamp(0.0, 1.0) * gap;

  /// The other way round: the tab, or place between tabs, whose middle is at
  /// [dx] on the bar.
  double tabAt(double dx) {
    final x = (rtl ? width - dx : dx) - inset - slot / 2;
    final edge = _before * slot;
    if (x <= edge) return x / slot;
    if (x <= edge + slot + gap) return _before + (x - edge) / (slot + gap);
    return (x - gap) / slot;
  }

  /// The tab at [dx], null in the gap.
  int? tapped(double dx) {
    final i = tabAt(dx).round().clamp(0, count - 1);
    final start = _startOf(i.toDouble());
    final x = rtl ? width - dx : dx;
    final isEnd = i == 0 || i == count - 1;
    return isEnd || (x >= start && x <= start + slot) ? i : null;
  }

  double middleOf(_Lens lens) {
    final (left, right) = _edges(lens);
    return (left + right) / 2;
  }

  (double, double) _edges(_Lens lens) {
    final start = _startOf(lens.start);
    final end = _startOf(lens.end) + slot;
    return rtl ? (width - end, width - start) : (start, end);
  }

  RRect shapeOf(_Lens lens, double height) {
    final (left, right) = _edges(lens);
    final up = lens.lift.clamp(0.0, 1.2);
    final squash = ((lens.end - lens.start).abs() * 5).clamp(0.0, 7.0);
    final box = Rect.fromLTRB(
      left - 3 * up,
      inset - 5 * up + squash,
      right + 3 * up,
      height - inset + 5 * up - squash,
    );
    return RRect.fromRectAndRadius(box, Radius.circular(box.height / 2));
  }

  @override
  bool operator ==(Object other) =>
      other is _Track &&
      other.width == width &&
      other.gap == gap &&
      other.count == count &&
      other.rtl == rtl;

  @override
  int get hashCode => Object.hash(width, gap, count, rtl);
}

/// The lens as a drop: each of its two ends hangs on a spring of its own. The
/// one ahead pulls harder, so it stretches on its way and draws together
/// where it arrives. Tapping and sliding are the same motion, so it never
/// jumps from one to the other.
class _Lens extends ChangeNotifier {
  _Lens(this.target) : start = target, end = target;

  /// The tab each end belongs to; the same one at rest.
  double start;
  double end;
  double _vStart = 0;
  double _vEnd = 0;

  /// 0 lies on the bar, 1 is lifted by a finger.
  double lift = 0;
  double _vLift = 0;

  double target;
  bool held = false;
  bool pressed = false;

  double get centre => (start + end) / 2;

  double get _up => pressed || held ? 1 : 0;

  void jump() {
    start = end = target;
    lift = _vStart = _vEnd = _vLift = 0;
    notifyListeners();
  }

  /// Moves on by [dt] seconds. True once everything has come to rest.
  bool advance(double dt) {
    final steps = math.max(1, (dt * 240).ceil());
    final h = dt / steps;
    double pull(double x, double v, double to, double k, double damping) =>
        k * (to - x) - 2 * damping * math.sqrt(k) * v;
    for (var i = 0; i < steps; i++) {
      final forward = target >= centre;
      final lead = held ? 900.0 : 300.0;
      final trail = held ? 520.0 : 150.0;
      _vStart += h * pull(start, _vStart, target, forward ? trail : lead, 0.92);
      _vEnd += h * pull(end, _vEnd, target, forward ? lead : trail, 0.92);
      _vLift += h * pull(lift, _vLift, _up, 260, 0.9);
      start += h * _vStart;
      end += h * _vEnd;
      lift += h * _vLift;
    }
    final rests =
        (start - target).abs() < 0.001 &&
        (end - target).abs() < 0.001 &&
        (lift - _up).abs() < 0.002 &&
        _vStart.abs() < 0.01 &&
        _vEnd.abs() < 0.01 &&
        _vLift.abs() < 0.01;
    if (rests) {
      start = end = target;
      lift = _up;
      _vStart = _vEnd = _vLift = 0;
    }
    notifyListeners();
    return rests;
  }
}

class _LensClip extends CustomClipper<Path> {
  final _Lens lens;
  final _Track track;
  final bool outside;

  _LensClip(this.lens, this.track, {this.outside = false})
    : super(reclip: lens);

  @override
  Path getClip(Size size) {
    final path = Path()..addRRect(track.shapeOf(lens, size.height));
    if (!outside) return path;
    return path
      ..addRect((Offset.zero & size).inflate(20))
      ..fillType = PathFillType.evenOdd;
  }

  @override
  bool shouldReclip(_LensClip old) => old.track != track;
}

/// Light caught by an edge, brightest at two opposite corners.
Paint _rim(Rect box, bool isDark, double strength) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = 1.2
  ..shader = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      for (final a in isDark
          ? const [0.5, 0.1, 0.06, 0.3]
          : const [1.0, 0.5, 0.3, 0.9])
        Colors.white.withValues(alpha: math.min(1, a * strength)),
    ],
    stops: const [0, 0.35, 0.65, 1],
  ).createShader(box);

class _RimPainter extends CustomPainter {
  final bool isDark;

  const _RimPainter(this.isDark);

  @override
  void paint(Canvas canvas, Size size) {
    final box = (Offset.zero & size).deflate(0.6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(box.height / 2)),
      _rim(box, isDark, 0.8),
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) => old.isDark != isDark;
}

class _LensPainter extends CustomPainter {
  final _Lens lens;
  final _Track track;
  final Color accent;
  final bool isDark;

  _LensPainter(this.lens, this.track, this.accent, this.isDark)
    : super(repaint: lens);

  @override
  void paint(Canvas canvas, Size size) {
    final shape = track.shapeOf(lens, size.height);
    final box = shape.outerRect;
    final up = lens.lift.clamp(0.0, 1.0);
    canvas
      ..drawRRect(
        shape,
        Paint()
          ..color = accent.withValues(alpha: 0.22 + 0.28 * up)
          ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 9),
      )
      ..drawRRect(
        shape,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: isDark ? 0.2 : 0.9),
              accent.withValues(alpha: isDark ? 0.14 : 0.16),
            ],
          ).createShader(box),
      )
      ..drawRRect(shape.deflate(0.6), _rim(box, isDark, 1.2));
  }

  @override
  bool shouldRepaint(_LensPainter old) =>
      old.track != track || old.accent != accent || old.isDark != isDark;
}
