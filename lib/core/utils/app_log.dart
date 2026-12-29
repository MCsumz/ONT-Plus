import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

/// Keeps what happened in the app on this phone, for the user to read, copy
/// or share when something goes wrong. Nothing is ever sent from here.
///
/// From [Level.INFO] up only: the finer lines name foods searched for and
/// amounts logged. Addresses are left out, as the log is made to be pasted
/// into a public issue.
class AppLog {
  static final AppLog instance = AppLog();

  /// Half of what is kept: a full file becomes the older half.
  static const _maxBytes = 200 * 1024;
  static const _flushAfter = Duration(seconds: 3);

  final Future<Directory> Function() _dir;
  final DateTime Function() _now;

  AppLog({Future<Directory> Function()? dir, DateTime Function()? now})
    : _dir = dir ?? getApplicationSupportDirectory,
      _now = now ?? DateTime.now;

  final _pending = StringBuffer();
  Timer? _flushTimer;

  /// One write after the other.
  Future<void> _writing = Future.value();
  String? _last;
  int _repeats = 0;

  /// Listens to the app's loggers and to errors nothing else caught.
  void start() {
    Logger.root.onRecord.listen(addRecord);
    // Left, the app may be ended without another word.
    AppLifecycleListener(onPause: flush);
    final onFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      add('CRASH', 'Flutter', details.exceptionAsString(), details.stack);
      onFlutterError?.call(details);
    };
    final onError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      add('CRASH', 'App', '$error', stack);
      return onError?.call(error, stack) ?? false;
    };
  }

  void addRecord(LogRecord record) {
    if (record.level < Level.INFO) return;
    final error = record.error;
    add(
      record.level.name,
      record.loggerName,
      error == null || record.message.contains('$error')
          ? record.message
          : '${record.message}: $error',
      record.stackTrace,
    );
  }

  void add(String level, String source, String message, [StackTrace? stack]) {
    var text = '$level $source: ${withoutAddresses(message)}';
    if (text.length > 1000) text = '${text.substring(0, 1000)}\u2026';
    if (stack != null) {
      final frames = stack.toString().trimRight().split('\n').take(12);
      text = '$text\n${frames.map((frame) => '    $frame').join('\n')}';
    }
    // An error in every frame would push everything else out.
    if (text == _last) {
      _repeats++;
    } else {
      _endRepeats();
      _last = text;
      _pending.writeln('${_stamp(_now())} $text');
    }
    if (level == 'CRASH') {
      // There may be no later.
      unawaited(flush());
    } else {
      _flushTimer ??= Timer(_flushAfter, flush);
    }
  }

  void _endRepeats() {
    if (_repeats > 0) _pending.writeln('    \u2026 $_repeats more of these');
    _repeats = 0;
  }

  static String _stamp(DateTime at) =>
      at.toIso8601String().split('.').first.replaceFirst('T', ' ');

  /// Hosts anyone may see: they are the same for every user.
  static final _publicHost = RegExp(
    r'(^|\.)(github\.com|githubusercontent\.com|openfoodfacts\.(org|net)|'
    r'supabase\.co|anthropic\.com|openai\.com|openrouter\.ai|googleapis\.com)$',
  );

  /// [text] without IP addresses, private servers, link queries and email
  /// addresses.
  @visibleForTesting
  static String withoutAddresses(String text) => text
      .replaceAllMapped(
        RegExp(r'''(https?://)([^/\s:?#,)'"]+)(:\d+)?([^\s?#,)'"]*)(\?[^\s,)'"]*)?'''),
        (match) => _publicHost.hasMatch(match[2]!)
            ? '${match[1]}${match[2]}${match[4]}'
                  '${match[5] == null ? '' : '?\u2026'}'
            : '${match[1]}[address]',
      )
      // How a SocketException names where it was going.
      .replaceAllMapped(
        RegExp(r'''(address = |host lookup: ['"]?)([^\s,'"]+)'''),
        (match) => _publicHost.hasMatch(match[2]!)
            ? match[0]!
            : '${match[1]}[address]',
      )
      .replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+'), '[email]')
      .replaceAll(RegExp(r'\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b'), '[address]')
      .replaceAll(
        RegExp(r'\b(fe80|f[cd][0-9a-f]{2}):[0-9a-f:]+(%\w+)?', caseSensitive: false),
        '[address]',
      );

  Future<File> _file(String name) async => File('${(await _dir()).path}/$name');
  Future<File> get _current => _file('ont_log.txt');
  Future<File> get _older => _file('ont_log_older.txt');

  Future<void> _inTurn(Future<void> Function() action) =>
      _writing = _writing.then((_) async {
        try {
          await action();
        } catch (e) {
          // Not logged, which would come straight back here.
          debugPrint('The log could not be kept: $e');
        }
      });

  Future<void> flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) return _writing;
    final text = _pending.toString();
    _pending.clear();
    return _inTurn(() async {
      final file = await _current;
      if (await file.exists() && await file.length() > _maxBytes) {
        await file.rename((await _older).path);
      }
      await file.writeAsString(text, mode: FileMode.append, flush: true);
    });
  }

  /// Everything kept, oldest first.
  Future<String> read() async {
    _endRepeats();
    _last = null;
    await flush();
    final text = StringBuffer();
    await _inTurn(() async {
      for (final file in [await _older, await _current]) {
        if (await file.exists()) text.write(await file.readAsString());
      }
    });
    return text.toString();
  }

  Future<void> clear() {
    _pending.clear();
    _repeats = 0;
    _last = null;
    return _inTurn(() async {
      for (final file in [await _older, await _current]) {
        if (await file.exists()) await file.delete();
      }
    });
  }
}
