import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/features/fasting/presentation/fasting_stages.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// "2 h 15 min", "45 min", "3 h": a wait until the next stage.
String fastingWaitLabel(Duration d) {
  final minutes = (d.inSeconds / 60).ceil();
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  if (m == 0) return '$h h';
  return '$h h $m min';
}

/// Dots on the timer ring where each stage of the fast begins.
class FastingStageTicks extends CustomPainter {
  final Duration target;
  final Duration elapsed;
  final double strokeWidth;
  final Color track;

  FastingStageTicks({
    required this.target,
    required this.elapsed,
    required this.strokeWidth,
    required this.track,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (target <= Duration.zero) return;
    final centre = size.center(Offset.zero);
    // The progress ring's line runs along the edge of its box.
    final radius = math.min(size.width, size.height) / 2;
    for (final stage in FastingStage.within(target)) {
      if (stage.start <= Duration.zero || stage.start >= target) continue;
      final angle =
          -math.pi / 2 + 2 * math.pi * stage.start.inSeconds / target.inSeconds;
      final at = centre + Offset(math.cos(angle), math.sin(angle)) * radius;
      final reached = elapsed >= stage.start;
      canvas
        ..drawCircle(at, strokeWidth * 0.62, Paint()..color = track)
        ..drawCircle(
          at,
          strokeWidth * 0.42,
          Paint()
            ..color = reached ? Colors.white : stage.color
            ..style = PaintingStyle.fill,
        );
    }
  }

  @override
  bool shouldRepaint(FastingStageTicks old) =>
      old.target != target ||
      old.track != track ||
      old.strokeWidth != strokeWidth ||
      (old.elapsed >= target) != (elapsed >= target) ||
      FastingStage.at(old.elapsed) != FastingStage.at(elapsed);
}

/// The stage the fast is in, as a tinted chip.
class FastingStageChip extends StatelessWidget {
  final FastingStage stage;

  const FastingStageChip({super.key, required this.stage});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Dimens.spacing12,
        vertical: 6,
      ),
      decoration: BoxDecoration(
        color: stage.color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(stage.icon, size: 16, color: stage.color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              stage.title(S.of(context)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelLarge?.copyWith(
                color: stage.color,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Every stage the fast will reach, as a timeline: done, now and still to
/// come, with what typically happens in each.
class FastingStagesCard extends StatelessWidget {
  final Duration elapsed;
  final Duration target;

  const FastingStagesCard({
    super.key,
    required this.elapsed,
    required this.target,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final text = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final stages = FastingStage.within(target);
    final current = FastingStage.at(elapsed);
    return Semantics(
      identifier: 'fasting-stages',
      container: true,
      child: AppCard(
        padding: const EdgeInsets.all(Dimens.spacing20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.fastingStagesTitle,
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: Dimens.spacing16),
            for (var i = 0; i < stages.length; i++)
              _StageRow(
                stage: stages[i],
                elapsed: elapsed,
                isCurrent: stages[i] == current,
                isLast: i == stages.length - 1,
                palette: palette,
              ),
            const SizedBox(height: Dimens.spacing8),
            Text(
              s.fastingStagesNote,
              style: text.bodySmall?.copyWith(color: palette.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _StageRow extends StatelessWidget {
  final FastingStage stage;
  final Duration elapsed;
  final bool isCurrent;
  final bool isLast;
  final AppPalette palette;

  const _StageRow({
    required this.stage,
    required this.elapsed,
    required this.isCurrent,
    required this.isLast,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final text = Theme.of(context).textTheme;
    final reached = elapsed >= stage.start;
    final done = reached && !isCurrent;
    const dot = 36.0;
    final trailing = isCurrent
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: stage.color,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              s.fastingStageNow,
              style: text.labelSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
          )
        : done
        ? Icon(Icons.check_circle_rounded, size: 18, color: stage.color)
        : Text(
            s.fastingStageIn(fastingWaitLabel(stage.start - elapsed)),
            style: text.labelSmall?.copyWith(
              color: palette.textMuted,
              fontWeight: FontWeight.w700,
            ),
          );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: dot,
            child: Column(
              children: [
                Container(
                  width: dot,
                  height: dot,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: reached
                        ? stage.color
                        : stage.color.withValues(alpha: 0.12),
                    border: isCurrent
                        ? Border.all(
                            color: stage.color.withValues(alpha: 0.35),
                            width: 4,
                            strokeAlign: BorderSide.strokeAlignOutside,
                          )
                        : null,
                  ),
                  child: Icon(
                    stage.icon,
                    size: 18,
                    color: reached ? Colors.white : stage.color,
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 3,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      decoration: BoxDecoration(
                        color: done
                            ? stage.color
                            : palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: Dimens.spacing12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: isLast ? 0 : Dimens.spacing16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: stage.title(s),
                                style: text.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: reached || isCurrent
                                      ? palette.textStrong
                                      : palette.textMuted,
                                ),
                              ),
                              TextSpan(
                                text:
                                    '  ${s.fastingStageFrom(stage.startHours)}',
                                style: text.labelSmall?.copyWith(
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: Dimens.spacing8),
                      trailing,
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    stage.description(s),
                    style: text.bodySmall?.copyWith(color: palette.textMuted),
                  ),
                  if (isCurrent && stage.next != null) ...[
                    const SizedBox(height: Dimens.spacing8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: stage.progressAt(elapsed),
                        minHeight: 6,
                        color: stage.color,
                        backgroundColor: stage.color.withValues(alpha: 0.15),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
