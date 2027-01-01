import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:opennutritracker/features/sync/data/sync_transport.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';

/// One upload to the home server: when it came and from which phone.
class HomeSyncUpload {
  final DateTime at;
  final String device;

  const HomeSyncUpload(this.at, this.device);

  /// As the server lists them, `[[time, device], …]`, newest first. Null
  /// when [json] is no list: a server too old to keep them.
  static List<HomeSyncUpload>? listFromJson(Object? json) {
    if (json is! List) return null;
    return [
      for (final row in json)
        if (row case [final String at, final String device])
          if (DateTime.tryParse(at) case final time?)
            HomeSyncUpload(time, device),
    ];
  }

  List<String> toJson() => [at.toIso8601String(), device];

  @override
  bool operator ==(Object other) =>
      other is HomeSyncUpload &&
      other.at.isAtSameMomentAs(at) &&
      other.device == device;

  @override
  int get hashCode => Object.hash(at.millisecondsSinceEpoch, device);
}

/// What the home server holds: a version that goes up with every push, the
/// lineage of its data, and who sent the latest version when.
class HomeServerState {
  /// 0 while the server holds nothing yet.
  final int version;
  final String? lineage;
  final DateTime? updatedAt;
  final String? updatedBy;
  final int size;

  /// The last uploads, newest first; null on a server that keeps none.
  final List<HomeSyncUpload>? uploads;

  /// Whose diary this is, sealed by the phones; null until one sent it.
  final String? label;

  const HomeServerState({
    required this.version,
    this.lineage,
    this.updatedAt,
    this.updatedBy,
    this.size = 0,
    this.uploads,
    this.label,
  });

  bool get isEmpty => version == 0;

  factory HomeServerState.fromJson(Map<String, dynamic> json) =>
      HomeServerState(
        version: (json['version'] as num?)?.toInt() ?? 0,
        lineage: json['lineage'] as String?,
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
        updatedBy: json['updatedBy'] as String?,
        size: (json['size'] as num?)?.toInt() ?? 0,
        uploads: HomeSyncUpload.listFromJson(json['uploads']),
        label: json['label'] as String?,
      );
}

enum HomeSyncError {
  /// Nothing answered: away from home without an address for there, or the
  /// server is off.
  unreachable,

  /// The address for away from home answers, but does not know this phone: a
  /// wrong address, a tunnel that leads nowhere, or another passphrase.
  refused,

  /// The server does not accept this passphrase.
  wrongPassphrase,

  /// Another phone pushed since this one pulled.
  conflict,

  /// The server is from before profiles, and this phone's profile is not the
  /// one diary it can keep.
  serverTooOld,

  /// This phone's profile was deleted from the server, which has a backup.
  deleted,

  /// Something answered that is not an ONT+ home sync server.
  protocol,
}

class HomeSyncClientException implements Exception {
  final HomeSyncError error;

  /// The server's state, for a [HomeSyncError.conflict].
  final HomeServerState? state;

  const HomeSyncClientException(this.error, [this.state]);

  @override
  String toString() => 'HomeSyncClientException(${error.name})';
}

/// Which way to the server works at the moment, remembered from one request
/// to the next.
class HomeSyncRoute {
  /// After the server was not found at home, home is left out this long.
  static const awayFor = Duration(seconds: 45);

  /// After the address for away from home did not know this phone, it is
  /// left alone this long: the server counts wrong attempts.
  static const refusedFor = Duration(minutes: 15);

  final DateTime Function() _now;
  DateTime? _away;
  DateTime? _refused;

  HomeSyncRoute({DateTime Function() now = DateTime.now}) : _now = now;

  /// Whether the server was last looked for away from home.
  bool get isAway => _away != null;

  bool get _skipsHome => _within(_away, awayFor);
  bool get _isRefused => _within(_refused, refusedFor);

  bool _within(DateTime? since, Duration length) =>
      since != null && _now().difference(since).abs() < length;

