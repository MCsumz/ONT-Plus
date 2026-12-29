import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/delete_profile_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/screens/profile_editor_screen.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_name.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_avatar.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_switcher_sheet.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/on_server_profiles.dart';
import 'package:opennutritracker/features/sync/presentation/server_profiles_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

class ManageProfilesScreen extends StatefulWidget {
  const ManageProfilesScreen({super.key});

  @override
  State<ManageProfilesScreen> createState() => _ManageProfilesScreenState();
}

class _ManageProfilesScreenState extends State<ManageProfilesScreen> {
  late List<ProfileEntity> _profiles;
  late String _activeId;
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _loads++;
    final getProfiles = locator<GetProfilesUsecase>();
    _profiles = getProfiles.getProfiles();
    _activeId = getProfiles.activeProfileId;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.manageProfilesLabel)),
      floatingActionButton: Semantics(
        identifier: 'manage-profiles-add',
        child: FloatingActionButton.extended(
          onPressed: () async {
            await showAddProfileDialog(context);
            if (mounted) setState(_reload);
          },
          icon: const Icon(Icons.add),
          label: Text(s.addProfileLabel),
        ),
      ),
      body: ListView(
        children: [
          for (final profile in _profiles)
            ListTile(
              leading: ProfileAvatar(profile: profile),
              title: Text(profileDisplayName(context, profile)),
              subtitle: profile.id == _activeId
                  ? Text(s.profileActiveLabel)
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    identifier: 'manage-profiles-edit',
                    child: IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _onEdit(profile),
                    ),
                  ),
                  if (_profiles.length > 1)
                    Semantics(
                      identifier: 'manage-profiles-delete',
                      child: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _onDelete(profile),
                      ),
                    ),
                ],
              ),
            ),
          OnServerProfiles(
            // Asks again once one was deleted, here or there.
            key: ValueKey(_loads),
            trailing: (homeSync, profile) =>
                HomeSync.canDeleteFromServer(profile.id)
                ? Semantics(
                    identifier: 'manage-profiles-delete-on-server',
                    child: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _onDeleteFromServer(homeSync, profile),
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Future<void> _onEdit(ProfileEntity profile) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProfileEditorScreen(profile: profile),
      ),
    );
    if (saved == true && mounted) setState(_reload);
  }

  Future<void> _onDelete(ProfileEntity profile) async {
    final homeSync = await _homeSync();
    final serverId = homeSync?.serverProfileOf(profile.id);
    if (!mounted) return;
    final choice = await showDialog<({bool onServer})>(
      context: context,
      builder: (_) => _DeleteProfileDialog(
        offersServer: HomeSync.canDeleteFromServer(serverId),
      ),
    );
    if (choice == null || !mounted) return;
    // Before anything is gone: who stops here keeps the profile everywhere.
    if (choice.onServer &&
        !await _confirmOnServer(
          profileDisplayName(context, profile),
          S.of(context).deleteProfileEverywhereContent,
        )) {
      return;
    }
    if (!mounted) return;

    // Deleting the active profile switches to another first, which routes
    // away from this screen — so let the coordinator take over and stop.
    final wasActive = profile.id == _activeId;
    final messenger = ScaffoldMessenger.of(context);
    final s = S.of(context);
    await locator<DeleteProfileUsecase>().deleteProfile(profile);
    // Only now: while the profile is here, it would sync there again.
    if (choice.onServer) {
      await _deleteFromServer(homeSync!, serverId!, messenger, s);
    }
    if (!mounted) return;
    if (wasActive) {
      final fallback = locator<GetProfilesUsecase>().getActiveProfile();
      if (fallback != null) {
        await locator<ProfileSwitchCoordinator>().switchTo(context, fallback);
        return;
      }
    }
    setState(_reload);
  }

  Future<void> _onDeleteFromServer(
    HomeSync homeSync,
    HomeServerProfile profile,
  ) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (!await _confirmOnServer(
      serverProfileName(context, profile),
      s.deleteFromServerContent,
    )) {
      return;
    }
    await _deleteFromServer(homeSync, profile.id, messenger, s);
    if (mounted) setState(_reload);
  }

  /// The server's copy is everybody's, so one tap too many must not be
  /// enough.
  Future<bool> _confirmOnServer(String name, String content) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => _TypeToDeleteDialog(name: name, content: content),
      ) ??
      false;

  Future<void> _deleteFromServer(
    HomeSync homeSync,
    String serverId,
    ScaffoldMessengerState messenger,
    S s,
  ) async {
    var said = s.deleteFromServerDone;
    try {
      await homeSync.deleteFromServer(serverId);
    } on HomeSyncClientException catch (e) {
      said = e.error == HomeSyncError.serverTooOld
          ? s.deleteFromServerTooOld
          : s.deleteFromServerFailed;
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  /// Null without a home server.
  Future<HomeSync?> _homeSync() async {
    if (!locator.isRegistered<HomeSync>()) return null;
    final homeSync = locator<HomeSync>();
    await homeSync.load();
    return homeSync.isConfigured ? homeSync : null;
  }
}

/// Asks before a profile goes, and whether its diary on the home server
/// goes too. Pops with null when it stays.
class _DeleteProfileDialog extends StatefulWidget {
  final bool offersServer;

  const _DeleteProfileDialog({required this.offersServer});

  @override
  State<_DeleteProfileDialog> createState() => _DeleteProfileDialogState();
}

class _DeleteProfileDialogState extends State<_DeleteProfileDialog> {
  bool _onServer = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      title: Text(s.deleteProfileConfirmTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(s.deleteProfileConfirmContent),
          if (widget.offersServer) ...[
            const SizedBox(height: Dimens.spacing12),
            CheckboxListTile(
              key: const ValueKey('delete-profile-on-server'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(s.deleteProfileOnServerLabel),
              value: _onServer,
              onChanged: (on) => setState(() => _onServer = on ?? false),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.dialogCancelLabel),
        ),
        TextButton(
          key: const ValueKey('delete-profile-confirm'),
          onPressed: () => Navigator.of(context).pop((onServer: _onServer)),
          child: Text(s.dialogDeleteLabel),
        ),
      ],
    );
  }
}

/// Deletes only once the word it shows has been typed. Pops with true then.
class _TypeToDeleteDialog extends StatefulWidget {
  final String name;
  final String content;

  const _TypeToDeleteDialog({required this.name, required this.content});

  @override
  State<_TypeToDeleteDialog> createState() => _TypeToDeleteDialogState();
}

class _TypeToDeleteDialogState extends State<_TypeToDeleteDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final word = s.deleteFromServerWord;
    return AlertDialog(
      title: Text(s.deleteFromServerTitle(widget.name)),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.content),
          const SizedBox(height: Dimens.spacing16),
          TextField(
            key: const ValueKey('delete-from-server-word'),
            controller: _typed,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: s.deleteFromServerType(word),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(s.dialogCancelLabel),
        ),
        ValueListenableBuilder(
          valueListenable: _typed,
          builder: (context, typed, _) => TextButton(
            key: const ValueKey('delete-from-server-confirm'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: typed.text.trim().toUpperCase() == word.toUpperCase()
                ? () => Navigator.of(context).pop(true)
                : null,
            child: Text(s.dialogDeleteLabel),
          ),
        ),
      ],
    );
  }
}
