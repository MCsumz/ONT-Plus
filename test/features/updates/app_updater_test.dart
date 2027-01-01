import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/features/updates/data/app_update_store.dart';
import 'package:opennutritracker/features/updates/domain/app_update.dart';
import 'package:opennutritracker/features/updates/domain/app_updater.dart';
import 'package:opennutritracker/features/updates/presentation/app_update_sheet.dart';
import 'package:opennutritracker/features/updates/presentation/app_update_tile.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _repo = 'https://github.com/MCsumz/ONT-Plus/releases/download/';
final _apk = List.generate(5000, (i) => i % 251);

Map<String, dynamic> _release({
  String version = '2.8.20',
  String? digest,
  String host = _repo,
}) => {
  'tag_name': 'v$version-plus.1',
  'body':
      '## ONT+ $version: news\n\n- **Faster:** see [this](https://x.y)\n'
      '### Checksums (SHA-256)\n```\nabc\n```',
  'assets': [
    {
      'name': 'ONT-Plus-$version-plus.ipa',
      'size': 3,
      'digest': 'sha256:${'a' * 64}',
      'browser_download_url':
          '${host}v$version-plus.1/ONT-Plus-$version-plus.ipa',
    },
    {
      'name': 'ONT-Plus-$version-plus.apk',
      'size': _apk.length,
      'digest': digest ?? 'sha256:${sha256.convert(_apk)}',
      'browser_download_url':
          '${host}v$version-plus.1/ONT-Plus-$version-plus.apk',
    },
  ],
};

/// An updater without the disk, which widget tests can't wait for.
class _MemoryStore extends AppUpdateStore {
  AppUpdateState state = const AppUpdateState();
  @override
  Future<AppUpdateState> read() async => state;
  @override
  Future<void> write(AppUpdateState state) async => this.state = state;
  @override
  Future<bool> clearDownloads({String? keep}) async => false;
}

