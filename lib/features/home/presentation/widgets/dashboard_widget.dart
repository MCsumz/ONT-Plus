import 'package:animated_flip_counter/animated_flip_counter.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/energy.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/kcal_goal_info_screen.dart';
import 'package:percent_indicator/circular_percent_indicator.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

/// What the ring shows.
typedef _Figures = ({
  double daily,
  double left,
  double supplied,
  DateTime? day,
});

class DashboardWidget extends StatefulWidget {
  final double totalKcalDaily;
  final double totalKcalLeft;
  final double totalKcalSupplied;
  final double totalKcalBurned;
  final double totalCarbsIntake;
  final double totalFatsIntake;
  final double totalProteinsIntake;
  final double totalCarbsGoal;
  final double totalFatsGoal;
  final double totalProteinsGoal;

  /// The day shown, so that changing it is not taken for logging.
  final DateTime? day;

  const DashboardWidget({
    super.key,
    this.day,
    required this.totalKcalSupplied,
    required this.totalKcalBurned,
    required this.totalKcalDaily,
    required this.totalKcalLeft,
    required this.totalCarbsIntake,
    required this.totalFatsIntake,
    required this.totalProteinsIntake,
    required this.totalCarbsGoal,
    required this.totalFatsGoal,
    required this.totalProteinsGoal,
  });

  @override
  State<DashboardWidget> createState() => _DashboardWidgetState();
}

