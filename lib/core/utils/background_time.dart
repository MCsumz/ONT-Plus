import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

/// Asks iOS for the time to finish something after the app is left; it
/// suspends an app within a few seconds otherwise. Android keeps the
/// process running, so there the work simply runs.
abstract final class BackgroundTime {
  static const _channel = MethodChannel('ont_plus/background_time');
  static final _log = Logger('BackgroundTime');

  static Future<T> during<T>(Future<T> Function() work) async {
    if (!Platform.isIOS) return work();
    int? task;
    try {
      task = await _channel.invokeMethod<int>('begin');
    } catch (e, st) {
      _log.warning('No extra background time', e, st);
    }
    try {
      return await work();
    } finally {
      if (task != null) {
        try {
          await _channel.invokeMethod<void>('end', task);
        } catch (e, st) {
          _log.warning('Could not end the background time', e, st);
        }
      }
    }
  }
}
