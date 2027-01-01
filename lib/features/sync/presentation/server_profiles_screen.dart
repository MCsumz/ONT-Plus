import 'dart:async';

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// What was chosen: a profile the server holds, or, with [existing] null, a
/// new one. [canAdd] says whether the server can keep that one apart.
class ServerProfileChoice {
  final HomeServerProfile? existing;
  final bool canAdd;

  const ServerProfileChoice.existing(HomeServerProfile this.existing)
    : canAdd = true;
  const ServerProfileChoice.newProfile({required this.canAdd})
    : existing = null;
}

String serverProfileName(BuildContext context, HomeServerProfile profile) =>
    profile.name.trim().isEmpty
    ? S.of(context).serverProfileUnnamed
    : profile.name.trim();

/// The profiles on the home server, to choose one from, and a new one. Left
/// out are those another profile on this phone already syncs with. Pops
/// with a [ServerProfileChoice], or null when left.
class ServerProfilesScreen extends StatefulWidget {
  final String title;
  final String intro;
  final String newTitle;
  final String newSubtitle;

  /// A new profile can be started without the server: it goes there once
  /// it can be reached.
  final bool newWorksOffline;

  /// For another profile on this phone, so without the one of the profile
  /// in use.
  final bool forAnother;

  const ServerProfilesScreen({
    super.key,
    required this.title,
    required this.intro,
    required this.newTitle,
    required this.newSubtitle,
    this.newWorksOffline = false,
    this.forAnother = false,
  });

  @override
  State<ServerProfilesScreen> createState() => _ServerProfilesScreenState();
}

class _ServerProfilesScreenState extends State<ServerProfilesScreen> {
  final _sync = locator<HomeSync>();
  HomeServerProfiles? _found;
  HomeSyncError? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _found = null;
      _error = null;
    });
    HomeServerProfiles? found;
    HomeSyncError? error;
    try {
      found = await _sync.serverProfiles();
    } on HomeSyncClientException catch (e) {
      error = e.error;
    }
    if (!mounted) return;
    setState(() {
      _found = found;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final found = _found;
    final error = _error;
    final shown = [
      for (final profile in found?.profiles ?? const <HomeServerProfile>[])
        if (!_sync.usedByAnother(profile.id) &&
            !(widget.forAnother && profile.id == _sync.serverProfileId))
          profile,
    ];
    final tooOld =
        found != null && !found.canAdd && found.profiles.isNotEmpty;
    final canStartNew = found != null ? !tooOld : widget.newWorksOffline;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.all(Dimens.spacing16),
        children: [
          Text(widget.intro, style: theme.textTheme.bodyMedium),
          const SizedBox(height: Dimens.spacing24),
          Text(
            s.serverProfileOnServerLabel,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: Dimens.spacing8),
          if (error != null) ...[
            Text(
              switch (error) {
                HomeSyncError.wrongPassphrase =>
                  s.homeSyncOutcomeWrongPassphrase,
                HomeSyncError.refused => s.homeSyncOutcomeRefused,
                _ => s.serverProfileUnreachable,
              },
              key: const ValueKey('server-profiles-error'),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(s.serverProfileRetry),
              ),
            ),
          ] else if (found == null)
            const Padding(
              padding: EdgeInsets.all(Dimens.spacing24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (shown.isEmpty)
            Text(s.serverProfileNoOthers)
          else
            for (final profile in shown)
              Card(
                margin: const EdgeInsets.only(bottom: Dimens.spacing8),
                child: ListTile(
                  key: ValueKey('server-profile-${profile.id}'),
                  leading: ServerProfileFace(profile),
                  title: Text(serverProfileName(context, profile)),
                  subtitle: switch (profile.state.updatedAt) {
                    final at? => Text(
                      s.serverProfileLastSync(
                        formatSyncTime(context, at.toLocal()),
                        profile.state.updatedBy ?? '—',
                      ),
                    ),
                    null => null,
                  },
                  onTap: () => Navigator.of(
                    context,
                  ).pop(ServerProfileChoice.existing(profile)),
                ),
              ),
          const SizedBox(height: Dimens.spacing16),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              key: const ValueKey('server-profile-new'),
              enabled: canStartNew,
              leading: const CircleAvatar(child: Icon(Icons.add_rounded)),
              title: Text(widget.newTitle),
              subtitle: Text(
                tooOld ? s.serverProfileNewTooOld : widget.newSubtitle,
              ),
              onTap: () => Navigator.of(context).pop(
                ServerProfileChoice.newProfile(canAdd: found?.canAdd ?? true),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The profile's picture, or the first letter of its name.
class ServerProfileFace extends StatelessWidget {
  final HomeServerProfile profile;

  const ServerProfileFace(this.profile, {super.key});

  @override
  Widget build(BuildContext context) {
    final trimmed = profile.name.trim();
    final letter = trimmed.isEmpty
        ? const Icon(Icons.person_outline)
        : Text(trimmed.characters.first.toUpperCase());
    final picture = profile.picture;
    return CircleAvatar(
      child: picture == null
          ? letter
          : ClipOval(
              child: Image.memory(
                picture,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => letter,
              ),
            ),
    );
  }
}
