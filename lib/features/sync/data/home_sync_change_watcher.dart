import 'dart:async';

import 'package:hive_ce/hive.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';

/// Calls [onChange] whenever something the home server sync carries is
/// written to this phone's database: an entry, a food, a recipe, the
/// profile or a setting, whichever screen it came from.
///
/// Left out are the boxes that change without the user: cached searches,
/// and the per-day totals, which follow from the entries.
class HomeSyncChangeWatcher {
  static final _log = Logger('HomeSyncChangeWatcher');

  final HiveDBProvider _db;
  final void Function() _onChange;
  final _subscriptions = <StreamSubscription<BoxEvent>>[];

  HomeSyncChangeWatcher(this._db, {required void Function() onChange})
    : _onChange = onChange;

  void start() {
    _db.addListener(_onProfileSwitched);
    _subscribe();
  }

  void stop() {
    _db.removeListener(_onProfileSwitched);
    _unsubscribe();
  }

  /// The new profile has its own boxes.
  void _onProfileSwitched() {
    _unsubscribe();
    _subscribe();
    _onChange();
  }

  void _subscribe() {
    final boxes = <Box<Object?> Function()>[
      () => _db.intakeBox,
      () => _db.userActivityBox,
      () => _db.weightLogBox,
      () => _db.waterIntakeBox,
      () => _db.fastingBox,
      () => _db.favouriteMealBox,
      () => _db.customMealBox,
      () => _db.recipeBox,
      () => _db.customActivityTemplateBox,
      () => _db.userBox,
      () => _db.profileBox,
      () => _db.configBox,
      () => _db.appConfigBox,
    ];
    for (final box in boxes) {
      try {
        _subscriptions.add(box().watch().listen((_) => _onChange()));
      } catch (e, st) {
        _log.warning('Cannot watch a box for changes', e, st);
      }
    }
  }

  void _unsubscribe() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }
}
