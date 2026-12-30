import 'package:animated_flip_counter/animated_flip_counter.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/kcal_goal_info_screen.dart';
import 'package:percent_indicator/circular_percent_indicator.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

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
    double gaugeValue = 0;
    String kcalLabelText = usesKilojoules
        ? '${S.of(context).kjLabel} ${S.of(context).energyLeftLabel}'
        : S.of(context).kcalLeftLabel;

    if (left > daily) {
      kcalValue = daily;
      gaugeValue = 0;
    } else if (left < 0) {
      kcalValue = left.abs();
      gaugeValue = 1;
      kcalLabelText = usesKilojoules
          ? '${S.of(context).kjLabel} ${S.of(context).energyTooMuchLabel}'
          : S.of(context).kcalTooMuchLabel;
    } else {
      kcalValue = left;
      gaugeValue = daily > 0 ? (daily - left) / daily : 0;
    }
    return (
      filled: GlowRing.closed(
        gaugeValue.clamp(0.0, 1.0),
        radius: _ringRadius,
        strokeWidth: _ringWidth,
      ),
      figure: (usesKilojoules ? UnitCalc.kcalToKj(kcalValue) : kcalValue)
          .round(),
      label: kcalLabelText,
    );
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
          AppCard(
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
                        icon: Icons.arrow_downward_rounded,
                        value: '${displaySupplied.round()}',
                        label: S.of(context).suppliedLabel,
                        color: palette.proteinColor,
                      ),
                    ),
                    Expanded(
                      child: _MiniStat(
                        icon: Icons.local_fire_department_rounded,
                        value: '${displayBurned.round()}',
                        label: S.of(context).burnedLabel,
                        color: palette.carbsColor,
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
                      child: HoldUntilSeen(
                        value: (
                          daily: widget.totalKcalDaily,
                          left: widget.totalKcalLeft,
                          supplied: widget.totalKcalSupplied,
                          day: widget.day == null
                              ? null
                              : DateUtils.dateOnly(widget.day!),
                        ),
                        builder: (context, shown) {
                          final gauge = _gauge(
                            context,
                            daily: shown.daily,
                            left: shown.left,
                          );
                          final progressColor = shown.left < 0
                              ? Theme.of(context).colorScheme.error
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
                              duration: const Duration(milliseconds: 800),
                              curve: AppMotion.emphasized,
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
              ],
            ),
          ),
          const SizedBox(height: Dimens.spacing12),
          Row(
            children: [
              Expanded(
                child: _MacroTile(
                  label: S.of(context).carbsLabel,
                  intake: widget.totalCarbsIntake,
                  goal: widget.totalCarbsGoal,
                  color: palette.carbs,
                  palette: palette,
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
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color color;
  final bool trailing;

  const _MiniStat({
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
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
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

  const _MacroTile({
    required this.label,
    required this.intake,
    required this.goal,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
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
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SmoothProgressBar(
              value: pct,
              minHeight: 8,
              backgroundColor: palette.surfaceMuted,
              valueColor: AlwaysStoppedAnimation(color),
            ),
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