  /// Home is tried first again: the phone may be back.
  void lookForHome() => _away = null;

  /// The user asks, or the settings changed: nothing that failed before is
  /// left out.
  void startAfresh() {
    _away = null;
    _refused = null;
  }
}

/// Talks to the ONT+ home sync server (tools/home_sync_server): one
/// connection per request, each opened with proof of the passphrase.
///
/// At home it connects directly. Elsewhere, with a [publicAddress], it goes
/// through a tunnel such as Cloudflare's, with the same messages in a
/// WebSocket. The diary is sealed on the phone either way, so the tunnel
/// cannot read it.
class HomeSyncClient {
  /// What the server can do besides pull and push, as its hello said;
  /// empty until the first request, and for servers before photos apart.
  Set<String> features = const {};

  /// The server keeps photos apart from the diary (see [photosMissing]).
  static const photosFeature = 'photos';

  /// The server keeps a diary for each of several profiles.
  static const profilesFeature = 'profiles';

  /// The server can delete a profile when asked to, keeping a backup, and
  /// tells the phones that still have it ([HomeSyncError.deleted]).
  static const deleteFeature = 'trash';

  static const defaultPort = 47474;
  static const _service = 'ont-plus-home-sync';

  final String host;
  final int port;
  final Uint8List authKey;

  /// Which of the server's profiles this client reads and writes; empty for
  /// the one diary it kept before there were profiles.
  final String profile;
  final Duration connectTimeout;

  /// The server's address away from home; null without one.
  final Uri? publicAddress;
  final HomeSyncRoute route;

  HomeSyncClient({
    required this.host,
    required this.port,
    required this.authKey,
    this.profile = '',
    this.connectTimeout = const Duration(seconds: 3),
    this.publicAddress,
    HomeSyncRoute? route,
  }) : route = route ?? HomeSyncRoute();

  /// "server.local", "10.0.0.20:47474" or a pasted "http://host:port/":
  /// the host and port, or null for something that is no address.
  static ({String host, int port})? parseAddress(String text) {
    var value = text.trim();
    value = value.replaceFirst(RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://'), '');
    value = value.split('/').first;
    if (value.isEmpty) return null;
    var host = value;
    var port = defaultPort;
    final colon = value.lastIndexOf(':');
    if (colon > 0 && !value.endsWith(']')) {
      final parsed = int.tryParse(value.substring(colon + 1));
      if (parsed == null || parsed < 1 || parsed > 65535) return null;
      host = value.substring(0, colon);
      port = parsed;
    }
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.isEmpty || host.contains(RegExp(r'\s'))) return null;
    return (host: host, port: port);
  }

