import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';

/// A day's logged entries under each other. A deleted one slides out to the
/// side and the rows below slide up after it; for a logged or pasted one
/// they make room and it slides in, the same way backwards.
///
/// It goes by what changes in [items], so an entry deleted elsewhere, such
/// as on the other phone, leaves the same way. A swiped row is sent off
/// with [AnimatedRowsState.leave], without waiting for the reload.
class AnimatedRows<T> extends StatefulWidget {
  final List<T> items;
  final String Function(T item) idOf;

  /// The day shown: another day's entries are simply there.
  final DateTime day;

  /// Whether an entry that is gone was only moved to another list. Its row
  /// closes without sliding out.
  final bool Function(String id)? wasMoved;

  /// Whether an entry that joined or is gone was carried by hand, which
  /// shows its own way there.
  final bool Function(String id)? wasCarried;
  final Widget Function(BuildContext context, T item) builder;

  const AnimatedRows({
    super.key,
    required this.items,
    required this.idOf,
    required this.day,
    this.wasMoved,
    this.wasCarried,
    required this.builder,
  });

  @override
  State<AnimatedRows<T>> createState() => AnimatedRowsState<T>();
}

class _Leaving {
  final bool slides;
  final done = Completer<void>();

  _Leaving({required this.slides});
}

class AnimatedRowsState<T> extends State<AnimatedRows<T>> {
  /// What is shown: [AnimatedRows.items] and the rows still leaving.
  late List<T> _rows;
  final Map<String, _Leaving> _leaving = {};

  /// Rows that have left but are still listed, until the reload drops them.
  final Set<String> _gone = {};

  /// Entries that joined with the last update.
  /// In order, so that several pasted ones follow each other.
  List<String> _joined = const [];

  Set<String> _ids(List<T> items) => items.map(widget.idOf).toSet();

  @override
  void initState() {
    super.initState();
    _rows = widget.items;
  }

  /// Sends the row of entry [id] off; completes once it is gone.
  Future<void> leave(String id) {
    final already = _leaving[id];
    if (already != null) return already.done.future;
    if (!mounted || !_ids(_rows).contains(id)) return Future.value();
    if (motionOff(context)) {
      setState(() => _gone.add(id));
      return Future.value();
    }
    final leaving = _Leaving(slides: true);
    setState(() => _leaving[id] = leaving);
    return leaving.done.future;
  }

  void _onGone(String id) {
    final leaving = _leaving[id];
    if (!mounted || leaving == null) return;
    setState(() {
      _leaving.remove(id);
      if (_ids(widget.items).contains(id)) _gone.add(id);
      _rows = _merged();
    });
    leaving.done.complete();
  }

  /// The listed items, with the leaving rows kept where they were.
  List<T> _merged() {
    final listed = _ids(widget.items);
    final rows = [...widget.items];
    for (final (i, item) in _rows.indexed) {
      final id = widget.idOf(item);
      if (_leaving.containsKey(id) && !listed.contains(id)) {
        rows.insert(math.min(i, rows.length), item);
      }
    }
    return rows;
  }

  void _dropLeaving() {
    for (final leaving in _leaving.values) {
      leaving.done.complete();
    }
    _leaving.clear();
  }

  @override
  void didUpdateWidget(covariant AnimatedRows<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final listed = _ids(widget.items);
    final before = _ids(oldWidget.items);
    bool carried(String id) => widget.wasCarried?.call(id) ?? false;
    final joined = listed.difference(before)..removeWhere(carried);
    final removed = before.difference(listed)..removeWhere(carried);
    _joined = const [];
    if (!DateUtils.isSameDay(widget.day, oldWidget.day)) {
      _dropLeaving();
    } else {
      _joined = joined.toList();
      // One at a time: a list that changes as a whole is other content,
      // such as another profile's, not something deleted.
      if (joined.isEmpty &&
          removed.length == 1 &&
          !_gone.contains(removed.single) &&
          !motionOff(context) &&
          Visibility.of(context)) {
        final id = removed.single;
        _leaving.putIfAbsent(
          id,
          () => _Leaving(slides: !(widget.wasMoved?.call(id) ?? false)),
        );
      }
    }
    _gone.removeWhere((id) => !listed.contains(id));
    _rows = _merged();
  }

