import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/thin_outline.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/features/updates/domain/app_update.dart';
import 'package:opennutritracker/features/updates/domain/app_updater.dart';
import 'package:opennutritracker/features/updates/domain/release_notes.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// What changed in each version of ONT+, the newest first. It comes from the
/// CHANGELOG.md the app is built with, so it is there without a connection.
class WhatsNewScreen extends StatefulWidget {
  /// With it, the versions that are out but not installed are at the top: all
  /// of them with a connection, and the last one without.
  final AppUpdater? updater;

  /// Defaults to the app's own.
  final AssetBundle? bundle;

  const WhatsNewScreen({super.key, this.updater, this.bundle});

  @override
  State<WhatsNewScreen> createState() => _WhatsNewScreenState();
}

class _WhatsNewScreenState extends State<WhatsNewScreen> {
  List<ReleaseChange> _changes = const [];

  /// Out, but not installed.
  List<ReleaseChange> _newer = const [];

  /// The version [_newer] goes up to, or is being asked for.
  String? _askedFor;
  String? _current;

  @override
  void initState() {
    super.initState();
    _load();
    widget.updater?.addListener(_loadNewer);
  }

  @override
  void dispose() {
    widget.updater?.removeListener(_loadNewer);
    super.dispose();
  }

  Future<void> _loadNewer() async {
    final current = _current;
    final updater = widget.updater;
    final version = updater?.available?.version;
    if (updater == null || current == null || version == _askedFor) return;
    _askedFor = version;
    final text = version == null ? null : await updater.newestChangelog();
    if (!mounted || version != _askedFor) return;
    setState(
      () => _newer = [
        for (final change in parseChangelog(text ?? ''))
          if (AppUpdate.isNewer(change.version, current)) change,
      ],
    );
  }

  Future<void> _load() async {
    final info = await PackageInfo.fromPlatform();
    // Not kept: it is long, and seldom looked at.
    final text = await (widget.bundle ?? rootBundle).loadString(
      'CHANGELOG.md',
      cache: false,
    );
    if (!mounted) return;
    setState(() {
      _current = AppUpdate.versionIn(info.version);
      _changes = parseChangelog(text);
    });
    await _loadNewer();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.whatsNewTitle)),
      body: ListenableBuilder(
        listenable: widget.updater ?? const AlwaysStoppedAnimation(0),
        builder: (context, _) {
          final dates = MaterialLocalizations.of(context);
          final newer = widget.updater?.available;
          final before = [
            if (newer != null && _newer.isEmpty)
              (version: newer.version, date: null, lines: noteLines(newer.notes)),
            if (newer != null) ..._newer,
          ];
          String? date(ReleaseChange change) => change.date == null
              ? null
              : dates.formatShortDate(change.date!);
          return ListView.separated(
            padding: EdgeInsets.fromLTRB(
              Dimens.spacing16,
              Dimens.spacing8,
              Dimens.spacing16,
              Dimens.spacing24 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: before.length + _changes.length,
            separatorBuilder: (_, _) =>
                const SizedBox(height: Dimens.spacing12),
            itemBuilder: (_, i) {
              if (i < before.length) {
                final change = before[i];
                return _VersionCard(
                  version: change.version,
                  date: date(change),
                  badge: s.appUpdateNewBadge,
                  lines: change.lines,
                );
              }
              final change = _changes[i - before.length];
              return _VersionCard(
                version: change.version,
                date: date(change),
                badge: change.version == _current ? s.whatsNewInstalled : null,
                isInstalled: change.version == _current,
                lines: change.lines,
              );
            },
          );
        },
      ),
    );
  }
}

class _VersionCard extends StatelessWidget {
  final String version;
  final String? date;
  final String? badge;

  /// Framed in the accent colour, to be found at a glance.
  final bool isInstalled;
  final List<NoteLine> lines;

  const _VersionCard({
    required this.version,
    required this.lines,
    this.date,
    this.badge,
    this.isInstalled = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
    final card = AppCard(
      clipped: false,
      padding: const EdgeInsets.all(Dimens.spacing16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Dimens.spacing12,
            runSpacing: Dimens.spacing4,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Dimens.spacing8,
                runSpacing: Dimens.spacing4,
                children: [
                  Text(version, style: theme.textTheme.titleLarge),
                  if (badge case final badge?) _AccentBadge(badge),
                ],
              ),
              if (date case final date?)
                Text(
                  date,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: Dimens.spacing8),
          for (final (i, line) in lines.indexed)
            Padding(
              padding: EdgeInsetsDirectional.only(
                top: i == 0
                    ? 0
                    : (line.heading ? Dimens.spacing12 : Dimens.spacing8),
                start: line.depth * Dimens.spacing16,
              ),
              child: _NoteText(line),
            ),
        ],
      ),
    );
    if (!isInstalled) return card;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Dimens.radiusL),
        border: ThinOutline(theme.colorScheme.primary, 2),
      ),
      child: card,
    );
  }
}

/// Unlike the muted badge of a settings row, this one is there to be seen.
class _AccentBadge extends StatelessWidget {
  final String text;

  const _AccentBadge(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.primary,
        borderRadius: Dimens.borderRadiusS,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          text,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onPrimary,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

class _NoteText extends StatelessWidget {
  final NoteLine line;

  const _NoteText(this.line);

  static final _marked = RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*');

  static TextSpan _span(String text) {
    final out = <TextSpan>[];
    var end = 0;
    for (final m in _marked.allMatches(text)) {
      out
        ..add(TextSpan(text: text.substring(end, m.start)))
        ..add(
          TextSpan(
            text: m[1] ?? m[2],
            style: m[1] != null
                ? const TextStyle(fontWeight: FontWeight.w700)
                : const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      end = m.end;
    }
    return TextSpan(children: [...out, TextSpan(text: text.substring(end))]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (line.heading) {
      return Text(
        line.text,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      );
    }
    final text = Text.rich(
      _span(line.text),
      style: theme.textTheme.bodyMedium,
    );
    if (!line.bullet) return text;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text(
            '\u2022  ',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Expanded(child: text),
      ],
    );
  }
}
