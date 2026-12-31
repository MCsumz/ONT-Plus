import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/app_const.dart';
import 'package:opennutritracker/features/updates/domain/app_update.dart';
import 'package:opennutritracker/features/updates/domain/app_updater.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

/// The app's version and the newest one, with what is new in it and the ways
/// to get it, to put it off or to skip it. Android only: an iPhone does not
/// let an app replace itself.
class AppUpdateSheet extends StatelessWidget {
  final AppUpdater updater;

  const AppUpdateSheet({super.key, required this.updater});

  /// The newest release's page on GitHub, in the browser.
  static Future<void> openReleases() async {
    await launchUrl(
      Uri.parse(AppConst.releasesUrl),
      mode: LaunchMode.externalApplication,
    );
  }

  static Future<void> show(BuildContext context, AppUpdater updater) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => AppUpdateSheet(updater: updater),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final s = S.of(context);
      final theme = Theme.of(context);
      final update = updater.available;
      final current = updater.currentVersion ?? '';
      final muted = theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      );
      // With large text there is no room for buttons that stay in view.
      final tight = MediaQuery.textScalerOf(context).scale(10) > 13;
      final news = update == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in update.noteLines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Dimens.spacing8),
                    child: Text(line, style: theme.textTheme.bodyMedium),
                  ),
              ],
            );
      final page = Padding(
        padding: const EdgeInsets.fromLTRB(
          Dimens.spacing20,
          0,
          Dimens.spacing20,
          Dimens.spacing20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              update == null
                  ? s.appUpdateLabel
                  : s.appUpdateAvailable(update.version),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: Dimens.spacing4),
            Text(
              update == null && updater.lastCheck != null
                  ? s.appUpdateUpToDate(current)
                  : s.appUpdateYouHave(current),
              style: muted,
            ),
            const SizedBox(height: Dimens.spacing16),
            if (news != null) ...[
              // Only the news scroll, so the buttons are always in view.
              if (tight)
                news
              else
                Flexible(child: SingleChildScrollView(child: news)),
              const SizedBox(height: Dimens.spacing16),
            ],
            if (updater.problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: Dimens.spacing12),
                child: Text(
                  switch (problem) {
                    AppUpdateProblem.offline => s.appUpdateOffline,
                    AppUpdateProblem.damaged => s.appUpdateDamaged,
                    AppUpdateProblem.installer => s.appUpdateNoInstaller,
                  },
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            if (updater.progress case final progress?)
              ..._downloading(context, progress)
            else if (update != null)
              ..._choices(context, update)
            else
              Semantics(
                identifier: 'app-update-check',
                child: FilledButton(
                  onPressed: updater.isChecking ? null : updater.check,
                  child: Text(
                    updater.isChecking
                        ? s.appUpdateChecking
                        : s.appUpdateCheckNow,
                  ),
                ),
              ),
            const SizedBox(height: Dimens.spacing8),
            Semantics(
              identifier: 'app-update-automatic',
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.appUpdateAutomatic),
                subtitle: Text(s.appUpdateAutomaticHint),
                value: updater.automatic,
                onChanged: updater.setAutomatic,
              ),
            ),
          ],
        ),
      );
      return tight ? SingleChildScrollView(child: page) : page;
    },
  );

  List<Widget> _downloading(BuildContext context, double progress) {
    final s = S.of(context);
    return [
      LinearProgressIndicator(
        value: progress,
        minHeight: 8,
        borderRadius: Dimens.borderRadiusS,
      ),
      const SizedBox(height: Dimens.spacing8),
      Text(
        s.appUpdateDownloading((progress * 100).floor()),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: Dimens.spacing4),
      Text(
        s.appUpdateGoesOn,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      Semantics(
        identifier: 'app-update-cancel',
        child: TextButton(
          onPressed: updater.cancelDownload,
          child: Text(s.dialogCancelLabel),
        ),
      ),
    ];
  }

  List<Widget> _choices(BuildContext context, AppUpdate update) {
    final s = S.of(context);
    final apk = update.apk;
    return [
      if (apk != null)
        Semantics(
          identifier: 'app-update-install',
          child: FilledButton(
            onPressed: updater.downloadAndInstall,
            child: Text(
              updater.isReady
                  ? s.appUpdateInstallNow
                  : s.appUpdateInstall((apk.size / 1000000).round()),
            ),
          ),
        )
      else
        FilledButton(
          onPressed: openReleases,
          child: Text(s.appUpdateOpenGitHub),
        ),
      const SizedBox(height: Dimens.spacing4),
      Row(
        children: [
          Expanded(
            child: Semantics(
              identifier: 'app-update-skip',
              child: TextButton(
                onPressed: () {
                  updater.skip();
                  Navigator.of(context).pop();
                },
                child: Text(s.appUpdateSkip),
              ),
            ),
          ),
          Expanded(
            child: Semantics(
              identifier: 'app-update-later',
              child: TextButton(
                onPressed: () {
                  updater.postpone();
                  Navigator.of(context).pop();
                },
                child: Text(s.appUpdateLater),
              ),
            ),
          ),
        ],
      ),
    ];
  }
}
