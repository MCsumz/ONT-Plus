import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/profile/presentation/screens/manage_profiles_screen.dart';
import 'package:opennutritracker/core/domain/usecase/delete_profile_usecase.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/presentation/splash_screen.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/screens/profile_picker_screen.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_switcher_sheet.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/presentation/home_server_join_screen.dart';
import 'package:opennutritracker/features/sync/presentation/server_profiles_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

class _NoKeys implements HomeSyncKeyStore {
  @override
  Future<void> clear() async {}
  @override
  Future<HomeSyncKeys?> read() async => null;
  @override
  Future<void> write(HomeSyncKeys keys) async {}
}

class _Engine extends SyncEngine {
  @override
  String get activeProfileId => 'p1';
}

/// Answers for the server.
class _Sync extends HomeSync {
  HomeServerProfiles? found;
  HomeSyncError? error;
  final taken = <String>{};
  final linked = <String>[];
  String? own;
  var configured = false;
  var places = <String, String>{};
  final deleted = <String>[];
  HomeSyncError? deleteError;

  @override
  String? serverProfileOf(String profileId) => places[profileId];

  @override
  Future<void> deleteFromServer(String serverId) async {
    if (deleteError case final error?) throw HomeSyncClientException(error);
    deleted.add(serverId);
    found = (
      profiles: [...found!.profiles.where((p) => p.id != serverId)],
      canAdd: true,
    );
  }
  var cleared = 0;

  _Sync()
    : super(
        engine: _Engine(),
        settings: HomeSyncSettingsStore(
          rootDir: () async => Directory.systemTemp,
          keys: _NoKeys(),
        ),
      );

  @override
  Future<HomeServerProfiles> serverProfiles() async =>
      found ?? (throw HomeSyncClientException(error!));

  @override
  Future<void> load() async {}

  @override
  bool get isConfigured => configured;

  @override
  String? get serverProfileId => own;

  @override
  bool usedByAnother(String serverId) => taken.contains(serverId);

  @override
  Future<void> saveSettings({
    required String address,
    String? publicAddress,
    required bool autoSync,
    String? passphrase,
  }) async {}

  @override
  Future<void> clearSettings() async => cleared++;

  @override
  Future<void> linkTo(String serverId, [String? profileId]) async =>
      linked.add(serverId);
}

class _Deletes implements DeleteProfileUsecase {
  final gone = <String>[];

  @override
  Future<void> deleteProfile(ProfileEntity profile) async =>
      gone.add(profile.name);
}

class _Profiles implements GetProfilesUsecase {
  @override
  List<ProfileEntity> getProfiles() => [
    for (final name in ['Marcell', 'Anna'])
      ProfileEntity(
        id: name,
        name: name,
        createdAt: DateTime(2026),
        boxSuffix: name,
      ),
  ];

  @override
  String get activeProfileId => 'Marcell';

  @override
  ProfileEntity? getActiveProfile() => getProfiles().first;
}

class _Coordinator implements ProfileSwitchCoordinator {
  final picked = <String>[];

  @override
  Future<void> switchTo(
    BuildContext context,
    ProfileEntity profile, {
    bool toHome = false,
  }) async => picked.add(profile.name);
}

HomeServerProfile _profile(String id, String name) => HomeServerProfile(
  id: id,
  name: name,
  state: HomeServerState(
    version: 3,
    updatedAt: DateTime(2025, 12, 27, 16, 45),
    updatedBy: '$name · Android',
  ),
);

