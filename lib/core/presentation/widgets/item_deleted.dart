import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/usecase/undo_delete_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Says that the entry of [day] is deleted and offers for a moment to [undo]
/// it, see [showUndo].
void showItemDeleted(
  ScaffoldMessengerState messenger,
  S s, {
  required UndoDelete undo,
  required DateTime day,
}) => showUndo(
  messenger,
  s,
  text: s.itemDeletedSnackbar,
  undo: () => undo(day),
);

/// Says [text] about something that was just deleted, with a button that puts
/// it back.
///
/// What is deleted while the message of the one before still stands is added to
/// it: it then says how many there are, and its button puts all of them back,
/// the last one first.
void showUndo(
  ScaffoldMessengerState messenger,
  S s, {
  required String text,
  required Future<void> Function() undo,
  Duration duration = const Duration(seconds: 4),
}) {
  if (!messenger.mounted) return;
  final deleted = _open[messenger] ??= _Deleted();
  deleted.undos.add(undo);
  if (duration > deleted.duration) deleted.duration = duration;
  final count = deleted.undos.length;
  messenger.clearSnackBars();
  final message = deleted.message = messenger.showSnackBar(
    SnackBar(
      // Goes by itself, like every other one: with a button it would stay.
      persist: false,
      duration: deleted.duration,
      content: Text(count == 1 ? text : s.itemsDeletedSnackbar(count)),
      action: SnackBarAction(
        label: s.logWaterClearedUndoLabel,
        onPressed: () async {
          // Nothing more is added to these. A newer message about them, still
          // waiting for this one to leave, has nothing left to say.
          if (_open[messenger] == deleted) _open[messenger] = null;
          messenger.clearSnackBars();
          await deleted.putBack();
        },
      ),
    ),
  );
  message.closed.then((_) {
    // Not if a newer message has taken its place.
    if (_open[messenger] == deleted && deleted.message == message) {
      _open[messenger] = null;
    }
  });
}

/// What the message that stands right now is about.
final _open = Expando<_Deleted>();

class _Deleted {
  final undos = <Future<void> Function()>[];
  Duration duration = Duration.zero;
  Object? message;

  /// One after the other, and the pages once at the end, even if one of them
  /// fails.
  Future<void> putBack() async {
    final all = [...undos.reversed];
    undos.clear();
    try {
      await _each(all);
    } finally {
      locator<HomeBloc>().add(const LoadItemsEvent());
      locator<DiaryBloc>().add(const LoadDiaryYearEvent());
      locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
    }
  }

  static Future<void> _each(List<Future<void> Function()> undos) async {
    for (final (i, undo) in undos.indexed) {
      try {
        await undo();
      } catch (_) {
        // The others still come back, then it is reported as before.
        await _each(undos.sublist(i + 1));
        rethrow;
      }
    }
  }
}
