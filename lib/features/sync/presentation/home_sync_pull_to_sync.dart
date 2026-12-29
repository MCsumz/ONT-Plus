import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/pull_to_refresh.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/presentation/deleted_on_server.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_screen.dart';
import 'package:opennutritracker/features/sync/presentation/sync_refresh.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Pulling the page in [child] down from its top syncs with the home
/// server and says how it went, as Sync now does. Pushing back up before
/// letting go takes it back; pushing up while it syncs puts the spinner
/// away and lets the sync finish quietly, never cutting it off halfway.
/// Does nothing while home sync is not set up.
class HomeSyncPullToSync extends StatefulWidget {
  final Widget child;

  const HomeSyncPullToSync({super.key, required this.child});

  @override
  State<HomeSyncPullToSync> createState() => _HomeSyncPullToSyncState();
}

class _HomeSyncPullToSyncState extends State<HomeSyncPullToSync> {
  HomeSync? get _sync =>
      locator.isRegistered<HomeSync>() ? locator<HomeSync>() : null;

  Future<void> _onPulled(PullToRefreshRun run) async {
    final result = await _sync?.syncNow();
    if (result == null || !mounted) return;
    if (result.outcome == HomeSyncOutcome.deletedOnServer) {
      await leaveProfileDeletedOnServer(context);
      return;
    }
    await refreshAfterSync(context, changed: result.changedLocally);
    if (!mounted || run.dismissed) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(outcomeText(S.of(context), result.outcome.name)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    // Always in place, so setting home sync up does not rebuild the pages.
    return PullToRefresh(
      onRefresh: _onPulled,
      isEnabled: () => _sync?.isConfigured ?? false,
      child: widget.child,
    );
  }
}
