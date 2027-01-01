import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/usecase/create_profile_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/pull_sheet.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_name.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_avatar.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_name_dialog.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/on_server_profiles.dart';
import 'package:opennutritracker/features/sync/presentation/server_profiles_screen.dart';
import 'package:opennutritracker/features/sync/presentation/take_server_profile_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Bottom sheet that lists every profile, switches to the tapped one, and
/// offers shortcuts to add a profile or open the management screen.
Future<void> showProfileSwitcherSheet(BuildContext pageContext) async {
  await showPullSheet<void>(
    pageContext,
    tall: false,
    builder: (sheetContext) {
      final getProfiles = locator<GetProfilesUsecase>();
      final profiles = getProfiles.getProfiles();
      final activeId = getProfiles.activeProfileId;
      final s = S.of(sheetContext);

      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                s.switchProfileLabel,
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final profile in profiles)
                    Semantics(
                      identifier: 'profile-switcher-item',
                      child: ListTile(
                        leading: ProfileAvatar(profile: profile),
                        title: Text(profileDisplayName(sheetContext, profile)),
                        trailing: profile.id == activeId
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          if (profile.id != activeId) {
                            locator<ProfileSwitchCoordinator>()
                                .switchTo(pageContext, profile);
                          }
                        },
                      ),
                    ),
                  // A tap brings the profile here and switches to it; from then
                  // on it is one of those above.
                  OnServerProfiles(
                    trailing: (_, _) =>
                        const Icon(Icons.cloud_download_outlined),
                    onTap: (homeSync, profile) {
                      Navigator.of(sheetContext).pop();
                      _takeFromServer(pageContext, homeSync, profile);
                    },
                  ),
                ],
              ),
            ),
            const Divider(),
            Semantics(
              identifier: 'profile-switcher-add',
              child: ListTile(
                leading: const Icon(Icons.add),
                title: Text(s.addProfileLabel),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  showAddProfileDialog(pageContext);
                },
              ),
            ),
            Semantics(
              identifier: 'profile-switcher-manage',
              child: ListTile(
                leading: const Icon(Icons.manage_accounts_outlined),
                title: Text(s.manageProfilesLabel),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(pageContext)
                      .pushNamed(NavigationOptions.manageProfilesRoute);
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Adds a profile and switches to it. With a home server set up, one of its
/// profiles can be taken over. A new one asks for a name and goes on to
/// onboarding, so its body stats are collected; it syncs with a profile of
/// its own on the server. A picture can be added afterwards from the
/// management screen.
Future<void> showAddProfileDialog(BuildContext pageContext) async {
  final homeSync = locator.isRegistered<HomeSync>()
      ? locator<HomeSync>()
      : null;
  await homeSync?.load();
  if (!pageContext.mounted) return;
  final synced = homeSync != null && homeSync.isConfigured;
  if (synced) {
    final s = S.of(pageContext);
    final choice = await Navigator.of(pageContext).push<ServerProfileChoice>(
      MaterialPageRoute(
        builder: (_) => ServerProfilesScreen(
          title: s.serverProfileAddTitle,
          intro: s.serverProfileAddIntro,
          newTitle: s.serverProfileNew,
          newSubtitle: s.serverProfileNewSubtitle,
          newWorksOffline: true,
          forAnother: true,
        ),
      ),
    );
    if (choice == null || !pageContext.mounted) return;
    if (choice.existing case final existing?) {
      await _takeFromServer(pageContext, homeSync, existing);
      return;
    }
  }

  final name = await showProfileNameDialog(pageContext);
  if (name == null) return;
  final profile = await locator<CreateProfileUsecase>()
      .createProfile(name: name);
  if (synced) await homeSync.linkToNew(profile.id);
  if (!pageContext.mounted) return;
  await locator<ProfileSwitchCoordinator>().switchTo(pageContext, profile);
}

Future<void> _takeFromServer(
  BuildContext pageContext,
  HomeSync homeSync,
  HomeServerProfile existing,
) async {
  final previous = locator<GetProfilesUsecase>().activeProfileId;
  final label = serverProfileName(pageContext, existing);
  final navigator = Navigator.of(pageContext);
  final profile = await locator<CreateProfileUsecase>()
      .createProfile(name: existing.name);
  await homeSync.linkTo(existing.id, profile.id);
  await navigator.pushAndRemoveUntil(
    MaterialPageRoute<void>(
      builder: (_) => TakeServerProfileScreen(
        name: label,
        profile: profile,
        previousProfileId: previous,
      ),
    ),
    (_) => false,
  );
}
