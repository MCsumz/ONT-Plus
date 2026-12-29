import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/settings_rows.dart';
import 'package:opennutritracker/features/updates/domain/app_updater.dart';
import 'package:opennutritracker/features/updates/presentation/app_update_sheet.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// The Settings row that says whether ONT+ is up to date. On an iPhone, where
/// updates are installed by hand, it opens the newest release on GitHub.
class AppUpdateTile extends StatefulWidget {
  final AppPalette palette;
  final AppUpdater updater;

  const AppUpdateTile({
    super.key,
    required this.palette,
    required this.updater,
  });

  @override
  State<AppUpdateTile> createState() => _AppUpdateTileState();
}

class _AppUpdateTileState extends State<AppUpdateTile> {
  @override
  void initState() {
    super.initState();
    widget.updater.load();
  }

  String? _subtitle(BuildContext context) {
    final s = S.of(context);
    final updater = widget.updater;
    final version = updater.currentVersion;
    if (updater.progress case final progress?) {
      return s.appUpdateDownloading((progress * 100).floor());
    }
    if (updater.available case final update?) {
      return s.appUpdateAvailable(update.version);
    }
    if (version == null) return null;
    return updater.lastCheck == null
        ? s.appUpdateYouHave(version)
        : s.appUpdateUpToDate(version);
  }

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      return SettingsTile(
        identifier: 'settings-app-update',
        palette: widget.palette,
        icon: Icons.system_update_rounded,
        title: S.of(context).appUpdateLabel,
        subtitle: S.of(context).appUpdateIosHint,
        onTap: AppUpdateSheet.openReleases,
      );
    }
    return ListenableBuilder(
      listenable: widget.updater,
      builder: (context, _) => SettingsTile(
        identifier: 'settings-app-update',
        palette: widget.palette,
        icon: Icons.system_update_rounded,
        title: S.of(context).appUpdateLabel,
        subtitle: _subtitle(context),
        badge: widget.updater.available == null
            ? null
            : S.of(context).appUpdateNewBadge,
        onTap: () {
          AppUpdateSheet.show(context, widget.updater);
          // Opened by hand, it should know the newest one.
          if (widget.updater.progress == null) widget.updater.check();
        },
      ),
    );
  }
}
