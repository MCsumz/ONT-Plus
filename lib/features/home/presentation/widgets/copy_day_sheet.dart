import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/copy_from_day_sheet.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Copies a whole day, or what is left ticked of it, from any day to any
/// other: every entry goes into the meal it was in.
///
/// Opened on today it offers yesterday for today; opened on an earlier day
/// that day for today, and on a planned one today for it. Both days can be
/// changed and swapped.
class CopyDaySheet extends StatefulWidget {
  final DateTime viewedDay;
  final bool usesImperialUnits;
  final CopyFromDaySource source;

  const CopyDaySheet({
    super.key,
    required this.viewedDay,
    required this.usesImperialUnits,
    required this.source,
  });

  /// Opens the sheet for the day [viewedDay] shows and logs what is picked.
  static Future<void> open(
    BuildContext context, {
    required DateTime viewedDay,
    required bool usesImperialUnits,
  }) async {
    final picked = await showModalBottomSheet<_PickedDay>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => CopyDaySheet(
        viewedDay: viewedDay,
        usesImperialUnits: usesImperialUnits,
        source: CopyFromDaySheet.defaultSource,
      ),
    );
    if (picked == null || !context.mounted) return;
    final into = relativeDayText(context, picked.to, picked.today);
    await logCopies(
      context,
      // Logged now when it is for today, as any food is.
      day: picked.to == picked.today ? DateTime.now() : picked.to,
      copies: picked.copies,
      done: (s) => s.copyDayDone(picked.copies.length, into),
    );
  }

  @override
  State<CopyDaySheet> createState() => _CopyDaySheetState();
}

typedef _PickedDay = ({DateTime to, DateTime today, List<CopiedIntake> copies});

class _CopyDaySheetState extends State<CopyDaySheet> {
  int? _dayStart;
  DateTime? _today;
  DateTime? _from;
  DateTime? _to;
  Map<IntakeTypeEntity, List<IntakeEntity>>? _entries;
  Set<String> _selected = {};

  /// Only the answer for the day chosen last counts.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final dayStart = await widget.source.dayStartMinutes();
    if (!mounted) return;
    final today = DateUtils.dateOnly(
      DayBoundaryCalc.currentLogicalDayMinutes(dayStart),
    );
    final viewed = DateUtils.dateOnly(
      DayBoundaryCalc.dayLabelOf(widget.viewedDay, dayStart),
    );
    _dayStart = dayStart;
    _today = today;
    _to = viewed.isAfter(today) ? viewed : today;
    await _load(
      viewed.isAfter(today)
          ? today
          : viewed == today
          ? DateUtils.addDaysToDate(today, -1)
          : viewed,
    );
  }

  Future<void> _load(DateTime from) async {
    final request = ++_request;
    setState(() {
      _from = from;
      _entries = null;
      _selected = {};
    });
    final entries = await widget.source.entriesOn(from, _dayStart!);
    if (!mounted || request != _request) return;
    setState(() {
      _entries = entries;
      _selected = {
        for (final intakes in entries.values)
          for (final intake in intakes) intake.id,
      };
    });
  }

  void _swap() {
    final from = _from!;
    final to = _to!;
    _to = from;
    _load(to);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final today = _today;
    final entries = _entries;
    final lastDay =
        today == null ? null : DateTime(today.year + 1, today.month, today.day);
    final all = [
      for (final meal in DayEntriesPicker.meals) ...?entries?[meal],
    ];
    final picked = [
      for (final intake in all)
        if (_selected.contains(intake.id)) intake,
    ];
    final sameDay = _from != null && _from == _to;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        0,
        Dimens.spacing16,
        Dimens.spacing16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.copyDayLabel, style: theme.textTheme.titleLarge),
          const SizedBox(height: Dimens.spacing8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.copyDayFromLabel, style: theme.textTheme.labelMedium),
                    DayStepper(
                      id: 'copy-day-from',
                      day: _from,
                      today: today,
                      lastDay: lastDay,
                      onChanged: _load,
                    ),
                    Text(s.copyDayToLabel, style: theme.textTheme.labelMedium),
                    DayStepper(
                      id: 'copy-day-to',
                      day: _to,
                      today: today,
                      lastDay: lastDay,
                      onChanged: (day) => setState(() => _to = day),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Dimens.spacing8),
              Semantics(
                identifier: 'copy-day-swap',
                child: IconButton.filledTonal(
                  tooltip: s.copyDaySwapLabel,
                  onPressed: _from == null ? null : _swap,
                  icon: const Icon(Icons.swap_vert_rounded),
                ),
              ),
            ],
          ),
          Flexible(
            child: entries == null
                ? const Padding(
                    padding: EdgeInsets.all(Dimens.spacing24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : all.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(Dimens.spacing24),
                    child: Text(
                      s.copyFromDayEmpty,
                      textAlign: TextAlign.center,
                      style: muted,
                    ),
                  )
                : DayEntriesPicker(
                    entries: entries,
                    selected: _selected,
                    usesImperialUnits: widget.usesImperialUnits,
                    onChanged: (selected) =>
                        setState(() => _selected = selected),
                  ),
          ),
          if (all.isNotEmpty) ...[
            const SizedBox(height: Dimens.spacing12),
            if (sameDay)
              Padding(
                padding: const EdgeInsets.only(bottom: Dimens.spacing8),
                child: Text(
                  s.copyDaySameDay,
                  textAlign: TextAlign.center,
                  style: muted,
                ),
              ),
            Semantics(
              identifier: 'copy-day-copy',
              child: FilledButton(
                onPressed: picked.isEmpty || sameDay
                    ? null
                    : () => Navigator.of(context).pop<_PickedDay>((
                        to: _to!,
                        today: today!,
                        copies: [
                          for (final intake in picked)
                            (intake: intake, type: intake.type),
                        ],
                      )),
                child: AutoSizeText(
                  s.copyFromDayCopySelected(picked.length),
                  maxLines: 1,
                  minFontSize: 11,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
