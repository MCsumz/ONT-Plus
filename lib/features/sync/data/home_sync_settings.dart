import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:opennutritracker/core/utils/secure_app_storage_provider.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:path_provider/path_provider.dart';

/// Where the home server is and how this phone uses it.
class HomeSyncConfig {
  /// As typed: a host name or IP address, optionally with ":port". Empty:
  /// not set up.
  final String address;

  /// As typed: where the server answers away from home, through a tunnel.
  /// Empty: it is only reached at home.
  final String publicAddress;

  /// Sync when the app opens and when it is left.
  final bool autoSync;

  /// Which profile on the server each profile on this phone syncs with, so
  /// two people's diaries never mix. Empty text is the diary the server
  /// kept before it knew profiles. One without an entry does not sync.
  final Map<String, String> profiles;

  const HomeSyncConfig({
    this.address = '',
    this.publicAddress = '',
    this.autoSync = true,
    this.profiles = const {},
  });

  HomeSyncConfig copyWith({
    String? address,
    String? publicAddress,
    bool? autoSync,
    Map<String, String>? profiles,
  }) => HomeSyncConfig(
    address: address ?? this.address,
    publicAddress: publicAddress ?? this.publicAddress,
    autoSync: autoSync ?? this.autoSync,
    profiles: profiles ?? this.profiles,
  );

  /// The profile that syncs with the server's diary from before profiles.
  String? get firstDiaryProfileId {
    for (final MapEntry(:key, :value) in profiles.entries) {
      if (value.isEmpty) return key;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'address': address,
    'publicAddress': publicAddress,
    'autoSync': autoSync,
    'profiles': profiles,
    // What versions before 2.8.27 read: the one profile that syncs.
    'profileId': firstDiaryProfileId ?? '',
  };

  factory HomeSyncConfig.fromJson(Map<String, dynamic> json) {
    final profiles = json['profiles'];
    final only = json['profileId'];
    return HomeSyncConfig(
      address: json['address'] as String? ?? '',
      publicAddress: json['publicAddress'] as String? ?? '',
      autoSync: json['autoSync'] as bool? ?? true,
      profiles: profiles is Map
          ? {
              for (final MapEntry(:key, :value) in profiles.entries)
                if (value is String) '$key': value,
            }
          : {if (only is String && only.isNotEmpty) only: ''},
    );
  }
}

/// How the last home sync went, for the status in Settings.
class HomeSyncStatus {
  final DateTime? lastAttempt;
  final DateTime? lastSuccess;

  /// A [HomeSyncOutcome] name.
  final String? outcome;
  final int? serverVersion;
  final String? serverUpdatedBy;
  final DateTime? serverUpdatedAt;

  /// The server's last uploads as last seen, newest first; null when it
  /// keeps none.
  final List<HomeSyncUpload>? serverUploads;
  final int added;
  final int updated;
  final int removed;

  const HomeSyncStatus({
    this.lastAttempt,
    this.lastSuccess,
    this.outcome,
    this.serverVersion,
    this.serverUpdatedBy,
    this.serverUpdatedAt,
    this.serverUploads,
    this.added = 0,
    this.updated = 0,
    this.removed = 0,
  });

  HomeSyncStatus withUploads(List<HomeSyncUpload>? uploads) => HomeSyncStatus(
    lastAttempt: lastAttempt,
    lastSuccess: lastSuccess,
    outcome: outcome,
    serverVersion: serverVersion,
    serverUpdatedBy: serverUpdatedBy,
    serverUpdatedAt: serverUpdatedAt,
    serverUploads: uploads,
    added: added,
    updated: updated,
    removed: removed,
  );

  Map<String, dynamic> toJson() => {
    'lastAttempt': lastAttempt?.toIso8601String(),
    'lastSuccess': lastSuccess?.toIso8601String(),
    'outcome': outcome,
    'serverVersion': serverVersion,
    'serverUpdatedBy': serverUpdatedBy,
    'serverUpdatedAt': serverUpdatedAt?.toIso8601String(),
    'serverUploads': serverUploads?.map((upload) => upload.toJson()).toList(),
    'added': added,
    'updated': updated,
    'removed': removed,
  };

