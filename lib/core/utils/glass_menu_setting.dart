import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

/// Whether the menu is liquid glass where the phone can show it. On by
/// default. Kept on this phone only, in the app's support folder.
class GlassMenuSetting extends ValueNotifier<bool> {
  GlassMenuSetting({Future<Directory> Function()? folder})
    : _folder = folder ?? getApplicationSupportDirectory,
      super(true);

  static final instance = GlassMenuSetting();
  static final _log = Logger('GlassMenuSetting');

  final Future<Directory> Function() _folder;

  Future<File> get _file async => File('${(await _folder()).path}/ont_look.json');

  Future<void> load() async {
    try {
      final file = await _file;
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString());
      if (json is Map && json['glassMenu'] is bool) {
        value = json['glassMenu'] as bool;
      }
    } catch (e) {
      _log.fine('Glass menu setting not read: $e');
    }
  }

  Future<void> set(bool on) async {
    value = on;
    try {
      final file = await _file;
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({'glassMenu': on}), flush: true);
    } catch (e) {
      _log.warning('Glass menu setting not kept: $e');
    }
  }
}
