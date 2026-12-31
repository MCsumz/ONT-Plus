import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/features/updates/domain/app_update.dart';
import 'package:opennutritracker/features/updates/domain/app_updater.dart';
import 'package:opennutritracker/features/updates/domain/release_notes.dart';
import 'package:opennutritracker/features/updates/presentation/whats_new_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _log = '''
# Changelog

## Unreleased

- Not out yet

## 2.8.20 - 2026-12-29

### Faster

- **Pages** follow [the finger](https://example.com), *always* `now`
  - Folders too

## 2.8.19 - 2026-12-28

- Older
''';

class _Bundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(utf8.encode(_log));
}

class _Updater extends ChangeNotifier implements AppUpdater {
  @override
  AppUpdate? available;

  void found(AppUpdate update) {
    available = update;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(
    () => PackageInfo.setMockInitialValues(
      appName: 'ONT+',
      packageName: 'x.develop',
      version: '2.8.20-plus',
      buildNumber: '1',
      buildSignature: '',
    ),
  );

  Widget app(Widget home, {double scale = 1, ThemeData? theme}) => MaterialApp(
    theme: theme,
    localizationsDelegates: const [
      S.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en')],
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: home,
  );

  test('a changelog gives its versions, and nothing that is not out', () {
    final all = parseChangelog(_log.replaceAll('\n', '\r\n'));
    expect([for (final c in all) c.version], ['2.8.20', '2.8.19']);
    expect(all.first.date, DateTime(2026, 12, 29));
    expect(all.first.lines, [
      (text: 'Faster', bullet: false, heading: true, depth: 0),
      (
        text: '**Pages** follow the finger, *always* now',
        bullet: true,
        heading: false,
        depth: 0,
      ),
      (text: 'Folders too', bullet: true, heading: false, depth: 1),
    ]);
  });

  test('CHANGELOG.md can be read, the newest version first', () {
    final text = File('CHANGELOG.md').readAsStringSync();
    final all = parseChangelog(text);
    expect(all.length, RegExp('^## ', multiLine: true).allMatches(text).length);
    expect(all.length, greaterThan(60));
    for (final (i, change) in all.indexed) {
      expect(change.date, isNotNull, reason: change.version);
      expect(change.lines, isNotEmpty, reason: change.version);
      if (i == 0) continue;
      expect(
        AppUpdate.isNewer(all[i - 1].version, change.version),
        isTrue,
        reason: change.version,
      );
    }
    expect(File('pubspec.yaml').readAsStringSync(), contains('- CHANGELOG.md'));
  });

  testWidgets('shows what is installed, and a newer one on top', (
    tester,
  ) async {
    final updater = _Updater();
    addTearDown(updater.dispose);
    await tester.pumpWidget(
      app(WhatsNewScreen(updater: updater, bundle: _Bundle())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Installed'), findsOneWidget);
    expect(find.text('Dec 29, 2026'), findsOneWidget);
    expect(find.text('2.8.21'), findsNothing);

    updater.found(
      AppUpdate.fromRelease({
        'tag_name': 'v2.8.21-plus.1',
        'body': '## ONT+ 2.8.21: news\n\n- Even faster\n### Checksums\nabc',
        'assets': <Object>[],
      }, 'https://example.com')!,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('2.8.21')).dy,
      lessThan(tester.getTopLeft(find.text('2.8.20')).dy),
    );
    expect(find.text('New'), findsOneWidget);
    expect(
      find.textContaining('Even faster', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('abc', findRichText: true), findsNothing);
  });

  testWidgets('the installed one is framed in the accent colour', (
    tester,
  ) async {
    Finder frames(Color color) => find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.position == DecorationPosition.foreground &&
          (w.decoration as BoxDecoration).border?.top.color == color,
    );
    for (final (palette, accent) in [
      (AppPalette.light, const Color(0xFF7C3AED)),
      (AppPalette.dark, const Color(0xFFE11D48)),
    ]) {
      await tester.pumpWidget(
        app(
          WhatsNewScreen(bundle: _Bundle()),
          theme: ThemeData(
            colorScheme: palette.withAccent(accent).colorScheme,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(frames(accent), findsOneWidget);
      expect(
        find.descendant(of: frames(accent), matching: find.text('2.8.20')),
        findsOneWidget,
      );
      final badge = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: find.text('Installed'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect((badge.decoration as BoxDecoration).color, accent);
    }
  });

  testWidgets('fits a small phone with large writing', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(WhatsNewScreen(bundle: _Bundle()), scale: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('2.8.20'), findsOneWidget);
  });
}
