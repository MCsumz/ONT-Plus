import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/app_log.dart';
import 'package:opennutritracker/features/settings/presentation/log/log_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Without the disk, which widget tests can't wait for.
class _Log extends AppLog {
  String text;
  _Log(this.text);
  @override
  Future<String> read() async => text;
  @override
  Future<void> clear() async => text = '';
}

void main() {
  testWidgets('shows the newest first, copies with the phone, and clears', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'ONT+',
      packageName: 'x',
      version: '2.8.20-plus',
      buildNumber: '116',
      buildSignature: '',
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final log = _Log(
      '2026-12-29 18:00:00 INFO App: first\n'
      '2026-12-29 18:01:00 CRASH App: second\n    #0 main\n',
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: LogScreen(log: log),
      ),
    );
    await tester.pumpAndSettle();
    final second = find.text(
      '2026-12-29 18:01:00 CRASH App: second\n    #0 main',
    );
    final first = find.text('2026-12-29 18:00:00 INFO App: first');
    expect(
      tester.getTopLeft(second).dy,
      lessThan(tester.getTopLeft(first).dy),
    );

    await tester.tap(find.byTooltip('Copy log'));
    await tester.pumpAndSettle();
    expect(copied, startsWith('ONT+ 2.8.20-plus (116)\n'));
    expect(copied, endsWith(log.text));
    expect(find.text('Log copied'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear log'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing logged yet'), findsOneWidget);
  });
}
