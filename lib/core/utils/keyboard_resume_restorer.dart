import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Brings the keyboard back when the app returns to the foreground with a
/// text field still active.
///
/// On Android, leaving the app closes the keyboard's connection, and on
/// return the field looks selected but the keyboard stays down until it is
/// tapped again — mid-entry in Quick add, say, after checking a label in
/// another app. This remembers the field that had focus when the app left
/// and, once it is back, focuses it again and shows the keyboard.
class KeyboardResumeRestorer with WidgetsBindingObserver {
  KeyboardResumeRestorer._();

  static KeyboardResumeRestorer? _installed;

  /// Installs the app-wide observer once.
  static void install() {
    if (_installed != null) return;
    _installed = KeyboardResumeRestorer._();
    WidgetsBinding.instance.addObserver(_installed!);
  }

  FocusNode? _textFocus;

  static bool _isTextField(FocusNode? node) =>
      node?.context?.findAncestorStateOfType<EditableTextState>() != null;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        // The first of these steps still has the field focused; later ones
        // may not, so the first one's answer is kept.
        final focus = FocusManager.instance.primaryFocus;
        if (_textFocus == null && _isTextField(focus)) _textFocus = focus;
      case AppLifecycleState.resumed:
        final node = _textFocus;
        _textFocus = null;
        if (node == null) return;
        WidgetsBinding.instance.addPostFrameCallback((_) => _restore(node));
      case AppLifecycleState.detached:
        _textFocus = null;
    }
  }

  void _restore(FocusNode node) {
    // A field closed meanwhile (its sheet popped) has nothing to come back to.
    final context = node.context;
    if (context == null || !context.mounted || !node.canRequestFocus) return;
    try {
      node.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    } catch (_) {
      // Best effort: the user can still tap the field.
    }
  }
}
