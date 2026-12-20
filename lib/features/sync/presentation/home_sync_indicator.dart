import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// One small line at the top of the main pages: syncing, up to date as of
/// when, or not synced since when. It is the first item of each page's
/// list, so it scrolls away with it. Tapping it opens the sync settings.
/// Takes no space while home sync is not set up.
class HomeSyncIndicator extends StatelessWidget {
  const HomeSyncIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    if (!locator.isRegistered<HomeSync>()) return const SizedBox.shrink();
    final sync = locator<HomeSync>();
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        if (!sync.isConfigured) return const SizedBox.shrink();
        final s = S.of(context);
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final outcome = sync.status.outcome;
        final confirmed = sync.confirmedAt;
        final ok = homeSyncOutcomeIsOk(outcome);
        final text = sync.running
            ? s.homeSyncSyncingLabel
            : confirmed == null
            ? (outcome == null ? s.homeSyncNever : outcomeText(s, outcome))
            : ok
            ? s.homeSyncIndicatorUpToDate(formatSyncTime(context, confirmed))
            : s.homeSyncIndicatorNotSynced(formatSyncTime(context, confirmed));
        return Semantics(
          identifier: 'home-sync-indicator',
          button: true,
          child: InkWell(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const HomeSyncScreen()),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Dimens.spacing16,
                vertical: 4,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (sync.running)
                    const SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    )
                  else
                    Icon(
                      ok ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                      size: 14,
                      color: ok ? colors.primary : colors.onSurfaceVariant,
                    ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
