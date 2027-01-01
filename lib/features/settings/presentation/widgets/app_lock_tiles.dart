import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/pin_pad.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/app_lock.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/settings_rows.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Turns the app lock on and off, changes the PIN and allows a finger or face.
class AppLockTiles extends StatefulWidget {
  const AppLockTiles({super.key, required this.palette, required this.lock});

  final AppPalette palette;
  final AppLock lock;

  @override
  State<AppLockTiles> createState() => _AppLockTilesState();
}

class _AppLockTilesState extends State<AppLockTiles> {
  /// Only asked for once there is a lock.
  Future<BiometricKind?>? _kind;

  AppLock get _lock => widget.lock;

  Future<String?> _pin({required bool create}) =>
      PinPage.open(context, _lock, create: create);

  Future<void> _toggle(bool on) async {
    if (!on) {
      if (await _pin(create: false) != null) await _lock.disable();
      return;
    }
    final pin = await _pin(create: true);
    if (pin == null) return;
    await _lock.setPin(pin);
    // Finger or face come along. Who declines is left with the PIN.
    if (await _lock.availableBiometric() == null || !mounted) return;
    await _lock.setBiometric(true, S.of(context));
  }

  Future<void> _change() async {
    if (await _pin(create: false) == null || !mounted) return;
    final pin = await _pin(create: true);
    if (pin == null) return;
    await _lock.setPin(pin);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(S.of(context).appLockChanged)));
  }

  Widget _switch({
    required String identifier,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      identifier: identifier,
      child: SwitchListTile(
        secondary: SettingsIconChip(
          palette: widget.palette,
          icon: icon,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(
          title,
          style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          subtitle,
          style: text.bodyMedium?.copyWith(color: widget.palette.textMuted),
        ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _lock,
    builder: (context, _) {
      final s = S.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _switch(
            identifier: 'settings-app-lock',
            icon: Icons.lock_rounded,
            title: s.appLockTitle,
            subtitle: s.appLockSubtitle,
            value: _lock.enabled,
            onChanged: _toggle,
          ),
          if (_lock.enabled) ...[
            SettingsTile(
              identifier: 'settings-app-lock-pin',
              palette: widget.palette,
              icon: Icons.pin_rounded,
              title: s.appLockChange,
              subtitle: s.appLockLengths,
              onTap: _change,
            ),
            FutureBuilder(
              future: _kind ??= _lock.availableBiometric(),
              builder: (context, kind) => switch (kind.data) {
                null => const SizedBox.shrink(),
                final kind => _switch(
                  identifier: 'settings-app-lock-biometric',
                  icon: kind == BiometricKind.faceId
                      ? Icons.face_rounded
                      : Icons.fingerprint_rounded,
                  title: switch (kind) {
                    BiometricKind.fingerprint => s.appLockWithFingerprint,
                    BiometricKind.faceId => s.appLockWithFaceId,
                    BiometricKind.touchId => s.appLockWithTouchId,
                  },
                  subtitle: s.appLockBiometricSubtitle,
                  value: _lock.biometric,
                  onChanged: (on) => _lock.setBiometric(on, s),
                ),
              },
            ),
          ],
        ],
      );
    },
  );
}