class _DashboardWidgetState extends State<DashboardWidget> {
  void _openKcalGoalInfoScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const KcalGoalInfoScreen(),
      ),
    );
  }

  /// What the gauge says about [left] of [daily] kcal: how far it is filled,
  /// the figure and the words in its middle.
  ({double filled, int figure, String label}) _gauge(
    BuildContext context, {
    required double daily,
    required double left,
  }) {
    final usesKilojoules = context.watch<EnergyUnitProvider>().usesKilojoules;
    double kcalValue = 0;
    String kcalLabelText = usesKilojoules
        ? '${S.of(context).kjLabel} ${S.of(context).energyLeftLabel}'
        : S.of(context).kcalLeftLabel;

    if (left > daily) {
      kcalValue = daily;
    } else if (left < 0) {
      kcalValue = left.abs();
      kcalLabelText = usesKilojoules
          ? '${S.of(context).kjLabel} ${S.of(context).energyTooMuchLabel}'
          : S.of(context).kcalTooMuchLabel;
    } else {
      kcalValue = left;
    }
    return (
      filled: _filled(daily: daily, left: left),
      figure: (usesKilojoules ? UnitCalc.kcalToKj(kcalValue) : kcalValue)
          .round(),
      label: kcalLabelText,
    );
  }

  static double _filled({required double daily, required double left}) =>
      GlowRing.closed(
        daily > 0 ? ((daily - left) / daily).clamp(0.0, 1.0) : 0,
        radius: _ringRadius,
        strokeWidth: _ringWidth,
      );

  DateTime? get _day =>
      widget.day == null ? null : DateUtils.dateOnly(widget.day!);

  final _suppliedIcon = GlobalKey();
  final _ringEnd = RingEnd();

  /// Food logged or removed, not another day.
  static int _flow(_Figures from, _Figures to) {
    final more = to.supplied - from.supplied;
    // Less than one is the same sum, added up in another order.
    if (to.day != from.day || more.abs() < 0.5) return 0;
    return more > 0 ? 1 : -1;
  }

  /// How often the goal was reached, and on which days: each only once.
  int _reached = 0;
  final _reachedOn = <DateTime?>{};

  void _onArrived(_Figures from, _Figures to) {
    if (to.left < 0 || _filled(daily: to.daily, left: to.left) < 1) return;
    if (_filled(daily: from.daily, left: from.left) >= 1) return;
    if (_reachedOn.add(to.day)) setState(() => _reached++);
  }

  static const _ringRadius = 82.0;
  static const _ringWidth = 16.0;

  @override
  Widget build(BuildContext context) {
    final usesKilojoules = context.watch<EnergyUnitProvider>().usesKilojoules;
    final now = _gauge(
      context,
      daily: widget.totalKcalDaily,
      left: widget.totalKcalLeft,
    );
    final displaySupplied = usesKilojoules
        ? UnitCalc.kcalToKj(widget.totalKcalSupplied)
        : widget.totalKcalSupplied;
    final displayBurned = usesKilojoules
        ? UnitCalc.kcalToKj(widget.totalKcalBurned)
        : widget.totalKcalBurned;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Dimens.spacing16, Dimens.spacing8, Dimens.spacing16, Dimens.spacing4),
      child: Column(
        children: [
          GoalWave(
            count: _reached,
            color: Theme.of(context).colorScheme.primary,
            borderRadius: Dimens.radiusL,
            ringUp: Dimens.spacing24 + _ringRadius + _ringWidth / 2,
            radius: _ringRadius,
            strokeWidth: _ringWidth,
            child: AppCard(
            padding: const EdgeInsets.fromLTRB(Dimens.spacing24, Dimens.spacing20, Dimens.spacing24, Dimens.spacing24),
            child: Column(
              children: [
                Row(
                  children: [
                    // Two equal halves; each stat pins itself to its card
                    // edge via its own cross-axis alignment. A Spacer next
                    // to loose-fit Flexible children would leave the spare
                    // width at the row end and pull "burned" off the edge.
                    Expanded(
                      child: _MiniStat(
                        iconKey: _suppliedIcon,
                        icon: Icons.arrow_downward_rounded,
                        value: '${displaySupplied.round()}',
                        label: S.of(context).suppliedLabel,
                        color: palette.supplied,
                      ),
                    ),
                    Expanded(
                      child: _MiniStat(
                        icon: Icons.local_fire_department_rounded,
                        value: '${displayBurned.round()}',
                        label: S.of(context).burnedLabel,
                        color: palette.burned,
                        trailing: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Dimens.spacing16),
                Semantics(
                  identifier: 'home-kcal-gauge',
                  label: '${now.figure} ${now.label}',
                  hint: S.of(context).settingsKcalGoalInfoLabel,
                  button: true,
                  excludeSemantics: true,
                  // excludeSemantics strips the GestureDetector's semantic
                  // tap action along with the rest of the subtree, so the
                  // node needs its own onTap for screen readers to be able
                  // to activate the button it announces.
                  onTap: _openKcalGoalInfoScreen,
                  // Tapping the gauge opens the calorie-goal transparency
                  // screen, so the central number on the dashboard is one
                  // tap away from its full derivation.
                  child: Tooltip(
                    message: S.of(context).settingsKcalGoalInfoLabel,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _openKcalGoalInfoScreen,
                      // Logging happens on another page, or further down
                      // this one: the ring waits until it is in view again
                      // to show what that changed.
                      child: HoldUntilSeen<_Figures>(
                        scope: _day,
                        value: (
                          daily: widget.totalKcalDaily,
                          left: widget.totalKcalLeft,
                          supplied: widget.totalKcalSupplied,
                          day: _day,
                        ),
                        builder: (context, seen) => EnergyFlow<_Figures>(
                        value: seen,
                        flow: _flow,
                        source: _suppliedIcon,
                        from: palette.supplied,
                        to: seen.left < 0
                            ? palette.ringOver
                            : Theme.of(context).colorScheme.primary,
                        radius: _ringRadius,
                        strokeWidth: _ringWidth,
                        end: _ringEnd,
                        onArrived: _onArrived,
                        builder: (context, shown, flowing) {
                          // With drops, as fast as they come; else at once.
                          final slide = flowing
                              ? EnergyFlow.filling
                              : const Duration(milliseconds: 800);
                          final slideCurve = flowing
                              ? Curves.easeInOutSine
                              : AppMotion.emphasized;
                          final gauge = _gauge(
                            context,
                            daily: shown.daily,
                            left: shown.left,
                          );
                          final progressColor = shown.left < 0
                              ? palette.ringOver
                              : Theme.of(context).colorScheme.primary;
                          return GlowRing(
                        once: const (group: 'home', id: 'gauge'),
                        percent: gauge.filled,
                        color: progressColor,
                        track: palette.surfaceMuted,
                        radius: _ringRadius,
                        strokeWidth: _ringWidth,
                        rippleValue: shown.supplied,
                        rippleScope: shown.day,
                        end: _ringEnd,
                        slide: slide,
                        slideCurve: slideCurve,
                        // The dashboard's first-ever build shows the real
                        // value at once under the ring's entrance; from then
                        // on [GlowRing] slides it to each new one.
                        builder: (context, filled) => CircularPercentIndicator(
                        radius: _ringRadius + _ringWidth / 2,
                        lineWidth: _ringWidth,
                        percent: filled,
                        circularStrokeCap: CircularStrokeCap.round,
                        backgroundColor: palette.surfaceMuted,
                        progressColor: progressColor,
                        center: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedFlipCounter(
                              duration: slide,
                              curve: slideCurve,
                              value: gauge.figure,
                              textStyle: textTheme.displaySmall?.copyWith(height: 1),
                            ),
                            const SizedBox(height: 2),
                            Text(gauge.label, style: textTheme.bodyMedium?.copyWith(color: palette.textMuted)),
                          ],
                        ),
                      ),
                      );
                        },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ),
          const SizedBox(height: Dimens.spacing12),
          Breathing(
            builder: (context, breath) => Row(
            children: [
              Expanded(
                child: _MacroTile(
                  label: S.of(context).carbsLabel,
                  intake: widget.totalCarbsIntake,
                  goal: widget.totalCarbsGoal,
                  color: palette.carbs,
                  palette: palette,
                  breath: breath,
                  day: _day,
                  order: 0,
                ),
              ),
              const SizedBox(width: Dimens.spacing12),
              Expanded(
                child: _MacroTile(
                  label: S.of(context).fatLabel,
                  intake: widget.totalFatsIntake,
                  goal: widget.totalFatsGoal,
                  color: palette.fat,
                  palette: palette,
                  breath: breath,
                  day: _day,
                  order: 1,
                ),
              ),
              const SizedBox(width: Dimens.spacing12),
              Expanded(
                child: _MacroTile(
                  label: S.of(context).proteinLabel,
                  intake: widget.totalProteinsIntake,
                  goal: widget.totalProteinsGoal,
                  color: palette.protein,
                  palette: palette,
                  breath: breath,
                  day: _day,
                  order: 2,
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

class _MiniStat extends StatelessWidget {
  final Key? iconKey;
  final IconData icon;
  final String value;
  final String label;
  final Color color;
  final bool trailing;

  const _MiniStat({
    this.iconKey,
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
    this.trailing = false,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: trailing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Container(
          key: iconKey,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.2), shape: BoxShape.circle),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(height: 6),
        Text(value,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.titleMedium),
        Text(label,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.labelSmall),
      ],
    );
  }
}

class _MacroTile extends StatelessWidget {
  final String label;
  final double intake;
  final double goal;
  final Color color;
  final AppPalette palette;

  /// The light passes through the tiles one after the other, by [order].
  final Animation<double> breath;
  final int order;
  final DateTime? day;

  const _MacroTile({
    required this.label,
    required this.intake,
    required this.goal,
    required this.color,
    required this.palette,
    required this.breath,
    required this.order,
    required this.day,
  });

  @override
  Widget build(BuildContext context) => HoldUntilSeen(
        scope: day,
        value: (intake: intake, goal: goal),
        builder: (context, shown) => _tile(context, shown.intake, shown.goal),
      );

  Widget _tile(BuildContext context, double intake, double goal) {
    final textTheme = Theme.of(context).textTheme;
    final pct = (goal <= 0) ? 0.0 : (intake / goal).clamp(0.0, 1.0);
    return AppCard(
      borderRadius: Dimens.radiusM,
      padding: const EdgeInsets.fromLTRB(Dimens.spacing16, Dimens.spacing16, Dimens.spacing16, Dimens.spacing16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Flexible(child: Text(label, style: textTheme.labelMedium)),
            ],
          ),
          const SizedBox(height: Dimens.spacing12),
          LivingBar(
            value: pct,
            color: color,
            track: palette.surfaceMuted,
            breath: breath,
            from: 0.08 + 0.2 * order,
            to: 0.5 + 0.2 * order,
          ),
          const SizedBox(height: Dimens.spacing12),
          Text(
            '${intake.toInt()}/${goal.toInt()} g',
            style: textTheme.bodySmall?.copyWith(color: palette.textStrong, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
