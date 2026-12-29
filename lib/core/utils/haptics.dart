import 'dart:async';

import 'package:flutter/services.dart';

/// The app's short vibrations. The phone's own touch feedback setting
/// decides whether they are felt.
abstract final class Haptics {
  /// Something was picked, such as another tab.
  static void tick() => unawaited(HapticFeedback.selectionClick());

  /// Something was deleted.
  static void removed() => unawaited(HapticFeedback.mediumImpact());

  /// Something was logged.
  static void saved() => unawaited(HapticFeedback.lightImpact());
}
