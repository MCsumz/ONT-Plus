import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

final homeSyncServerScript = File(
  'tools/home_sync_server/ont_plus_sync_server.py',
);

/// The real server (tools/home_sync_server) on a free port, in a temp dir.
class HomeSyncTestServer {
  final Process process;
  final int port;

  /// Where a tunnel would lead to.
  final int webPort;
  final Directory data;

  HomeSyncTestServer(this.process, this.port, this.webPort, this.data);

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
    final probes = [
      for (var i = 0; i < 2; i++)
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    ];
    final [port, webPort] = [for (final probe in probes) probe.port];
    for (final probe in probes) {
      await probe.close();
    }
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
        // Older versions do not know it.
        if (script == null) ...['--web-port', '$webPort'],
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
    return HomeSyncTestServer(process, port, webPort, data);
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

/// Stands in for a tunnel: passes everything on, and keeps what it sees.
class TestTunnel {
  final ServerSocket _server;
  final seen = BytesBuilder();
  var connections = 0;

  TestTunnel._(this._server);

  static Future<TestTunnel> start(int to) async {
    final tunnel = TestTunnel._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    tunnel._server.listen((phone) async {
      tunnel.connections++;
      final server = await Socket.connect(InternetAddress.loopbackIPv4, to);
      void pass(Socket from, Socket on) => from.listen(
        (data) {
          tunnel.seen.add(data);
          on.add(data);
        },
        onDone: on.destroy,
        onError: (_) => on.destroy(),
      );
      pass(phone, server);
      pass(server, phone);
    });
    return tunnel;
  }

  /// Runs [body] with every public address leading here, without the TLS of
  /// a real tunnel.
  Future<T> lead<T>(Future<T> Function() body) =>
      HttpOverrides.runWithHttpOverrides(body, _ToTunnel(_server.port));

  Future<void> stop() => _server.close();
}

class _ToTunnel extends HttpOverrides {
  final int port;

  _ToTunnel(this.port);

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (uri, _, _) =>
            Socket.startConnect(InternetAddress.loopbackIPv4, port);
}
