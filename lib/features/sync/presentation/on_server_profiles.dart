import 'dart:async';

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/server_profiles_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Who is on the home server but not on this phone, as rows for a list of
/// profiles. Takes no place without a home server, or while it cannot be
/// reached and was not seen before.
class OnServerProfiles extends StatefulWidget {
  /// Opens a profile; null where the rows are only to look at.
  final void Function(HomeSync homeSync, HomeServerProfile profile)? onTap;

  /// What stands at the end of a row.
  final Widget? Function(HomeSync homeSync, HomeServerProfile profile) trailing;

  const OnServerProfiles({super.key, this.onTap, required this.trailing});

  @override
  State<OnServerProfiles> createState() => _OnServerProfilesState();
}

class _OnServerProfilesState extends State<OnServerProfiles> {
  final _sync = locator.isRegistered<HomeSync>() ? locator<HomeSync>() : null;
  late var _profiles = _sync?.profilesNotHere ?? const <HomeServerProfile>[];

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  Future<void> _ask() async {
    final sync = _sync;
    if (sync == null) return;
    await sync.load();
    if (!sync.isConfigured) return;
    try {
      final found = sync.notHere(await sync.serverProfiles());
      if (mounted) setState(() => _profiles = found);
    } on HomeSyncClientException {
      // Away from home: those seen last stay, and a tap says what is wrong.
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final onTap = widget.onTap;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final profile in _profiles)
            Semantics(
              identifier: 'on-server-profile',
              child: ListTile(
                key: ValueKey('on-server-${profile.id}'),
                leading: ServerProfileFace(profile),
                title: Text(serverProfileName(context, profile)),
                subtitle: Text(s.serverProfileOnServerLabel),
                trailing: widget.trailing(_sync!, profile),
                onTap: onTap == null ? null : () => onTap(_sync, profile),
              ),
            ),
        ],
      ),
    );
  }
}
