import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final homeSyncServerScript = File(
  'tools/home_sync_server/ont_plus_sync_server.py',
);

/// The real server (tools/home_sync_server) on a free port, in a temp dir.
class HomeSyncTestServer {
  final Process process;
  final int port;
  final Directory data;

  HomeSyncTestServer(this.process, this.port, this.data);

  /// [script] runs another server version; [photoGraceSeconds] is how
  /// long an unused photo is kept.
  static Future<HomeSyncTestServer> start(
    String passphrase, {
    File? script,
    int? photoGraceSeconds,
  }) async {
    final path = (script ?? homeSyncServerScript).path;
    final data = await Directory.systemTemp.createTemp('ont_home_sync');
    final passFile = File('${data.path}/pass')..writeAsStringSync(passphrase);
    final init = await Process.run('python3', [
      path,
      'init',
      '--data',
      '${data.path}/store',
      '--passphrase-file',
      passFile.path,
    ]);
    expect(init.exitCode, 0, reason: '${init.stdout}${init.stderr}');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    final process = await Process.start(
      'python3',
      [
        path,
        'serve',
        '--data',
        '${data.path}/store',
        '--bind',
        '127.0.0.1',
        '--port',
        '$port',
      ],
      environment: {
        'ONT_PLUS_PHOTO_GRACE_SECONDS': ?photoGraceSeconds?.toString(),
      },
    );
    final ready = Completer<void>();
    process.stdout.transform(utf8.decoder).listen((line) {
      if (line.contains('ONT+ home sync on') && !ready.isCompleted) {
        ready.complete();
      }
    });
    process.stderr.transform(utf8.decoder).listen(stderr.write);
    await ready.future.timeout(const Duration(seconds: 10));
    return HomeSyncTestServer(process, port, data);
  }

  String authKeyHex() =>
      (jsonDecode(File('${data.path}/store/config.json').readAsStringSync())
              as Map)['authKey']
          as String;

  /// The photos the server holds.
  List<String> photos() {
    final dir = Directory('${data.path}/store/photos');
    if (!dir.existsSync()) return const [];
    return dir.listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
  }

  /// The diary as stored now, still sealed.
  int bundleSize() => File('${data.path}/store/bundle.bin').lengthSync();

  List<String> history() {
    final dir = Directory('${data.path}/store/history');
    if (!dir.existsSync()) return const [];
    return dir.listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
  }

  Future<void> stop() async {
    process.kill();
    await process.exitCode;
    await data.delete(recursive: true);
  }
}
