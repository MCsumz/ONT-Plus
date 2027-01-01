import 'dart:async';

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/dynamic_ont_logo.dart';
import 'package:opennutritracker/core/presentation/widgets/pin_pad.dart';
import 'package:opennutritracker/core/utils/app_lock.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Lies over the whole app and covers it while it is locked. It belongs into
/// the `builder` of the `MaterialApp`.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.lock, required this.child});

  final AppLock lock;
  final Widget child;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _biometric());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.lock.onLifecycle(state)) unawaited(_biometric());
  }

  Future<void> _biometric() async {
    final lock = widget.lock;
    if (!mounted || !lock.locked || !lock.biometric) return;
    if (await lock.askBiometric(S.of(context))) lock.unlock();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.lock,
    builder: (context, _) {
      final lock = widget.lock;
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            // Not for the moment a notification is looked at, or the keyboard
            // would be gone afterwards.
            excluding: lock.locked,
            // Everything stands still while it is not seen.
            child: TickerMode(
              enabled: !lock.covered,
              child: Offstage(offstage: lock.covered, child: widget.child),
            ),
          ),
          if (lock.locked)
            Scaffold(
              body: SafeArea(
                child: PinPad(
                  title: S.of(context).appLockEnter,
                  digits: lock.digits,
                  onPin: (pin) => checkPin(context, lock, pin, lock.unlock),
                  onBiometric: lock.biometric ? _biometric : null,
                ),
              ),
            ),
          // Always built, so that its picture is ready at once.
          if (lock.enabled)
            Offstage(offstage: !lock.away, child: const _Cover()),
        ],
      );
    },
  );
}

/// What is seen of the app from outside.
class _Cover extends StatelessWidget {
  const _Cover();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: const Center(
      child: SizedBox.square(dimension: 120, child: DynamicOntLogo()),
    ),
  );
}
