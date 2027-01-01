import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/utils/app_lock.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Checks [pin], and returns what is wrong otherwise.
Future<String?> checkPin(
  BuildContext context,
  AppLock lock,
  String pin,
  VoidCallback onRight,
) async {
  final s = S.of(context);
  final material = MaterialLocalizations.of(context);
  final h24 = MediaQuery.alwaysUse24HourFormatOf(context);
  if (await lock.checkPin(pin)) {
    onRight();
    return null;
  }
  final until = lock.waitUntil;
  if (until == null) return s.appLockWrong;
  return s.appLockWait(
    material.formatTimeOfDay(
      // Shown without seconds, so rounded up.
      TimeOfDay.fromDateTime(until.add(const Duration(minutes: 1))),
      alwaysUse24HourFormat: h24,
    ),
  );
}

/// Sets a PIN, or asks for it before a change. Returns the new PIN when
/// setting, an empty text when asking, null if cancelled.
class PinPage extends StatefulWidget {
  const PinPage({super.key, required this.lock, required this.create});

  final AppLock lock;
  final bool create;

  static Future<String?> open(
    BuildContext context,
    AppLock lock, {
    required bool create,
  }) => Navigator.push<String>(
    context,
    MaterialPageRoute(builder: (_) => PinPage(lock: lock, create: create)),
  );

  @override
  State<PinPage> createState() => _PinPageState();
}

class _PinPageState extends State<PinPage> {
  String? _first;

  void _done(String result) {
    if (mounted) Navigator.pop(context, result);
  }

  Future<String?> _create(String pin) async {
    if (_first == null) {
      setState(() => _first = pin);
      return null;
    }
    if (_first == pin) {
      _done(pin);
      return null;
    }
    setState(() => _first = null);
    return S.of(context).appLockMismatch;
  }

  Future<void> _biometric() async {
    if (await widget.lock.askBiometric(S.of(context))) _done('');
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final lock = widget.lock;
    return Scaffold(
      appBar: AppBar(title: Text(s.appLockTitle)),
      body: SafeArea(
        child: widget.create
            ? PinPad(
                title: _first == null ? s.appLockChoose : s.appLockRepeat,
                digits: _first?.length,
                // An empty line keeps the keys from jumping.
                hint: _first == null ? s.appLockLengths : '',
                note: s.appLockForgot,
                onPin: _create,
              )
            : PinPad(
                title: s.appLockEnter,
                digits: lock.digits,
                onPin: (pin) => checkPin(context, lock, pin, () => _done('')),
                onBiometric: lock.biometric ? _biometric : null,
              ),
      ),
    );
  }
}

/// The digits. Also lies above the navigator, so it cannot use tooltips.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.title,
    required this.digits,
    required this.onPin,
    this.hint,
    this.note,
    this.onBiometric,
  });

  final String title;

  /// How many the PIN has: it is checked at the last one. Null for a new one,
  /// which may have any of [AppLock.pinLengths].
  final int? digits;

  /// Below the title.
  final String? hint;

  /// Below the keys.
  final String? note;

  /// Returns what is wrong, or null.
  final Future<String?> Function(String pin) onPin;
  final VoidCallback? onBiometric;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  /// As many dots for each PIN, so they do not tell its length.
  static final _most = AppLock.pinLengths.reduce(math.max);

  var _pin = '';
  String? _error;
  var _errors = 0;
  var _busy = false;

  Future<void> _digit(int n) async {
    if (_busy) return;
    setState(() {
      _pin += '$n';
      _error = null;
    });
    if (_pin.length >= (widget.digits ?? _most)) await _finish();
  }

  /// A new PIN that may end here, or go on.
  bool get _mayEnd =>
      widget.digits == null &&
      AppLock.pinLengths.contains(_pin.length) &&
      _pin.length < _most;

  Future<void> _finish() async {
    if (_busy) return;
    _busy = true;
    String? error;
    try {
      error = await widget.onPin(_pin);
    } finally {
      _busy = false;
      if (mounted) {
        setState(() {
          _pin = '';
          _error = error;
          if (error != null) _errors++;
        });
      }
    }
  }

  void _delete() {
    if (_pin.isEmpty || _busy) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Widget _key(
    Widget child,
    String label,
    VoidCallback? onTap, {
    Color? color,
  }) => Padding(
    padding: const EdgeInsets.all(8),
    child: SizedBox.square(
      dimension: 72,
      child: onTap == null
          ? null
          : Semantics(
              button: true,
              label: label,
              excludeSemantics: true,
              onTap: onTap,
              child: Material(
                color:
                    color ??
                    Theme.of(context).colorScheme.surfaceContainerHighest,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(onTap: onTap, child: Center(child: child)),
              ),
            ),
    ),
  );

  Widget _number(int n) => _key(
    Text('$n', style: Theme.of(context).textTheme.headlineSmall),
    '$n',
    () => _digit(n),
  );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline_rounded, size: 40, color: scheme.primary),
            const SizedBox(height: 12),
            Text(
              widget.title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            if (widget.hint case final hint?) ...[
              const SizedBox(height: 4),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 20),
            Semantics(
              label: '${_pin.length}/$_most',
              child: _Shake(
                count: _errors,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _most; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: 16,
                        height: 16,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _pin.length ? scheme.primary : null,
                          border: Border.all(color: scheme.primary, width: 2),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Text(
                _error ?? '',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.error),
              ),
            ),
            const SizedBox(height: 8),
            for (final row in const [0, 3, 6])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [for (var i = 1; i <= 3; i++) _number(row + i)],
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.digits == null)
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    transitionBuilder: (child, a) => ScaleTransition(
                      scale: a,
                      child: FadeTransition(opacity: a, child: child),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey(_mayEnd),
                      child: _key(
                        Icon(
                          Icons.check_rounded,
                          size: 30,
                          color: scheme.onPrimary,
                        ),
                        s.appLockDone,
                        _mayEnd ? _finish : null,
                        color: scheme.primary,
                      ),
                    ),
                  )
                else
                  _key(
                    Icon(
                      theme.platform == TargetPlatform.iOS
                          ? Icons.face_rounded
                          : Icons.fingerprint_rounded,
                      size: 30,
                    ),
                    s.appLockReason,
                    widget.onBiometric,
                  ),
                _number(0),
                _key(
                  const Icon(Icons.backspace_outlined),
                  s.appLockDelete,
                  _delete,
                ),
              ],
            ),
            if (widget.note case final note?) ...[
              const SizedBox(height: 16),
              Text(
                note,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shakes its child each time [count] goes up.
class _Shake extends StatefulWidget {
  const _Shake({required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  State<_Shake> createState() => _ShakeState();
}

class _ShakeState extends State<_Shake> with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 1,
  );

  @override
  void didUpdateWidget(_Shake old) {
    super.didUpdateWidget(old);
    if (widget.count > old.count && !motionOff(context)) _run.forward(from: 0);
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _run,
    builder: (context, child) {
      final v = _run.value;
      return Transform.translate(
        offset: Offset(math.sin(v * math.pi * 6) * 12 * (1 - v), 0),
        child: child,
      );
    },
    child: widget.child,
  );
}
