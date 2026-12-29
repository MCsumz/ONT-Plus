import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/haptics.dart';

/// The room around the card of an entry's row.
const _cardMargin = EdgeInsets.symmetric(
  horizontal: Dimens.spacing16,
  vertical: Dimens.spacing4,
);

/// The logged entry being carried, and where it would land. Shared by the
/// day's meal sections, since it can be taken from one to another.
class EntryDrag extends ChangeNotifier {
  EntryDrag._();

  static final EntryDrag instance = EntryDrag._();

  IntakeEntity? _entry;
  Object? _from;
  Object? _over;
  int _home = 0;
  int _slot = 0;
  Size _size = Size.zero;

  /// How fast the finger last moved sideways; the card sways with it.
  final ValueNotifier<double> sideways = ValueNotifier(0);

  IntakeEntity? get entry => _entry;

  /// The section it was taken from.
  Object? get from => _from;

  /// The size of its row.
  Size get size => _size;

  /// Its place in the section it was taken from.
  int get home => _home;

  /// Where the rows of [section] make room, counted without the entry
  /// itself. Held over no section at all it would go back.
  int? gapIn(Object section) {
    if (_entry == null) return null;
    if (identical(_over, section)) return _slot;
    return _over == null && identical(_from, section) ? _home : null;
  }

  void start(IntakeEntity entry, Object from, int home, Size size) {
    _entry = entry;
    _from = _over = from;
    _home = _slot = home;
    _size = size;
    sideways.value = 0;
    notifyListeners();
  }

  /// The section that finds the place again when the rows have moved
  /// under a finger that rests.
  VoidCallback? _again;

  void lookAgain() => _again?.call();

  void moveOver(Object section, int slot, VoidCallback again) {
    if (_entry != null) _again = again;
    if (_entry == null || (identical(_over, section) && _slot == slot)) return;
    _over = section;
    _slot = slot;
    Haptics.tick();
    notifyListeners();
  }

  void leave(Object section) {
    if (!identical(_over, section)) return;
    _over = null;
    _again = null;
    notifyListeners();
  }

  void end() {
    if (_entry == null) return;
    _entry = _from = _over = null;
    _again = null;
    notifyListeners();
  }

  /// Which place a row held with its middle at [y] would take among rows
  /// [heights] high from the top of their list. Another row makes way once
  /// the edge of the held one passes its middle.
  static int slotAt(double y, List<double> heights, double held) {
    var above = 0.0;
    for (final (i, height) in heights.indexed) {
      if (y <= above + (held + height) / 2) return i;
      above += height;
    }
    return heights.length;
  }
}

/// A place that opens and closes smoothly while an entry is carried, and at
/// once when it is let go: then the row itself is there instead.
class _Opening extends StatelessWidget {
  final bool open;
  final Widget Function(double t) builder;

  const _Opening({required this.open, required this.builder});

  @override
  Widget build(BuildContext context) {
    final carried = EntryDrag.instance.entry != null;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: open ? 1 : 0),
      duration: carried && !motionOff(context)
          ? const Duration(milliseconds: 260)
          : Duration.zero,
      curve: Curves.easeOutCubic,
      builder: (context, t, _) => builder(t),
    );
  }
}

/// Where the carried entry would land.
class EntryGap extends StatelessWidget {
  final bool open;

  const EntryGap({super.key, required this.open});

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return _Opening(
      open: open,
      builder: (t) => t == 0
          ? const SizedBox.shrink()
          // As a whole, not cut off: it grows and shrinks with its corners.
          : Container(
              height: (EntryDrag.instance.size.height - _cardMargin.vertical) *
                  t,
              margin: _cardMargin * t +
                  EdgeInsets.symmetric(
                    horizontal: _cardMargin.left * (1 - t),
                  ),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.10 * t),
                borderRadius: Dimens.borderRadiusM,
                border: Border.all(
                  color: accent.withValues(alpha: 0.45 * t),
                  width: 1.5,
                ),
              ),
            ),
    );
  }
}

/// A row, closed while its entry is carried.
class EntryPlace extends StatelessWidget {
  final bool carried;
  final Widget child;

  const EntryPlace({super.key, required this.carried, required this.child});

  @override
  Widget build(BuildContext context) => _Opening(
    open: !carried,
    builder: (t) => ClipRect(
      // Off once open, or it would cut the card's shadow.
      clipBehavior: t < 1 ? Clip.hardEdge : Clip.none,
      child: Align(heightFactor: t, child: child),
    ),
  );
}

