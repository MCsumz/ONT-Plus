import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/empty_hint.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/app_log.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

/// What to give along with a report: the app and the phone, then the log.
/// The newest [limit] characters of it, as an issue takes no more than 65536.
Future<String> logForSharing(
  BuildContext context, {
  AppLog? log,
  int? limit,
}) async {
  final view = View.of(context);
  final locale = Localizations.localeOf(context).toLanguageTag();
  final info = await PackageInfo.fromPlatform();
  final size = view.physicalSize;
  final head =
      'ONT+ ${info.version} (${info.buildNumber})\n'
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion}\n'
      '${size.width.round()} x ${size.height.round()} at '
      '${view.display.refreshRate.round()} Hz, $locale\n\n';
  var text = await (log ?? AppLog.instance).read();
  if (limit != null && text.length > limit) {
    text = text.substring(text.length - limit);
    text = '\u2026\n${text.substring(text.indexOf('\n') + 1)}';
  }
  return '$head$text';
}

/// Copies [logForSharing] and says so.
Future<void> copyLog(BuildContext context, {AppLog? log}) async {
  final messenger = ScaffoldMessenger.of(context);
  final done = S.of(context).logCopied;
  final text = await logForSharing(context, log: log, limit: 60000);
  await Clipboard.setData(ClipboardData(text: text));
  messenger.showSnackBar(SnackBar(content: Text(done)));
}

/// The log kept on this phone, newest first, to copy, share or clear.
class LogScreen extends StatefulWidget {
  final AppLog? log;
  final SharePlus? sharePlus;

  const LogScreen({super.key, this.log, this.sharePlus});

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  AppLog get _log => widget.log ?? AppLog.instance;

  /// Newest first; null until read.
  List<String>? _entries;
  final _shareKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final text = await _log.read();
    if (!mounted) return;
    setState(() {
      // An entry starts with its date; a stack trace is indented below it.
      _entries = text.isEmpty
          ? const []
          : text
                .trimRight()
                .split(RegExp(r'\n(?! )'))
                .reversed
                .toList(growable: false);
    });
  }

  Future<void> _share() async {
    final box = _shareKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final text = await logForSharing(context, log: _log);
    await (widget.sharePlus ?? SharePlus.instance).share(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(utf8.encode(text)),
            mimeType: 'text/plain',
          ),
        ],
        fileNameOverrides: const ['ONT-Plus-log.txt'],
        sharePositionOrigin: origin,
      ),
    );
  }

  Future<void> _clear() async {
    await _log.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final palette = theme.brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
    final entries = _entries;
    final hasEntries = entries != null && entries.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.logTitle),
        actions: [
          Semantics(
            identifier: 'log-copy',
            child: IconButton(
              tooltip: s.logCopyLabel,
              onPressed: hasEntries ? () => copyLog(context, log: _log) : null,
              icon: const Icon(Icons.copy_rounded),
            ),
          ),
          Semantics(
            identifier: 'log-share',
            child: IconButton(
              key: _shareKey,
              tooltip: s.logShareLabel,
              onPressed: hasEntries ? _share : null,
              icon: const Icon(Icons.ios_share_rounded),
            ),
          ),
          Semantics(
            identifier: 'log-clear',
            child: IconButton(
              tooltip: s.logClearLabel,
              onPressed: hasEntries ? _clear : null,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ),
        ],
      ),
      body: entries == null
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.all(Dimens.spacing16),
              itemCount: entries.isEmpty ? 2 : entries.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: Dimens.spacing16),
                    child: Text(
                      s.logHint,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: palette.textMuted,
                      ),
                    ),
                  );
                }
                if (entries.isEmpty) {
                  return EmptyHint(
                    icon: Icons.check_circle_outline_rounded,
                    title: s.logEmpty,
                  );
                }
                final entry = entries[i - 1];
                final isBad = RegExp(
                  r'^\S+ \S+ (CRASH|SEVERE|SHOUT) ',
                ).hasMatch(entry);
                return Padding(
                  padding: const EdgeInsets.only(bottom: Dimens.spacing8),
                  child: Text(
                    entry,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: Platform.isIOS ? 'Menlo' : 'monospace',
                      color: isBad ? theme.colorScheme.error : null,
                    ),
                  ),
                );
              },
            ),
    );
  }
}
