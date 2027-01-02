import 'package:animated_flip_counter/animated_flip_counter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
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

  /// What the gauge says about [left] of [daily] kcal: the figure and the words
  /// in its middle.
  ({int figure, String label}) _gauge(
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

  /// The pace of the latest change, and when it set off.
  ({_Figures to, EnergyPace? pace, Duration at})? _latest;

  /// Of food logged or removed, not of another day. The ring and each of the
  /// macro tiles ask for it, and get the same.
  EnergyPace? _pace(_Figures from, _Figures to) {
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    final latest = _latest;
    if (latest != null && latest.to == to && now - latest.at < _together) {
      return latest.pace;
    }
    final more = to.supplied - from.supplied;
    // Less than one is the same sum, added up in another order.
    if (to.day != from.day || more.abs() < 0.5) return null;
    var share = to.daily > 0 ? more / to.daily : more.sign;
    // What did not arrive yet of the change before has to get there as well.
    final rest =
        latest?.to == from ? latest!.pace?.restAfter(now - latest.at) ?? 0.0 : 0.0;
    if (rest.sign == share.sign) share += rest;
    final pace = EnergyPace(
      share,
      from: _filled(daily: from.daily, left: from.left),
      to: _filled(daily: to.daily, left: to.left),
    );
    _latest = (to: to, pace: pace, at: now);
    return pace;
  }

  /// They do not all come into view in the same frame.
  static const _together = Duration(milliseconds: 500);

  /// How often the goal was reached, and on which days: each only once.
  int _reached = 0;
  final _reachedOn = <DateTime?>{};

  /// What the ring last went on from and to.
  _Figures? _slidFrom, _slidTo;

  /// [curve] as the ring keeps to it, which ends at the goal while the energy may
  /// not.
  Curve _ringCurve(Curve curve, _Figures to) {
    if (to != _slidTo) {
      _slidFrom = _slidTo ?? to;
      _slidTo = to;
    }
    double eaten(_Figures f) => f.daily > 0 ? 1 - f.left / f.daily : 0;
    return EnergyPace.curveWithin(curve, eaten(_slidFrom!), eaten(to));
  }

  void _onFilled(_Figures from, _Figures to) {
    if (to.day != from.day) return;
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

    final _Figures figures = (
      daily: widget.totalKcalDaily,
      left: widget.totalKcalLeft,
      supplied: widget.totalKcalSupplied,
      day: _day,
    );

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
                        value: figures,
                        builder: (context, seen) => EnergyFlow<_Figures>(
                        value: seen,
                        pace: _pace,
                        source: _suppliedIcon,
                        from: palette.supplied,
                        radius: _ringRadius,
                        strokeWidth: _ringWidth,
                        end: _ringEnd,
                        onFilled: _onFilled,
                        builder: (context, shown, pace) {
                          // With drops, as fast as they come; else at once.
                          final slide = pace?.filling ??
                              const Duration(milliseconds: 800);
                          final slideCurve = pace == null
                              ? AppMotion.emphasized
                              : EnergyPace.curve;
                          // Counts through all there is between two figures,
                          // and past the goal as the ring is full.
                          return TweenAnimationBuilder<double>(
                            tween: Tween(end: shown.left),
                            duration: motionOff(context) ? Duration.zero : slide,
                            curve: slideCurve,
                            builder: (context, left, _) {
                          final gauge = _gauge(
                            context,
                            daily: shown.daily,
                            left: left,
                          );
                          final progressColor = left < 0
                              ? palette.ringOver
                              : Theme.of(context).colorScheme.primary;
                          return GlowRing(
                        once: const (group: 'home', id: 'gauge'),
                        percent: _filled(daily: shown.daily, left: shown.left),
                        color: progressColor,
                        track: palette.surfaceMuted,
                        radius: _ringRadius,
                        strokeWidth: _ringWidth,
                        rippleValue: shown.supplied,
                        rippleScope: shown.day,
                        end: _ringEnd,
                        slide: slide,
                        slideCurve: _ringCurve(slideCurve, shown),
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
                              // Only to roll from one to the next.
                              duration: const Duration(milliseconds: 50),
                              curve: Curves.linear,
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
                  figures: figures,
                  paceOf: _pace,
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
                  figures: figures,
                  paceOf: _pace,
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
                  figures: figures,
                  paceOf: _pace,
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

  /// What the ring shows, which the bars fill up together with.
  final _Figures figures;
  final EnergyPace? Function(_Figures from, _Figures to) paceOf;

  const _MacroTile({
    required this.label,
    required this.intake,
    required this.goal,
    required this.color,
    required this.palette,
    required this.breath,
    required this.order,
    required this.figures,
    required this.paceOf,
  });

  @override
  Widget build(BuildContext context) => HoldUntilSeen(
        scope: figures.day,
        value: (intake: intake, goal: goal, figures: figures),
        builder: (context, shown) => _Paced(
          figures: shown.figures,
          paceOf: paceOf,
          builder: (context, pace) =>
              _tile(context, shown.intake, shown.goal, pace),
        ),
      );

  Widget _tile(
    BuildContext context,
    double intake,
    double goal,
    EnergyPace? pace,
  ) {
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
            pace: pace,
          ),
          const SizedBox(height: Dimens.spacing12),
          PacedValue(
            value: intake,
            pace: pace,
            builder: (context, shown) => Text(
              '${shown.round()}/${goal.round()} g',
              semanticsLabel: '${intake.round()}/${goal.round()} g',
              style: textTheme.bodySmall?.copyWith(color: palette.textStrong, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// Builds with the pace at which the ring goes on to each new [figures].
class _Paced extends StatefulWidget {
  final _Figures figures;
  final EnergyPace? Function(_Figures from, _Figures to) paceOf;
  final Widget Function(BuildContext context, EnergyPace? pace) builder;

  const _Paced({
    required this.figures,
    required this.paceOf,
    required this.builder,
  });

  @override
  State<_Paced> createState() => _PacedState();
}

class _PacedState extends State<_Paced> {
  EnergyPace? _pace;

  @override
  void didUpdateWidget(covariant _Paced old) {
    super.didUpdateWidget(old);
    if (widget.figures != old.figures) {
      _pace = widget.paceOf(old.figures, widget.figures);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _pace);
}
