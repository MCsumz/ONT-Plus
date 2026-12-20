// Reads stored versions of the ONT+ home sync server (bundle.bin or the
// files in history/) and prints their goals, settings and profile — to look
// up what a setting was before a sync changed it.
//
//   fvm dart run tools/home_sync_server/peek_versions.dart 00000005.bin ...
//
// Asks for the sync passphrase without echoing it; nothing is written.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/sync_cipher.dart';

void main(List<String> files) {
  if (files.isEmpty) {
    stderr.writeln('Usage: peek_versions.dart <version file>...');
    exit(64);
  }
  stdout.write('Sync passphrase: ');
  if (stdin.hasTerminal) stdin.echoMode = false;
  final passphrase = stdin.readLineSync() ?? '';
  if (stdin.hasTerminal) stdin.echoMode = true;
  stdout.writeln();
  final cipher = SyncCipher(HomeSyncKeys.deriveNow(passphrase).encryption);

  const encoder = JsonEncoder.withIndent('  ');
  for (final path in files) {
    final file = File(path);
    stdout.writeln('══ $path  (${file.lastModifiedSync().toLocal()})');
    final List<int> plain;
    try {
      plain = cipher.decrypt(file.readAsBytesSync());
    } on SyncCipherException {
      stdout.writeln('   Wrong passphrase, or not a sync version.\n');
      continue;
    }
    final archive = ZipDecoder().decodeBytes(plain);
    Object? read(String name) {
      final entry = archive.findFile(name);
      return entry == null
          ? null
          : jsonDecode(utf8.decode(entry.content as List<int>));
    }

    final settings = read('sync_settings.json');
    if (settings is Map) {
      stdout.writeln('Name: ${settings['name']}');
    }
    for (final (title, name) in [
      (
        'Goals (macro split, calorie adjustment, meal shares, water)',
        'goal_settings.json',
      ),
      ('Profile', 'user_profile.json'),
      ('App settings', 'app_preferences.json'),
    ]) {
      final json = read(name);
      if (json == null) continue;
      stdout.writeln('-- $title');
      stdout.writeln(encoder.convert(json));
    }
    stdout.writeln();
  }
}
