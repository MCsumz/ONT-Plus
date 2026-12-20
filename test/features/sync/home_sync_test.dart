import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/domain/sync_profile.dart';

const _passphrase = 'correct horse battery';
final _serverScript = File('tools/home_sync_server/ont_plus_sync_server.py');

/// The real server (tools/home_sync_server) on a free port, in a temp dir.
class _Server {
  final Process process;
  final int port;
  final Directory data;

  _Server(this.process, this.port, this.data);

  static Future<_Server> start() async {
    final data = await Directory.systemTemp.createTemp('ont_home_sync');
    final passFile = File('${data.path}/pass')..writeAsStringSync(_passphrase);
    final init = await Process.run('python3', [
      _serverScript.path,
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
    final process = await Process.start('python3', [
      _serverScript.path,
      'serve',
      '--data',
      '${data.path}/store',
      '--bind',
      '127.0.0.1',
      '--port',
      '$port',
    ]);
    final ready = Completer<void>();
    process.stdout.transform(utf8.decoder).listen((line) {
      if (line.contains('ONT+ home sync on') && !ready.isCompleted) {
        ready.complete();
      }
    });
    process.stderr.transform(utf8.decoder).listen(stderr.write);
    await ready.future.timeout(const Duration(seconds: 10));
    return _Server(process, port, data);
  }

  String authKeyHex() =>
      (jsonDecode(File('${data.path}/store/config.json').readAsStringSync())
              as Map)['authKey']
          as String;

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

  @override
  Future<Uint8List> buildBundle({required String nextBaseId}) async =>
      _bundle(files);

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
      _serverScript.existsSync();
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

  test('the two keys differ', () {
    expect(keys.auth, hasLength(32));
    expect(keys.encryption, hasLength(32));
    expect(_hex(keys.auth), isNot(_hex(keys.encryption)));
  });

  group('with the home sync server', skip: !hasPython, () {
    late _Server server;
    late HomeSyncClient client;

    setUp(() async {
      server = await _Server.start();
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
      expect(server.history(), ['00000001.bin']);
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

      Future<HomeSync> phone(_FakeEngine engine, {String? address}) async {
        final sync = HomeSync(
          engine: engine,
          settings: HomeSyncSettingsStore(
            rootDir: () async =>
                Directory('${settingsDir.path}/${identityHashCode(engine)}')
                  ..createSync(recursive: true),
            keys: _MemoryKeys(),
          ),
          deviceName: () async => 'phone ${identityHashCode(engine)}',
        );
        await sync.saveSettings(
          address: address ?? '127.0.0.1:${server.port}',
          autoSync: true,
          passphrase: _passphrase,
        );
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

      test('auto sync waits between runs and skips another profile', () async {
        final a = _FakeEngine(_diary(['oats']));
        final syncA = await phone(a);
        expect(await syncA.autoSync(), isNotNull);
        expect(await syncA.autoSync(), isNull, reason: 'too soon');

        final b = _FakeEngine(_diary(['apple']));
        final syncB = await phone(b);
        b.profileId = 'someone else';
        expect(await syncB.autoSync(), isNull);
        expect((await syncB.sync()).outcome, HomeSyncOutcome.otherProfile);
      });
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
