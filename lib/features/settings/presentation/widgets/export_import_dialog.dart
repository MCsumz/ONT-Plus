import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/domain/backup_text.dart';
import 'package:opennutritracker/features/settings/domain/export_import_failure.dart';
import 'package:opennutritracker/features/settings/domain/usecase/export_data_usecase.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/export_import_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/export_import_error_text.dart';
import 'package:opennutritracker/features/sync/presentation/phone_sync_screen.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:share_plus/share_plus.dart';

/// Export / Import App Data dialog. A SegmentedButton at the top picks
/// which format the user is working with — JSON (the canonical
/// backup-and-restore format the app round-trips through) or CSV (a
/// spreadsheet-friendly view).
///
/// Both segments support Export and Import. The asymmetry is that CSV
/// export omits recipes (the nested-ingredient shape doesn't flatten
/// cleanly) and CSV import therefore doesn't restore recipes either —
/// a user who wants their recipes in a backup should pick JSON.
class ExportImportDialog extends StatefulWidget {
  const ExportImportDialog({super.key, this.sharePlus});

  /// Replaced in tests.
  final SharePlus? sharePlus;

  @override
  State<ExportImportDialog> createState() => _ExportImportDialogState();
}

class _ExportImportDialogState extends State<ExportImportDialog> {
  final _exportImportBloc = locator<ExportImportBloc>();
  final _homeBloc = locator<HomeBloc>();
  final _diaryBloc = locator<DiaryBloc>();
  final _calendarDayBloc = locator<CalendarDayBloc>();

  ExportFormat _exportFormat = ExportFormat.json;

