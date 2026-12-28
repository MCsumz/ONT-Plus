import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/meal_value_unit_text.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/serving_label_localizer.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// One entry to log again, and the meal it goes into.
typedef CopiedIntake = ({IntakeEntity intake, IntakeTypeEntity type});

/// Where the sheet reads a day's entries from; swapped in tests.
class CopyFromDaySource {
  const CopyFromDaySource();

  /// The "Day starts at" boundary, in minutes after midnight.
  Future<int> dayStartMinutes() async {
    final config = await locator<GetConfigUsecase>().getConfig();
    return DayBoundaryCalc.totalMinutesOf(
      config.dayStartOffsetHours,
      config.dayStartOffsetMinutes,
    );
  }

  /// The entries logged on the day labelled [day], by meal.
  Future<Map<IntakeTypeEntity, List<IntakeEntity>>> entriesOn(
    DateTime day,
    int dayStartMinutes,
  ) async {
    final intakes = locator<GetIntakeUsecase>();
    final hours = dayStartMinutes ~/ 60;
    final minutes = dayStartMinutes % 60;
    return {
      IntakeTypeEntity.breakfast: await intakes.getBreakfastIntakeByDay(
        day,
        dayStartOffsetHours: hours,
        dayStartOffsetMinutes: minutes,
      ),
      IntakeTypeEntity.lunch: await intakes.getLunchIntakeByDay(
        day,
        dayStartOffsetHours: hours,
        dayStartOffsetMinutes: minutes,
      ),
      IntakeTypeEntity.dinner: await intakes.getDinnerIntakeByDay(
        day,
        dayStartOffsetHours: hours,
        dayStartOffsetMinutes: minutes,
      ),
      IntakeTypeEntity.snack: await intakes.getSnackIntakeByDay(
        day,
        dayStartOffsetHours: hours,
        dayStartOffsetMinutes: minutes,
      ),
    };
  }
}

/// Logs entries of another day again on this one: a meal's ⋮ → Copy from
/// another day. Opens on the day before; the entries of the meal it was
/// opened from start ticked. They go into that meal, or into the meals
/// they were in then, and "Copy whole day" copies every entry of the day
/// into its own meal at once.
class CopyFromDaySheet extends StatefulWidget {
  /// The day the copies are logged on: now for today, else its label.
  final DateTime targetDay;
  final AddMealType mealType;
  final bool usesImperialUnits;
  final CopyFromDaySource source;

  const CopyFromDaySheet({
    super.key,
    required this.targetDay,
    required this.mealType,
    required this.usesImperialUnits,
    this.source = const CopyFromDaySource(),
  });

  /// Where [show] reads from. Swapped in tests, which have no database.
  static CopyFromDaySource defaultSource = const CopyFromDaySource();

  /// The entries picked, empty when the sheet was closed.
  static Future<List<CopiedIntake>> show(
    BuildContext context, {
    required DateTime targetDay,
    required AddMealType mealType,
    required bool usesImperialUnits,
    CopyFromDaySource? source,
  }) async =>
      await showModalBottomSheet<List<CopiedIntake>>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => CopyFromDaySheet(
          targetDay: targetDay,
          mealType: mealType,
          usesImperialUnits: usesImperialUnits,
          source: source ?? defaultSource,
        ),
      ) ??
      const [];

  @override
  State<CopyFromDaySheet> createState() => _CopyFromDaySheetState();
}

class _CopyFromDaySheetState extends State<CopyFromDaySheet> {
  static const _meals = [
    IntakeTypeEntity.breakfast,
    IntakeTypeEntity.lunch,
    IntakeTypeEntity.dinner,
    IntakeTypeEntity.snack,
  ];

  int? _dayStart;
  late DateTime _target;
  late DateTime _latest;
  DateTime? _day;
  Map<IntakeTypeEntity, List<IntakeEntity>>? _entries;
  final _selected = <String>{};
  bool _intoOwnMeals = false;

  /// Only the answer for the day shown last counts.
  int _request = 0;