  factory HomeSyncStatus.fromJson(Map<String, dynamic> json) {
    DateTime? date(String key) => DateTime.tryParse(json[key] as String? ?? '');
    return HomeSyncStatus(
      lastAttempt: date('lastAttempt'),
      lastSuccess: date('lastSuccess'),
      outcome: json['outcome'] as String?,
      serverVersion: (json['serverVersion'] as num?)?.toInt(),
      serverUpdatedBy: json['serverUpdatedBy'] as String?,
      serverUpdatedAt: date('serverUpdatedAt'),
      serverUploads: HomeSyncUpload.listFromJson(json['serverUploads']),
      added: (json['added'] as num?)?.toInt() ?? 0,
      updated: (json['updated'] as num?)?.toInt() ?? 0,
      removed: (json['removed'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Holds the two passphrase keys; the keystore / keychain in the app.
abstract class HomeSyncKeyStore {
  Future<HomeSyncKeys?> read();
  Future<void> write(HomeSyncKeys keys);
  Future<void> clear();
}

class SecureHomeSyncKeyStore implements HomeSyncKeyStore {
  static const _authTag = 'HomeSyncAuthKey';
  static const _encryptionTag = 'HomeSyncEncryptionKey';

  const SecureHomeSyncKeyStore();

  @override
  Future<HomeSyncKeys?> read() async {
    final storage = SecureAppStorageProvider.secureAppStorage;
    final auth = await storage.read(key: _authTag);
    final encryption = await storage.read(key: _encryptionTag);
    if (auth == null || encryption == null) return null;
    return HomeSyncKeys(
      auth: Uint8List.fromList(base64.decode(auth)),
      encryption: Uint8List.fromList(base64.decode(encryption)),
    );
  }

  @override
  Future<void> write(HomeSyncKeys keys) async {
    final storage = SecureAppStorageProvider.secureAppStorage;
    await storage.write(key: _authTag, value: base64.encode(keys.auth));
    await storage.write(
      key: _encryptionTag,
      value: base64.encode(keys.encryption),
    );
  }

  @override
  Future<void> clear() async {
    final storage = SecureAppStorageProvider.secureAppStorage;
    await storage.delete(key: _authTag);
    await storage.delete(key: _encryptionTag);
  }
}

/// The address, switches and last status, in the app's support folder
/// beside the phone sync's bookkeeping. No diary content, no secrets.
class HomeSyncSettingsStore {
  final Future<Directory> Function() _rootDir;
  final HomeSyncKeyStore keys;

  HomeSyncSettingsStore({
    Future<Directory> Function()? rootDir,
    HomeSyncKeyStore? keys,
  }) : _rootDir = rootDir ?? getApplicationSupportDirectory,
       keys = keys ?? const SecureHomeSyncKeyStore();

  Future<File> _file(String name) async {
    final dir = Directory('${(await _rootDir()).path}/ont_sync');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/$name');
  }

  Future<Map<String, dynamic>?> _read(String name) async {
    final file = await _file(name);
    if (!await file.exists()) return null;
    try {
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String name, Map<String, dynamic> json) async {
    final file = await _file(name);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(file.path);
  }

  Future<HomeSyncConfig> readConfig() async {
    final json = await _read('home_sync_config.json');
    return json == null
        ? const HomeSyncConfig()
        : HomeSyncConfig.fromJson(json);
  }

  Future<void> writeConfig(HomeSyncConfig config) =>
      _write('home_sync_config.json', config.toJson());

  /// How each profile's last sync went. Before 2.8.27 there was one status,
  /// that of [firstProfileId].
  Future<Map<String, HomeSyncStatus>> readStatuses(
    String? firstProfileId,
  ) async {
    final json = await _read('home_sync_statuses.json');
    if (json != null) {
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is Map<String, dynamic>) key: HomeSyncStatus.fromJson(value),
      };
    }
    final only = await _read('home_sync_status.json');
    if (only == null || firstProfileId == null) return {};
    return {firstProfileId: HomeSyncStatus.fromJson(only)};
  }

  Future<void> writeStatuses(Map<String, HomeSyncStatus> statuses) =>
      _write('home_sync_statuses.json', {
        for (final MapEntry(:key, :value) in statuses.entries)
          key: value.toJson(),
      });

  /// The server names of this phone's photos already worked out, per path,
  /// with the size and time of the file they were worked out for.
  Future<Map<String, dynamic>> readPhotoIds() async =>
      await _read('home_sync_photo_ids.json') ?? {};

  Future<void> writePhotoIds(Map<String, dynamic> ids) =>
      _write('home_sync_photo_ids.json', ids);
}
