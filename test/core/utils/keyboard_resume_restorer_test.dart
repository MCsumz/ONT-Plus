import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/keyboard_resume_restorer.dart';

void main() {
  setUpAll(KeyboardResumeRestorer.install);

  Future<void> leaveAndReturn(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    // Leaving the app drops focus and the keyboard, as Android does.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    tester.testTextInput.log.clear();
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a field active when the app left gets focus and the keyboard '
      'back', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TextField(focusNode: focus)),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    await leaveAndReturn(tester);

    expect(focus.hasFocus, isTrue);
    expect(
      tester.testTextInput.log.map((call) => call.method),
      contains('TextInput.show'),
    );
  });

  testWidgets('no field active: nothing is opened on return', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TextField())),
    );
    await leaveAndReturn(tester);
    expect(
      tester.testTextInput.log.map((MethodCall call) => call.method),
      isNot(contains('TextInput.show')),
    );
  });
}