  @override
  void dispose() {
    _dropLeaving();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final item in _rows)
            if (!_gone.contains(widget.idOf(item))) _row(context, item),
        ],
      );

  Widget _row(BuildContext context, T item) {
    final id = widget.idOf(item);
    final leaving = _leaving[id];
    return AnimatedRow(
      key: ValueKey('row-$id'),
      enter: _joined.contains(id),
      order: math.max(0, _joined.indexOf(id)),
      leaving: leaving != null,
      slides: leaving?.slides ?? true,
      onGone: () => _onGone(id),
      child: widget.builder(context, item),
    );
  }
}

/// One row of [AnimatedRows].
class AnimatedRow extends StatefulWidget {
  /// Open the row when it first shows, instead of it simply being there.
  final bool enter;

  /// Its turn among several that open together.
  final int order;
  final bool leaving;

  /// Whether a leaving row slides out, or just fades as it closes.
  final bool slides;
  final VoidCallback? onGone;
  final Widget child;

  const AnimatedRow({
    super.key,
    this.enter = false,
    this.order = 0,
    this.leaving = false,
    this.slides = true,
    this.onGone,
    required this.child,
  });

  @override
  State<AnimatedRow> createState() => _AnimatedRowState();
}

class _AnimatedRowState extends State<AnimatedRow>
    with TickerProviderStateMixin {
  static const _way = Duration(milliseconds: 560);

  /// Coming in takes a little longer, to land softly.
  static const _wayIn = Duration(milliseconds: 780);
  late final Duration _wait =
      const Duration(milliseconds: 80) * math.min(widget.order, 6);

  late final AnimationController _enter;
  late final AnimationController _leave;

  @override
  void initState() {
    super.initState();
    _enter = AnimationController(
      vsync: this,
      duration: _wait + _wayIn,
      value: widget.enter ? 0 : 1,
    );
    _leave = AnimationController(
      vsync: this,
      duration: _way,
    )..addStatusListener((status) {
        if (status.isCompleted) widget.onGone?.call();
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_enter.isCompleted) return;
    if (motionOff(context)) {
      _enter.value = 1;
    } else {
      _enter.forward();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedRow old) {
    super.didUpdateWidget(old);
    if (widget.leaving && !old.leaving) _leave.forward(from: 0);
  }

  @override
  void dispose() {
    _enter.dispose();
    _leave.dispose();
    super.dispose();
  }

  static double _phase(double v, double from, double to, Curve curve) =>
      curve.transform(((v - from) / (to - from)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([_enter, _leave]),
        builder: (context, child) {
          final wait = _wait.inMicroseconds / (_wait + _wayIn).inMicroseconds;
          final enter = _phase(_enter.value, wait, 1, Curves.linear);
          final leave = _leave.value;
          final slides = widget.slides;
          // The rows below follow while the last of it is still leaving; on
          // the way in they make room while it is already coming.
          final open = _phase(enter, 0, 0.7, Curves.easeInOutCubic);
          final closed =
              _phase(leave, slides ? 0.4 : 0, 1, Curves.easeInOutCubic);
          final height = open * (1 - closed);
          final out = slides ? _phase(leave, 0, 0.5, Curves.easeInCubic) : 0.0;
          final away = 1 - _phase(enter, 0.2, 1, Curves.easeOutQuart);
          final shown = _phase(enter, 0.2, 0.75, Curves.easeOut);
          final side =
              Directionality.of(context) == TextDirection.rtl ? 1.1 : -1.1;
          return ClipRect(
            clipper: const _RowClipper(),
            // Off once open, or it would cut the card's shadow.
            clipBehavior: height < 1 ? Clip.hardEdge : Clip.none,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: height,
              child: FractionalTranslation(
                translation: Offset(side * math.max(out, away), 0),
                child: Opacity(
                  opacity: shown * (slides ? 1 - 0.6 * out : 1 - closed),
                  alwaysIncludeSemantics: true,
                  child: child,
                ),
              ),
            ),
          );
        },
        child: IgnorePointer(
          ignoring: widget.leaving,
          child: ExcludeSemantics(
            excluding: widget.leaving,
            child: widget.child,
          ),
        ),
      );
}

/// Cuts a closing row off above and below, not at the sides it slides over.
class _RowClipper extends CustomClipper<Rect> {
  const _RowClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-size.width, 0, 2 * size.width, size.height);

  @override
  bool shouldReclip(_RowClipper old) => false;
}
