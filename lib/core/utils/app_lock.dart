import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart' hide State, Padding;

enum BiometricKind { fingerprint, faceId, touchId }

/// Fingerprint or face, replaceable in tests.
abstract class Biometrics {
  /// Null if the phone has none set up.
  Future<BiometricKind?> available();

  /// Whether the phone knew the person.
  Future<bool> ask(S texts);
}

class SystemBiometrics implements Biometrics {
  static const _channel = MethodChannel('com.opennutritracker/biometrics');
  final _auth = LocalAuthentication();

  @override
  Future<BiometricKind?> available() async {
    try {
      // The system's own question for it came with Android 9.
      if (Platform.isAndroid &&
          await _channel.invokeMethod<bool>('supported') != true) {
        return null;
      }
      final types = await _auth.getAvailableBiometrics();
      if (types.isEmpty) return null;
      if (!Platform.isIOS) return BiometricKind.fingerprint;
      return types.contains(BiometricType.face)
          ? BiometricKind.faceId
          : BiometricKind.touchId;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> ask(S texts) async {
    try {
      return await _auth.authenticate(
        localizedReason: texts.appLockReason,
        biometricOnly: true,
        persistAcrossBackgrounding: true,
        authMessages: [
          AndroidAuthMessages(
            signInTitle: texts.appTitle,
            signInHint: '',
            cancelButton: texts.appLockUsePin,
          ),
          IOSAuthMessages(localizedFallbackTitle: texts.appLockUsePin),
        ],
      );
    } catch (_) {
      // Cancelled, too many tries, … The PIN always works.
      return false;
    }
  }
}

/// App lock with a PIN of its own, for this phone only and for all profiles on
/// it. Only a salted hash of the PIN is kept, in a small file that goes with
/// the app. It keeps others out of the app; it does not seal the data.
class AppLock extends ChangeNotifier {
  AppLock({
    Future<Directory> Function()? folder,
    Biometrics? biometrics,
    DateTime Function() now = DateTime.now,
  }) : _folder = folder ?? getApplicationSupportDirectory,
       _biometrics = biometrics ?? SystemBiometrics(),
       _now = now;

  static final instance = AppLock();
  static final _log = Logger('AppLock');

  /// How many digits a PIN may have. Nobody has to choose: the pad has room
  /// for the longer one and knows when the shorter one is complete.
  static const pinLengths = [4, 6];

  /// This long one may switch to another app.
  static const grace = Duration(seconds: 30);

  /// After this many wrong PINs one has to wait, longer each time.
  static const freeAttempts = 5;
  static const _maxWait = Duration(minutes: 15);

  static const _fileName = 'ont_lock.json';

  final Future<Directory> Function() _folder;
  final Biometrics _biometrics;
  final DateTime Function() _now;

  var _kept = <String, Object?>{};
  bool _locked = false;
  bool _asking = false;
  bool _background = false;
  DateTime? _left;

  Future<File> get _file async => File('${(await _folder()).path}/$_fileName');

  /// Before the first page is shown.
  Future<void> load() async {
    try {
      final file = await _file;
      if (file.existsSync()) {
        _kept = (jsonDecode(file.readAsStringSync()) as Map).cast();
      }
    } catch (e) {
      _log.warning('The app lock could not be read: $e');
    }
    _locked = enabled;
  }

  /// All or nothing, so that the file is never half a lock.
  Future<void> _keep(Map<String, Object?> changes) async {
    final next = {..._kept, ...changes}..removeWhere((_, v) => v == null);
    final file = await _file;
    file.parent.createSync(recursive: true);
    File('${file.path}.new')
      ..writeAsStringSync(jsonEncode(next), flush: true)
      ..renameSync(file.path);
    _kept = next;
  }

  /// Salt and hash.
  List<String>? get _pin => switch (_kept['pin']) {
    final String pin when pin.contains(':') => pin.split(':'),
    _ => null,
  };

  bool get enabled => _pin != null;

  /// How many digits the PIN has, so that it is checked at the last one.
  int get digits => switch (_kept['digits']) {
    final int digits => digits,
    _ => pinLengths.first,
  };

  bool get biometric => enabled && _kept['biometric'] == true;
  bool get locked => _locked;

  /// The content is hidden: also in the overview of open apps.
  bool get covered => _locked || (enabled && _background);

  /// Not in front, so it shows its icon. Behind the system's own question for
  /// a finger or face the PIN stays.
  bool get away => enabled && _background && !(_locked && _asking);

  Future<BiometricKind?> availableBiometric() => _biometrics.available();

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static String _hash(String pin, String salt) => _hex(
    (PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
          ..init(Pbkdf2Parameters(utf8.encode(salt), 5000, 32)))
        .process(utf8.encode(pin)),
  );

  Future<void> setPin(String pin) async {
    final random = Random.secure();
    final salt = _hex(List.generate(16, (_) => random.nextInt(256)));
    await _keep({
      'pin': '$salt:${_hash(pin, salt)}',
      'digits': pin.length,
      'wrong': null,
      'wait': null,
    });
    notifyListeners();
  }

  Future<void> disable() async {
    await _keep({for (final key in _kept.keys) key: null});
    _locked = false;
    notifyListeners();
  }

  /// Can only be turned on once the phone knew the person.
  Future<bool> setBiometric(bool on, S texts) async {
    if (on && !await askBiometric(texts)) return false;
    await _keep({'biometric': on});
    notifyListeners();
    return true;
  }

  /// No PIN is checked until then.
  DateTime? get waitUntil {
    final ms = _kept['wait'];
    if (ms is! int) return null;
    final until = DateTime.fromMillisecondsSinceEpoch(ms);
    final left = until.difference(_now());
    // Further off only if someone has changed the clock.
    return left > Duration.zero && left <= _maxWait ? until : null;
  }

  Future<bool> checkPin(String pin) async {
    final stored = _pin;
    if (stored == null || waitUntil != null) return false;
    if (_hash(pin, stored[0]) == stored[1]) {
      if (_kept['wrong'] != null) await _keep({'wrong': null, 'wait': null});
      return true;
    }
    final wrong = switch (_kept['wrong']) { final int n => n, _ => 0 } + 1;
    final seconds = 30 * (1 << min(max(wrong - freeAttempts, 0), 5));
    await _keep({
      'wrong': wrong,
      if (wrong >= freeAttempts)
        'wait': _now()
            .add(Duration(seconds: min(seconds, _maxWait.inSeconds)))
            .millisecondsSinceEpoch,
    });
    return false;
  }

  void unlock() {
    _locked = false;
    _left = null;
    notifyListeners();
  }

  Future<bool> askBiometric(S texts) async {
    if (_asking) return false;
    _asking = true;
    var ok = false;
    try {
      ok = await _biometrics.ask(texts);
    } finally {
      _asking = false;
      // Asking itself puts the app into the background for a moment. That
      // does not count, or each cancelling would bring up the next one.
      if (ok || _locked) _left = null;
      if (_lockIfAway()) notifyListeners();
    }
    return ok;
  }

  /// Locks after a longer absence, and if the clock was put back meanwhile:
  /// then nobody can say how long it was.
  bool _lockIfAway() {
    if (_left == null || _background || _asking) return false;
    final away = _now().difference(_left!);
    if (enabled && (away >= grace || away.isNegative)) _locked = true;
    _left = null;
    return _locked;
  }

  /// True if it is time to ask for unlocking.
  bool onLifecycle(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    if (state == AppLifecycleState.hidden) _left ??= _now();
    final ask = _lockIfAway();
    if (enabled) notifyListeners();
    return ask;
  }
}