  IntakeTypeEntity get _targetMeal => widget.mealType.getIntakeType();

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final dayStart = await widget.source.dayStartMinutes();
    if (!mounted) return;
    final target = DayBoundaryCalc.dayLabelOf(widget.targetDay, dayStart);
    final today = DayBoundaryCalc.currentLogicalDayMinutes(dayStart);
    _dayStart = dayStart;
    _target = DateUtils.dateOnly(target);
    _latest = DateUtils.dateOnly(today);
    final before = DateUtils.addDaysToDate(_target, -1);
    await _show(before.isAfter(_latest) ? _latest : before);
  }

  Future<void> _show(DateTime day) async {
    final request = ++_request;
    setState(() {
      _day = day;
      _entries = null;
      _selected.clear();
    });
    final entries = await widget.source.entriesOn(day, _dayStart!);
    if (!mounted || request != _request) return;
    setState(() {
      _entries = entries;
      _selected.addAll([
        for (final intake in entries[_targetMeal] ?? const <IntakeEntity>[])
          intake.id,
      ]);
    });
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day!,
      firstDate: DateTime(2000),
      lastDate: _latest,
    );
    if (picked != null && mounted) await _show(DateUtils.dateOnly(picked));
  }

  List<IntakeEntity> get _all => [
    for (final meal in _meals) ...?_entries?[meal],
  ];

  void _copy(Iterable<IntakeEntity> intakes, {required bool ownMeals}) {
    Navigator.of(context).pop<List<CopiedIntake>>([
      for (final intake in intakes)
        (intake: intake, type: ownMeals ? intake.type : _targetMeal),
    ]);
  }

  String _dayText(BuildContext context, DateTime day) {
    final s = S.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final date = DateFormat.MMMEd(locale).format(day);
    return switch (day.difference(_latest).inDays) {
      0 => '${s.homeDayToday} · $date',
      -1 => '${s.homeDayYesterday} · $date',
      _ => date,
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final day = _day;
    final entries = _entries;
    final all = _all;
    final picked = [
      for (final intake in all)
        if (_selected.contains(intake.id)) intake,
    ];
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
          Text(
            s.copyFromDayTitle(widget.mealType.getTypeName(context)),
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: Dimens.spacing8),
          Row(
            children: [
              Semantics(
                identifier: 'copy-from-day-previous',
                child: IconButton(
                  tooltip: s.homePreviousDayLabel,
                  onPressed: day == null
                      ? null
                      : () => _show(DateUtils.addDaysToDate(day, -1)),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
              ),
              Expanded(
                child: Semantics(
                  identifier: 'copy-from-day-pick',
                  child: TextButton.icon(
                    onPressed: day == null ? null : _pickDay,
                    icon: const Icon(Icons.calendar_today_rounded, size: 18),
                    label: AutoSizeText(
                      day == null ? '' : _dayText(context, day),
                      maxLines: 1,
                      minFontSize: 11,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              Semantics(
                identifier: 'copy-from-day-next',
                child: IconButton(
                  tooltip: s.homeNextDayLabel,
                  onPressed: day == null || !day.isBefore(_latest)
                      ? null
                      : () => _show(DateUtils.addDaysToDate(day, 1)),
                  icon: const Icon(Icons.chevron_right_rounded),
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
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : Semantics(
                    identifier: 'copy-from-day-list',
                    container: true,
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final meal in _meals)
                          if (entries[meal]?.isNotEmpty ?? false)
                            ..._mealGroup(context, meal, entries[meal]!),
                      ],
                    ),
                  ),
          ),
          if (all.isNotEmpty) ...[
            const SizedBox(height: Dimens.spacing8),
            Semantics(
              identifier: 'copy-from-day-into',
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: false,
                    label: Text(
                      s.copyFromDayIntoMeal(
                        widget.mealType.getTypeName(context),
                      ),
                    ),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text(s.copyFromDayIntoOwnMeals),
                  ),
                ],
                selected: {_intoOwnMeals},
                onSelectionChanged: (value) =>
                    setState(() => _intoOwnMeals = value.single),
              ),
            ),
            const SizedBox(height: Dimens.spacing12),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    identifier: 'copy-from-day-whole',
                    child: OutlinedButton(
                      onPressed: () => _copy(all, ownMeals: true),
                      child: AutoSizeText(
                        s.copyFromDayWholeDay,
                        maxLines: 1,
                        minFontSize: 11,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                Expanded(
                  child: Semantics(
                    identifier: 'copy-from-day-copy',
                    child: FilledButton(
                      onPressed: picked.isEmpty
                          ? null
                          : () => _copy(picked, ownMeals: _intoOwnMeals),
                      child: AutoSizeText(
                        s.copyFromDayCopySelected(picked.length),
                        maxLines: 1,
                        minFontSize: 11,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _mealGroup(
    BuildContext context,
    IntakeTypeEntity meal,
    List<IntakeEntity> intakes,
  ) {
    final theme = Theme.of(context);
    final chosen = intakes.where((i) => _selected.contains(i.id)).length;
    final kcal = intakes.fold(0.0, (sum, i) => sum + i.totalKcal);
    return [
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        tristate: true,
        value: chosen == 0
            ? false
            : chosen == intakes.length
            ? true
            : null,
        onChanged: (_) => setState(() {
          if (chosen == intakes.length) {
            _selected.removeAll(intakes.map((i) => i.id));
          } else {
            _selected.addAll(intakes.map((i) => i.id));
          }
        }),
        title: Row(
          children: [
            Expanded(
              child: Text(
                AddMealExtension.fromIntakeTypeEntity(
                  meal,
                ).getTypeName(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            Text(
              EnergyDisplay.formatWithUnit(context, kcal),
              style: theme.textTheme.labelMedium,
            ),
          ],
        ),
      ),
      for (final intake in intakes)
        CheckboxListTile(
          contentPadding: const EdgeInsets.only(left: Dimens.spacing24),
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
          value: _selected.contains(intake.id),
          onChanged: (on) => setState(() {
            on == true ? _selected.add(intake.id) : _selected.remove(intake.id);
          }),
          title: Text(
            intake.meal.name ?? '?',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Row(
            children: [
              Flexible(
                child: MealValueUnitText(
                  value: intake.amount,
                  meal: intake.meal,
                  prefix: _servingsPrefix(context, intake),
                  usesImperialUnits: widget.usesImperialUnits,
                ),
              ),
              Text(
                ' · ${EnergyDisplay.formatWithUnit(context, intake.totalKcal)}',
              ),
            ],
          ),
        ),
    ];
  }

  /// "2 slices · " for an entry logged in servings, as on its row.
  static String _servingsPrefix(BuildContext context, IntakeEntity intake) {
    if (intake.unit != UnitDropdownItem.serving.toString()) return '';
    final perServing = intake.meal.scalableServingQuantity;
    if (perServing == null || perServing <= 0) return '';
    return '${servingCountLabel(S.of(context), intake.meal.servingSize, intake.amount / perServing)} · ';
  }
}
