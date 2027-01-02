import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/presentation/widgets/lock_gate.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/app_theme.dart';
import 'package:opennutritracker/core/utils/app_lock.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/app_lock_tiles.dart';
import 'package:opennutritracker/generated/l10n.dart';

class _Biometrics implements Biometrics {
  bool right = false;
  int asked = 0;

  @override
  Future<BiometricKind?> available() async => BiometricKind.fingerprint;

  @override
  Future<bool> ask(S texts) async {
    asked++;
    return right;
  }
}

void main() {
  late Directory dir;
  late _Biometrics finger;
  late DateTime now;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ont_lock');
    finger = _Biometrics();
    now = DateTime(2027);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// As after a start of the app.
  Future<AppLock> start() async {
    final lock = AppLock(
      folder: () async => dir,
      biometrics: finger,
      now: () => now,
    );
    await lock.load();
    return lock;
  }

  File file() => File('${dir.path}/ont_lock.json');

  test('takes only the right PIN, and never keeps it as it is', () async {
    final lock = await start();
    expect((lock.enabled, lock.locked), (false, false));
    await lock.setPin('258013');
    expect((lock.enabled, lock.locked, lock.digits), (true, false, 6));
    expect(file().readAsStringSync(), isNot(contains('258013')));
    final again = await start();
    expect(again.locked, isTrue);
    expect(await again.checkPin('258014'), isFalse);
    expect(await again.checkPin('258013'), isTrue);
    await again.disable();
    expect((again.enabled, again.locked), (false, false));
    expect((await start()).locked, isFalse);
  });

  test('waits longer and longer after wrong ones, also restarted', () async {
    var lock = await start();
    await lock.setPin('2580');
    for (var i = 0; i < AppLock.freeAttempts; i++) {
      expect(lock.waitUntil, isNull);
      await lock.checkPin('1111');
    }
    lock = await start();
    expect(lock.waitUntil, now.add(const Duration(seconds: 30)));
    expect(await lock.checkPin('2580'), isFalse, reason: 'has to wait');
    now = now.add(const Duration(seconds: 31));
    await lock.checkPin('1111');
    expect(lock.waitUntil, now.add(const Duration(seconds: 60)));
    // Nobody is locked out for long by a clock that was set back.
    now = now.subtract(const Duration(days: 1));
    expect(lock.waitUntil, isNull);
    expect(await lock.checkPin('2580'), isTrue);
    expect(file().readAsStringSync(), isNot(contains('wrong')));
  });

  test('locks after a longer absence only', () async {
    final lock = await start();
    await lock.setPin('2580');
    void away(Duration time) {
      lock.onLifecycle(AppLifecycleState.hidden);
      now = now.add(time);
      lock.onLifecycle(AppLifecycleState.resumed);
    }

    away(const Duration(seconds: 29));
    expect(lock.locked, isFalse);
    away(const Duration(seconds: 30));
    expect(lock.locked, isTrue);

    // The clock put back meanwhile is no way around it.
    lock.unlock();
    away(const Duration(hours: -1));
    expect(lock.locked, isTrue);
  });

  Widget app(AppLock lock, Widget home) => MaterialApp(
    theme: buildAppTheme(AppPalette.light),
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: const [Locale('en')],
    builder: (context, child) => LockGate(lock: lock, child: child!),
    home: home,
  );

  Future<void> show(WidgetTester t, AppLock lock, [Widget? home]) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(lock, home ?? const Scaffold(body: Text('diary'))));
    await t.pumpAndSettle();
  }

  Widget tiles(AppLock lock) => Scaffold(
    body: AppLockTiles(palette: AppPalette.light, lock: lock),
  );

  Future<void> type(WidgetTester t, String pin) async {
    for (final n in pin.split('')) {
      await t.tap(find.text(n));
      await t.pump();
    }
    await t.pumpAndSettle();
  }

  testWidgets('without a PIN nothing lies over the app', (t) async {
    await show(t, await start());
    expect(find.text('diary'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(find.text('diary'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('covers the app until the PIN is right', (t) async {
    await (await start()).setPin('2580');
    await show(t, await start());
    expect(find.text('diary'), findsNothing);
    await type(t, '1234');
    expect(find.text('Wrong PIN'), findsOneWidget);
    expect(find.text('diary'), findsNothing);
    await type(t, '2580');
    expect(find.text('diary'), findsOneWidget);
    expect(finger.asked, 0);
  });

  testWidgets('opens by finger at once', (t) async {
    final first = await start();
    await first.setPin('2580');
    finger.right = true;
    final texts = await S.delegate.load(const Locale('en'));
    await first.setBiometric(true, texts);
    await show(t, await start());
    expect(find.text('diary'), findsOneWidget);
    expect(finger.asked, 2);
  });

  testWidgets('from outside only the logo is seen', (t) async {
    final lock = await start();
    await lock.setPin('2580');
    await show(t, lock);
    expect(find.text('diary'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(find.text('diary'), findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(find.text('diary'), findsOneWidget);
  });

  testWidgets('what is being typed is still there after a short look away', (
    t,
  ) async {
    final lock = await start();
    await lock.setPin('2580');
    await show(t, lock, const Scaffold(body: TextField(autofocus: true)));
    await t.enterText(find.byType(TextField), 'oats');
    final field = t.state<EditableTextState>(find.byType(EditableText));
    expect(field.widget.focusNode.hasFocus, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(field.widget.focusNode.hasFocus, isTrue);
    expect(find.text('oats'), findsOneWidget);
  });

  testWidgets('turned on, changed and turned off in the settings', (t) async {
    final lock = await start();
    await show(t, lock, tiles(lock));
    expect(find.text('Change PIN'), findsNothing);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(find.text('4 or 6 digits'), findsOneWidget);
    await type(t, '258013');
    expect(find.text('Enter the PIN again'), findsOneWidget);
    await type(t, '258014');
    expect(find.textContaining('were different'), findsOneWidget);
    expect(lock.enabled, isFalse);
    await type(t, '258013');
    await type(t, '258013');
    expect((lock.enabled, lock.digits), (true, 6));

    // A shorter one ends with the tick.
    await t.tap(find.text('Change PIN'));
    await t.pumpAndSettle();
    await type(t, '258013');
    await type(t, '258');
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    await type(t, '0');
    await t.tap(find.byIcon(Icons.check_rounded));
    await t.pumpAndSettle();
    await type(t, '2580');
    expect(lock.digits, 4);
    expect(find.text('The new PIN is set'), findsOneWidget);

    // Not without the PIN.
    await t.tap(find.byType(Switch).first);
    await t.pumpAndSettle();
    await type(t, '1111');
    expect(lock.enabled, isTrue);
    await type(t, '2580');
    expect(lock.enabled, isFalse);
  });

  for (final right in [true, false]) {
    testWidgets('a finger comes with the PIN, known: $right', (t) async {
      finger.right = right;
      final lock = await start();
      await show(t, lock, tiles(lock));
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      await type(t, '258013');
      expect(finger.asked, 0, reason: 'there is no PIN yet');
      await type(t, '258013');
      expect(finger.asked, 1);
      expect((lock.enabled, lock.biometric), (true, right));
      finger.right = true;
      await t.tap(find.text('Unlock with fingerprint'));
      await t.pumpAndSettle();
      expect(lock.biometric, !right);
    });
  }
}
