import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/sync/presentation/deleted_on_server.dart';
import 'package:opennutritracker/features/sync/presentation/sync_refresh.dart';
import 'package:opennutritracker/features/sync/data/home_sync_client.dart';
import 'package:opennutritracker/features/sync/data/home_sync_settings.dart';
import 'package:opennutritracker/features/sync/domain/home_sync.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_name.dart';
import 'package:opennutritracker/features/sync/presentation/server_profiles_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Settings → Home server sync: where the server is, the passphrase, the
/// automatic sync, the last result, and the manual actions.
class HomeSyncScreen extends StatefulWidget {
  const HomeSyncScreen({super.key});

  @override
  State<HomeSyncScreen> createState() => _HomeSyncScreenState();
}

class _HomeSyncScreenState extends State<HomeSyncScreen> {
  final _formKey = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _publicAddress = TextEditingController();
  final _passphrase = TextEditingController();
  late final HomeSync _sync;
  bool _autoSync = true;
  bool _ready = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _sync = locator<HomeSync>();
    _sync.addListener(_onChange);
    if (_sync.loaded) {
      _fill();
    } else {
      unawaited(_sync.load());
    }
  }

  void _fill() {
    _address.text = _sync.config.address;
    _publicAddress.text = _sync.config.publicAddress;
    _autoSync = _sync.config.autoSync;
    _ready = true;
  }

  @override
  void dispose() {
    _sync.removeListener(_onChange);
    _address.dispose();
    _publicAddress.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {
      if (!_ready && _sync.loaded) _fill();
    });
  }

  bool get _dirty =>
      _address.text.trim() != _sync.config.address ||
      _publicAddress.text.trim() != _sync.config.publicAddress ||
      _autoSync != _sync.config.autoSync ||
      _passphrase.text.isNotEmpty;

  Future<bool> _save({bool quiet = false}) async {
    if (!_formKey.currentState!.validate()) return false;
    setState(() => _saving = true);
    try {
      await _sync.saveSettings(
        address: _address.text,
        publicAddress: _publicAddress.text,
        autoSync: _autoSync,
        passphrase: _passphrase.text,
      );
      _passphrase.clear();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!quiet && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context).homeSyncSavedMessage)),
      );
    }
    return true;
  }

  Future<void> _run(HomeSyncMode mode) async {
    final s = S.of(context);
    if (mode != HomeSyncMode.sync) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            mode == HomeSyncMode.replaceServer
                ? s.homeSyncReplaceServerLabel
                : s.homeSyncReplaceLocalLabel,
          ),
          content: Text(
            mode == HomeSyncMode.replaceServer
                ? s.homeSyncReplaceServerConfirm
                : s.homeSyncReplaceLocalConfirm,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            TextButton(
              key: const ValueKey('home-sync-confirm-replace'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.homeSyncReplaceAction),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (_dirty && !await _save(quiet: true)) return;
    final result = await _sync.sync(mode: mode);
    if (!mounted) return;
    if (result.outcome == HomeSyncOutcome.chooseProfile) {
      await _choose();
      return;
    }
    if (result.outcome == HomeSyncOutcome.deletedOnServer) {
      await leaveProfileDeletedOnServer(context);
      return;
    }
    await refreshAfterSync(context, changed: result.changedLocally);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(outcomeText(s, result.outcome.name))),
    );
  }

  static String _profileName(BuildContext context) {
    final profile = locator.isRegistered<GetProfilesUsecase>()
        ? locator<GetProfilesUsecase>().getActiveProfile()
        : null;
    return profile == null
        ? S.of(context).defaultProfileName
        : profileDisplayName(context, profile);
  }

  /// Which of the server's profiles the profile in use is, then syncs with
  /// it.
  Future<void> _choose() async {
    final s = S.of(context);
    final choice = await Navigator.of(context).push<ServerProfileChoice>(
      MaterialPageRoute(
        builder: (_) => ServerProfilesScreen(
          title: s.serverProfileChooseTitle,
          intro: s.serverProfileChooseIntro,
          newTitle: s.serverProfileNewForThis,
          newSubtitle: s.serverProfileNewForThisSubtitle,
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.existing case final existing?) {
      if (existing.id == _sync.serverProfileId) return;
      final join = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.serverProfileJoinTitle),
          content: Text(
            s.serverProfileJoinContent(serverProfileName(context, existing)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            TextButton(
              key: const ValueKey('server-profile-join'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.serverProfileJoinAction),
            ),
          ],
        ),
      );
      if (join != true) return;
      await _sync.linkTo(existing.id);
    } else {
      await _sync.linkToNew();
    }
    if (mounted) await _run(HomeSyncMode.sync);
  }

  Future<void> _remove() async {
    await _sync.clearSettings();
    if (!mounted) return;
    setState(() {
      _address.clear();
      _publicAddress.clear();
      _passphrase.clear();
      _autoSync = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final busy = _sync.running || _saving;
    return Scaffold(
      appBar: AppBar(title: Text(s.homeSyncTitle)),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(Dimens.spacing16),
                children: [
                  Text(s.homeSyncIntro, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: Dimens.spacing16),
                  _StatusCard(
                    status: _sync.status,
                    running: _sync.running,
                    away: _sync.isAway,
                  ),
                  if (_sync.isConfigured &&
                      _sync.status.lastSuccess != null) ...[
                    const SizedBox(height: Dimens.spacing8),
                    _UploadLog(uploads: _sync.status.serverUploads),
                  ],
                  const SizedBox(height: Dimens.spacing16),
                  HomeServerFields(
                    address: _address,
                    publicAddress: _publicAddress,
                    passphrase: _passphrase,
                    enabled: !busy,
                    passphraseStored: _sync.hasPassphrase,
                    onChanged: () => setState(() {}),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.homeSyncAutoLabel),
                    value: _autoSync,
                    onChanged: busy
                        ? null
                        : (value) => setState(() => _autoSync = value),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const ValueKey('home-sync-save'),
                          onPressed: busy || !_dirty ? null : () => _save(),
                          child: Text(s.homeSyncSaveLabel),
                        ),
                      ),
                      const SizedBox(width: Dimens.spacing8),
                      Expanded(
                        child: FilledButton.icon(
                          key: const ValueKey('home-sync-now'),
                          onPressed:
                              busy ||
                                  _address.text.trim().isEmpty ||
                                  (!_sync.hasPassphrase &&
                                      _passphrase.text.isEmpty)
                              ? null
                              : () => _run(HomeSyncMode.sync),
                          icon: _sync.running
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.sync_rounded),
                          label: Text(
                            _sync.running
                                ? s.homeSyncSyncingLabel
                                : s.homeSyncSyncNowLabel,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_sync.isConfigured) ...[
                    const SizedBox(height: Dimens.spacing16),
                    ListTile(
                      key: const ValueKey('home-sync-server-profile'),
                      contentPadding: EdgeInsets.zero,
                      enabled: !busy,
                      leading: const Icon(Icons.person_outline_rounded),
                      title: Text(s.serverProfileRowTitle),
                      subtitle: Text(
                        _sync.serverProfileId == null
                            ? s.serverProfileRowMissing
                            : s.serverProfileRowLinked(_profileName(context)),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _choose,
                    ),
                    const SizedBox(height: Dimens.spacing16),
                    Text(
                      s.homeSyncRefreshTitle,
                      style: theme.textTheme.titleSmall,
                    ),
                    ListTile(
                      key: const ValueKey('home-sync-replace-server'),
                      contentPadding: EdgeInsets.zero,
                      enabled: !busy,
                      leading: const Icon(Icons.cloud_upload_outlined),
                      title: Text(s.homeSyncReplaceServerLabel),
                      subtitle: Text(s.homeSyncReplaceServerSubtitle),
                      onTap: () => _run(HomeSyncMode.replaceServer),
                    ),
                    ListTile(
                      key: const ValueKey('home-sync-replace-local'),
                      contentPadding: EdgeInsets.zero,
                      enabled: !busy,
                      leading: const Icon(Icons.phone_android_rounded),
                      title: Text(s.homeSyncReplaceLocalLabel),
                      subtitle: Text(s.homeSyncReplaceLocalSubtitle),
                      onTap: () => _run(HomeSyncMode.replaceLocal),
                    ),
                    const SizedBox(height: Dimens.spacing8),
                    TextButton.icon(
                      onPressed: busy ? null : _remove,
                      icon: const Icon(Icons.link_off_rounded),
                      label: Text(s.homeSyncRemoveLabel),
                    ),
                  ],
                  const SizedBox(height: Dimens.spacing16),
                  Text(
                    s.homeSyncSetupHint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// The server's address and passphrase, on the sync settings and on a new
/// phone's way in.
class HomeServerFields extends StatefulWidget {
  final TextEditingController address;
  final TextEditingController publicAddress;
  final TextEditingController passphrase;
  final bool enabled;
  final bool passphraseStored;

  /// Neither address nor passphrase may be left empty.
  final bool required;
  final VoidCallback? onChanged;

  const HomeServerFields({
    super.key,
    required this.address,
    required this.publicAddress,
    required this.passphrase,
    this.enabled = true,
    this.passphraseStored = false,
    this.required = false,
    this.onChanged,
  });

  @override
  State<HomeServerFields> createState() => _HomeServerFieldsState();
}

class _HomeServerFieldsState extends State<HomeServerFields> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Column(
      children: [
        Semantics(
          identifier: 'home-sync-address',
          child: TextFormField(
            controller: widget.address,
            enabled: widget.enabled,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: s.homeSyncAddressLabel,
              hintText: s.homeSyncAddressHint,
              prefixIcon: const Icon(Icons.dns_outlined),
            ),
            onChanged: (_) => widget.onChanged?.call(),
            validator: (value) {
              final text = value?.trim() ?? '';
              if (text.isEmpty && !widget.required) return null;
              return HomeSyncClient.parseAddress(text) == null
                  ? s.homeSyncAddressInvalid
                  : null;
            },
          ),
        ),
        const SizedBox(height: Dimens.spacing8),
        Semantics(
          identifier: 'home-sync-passphrase',
          child: TextFormField(
            controller: widget.passphrase,
            enabled: widget.enabled,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: s.homeSyncPassphraseLabel,
              hintText: widget.passphraseStored
                  ? s.homeSyncPassphraseStoredHint
                  : s.homeSyncPassphraseHint,
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            onChanged: (_) => widget.onChanged?.call(),
            validator: (value) {
              final text = value ?? '';
              if (text.isEmpty && !widget.required) return null;
              return text.length < 8 ? s.homeSyncPassphraseTooShort : null;
            },
          ),
        ),
        const SizedBox(height: Dimens.spacing8),
        Semantics(
          identifier: 'home-sync-public-address',
          child: TextFormField(
            controller: widget.publicAddress,
            enabled: widget.enabled,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: s.homeSyncPublicAddressLabel,
              hintText: s.homeSyncPublicAddressHint,
              helperText: s.homeSyncPublicAddressHelper,
              helperMaxLines: 4,
              errorMaxLines: 4,
              prefixIcon: const Icon(Icons.public_rounded),
            ),
            onChanged: (_) => widget.onChanged?.call(),
            validator: (value) {
              final text = value?.trim() ?? '';
              if (text.isEmpty) return null;
              return HomeSyncClient.parsePublicAddress(text) == null
                  ? s.homeSyncPublicAddressInvalid
                  : null;
            },
          ),
        ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  final HomeSyncStatus status;
  final bool running;
  final bool away;

  const _StatusCard({
    required this.status,
    required this.running,
    required this.away,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final outcome = status.outcome;
    final ok = homeSyncOutcomeIsOk(outcome);
    final lines = <String>[
      if (status.lastSuccess != null)
        s.homeSyncLastSync(formatSyncTime(context, status.lastSuccess!))
      else
        s.homeSyncNever,
      if (status.lastAttempt != null &&
          status.lastAttempt != status.lastSuccess)
        s.homeSyncLastAttempt(formatSyncTime(context, status.lastAttempt!)),
      if (status.serverVersion != null && status.serverVersion! > 0)
        s.homeSyncServerVersion(
          status.serverVersion!,
          status.serverUpdatedBy ?? '—',
        ),
      if (ok && away) s.homeSyncViaPublicAddress,
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Dimens.spacing16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            running
                ? const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : Icon(
                    outcome == null
                        ? Icons.cloud_off_outlined
                        : ok
                        ? Icons.cloud_done_rounded
                        : Icons.error_outline_rounded,
                    color: outcome == null
                        ? theme.colorScheme.onSurfaceVariant
                        : ok
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                  ),
            const SizedBox(width: Dimens.spacing16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    running
                        ? s.homeSyncSyncingLabel
                        : outcome == null
                        ? s.homeSyncStatusLabel
                        : outcomeText(s, outcome),
                    key: const ValueKey('home-sync-status'),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  for (final line in lines)
                    Text(line, style: theme.textTheme.bodySmall),
                  if (ok && status.added + status.updated + status.removed > 0)
                    Text(
                      s.syncChangesSummary(
                        status.added,
                        status.updated,
                        status.removed,
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The last uploads as the server lists them: from which phone, and when.
class _UploadLog extends StatelessWidget {
  static const _shown = 5;

  /// Null when the server is too old to keep them.
  final List<HomeSyncUpload>? uploads;

  const _UploadLog({required this.uploads});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Card(
      key: const ValueKey('home-sync-uploads'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Dimens.spacing16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.homeSyncUploadsTitle, style: theme.textTheme.titleSmall),
            const SizedBox(height: Dimens.spacing8),
            for (final upload in uploads?.take(_shown) ?? <HomeSyncUpload>[])
              Padding(
                padding: const EdgeInsets.only(bottom: Dimens.spacing8),
                child: Row(
                  children: [
                    Icon(
                      upload.device.contains('iPhone')
                          ? Icons.phone_iphone_rounded
                          : Icons.phone_android_rounded,
                      size: 18,
                      color: muted,
                    ),
                    const SizedBox(width: Dimens.spacing8),
                    Expanded(
                      child: Text(
                        upload.device,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: Dimens.spacing8),
                    Text(
                      formatSyncTime(context, upload.at.toLocal()),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            Text(
              uploads == null
                  ? s.homeSyncUploadsOldServer
                  : s.homeSyncUploadsNote,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }
}

bool homeSyncOutcomeIsOk(String? outcome) => switch (outcome) {
  'synced' ||
  'upToDate' ||
  'uploaded' ||
  'replacedServer' ||
  'replacedLocal' => true,
  _ => false,
};

String formatSyncTime(BuildContext context, DateTime time) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  final now = DateTime.now();
  final sameDay =
      now.year == time.year && now.month == time.month && now.day == time.day;
  final clock = DateFormat.Hm(locale).format(time);
  return sameDay ? clock : '${DateFormat.MMMd(locale).format(time)} $clock';
}

/// The status line for a [HomeSyncOutcome] name.
String outcomeText(S s, String outcome) => switch (outcome) {
  'synced' => s.homeSyncOutcomeSynced,
  'upToDate' => s.homeSyncOutcomeUpToDate,
  'uploaded' => s.homeSyncOutcomeUploaded,
  'replacedServer' => s.homeSyncOutcomeReplacedServer,
  'replacedLocal' => s.homeSyncOutcomeReplacedLocal,
  'unreachable' => s.homeSyncOutcomeUnreachable,
  'refused' => s.homeSyncOutcomeRefused,
  'wrongPassphrase' => s.homeSyncOutcomeWrongPassphrase,
  'chooseProfile' => s.homeSyncOutcomeChooseProfile,
  'serverTooOld' => s.homeSyncOutcomeServerTooOld,
  'deletedOnServer' => s.homeSyncOutcomeDeletedOnServer,
  'busy' => s.homeSyncOutcomeBusy,
  'serverBusy' => s.homeSyncOutcomeServerBusy,
  'serverEmpty' => s.homeSyncOutcomeServerEmpty,
  'unreadable' => s.homeSyncOutcomeUnreadable,
  'notConfigured' => s.homeSyncOutcomeNotConfigured,
  _ => s.homeSyncOutcomeFailed,
};

/// The Settings row's subtitle: the last result, or "Not set up".
String homeSyncSubtitle(BuildContext context, HomeSync sync) {
  final s = S.of(context);
  if (!sync.isConfigured) return s.homeSyncSettingsSubtitleOff;
  final status = sync.status;
  if (status.outcome == null) return sync.config.address;
  final when = status.lastAttempt == null
      ? ''
      : ' · ${formatSyncTime(context, status.lastAttempt!)}';
  return '${outcomeText(s, status.outcome!)}$when';
}
