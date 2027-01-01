import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/data/sync_transport.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/sync_cipher.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/domain/sync_profile.dart';

import '../../helpers/home_sync_test_server.dart';

const _passphrase = 'correct horse battery';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// A diary as a sync bundle: one file per name.
Uint8List _bundle(Map<String, Object> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    final bytes = utf8.encode(jsonEncode(value));
    archive.addFile(ArchiveFile(key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Map<String, Object> _files(Uint8List bundle) {
  final archive = ZipDecoder().decodeBytes(bundle);
  return {
    for (final file in archive.files)
      file.name: jsonDecode(utf8.decode(file.content as List<int>)) as Object,
  };
}

/// Stands in for the database: [bundle] is what this phone holds, [apply]
/// takes the server's entries as a union and reports whether the server
/// already held exactly this phone's.
class _FakeEngine extends SyncEngine {
  Map<String, Object> files;
  SyncBaseRecord? storedBase;
  final applied = <SyncServerLink>[];
  String profileId = 'p1';

  _FakeEngine(this.files);

  @override
  String get activeProfileId => profileId;

  /// Runs once while the next bundle is built.
  void Function()? whileBuilding;

  @override
  Future<Uint8List> buildBundle({
    required String nextBaseId,
    Future<List<ArchiveFile>> Function(List<String> photoPaths)? photosApart,
  }) async {
    final during = whileBuilding;
    whileBuilding = null;
    during?.call();
    return _bundle(files);
  }

  @override
  Future<void> forgetServerBase(String profileId) async => storedBase = null;

  @override
  Future<bool> hasUnsyncedChanges() async => true;

  @override
  Future<String?> serverLineage() async => storedBase?.baseId;

  @override
  Future<SyncSummary> apply(
    Uint8List remoteBundle, {
    required bool localIsHost,
    required String localNextBaseId,
    SyncOnboarding? onboarding,
    SyncServerLink? server,
  }) async {
    applied.add(server!);
    final remote = _files(remoteBundle);
    final before = jsonEncode(files['entries']);
    final remoteEntries = (remote['entries'] as List?) ?? const [];
    if (server.replaceLocal) {
      if (remoteEntries.isEmpty) {
        throw const SyncException(SyncFailure.serverEmpty);
      }
      files = {...files, 'entries': remoteEntries};
    } else {
      files = {
        ...files,
        'entries': {
          ...(files['entries'] as List? ?? const []),
          ...remoteEntries,
        }.toList()..sort(),
      };
    }
    final added =
        (files['entries'] as List).length - (jsonDecode(before) as List).length;
    return SyncSummary(
      added: added > 0 ? added : 0,
      updated: 0,
      removed: added < 0 ? -added : 0,
      conflicts: 0,
      firstSync: storedBase?.baseId != server.lineage,
      profileReceived: false,
      pendingBase: SyncBaseRecord(server.lineage, const {}),
      remoteMatchesMerge:
          jsonEncode(remote['entries']) == jsonEncode(files['entries']),
    );
  }

  @override
  Future<SyncBaseRecord> localBase(String baseId) async =>
      SyncBaseRecord(baseId, const {});

  @override
  Future<void> storeServerBase(SyncBaseRecord base) async => storedBase = base;
}

class _MemoryKeys implements HomeSyncKeyStore {
  HomeSyncKeys? keys;

  @override
  Future<void> clear() async => keys = null;

  @override
  Future<HomeSyncKeys?> read() async => keys;

  @override
  Future<void> write(HomeSyncKeys keys) async => this.keys = keys;
}

Map<String, Object> _diary(List<String> entries) => {
  'entries': entries,
  SyncProfile.fileName: {'name': 'me'},
};

void main() {
  final hasPython =
      Process.runSync('python3', ['--version']).exitCode == 0 &&
      homeSyncServerScript.existsSync();
  final keys = HomeSyncKeys.deriveNow(_passphrase);

  group('server address', () {
    test('accepts host, IP, port and a pasted URL', () {
      expect(HomeSyncClient.parseAddress('server.local'), (
        host: 'server.local',
        port: HomeSyncClient.defaultPort,
      ));
      expect(HomeSyncClient.parseAddress(' 10.0.0.20:8000 '), (
        host: '10.0.0.20',
        port: 8000,
      ));
      expect(HomeSyncClient.parseAddress('http://server.local:47474/'), (
        host: 'server.local',
        port: 47474,
      ));
      expect(HomeSyncClient.parseAddress('[fd00::5]:9000'), (
        host: 'fd00::5',
        port: 9000,
      ));
    });

    test('rejects what is no address', () {
      expect(HomeSyncClient.parseAddress(''), isNull);
      expect(HomeSyncClient.parseAddress('server.local:99999'), isNull);
      expect(HomeSyncClient.parseAddress('server.local:abc'), isNull);
      expect(HomeSyncClient.parseAddress('my server'), isNull);
    });
  });

  test('the address away from home is a name, and never without TLS', () {
    Uri? parse(String text) => HomeSyncClient.parsePublicAddress(text);
    expect('${parse(' sync.example.com ')}', 'https://sync.example.com');
    expect('${parse('https://sync.example.com/x')}', 'https://sync.example.com');
    expect('${parse('sync.example.com:8443')}', 'https://sync.example.com:8443');
    for (final wrong in [
      '',
      'server',
      'http://sync.example.com',
      'http://localhost:48474',
      'localhost:48474',
      'sync.example.com?a=b',
      'https://me:secret@sync.example.com',
      'my server.com',
    ]) {
      expect(parse(wrong), isNull, reason: wrong);
    }
  });

  test('the address away from home is kept, and missing in older settings', () {
    final config = HomeSyncConfig.fromJson(
      const HomeSyncConfig(
        address: 'server.local',
        publicAddress: 'sync.example.com',
      ).toJson(),
    );
    expect(config.publicAddress, 'sync.example.com');
    expect(config.copyWith(autoSync: false).publicAddress, 'sync.example.com');
    expect(HomeSyncConfig.fromJson({'address': 'a'}).publicAddress, '');
  });

  test('the two keys differ', () {
    expect(keys.auth, hasLength(32));
    expect(keys.encryption, hasLength(32));
    expect(_hex(keys.auth), isNot(_hex(keys.encryption)));
  });

  group('with the home sync server', skip: !hasPython, () {
    late HomeSyncTestServer server;
    late HomeSyncClient client;

    setUp(() async {
      server = await HomeSyncTestServer.start(_passphrase);
      client = HomeSyncClient(
        host: '127.0.0.1',
        port: server.port,
        authKey: keys.auth,
      );
    });

    tearDown(() => server.stop());

    test('derives the same passphrase key as the app', () {
      expect(server.authKeyHex(), _hex(keys.auth));
    });

    test('starts empty, takes a push, hands it back', () async {
      expect((await client.status()).isEmpty, isTrue);
      final empty = await client.pull();
      expect(empty.state.version, 0);
      expect(empty.bundle, isNull);

      final payload = Uint8List.fromList(List.generate(300000, (i) => i % 251));
      final saved = await client.push(
        payload,
        baseVersion: 0,
        lineage: null,
        device: 'Test phone',
      );
      expect(saved.version, 1);
      expect(saved.lineage, isNotNull);
      expect(saved.updatedBy, 'Test phone');

      final pulled = await client.pull();
      expect(pulled.state.version, 1);
      expect(pulled.state.lineage, saved.lineage);
      expect(pulled.bundle, payload);
    });

    test('refuses a push on top of an older version', () async {
      final first = await client.push(
        Uint8List.fromList([1]),
        baseVersion: 0,
        lineage: null,
        device: 'A',
      );
      await client.push(
        Uint8List.fromList([2]),
        baseVersion: 1,
        lineage: first.lineage,
        device: 'B',
      );
      await expectLater(
        client.push(
          Uint8List.fromList([3]),
          baseVersion: 1,
          lineage: first.lineage,
          device: 'A',
        ),
        throwsA(
          isA<HomeSyncClientException>()
              .having((e) => e.error, 'error', HomeSyncError.conflict)
              .having((e) => e.state?.version, 'server version', 2),
        ),
      );
      expect(server.history(), ['00000001.bin', '00000001.photos.json']);
    });

    Future<HomeServerState> pushFrom(String device) => client.push(
      Uint8List.fromList([1]),
      baseVersion: 0,
      lineage: null,
      device: device,
      replace: true,
    );

    test('lists the last 5 uploads, newest first', () async {
      expect((await client.status()).uploads, isEmpty);
      for (var i = 1; i <= 7; i++) {
        final saved = await pushFrom('phone $i');
        expect(saved.uploads!.first.device, 'phone $i');
        expect(saved.uploads!.first.at, saved.updatedAt);
      }
      final uploads = (await client.status()).uploads!;
      expect(uploads.map((upload) => upload.device), [
        'phone 7',
        'phone 6',
        'phone 5',
        'phone 4',
        'phone 3',
      ]);
    });

    test('after an update of the server it knows the last upload', () async {
      await pushFrom('before');
      final file = File('${server.data.path}/store/state.json');
      final state = jsonDecode(file.readAsStringSync()) as Map;
      file.writeAsStringSync(jsonEncode(state..remove('uploads')));

      final uploads = (await client.status()).uploads!;
      expect(uploads.map((upload) => upload.device), ['before']);
      final next = await pushFrom('after');
      expect(next.uploads!.map((upload) => upload.device), ['after', 'before']);
    });

    test('a server that keeps no uploads says so', () async {
      final old = await HomeSyncTestServer.start(
        _passphrase,
        script: File('test/fixtures/home_sync_server_without_photos.py'),
      );
      addTearDown(old.stop);
      final state = await HomeSyncClient(
        host: '127.0.0.1',
        port: old.port,
        authKey: keys.auth,
      ).status();
      expect(state.uploads, isNull);
    });

    group('from before profiles', () {
      late HomeSyncTestServer old;

      setUp(() async {
        // The server as it was: one diary, whatever a phone asks for.
        final dir = await Directory.systemTemp.createTemp('ont_old_server');
        addTearDown(() => dir.delete(recursive: true));
        final source = homeSyncServerScript.readAsStringSync();
        final script = source
            .replaceFirst(
              RegExp(r'^FEATURES = .*$', multiLine: true),
              'FEATURES = ["photos"]',
            )
            .replaceFirst(
              'profile = profile_id(request.get("profile"))',
              'profile = ""',
            )
            .replaceFirst('if op == "profiles":', 'if op == "never":');
        expect(script, contains('FEATURES = ["photos"]'));
        old = await HomeSyncTestServer.start(
          _passphrase,
          script: File('${dir.path}/server.py')..writeAsStringSync(script),
        );
        addTearDown(() => old.stop());
      });

      HomeSyncClient client([String profile = '']) => HomeSyncClient(
        host: '127.0.0.1',
        port: old.port,
        authKey: keys.auth,
        profile: profile,
      );

      test('it is not asked to delete anything', () async {
        for (final profile in ['', 'anna']) {
          await expectLater(
            client(profile).deleteProfile(device: 'a phone'),
            throwsA(
              isA<HomeSyncClientException>().having(
                (e) => e.error,
                'error',
                HomeSyncError.serverTooOld,
              ),
            ),
          );
        }
      });

      test('a second profile never reaches the one diary', () async {
        await client().push(
          Uint8List.fromList([1, 2, 3]),
          baseVersion: 0,
          lineage: null,
          device: 'Marcell · Android',
        );
        for (final attempt in [
          () => client('hers').status(),
          () => client('hers').pull(),
          () => client('hers').push(
            Uint8List.fromList([9]),
            baseVersion: 0,
            lineage: null,
            device: 'Anna',
            replace: true,
          ),
        ]) {
          await expectLater(
            attempt(),
            throwsA(
              isA<HomeSyncClientException>().having(
                (e) => e.error,
                'error',
                HomeSyncError.serverTooOld,
              ),
            ),
          );
        }
        expect((await client().status()).version, 1);
        final listed = await client().profiles();
        expect(listed.single.id, '');
        expect(listed.single.state.updatedBy, 'Marcell · Android');
      });
    });

    test('keeps the profiles apart, on disk too', () async {
      HomeSyncClient client(String profile) => HomeSyncClient(
        host: '127.0.0.1',
        port: server.port,
        authKey: keys.auth,
        profile: profile,
      );
      final photo = 'a' * 64;
      await client('his').photosPut({photo: Uint8List.fromList([7])});
      await client('his').push(
        Uint8List.fromList([1]),
        baseVersion: 0,
        lineage: null,
        device: 'his phone',
        photos: [photo],
      );
      final hers = await client('hers').push(
        Uint8List.fromList([2]),
        baseVersion: 0,
        lineage: null,
        device: 'her phone',
        label: 'sealed',
      );
      await client('hers').push(
        Uint8List.fromList([3]),
        baseVersion: 1,
        lineage: hers.lineage,
        device: 'her tablet',
      );
      expect((await client('his').pull()).bundle, [1]);
      expect((await client('hers').pull()).bundle, [3]);
      expect(await client('hers').photosMissing([photo]), [photo]);
      expect(await client('his').photosMissing([photo]), isEmpty);
      // Each has its own log.
      expect(
        [for (final u in (await client('his').status()).uploads!) u.device],
        ['his phone'],
      );
      expect(
        [for (final u in (await client('hers').status()).uploads!) u.device],
        ['her tablet', 'her phone'],
      );
      // The first place is untouched, and an unknown one empty and unmade.
      expect((await client('').status()).isEmpty, isTrue);
      expect((await client('nobody').status()).isEmpty, isTrue);
      final listed = await client('').profiles();
      expect([for (final p in listed) p.id], ['hers', 'his']);
      expect(listed.first.state.label, 'sealed', reason: 'kept');
      // No way out of the profiles folder.
      await expectLater(
        client('../store').status(),
        throwsA(isA<HomeSyncClientException>()),
      );
    });

    test('a replace starts a new lineage', () async {
      final first = await client.push(
        Uint8List.fromList([1]),
        baseVersion: 0,
        lineage: null,
        device: 'A',
      );
      final replaced = await client.push(
        Uint8List.fromList([9]),
        baseVersion: 0,
        lineage: null,
        device: 'B',
        replace: true,
      );
      expect(replaced.version, 2);
      expect(replaced.lineage, isNot(first.lineage));
    });

    test('turns away a wrong passphrase', () async {
      final stranger = HomeSyncClient(
        host: '127.0.0.1',
        port: server.port,
        authKey: HomeSyncKeys.deriveNow('not the passphrase').auth,
      );
      await expectLater(
        stranger.status(),
        throwsA(
          isA<HomeSyncClientException>().having(
            (e) => e.error,
            'error',
            HomeSyncError.wrongPassphrase,
          ),
        ),
      );
    });

    group('syncing phones', () {
      late Directory settingsDir;

      setUp(() async {
        settingsDir = await Directory.systemTemp.createTemp('ont_home_cfg');
      });

      tearDown(() => settingsDir.delete(recursive: true));

      final stores = <_FakeEngine, HomeSyncSettingsStore>{};
      HomeSyncSettingsStore settingsOf(_FakeEngine engine) =>
          stores[engine] ??= HomeSyncSettingsStore(
            rootDir: () async =>
                Directory('${settingsDir.path}/${identityHashCode(engine)}')
                  ..createSync(recursive: true),
            keys: _MemoryKeys(),
          );

      /// With [join], another phone of the same person: it syncs with the
      /// diary the server already holds, or with its first.
      Future<HomeSync> phone(
        _FakeEngine engine, {
        String? address,
        String? publicAddress,
        DateTime Function()? clock,
        String name = '',
        ProfilePicture? Function()? picture,
        bool join = true,
      }) async {
        final sync = HomeSync(
          engine: engine,
          settings: settingsOf(engine),
          deviceName: () async => 'phone ${identityHashCode(engine)}',
          profileName: () => name,
          profilePicture: () async => picture?.call(),
          clock: clock,
        );
        await sync.saveSettings(
          address: address ?? '127.0.0.1:${server.port}',
          publicAddress: publicAddress,
          autoSync: true,
          passphrase: _passphrase,
        );
        if (join) {
          final found = (await sync.serverProfiles()).profiles;
          await sync.linkTo(found.isEmpty ? '' : found.single.id);
        }
        return sync;
      }

      test('two phones end with the same diary through the server', () async {
        final a = _FakeEngine(_diary(['oats']));
        final b = _FakeEngine(_diary(['apple']));
        final syncA = await phone(a);
        final syncB = await phone(b);

        expect((await syncA.sync()).outcome, HomeSyncOutcome.uploaded);
        expect(a.storedBase, isNotNull);

        final rb = await syncB.sync();
        expect(rb.outcome, HomeSyncOutcome.synced);
        expect(rb.changedLocally, isTrue);
        expect(b.files['entries'], ['apple', 'oats']);

        final ra = await syncA.sync();
        expect(ra.outcome, HomeSyncOutcome.synced);
        expect(a.files['entries'], ['apple', 'oats']);

        // Nothing new: nothing is uploaded.
        final version = (await client.status()).version;
        expect((await syncB.sync()).outcome, HomeSyncOutcome.upToDate);
        expect((await client.status()).version, version);
        expect(syncB.status.outcome, 'upToDate');
        expect(syncB.status.lastSuccess, isNotNull);
      });

      test('differing profiles do not upload on every sync', () async {
        final a = _FakeEngine(_diary(['oats']));
        final b = _FakeEngine({
          ..._diary(['apple']),
          SyncProfile.fileName: {'name': 'someone taller'},
        });
        final syncA = await phone(a);
        final syncB = await phone(b);
        await syncA.sync();
        await syncB.sync();
        await syncA.sync();
        final version = (await client.status()).version;
        expect((await syncB.sync()).outcome, HomeSyncOutcome.upToDate);
        expect((await syncA.sync()).outcome, HomeSyncOutcome.upToDate);
        expect((await client.status()).version, version);
      });

      test('the server only ever holds ciphertext', () async {
        final a = _FakeEngine(_diary(['secret soup']));
        await (await phone(a)).sync();
        final stored = File(
          '${server.data.path}/store/bundle.bin',
        ).readAsBytesSync();
        expect(
          latin1.decode(stored, allowInvalid: true),
          isNot(contains('soup')),
        );
        expect(
          latin1.decode(stored, allowInvalid: true),
          isNot(contains(SyncProfile.fileName)),
        );
      });

      test('replacing this phone takes the server data', () async {
        final a = _FakeEngine(_diary(['oats']));
        final b = _FakeEngine(_diary(['apple']));
        await (await phone(a)).sync();
        final syncB = await phone(b);
        final result = await syncB.sync(mode: HomeSyncMode.replaceLocal);
        expect(result.outcome, HomeSyncOutcome.replacedLocal);
        expect(b.files['entries'], ['oats']);
        expect(b.applied.single.replaceLocal, isTrue);
      });

      test('replacing the server makes it this phone', () async {
        final a = _FakeEngine(_diary(['oats']));
        final b = _FakeEngine(_diary(['apple']));
        await (await phone(a)).sync();
        final before = (await client.status()).lineage;
        final result = await (await phone(
          b,
        )).sync(mode: HomeSyncMode.replaceServer);
        expect(result.outcome, HomeSyncOutcome.replacedServer);
        expect(result.server?.lineage, isNot(before));
        expect(b.storedBase?.baseId, result.server?.lineage);
        // The other phone now merges with a server whose lineage it never
        // saw: its base no longer counts.
        await (await phone(a)).sync();
        expect(a.applied.last.lineage, result.server?.lineage);
      });

      test(
        'replacing this phone from an empty server changes nothing',
        () async {
          final a = _FakeEngine(_diary(['oats']));
          final result = await (await phone(
            a,
          )).sync(mode: HomeSyncMode.replaceLocal);
          expect(result.outcome, HomeSyncOutcome.serverEmpty);
          expect(a.files['entries'], ['oats']);
        },
      );

      test('another passphrase cannot read or replace the data', () async {
        final a = _FakeEngine(_diary(['oats']));
        await (await phone(a)).sync();
        final b = _FakeEngine(_diary(['apple']));
        final syncB = await phone(b);
        await syncB.saveSettings(
          address: '127.0.0.1:${server.port}',
          autoSync: true,
          passphrase: 'a different one',
        );
        expect((await syncB.sync()).outcome, HomeSyncOutcome.wrongPassphrase);
        expect(b.files['entries'], ['apple']);
        expect(syncB.status.outcome, 'wrongPassphrase');
      });

      test('auto sync runs every time', () async {
        final syncA = await phone(_FakeEngine(_diary(['oats'])));
        expect(await syncA.autoSync(), isNotNull);
        expect(await syncA.autoSync(), isNotNull);
      });

      test('a diary on the server is never joined without asking', () async {
        final husband = await phone(
          _FakeEngine(_diary(['oats'])),
          name: 'Marcell',
          join: false,
        );
        expect((await husband.sync()).outcome, HomeSyncOutcome.uploaded);

        final wife = _FakeEngine(_diary(['apple']));
        final hers = await phone(wife, name: 'Anna', join: false);
        for (final mode in HomeSyncMode.values) {
          expect(
            (await hers.sync(mode: mode)).outcome,
            HomeSyncOutcome.chooseProfile,
          );
        }
        expect(
          (await hers.autoSync())!.outcome,
          HomeSyncOutcome.chooseProfile,
        );
        expect(wife.applied, isEmpty);
        expect(wife.files['entries'], ['apple']);

        // She sees his by name, and starts her own.
        final found = await hers.serverProfiles();
        expect(found.canAdd, isTrue);
        expect(found.profiles.single.name, 'Marcell');
        await hers.linkToNew();
        expect((await hers.sync()).outcome, HomeSyncOutcome.uploaded);
        expect((await husband.sync()).outcome, HomeSyncOutcome.upToDate);
        expect(wife.files['entries'], ['apple']);
        expect(
          [for (final p in (await hers.serverProfiles()).profiles) p.name],
          unorderedEquals(['Marcell', 'Anna']),
        );
      });

      test('the list shows the picture, kept up to date', () async {
        final engine = _FakeEngine(_diary(['oats']));
        ProfilePicture? picture;
        final sync = await phone(
          engine,
          name: 'Anna',
          join: false,
          picture: () => picture,
        );
        await sync.sync();
        expect((await sync.serverProfiles()).profiles.single.picture, isNull);

        // Nothing in the diary changed, still it gets there.
        picture = (of: 'one', small: Uint8List.fromList(List.filled(2150, 7)));
        await sync.sync();
        var found = (await sync.serverProfiles()).profiles.single;
        expect(found.name, 'Anna');
        expect(found.picture, hasLength(2150));
        final version = found.state.version;
        expect((await sync.sync()).outcome, HomeSyncOutcome.upToDate);

        // Another phone made the same picture small in its own way.
        final other = await phone(
          _FakeEngine(engine.files),
          name: 'Anna',
          picture: () => (of: 'one', small: Uint8List(3)),
        );
        expect((await other.sync()).outcome, HomeSyncOutcome.upToDate);
        found = (await sync.serverProfiles()).profiles.single;
        expect(found.state.version, version, reason: 'no back and forth');

        // Too big for the server: the name goes without it.
        picture = (of: 'two', small: Uint8List(9000));
        await sync.sync();
        found = (await sync.serverProfiles()).profiles.single;
        expect((found.name, found.picture), ('Anna', null));
        expect((await sync.sync()).outcome, HomeSyncOutcome.upToDate);
      });

      test('two profiles on one phone keep diary, status and log apart', () async {
        final engine = _FakeEngine(_diary(['oats']));
        final sync = await phone(engine, name: 'Marcell', join: false);
        expect((await sync.sync()).outcome, HomeSyncOutcome.uploaded);
        final his = sync.serverProfileId;

        // As a switch does it: another profile, another database.
        final hisDiary = engine.files;
        engine
          ..profileId = 'p2'
          ..files = _diary(['apple']);
        expect(sync.status.outcome, isNull);
        expect(sync.status.serverUploads, isNull);
        expect(sync.confirmedAt, isNull);
        await sync.linkToNew();
        expect(sync.serverProfileId, isNot(his));
        expect(sync.usedByAnother(his!), isTrue);
        expect((await sync.sync()).outcome, HomeSyncOutcome.uploaded);
        engine.files = _diary(['apple', 'pear']);
        await sync.sync();
        expect(sync.status.serverUploads, hasLength(2));

        engine
          ..profileId = 'p1'
          ..files = hisDiary;
        expect(sync.status.outcome, 'uploaded');
        expect(sync.status.serverUploads, hasLength(1));
        expect((await sync.sync()).outcome, HomeSyncOutcome.upToDate);
        expect(engine.files['entries'], ['oats']);
      });

      test('both statuses are there after a restart', () async {
        final engine = _FakeEngine(_diary(['oats']));
        final sync = await phone(engine, join: false);
        await sync.sync();
        engine
          ..profileId = 'p2'
          ..files = _diary(['apple']);
        await sync.linkToNew();
        await sync.sync();
        final again = HomeSync(engine: engine, settings: settingsOf(engine));
        await again.load();
        expect(again.serverProfileId, sync.serverProfileId);
        expect(again.status.serverVersion, 1);
        engine.profileId = 'p1';
        expect(again.status.outcome, 'uploaded');
      });

      test('a switch during a sync stores nothing for the wrong one', () async {
        final a = _FakeEngine(_diary(['oats']));
        await (await phone(a, join: false)).sync();
        final b = _FakeEngine(_diary(['apple']));
        final sync = await phone(b);
        b.whileBuilding = () => b.profileId = 'p2';
        expect((await sync.sync()).outcome, HomeSyncOutcome.failed);
        expect(b.storedBase, isNull);
        expect(sync.status.outcome, isNull, reason: 'that is of p2');
        b.profileId = 'p1';
        expect(sync.status.outcome, 'failed');
        // The mix never reached the server.
        expect((await sync.serverProfiles()).profiles.single.state.version, 1);
      });

      test('nothing syncs while the profile is being switched', () async {
        final a = _FakeEngine(_diary(['oats']));
        final sync = await phone(a, join: false);
        await sync.pauseForSwitch();
        expect((await sync.sync()).outcome, HomeSyncOutcome.busy);
        expect(await sync.autoSync(), isNull);
        sync.resumeAfterSwitch();
        expect((await sync.sync()).outcome, HomeSyncOutcome.uploaded);
      });

      test('an emptied or deleted profile leaves the server alone', () async {
        final a = _FakeEngine(_diary(['oats']));
        final sync = await phone(a, join: false);
        await sync.sync();
        await sync.leaveServerProfile();
        a.files = _diary(const []);
        expect(await sync.syncChanges(), isNull);
        expect((await sync.sync()).outcome, HomeSyncOutcome.chooseProfile);
        expect((await sync.serverProfiles()).profiles.single.state.version, 1);
      });

      test('receiving from an empty place sends nothing', () async {
        final a = _FakeEngine(_diary(const []));
        final sync = await phone(a, join: false);
        expect(
          (await sync.sync(receiving: true)).outcome,
          HomeSyncOutcome.serverEmpty,
        );
        expect((await sync.serverProfiles()).profiles, isEmpty);
      });

      test('the setup from before profiles goes on with its diary', () async {
        // The diary as an older ONT+ left it, in the first place.
        final client = HomeSyncClient(
          host: '127.0.0.1',
          port: server.port,
          authKey: keys.auth,
        );
        await client.push(
          SyncCipher(keys.encryption).encrypt(_bundle(_diary(['oats']))),
          baseVersion: 0,
          lineage: null,
          device: 'Marcell · Android',
        );
        final engine = _FakeEngine(_diary(['oats', 'soup']));
        final store = settingsOf(engine);
        await store.keys.write(keys);
        File('${settingsDir.path}/${identityHashCode(engine)}/ont_sync/'
            'home_sync_config.json')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            jsonEncode({
              'address': '127.0.0.1:${server.port}',
              'autoSync': true,
              'profileId': 'p1',
            }),
          );
        File('${settingsDir.path}/${identityHashCode(engine)}/ont_sync/'
            'home_sync_status.json')
          .writeAsStringSync(
            jsonEncode({'outcome': 'synced', 'serverVersion': 1}),
          );
        final sync = HomeSync(
          engine: engine,
          settings: store,
          deviceName: () async => 'new',
          profileName: () => 'Marcell',
        );
        await sync.load();
        expect(sync.serverProfileId, '');
        expect(sync.status.outcome, 'synced');
        var found = await sync.serverProfiles();
        expect(found.profiles.single.name, 'Marcell', reason: 'its uploads');
        expect((await sync.sync()).outcome, HomeSyncOutcome.synced);
        expect((await client.status()).version, 2);
        found = await sync.serverProfiles();
        expect(found.profiles.single.id, '');
        // An older ONT+ still finds its setting.
        final config = jsonDecode(
          File('${settingsDir.path}/${identityHashCode(engine)}/ont_sync/'
                  'home_sync_config.json')
              .readAsStringSync(),
        );
        expect(config['profileId'], 'p1');
        // Another profile on the phone has not joined it.
        engine.profileId = 'p2';
        expect((await sync.sync()).outcome, HomeSyncOutcome.chooseProfile);
      });

      group('away from home', () {
        const nowhere = '127.0.0.1:1';
        const public = 'sync.example.com';
        late TestTunnel tunnel;

        setUp(() async => tunnel = await TestTunnel.start(server.webPort));
        tearDown(() => tunnel.stop());

        test('a diary goes through the tunnel, sealed', () {
          return tunnel.lead(() async {
            // Larger than one piece, and nothing to squeeze out of it.
            final random = Random(7);
            final much = [
              'secret soup',
              for (var i = 0; i < 30000; i++) '${random.nextInt(1 << 32)}',
            ]..sort();
            final a = _FakeEngine(_diary(much));
            final b = _FakeEngine(_diary(['apple']));
            final syncA = await phone(
              a,
              address: nowhere,
              publicAddress: public,
              name: 'Marcell',
            );
            expect((await syncA.sync()).outcome, HomeSyncOutcome.uploaded);
            expect(syncA.isAway, isTrue);
            final syncB = await phone(
              b,
              address: nowhere,
              publicAddress: 'https://$public/',
            );
            expect((await syncB.sync()).outcome, HomeSyncOutcome.synced);
            expect(b.files['entries'], hasLength(much.length + 1));

            final seen = latin1.decode(tunnel.seen.takeBytes());
            expect(seen.length, greaterThan(200000));
            for (final text in [
              'soup',
              'Marcell',
              _passphrase,
              _hex(keys.auth),
              _hex(keys.encryption),
            ]) {
              expect(seen, isNot(contains(text)), reason: text);
            }
          });
        });

        test('photos and profiles go that way too', () {
          return tunnel.lead(() async {
            final away = HomeSyncClient(
              host: '127.0.0.1',
              port: 1,
              authKey: keys.auth,
              profile: 'anna',
              publicAddress: HomeSyncClient.parsePublicAddress(public),
            );
            final id = '5a' * 32;
            final photo = Uint8List.fromList(
              List.generate(2500000, (i) => i * 7 % 253),
            );
            expect(await away.photosMissing([id]), [id]);
            await away.photosPut({id: photo});
            expect(await away.photosMissing([id]), isEmpty);
            expect((await away.photosGet([id]))[id], photo);
            await away.push(
              Uint8List.fromList([1]),
              baseVersion: 0,
              lineage: null,
              device: 'Anna',
              photos: [id],
            );
            expect((await client.profiles()).map((p) => p.id), ['anna']);
            await away.deleteProfile(device: 'Anna');
            await expectLater(
              away.status(),
              throwsA(
                isA<HomeSyncClientException>().having(
                  (e) => e.error,
                  'error',
                  HomeSyncError.deleted,
                ),
              ),
            );
          });
        });

        test('four phones, two profiles, one of each away', () {
          return tunnel.lead(() async {
            final engines = [
              for (var i = 0; i < 4; i++) _FakeEngine(_diary(['from $i'])),
            ];
            final syncs = <HomeSync>[];
            for (var i = 0; i < 4; i++) {
              final sync = await phone(
                engines[i],
                address: i.isEven ? null : nowhere,
                publicAddress: public,
                join: false,
              );
              await sync.linkTo(i < 2 ? 'marcell' : 'anna');
              syncs.add(sync);
            }
            // Whoever was too slow merges again, as the app does by itself.
            for (var round = 0; round < 3; round++) {
              await Future.wait([for (final sync in syncs) sync.sync()]);
            }
            expect(engines[0].files['entries'], ['from 0', 'from 1']);
            expect(engines[1].files['entries'], ['from 0', 'from 1']);
            expect(engines[2].files['entries'], ['from 2', 'from 3']);
            expect(engines[3].files['entries'], ['from 2', 'from 3']);
            expect(
              [for (final sync in syncs) sync.isAway],
              [false, true, false, true],
            );
          });
        });

        test('home comes first, and is looked for again', () {
          return tunnel.lead(() async {
            var now = DateTime(2027, 1, 1, 12);
            final route = HomeSyncRoute(now: () => now);
            HomeSyncClient at(int port) => HomeSyncClient(
              host: '127.0.0.1',
              port: port,
              authKey: keys.auth,
              publicAddress: HomeSyncClient.parsePublicAddress(public),
              route: route,
            );
            await at(server.port).status();
            expect(tunnel.connections, 0);
            await at(1).status();
            expect(route.isAway, isTrue);
            expect(tunnel.connections, 1);
            // Just been looked for.
            await at(server.port).status();
            expect(tunnel.connections, 2);
            now = now.add(HomeSyncRoute.awayFor);
            await at(server.port).status();
            expect(route.isAway, isFalse);
            expect(tunnel.connections, 2);
            await at(1).status();
            route.lookForHome();
            await at(server.port).status();
            expect(tunnel.connections, 3);
          });
        });

        test('another passphrase is not let in, nor asked about again', () {
          return tunnel.lead(() async {
            final engine = _FakeEngine(_diary(['apple']));
            final sync = await phone(
              engine,
              address: nowhere,
              publicAddress: public,
            );
            await sync.saveSettings(
              address: nowhere,
              autoSync: true,
              passphrase: 'a different one',
            );
            expect(sync.config.publicAddress, public, reason: 'kept');
            final before = tunnel.connections;
            expect(
              (await sync.sync(quick: true)).outcome,
              HomeSyncOutcome.refused,
            );
            expect(tunnel.connections, before + 1);
            expect(
              (await sync.sync(quick: true)).outcome,
              HomeSyncOutcome.refused,
            );
            expect(tunnel.connections, before + 1);
            // Unless the user asks.
            expect((await sync.syncNow()).outcome, HomeSyncOutcome.refused);
            expect(tunnel.connections, before + 2);
            expect(engine.files['entries'], ['apple']);
          });
        });

        test('with the server off it is not reachable', () {
          return tunnel.lead(() async {
            final sync = await phone(
              _FakeEngine(_diary(['apple'])),
              address: nowhere,
              publicAddress: public,
            );
            await tunnel.stop();
            expect((await sync.sync()).outcome, HomeSyncOutcome.unreachable);
          });
        });
      });
    });

    test('strangers at the tunnel get nothing but 404', () async {
      final http = HttpClient();
      addTearDown(http.close);
      Future<int> ask(String path) async {
        final answer = await (await http.getUrl(
          Uri.parse('http://127.0.0.1:${server.webPort}$path'),
        )).close();
        expect(await answer.length, 0);
        return answer.statusCode;
      }

      final path = '/${HomeSyncKeys.webPath(keys.auth)}';
      Future<WebSocket> enter() =>
          WebSocket.connect('ws://127.0.0.1:${server.webPort}$path');
      expect(await ask('/'), 404);
      expect(await ask(path), 404, reason: 'no WebSocket');
      // Who looks around does not shut the door, who guesses does.
      for (var i = 0; i < 15; i++) {
        await ask('/wp-login.php');
      }
      await (await enter()).close();
      for (var i = 0; i < 10; i++) {
        await ask('/${'$i' * 32}');
      }
      await expectLater(enter(), throwsA(isA<WebSocketException>()));
      // At home it goes on.
      expect((await client.status()).isEmpty, isTrue);
    });

    test('nobody waits for a phone with a slow connection', () async {
      final slow = await SyncFrameChannel.connect('127.0.0.1', server.port);
      addTearDown(slow.close);
      Future<Map<String, dynamic>> answer() async =>
          jsonDecode(utf8.decode(await slow.read())) as Map<String, dynamic>;
      final nonce = (await answer())['nonce'] as String;
      await slow.write(
        utf8.encode(
          jsonEncode({
            'op': 'push',
            'proof': _hex(
              HomeSyncKeys.proof(
                keys.auth,
                Uint8List.fromList([
                  for (var i = 0; i < nonce.length; i += 2)
                    int.parse(nonce.substring(i, i + 2), radix: 16),
                ]),
                'push',
              ),
            ),
            'baseVersion': 0,
            'lineage': null,
            'device': 'slow',
          }),
        ),
      );
      expect((await answer())['send'], isTrue);
      // It is on its way, and another phone comes and goes.
      expect((await client.pull()).bundle, isNull);
      await client
          .push(
            Uint8List.fromList([1]),
            baseVersion: 0,
            lineage: null,
            device: 'quick',
          )
          .timeout(const Duration(seconds: 5));
      await slow.write(Uint8List.fromList([2]));
      final told = await answer();
      expect(told['error'], 'conflict');
      expect(told['version'], 1);
      expect((await client.pull()).bundle, [1], reason: 'nothing overwritten');
    });
  });

  test('away from home it gives up quietly', () async {
    final dir = await Directory.systemTemp.createTemp('ont_home_away');
    addTearDown(() => dir.delete(recursive: true));
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = probe.port;
    await probe.close();
    final engine = _FakeEngine(_diary(['oats']));
    final sync = HomeSync(
      engine: engine,
      settings: HomeSyncSettingsStore(
        rootDir: () async => dir,
        keys: _MemoryKeys(),
      ),
      deviceName: () async => 'phone',
    );
    await sync.saveSettings(
      address: '127.0.0.1:$closedPort',
      autoSync: true,
      passphrase: _passphrase,
    );
    final result = await sync.sync();
    expect(result.outcome, HomeSyncOutcome.unreachable);
    expect(engine.applied, isEmpty);
    expect(sync.status.outcome, 'unreachable');
    expect(sync.status.lastSuccess, isNull);
  });

  test('not set up: nothing runs', () async {
    final dir = await Directory.systemTemp.createTemp('ont_home_none');
    addTearDown(() => dir.delete(recursive: true));
    final sync = HomeSync(
      engine: _FakeEngine(_diary(const [])),
      settings: HomeSyncSettingsStore(
        rootDir: () async => dir,
        keys: _MemoryKeys(),
      ),
    );
    expect(await sync.autoSync(), isNull);
    expect((await sync.sync()).outcome, HomeSyncOutcome.notConfigured);
  });
}