void main() {
  late _Sync sync;

  setUp(() => locator.registerSingleton<HomeSync>(sync = _Sync()));
  tearDown(locator.reset);

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    Map<String, WidgetBuilder> routes = const {},
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      home: home,
      routes: routes,
    ),
  );

  Future<List<ServerProfileChoice?>> open(
    WidgetTester tester, {
    bool newWorksOffline = false,
    bool forAnother = false,
  }) async {
    final choices = <ServerProfileChoice?>[];
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => choices.add(
            await Navigator.of(context).push<ServerProfileChoice>(
              MaterialPageRoute(
                builder: (_) => ServerProfilesScreen(
                  title: 'Title',
                  intro: 'Intro',
                  newTitle: 'New',
                  newSubtitle: 'Fresh',
                  newWorksOffline: newWorksOffline,
                  forAnother: forAnother,
                ),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return choices;
  }

  bool newEnabled(WidgetTester tester) => tester
      .widget<ListTile>(find.byKey(const ValueKey('server-profile-new')))
      .enabled;

  testWidgets('lists who is on the server, without those already here', (
    tester,
  ) async {
    sync
      ..found = (
        profiles: [_profile('', 'Marcell'), _profile('a', 'Anna')],
        canAdd: true,
      )
      ..taken.add('');
    final choices = await open(tester);
    expect(find.text('Marcell'), findsNothing);
    expect(find.text('Last synced Dec 27 16:45 from Anna · Android'),
        findsOneWidget);
    await tester.tap(find.text('Anna'));
    await tester.pumpAndSettle();
    expect(choices.single!.existing!.id, 'a');
  });

  testWidgets('adding a profile does not offer the one in use', (tester) async {
    sync
      ..found = (
        profiles: [_profile('', 'Marcell'), _profile('a', 'Anna')],
        canAdd: true,
      )
      ..own = '';
    await open(tester, forAnother: true);
    expect(find.text('Marcell'), findsNothing);
    expect(find.text('Anna'), findsOneWidget);
  });

  testWidgets('a new profile needs a server that keeps several', (
    tester,
  ) async {
    sync.found = (profiles: [_profile('', 'Marcell')], canAdd: false);
    await open(tester);
    expect(newEnabled(tester), isFalse);
    expect(find.textContaining('Update the home server first'), findsOneWidget);
  });

  testWidgets('away from home a new profile can still be started', (
    tester,
  ) async {
    sync.error = HomeSyncError.unreachable;
    final choices = await open(tester, newWorksOffline: true);
    expect(find.byKey(const ValueKey('server-profiles-error')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('server-profile-new')));
    await tester.pumpAndSettle();
    expect(choices.single!.existing, isNull);
  });

  testWidgets('a new phone says why it cannot connect, and forgets it', (
    tester,
  ) async {
    sync.error = HomeSyncError.wrongPassphrase;
    await pump(
      tester,
      const HomeServerJoinScreen(
        onboarding: SyncOnboarding(acceptedDataCollection: false),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('home-server-connect')));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'server.local');
    await tester.enterText(find.byType(TextFormField).at(1), 'not the one');
    await tester.tap(find.byKey(const ValueKey('home-server-connect')));
    await tester.pumpAndSettle();
    expect(find.text("The server didn't accept the passphrase"), findsOneWidget);
    expect(sync.linked, isEmpty);

    await pump(tester, const SizedBox());
    expect(sync.cleared, 1);
  });

  group('the switcher', () {
    Future<void> openSwitcher(WidgetTester tester) async {
      await pump(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showProfileSwitcherSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    setUp(() {
      locator.registerSingleton<GetProfilesUsecase>(_Profiles());
      sync
        ..configured = true
        ..own = '';
    });

    testWidgets('also lists who is only on the server', (tester) async {
      sync
        ..found = (
          profiles: [
            _profile('', 'Me there'),
            _profile('a', 'Anna there'),
            _profile('s', 'Sani'),
          ],
          canAdd: true,
        )
        ..taken.add('a');
      await openSwitcher(tester);
      expect(find.byKey(const ValueKey('on-server-s')), findsOneWidget);
      expect(find.text('On your home server'), findsOneWidget);
      expect(find.text('Me there'), findsNothing);
      expect(find.text('Anna there'), findsNothing);
    });

    testWidgets('offers none while the own place is not known', (tester) async {
      sync
        ..own = null
        ..found = (profiles: [_profile('s', 'Sani')], canAdd: true);
      await openSwitcher(tester);
      expect(find.text('Sani'), findsNothing);
    });

    testWidgets('works without the server', (tester) async {
      sync.error = HomeSyncError.unreachable;
      await openSwitcher(tester);
      expect(find.text('Anna'), findsOneWidget);
      expect(find.text('On your home server'), findsNothing);
    });
  });

  group('managing profiles', () {
    late _Deletes deletes;

    setUp(() {
      locator
        ..registerSingleton<GetProfilesUsecase>(_Profiles())
        ..registerSingleton<DeleteProfileUsecase>(deletes = _Deletes());
      sync
        ..configured = true
        ..own = ''
        ..places = {'Marcell': '', 'Anna': 'a'}
        ..taken.add('a')
        ..found = (
          profiles: [
            _profile('', 'Me there'),
            _profile('a', 'Anna there'),
            _profile('t', 'Test'),
          ],
          canAdd: true,
        );
    });

    Future<void> openDelete(WidgetTester tester, int row) async {
      await pump(tester, const ManageProfilesScreen());
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.delete_outline).at(row));
      await tester.pumpAndSettle();
    }

    final box = find.byKey(const ValueKey('delete-profile-on-server'));
    final confirm = find.byKey(const ValueKey('delete-profile-confirm'));
    final word = find.byKey(const ValueKey('delete-from-server-word'));
    final last = find.byKey(const ValueKey('delete-from-server-confirm'));

    Future<void> typeAndDelete(WidgetTester tester) async {
      await tester.enterText(word, 'DELETE');
      await tester.pump();
      await tester.tap(last);
      await tester.pumpAndSettle();
    }

    testWidgets('a profile goes from this phone only, unless asked', (
      tester,
    ) async {
      await openDelete(tester, 1);
      expect(tester.widget<CheckboxListTile>(box).value, isFalse);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(deletes.gone, ['Anna']);
      expect(sync.deleted, isEmpty);
    });

    testWidgets('or from the server too', (tester) async {
      await openDelete(tester, 1);
      await tester.tap(box);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.textContaining('every other phone that has it'), findsOneWidget);
      expect(deletes.gone, isEmpty);
      await typeAndDelete(tester);
      expect(deletes.gone, ['Anna']);
      expect(sync.deleted, ['a']);
      expect(find.text('Deleted from your home server'), findsOneWidget);
    });

    testWidgets('stopping at the second question keeps it everywhere', (
      tester,
    ) async {
      await openDelete(tester, 1);
      await tester.tap(box);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      expect(deletes.gone, isEmpty);
      expect(sync.deleted, isEmpty);
    });

    testWidgets('the server needs the word typed', (tester) async {
      await openDelete(tester, 2);
      bool enabled() => tester.widget<TextButton>(last).enabled;
      expect(enabled(), isFalse);
      await tester.enterText(word, 'DELET');
      await tester.pump();
      expect(enabled(), isFalse);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(sync.deleted, isEmpty);
      await tester.enterText(word, 'delete ');
      await tester.pump();
      expect(enabled(), isTrue);
    });

    testWidgets('the first diary is not offered for it', (tester) async {
      await openDelete(tester, 0);
      expect(confirm, findsOneWidget);
      expect(box, findsNothing);
    });

    testWidgets('one that is only on the server can go there', (tester) async {
      await openDelete(tester, 2);
      expect(find.text('Delete Test from the server?'), findsOneWidget);
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      expect(sync.deleted, isEmpty);
      await tester.tap(find.byIcon(Icons.delete_outline).at(2));
      await tester.pumpAndSettle();
      await typeAndDelete(tester);
      expect(sync.deleted, ['t']);
      expect(deletes.gone, isEmpty);
      expect(find.text('Test'), findsNothing);
    });

    testWidgets('an older server says what it needs', (tester) async {
      sync.deleteError = HomeSyncError.serverTooOld;
      await openDelete(tester, 2);
      await typeAndDelete(tester);
      expect(find.textContaining('it needs an update'), findsOneWidget);
      expect(find.text('Test'), findsOneWidget);
    });
  });

  testWidgets("asks who's using ONT+ and opens that profile", (tester) async {
    final coordinator = _Coordinator();
    locator
      ..registerSingleton<GetProfilesUsecase>(_Profiles())
      ..registerSingleton<ProfileSwitchCoordinator>(coordinator);
    await pump(tester, const ProfilePickerScreen());
    expect(find.text("Who's using ONT+?"), findsOneWidget);
    expect(find.text('Add profile'), findsOneWidget);
    await tester.tap(find.text('Anna'));
    await tester.pumpAndSettle();
    expect(coordinator.picked, ['Anna']);
  });

  for (final (asks, ready, screen) in [
    (true, true, 'picker'),
    (true, false, 'picker'),
    (false, true, 'main'),
    (false, false, 'setup'),
  ]) {
    testWidgets('starts with $screen (asks: $asks, set up: $ready)', (
      tester,
    ) async {
      await pump(
        tester,
        SplashScreen(userInitialized: ready, asksProfile: asks),
        routes: {
          'main': (_) => const Text('main'),
          'onboarding': (_) => const Text('setup'),
          'profilePicker': (_) => const Text('picker'),
        },
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text(screen), findsOneWidget);
    });
  }
}
