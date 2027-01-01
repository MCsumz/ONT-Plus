import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/utils/app_log.dart';
import 'package:opennutritracker/core/utils/frame_watch.dart';
import 'package:opennutritracker/core/utils/sentry_config.dart';

FrameTiming _frame({required int build, required int draw}) => FrameTiming(
  vsyncStart: 0,
  buildStart: 0,
  buildFinish: build,
  rasterStart: build,
  rasterFinish: build + draw,
  rasterFinishWallTime: build + draw,
);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('ont_log'));
  tearDown(() => dir.deleteSync(recursive: true));

  AppLog open() => AppLog(
    dir: () async => dir,
    now: () => DateTime(2026, 12, 29, 18, 5, 7, 123),
  );

  test('keeps what happened across starts, from info up', () async {
    final log = open()
      ..addRecord(LogRecord(Level.INFO, 'Synced', 'HomeSync'))
      ..addRecord(LogRecord(Level.FINE, 'Searching for skyr', 'Search'))
      ..addRecord(
        LogRecord(Level.SEVERE, 'Import failed', 'Import', 'no space'),
      );
    await log.flush();
    expect(
      await open().read(),
      '2026-12-29 18:05:07 INFO HomeSync: Synced\n'
      '2026-12-29 18:05:07 SEVERE Import: Import failed: no space\n',
    );
    await open().clear();
    expect(await open().read(), isEmpty);
  });

  test('counts what repeats instead of filling up with it', () async {
    final log = open();
    for (var i = 0; i < 500; i++) {
      log.add('CRASH', 'Flutter', 'overflow');
    }
    log.add('INFO', 'App', 'next');
    final lines = (await log.read()).trimRight().split('\n');
    expect(lines, hasLength(3));
    expect(lines[1], contains('499 more'));
  });

  test('stays small', () async {
    final log = open();
    for (var i = 0; i < 1500; i++) {
      log.add('INFO', 'App', '$i ${'x' * 600}');
      if (i % 50 == 0) await log.flush();
    }
    final text = await log.read();
    expect(text.length, lessThan(500 * 1024));
    expect(text, contains('1499 '));
  });

  test('leaves out addresses, and only those', () {
    String clean(String text) => AppLog.withoutAddresses(text);
    expect(
      clean(
        'ClientException with SocketException: Connection refused, '
        'address = 192.168.1.20, port = 8787, '
        'uri=https://my-server.home:8787/v1/state?profile=me',
      ),
      'ClientException with SocketException: Connection refused, '
      'address = [address], port = 8787, uri=https://[address]',
    );
    expect(clean("Failed host lookup: 'nas.fritz.box'"), isNot(contains('nas')));
    expect(clean('to 10.0.0.7:443 and fe80::1ff:fe23:4567%wlan0'),
        'to [address] and [address]');
    expect(clean('mail me@example.com'), 'mail [email]');
    expect(
      clean('GET https://world.openfoodfacts.org/cgi/search.pl?search=skyr'),
      'GET https://world.openfoodfacts.org/cgi/search.pl?\u2026',
    );
    expect(clean('ONT+ 2.8.20 took 14:05:07'), 'ONT+ 2.8.20 took 14:05:07');
  });

  test('notes how smoothly a screen ran', () async {
    final log = <String>[];
    final listening = Logger.root.onRecord.listen((r) => log.add(r.message));
    final watch = FrameWatch()
      ..add([for (var i = 0; i < 190; i++) _frame(build: 2000, draw: 4000)], 120)
      ..add([for (var i = 0; i < 10; i++) _frame(build: 3000, draw: 21000)], 120)
      ..tab = 'You'
      // Too few to say anything about, until it is shown again.
      ..add([for (var i = 0; i < 70; i++) _frame(build: 1000, draw: 1000)], 120)
      ..tab = 'Diary'
      ..add([_frame(build: 1000, draw: 1000)], 120)
      ..tab = 'You'
      ..add([for (var i = 0; i < 70; i++) _frame(build: 1000, draw: 1000)], 120)
      ..report();
    await listening.cancel();
    expect(watch, isNotNull);
    expect(log, [
      'Home tab: 200 frames at 120 Hz, 10 late (5.0 %), '
          'build 2.0 ms, slowest 1 % 3.0, worst 3.0, '
          'draw 4.0 ms, slowest 1 % 21.0, worst 21.0',
      'You tab: 140 frames at 120 Hz, 0 late (0.0 %), '
          'build 1.0 ms, slowest 1 % 1.0, worst 1.0, '
          'draw 1.0 ms, slowest 1 % 1.0, worst 1.0',
    ]);
  });

  test('without a real address there is no crash reporting', () {
    expect(isCrashReportingConfigured('DNS_URL'), isFalse);
    expect(isCrashReportingConfigured(''), isFalse);
    expect(isCrashReportingConfigured('https://k@o1.example/2'), isTrue);
  });
}
