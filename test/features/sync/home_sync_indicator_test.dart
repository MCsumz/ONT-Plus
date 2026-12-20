import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_indicator.dart';
import 'package:opennutritracker/generated/l10n.dart';

class _Sync extends HomeSync {
  bool configured = true;
  bool busy = false;
  HomeSyncStatus current = const HomeSyncStatus();
  DateTime? confirmed;

  @override
  bool get isConfigured => configured;
  @override
  bool get running => busy;
  @override
  HomeSyncStatus get status => current;
  @override
  DateTime? get confirmedAt => confirmed;

  void changed() => notifyListeners();
}

void main() {
  late _Sync sync;

  setUpAll(() => initializeDateFormatting('en'));
  setUp(() => locator.registerSingleton<HomeSync>(sync = _Sync()));
  tearDown(() => locator.reset());

  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    const MaterialApp(
      localizationsDelegates: [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: [Locale('en')],
      home: Scaffold(body: Column(children: [HomeSyncIndicator()])),
    ),
  );

  testWidgets('shows syncing, up to date and not synced, with the time', (
    tester,
  ) async {
    final now = DateTime.now();
    final clock = DateFormat.Hm('en').format(now);
    sync.busy = true;
    await open(tester);
    expect(find.text('Syncing…'), findsOneWidget);

    sync
      ..busy = false
      ..confirmed = now
      ..current = const HomeSyncStatus(outcome: 'synced')
      ..changed();
    await tester.pump();
    expect(find.text('Up to date · $clock'), findsOneWidget);

    sync
      ..current = const HomeSyncStatus(outcome: 'unreachable')
      ..changed();
    await tester.pump();
    expect(find.text('Not synced since $clock'), findsOneWidget);
  });

  testWidgets('takes no space while home sync is not set up', (tester) async {
    sync.configured = false;
    await open(tester);
    expect(tester.getSize(find.byType(HomeSyncIndicator)).height, 0);
  });
}
