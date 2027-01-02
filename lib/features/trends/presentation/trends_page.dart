import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/seen_builder.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_weight_dialog.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/weight_trend_chart.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_indicator.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';
import 'package:opennutritracker/features/trends/presentation/trends_calc.dart';
import 'package:opennutritracker/features/trends/presentation/trends_insights.dart';
import 'package:opennutritracker/features/trends/presentation/widgets/trends_cards.dart';
import 'package:opennutritracker/generated/l10n.dart';

class TrendsPage extends StatefulWidget {
  const TrendsPage({super.key});

  @override
  State<TrendsPage> createState() => _TrendsPageState();
}

class _TrendsPageState extends State<TrendsPage> {
  // The bloc is a GetIt singleton, so provide it by value rather than letting
  // BlocProvider close it on dispose. Settings holds the same instance and
  // pokes it with LoadTrendsEvent when the body-weight unit changes.
  final TrendsBloc _trendsBloc = locator<TrendsBloc>();

  @override
  void initState() {
    super.initState();
    _trendsBloc.add(const LoadTrendsEvent());
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<TrendsBloc>.value(
      value: _trendsBloc,
      child: const _TrendsView(),
    );
  }
}

class _TrendsView extends StatelessWidget {
  const _TrendsView();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    return SeenBlocBuilder<TrendsBloc, TrendsState>(
      bloc: context.read<TrendsBloc>(),
      ready: (state) => state is TrendsLoaded,
      builder: (context, state) {
        if (state is! TrendsLoaded) {
          return const Center(child: CircularProgressIndicator());
        }
        final today = state.today;
        final window = state.windowDays;
        final calories = CalorieSummary.of(state.days, today, window);
        final macros = MacroAverages.of(state.days);
        final weekdays = weekdayAverages(state.days);
        final meals = mealTotals(state.intakes);
        final eatingWindow = loggingWindow(
          state.intakes,
          state.dayStartMinutes,
        );
        final foods = topFoods(state.intakes);
        final nutrients = NutrientAverages.of(
          state.intakes,
          calories.loggedDays,
        );
        final activity = ActivitySummary.of(
          state.activities,
          state.dayStartMinutes,
        );
        final waterDays = windowDaysEnding(today, window);
        final waterMl = waterDays.fold(
          0,
          (sum, day) => sum + (state.waterByDay[day] ?? 0),
        );
        final waterMet = waterGoalDays(
          state.waterByDay,
          state.waterGoalMl,
          today,
          window,
        );
        final hints = trendsHints(
          calories: calories,
          macros: macros,
          days: state.days,
          nutrients: nutrients,
          activity: activity,
          waterMetDays: waterMet,
          waterLogged: waterMl > 0,
          window: eatingWindow,
          bodyWeightKg: state.bodyWeightKg,
        );
        final streak = _streak(context, state, today);
        final latestDay = state.days.isEmpty
            ? null
            : (state.days.toList()..sort((a, b) => a.day.compareTo(b.day)))
                  .last;
        const gap = SizedBox(height: Dimens.spacing16);
        return ListView(
          padding: EdgeInsets.fromLTRB(
            Dimens.spacing16,
            Dimens.spacing8,
            Dimens.spacing16,
            // Clear of the glass bar over the page's end.
            Dimens.spacing24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const HomeSyncIndicator(),
            _RangeSelector(rangeDays: state.rangeDays),
            gap,
            ...TrendsAppear.wrapAll([
            TrendsHeroCard(
              rangeDays: state.rangeDays,
              currentStreak: streak.current,
              bestStreak: streak.longest,
              weekDelta: streak.weekDelta,
              calories: calories,
            ),
            gap,
            if (hints.isNotEmpty) ...[TrendsHintsCard(hints: hints), gap],
            TrendsCaloriesCard(
              days: state.days,
              today: today,
              windowDays: window,
              summary: calories,
            ),
            gap,
            TrendsDayMapCard(
              days: state.days,
              today: today,
              windowDays: window,
            ),
            gap,
            if (TrendsWeekdayCard.worthShowing(weekdays)) ...[
              TrendsWeekdayCard(averages: weekdays),
              gap,
            ],
            TrendsMacrosCard(
              macros: macros,
              averageKcal: calories.averageKcal,
              bodyWeightKg: state.bodyWeightKg,
            ),
            gap,
            if (meals.values.any((kcal) => kcal > 0)) ...[
              TrendsMealsCard(totals: meals, window: eatingWindow),
              gap,
            ],
            if (foods.isNotEmpty) ...[
              TrendsTopFoodsCard(
                foods: foods,
                distinct: distinctFoods(state.intakes),
              ),
              gap,
            ],
            if (!nutrients.isEmpty) ...[
              TrendsNutrientsCard(nutrients: nutrients, latestDay: latestDay),
              gap,
            ],
            _WaterTrendCard(
              today: today,
              waterByDay: state.waterByDay,
              goalMl: state.waterGoalMl,
              rangeDays: window,
              palette: palette,
              usesImperialUnits: state.usesImperialFoodUnits,
              goalMetDays: waterMet,
            ),
            gap,
            if (!activity.isEmpty) ...[
              TrendsActivityCard(
                summary: activity,
                today: today,
                windowDays: window,
              ),
              gap,
            ],
            _WeightCard(
              entries: state.weight,
              bodyWeightUnit: state.bodyWeightUnit,
              targetWeightKg: state.targetWeightKg,
              rangeDays: window,
              palette: palette,
            ),
            gap,
            TrendsFunFactsCard(
              entries: state.intakes.length,
              distinctFoods: distinctFoods(state.intakes),
              totalKcal: calories.totalKcal,
              biggestDay: calories.loggedDays >= 2 ? calories.highest : null,
              burnedKcal: activity.burnedKcal,
              waterMl: waterMl,
              usesImperialFoodUnits: state.usesImperialFoodUnits,
              bodyWeightKg: state.bodyWeightKg,
              bodyWeightUnit: state.bodyWeightUnit,
              today: today,
            ),
            ]),
          ],
        );
      },
    );
  }

  /// The run of on-track days ending today and the longest in the window,
  /// by the Diary calendar's colours, and this week's change in on-track
  /// days against the week before. No change is shown without a week
  /// before to compare with: a new user would see a large jump against 0.
  static ({int current, int longest, int weekDelta}) _streak(
    BuildContext context,
    TrendsLoaded state,
    DateTime today,
  ) {
    final errorColor = Theme.of(context).colorScheme.error;
    bool onTrack(TrackedDayEntity d) =>
        d.getCalendarDayRatingColor(context) != errorColor;
    final windowStart = DateTime(
      today.year,
      today.month,
      today.day - (state.windowDays - 1),
    );
    final weekStart = today.subtract(const Duration(days: 6));
    final onTrackDays = <DateTime>{
      for (final d in state.days)
        if (onTrack(d)) DateTime(d.day.year, d.day.month, d.day.day),
    };
    final stats = streakStats(onTrackDays, windowStart, today);
    final priorOnTrack = state.priorWeek.where(onTrack).length;
    final thisWeek = onTrackDays
        .where((day) => !day.isBefore(weekStart))
        .length;
    return (
      current: stats.current,
      longest: stats.longest,
      weekDelta: priorOnTrack > 0 ? thisWeek - priorOnTrack : 0,
    );
  }
}

