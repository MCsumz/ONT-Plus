import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Calls [act] as soon as nothing moves on the screen any more: after this
/// frame at the earliest, and only if it is still [wanted] then. What several
/// ask for comes in one frame each.
void whenAtRest({required bool Function() wanted, required VoidCallback act}) {
  final frames = SchedulerBinding.instance;
  frames.addPostFrameCallback((_) {
    if (!wanted()) return;
    // Something moves, or another one is just being built: after that.
    if (frames.hasScheduledFrame) return whenAtRest(wanted: wanted, act: act);
    act();
  });
}

/// A [BlocBuilder] for a tab's page that leaves a new state aside while the tab
/// is out of sight. Logging food on Home reloads the other tabs too, and
/// building them just then is felt in the animations one is looking at.
///
/// It catches up as its tab comes into sight, or before that once the screen has
/// been at rest for a while, so that the tab does not have to do it then.
class SeenBlocBuilder<B extends StateStreamable<S>, S> extends StatefulWidget {
  const SeenBlocBuilder({
    super.key,
    required this.bloc,
    required this.ready,
    required this.builder,
  });

  final B bloc;

  /// Whether the page shows its content with this state. Before, nothing is left
  /// aside: the page is to be there when its tab is first opened.
  final bool Function(S state) ready;
  final BlocWidgetBuilder<S> builder;

  /// Longer than the longest animation after a change.
  static const later = Duration(seconds: 4);

  @override
  State<SeenBlocBuilder<B, S>> createState() => _SeenBlocBuilderState<B, S>();
}

class _SeenBlocBuilderState<B extends StateStreamable<S>, S>
    extends State<SeenBlocBuilder<B, S>> {
  late StreamSubscription<S> _states;
  late S _shown = widget.bloc.state;
  bool _inSight = true;
  Timer? _later;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() => _states = widget.bloc.stream.listen(_onState);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inSight = Visibility.of(context);
    if (_inSight) _catchUp();
  }

  @override
  void didUpdateWidget(SeenBlocBuilder<B, S> old) {
    super.didUpdateWidget(old);
    if (old.bloc == widget.bloc) return;
    unawaited(_states.cancel());
    _listen();
    _catchUp();
  }

  @override
  void dispose() {
    _later?.cancel();
    unawaited(_states.cancel());
    super.dispose();
  }

  void _catchUp() {
    _later?.cancel();
    _later = null;
    _shown = widget.bloc.state;
  }

  void _onState(S state) {
    if (_inSight || !widget.ready(_shown)) return setState(_catchUp);
    _later?.cancel();
    _later = Timer(SeenBlocBuilder.later, _whenAtRest);
  }

  void _whenAtRest() {
    // Without a frame under way nothing would call back.
    SchedulerBinding.instance.scheduleFrame();
    whenAtRest(
      wanted: () => mounted && !_inSight && _shown != widget.bloc.state,
      act: () => setState(_catchUp),
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _shown);
}
