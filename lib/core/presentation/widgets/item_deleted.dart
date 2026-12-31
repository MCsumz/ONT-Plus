import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/usecase/undo_delete_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Says that the entry of [day] is deleted and offers for a moment to [undo]
/// it. Takes the place of the message before, as only the last one can be
/// undone.
void showItemDeleted(
  ScaffoldMessengerState messenger,
  S s, {
  required UndoDelete undo,
  required DateTime day,
}) {
  if (!messenger.mounted) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        // Goes by itself, like every other one: with a button it would stay.
        persist: false,
        content: Text(s.itemDeletedSnackbar),
        action: SnackBarAction(
          label: s.logWaterClearedUndoLabel,
          onPressed: () async {
            await undo(day);
            locator<HomeBloc>().add(const LoadItemsEvent());
            locator<DiaryBloc>().add(const LoadDiaryYearEvent());
            locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
          },
        ),
      ),
    );
}