class _RangeSelector extends StatelessWidget {
  final int rangeDays;
  const _RangeSelector({required this.rangeDays});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Semantics(
        identifier: 'trends-range-selector',
        child: SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: 7, label: Text('7d')),
            const ButtonSegment(value: 30, label: Text('30d')),
            const ButtonSegment(value: 90, label: Text('90d')),
            // 0 is the "All" sentinel; the bloc resolves it to the full span.
            ButtonSegment(value: 0, label: Text(S.of(context).allItemsLabel)),
          ],
          selected: {rangeDays},
          onSelectionChanged: (s) {
            // Other days, other charts: let them draw themselves again.
            Reveal.replay(ChartReveal.group);
            context
                .read<TrendsBloc>()
                .add(LoadTrendsEvent(rangeDays: s.first));
          },
        ),
      ),
    );
  }
}

class _WaterTrendCard extends StatelessWidget {
  final DateTime today;
  final Map<DateTime, int> waterByDay;
  final int goalMl;
  final int rangeDays;
  final AppPalette palette;
  final bool usesImperialUnits;
  final int goalMetDays;
  const _WaterTrendCard({
    required this.today,
    required this.waterByDay,
    required this.goalMl,
    required this.rangeDays,
    required this.palette,
    this.usesImperialUnits = false,
    this.goalMetDays = 0,
  });

