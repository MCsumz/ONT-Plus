import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/domain/usecase/create_profile_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_profile_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_name.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/generated/l10n.dart';

final _log = Logger('DeletedOnServer');
bool _removing = false;

/// Takes the profile in use off this phone if its last sync found that it
/// was deleted from the home server, and goes on to another one, or to the
/// first-time setup when there is none. The server has a backup of it by
/// then, with what this phone had not sent yet (see
/// [HomeSyncOutcome.deletedOnServer]).
Future<void> leaveProfileDeletedOnServer(BuildContext context) async {
  if (_removing || !context.mounted) return;
  // The status of the profile in use, so never of one just switched from.
  if (locator<HomeSync>().status.outcome !=
      HomeSyncOutcome.deletedOnServer.name) {
    return;
  }
  final profiles = locator<GetProfilesUsecase>();
  final gone = profiles.getActiveProfile();
  if (gone == null) return;
  _removing = true;
  final said = S.of(context).profileDeletedOnServer(
    profileDisplayName(context, gone),
  );
  final messenger = ScaffoldMessenger.of(context);
  try {
    if (profiles.getProfiles().length == 1) {
      // One has to be there: an empty one, which is then set up.
      await locator<CreateProfileUsecase>().createProfile(name: '');
    }
    await locator<DeleteProfileUsecase>().deleteProfile(gone);
    final next = profiles.getActiveProfile();
    if (next == null || !context.mounted) return;
    await locator<ProfileSwitchCoordinator>().switchTo(context, next);
    messenger.showSnackBar(
      SnackBar(content: Text(said), duration: const Duration(seconds: 8)),
    );
  } catch (e, st) {
    // It stays, without syncing, and the next sync comes here again.
    _log.warning('Could not remove a profile deleted on the server', e, st);
  } finally {
    _removing = false;
  }
}