/// The card under the finger: lifted off the page, swaying a little as it
/// is moved sideways.
class CarriedEntry extends StatefulWidget {
  final Widget child;

  const CarriedEntry({super.key, required this.child});

  @override
  State<CarriedEntry> createState() => _CarriedEntryState();
}

class _CarriedEntryState extends State<CarriedEntry>
    with SingleTickerProviderStateMixin {
  static const _most = 0.045;

  late final Ticker _ticker = createTicker(_tick);
  final _look = ValueNotifier<({double lift, double tilt})>((lift: 0, tilt: 0));
  double _pull = 0;

  @override
  void initState() {
    super.initState();
    EntryDrag.instance.sideways.addListener(_onMoved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (motionOff(context)) {
      _ticker.stop();
      _look.value = (lift: 1, tilt: 0);
    } else if (_look.value.lift < 1 && !_ticker.isActive) {
      _ticker.start();
    }
  }

  void _onMoved() {
    if (motionOff(context)) return;
    _pull = (EntryDrag.instance.sideways.value * 0.008).clamp(-_most, _most);
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration _) {
    final (:lift, :tilt) = _look.value;
    _pull *= 0.9;
    final next = (
      lift: lift > 0.995 ? 1.0 : lift + (1 - lift) * 0.2,
      tilt: tilt + (_pull - tilt) * 0.14,
    );
    // At rest it needs no more frames until it is moved again.
    if (next.lift == 1 && next.tilt.abs() < 0.0005 && _pull.abs() < 0.0005) {
      _look.value = (lift: 1, tilt: 0);
      _ticker.stop();
    } else {
      _look.value = next;
    }
  }

  @override
  void dispose() {
    EntryDrag.instance.sideways.removeListener(_onMoved);
    _ticker.dispose();
    _look.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final palette = Theme.of(context).brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
    return ValueListenableBuilder(
      valueListenable: _look,
      builder: (context, look, child) => Transform.rotate(
        angle: look.tilt,
        child: Transform.scale(
          scale: 1 + 0.035 * look.lift,
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: _cardMargin,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: Dimens.borderRadiusM,
                      boxShadow: [
                        BoxShadow(
                          color: palette.shadow,
                          blurRadius: 24 * look.lift,
                          offset: Offset(0, 12 * look.lift),
                        ),
                        BoxShadow(
                          color: accent.withValues(alpha: 0.22 * look.lift),
                          blurRadius: 20,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              child!,
            ],
          ),
        ),
      ),
      child: RepaintBoundary(child: widget.child),
    );
  }
}

/// Lets a row that was let go [from] beside its place glide into it.
class EntryLanding extends StatefulWidget {
  /// How far from its place it was let go; null for a row that was not.
  final Offset? from;
  final VoidCallback onLanded;
  final Widget child;

  const EntryLanding({
    super.key,
    required this.from,
    required this.onLanded,
    required this.child,
  });

  @override
  State<EntryLanding> createState() => _EntryLandingState();
}

class _EntryLandingState extends State<EntryLanding>
    with SingleTickerProviderStateMixin {
  late final AnimationController _way = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    value: 1,
  )..addStatusListener((status) {
      if (status.isCompleted && widget.from != null) widget.onLanded();
    });
  Offset _from = Offset.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_way.isCompleted && widget.from != null) _land();
  }

  @override
  void didUpdateWidget(EntryLanding old) {
    super.didUpdateWidget(old);
    if (widget.from != null && widget.from != old.from) _land();
  }

  void _land() {
    if (motionOff(context)) return;
    _from = widget.from!;
    _way.forward(from: 0);
  }

  @override
  void dispose() {
    _way.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _way,
      builder: (context, child) {
        final v = _way.value;
        // Past its place by a hair and back, as something set down.
        final left = 1 - Curves.easeOutBack.transform(v);
        final glow = 1 - Curves.easeIn.transform(v);
        return Transform.translate(
          offset: _from * left,
          child: Transform.scale(
            scale: 1 + 0.035 * left,
            child: CustomPaint(
              painter: v < 1 ? _Glow(accent, glow) : null,
              child: child,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _Glow extends CustomPainter {
  final Color color;
  final double strength;

  const _Glow(this.color, this.strength);

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      _cardMargin.deflateRect(Offset.zero & size),
      const Radius.circular(Dimens.radiusM),
    ),
    Paint()
      ..color = color.withValues(alpha: 0.35 * strength)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
  );

  @override
  bool shouldRepaint(_Glow old) =>
      old.strength != strength || old.color != color;
}
