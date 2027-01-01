import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

class _Engine extends SyncEngine {
  @override
  String get activeProfileId => 'p1';

  @override
  Future<Uint8List> buildBundle({
    required String nextBaseId,
    Future<List<ArchiveFile>> Function(List<String> photoPaths)? photosApart,
  }) async => Uint8List(0);

  @override
  Future<void> storeServerBase(SyncBaseRecord base) async {}
}

class _Keys implements HomeSyncKeyStore {
  HomeSyncKeys? keys;

  @override
  Future<void> clear() async => keys = null;

  @override
  Future<HomeSyncKeys?> read() async => keys;

  @override
  Future<void> write(HomeSyncKeys keys) async => this.keys = keys;
}

class _Away extends HomeSync {
  _Away({super.engine, super.settings});

  @override
  bool get isAway => true;
}

void main() {
  late Directory dir;
  late HomeSyncSettingsStore settings;
  late _Keys keys;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ont_home_screen');
    keys = _Keys();
    settings = HomeSyncSettingsStore(rootDir: () async => dir, keys: keys);
    locator.registerSingleton<HomeSync>(
      HomeSync(engine: _Engine(), settings: settings),
    );
  });

  tearDown(() async {
    await locator.reset();
    await dir.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    // Tall enough for the whole page.
    tester.view.physicalSize = const Size(1200, 3900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: [Locale('en')],
        home: HomeSyncScreen(),
      ),
    );
    await tester.runAsync(() => locator<HomeSync>().load());
    await tester.pumpAndSettle();
  }

  testWidgets('starts unconfigured, without the replace actions', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Home server sync'), findsOneWidget);
    expect(find.text('Never synced'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home-sync-replace-server')),
      findsNothing,
    );
    final syncNow = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('home-sync-now')),
    );
    expect(syncNow.onPressed, isNull);
  });

  testWidgets('checks the address and passphrase before saving', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextFormField).at(0), 'my server');
    await tester.enterText(find.byType(TextFormField).at(1), 'short');
    await tester.enterText(
      find.byType(TextFormField).at(2),
      'http://localhost:48474',
    );
    await tester.tap(find.byKey(const ValueKey('home-sync-save')));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter an IP address or host name, optionally with :port.'),
      findsOneWidget,
    );
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    expect(find.textContaining('Enter the public name from your tunnel'), findsOneWidget);
    expect((await tester.runAsync(settings.readConfig))!.address, '');
  });

  testWidgets('saves the server and passphrase, then offers the actions', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextFormField).at(0), 'server.local');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'correct horse battery',
    );
    await tester.enterText(
      find.byType(TextFormField).at(2),
      'sync.example.com',
    );
    await tester.tap(find.byKey(const ValueKey('home-sync-save')));
    // The passphrase is stretched on another isolate, and the settings
    // written to disk: real time, alternating with frames.
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      final saved = await tester.runAsync(settings.readConfig);
      if (saved!.address.isNotEmpty && keys.keys != null) break;
    }
    await tester.pumpAndSettle();

    final config = (await tester.runAsync(settings.readConfig))!;
    expect(config.address, 'server.local');
    expect(config.publicAddress, 'sync.example.com');
    // Nobody asked the server yet whose diary it holds.
    expect(config.profiles, isEmpty);
    expect(find.text('Not chosen yet'), findsOneWidget);
    expect(keys.keys, isNotNull);
    expect(find.text('Saved — type a new one to change it'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('home-sync-replace-server')),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('home-sync-replace-local')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.byKey(const ValueKey('home-sync-replace-local')),
      findsOneWidget,
    );
  });

  Future<void> openSynced(
    WidgetTester tester,
    List<HomeSyncUpload>? uploads,
  ) async {
    keys.keys = HomeSyncKeys(auth: Uint8List(32), encryption: Uint8List(32));
    await tester.runAsync(() async {
      await settings.writeConfig(
        const HomeSyncConfig(address: 'server.local', profiles: {'p1': 'server-p1'}),
      );
      await settings.writeStatuses({
        'p1': HomeSyncStatus(
          lastAttempt: DateTime(2026, 12, 27, 16),
          lastSuccess: DateTime(2026, 12, 27, 16),
          outcome: 'synced',
          serverUploads: uploads,
        ),
        // Another profile on this phone; its log is its own.
        'p2': HomeSyncStatus(
          lastAttempt: DateTime(2026, 12, 28, 9),
          lastSuccess: DateTime(2026, 12, 28, 9),
          outcome: 'synced',
          serverUploads: [
            HomeSyncUpload(DateTime(2025, 12, 28, 9), 'Berta · Android'),
          ],
        ),
      });
    });
    await open(tester);
  }

  testWidgets('lists the last uploads', (tester) async {
    await openSynced(tester, [
      HomeSyncUpload(DateTime(2025, 12, 27, 16, 45), 'Anna · Android'),
      HomeSyncUpload(DateTime(2025, 12, 26, 8, 5), 'Anna · iPhone'),
    ]);
    expect(find.text('Last uploads'), findsOneWidget);
    expect(find.text('Anna · Android'), findsOneWidget);
    expect(find.text('Dec 27 16:45'), findsOneWidget);
    expect(find.text('Anna · iPhone'), findsOneWidget);
    expect(find.text('Dec 26 08:05'), findsOneWidget);
    expect(find.byIcon(Icons.phone_iphone_rounded), findsOneWidget);
    expect(find.textContaining('The last 5 of this profile'), findsOneWidget);
    expect(find.text('Berta · Android'), findsNothing);
  });

  testWidgets('says when it goes through the address away from home', (
    tester,
  ) async {
    await locator.unregister<HomeSync>();
    locator.registerSingleton<HomeSync>(
      _Away(engine: _Engine(), settings: settings),
    );
    await openSynced(tester, const []);
    expect(find.text('Through your address away from home'), findsOneWidget);
  });

  testWidgets('says when the server is too old to list them', (tester) async {
    await openSynced(tester, null);
    expect(find.text('Last uploads'), findsOneWidget);
    expect(find.textContaining('needs an update'), findsOneWidget);
  });

  testWidgets('no upload list before the first sync', (tester) async {
    await open(tester);
    expect(find.text('Last uploads'), findsNothing);
  });
}
