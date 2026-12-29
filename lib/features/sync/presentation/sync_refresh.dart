import 'package:flutter/widgets.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/theme_mode_provider.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:provider/provider.dart';

/// After a sync changed this phone: every tab reloads from the merged data,
/// and a synced theme, accent colour or energy unit shows at once rather
/// than after a restart.
Future<void> refreshAfterSync(BuildContext context) async {
  ProfileSwitchCoordinator.reloadTabBlocs();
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
