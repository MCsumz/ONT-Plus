import 'dart:async';

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_name_dialog.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/sync/domain/sync_engine.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_screen.dart';
import 'package:opennutritracker/features/sync/presentation/server_profiles_screen.dart';
import 'package:opennutritracker/features/sync/presentation/take_server_profile_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// On a new phone, before the setup questions: connects to the home server
/// and offers its profiles. One of them comes over in place of the setup;
/// for a new one it pops with true, and the setup goes on, its diary
/// syncing with a profile of its own.
class HomeServerJoinScreen extends StatefulWidget {
  final SyncOnboarding onboarding;

  const HomeServerJoinScreen({super.key, required this.onboarding});

  @override
  State<HomeServerJoinScreen> createState() => _HomeServerJoinScreenState();
}

class _HomeServerJoinScreenState extends State<HomeServerJoinScreen> {
  final _formKey = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _publicAddress = TextEditingController();
  final _passphrase = TextEditingController();
  final _sync = locator<HomeSync>();
  bool _busy = false;
  bool _done = false;
  String? _error;

  @override
  void dispose() {
    // Left without a profile: nothing stays set up.
    if (!_done) unawaited(_sync.clearSettings());
    _address.dispose();
    _publicAddress.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final s = S.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await _sync.saveSettings(
        address: _address.text,
        publicAddress: _publicAddress.text,
        autoSync: true,
        passphrase: _passphrase.text,
      );
      await _sync.serverProfiles();
    } on HomeSyncClientException catch (e) {
      error = switch (e.error) {
        HomeSyncError.wrongPassphrase => s.homeSyncOutcomeWrongPassphrase,
        HomeSyncError.unreachable => s.homeSyncOutcomeUnreachable,
        HomeSyncError.refused => s.homeSyncOutcomeRefused,
        _ => s.homeSyncOutcomeFailed,
      };
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error == null) await _choose();
  }

  Future<void> _choose() async {
    final s = S.of(context);
    final choice = await Navigator.of(context).push<ServerProfileChoice>(
      MaterialPageRoute(
        builder: (_) => ServerProfilesScreen(
          title: s.profilePickerTitle,
          intro: s.serverProfileAddIntro,
          newTitle: s.serverProfileNew,
          newSubtitle: s.serverProfileNewSubtitle,
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final existing = choice.existing;
    if (existing != null) {
      // This page is gone by the time the next one is built.
      final name = serverProfileName(context, existing);
      await _sync.linkTo(existing.id);
      if (!mounted) return;
      _done = true;
      unawaited(
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) => TakeServerProfileScreen(
              name: name,
              onboarding: widget.onboarding,
            ),
          ),
          (_) => false,
        ),
      );
      return;
    }
    final name = await showProfileNameDialog(context);
    if (name == null || !mounted) return;
    final active = locator<GetProfilesUsecase>().getActiveProfile();
    if (active != null) {
      await locator<UpdateProfileUsecase>().updateProfile(
        ProfileEntity(
          id: active.id,
          name: name,
          createdAt: active.createdAt,
          boxSuffix: active.boxSuffix,
          imagePath: active.imagePath,
        ),
      );
    }
    if (choice.canAdd) await _sync.linkToNew();
    if (!mounted) return;
    _done = true;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.homeSyncTitle)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(Dimens.spacing16),
          children: [
            Text(s.homeServerConnectIntro),
            const SizedBox(height: Dimens.spacing24),
            HomeServerFields(
              address: _address,
              publicAddress: _publicAddress,
              passphrase: _passphrase,
              enabled: !_busy,
              required: true,
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: Dimens.spacing16),
                child: Text(
                  error,
                  key: const ValueKey('home-server-join-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: Dimens.spacing24),
            FilledButton(
              key: const ValueKey('home-server-connect'),
              onPressed: _busy ? null : _connect,
              child: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(s.homeServerConnectAction),
            ),
          ],
        ),
      ),
    );
  }
}
