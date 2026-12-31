import 'dart:async';

/// Has a new version looked for as long as the app is in front: right away
/// each time it gets there, and then again every so often, so that one that
/// comes out meanwhile is told of as well.
///
/// How often GitHub is really asked is up to `AppUpdater.checkIfDue`. The rest
/// only sees whether what it found can be shown by now, as nothing is put over
/// a page someone is busy with.
class AppUpdateWatch {
  static const every = Duration(minutes: 1);

  final Future<void> Function() look;
  Timer? _again;

  AppUpdateWatch(this.look);

  void setInFront(bool inFront) {
    if (!inFront) return dispose();
    if (_again != null) return;
    _again = Timer.periodic(every, (_) => unawaited(look()));
    unawaited(look());
  }

  void dispose() {
    _again?.cancel();
    _again = null;
  }
}
