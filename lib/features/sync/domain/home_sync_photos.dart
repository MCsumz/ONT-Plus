import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/data/sync_store.dart';
import 'package:opennutritracker/features/sync/domain/home_sync_keys.dart';
import 'package:opennutritracker/features/sync/domain/sync_cipher.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';

/// Photos on the home server, kept apart from the diary: each is sealed on
/// its own and stored under a name taken from its content (see
/// [HomeSyncKeys.photoId]), so it travels once, and the diary only lists
/// the photos it uses, by path, in [manifestFileName]. Photos are sealed
/// with the diary's key.
class HomeSyncPhotos {
  static const manifestFileName = 'sync_photos.json';

  /// Photos per request, which bounds what is held in memory at once.
  static const _batch = 16;

  final SyncEngine _engine;
  final HomeSyncSettingsStore _settings;
  final Uint8List _key;

  HomeSyncPhotos(this._engine, this._settings, this._key);

  /// This phone's bundle without its photos, and the photos it uses: path
  /// to name.
  Future<({Uint8List bundle, Map<String, String> photos})> buildBundle() async {
    var photos = <String, String>{};
    final bundle = await _engine.buildBundle(
      nextBaseId: SyncStore.newId(),
      photosApart: (paths) async {
        photos = await _names(paths);
        final bytes = utf8.encode(jsonEncode(photos));
        return [ArchiveFile(manifestFileName, bytes.length, bytes)];
      },
    );
    return (bundle: bundle, photos: photos);
  }

  /// Sends the photos in [photos] the server does not have yet.
  Future<void> upload(HomeSyncClient client, Map<String, String> photos) async {
    if (photos.isEmpty) return;
    final pathOf = {for (final e in photos.entries) e.value: e.key};
    final missing = [
      for (final id in await client.photosMissing(pathOf.keys))
        if (pathOf.containsKey(id)) id,
    ];
    final key = _key;
    for (var i = 0; i < missing.length; i += _batch) {
      final batch = <String, Uint8List>{};
      for (final id in missing.skip(i).take(_batch)) {
        final file = File(await UserImageStorage.absolutePath(pathOf[id]!));
        if (await file.exists()) batch[id] = await file.readAsBytes();
      }
      if (batch.isEmpty) continue;
      final sealed = await Isolate.run(
        () => {
          for (final MapEntry(key: id, value: photo) in batch.entries)
            id: SyncCipher(key).encrypt(photo),
        },
      );
      await client.photosPut(sealed);
    }
  }

  /// Fetches the photos [bundle] lists that this phone does not have.
  /// Photos the server no longer has are left out.
  Future<void> download(HomeSyncClient client, Uint8List bundle) async {
    final listed = await Isolate.run(() => _manifest(bundle));
    if (listed.isEmpty) return;
    final missing = await _engine.missingPhotos(listed.keys);
    final pathsOf = <String, List<String>>{};
    for (final path in missing) {
      (pathsOf[listed[path]!] ??= []).add(path);
    }
    final ids = pathsOf.keys.toList();
    final key = _key;
    for (var i = 0; i < ids.length; i += _batch) {
      final sealed = await client.photosGet(ids.skip(i).take(_batch));
      final opened = await Isolate.run(() {
        final photos = <String, Uint8List>{};
        for (final MapEntry(key: id, value: message) in sealed.entries) {
          try {
            final photo = SyncCipher(key).decrypt(message);
            // The name proves the photo is the one listed, not another
            // photo of this diary handed back in its place.
            if (HomeSyncKeys.photoId(key, photo) == id) photos[id] = photo;
          } on SyncCipherException {
            // Not sealed with this passphrase: left out.
          }
        }
        return photos;
      });
      await _engine.writePhotos({
        for (final MapEntry(key: id, value: photo) in opened.entries)
          for (final path in pathsOf[id] ?? const <String>[]) path: photo,
      });
    }
  }

  static Map<String, String> _manifest(Uint8List bundle) {
    try {
      final file = ZipDecoder().decodeBytes(bundle).findFile(manifestFileName);
      if (file == null) return const {};
      final json = jsonDecode(utf8.decode(file.content));
      if (json is! Map) return const {};
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is String && value.length == 64) '$key': value,
      };
    } catch (_) {
      return const {};
    }
  }

  /// The server name of each photo at [paths]. A photo worked out before,
  /// and unchanged since, is not read again.
  Future<Map<String, String>> _names(List<String> paths) async {
    final known = await _settings.readPhotoIds();
    final names = <String, String>{};
    final stamps = <String, String>{};
    final toRead = <String, Uint8List>{};
    for (final path in paths) {
      final file = File(await UserImageStorage.absolutePath(path));
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound) continue;
      final stamp = '${stat.size}:${stat.modified.millisecondsSinceEpoch}';
      stamps[path] = stamp;
      final before = known[path];
      if (before is Map && before['stamp'] == stamp && before['id'] is String) {
        names[path] = before['id'] as String;
      } else {
        toRead[path] = await file.readAsBytes();
      }
    }
    if (toRead.isNotEmpty) {
      final key = _key;
      names.addAll(
        await Isolate.run(
          () => {
            for (final MapEntry(key: path, value: photo) in toRead.entries)
              path: HomeSyncKeys.photoId(key, photo),
          },
        ),
      );
    }
    await _settings.writePhotoIds({
      for (final MapEntry(key: path, value: id) in names.entries)
        path: {'stamp': stamps[path], 'id': id},
    });
    return names;
  }
}
