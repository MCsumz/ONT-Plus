import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/presentation/widgets/item_deleted.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';

import '../../../helpers/test_l10n.dart';

class _Home extends Fake implements HomeBloc {
  int loaded = 0;

  @override
  void add(HomeEvent event) => loaded++;
}

class _Diary extends Fake implements DiaryBloc {
  @override
  void add(DiaryEvent event) {}
}

class _Day extends Fake implements CalendarDayBloc {
  @override
  void add(CalendarDayEvent event) {}
}

void main() {
  late _Home home;
  late ScaffoldMessengerState messenger;
  late List<String> back;

  setUp(() {
    home = _Home();
    back = [];
    GetIt.instance
      ..registerSingleton<HomeBloc>(home)
      ..registerSingleton<DiaryBloc>(_Diary())
      ..registerSingleton<CalendarDayBloc>(_Day());
  });
  tearDown(GetIt.instance.reset);

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    messenger = tester.state(find.byType(ScaffoldMessenger));
  }

  Future<void> delete(
    WidgetTester tester,
    String name, {
    Duration duration = const Duration(seconds: 4),
    Future<void> Function()? undo,
  }) async {
    showUndo(
      messenger,
      l10nEn,
      text: '$name deleted',
      duration: duration,
      undo: undo ?? () async => back.add(name),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapUndo(WidgetTester tester) async {
    await tester.tap(find.text(l10nEn.logWaterClearedUndoLabel));
    await tester.pumpAndSettle();
  }

  testWidgets('one alone is named, several are counted', (tester) async {
    await open(tester);
    await delete(tester, 'a');
    expect(find.text('a deleted'), findsOneWidget);
    await delete(tester, 'b');
    await delete(tester, 'c');
    expect(find.text(l10nEn.itemsDeletedSnackbar(3)), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('all come back one after the other, the last one first', (
    tester,
  ) async {
    await open(tester);
    await delete(tester, 'a');
    await delete(
      tester,
      'b',
      undo: () async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        back.add('b');
      },
    );
    await delete(tester, 'c');
    await tapUndo(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(back, ['c', 'b', 'a']);
    expect(home.loaded, 1, reason: 'the pages are loaded once');
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('undone ones do not count for the next', (tester) async {
    await open(tester);
    await delete(tester, 'a');
    await tapUndo(tester);
    await delete(tester, 'b');
    expect(find.text('b deleted'), findsOneWidget);
    await tapUndo(tester);
    expect(back, ['a', 'b']);
  });

  testWidgets('what went before the message left stays deleted', (
    tester,
  ) async {
    await open(tester);
    await delete(tester, 'a');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    await delete(tester, 'b');
    expect(find.text('b deleted'), findsOneWidget);
    await tapUndo(tester);
    expect(back, ['b']);
  });

  testWidgets('each one gives the message its full time again', (tester) async {
    await open(tester);
    await delete(tester, 'a', duration: const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 4));
    await delete(tester, 'b');
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(l10nEn.itemsDeletedSnackbar(2)), findsOneWidget);
    await tapUndo(tester);
    expect(back, ['b', 'a']);
  });

  testWidgets('one that fails does not keep the others away', (tester) async {
    await open(tester);
    await delete(tester, 'a');
    await delete(tester, 'b', undo: () async => throw StateError('b'));
    await delete(tester, 'c');
    final errors = <Object>[];
    final button = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
    await (button.onPressed as Future<void> Function())()
        .catchError((Object e) => errors.add(e));
    await tester.pumpAndSettle();
    expect(back, ['c', 'a']);
    expect(errors, hasLength(1));
    expect(home.loaded, 1);
  });
}