void main() {
  late Directory dir;
  late DateTime now;
  late List<Uri> asked;
  late List<String> installed;
  late Map<String, dynamic> release;

  /// Where the address of the newest release leads.
  late String Function() page;

  void running(String version, {String package = 'x.develop'}) =>
      PackageInfo.setMockInitialValues(
        appName: 'ONT+',
        packageName: package,
        version: version,
        buildNumber: '1',
        buildSignature: '',
      );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ont_updates');
    now = DateTime(2026, 12, 29, 12);
    asked = [];
    installed = [];
    release = _release();
    page = () =>
        'https://github.com/MCsumz/ONT-Plus/releases/tag/${release['tag_name']}';
    running('2.8.19-plus');
  });
  tearDown(() async {
    // A cancelled download may still be taking its file away.
    for (var i = 0; ; i++) {
      try {
        return dir.deleteSync(recursive: true);
      } on FileSystemException {
        if (i == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  http.Client client() => MockClient((request) async {
    asked.add(request.url);
    if (request.url.path.endsWith('/releases/latest') &&
        request.url.host == 'github.com') {
      expect(request.followRedirects, isFalse);
      return http.Response('', 302, headers: {'location': page()});
    }
    if (request.url.host == 'raw.githubusercontent.com') {
      return http.Response('## 2.8.20 - 2026-12-29', 200);
    }
    return request.url.host == 'api.github.com'
        ? http.Response.bytes(utf8.encode(jsonEncode(release)), 200)
        : http.Response.bytes(_apk, 200);
  });

  AppUpdater updater({AppUpdateStore? store, http.Client Function()? using}) =>
      AppUpdater(
        store:
            store ??
            AppUpdateStore(
              supportDir: () async => dir,
              cacheDir: () async => dir,
            ),
        client: using ?? client,
        now: () => now,
        pause: Duration.zero,
        install: (path) async {
          installed.add(path);
          return true;
        },
      );

  group('a release', () {
    test('compares its version number by number', () {
      expect(AppUpdate.isNewer('2.8.20', '2.8.19-plus'), isTrue);
      expect(AppUpdate.isNewer('2.10.0', '2.9.9'), isTrue);
      expect(AppUpdate.isNewer('2.8.19', '2.8.19-plus'), isFalse);
      expect(AppUpdate.isNewer('2.8.9', '2.8.19'), isFalse);
      expect(AppUpdate.isNewer('nightly', '2.8.19'), isFalse);
    });

    test('gives its news without markup or checksums', () {
      final update = AppUpdate.fromRelease(release, _repo)!;
      expect(update.version, '2.8.20');
      expect(update.noteLines, ['ONT+ 2.8.20: news', '• Faster: see this']);
    });

    test('only gives a file of this repository, with a checksum', () {
      expect(AppUpdate.fromRelease(release, _repo)!.apk, isNotNull);
      for (final other in [
        _release(host: 'https://evil.example/'),
        _release(digest: ''),
        {..._release(), 'assets': <Object>[]},
      ]) {
        expect(AppUpdate.fromRelease(other, _repo)!.apk, isNull);
      }
    });
  });

  test('anything unexpected is no release', () {
    for (final bad in <Object?>[
      null,
      <Object>[],
      {'message': 'Not Found'},
      {..._release(), 'draft': true},
      {..._release(), 'prerelease': true},
      {..._release(), 'tag_name': 'v2.8.20'},
      {..._release(), 'tag_name': 'nightly'},
    ]) {
      expect(AppUpdate.fromRelease(bad, _repo), isNull, reason: '$bad');
    }
  });

  group('checking', () {
    test('asks GitHub at every start, else every 5 minutes', () async {
      final it = updater();
      expect(await it.checkIfDue(), isTrue);
      expect(
        asked.single.toString(),
        'https://api.github.com/repos/MCsumz/ONT-Plus/releases/latest',
      );
      now = now.add(const Duration(minutes: 4));
      expect(await it.checkIfDue(), isTrue);
      expect(asked, hasLength(1));
      now = now.add(const Duration(minutes: 1));
      await it.checkIfDue();
      expect(asked, hasLength(2));
      // Started anew right after.
      await updater().checkIfDue();
      expect(asked, hasLength(3));
    });

    test('asks the API only when there is a new version', () async {
      List<String> hosts() => [for (final url in asked) url.host];
      await updater().check();
      expect(hosts(), ['api.github.com']);
      asked.clear();
      now = now.add(const Duration(hours: 1));
      final it = updater();
      expect(await it.check(), isTrue);
      expect(hosts(), ['github.com']);
      expect(it.lastCheck, now);
      expect(it.available?.version, '2.8.20');

      asked.clear();
      release = _release(version: '2.8.21');
      expect(await it.check(), isTrue);
      expect(hosts(), ['github.com', 'api.github.com']);
      expect(it.available?.version, '2.8.21');

      // Somewhere unexpected: the API knows better.
      asked.clear();
      page = () => 'https://github.com/login';
      expect(await it.check(), isTrue);
      expect(hosts(), ['github.com', 'api.github.com']);
    });

    test('gets the changelog as it is in the newest version', () async {
      final it = updater();
      expect(await it.newestChangelog(), isNull);
      expect(asked, isEmpty);
      await it.check();
      expect(await it.newestChangelog(), startsWith('## 2.8.20'));
      expect(
        asked.last.toString(),
        'https://raw.githubusercontent.com/MCsumz/ONT-Plus/v2.8.20-plus.1/CHANGELOG.md',
      );
    });

    test('has nothing to bring up when this is the newest', () async {
      running('2.8.20-plus');
      final it = updater();
      expect(await it.checkIfDue(), isFalse);
      expect(it.available, isNull);
    });

    test('not when switched off, by hand still', () async {
      final it = updater();
      await it.setAutomatic(false);
      expect(await updater().checkIfDue(), isFalse);
      expect(asked, isEmpty);
      expect(await it.check(), isTrue);
      expect(it.available?.version, '2.8.20');
    });

    test('later means in three days', () async {
      final it = updater();
      await it.checkIfDue();
      await it.postpone();
      now = now.add(const Duration(days: 2));
      expect(await updater().checkIfDue(), isFalse);
      now = now.add(const Duration(days: 1));
      expect(await updater().checkIfDue(), isTrue);
    });

    test('later is only about that version', () async {
      final it = updater();
      expect(await it.checkIfDue(), isTrue);
      await it.postpone();
      expect(await updater().checkIfDue(), isFalse);
      release = _release(version: '2.8.21');
      expect(await updater().checkIfDue(), isTrue);
    });

    test('put off by an earlier ONT+, for all versions, no longer holds', () async {
      final store = _MemoryStore()
        ..state = AppUpdateState(
          postponedUntil: now.add(const Duration(days: 2)),
        );
      expect(await updater(store: store).checkIfDue(), isTrue);
    });

    test('closed without an answer, it is back with the next start', () async {
      final it = updater();
      expect(await it.checkIfDue(), isTrue);
      it.closed();
      now = now.add(const Duration(hours: 1));
      expect(await it.checkIfDue(), isFalse);
      expect(await updater().checkIfDue(), isTrue);
    });

    test('an install asked for and done by hand does not hide the next', () async {
      final store = _MemoryStore()
        ..state = AppUpdateState(
          wantedAt: now.subtract(const Duration(hours: 1)),
          latest: AppUpdate.fromRelease(_release(version: '2.8.19'), _repo),
        );
      expect(await updater(store: store).checkIfDue(), isTrue);
    });

    test('a skipped version stays away, the next one does not', () async {
      final it = updater();
      await it.checkIfDue();
      await it.skip();
      now = now.add(const Duration(days: 30));
      expect(await updater().checkIfDue(), isFalse);
      release = _release(version: '2.8.21');
      now = now.add(const Duration(days: 1));
      expect(await updater().checkIfDue(), isTrue);
    });

    test('stays quiet without a connection', () async {
      var tried = 0;
      final it = updater(
        using: () => MockClient((_) async {
          tried++;
          throw const SocketException('');
        }),
      );
      expect(await it.checkIfDue(), isFalse);
      expect(it.problem, isNull);
      // Not with every glance at the app.
      await it.checkIfDue();
      expect(tried, 1);
      now = now.add(const Duration(minutes: 1));
      await it.checkIfDue();
      expect(tried, 2);
      expect(await it.check(), isFalse);
      expect(it.problem, AppUpdateProblem.offline);
    });

    test('told that it asks too often, it does not hurry', () async {
      var tried = 0;
      final it = updater(
        using: () => MockClient((_) async {
          tried++;
          return http.Response('{}', 403);
        }),
      );
      expect(await it.checkIfDue(), isFalse);
      now = now.add(const Duration(minutes: 4));
      await it.checkIfDue();
      expect(tried, 1);
      now = now.add(const Duration(minutes: 1));
      await it.checkIfDue();
      expect(tried, 2);
    });

    test('one that comes out while it is open is brought up, once', () async {
      release = _release(version: '2.8.19');
      final it = updater();
      expect(await it.checkIfDue(), isFalse);
      release = _release();
      now = now.add(const Duration(minutes: 5));
      expect(await it.checkIfDue(), isTrue);
      it.closed();
      now = now.add(const Duration(minutes: 5));
      expect(await it.checkIfDue(), isFalse);
      release = _release(version: '2.8.21');
      now = now.add(const Duration(minutes: 5));
      expect(await it.checkIfDue(), isTrue);
    });

    test('never in the test app', () async {
      running('1.0.0', package: 'x.synctest');
      expect(await updater().checkIfDue(), isFalse);
      expect(asked, isEmpty);
    });
  });

  group('downloading', () {
    test('opens the installer with the whole file, and only once', () async {
      final it = updater();
      await it.check();
      final seen = <double>[];
      it.addListener(() => seen.add(it.progress ?? -1));
      await it.downloadAndInstall();
      expect(File(installed.single).readAsBytesSync(), _apk);
      expect(seen, contains(1));
      expect(it.progress, isNull);
      expect(it.problem, isNull);

      // Declined in the installer: there again without a second download.
      await it.downloadAndInstall();
      expect(installed, hasLength(2));
      expect(asked.where((u) => u.host == 'github.com'), hasLength(1));

      // Gone once this version runs.
      running('2.8.20-plus');
      await updater().load();
      expect(File(installed.first).existsSync(), isFalse);
    });

    test('never opens a file that is not the one released', () async {
      release = _release(digest: 'sha256:${'b' * 64}');
      final it = updater();
      await it.check();
      await it.downloadAndInstall();
      expect(installed, isEmpty);
      expect(it.problem, AppUpdateProblem.damaged);
      expect(
        Directory('${dir.path}/updates').listSync(),
        isEmpty,
      );
    });

    test('can be cancelled', () async {
      final body = StreamController<List<int>>();
      final it = updater(
        using: () => MockClient.streaming((request, _) async {
          if (request.url.host == 'api.github.com') {
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode(release))),
              200,
            );
          }
          return http.StreamedResponse(body.stream, 200);
        }),
      );
      await it.check();
      final done = it.downloadAndInstall();
      body.add(_apk.sublist(0, 2500));
      while ((it.progress ?? 0) == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(it.progress, 0.5);
      it.cancelDownload();
      expect(it.progress, isNull);
      body.add(_apk.sublist(2500));
      await done;
      expect(installed, isEmpty);
      expect(it.problem, isNull);
      await body.close();
    });
  });

  Widget app(Widget child, TargetPlatform platform) => MaterialApp(
    theme: ThemeData(platform: platform),
    localizationsDelegates: const [
      S.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en')],
    home: Scaffold(body: child),
  );

  testWidgets('the row leads to the sheet, which can put it off', (
    tester,
  ) async {
    final store = _MemoryStore();
    final it = updater(store: store);
    await tester.pumpWidget(
      app(
        AppUpdateTile(palette: AppPalette.light, updater: it),
        TargetPlatform.android,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('You have 2.8.19'), findsOneWidget);

    await tester.tap(find.text('App update'));
    await tester.pumpAndSettle();
    expect(find.text('ONT+ 2.8.20 is here'), findsWidgets);
    expect(find.text('• Faster: see this'), findsOneWidget);
    expect(find.textContaining('Download and install'), findsOneWidget);
    expect(find.text('Skip this version'), findsOneWidget);

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.byType(AppUpdateSheet), findsNothing);
    expect(store.state.postponedUntil, now.add(AppUpdater.postponeFor));
  });

  testWidgets('long news leave the buttons in view on a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    release['body'] = [for (var i = 0; i < 40; i++) '- News $i'].join('\n');
    final it = updater(store: _MemoryStore());
    await it.check();
    await tester.pumpWidget(
      app(AppUpdateSheet(updater: it), TargetPlatform.android),
    );
    await tester.pumpAndSettle();
    expect(find.text('Later').hitTestable(), findsOneWidget);
    expect(
      find.textContaining('Download and install').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('with large text all of it scrolls', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    release['body'] = [for (var i = 0; i < 40; i++) '- News $i'].join('\n');
    final it = updater(store: _MemoryStore());
    await it.check();
    await tester.pumpWidget(
      app(AppUpdateSheet(updater: it), TargetPlatform.android),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Later'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Later').hitTestable(), findsOneWidget);
  });

  testWidgets('on an iPhone the row only points to GitHub', (tester) async {
    await tester.pumpWidget(
      app(
        AppUpdateTile(
          palette: AppPalette.light,
          updater: updater(store: _MemoryStore()),
        ),
        TargetPlatform.iOS,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Opens the latest release on GitHub'), findsOneWidget);
    expect(asked, isEmpty);
  });
}
