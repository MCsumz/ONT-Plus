import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/seen_builder.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

// The settings as in Cycle Tracker, Knocknote and Family Docs, by the same
// author. By hand from their shared kit, which is private.

/// An icon on its own strong colour, which tells the groups apart.
class _GroupIcon extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _GroupIcon(this.icon, this.color);

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(
      icon,
      size: 22,
      color: color.computeLuminance() > 0.25
          ? const Color(0xFF1B1B1B)
          : Colors.white,
    ),
  );
}

/// One group of the You tab, in a card of its own and closed until it is
/// opened, so that the page is easy to take in. Without [children] it is a
/// single setting, and [onTap] opens it.
///
/// What is in it gets built once the page is in sight and at rest, one group in
/// each frame, or at the latest as the finger comes down. So opening only has to
/// move it, and it is kept from then on. It can be turned round on its way.
///
/// One inside another lies in the other's card.
class FoldGroup extends StatefulWidget {
  /// For tests and screen readers: `you-` and this.
  final String id;
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;

  /// A dot on the icon: there is something new in it.
  final bool badge;
  final VoidCallback? onTap;
  final List<Widget> children;

  const FoldGroup({
    super.key,
    required this.id,
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.badge = false,
    this.onTap,
    this.children = const [],
  });

  /// Whether [context] is a row in a group, which then has no frame and no box
  /// around its icon: the group's card is enough.
  static bool around(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_InGroup>() != null;

  /// How a row's title is written: lighter in a group, whose own title stands
  /// out.
  static TextStyle? rowTitle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium?.copyWith(
        fontWeight: around(context) ? FontWeight.w500 : FontWeight.w700,
      );

  @override
  State<FoldGroup> createState() => _FoldGroupState();
}

class _InGroup extends InheritedWidget {
  const _InGroup({required super.child});

  @override
  bool updateShouldNotify(_InGroup old) => false;
}

class _FoldGroupState extends State<FoldGroup>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  /// Settles, and never swings.
  static final _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 440),
  );

  /// The last bit cannot be seen, and would only keep the phone busy.
  static const _near = Tolerance(distance: 0.002, velocity: 0.02);

  late final _size = AnimationController(vsync: this)
    ..addStatusListener((_) => setState(() {}));
  late final _turn = _size.drive(Tween(begin: 0.0, end: 0.5));
  bool _isOpen = false;
  bool _built = false;

  bool get _single => widget.children.isEmpty;

  /// The list would forget that it is open once it is out of sight, and build
  /// it all again in the middle of scrolling back.
  @override
  bool get wantKeepAlive => _built;

  bool get _inSight =>
      Visibility.of(context) && TickerMode.valuesOf(context).enabled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_built || _single || !_inSight) return;
    whenAtRest(wanted: () => mounted && !_built && _inSight, act: _prepare);
  }

  void _prepare() {
    setState(() => _built = true);
    updateKeepAlive();
  }

  void _toggle() {
    setState(() {
      _isOpen = !_isOpen;
      _built = true;
    });
    updateKeepAlive();
    final to = _isOpen ? 1.0 : 0.0;
    if (motionOff(context)) {
      _size.value = to;
      return;
    }
    // From where it is now, with the speed it has.
    final way = SpringSimulation(
      _spring,
      _size.value,
      to,
      _size.velocity,
      snapToEnd: true,
      tolerance: _near,
    );
    _isOpen ? _size.animateWith(way) : _size.animateBackWith(way);
  }

  @override
  void dispose() {
    _size.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final muted = _muted(context);
    final closed = _size.isDismissed;
    final subtitle = widget.subtitle;
    final nested = FoldGroup.around(context);
    final header = Semantics(
      identifier: 'you-${widget.id}',
      expanded: _single ? null : _isOpen,
      child: Listener(
        onPointerDown: _single || _built ? null : (_) => _prepare(),
        child: ListTile(
          shape: const RoundedRectangleBorder(
            borderRadius: Dimens.borderRadiusL,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: Dimens.spacing16,
            vertical: Dimens.spacing4,
          ),
          leading: Badge(
            isLabelVisible: widget.badge,
            child: _GroupIcon(widget.icon, widget.color),
          ),
          title: Text(
            widget.title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: nested ? FontWeight.w600 : FontWeight.w700,
            ),
          ),
          subtitle: subtitle == null
              ? null
              : Text(
                  subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
          trailing: _single
              ? Icon(Icons.chevron_right_rounded, color: muted)
              : RotationTransition(
                  turns: _turn,
                  child: Icon(Icons.expand_more_rounded, color: muted),
                ),
          onTap: _single ? widget.onTap : _toggle,
        ),
      ),
    );
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widget.children,
    );
    // Kept when closed, so what was done inside stays as it was.
    final inside = !_built || _single
        ? null
        : Offstage(
            offstage: closed,
            child: TickerMode(
              enabled: !closed,
              child: AnimatedBuilder(
                animation: _size,
                builder: (context, child) => ClipRect(
                  // Only on the move: it costs on every frame scrolled.
                  clipBehavior: _size.isCompleted ? Clip.none : Clip.hardEdge,
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: _size.value.clamp(0.0, 1.0),
                    child: child,
                  ),
                ),
                // Drawn once, then only moved.
                child: RepaintBoundary(
                  child: Material(
                    type: MaterialType.transparency,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: Dimens.spacing8),
                      child: _InGroup(child: rows),
                    ),
                  ),
                ),
              ),
            ),
          );
    // Drawn by itself: while one group opens, the others only move.
    if (nested) {
      // No card in a card: open, it lies in a hollow of its own, which comes
      // with the rows.
      final hollow = _palette(context).canvas;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Dimens.spacing8),
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _size,
            builder: (context, child) => DecoratedBox(
              decoration: BoxDecoration(
                color: hollow.withValues(alpha: _size.value.clamp(0.0, 1.0)),
                borderRadius: Dimens.borderRadiusL,
              ),
              child: child,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [header, ?inside],
              ),
            ),
          ),
        ),
      );
    }
    return RepaintBoundary(
      child: AppCard(
        padding: EdgeInsets.zero,
        // The header's ripple is rounded like the card instead.
        clipped: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [header, ?inside],
        ),
      ),
    );
  }
}

/// A heading between the rows of a [FoldGroup].
class FoldHead extends StatelessWidget {
  final String label;

  const FoldHead(this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing16,
        Dimens.spacing16,
        Dimens.spacing4,
      ),
      child: Text(
        label,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// The icon of a row in a [FoldGroup]: without a box, and as wide as the
/// group's own, so that all titles stand below each other.
class RowIcon extends StatelessWidget {
  final Widget icon;

  /// Only if it means something, such as for deleting.
  final Color? color;

  const RowIcon(this.icon, {super.key, this.color});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 40,
    child: IconTheme(
      data: IconThemeData(color: color ?? _muted(context), size: 24),
      child: Center(child: icon),
    ),
  );
}

AppPalette _palette(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? AppPalette.dark
    : AppPalette.light;

Color _muted(BuildContext context) => _palette(context).textMuted;