  // #1306: plot, label and tooltip in fl oz with imperial food units, the way
  // the calorie card follows the energy unit (#1362).
  double _toUnit(num ml) =>
      usesImperialUnits ? UnitCalc.mlToFlOz(ml.toDouble()) : ml.toDouble();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final color = TrendsColors.of(context).water;
    final spots = <FlSpot>[];
    var sum = 0;
    var loggedDays = 0;
    for (int i = 0; i < rangeDays; i++) {
      final day = today.subtract(Duration(days: rangeDays - 1 - i));
      final ml = waterByDay[DateTime(day.year, day.month, day.day)] ?? 0;
      spots.add(FlSpot(i.toDouble(), _toUnit(ml)));
      if (ml > 0) {
        sum += ml;
        loggedDays++;
      }
    }
    final avgMl = loggedDays == 0 ? 0 : (sum / rangeDays).round();
    final goal = _toUnit(goalMl);
    final maxWater = spots.fold<double>(0, (m, s) => s.y > m ? s.y : m);
    final maxY = [maxWater, goal].reduce((a, b) => a > b ? a : b) * 1.15 + 1;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.water_drop_rounded,
            color: color,
            title: S.of(context).trendsWaterLabel,
            subtitle: goalMl > 0
                ? S.of(context).trendsWaterGoalDays(goalMetDays, rangeDays)
                : null,
            trailing: Text(
              usesImperialUnits
                  ? S.of(context).waterChipLabelFlOz(
                      _toUnit(avgMl).round(), goal.round())
                  : S.of(context).waterChipLabel(avgMl, goalMl),
              style: text.bodySmall?.copyWith(
                  color: palette.textMuted, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: Dimens.spacing20),
          Semantics(
            label: S.of(context).trendsWaterLabel,
            child: SizedBox(
              height: 140,
              child: ChartReveal(id: 'water', entrance: ChartEntrance.draw, child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: (rangeDays - 1).toDouble(),
                  minY: 0,
                  maxY: maxY,
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(show: false),
                  titlesData: const FlTitlesData(show: false),
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipItems: (spots) => [
                        for (final s in spots)
                          LineTooltipItem(
                            s.y.round().toString(),
                            text.labelMedium ?? const TextStyle(),
                          ),
                      ],
                    ),
                  ),
                  extraLinesData: goalMl <= 0
                      ? const ExtraLinesData()
                      : ExtraLinesData(horizontalLines: [
                          HorizontalLine(
                            y: goal,
                            color: palette.textMuted,
                            strokeWidth: 1.2,
                            dashArray: const [6, 4],
                          ),
                        ]),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: color,
                      barWidth: 3,
                      dotData: FlDotData(show: rangeDays <= 7),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            color.withValues(alpha: 0.35),
                            color.withValues(alpha: 0.02),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              )),
            ),
          ),
        ],
      ),
    );
  }
}

class _WeightCard extends StatelessWidget {
  final List<WeightLogEntity> entries;
  final BodyWeightUnit bodyWeightUnit;
  final double? targetWeightKg;
  final int rangeDays;
  final AppPalette palette;
  const _WeightCard({
    required this.entries,
    required this.bodyWeightUnit,
    required this.targetWeightKg,
    required this.rangeDays,
    required this.palette,
  });

