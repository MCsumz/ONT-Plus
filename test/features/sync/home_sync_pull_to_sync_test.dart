import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_pull_to_sync.dart';
import 'package:opennutritracker/generated/l10n.dart';

class _Sync extends HomeSync {
  bool configured = true;
  HomeSyncOutcome outcome = HomeSyncOutcome.synced;
  int syncs = 0;

  /// Holds a sync until completed.
  Completer<void>? hold;

  @override
  bool get isConfigured => configured;

  @override
  Future<HomeSyncResult> syncNow() async {
    syncs++;
    await hold?.future;
    return HomeSyncResult(outcome);
  }
}

void main() {
  late _Sync sync;

  setUp(() {
    sync = _Sync();
    locator.registerSingleton<HomeSync>(sync);
  });

  tearDown(() => locator.reset());

  // Two tabs, the second with a row scrolling sideways, as in the app.
  Future<void> open(WidgetTester tester, {int tab = 0}) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      home: Scaffold(
        body: HomeSyncPullToSync(
          child: IndexedStack(
            index: tab,
            children: [
              ListView(children: const [Text('short page')]),
              ListView(
                children: [
                  SizedBox(
                    height: 100,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: const [
                        SizedBox(width: 2000, child: Text('sideways')),
                      ],
                    ),
                  ),
                  const Text('second page'),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> pull(WidgetTester tester, String text) async {
    await tester.fling(find.text(text), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
  }

  testWidgets('pulling down syncs and confirms, on every tab', (tester) async {
    await open(tester);
    await pull(tester, 'short page');
    expect(sync.syncs, 1);
    expect(find.text('Synced'), findsOneWidget);

    sync.outcome = HomeSyncOutcome.upToDate;
    await open(tester, tab: 1);
    await pull(tester, 'second page');
    expect(sync.syncs, 2);
    expect(find.text('Up to date'), findsOneWidget);
  });

  testWidgets('says so when the server cannot be reached', (tester) async {
    sync.outcome = HomeSyncOutcome.unreachable;
    await open(tester);
    await pull(tester, 'short page');
    expect(find.textContaining('Server not reachable'), findsOneWidget);
  });

  testWidgets('scrolling sideways does not sync', (tester) async {
    await open(tester, tab: 1);
    await tester.fling(find.text('sideways'), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(sync.syncs, 0);
  });

  testWidgets('does nothing while home sync is not set up', (tester) async {
    sync.configured = false;
    await open(tester);
    await pull(tester, 'short page');
    expect(sync.syncs, 0);
    expect(find.byType(SnackBar), findsNothing);
  });

  final spinner = find.byType(RefreshProgressIndicator);

  testWidgets('pushed back up before letting go, it does not sync', (
    tester,
  ) async {
    await open(tester);
    final finger = await tester.startGesture(
      tester.getCenter(find.text('short page')),
    );
    await finger.moveBy(const Offset(0, 30));
    // Far past where it would sync, then a little back.
    await finger.moveBy(const Offset(0, 400));
    await tester.pump();
    expect(spinner, findsOneWidget);
    await finger.moveBy(const Offset(0, -60));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
    expect(sync.syncs, 0);
    expect(spinner, findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('pushed back and pulled down again, it syncs', (tester) async {
    await open(tester);
    final finger = await tester.startGesture(
      tester.getCenter(find.text('short page')),
    );
    await finger.moveBy(const Offset(0, 30));
    await finger.moveBy(const Offset(0, 300));
    await finger.moveBy(const Offset(0, -100));
    await finger.moveBy(const Offset(0, 120));
    await finger.up();
    await tester.pumpAndSettle();
    expect(sync.syncs, 1);
  });

  testWidgets('pushing up while it syncs puts the spinner away, and the sync '
      'finishes without a word', (tester) async {
    sync.hold = Completer();
    await open(tester);
    await tester.fling(find.text('short page'), const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sync.syncs, 1);
    expect(spinner, findsOneWidget);

    await tester.drag(find.text('short page'), const Offset(0, -120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(spinner, findsNothing);

    sync.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    // And the next pull is a sync of its own again.
    sync.hold = null;
    await pull(tester, 'short page');
    expect(sync.syncs, 2);
    expect(find.text('Synced'), findsOneWidget);
  });

  testWidgets('a small push leaves the spinner of a running sync', (
    tester,
  ) async {
    sync.hold = Completer();
    await open(tester);
    await tester.fling(find.text('short page'), const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.text('short page'), const Offset(0, -35));
    await tester.pump(const Duration(milliseconds: 300));
    expect(spinner, findsOneWidget);
    sync.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Synced'), findsOneWidget);
    expect(spinner, findsNothing);
  });
}
