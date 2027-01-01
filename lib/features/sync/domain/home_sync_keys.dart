import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// The two keys a home sync passphrase stands for.
///
/// Both come from the passphrase by PBKDF2-HMAC-SHA256, with different
/// salts: [auth] proves to the home server that a phone knows the
/// passphrase (the server stores only this one, see
/// tools/home_sync_server), and [encryption] seals the diary, so the server
/// can check who connects without being able to read what it stores.
class HomeSyncKeys {
  /// Must match the server's KDF_ITERATIONS and AUTH_SALT.
  static const iterations = 150000;
  static const _authSalt = 'ONT+ home sync auth v1';
  static const _encryptionSalt = 'ONT+ home sync key v1';

  final Uint8List auth;
  final Uint8List encryption;

  const HomeSyncKeys({required this.auth, required this.encryption});

  /// Off the UI thread: the derivation is deliberately slow.
  static Future<HomeSyncKeys> derive(String passphrase) =>
      Isolate.run(() => deriveNow(passphrase));

  static HomeSyncKeys deriveNow(String passphrase) => HomeSyncKeys(
    auth: _pbkdf2(passphrase, _authSalt),
    encryption: _pbkdf2(passphrase, _encryptionSalt),
  );

  static Uint8List _pbkdf2(String passphrase, String salt) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(
        Pbkdf2Parameters(Uint8List.fromList(utf8.encode(salt)), iterations, 32),
      );
    return derivator.process(Uint8List.fromList(utf8.encode(passphrase)));
  }

  /// The name a photo is stored under on the server: HMAC-SHA256 of its
  /// bytes with a key from [encryption], so the same photo always gets the
  /// same name while the server cannot tell from it what the photo shows.
  static String photoId(Uint8List encryption, List<int> photo) {
    final key = (HMac(SHA256Digest(), 64)..init(KeyParameter(encryption)))
        .process(Uint8List.fromList(utf8.encode('ONT+ photo id v1')));
    final mac = HMac(SHA256Digest(), 64)..init(KeyParameter(key));
    return mac
        .process(photo is Uint8List ? photo : Uint8List.fromList(photo))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// Where the server answers through a tunnel; everywhere else it says 404.
  static String webPath(Uint8List authKey) {
    final mac = HMac(SHA256Digest(), 64)..init(KeyParameter(authKey));
    return mac
        .process(Uint8List.fromList(utf8.encode('web path')))
        .take(16)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// HMAC-SHA256 over the server's [nonce] and the request's [op]: proof of
  /// the passphrase that is useless for any other connection.
  static Uint8List proof(Uint8List authKey, Uint8List nonce, String op) {
    final mac = HMac(SHA256Digest(), 64)..init(KeyParameter(authKey));
    return mac.process(Uint8List.fromList([...nonce, ...utf8.encode(op)]));
  }
}