  /// "sync.example.com" or "https://sync.example.com", never without TLS;
  /// null for anything else.
  static Uri? parsePublicAddress(String text) {
    final value = text.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null ||
        uri.scheme != 'https' ||
        !RegExp(r'^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$').hasMatch(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return Uri(
      scheme: 'https',
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
  }

  Future<HomeServerState> status() =>
      _session('status', const {}, (channel, response) async {
        return HomeServerState.fromJson(response);
      });

  /// Every profile the server holds a diary of. A server from before
  /// profiles has the one, if any.
  Future<List<({String id, HomeServerState state})>> profiles() async {
    try {
      return await _session('profiles', const {}, (channel, response) async {
        return [
          for (final row in response['profiles'] as List? ?? const [])
            if (row is Map<String, dynamic> && row['id'] is String)
              (id: row['id'] as String, state: HomeServerState.fromJson(row)),
        ];
      });
    } on HomeSyncClientException catch (e) {
      if (e.error != HomeSyncError.serverTooOld) rethrow;
      final only = await _session('status', const {}, (channel, json) async {
        return HomeServerState.fromJson(json);
      }, profile: '');
      return [if (!only.isEmpty) (id: '', state: only)];
    }
  }

  /// The server's state and, unless it holds nothing, its sealed bundle.
  Future<({HomeServerState state, Uint8List? bundle})> pull({
    SyncProgress? onProgress,
  }) => _session('pull', const {}, (channel, response) async {
    final state = HomeServerState.fromJson(response);
    final bundle = state.isEmpty
        ? null
        : await channel.read(onProgress: onProgress);
    return (state: state, bundle: bundle);
  });

  /// Stores [sealedBundle] as the server's next version. Unless [replace],
  /// only on top of [baseVersion] of [lineage] — the version this phone
  /// merged with — else [HomeSyncError.conflict].
  /// [photos] names the photos this version uses, so the server keeps
  /// them; null on a server without [photosFeature]. [label] says whose
  /// diary it is, sealed. [toBackup] adds it to the backup of a profile
  /// that was deleted from the server.
  Future<HomeServerState> push(
    Uint8List sealedBundle, {
    required int baseVersion,
    required String? lineage,
    required String device,
    bool replace = false,
    List<String>? photos,
    String? label,
    bool toBackup = false,
    SyncProgress? onProgress,
  }) => _session(
    'push',
    {
      'baseVersion': baseVersion,
      'lineage': lineage,
      'device': device,
      'replace': replace,
      'photos': ?photos,
      'label': ?label,
      if (toBackup) 'toBackup': true,
    },
    (channel, response) async {
      if (response['send'] != true) {
        throw const HomeSyncClientException(HomeSyncError.protocol);
      }
      await channel.write(sealedBundle, onProgress: onProgress);
      // While it was on its way another phone may have been quicker.
      return HomeServerState.fromJson(_accepted(await _readJson(channel)));
    },
  );

  /// Deletes [profile] from the server, which keeps a backup. Nothing is
  /// wrong when it is not there any more.
  Future<void> deleteProfile({required String device}) =>
      _session('delete', {'device': device}, (channel, response) async {});

  /// Which of [ids] the server does not have yet.
  Future<List<String>> photosMissing(Iterable<String> ids) => _session(
    'photos_missing',
    {'ids': ids.toList()},
    (channel, response) async =>
        (response['missing'] as List? ?? const []).cast<String>(),
  );

  /// Stores each sealed photo under its name.
  Future<void> photosPut(Map<String, Uint8List> sealed) => _session(
    'photos_put',
    {'ids': sealed.keys.toList()},
    (channel, response) async {
      if (response['send'] != true) {
        throw const HomeSyncClientException(HomeSyncError.protocol);
      }
      for (final photo in sealed.values) {
        await channel.write(photo);
      }
      if ((await _readJson(channel))['ok'] != true) {
        throw const HomeSyncClientException(HomeSyncError.protocol);
      }
    },
  );

  /// The sealed photos the server has of [ids].
  Future<Map<String, Uint8List>> photosGet(Iterable<String> ids) => _session(
    'photos_get',
    {'ids': ids.toList()},
    (channel, response) async => {
      for (final id in (response['found'] as List? ?? const []).cast<String>())
        id: await channel.read(),
    },
  );

  Future<T> _session<T>(
    String op,
    Map<String, Object?> fields,
    Future<T> Function(SyncFrameChannel, Map<String, dynamic>) body, {
    String? profile,
  }) async {
    final wanted = profile ?? this.profile;
    final public = publicAddress;
    if (public == null || !route._skipsHome) {
      try {
        final result = await _over(_home, op, fields, body, wanted);
        route._away = null;
        return result;
      } on HomeSyncClientException catch (e) {
        // In another network something else may have the same address.
        if (public == null ||
            e.error != HomeSyncError.unreachable &&
                e.error != HomeSyncError.protocol) {
          rethrow;
        }
        route._away = route._now();
      }
    }
    if (route._isRefused) {
      throw const HomeSyncClientException(HomeSyncError.refused);
    }
    try {
      return await _over(() => _tunnel(public), op, fields, body, wanted);
    } on HomeSyncClientException catch (e) {
      if (e.error == HomeSyncError.refused) route._refused = route._now();
      rethrow;
    }
  }

  Future<SyncFrameChannel> _home() => SyncFrameChannel.connect(
    host,
    port,
    timeout: connectTimeout,
    // At home an answer takes milliseconds. A connection that went
    // quiet, say because the phone slept, is better given up and retried.
    idleTimeout: const Duration(seconds: 10),
  );

  Future<SyncFrameChannel> _tunnel(Uri public) async {
    try {
      return await SyncFrameChannel.connectWeb(
        public.replace(
          scheme: 'wss',
          path: '/${HomeSyncKeys.webPath(authKey)}',
        ),
      );
    } on WebSocketException catch (e) {
      throw HomeSyncClientException(switch (e.httpStatusCode) {
        // 404 is also what a tunnel answers that leads nowhere, the others
        // what a login page in front of it does.
        404 || 401 || 403 || 301 || 302 || 303 || 307 || 308 =>
          HomeSyncError.refused,
        _ => HomeSyncError.unreachable,
      });
    }
  }

  /// [response], unless the server refused.
  static Map<String, dynamic> _accepted(Map<String, dynamic> response) {
    if (response['ok'] == true) return response;
    throw HomeSyncClientException(switch (response['error']) {
      'auth' => HomeSyncError.wrongPassphrase,
      'conflict' => HomeSyncError.conflict,
      // Only with a backup there is it safe to remove it here.
      'deleted' when response['backup'] == true => HomeSyncError.deleted,
      _ => HomeSyncError.protocol,
    }, HomeServerState.fromJson(response));
  }

  Future<T> _over<T>(
    Future<SyncFrameChannel> Function() open,
    String op,
    Map<String, Object?> fields,
    Future<T> Function(SyncFrameChannel, Map<String, dynamic>) body,
    String wanted,
  ) async {
    SyncFrameChannel? channel;
    try {
      channel = await open();
      final hello = await _readJson(channel);
      final nonceHex = hello['nonce'];
      if (hello['service'] != _service || nonceHex is! String) {
        throw const HomeSyncClientException(HomeSyncError.protocol);
      }
      features = {
        for (final feature in hello['features'] as List? ?? const [])
          '$feature',
      };
      // Before anything is asked: a server that does not know profiles would
      // ignore the name and use its one diary, somebody else's.
      if ((wanted.isNotEmpty || op == 'profiles') &&
          !features.contains(profilesFeature)) {
        throw const HomeSyncClientException(HomeSyncError.serverTooOld);
      }
      if (op == 'delete' && !features.contains(deleteFeature)) {
        throw const HomeSyncClientException(HomeSyncError.serverTooOld);
      }
      final proof = HomeSyncKeys.proof(authKey, _fromHex(nonceHex), op);
      await channel.write(
        Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'op': op,
              'proof': _toHex(proof),
              if (wanted.isNotEmpty) 'profile': wanted,
              ...fields,
            }),
          ),
        ),
      );
      return await body(channel, _accepted(await _readJson(channel)));
    } on HomeSyncClientException {
      rethrow;
    } on IOException {
      throw const HomeSyncClientException(HomeSyncError.unreachable);
    } on TimeoutException {
      throw const HomeSyncClientException(HomeSyncError.unreachable);
    } on FormatException {
      throw const HomeSyncClientException(HomeSyncError.protocol);
    } finally {
      await channel?.close();
    }
  }

  static Future<Map<String, dynamic>> _readJson(
    SyncFrameChannel channel,
  ) async {
    final decoded = jsonDecode(utf8.decode(await channel.read()));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('not a JSON object');
    }
    return decoded;
  }

  static String _toHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _fromHex(String hex) {
    if (hex.length.isOdd) throw const FormatException('odd hex');
    return Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }
}