  /// The days the chart looks back on. Never fewer than the weight history
  /// starts with: hardly anyone gets on the scales as often as they eat, and
  /// a week of it is a dot or two.
  int get _days => math.max(rangeDays, 30);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final projection = weightProjection(
      [for (final e in entries) (date: e.date, kg: e.weightKg)],
      targetWeightKg,
    );
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TrendsCardHeader(
                  icon: Icons.monitor_weight_rounded,
                  color: TrendsColors.of(context).purple,
                  title: S.of(context).weightHistoryWeightLabel,
                  subtitle: _changeLabel(context),
                ),
              ),
              Semantics(
                identifier: 'trends-log-weight',
                // Tight bounds: without this the node inherits the whole
                // card's box (the container gotcha) and coordinate taps miss.
                container: true,
                child: IconButton(
                  tooltip: S.of(context).weightHistoryAddEntry,
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => _logWeight(context),
                ),
              ),
            ],
          ),
          if (projection != null)
            Text(
              _projectionLabel(context, projection),
              style: text.bodySmall?.copyWith(color: palette.textMuted),
            ),
          const SizedBox(height: Dimens.spacing12),
          ChartReveal(id: 'weight', entrance: ChartEntrance.draw, child: WeightTrendChart(
            entries: entries,
            bodyWeightUnit: bodyWeightUnit,
            targetWeightKg: targetWeightKg,
            windowDays: _days,
          )),
        ],
      ),
    );
  }

  /// How much the weight changed over the window, from the first reading
  /// in it to the latest; null with fewer than two readings.
  String? _changeLabel(BuildContext context) {
    final now = DateTime.now();
    final days = WeightTrendChart.daysToShow(entries, _days);
    final start = DateTime(now.year, now.month, now.day - (days - 1));
    final shown = [
      for (final e in entries)
        if (!e.date.isBefore(start)) e,
    ];
    if (shown.length < 2) return null;
    final kg = shown.last.weightKg - shown.first.weightKg;
    final String change;
    switch (bodyWeightUnit) {
      case BodyWeightUnit.kg:
        change = '${kg >= 0 ? '+' : ''}${kg.toStringAsFixed(1)} '
            '${S.of(context).kgLabel}';
      case BodyWeightUnit.lb:
        final lb = kg * 2.20462;
        change = '${lb >= 0 ? '+' : ''}${lb.toStringAsFixed(1)} '
            '${S.of(context).lbsLabel}';
      case BodyWeightUnit.st:
        final st = kg * 2.20462 / 14;
        change = '${st >= 0 ? '+' : ''}${st.toStringAsFixed(2)} '
            '${S.of(context).stLabel}';
    }
    if (days == rangeDays) return S.of(context).trendsWeightChange(change);
    final locale = Localizations.localeOf(context).toLanguageTag();
    return S.of(context).trendsWeightChangeSince(
          change,
          DateFormat.MMMd(locale).format(shown.first.date),
        );
  }

  /// One-line weight outlook: the weekly rate of change (in the user's unit),
  /// plus a rough number of weeks to the target when one is set and the trend
  /// is heading toward it.
  String _projectionLabel(
    BuildContext context,
    ({double ratePerWeek, int? weeksToTarget}) projection,
  ) {
    final String rateStr;
    switch (bodyWeightUnit) {
      case BodyWeightUnit.kg:
        final rate = projection.ratePerWeek;
        final sign = rate >= 0 ? '+' : '';
        rateStr = '$sign${rate.toStringAsFixed(1)} ${S.of(context).kgLabel}';
      case BodyWeightUnit.lb:
        final rate = projection.ratePerWeek * 2.20462;
        final sign = rate >= 0 ? '+' : '';
        rateStr = '$sign${rate.toStringAsFixed(1)} ${S.of(context).lbsLabel}';
      case BodyWeightUnit.st:
        // Decimal stones for rate display.
        final rate = projection.ratePerWeek * 2.20462 / 14;
        final sign = rate >= 0 ? '+' : '';
        rateStr = '$sign${rate.toStringAsFixed(2)} ${S.of(context).stLabel}';
    }
    var label = '$rateStr${S.of(context).trendsPerWeekSuffix}';
    if (projection.weeksToTarget != null) {
      label += ' · ~${projection.weeksToTarget} '
          '${S.of(context).trendsWeeksToGoalLabel}';
    }
    return label;
  }

  /// Logs a weight entry from the trends view, reusing the same dialog and
  /// persistence path as the home weight chip, then reloads the trend so the
  /// chart reflects the new point. Keeping weight editable here means it no
  /// longer lives only behind the home widget.
  Future<void> _logWeight(BuildContext context) async {
    final trendsBloc = context.read<TrendsBloc>();
    final rangeDays = trendsBloc.state is TrendsLoaded
        ? (trendsBloc.state as TrendsLoaded).rangeDays
        : 7;
    final user = await locator<GetUserUsecase>().getUserData();
    if (!context.mounted) return;
    final entered = await showDialog<({double weight, DateTime date})>(
      context: context,
      builder: (_) => SetWeightDialog(
        initialKg: user.weightKG,
        unit: bodyWeightUnit,
        allowDateSelection: true,
      ),
    );
    if (entered == null) return;
    // The dialog now always returns kg in the weight slot.
    final kg = entered.weight;
    final d = entered.date;
    await locator<AddWeightLogUsecase>().addEntry(
      WeightLogEntity(
        date: DateTime(d.year, d.month, d.day),
        weightKg: kg,
      ),
    );
    final updated = await locator<GetUserUsecase>().getUserData();
    await locator<ProfileBloc>().updateUser(updated);
    if (context.mounted) {
      trendsBloc.add(LoadTrendsEvent(rangeDays: rangeDays));
    }
  }
}
