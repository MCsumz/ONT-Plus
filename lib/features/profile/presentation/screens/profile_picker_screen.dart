import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_name.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_switch_coordinator.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_avatar.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_switcher_sheet.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// "Who's using ONT+?", when the app starts in a profile that was left half
/// set up on a phone with others. Otherwise profiles are only changed in the
/// switcher.
class ProfilePickerScreen extends StatefulWidget {
  const ProfilePickerScreen({super.key});

  @override
  State<ProfilePickerScreen> createState() => _ProfilePickerScreenState();
}

class _ProfilePickerScreenState extends State<ProfilePickerScreen> {
  bool _busy = false;

  Future<void> _pick(ProfileEntity profile) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await locator<ProfileSwitchCoordinator>().switchTo(
        context,
        profile,
        toHome: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Dimens.spacing24),
            child: Column(
              children: [
                Text(
                  s.profilePickerTitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: Dimens.spacing32),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: Dimens.spacing16,
                  runSpacing: Dimens.spacing24,
                  children: [
                    for (final profile
                        in locator<GetProfilesUsecase>().getProfiles())
                      _Person(
                        id: 'profile-picker-item',
                        label: profileDisplayName(context, profile),
                        avatar: ProfileAvatar(profile: profile, radius: 44),
                        onTap: _busy ? null : () => _pick(profile),
                      ),
                    _Person(
                      id: 'profile-picker-add',
                      label: s.addProfileLabel,
                      avatar: CircleAvatar(
                        radius: 44,
                        backgroundColor:
                            theme.colorScheme.surfaceContainerHighest,
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                        child: const Icon(Icons.add_rounded, size: 36),
                      ),
                      onTap: _busy ? null : () => showAddProfileDialog(context),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Person extends StatelessWidget {
  final String id;
  final String label;
  final Widget avatar;
  final VoidCallback? onTap;

  const _Person({
    required this.id,
    required this.label,
    required this.avatar,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    identifier: id,
    button: true,
    child: InkWell(
      borderRadius: Dimens.borderRadiusL,
      onTap: onTap,
      child: SizedBox(
        width: 128,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Dimens.spacing12),
          child: Column(
            children: [
              avatar,
              const SizedBox(height: Dimens.spacing12),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
