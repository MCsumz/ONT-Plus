import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/delete_profile_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/switch_profile_usecase.dart';
import 'package:opennutritracker/core/presentation/main_screen.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_screen.dart';
import 'package:opennutritracker/features/sync/presentation/sync_refresh.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Brings a profile from the home server to this phone: into [profile],
/// just made for it and already linked, or on a new phone into the empty
/// one it starts with. Opened in place of every other screen, since what
/// they show belongs to the profile before.
class TakeServerProfileScreen extends StatefulWidget {
  final String name;

  /// Null on a new phone.
  final ProfileEntity? profile;

  /// Where to go back to if it does not work; null on a new phone.
  final String? previousProfileId;
  final SyncOnboarding? onboarding;

  const TakeServerProfileScreen({
    super.key,
    required this.name,
    this.profile,
    this.previousProfileId,
    this.onboarding,
  });

  @override
  State<TakeServerProfileScreen> createState() =>
      _TakeServerProfileScreenState();
}

class _TakeServerProfileScreenState extends State<TakeServerProfileScreen> {
  static final _log = Logger('TakeServerProfileScreen');

  HomeSyncOutcome? _failed;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_take());
  }

  Future<void> _take() async {
    if (_failed != null) setState(() => _failed = null);
    var outcome = HomeSyncOutcome.failed;
    var here = false;
    try {
      final profile = widget.profile;
      if (profile != null) {
        await locator<SwitchProfileUsecase>().switchProfile(profile);
      }
      outcome = (await locator<HomeSync>().sync(
        receiving: true,
        onboarding: widget.onboarding,
      )).outcome;
      // Written last: with it, the diary is here, even if the sync was cut
      // off after it. The next one brings what is missing.
      here = await locator<UserRepository>().hasUserData();
    } catch (e, st) {
      _log.warning('Could not take a profile from the server', e, st);
    }
    if (!mounted) return;
    if (!here) {
      setState(() => _failed = outcome);
      return;
    }
    await refreshAfterSync(context);
    if (!mounted) return;
    unawaited(
      Navigator.of(
        context,
      ).pushNamedAndRemoveUntil(
        NavigationOptions.mainRoute,
        (_) => false,
        // Picked in the switcher; a new phone starts on Home.
        arguments: widget.profile == null ? null : MainScreen.youTab,
      ),
    );
  }

  Future<void> _back() async {
    if (_leaving || _failed == null) return;
    setState(() => _leaving = true);
    final previous = widget.previousProfileId;
    final profile = widget.profile;
    if (previous == null || profile == null) {
      await locator<HomeSync>().clearSettings();
      if (!mounted) return;
      unawaited(
        Navigator.of(context).pushNamedAndRemoveUntil(
          NavigationOptions.onboardingRoute,
          (_) => false,
        ),
      );
      return;
    }
    await locator<DeleteProfileUsecase>().deleteProfile(profile);
    if (!mounted) return;
    final profiles = locator<GetProfilesUsecase>().getProfiles();
    await locator<ProfileSwitchCoordinator>().switchTo(
      context,
      profiles.firstWhere(
        (p) => p.id == previous,
        orElse: () => profiles.first,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final failed = _failed;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(Dimens.spacing24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: failed == null || _leaving
                    ? [
                        const CircularProgressIndicator(),
                        const SizedBox(height: Dimens.spacing24),
                        if (!_leaving)
                          Text(
                            s.serverProfileTaking(widget.name),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium,
                          ),
                      ]
                    : [
                        Icon(
                          Icons.cloud_off_outlined,
                          size: 48,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(height: Dimens.spacing16),
                        Text(
                          s.serverProfileTakeFailed,
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: Dimens.spacing8),
                        Text(
                          outcomeText(s, failed.name),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: Dimens.spacing24),
                        FilledButton(
                          key: const ValueKey('take-profile-retry'),
                          onPressed: _take,
                          child: Text(s.serverProfileRetry),
                        ),
                        TextButton(
                          key: const ValueKey('take-profile-back'),
                          onPressed: _back,
                          child: Text(
                            MaterialLocalizations.of(
                              context,
                            ).backButtonTooltip,
                          ),
                        ),
                      ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
