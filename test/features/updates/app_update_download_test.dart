import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opennutritracker/features/updates/data/app_update_store.dart';
import 'package:opennutritracker/features/updates/domain/app_update.dart';
import 'package:opennutritracker/features/updates/domain/app_updater.dart';
import 'package:package_info_plus/package_info_plus.dart';

// Downloads from a real server on this machine, which redirects as GitHub
// does, loses the connection midway or cannot go on from a part.

/// Only the server of the test, never GitHub itself.
class _LocalClient extends http.BaseClient {
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      request.url.host == '127.0.0.1'
      ? _inner.send(request)
      : throw http.ClientException('No internet', request.url);

  @override
  void close() => _inner.close();
}

void main() {
  late HttpServer server;
  late Directory dir;
  late AppUpdateStore store;
  late List<String> installed;
  final data = [for (var i = 0; i < 300000; i++) (i * 7 + i ~/ 251) % 256];

  /// Bytes after which the connection is lost, one per request.
  final cuts = <int>[];
  final ranges = <String?>[];
  var status = 200;
  var ignoresRange = false;
  void Function()? onRequest;

  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'ONT+',
      packageName: 'x.develop',
      version: '2.8.19-plus',
      buildNumber: '1',
      buildSignature: '',
    );
    cuts.clear();
    ranges.clear();
    status = 200;
    ignoresRange = false;
    onRequest = null;
    installed = [];
    dir = Directory.systemTemp.createTempSync('ont_download');
    store = AppUpdateStore(
      supportDir: () async => dir,
      cacheDir: () async => dir,
    );
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) {
      final response = request.response;
      if (request.uri.path == '/release') {
        response.redirect(Uri.parse('/file'));
        return;
      }
      onRequest?.call();
      final range = request.headers.value('range');
      ranges.add(range);
      response.statusCode = status;
      var from = 0;
      if (range != null && !ignoresRange && status == 200) {
        from = int.parse(range.substring(6, range.length - 1));
        response
          ..statusCode = 206
          ..headers.set(
            'content-range',
            'bytes $from-${data.length - 1}/${data.length}',
          );
      }
      if (cuts.isNotEmpty) {
        // Less than announced: the server hangs up.
        response.contentLength = data.length - from;
        response.add(data.sublist(from, cuts.removeAt(0)));
        response.close().ignore();
        return;
      }
      response.add(data.sublist(from));
      response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  AppUpdater updater() => AppUpdater(
    store: store,
    client: _LocalClient.new,
    pause: Duration.zero,
    install: (path) async {
      installed.add(path);
      return true;
    },
  );

  /// Has found 2.8.20, as [size] bytes with [hash].
  Future<void> found({int? size, String? hash}) => store.write(
    AppUpdateState(
      lastCheck: DateTime.now(),
      latest: AppUpdate(
        version: '2.8.20',
        apk: AppUpdateFile(
          url: Uri.parse('http://127.0.0.1:${server.port}/release'),
          size: size ?? data.length,
          sha256: hash ?? '${sha256.convert(data)}',
        ),
      ),
    ),
  );

  File file([String end = '']) =>
      File('${dir.path}/updates/ONT-Plus-2.8.20.apk$end');

  void writePart(List<int> bytes) => file('.part')
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  test('goes on by itself where the connection was lost', () async {
    await found();
    cuts.addAll([100000, 180000]);
    final it = updater();
    await it.load();
    await it.downloadAndInstall();
    expect(ranges, hasLength(3));
    expect(ranges.first, isNull);
    // From what had arrived, never from the start.
    expect(ranges[1], startsWith('bytes='));
    expect(ranges[1], isNot('bytes=0-'));
    expect(File(installed.single).readAsBytesSync(), data);
    expect(it.isReady, isTrue);
    expect(it.isWanted, isFalse);
    expect(it.problem, isNull);
  });

  test('gives up for now when nothing arrives, and goes on later', () async {
    await found();
    status = 503;
    final it = updater();
    await it.load();
    await it.downloadAndInstall();
    expect(installed, isEmpty);
    expect(it.problem, AppUpdateProblem.offline);
    expect(it.isWanted, isTrue);
    // Closed and opened again: on its way without being asked.
    status = 200;
    writePart(data.sublist(0, 1000));
    ranges.clear();
    final again = updater();
    await again.setInFront(true);
    expect(ranges, ['bytes=1000-']);
    expect(installed, hasLength(1));
    // Once only.
    await again.setInFront(true);
    expect(installed, hasLength(1));
  });

  test('put off or skipped after a lost connection, it stays put', () async {
    for (final answer in [
      (AppUpdater it) => it.postpone(),
      (AppUpdater it) => it.skip(),
    ]) {
      await found();
      status = 503;
      final it = updater();
      await it.load();
      await it.downloadAndInstall();
      expect(it.isWanted, isTrue);
      await answer(it);
      expect(it.isWanted, isFalse);
      status = 200;
      ranges.clear();
      await updater().setInFront(true);
      expect(ranges, isEmpty);
      expect(installed, isEmpty);
    }
  });

  test('ready in the background, it installs on the way back', () async {
    await found();
    final it = updater();
    await it.load();
    onRequest = () => it.setInFront(false);
    await it.downloadAndInstall();
    expect(installed, isEmpty);
    expect(it.isReady, isTrue);
    expect(await it.checkIfDue(), isFalse, reason: 'already on its way');
    await it.setInFront(true);
    expect(installed, hasLength(1));
    expect(ranges, hasLength(1));
  });

  test('a part that does not fit is dropped', () async {
    await found();
    writePart(List.filled(1000, 0));
    final it = updater();
    await it.load();
    await it.downloadAndInstall();
    expect(it.problem, AppUpdateProblem.damaged);
    expect(it.isWanted, isFalse);
    expect(file().parent.listSync(), isEmpty);

    // A server that cannot go on sends all of it, over the part.
    ignoresRange = true;
    writePart(List.filled(1000, 0));
    await it.downloadAndInstall();
    expect(File(installed.single).readAsBytesSync(), data);
  });

  test('neither too long nor another file is ever opened', () async {
    for (final (size, hash) in [(1000, null), (null, 'a' * 64)]) {
      await found(size: size, hash: hash);
      final it = updater();
      await it.load();
      await it.downloadAndInstall();
      expect(it.problem, AppUpdateProblem.damaged);
      expect(file().parent.listSync(), isEmpty);
    }
    expect(installed, isEmpty);
  });

  test('cancelled and asked for again right away, it still arrives', () async {
    await found();
    final it = updater();
    await it.load();
    Future<void>? again;
    onRequest = () {
      if (again != null) return;
      it.cancelDownload();
      again = it.downloadAndInstall();
    };
    await it.downloadAndInstall();
    await again;
    expect(installed, hasLength(1));
    expect(it.progress, isNull);
    expect(it.isWanted, isFalse);
  });

  test('a cancelled one stays cancelled', () async {
    await found();
    final it = updater();
    await it.load();
    onRequest = () => it.cancelDownload();
    await it.downloadAndInstall();
    expect(it.problem, isNull);
    expect(it.isWanted, isFalse);
    await updater().setInFront(true);
    expect(installed, isEmpty);
    expect(ranges, hasLength(1));
  });

  group('downloads do not pile up', () {
    List<String> kept() => [
      for (final f in Directory('${dir.path}/updates').listSync())
        f.uri.pathSegments.last,
    ];

    void opensAs(String version) => PackageInfo.setMockInitialValues(
      appName: 'ONT+',
      packageName: 'x.develop',
      version: '$version-plus',
      buildNumber: '1',
      buildSignature: '',
    );

    setUp(() async {
      await found();
      final it = updater();
      await it.load();
      await it.downloadAndInstall();
      File('${dir.path}/updates/ONT-Plus-2.8.18.apk.part').createSync();
      expect(kept(), hasLength(2));
    });

    test('installed, all are gone when the new version first opens', () async {
      opensAs('2.8.20');
      await updater().setInFront(true);
      expect(kept(), isEmpty);
      expect(installed, hasLength(1));
    });

    test('not installed yet, only that one is kept', () async {
      final it = updater();
      await it.load();
      expect(kept(), ['ONT-Plus-2.8.20.apk']);
      expect(it.isReady, isTrue);
    });

    test('skipped, it is not kept either', () async {
      final it = updater();
      await it.load();
      await it.skip();
      expect(kept(), isEmpty);
      expect(it.isReady, isFalse);
    });

    test('a newer one found drops it right away', () async {
      final it = AppUpdater(
        store: store,
        client: () => MockClient(
          (_) async => http.Response(
            jsonEncode({
              'tag_name': 'v2.8.21-plus.1',
              'assets': <Object>[],
            }),
            200,
          ),
        ),
      );
      await it.load();
      expect(it.isReady, isTrue);
      expect(await it.check(), isTrue);
      expect(it.available?.version, '2.8.21');
      expect(kept(), isEmpty);
      expect(it.isReady, isFalse);
    });
  });
}
