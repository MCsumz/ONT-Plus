import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/settings/domain/export_import_failure.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/export_import_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/export_import_dialog.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:share_plus/share_plus.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

class _Bloc extends Fake implements ExportImportBloc {
  final events = <ExportImportEvent>[];
  final _states = StreamController<ExportImportState>.broadcast();

  @override
  ExportImportState state = ExportImportInitial();

  @override
  Stream<ExportImportState> get stream => _states.stream;

  @override
  void add(ExportImportEvent event) => events.add(event);

  void show(ExportImportState next) => _states.add(state = next);
}

class _SharePlatform extends SharePlatform {
  final shared = <ShareParams>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    shared.add(params);
    return const ShareResult('', ShareResultStatus.success);
  }
}

class _HomeBloc extends Fake implements HomeBloc {}

class _DiaryBloc extends Fake implements DiaryBloc {}

class _CalendarDayBloc extends Fake implements CalendarDayBloc {}

void main() {
  late _Bloc bloc;
  String? clipboard;
  var clipboardFull = false;
  late _SharePlatform share;

  setUp(() {
    bloc = _Bloc();
    clipboard = null;
    clipboardFull = false;
    share = _SharePlatform();
    locator
      ..registerSingleton<ExportImportBloc>(bloc)
      ..registerSingleton<HomeBloc>(_HomeBloc())
      ..registerSingleton<DiaryBloc>(_DiaryBloc())
      ..registerSingleton<CalendarDayBloc>(_CalendarDayBloc());
  });
  tearDown(locator.reset);

  Future<void> pump(WidgetTester tester, {Size? size}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            if (clipboardFull) throw PlatformException(code: 'error');
            clipboard = (call.arguments as Map)['text'] as String;
          case 'Clipboard.getData':
            return clipboard == null ? null : {'text': clipboard};
        }
        return null;
      },
    );
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          body: ExportImportDialog(sharePlus: SharePlus.custom(share)),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('Copy text puts the backup on the clipboard and says so', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'Copy');
    expect(bloc.events, [isA<ExportTextEvent>()]);

    bloc.show(ExportTextReady('ONTX1:${'a' * 1200}'));
    await tester.pumpAndSettle();
    expect(clipboard, startsWith('ONTX1:aaa'));
    expect(find.text('Copied, 2 KB'), findsOneWidget);
    expect(find.byTooltip('Share'), findsOneWidget);
  });

  testWidgets('says so when the phone does not take the text', (tester) async {
    await pump(tester);
    clipboardFull = true;
    bloc.show(const ExportTextReady('ONTX1:abc'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Copied'), findsNothing);
    expect(find.textContaining('too long to copy'), findsOneWidget);
  });

  testWidgets('shares a short text as a message, a long one as a file', (
    tester,
  ) async {
    await pump(tester);
    bloc.show(const ExportTextReady('ONTX1:abc'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Share'));
    await tester.pumpAndSettle();
    expect(share.shared.single.text, 'ONTX1:abc');
    expect(share.shared.single.files, isNull);

    final long = 'ONTX1:${'a' * 70000}';
    bloc.show(ExportTextReady(long));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Share'));
    await tester.pumpAndSettle();
    expect(share.shared.last.text, isNull);
    expect(share.shared.last.fileNameOverrides, ['ont-plus-backup.txt']);
    expect(await share.shared.last.files!.single.readAsString(), long);
  });

  testWidgets('Paste text asks before it imports', (tester) async {
    await pump(tester);
    clipboard = '\nONTX1:abc';
    await tap(tester, 'Paste');
    expect(find.text('Import this backup?'), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(bloc.events, isEmpty);

    await tap(tester, 'Paste');
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(bloc.events, [const ImportTextEvent('\nONTX1:abc')]);
  });

  testWidgets('any other clipboard is not asked about, but refused', (
    tester,
  ) async {
    await pump(tester);
    clipboard = 'shopping list';
    await tap(tester, 'Paste');
    expect(find.text('Import this backup?'), findsNothing);
    expect(bloc.events, [const ImportTextEvent('shopping list')]);

    bloc.show(const ExportImportError(ExportImportFailureReason.unreadableText));
    await tester.pumpAndSettle();
    expect(find.textContaining('no complete ONT+ backup text'), findsOneWidget);
  });

  testWidgets('nothing is started while an import runs', (tester) async {
    await pump(tester);
    clipboard = 'ONTX1:abc';
    bloc.show(ExportImportLoadingState());
    await tester.pump();
    for (final label in ['Copy', 'Paste']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pump();
    }
    expect(bloc.events, isEmpty);
    expect(find.text('Import this backup?'), findsNothing);
  });

  testWidgets('fits a small phone', (tester) async {
    await pump(tester, size: const Size(320, 560));
    expect(tester.takeException(), isNull);
  });
}
