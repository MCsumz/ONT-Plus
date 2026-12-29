import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

/// A switch kept on this phone only, in a small file in the app's support
/// folder. On until it is switched off.
class PhoneSetting extends ValueNotifier<bool> {
  PhoneSetting({
    required this.fileName,
    required this.key,
    Future<Directory> Function()? folder,
  }) : _folder = folder ?? getApplicationSupportDirectory,
       super(true);

  static final _log = Logger('PhoneSetting');

  final String fileName;
  final String key;
  final Future<Directory> Function() _folder;

  Future<File> get _file async => File('${(await _folder()).path}/$fileName');

  Future<void> load() async {
    try {
      final file = await _file;
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString());
      if (json is Map && json[key] is bool) value = json[key] as bool;
    } catch (e) {
      _log.fine('$key not read: $e');
    }
  }

  Future<void> set(bool on) async {
    value = on;
    try {
      final file = await _file;
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({key: on}), flush: true);
    } catch (e) {
      _log.warning('$key not kept: $e');
    }
  }
}

/// Whether the menu is liquid glass where the phone can show it.
class GlassMenuSetting extends PhoneSetting {
  GlassMenuSetting({super.folder})
    : super(fileName: 'ont_look.json', key: 'glassMenu');

  static final instance = GlassMenuSetting();
}

/// Whether ONT+ asks who is using it at the start, on a phone with more
/// than one profile.
class AskProfileSetting extends PhoneSetting {
  AskProfileSetting({super.folder})
    : super(fileName: 'ont_profiles.json', key: 'askAtStart');

  static final instance = AskProfileSetting();
}
