import 'dart:math' as math;

import 'package:auto_size_text/auto_size_text.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/daily_nutrient_panel.dart';
import 'package:opennutritracker/features/trends/presentation/trends_insights.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// The Trends page's colours: the app's accent and macro colours, plus a
/// few of its own for water, activity and meals, each tuned for light and
/// dark.
class TrendsColors {
  final AppPalette palette;
  final Color accent;
  final Color water;
  final Color activity;
  final Color purple;
  final Color pink;
  final Color gold;

  const TrendsColors._({
    required this.palette,
    required this.accent,
    required this.water,
    required this.activity,
    required this.purple,
    required this.pink,
    required this.gold,
  });

  factory TrendsColors.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return TrendsColors._(
      palette: dark ? AppPalette.dark : AppPalette.light,
      accent: Theme.of(context).colorScheme.primary,
      water: dark ? const Color(0xFF6AA8F5) : const Color(0xFF2F7BD9),
      activity: dark ? const Color(0xFFFF9A5A) : const Color(0xFFDB6420),
      purple: dark ? const Color(0xFFA98BFF) : const Color(0xFF7356D1),
      pink: dark ? const Color(0xFFF07AB4) : const Color(0xFFC93D7E),
      gold: dark ? const Color(0xFFF2C94C) : const Color(0xFFB98A00),
    );
  }

  Color get carbs => palette.carbs;
  Color get fat => palette.fat;
  Color get protein => palette.protein;
  Color get muted => palette.textMuted;
  Color get track => palette.surfaceMuted;

  Color meal(IntakeTypeEntity type) => switch (type) {
    IntakeTypeEntity.breakfast => carbs,
    IntakeTypeEntity.lunch => accent,
    IntakeTypeEntity.dinner => purple,
    IntakeTypeEntity.snack => pink,
  };

  Color rating(DayRating rating) => switch (rating) {
    DayRating.none => track,
    DayRating.onTarget => accent,
    DayRating.under => carbs,
    DayRating.over => fat,
  };
}

/// Eases a Trends card in, fading and rising a little, the first time it
/// is shown in this run of the app; later builds (scrolling back, a new
/// range) show it at once. The first few cards follow each other.
class TrendsAppear extends StatefulWidget {
  final int order;
  final Widget child;

  const TrendsAppear({super.key, required this.order, required this.child});

  /// The kinds of card already shown.
  static final Set<Type> _shown = {};

  /// Wraps every card in [children] (not the spacers), in order.
  static List<Widget> wrapAll(List<Widget> children) {
    var order = 0;
    return [
      for (final child in children)
        if (child is SizedBox)
          child
        else
          TrendsAppear(order: order++, child: child),
    ];
  }

  @override
  State<TrendsAppear> createState() => _TrendsAppearState();
}

class _TrendsAppearState extends State<TrendsAppear>
    with SingleTickerProviderStateMixin {
  static const _length = Duration(milliseconds: 320);

  /// The cards on the first screen start one after another.
  static const _step = Duration(milliseconds: 50);

  AnimationController? _controller;
  Animation<double>? _curve;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final type = widget.child.runtimeType;
    if (TrendsAppear._shown.contains(type) ||
        MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    TrendsAppear._shown.add(type);
    final delay = _step * (widget.order < 5 ? widget.order : 0);
    final total = _length + delay;
    final controller = AnimationController(vsync: this, duration: total);
    _controller = controller;
    _curve = CurvedAnimation(
      parent: controller,
      curve: Interval(
        delay.inMicroseconds / total.inMicroseconds,
        1,
        curve: Curves.easeOutCubic,
      ),
    );
    controller.forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    if (curve == null) return widget.child;
    return FadeTransition(
      opacity: curve,
      alwaysIncludeSemantics: true,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.06),
          end: Offset.zero,
        ).animate(curve),
        child: widget.child,
      ),
    );
  }
}

/// A card's title row: a tinted icon, the title and an optional value.
class TrendsCardHeader extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  const TrendsCardHeader({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = TrendsColors.of(context).muted;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(Dimens.spacing8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.16),
            borderRadius: Dimens.borderRadiusS,
          ),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(width: Dimens.spacing12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AutoSizeText(
                title,
                style: text.titleMedium,
                maxLines: 1,
                minFontSize: 12,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: muted),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: Dimens.spacing8),
          trailing!,
        ],
      ],
    );
  }
}

/// A figure with its label underneath, tinted.
class _Stat extends StatelessWidget {
  final String value;
  final String label;
  final Color color;

