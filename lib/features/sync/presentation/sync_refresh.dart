import 'package:flutter/widgets.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/theme_mode_provider.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:provider/provider.dart';

/// After a sync: theme, accent colour and energy unit show as they are
/// stored, at once rather than after a restart. If the sync [changed] this
/// phone, every tab also reloads from the merged data.
Future<void> refreshAfterSync(
  BuildContext context, {
  bool changed = true,
}) async {
  if (changed) ProfileSwitchCoordinator.reloadTabBlocs();
  await applySavedLook(context);
}

/// Theme, accent colour and energy unit as they are stored now, after a sync
/// or a profile switch changed them.
Future<void> applySavedLook(BuildContext context) async {
  if (!locator.isRegistered<GetConfigUsecase>()) return;
  final config = await locator<GetConfigUsecase>().getConfig();
  if (!context.mounted) return;
  try {
    context.read<ThemeModeProvider>()
      ..updateTheme(config.appTheme)
      ..updateUseMaterialYou(config.useMaterialYou)
      ..updateAccentColor(config.accentColor);
  } on ProviderNotFoundException {
    // Not under the app's providers (a test).
  }
  try {
    context.read<EnergyUnitProvider>().updateUsesKilojoules(
      config.usesKilojoules,
    );
  } on ProviderNotFoundException {
    // As above.
  }
}
