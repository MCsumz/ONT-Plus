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

  @override
  bool get isConfigured => configured;

  @override
  Future<HomeSyncResult> syncNow() async {
    syncs++;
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
}