  const _Stat({required this.value, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Dimens.spacing8,
        vertical: Dimens.spacing12,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: Dimens.borderRadiusS,
      ),
      child: Column(
        children: [
          AutoSizeText(
            value,
            maxLines: 1,
            minFontSize: 10,
            style: text.titleMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          AutoSizeText(
            label,
            maxLines: 1,
            minFontSize: 9,
            textAlign: TextAlign.center,
            style: text.labelSmall?.copyWith(
              color: TrendsColors.of(context).muted,
            ),
          ),
        ],
      ),
    );
  }
}

Widget _statRow(List<Widget> stats) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (var i = 0; i < stats.length; i++) ...[
      if (i > 0) const SizedBox(width: Dimens.spacing8),
      Expanded(child: stats[i]),
    ],
  ],
);

String _shortDate(BuildContext context, DateTime day) => DateFormat.MMMEd(
  Localizations.localeOf(context).toLanguageTag(),
).format(day);

String _clock(BuildContext context, int minute) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

String _number(BuildContext context, double value, {int digits = 0}) =>
    NumberFormat.decimalPatternDigits(
      locale: Localizations.localeOf(context).toString(),
      decimalDigits: digits,
    ).format(value);

/// The top of the page: the streak and the window's headline figures, on
/// a gradient of the accent colour.
class TrendsHeroCard extends StatelessWidget {
  final int rangeDays;
  final int currentStreak;
  final int bestStreak;
  final int weekDelta;
  final CalorieSummary calories;