  /// Two beside each other leave little room for their labels.
  static final _halfWidth = OutlinedButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 8),
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        S.of(context).exportImportAppDataLabel,
        overflow: TextOverflow.ellipsis,
        maxLines: 2,
      ),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<ExportFormat>(
              segments: const [
                ButtonSegment(
                  value: ExportFormat.json,
                  label: Text('JSON'),
                ),
                ButtonSegment(
                  value: ExportFormat.csv,
                  label: Text('CSV'),
                ),
              ],
              selected: {_exportFormat},
              onSelectionChanged: (next) {
                setState(() => _exportFormat = next.first);
                // Clear any success/error chrome left over from a
                // previous export so the description re-appears under
                // the new format selection.
                _exportImportBloc.add(ResetExportImportStateEvent());
              },
            ),
            if (_exportFormat == ExportFormat.csv) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 18,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      S.of(context).exportImportCsvRecipesNote,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.secondary,
                          ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            BlocConsumer<ExportImportBloc, ExportImportState>(
              bloc: _exportImportBloc,
              listener: (context, state) {
                if (state is ExportTextReady) _toClipboard(state.text);
              },
              builder: (context, state) {
                if (state is ExportImportInitial) {
                  return Text(
                    S.of(context).exportImportDescription,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 15,
                  );
                } else if (state is ExportImportLoadingState) {
                  return const LinearProgressIndicator();
                } else if (state is ExportImportSuccess) {
                  refreshScreens();
                  return Row(
                    children: [
                      Icon(
                        Icons.check_circle,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(S.of(context).exportImportSuccessLabel),
                      ),
                    ],
                  );
                } else if (state is ExportTextReady && !_copyFailed) {
                  return Row(
                    children: [
                      Icon(
                        Icons.check_circle,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          S.of(context).backupTextCopied(
                                (state.text.length / 1000).ceil(),
                              ),
                        ),
                      ),
                      Builder(
                        builder: (context) => IconButton(
                          tooltip: S.of(context).backupTextShare,
                          icon: const Icon(Icons.ios_share_rounded),
                          onPressed: () => _shareText(context, state.text),
                        ),
                      ),
                    ],
                  );
                } else if (state is ExportImportError ||
                    state is ExportTextReady) {
                  return Row(
                    children: [
                      Icon(
                        Icons.error,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          exportImportErrorText(
                            S.of(context),
                            state is ExportImportError
                                ? state.reason
                                : ExportImportFailureReason.textTooLong,
                          ),
                        ),
                      ),
                    ],
                  );
                }
                return const SizedBox.shrink();
              },
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Text(
              S.of(context).backupTextTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              S.of(context).backupTextNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    identifier: 'backup-text-copy',
                    child: OutlinedButton.icon(
                      style: _halfWidth,
                      onPressed: _copyText,
                      icon: const Icon(Icons.copy_rounded),
                      label: Text(
                        S.of(context).backupTextCopy,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    identifier: 'backup-text-paste',
                    child: OutlinedButton.icon(
                      style: _halfWidth,
                      onPressed: _pasteText,
                      icon: const Icon(Icons.content_paste_rounded),
                      label: Text(
                        S.of(context).backupTextPaste,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Text(
              S.of(context).syncTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    identifier: 'sync-show-code',
                    child: OutlinedButton.icon(
                      style: _halfWidth,
                      onPressed: () => _sync(SyncRole.host),
                      icon: const Icon(Icons.qr_code_2_rounded),
                      label: Text(
                        S.of(context).syncShowCodeLabel,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    identifier: 'sync-scan-code',
                    child: OutlinedButton.icon(
                      style: _halfWidth,
                      onPressed: () => _sync(SyncRole.join),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: Text(
                        S.of(context).syncScanCodeLabel,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => _exportImportBloc.add(
            ExportDataEvent(format: _exportFormat),
          ),
          child: Text(S.of(context).exportAction),
        ),
        TextButton(
          onPressed: () => _exportImportBloc.add(
            ImportDataEvent(format: _exportFormat),
          ),
          child: Text(S.of(context).importAction),
        ),
      ],
    );
  }

  /// One at a time: a second import would run into the first.
  bool get _busy => _exportImportBloc.state is ExportImportLoadingState;

  void _copyText() {
    if (!_busy) _exportImportBloc.add(ExportTextEvent());
  }

  /// Set when the phone would not take the text.
  bool _copyFailed = false;

  Future<void> _toClipboard(String text) async {
    var failed = false;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      failed = true;
    }
    if (mounted && failed != _copyFailed) setState(() => _copyFailed = failed);
  }

  Future<void> _shareText(BuildContext context, String text) async {
    final asFile = text.length > BackupText.maxMessageLength;
    final box = context.findRenderObject() as RenderBox?;
    await (widget.sharePlus ?? SharePlus.instance).share(
      ShareParams(
        text: asFile ? null : text,
        files: asFile
            ? [XFile.fromData(utf8.encode(text), mimeType: 'text/plain')]
            : null,
        fileNameOverrides: asFile ? ['ont-plus-backup.txt'] : null,
        sharePositionOrigin:
            box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  /// Straight from the clipboard: a text field would have to lay out
  /// hundreds of thousands of characters.
  Future<void> _pasteText() async {
    if (_busy) return;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    if (text.trimLeft().startsWith(BackupText.prefix)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(S.of(context).backupTextImportTitle),
          content: Text(S.of(context).backupTextImportBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(S.of(context).dialogCancelLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(S.of(context).importAction),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    // Anything else ends in the bloc's message for a wrong text.
    _exportImportBloc.add(ImportTextEvent(text));
  }

  Future<void> _sync(SyncRole role) async {
    final synced = await openPhoneSync(context, role);
    if (synced) refreshScreens();
  }

  void refreshScreens() {
    _homeBloc.add(const LoadItemsEvent());
    _diaryBloc.add(const LoadDiaryYearEvent());
    _calendarDayBloc.add(RefreshCalendarDayEvent());
    // A restore can replace the goal settings (#1363): the Settings
    // dialogs, the Profile water goal and Trends' goal lines read them
    // from blocs that keep their loaded state until told to reload.
    locator<SettingsBloc>().add(LoadSettingsEvent());
    locator<ProfileBloc>().add(LoadProfileEvent());
    final trendsBloc = locator<TrendsBloc>();
    final trendsState = trendsBloc.state;
    if (trendsState is TrendsLoaded) {
      trendsBloc.add(LoadTrendsEvent(rangeDays: trendsState.rangeDays));
    }
  }
}