  const TrendsHeroCard({
    super.key,
    required this.rangeDays,
    required this.currentStreak,
    required this.bestStreak,
    required this.weekDelta,
    required this.calories,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final start = colors.accent;
    final end = Color.lerp(colors.accent, colors.water, 0.6)!;
    final ink = AppPalette.readableOn(Color.lerp(start, end, 0.5)!);
    final soft = ink.withValues(alpha: 0.78);
    final onTrack = calories.onTargetDays;
    return Semantics(
      identifier: 'trends-summary',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(Dimens.spacing20),
        decoration: BoxDecoration(
          borderRadius: Dimens.borderRadiusL,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [start, end],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              rangeDays == 0
                  ? s.trendsSummaryAllTime
                  : s.trendsSummaryLastDays(rangeDays),
              style: text.labelLarge?.copyWith(
                color: soft,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: Dimens.spacing12),
            Row(
              children: [
                Icon(Icons.local_fire_department_rounded, color: ink, size: 36),
                const SizedBox(width: Dimens.spacing8),
                Text(
                  '$currentStreak',
                  style: text.displaySmall?.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.trendsDayStreakLabel,
                        style: text.titleSmall?.copyWith(color: ink),
                      ),
                      Text(
                        '${s.trendsBestStreakLabel} $bestStreak',
                        style: text.bodySmall?.copyWith(color: soft),
                      ),
                    ],
                  ),
                ),
                if (weekDelta != 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Dimens.spacing8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ink.withValues(alpha: 0.16),
                      borderRadius: Dimens.borderRadiusS,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          weekDelta > 0
                              ? Icons.arrow_upward_rounded
                              : Icons.arrow_downward_rounded,
                          color: ink,
                          size: 16,
                        ),
                        Text(
                          '${weekDelta.abs()}',
                          style: text.labelMedium?.copyWith(color: ink),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Dimens.spacing16),
            Row(
              children: [
                for (final (value, label) in [
                  (
                    calories.loggedDays == 0
                        ? '–'
                        : EnergyDisplay.formatWithUnit(
                            context,
                            calories.averageKcal,
                          ),
                    s.trendsAveragePerDayLabel,
                  ),
                  (
                    '${calories.loggedDays}/${calories.windowDays}',
                    s.trendsLoggedDaysLabel,
                  ),
                  ('$onTrack', s.trendsOnTrackDaysLabel),
                ]) ...[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AutoSizeText(
                          value,
                          maxLines: 1,
                          minFontSize: 11,
                          style: text.titleLarge?.copyWith(
                            color: ink,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        AutoSizeText(
                          label,
                          maxLines: 1,
                          minFontSize: 9,
                          style: text.labelSmall?.copyWith(color: soft),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Every day of the window as a coloured square, as the Diary calendar
/// rates it.
class TrendsDayMapCard extends StatelessWidget {
  /// Days shown at most: about four months.
  static const maxDays = 119;

  final List<TrackedDayEntity> days;
  final DateTime today;
  final int windowDays;

  const TrendsDayMapCard({
    super.key,
    required this.days,
    required this.today,
    required this.windowDays,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final byDay = {
      for (final d in days) DateTime(d.day.year, d.day.month, d.day.day): d,
    };
    final shown = windowDaysEnding(today, math.min(windowDays, maxDays));
    final big = shown.length <= 7;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.calendar_view_month_rounded,
            color: colors.accent,
            title: s.trendsDayMapTitle,
          ),
          const SizedBox(height: Dimens.spacing16),
          if (big)
            Row(
              children: [
                for (final day in shown)
                  Expanded(
                    child: Column(
                      children: [
                        _square(colors, byDay[day], 34),
                        const SizedBox(height: 4),
                        Text(
                          DateFormat.E(locale).format(day),
                          style: text.labelSmall?.copyWith(color: colors.muted),
                        ),
                      ],
                    ),
                  ),
              ],
            )
          else
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final day in shown) _square(colors, byDay[day], 14),
              ],
            ),
          const SizedBox(height: Dimens.spacing12),
          Wrap(
            spacing: Dimens.spacing12,
            runSpacing: 4,
            children: [
              for (final (rating, label) in [
                (DayRating.onTarget, s.trendsDayMapOnTrack),
                (DayRating.over, s.trendsDayMapOver),
                (DayRating.under, s.trendsDayMapUnder),
                (DayRating.none, s.trendsDayMapNone),
              ])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: colors.rating(rating),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: text.labelSmall?.copyWith(color: colors.muted),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _square(TrendsColors colors, TrackedDayEntity? day, double size) =>
      Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: colors.rating(rateDay(day)),
          borderRadius: BorderRadius.circular(size / 4),
        ),
      );
}

/// What the window's data suggests, as a few short, tinted hints.
class TrendsHintsCard extends StatelessWidget {
  final List<TrendsHint> hints;

  const TrendsHintsCard({super.key, required this.hints});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.lightbulb_rounded,
            color: colors.gold,
            title: s.trendsHintsTitle,
          ),
          for (final hint in hints) ...[
            const SizedBox(height: Dimens.spacing12),
            Builder(
              builder: (context) {
                final (icon, color, title, body) = _describe(
                  context,
                  colors,
                  hint,
                );
                return Container(
                  padding: const EdgeInsets.all(Dimens.spacing12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.10),
                    borderRadius: Dimens.borderRadiusS,
                    border: Border(left: BorderSide(color: color, width: 4)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, color: color, size: 22),
                      const SizedBox(width: Dimens.spacing12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: text.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              body,
                              style: text.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  static (IconData, Color, String, String) _describe(
    BuildContext context,
    TrendsColors colors,
    TrendsHint hint,
  ) {
    final s = S.of(context);
    String energy(double kcal) => EnergyDisplay.formatWithUnit(context, kcal);
    return switch (hint) {
      OverGoalHint(:final over, :final logged) => (
        Icons.trending_up_rounded,
        colors.fat,
        s.trendsHintOverGoalTitle(over, logged),
        s.trendsHintOverGoalBody,
      ),
      ProteinHint(:final gramsPerKg) => (
        Icons.fitness_center_rounded,
        colors.protein,
        s.trendsHintProteinTitle(_number(context, gramsPerKg, digits: 1)),
        hint.low ? s.trendsHintProteinLowBody : s.trendsHintProteinGoodBody,
      ),
      WeekendHint(:final kcal) => (
        Icons.weekend_rounded,
        colors.purple,
        kcal > 0
            ? s.trendsHintWeekendMoreTitle(energy(kcal))
            : s.trendsHintWeekendLessTitle(energy(-kcal)),
        kcal > 0 ? s.trendsHintWeekendMoreBody : s.trendsHintWeekendLessBody,
      ),
      FiberHint(:final grams) => (
        Icons.grass_rounded,
        colors.accent,
        s.trendsHintFiberTitle(_number(context, grams)),
        s.trendsHintFiberBody,
      ),
      LateEatingHint(:final minute) => (
        Icons.nights_stay_rounded,
        colors.purple,
        s.trendsHintLateTitle(_clock(context, minute)),
        s.trendsHintLateBody,
      ),
      WaterHint(:final met, :final window) => (
        Icons.water_drop_rounded,
        colors.water,
        s.trendsHintWaterTitle(met, window),
        s.trendsHintWaterBody,
      ),
      LoggingGapsHint(:final logged, :final window) => (
        Icons.edit_calendar_rounded,
        colors.carbs,
        s.trendsHintLoggingTitle(logged, window),
        s.trendsHintLoggingBody,
      ),
      LoggingPerfectHint(:final days) => (
        Icons.emoji_events_rounded,
        colors.gold,
        s.trendsHintPerfectTitle,
        s.trendsHintPerfectBody(days),
      ),
      ActiveHint(:final days, :final window) => (
        Icons.directions_run_rounded,
        colors.activity,
        s.trendsHintActiveTitle(days, window),
        s.trendsHintActiveBody,
      ),
    };
  }
}

/// Calories per day as bars coloured by how the day went, the goal as a
/// dashed line, and the window's figures underneath.
class TrendsCaloriesCard extends StatelessWidget {
  final List<TrackedDayEntity> days;
  final DateTime today;
  final int windowDays;
  final CalorieSummary summary;

  const TrendsCaloriesCard({
    super.key,
    required this.days,
    required this.today,
    required this.windowDays,
    required this.summary,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final byDay = {
      for (final d in days) DateTime(d.day.year, d.day.month, d.day.day): d,
    };
    final window = windowDaysEnding(today, windowDays);
    // In the user's energy unit up front (#1362): bars, goal line and
    // tooltip all read in kcal or kJ.
    final values = [
      for (final day in window)
        EnergyDisplay.convert(context, byDay[day]?.caloriesTracked ?? 0),
    ];
    final goal = EnergyDisplay.convert(context, summary.averageGoalKcal);
    final maxY = math.max(values.fold(0.0, math.max), goal) * 1.15 + 1;
    final barWidth = (260 / window.length).clamp(2.0, 18.0);
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.local_fire_department_rounded,
            color: colors.fat,
            title: s.trendsCaloriesLabel,
            subtitle: summary.averageGoalKcal > 0
                ? s.trendsGoalLine(
                    EnergyDisplay.formatWithUnit(
                      context,
                      summary.averageGoalKcal,
                    ),
                  )
                : null,
          ),
          const SizedBox(height: Dimens.spacing20),
          Semantics(
            label: s.trendsCaloriesLabel,
            child: SizedBox(
              height: 150,
              child: BarChart(
                BarChartData(
                  minY: 0,
                  maxY: maxY,
                  alignment: BarChartAlignment.spaceAround,
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    leftTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    topTitles: const AxisTitles(),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: window.length <= 7,
                        reservedSize: 22,
                        getTitlesWidget: (value, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text(
                            DateFormat.E(
                              Localizations.localeOf(context).toLanguageTag(),
                            ).format(window[value.toInt()]),
                            style: text.labelSmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipItem: (group, groupIndex, rod, rodIndex) =>
                          BarTooltipItem(
                            '${_shortDate(context, window[group.x])}\n'
                            '${rod.toY.round()}',
                            text.labelMedium ?? const TextStyle(),
                          ),
                    ),
                  ),
                  extraLinesData: goal <= 0
                      ? const ExtraLinesData()
                      : ExtraLinesData(
                          horizontalLines: [
                            HorizontalLine(
                              y: goal,
                              color: colors.muted,
                              strokeWidth: 1.2,
                              dashArray: const [6, 4],
                            ),
                          ],
                        ),
                  barGroups: [
                    for (var i = 0; i < window.length; i++)
                      BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: values[i],
                            width: barWidth,
                            color: colors.rating(rateDay(byDay[window[i]])),
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(barWidth / 2),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (summary.loggedDays > 0) ...[
            const SizedBox(height: Dimens.spacing16),
            _statRow([
              _Stat(
                value: EnergyDisplay.formatValue(context, summary.averageKcal),
                label: s.trendsAverageLabel,
                color: colors.accent,
              ),
              _Stat(
                value: EnergyDisplay.formatValue(
                  context,
                  summary.highest!.kcal,
                ),
                label: s.trendsHighestLabel,
                color: colors.fat,
              ),
              _Stat(
                value: EnergyDisplay.formatValue(context, summary.lowest!.kcal),
                label: s.trendsLowestLabel,
                color: colors.water,
              ),
              _Stat(
                value: '${summary.aboveGoalDays}',
                label: s.trendsAboveGoalLabel,
                color: colors.carbs,
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

/// Average calories per weekday: which days run high.
class TrendsWeekdayCard extends StatelessWidget {
  final List<double?> averages;

  const TrendsWeekdayCard({super.key, required this.averages});

  /// Worth a card once at least three weekdays have a logged day.
  static bool worthShowing(List<double?> averages) =>
      averages.whereType<double>().length >= 3;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context).toLanguageTag();
    // A Monday to name the days by.
    final monday = DateTime(2024, 1, 1);
    final present = averages.whereType<double>().toList();
    final overall = present.reduce((a, b) => a + b) / present.length;
    final top = averages.indexOf(present.reduce(math.max));
    final maxY = EnergyDisplay.convert(context, present.reduce(math.max)) * 1.2;
    final dayNames = [
      for (var i = 0; i < 7; i++)
        DateFormat.E(locale).format(monday.add(Duration(days: i))),
    ];
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.view_week_rounded,
            color: colors.purple,
            title: s.trendsWeekdayTitle,
            subtitle: s.trendsWeekdayTop(
              DateFormat.EEEE(locale).format(monday.add(Duration(days: top))),
              EnergyDisplay.formatWithUnit(context, averages[top]! - overall),
            ),
          ),
          const SizedBox(height: Dimens.spacing20),
          SizedBox(
            height: 130,
            child: BarChart(
              BarChartData(
                minY: 0,
                maxY: maxY,
                alignment: BarChartAlignment.spaceAround,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, groupIndex, rod, rodIndex) =>
                        BarTooltipItem(
                          '${rod.toY.round()}',
                          text.labelMedium ?? const TextStyle(),
                        ),
                  ),
                ),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  topTitles: const AxisTitles(),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (value, meta) => SideTitleWidget(
                        meta: meta,
                        child: Text(
                          dayNames[value.toInt()],
                          style: text.labelSmall?.copyWith(
                            color: value.toInt() == top
                                ? colors.purple
                                : colors.muted,
                            fontWeight: value.toInt() == top
                                ? FontWeight.w800
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < 7; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: EnergyDisplay.convert(context, averages[i] ?? 0),
                          width: 18,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(6),
                          ),
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: i == top
                                ? [colors.purple, colors.pink]
                                : [
                                    colors.purple.withValues(alpha: 0.35),
                                    colors.purple.withValues(alpha: 0.6),
                                  ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A donut with a legend beside it.
class _Donut extends StatelessWidget {
  final List<(String label, double value, Color color, String detail)> parts;
  final String centre;
  final String centreLabel;

  const _Donut({
    required this.parts,
    required this.centre,
    required this.centreLabel,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = TrendsColors.of(context).muted;
    final total = parts.fold(0.0, (sum, p) => sum + p.$2);
    return Row(
      children: [
        SizedBox(
          width: 130,
          height: 130,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  startDegreeOffset: -90,
                  sectionsSpace: 2,
                  centerSpaceRadius: 42,
                  sections: [
                    for (final (_, value, color, _) in parts)
                      if (value > 0)
                        PieChartSectionData(
                          value: value,
                          color: color,
                          radius: 20,
                          showTitle: false,
                        ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 76,
                    child: AutoSizeText(
                      centre,
                      maxLines: 1,
                      minFontSize: 9,
                      textAlign: TextAlign.center,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 76,
                    child: AutoSizeText(
                      centreLabel,
                      maxLines: 1,
                      minFontSize: 8,
                      textAlign: TextAlign.center,
                      style: text.labelSmall?.copyWith(color: muted),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: Dimens.spacing16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (label, value, color, detail) in parts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: Dimens.spacing8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$label · ${total <= 0 ? 0 : (value / total * 100).round()} %',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelSmall?.copyWith(color: muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

String _capitalized(String word) =>
    word.isEmpty ? word : word[0].toUpperCase() + word.substring(1);

/// Average macros a logged day: the energy split as a donut, then each
/// macro against its goal.
class TrendsMacrosCard extends StatelessWidget {
  final MacroAverages macros;
  final double? bodyWeightKg;

  const TrendsMacrosCard({
    super.key,
    required this.macros,
    required this.bodyWeightKg,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final share = macros.energyShare;
    final goal = macros.goalShare;
    String goalPct(double f) => '${(f * 100).round()} %';
    final rows = [
      (s.carbsLabel, macros.carbs, macros.carbsGoal, colors.carbs, goal.carbs),
      (s.fatLabel, macros.fat, macros.fatGoal, colors.fat, goal.fat),
      (
        s.proteinLabel,
        macros.protein,
        macros.proteinGoal,
        colors.protein,
        goal.protein,
      ),
    ];
    final energy = macros.carbs * 4 + macros.fat * 9 + macros.protein * 4;
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.donut_large_rounded,
            color: colors.carbs,
            title: s.trendsDailyAverageLabel,
            subtitle: s.trendsEnergySplitSubtitle,
          ),
          if (!macros.isEmpty) ...[
            const SizedBox(height: Dimens.spacing16),
            _Donut(
              centre: EnergyDisplay.formatValue(context, energy),
              centreLabel: s.trendsPerDayLabel,
              parts: [
                (
                  _capitalized(s.carbsLabel),
                  share.carbs,
                  colors.carbs,
                  s.trendsGoalShare(goalPct(goal.carbs)),
                ),
                (
                  _capitalized(s.fatLabel),
                  share.fat,
                  colors.fat,
                  s.trendsGoalShare(goalPct(goal.fat)),
                ),
                (
                  _capitalized(s.proteinLabel),
                  share.protein,
                  colors.protein,
                  s.trendsGoalShare(goalPct(goal.protein)),
                ),
              ],
            ),
          ],
          const SizedBox(height: Dimens.spacing16),
          for (final (label, intake, target, color, _) in rows) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    _capitalized(label),
                    style: text.labelMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                Text(
                  '${intake.toInt()} / ${target.toInt()} g',
                  style: text.bodySmall?.copyWith(
                    color: colors.palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: target <= 0 ? 0 : (intake / target).clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: colors.track,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: Dimens.spacing12),
          ],
          if (bodyWeightKg != null && macros.protein > 0)
            Text(
              s.trendsProteinPerKg(
                _number(context, macros.protein / bodyWeightKg!, digits: 1),
              ),
              style: text.bodySmall?.copyWith(color: colors.protein),
            ),
        ],
      ),
    );
  }
}

/// Calories per meal as a donut, and the time of the day's first and last
/// entries.
class TrendsMealsCard extends StatelessWidget {
  final Map<IntakeTypeEntity, double> totals;
  final ({int firstMinute, int lastMinute, int days})? window;

  const TrendsMealsCard({
    super.key,
    required this.totals,
    required this.window,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final all = totals.values.fold(0.0, (sum, v) => sum + v);
    final top = totals.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    final w = window;
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.restaurant_rounded,
            color: colors.purple,
            title: s.trendsMealsTitle,
            subtitle: s.trendsMealsTop(
              AddMealExtension.fromIntakeTypeEntity(top).getTypeName(context),
            ),
          ),
          const SizedBox(height: Dimens.spacing16),
          _Donut(
            centre: EnergyDisplay.formatValue(context, all),
            centreLabel: s.trendsInTotalLabel,
            parts: [
              for (final type in IntakeTypeEntity.values)
                (
                  AddMealExtension.fromIntakeTypeEntity(
                    type,
                  ).getTypeName(context),
                  totals[type]!,
                  colors.meal(type),
                  EnergyDisplay.formatWithUnit(context, totals[type]!),
                ),
            ],
          ),
          if (w != null) ...[
            const SizedBox(height: Dimens.spacing16),
            _WindowBar(window: w, colors: colors),
            const SizedBox(height: Dimens.spacing8),
            Text(
              s.trendsLoggingWindowLine(
                _clock(context, w.firstMinute),
                _clock(context, w.lastMinute),
                _number(
                  context,
                  ((w.lastMinute - w.firstMinute) % 1440) / 60,
                  digits: 1,
                ),
              ),
              style: text.labelMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            Text(
              s.trendsLoggingWindowNote,
              style: text.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ],
      ),
    );
  }
}

/// The day from midnight to midnight, the eating window highlighted.
class _WindowBar extends StatelessWidget {
  final ({int firstMinute, int lastMinute, int days}) window;
  final TrendsColors colors;

  const _WindowBar({required this.window, required this.colors});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final first = window.firstMinute / 1440;
    final last = window.lastMinute / 1440;
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final segments = last >= first
                ? [(first, last)]
                : [(0.0, last), (first, 1.0)];
            return SizedBox(
              height: 14,
              child: Stack(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: colors.track,
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  for (final (from, to) in segments)
                    Positioned(
                      left: width * from,
                      width: math.max(4, width * (to - from)),
                      top: 0,
                      bottom: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(7),
                          gradient: LinearGradient(
                            colors: [colors.carbs, colors.purple],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final hour in [0, 6, 12, 18, 24])
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    MediaQuery.alwaysUse24HourFormatOf(context)
                        ? '$hour'
                        : DateFormat.j(
                            Localizations.localeOf(context).toLanguageTag(),
                          ).format(DateTime(2024, 1, 1, hour % 24)),
                    style: text.labelSmall?.copyWith(color: colors.muted),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The foods logged most often, each with a bar as long as its count.
class TrendsTopFoodsCard extends StatelessWidget {
  final List<FoodCount> foods;
  final int distinct;

  const TrendsTopFoodsCard({
    super.key,
    required this.foods,
    required this.distinct,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final most = foods.first.count;
    final barColors = [
      colors.accent,
      colors.water,
      colors.purple,
      colors.pink,
      colors.carbs,
    ];
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.favorite_rounded,
            color: colors.pink,
            title: s.trendsTopFoodsTitle,
            subtitle: s.trendsDistinctFoods(distinct),
          ),
          const SizedBox(height: Dimens.spacing12),
          for (var i = 0; i < foods.length; i++) ...[
            Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${i + 1}',
                    style: text.titleSmall?.copyWith(
                      color: barColors[i % barColors.length],
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    foods[i].name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelLarge,
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                Text(
                  s.trendsTimesLogged(foods[i].count),
                  style: text.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 22),
              child: Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: foods[i].count / most,
                        minHeight: 6,
                        backgroundColor: colors.track,
                        valueColor: AlwaysStoppedAnimation(
                          barColors[i % barColors.length],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: Dimens.spacing8),
                  Text(
                    EnergyDisplay.formatWithUnit(context, foods[i].kcal),
                    style: text.labelSmall?.copyWith(color: colors.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Dimens.spacing8),
          ],
        ],
      ),
    );
  }
}

/// Fibre, sugar, saturated fat and salt a day against their references.
class TrendsNutrientsCard extends StatelessWidget {
  final NutrientAverages nutrients;

  /// The latest tracked day, for the user's own nutrient goals.
  final TrackedDayEntity? latestDay;

  const TrendsNutrientsCard({
    super.key,
    required this.nutrients,
    required this.latestDay,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final rows = [
      if (nutrients.hasFiber)
        (
          s.fiberLabel,
          nutrients.fiberG,
          latestDay?.fibreGoal ?? DailyNutrientPanel.defaultFibreRefG,
          'g',
          colors.accent,
          true,
        ),
      if (nutrients.hasSugar)
        (
          s.sugarLabel,
          nutrients.sugarG,
          DailyNutrientPanel.resolveSugarsReference(latestDay),
          'g',
          colors.pink,
          false,
        ),
      if (nutrients.hasSaturatedFat)
        (
          s.saturatedFatLabel,
          nutrients.saturatedFatG,
          DailyNutrientPanel.resolveSatFatReference(latestDay),
          'g',
          colors.fat,
          false,
        ),
      if (nutrients.hasSodium)
        (
          s.sodiumLabel,
          nutrients.sodiumMg,
          DailyNutrientPanel.resolveSodiumReference(latestDay),
          'mg',
          colors.water,
          false,
        ),
    ];
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.eco_rounded,
            color: colors.accent,
            title: s.trendsNutrientsTitle,
            subtitle: s.trendsNutrientsNote,
          ),
          const SizedBox(height: Dimens.spacing16),
          for (final (label, value, reference, unit, color, aimHigh)
              in rows) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    _capitalized(label),
                    style: text.labelMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(
                  aimHigh
                      ? (value >= reference
                            ? Icons.check_circle_rounded
                            : Icons.arrow_upward_rounded)
                      : (value <= reference
                            ? Icons.check_circle_rounded
                            : Icons.arrow_downward_rounded),
                  size: 14,
                  color: color,
                ),
                const SizedBox(width: 4),
                Text(
                  '${_number(context, value)} / '
                  '${_number(context, reference)} $unit',
                  style: text.bodySmall?.copyWith(
                    color: colors.palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: reference <= 0 ? 0 : (value / reference).clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: colors.track,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: Dimens.spacing12),
          ],
        ],
      ),
    );
  }
}

/// Energy burned per day, and the window's activity figures.
class TrendsActivityCard extends StatelessWidget {
  final ActivitySummary summary;
  final DateTime today;
  final int windowDays;

  const TrendsActivityCard({
    super.key,
    required this.summary,
    required this.today,
    required this.windowDays,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final window = windowDaysEnding(today, windowDays);
    final values = [
      for (final day in window)
        EnergyDisplay.convert(context, summary.burnedByDay[day] ?? 0),
    ];
    final maxY = values.fold(0.0, math.max) * 1.2 + 1;
    final barWidth = (260 / window.length).clamp(2.0, 18.0);
    final favourite = summary.favourite;
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrendsCardHeader(
            icon: Icons.directions_run_rounded,
            color: colors.activity,
            title: s.activityLabel,
            subtitle: favourite == null
                ? null
                : s.trendsFavouriteActivity(
                    favourite.physicalActivityEntity.getName(context),
                    summary.favouriteCount,
                  ),
          ),
          const SizedBox(height: Dimens.spacing20),
          SizedBox(
            height: 110,
            child: BarChart(
              BarChartData(
                minY: 0,
                maxY: maxY,
                alignment: BarChartAlignment.spaceAround,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                titlesData: const FlTitlesData(show: false),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, groupIndex, rod, rodIndex) =>
                        BarTooltipItem(
                          '${_shortDate(context, window[group.x])}\n'
                          '${rod.toY.round()}',
                          text.labelMedium ?? const TextStyle(),
                        ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < window.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: values[i],
                          width: barWidth,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(barWidth / 2),
                          ),
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [colors.activity, colors.gold],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Dimens.spacing16),
          _statRow([
            _Stat(
              value: EnergyDisplay.formatWithUnit(context, summary.burnedKcal),
              label: s.trendsBurnedLabel,
              color: colors.activity,
            ),
            _Stat(
              value: '${summary.activeDays}',
              label: s.trendsActiveDaysLabel,
              color: colors.gold,
            ),
            if (summary.minutes > 0)
              _Stat(
                value: _number(context, summary.minutes),
                label: s.trendsMinutesLabel,
                color: colors.accent,
              ),
          ]),
        ],
      ),
    );
  }
}

/// A few playful figures from the window, and the tip of the day.
class TrendsFunFactsCard extends StatelessWidget {
  final int entries;
  final int distinctFoods;
  final double totalKcal;
  final ({DateTime day, double kcal})? biggestDay;
  final double burnedKcal;
  final int waterMl;
  final bool usesImperialFoodUnits;
  final double? bodyWeightKg;
  final BodyWeightUnit bodyWeightUnit;
  final DateTime today;

  const TrendsFunFactsCard({
    super.key,
    required this.entries,
    required this.distinctFoods,
    required this.totalKcal,
    required this.biggestDay,
    required this.burnedKcal,
    required this.waterMl,
    required this.usesImperialFoodUnits,
    required this.bodyWeightKg,
    required this.bodyWeightUnit,
    required this.today,
  });

  /// Energy of a slice of pizza, roughly.
  static const pizzaSliceKcal = 285.0;

  static List<String> tips(S s) => [
    s.trendsTip1,
    s.trendsTip2,
    s.trendsTip3,
    s.trendsTip4,
    s.trendsTip5,
    s.trendsTip6,
    s.trendsTip7,
    s.trendsTip8,
    s.trendsTip9,
    s.trendsTip10,
    s.trendsTip11,
    s.trendsTip12,
  ];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final colors = TrendsColors.of(context);
    final text = Theme.of(context).textTheme;
    final facts = <(IconData, Color, String)>[
      if (entries > 0)
        (
          Icons.receipt_long_rounded,
          colors.purple,
          s.trendsFactEntries(entries, distinctFoods),
        ),
      if (biggestDay != null)
        (
          Icons.celebration_rounded,
          colors.pink,
          s.trendsFactBiggestDay(
            _shortDate(context, biggestDay!.day),
            EnergyDisplay.formatWithUnit(context, biggestDay!.kcal),
          ),
        ),
      // Running takes about 1 kcal per kilogram of body weight per km.
      if (bodyWeightKg != null && totalKcal > 0)
        (
          Icons.directions_run_rounded,
          colors.accent,
          s.trendsFactRunning(
            EnergyDisplay.formatWithUnit(context, totalKcal),
            bodyWeightUnit == BodyWeightUnit.kg
                ? '${_number(context, totalKcal / bodyWeightKg!)} km'
                : '${_number(context, totalKcal / bodyWeightKg! / 1.609)} mi',
          ),
        ),
      if (waterMl > 0)
        (
          Icons.water_drop_rounded,
          colors.water,
          s.trendsFactWater(
            usesImperialFoodUnits
                ? '${_number(context, UnitCalc.mlToFlOz(waterMl.toDouble()))} fl oz'
                : '${_number(context, waterMl / 1000, digits: 1)} l',
            _number(context, waterMl / 500),
          ),
        ),
      if (burnedKcal >= pizzaSliceKcal)
        (
          Icons.local_pizza_rounded,
          colors.activity,
          s.trendsFactPizza(_number(context, burnedKcal / pizzaSliceKcal)),
        ),
    ];
    final allTips = tips(s);
    final tip = allTips[tipIndexFor(today, allTips.length)];
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (facts.isNotEmpty) ...[
            TrendsCardHeader(
              icon: Icons.auto_awesome_rounded,
              color: colors.pink,
              title: s.trendsFunFactsTitle,
            ),
            for (final (icon, color, fact) in facts) ...[
              const SizedBox(height: Dimens.spacing12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: color),
                  const SizedBox(width: Dimens.spacing12),
                  Expanded(child: Text(fact, style: text.bodyMedium)),
                ],
              ),
            ],
            const SizedBox(height: Dimens.spacing20),
          ],
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(Dimens.spacing16),
            decoration: BoxDecoration(
              borderRadius: Dimens.borderRadiusS,
              gradient: LinearGradient(
                colors: [
                  colors.gold.withValues(alpha: 0.22),
                  colors.pink.withValues(alpha: 0.16),
                ],
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.tips_and_updates_rounded, color: colors.gold),
                const SizedBox(width: Dimens.spacing12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.trendsTipTitle,
                        style: text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(tip, style: text.bodyMedium),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
