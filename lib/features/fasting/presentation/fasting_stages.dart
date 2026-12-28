import 'package:flutter/material.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// What typically happens in the body during a fast, by hours since the
/// last meal. A rough guide: the timings vary from person to person, which
/// the screen says alongside them.
enum FastingStage {
  digesting(0, Icons.restaurant_rounded, Color(0xFFF59E0B)),
  storedSugar(4, Icons.water_drop_rounded, Color(0xFF3B82F6)),
  switchingToFat(12, Icons.sync_rounded, Color(0xFF14B8A6)),
  fatBurning(16, Icons.bolt_rounded, Color(0xFF22C55E)),
  deeperFast(24, Icons.auto_awesome_rounded, Color(0xFF8B5CF6)),
  longFast(36, Icons.self_improvement_rounded, Color(0xFFEC4899));

  /// Hours since the fast started when this stage begins.
  final int startHours;
  final IconData icon;
  final Color color;

  const FastingStage(this.startHours, this.icon, this.color);

  Duration get start => Duration(hours: startHours);

  /// The stage after this one, null for the last.
  FastingStage? get next =>
      index + 1 < values.length ? values[index + 1] : null;

  /// The stage the fast is in after [elapsed].
  static FastingStage at(Duration elapsed) {
    var stage = FastingStage.digesting;
    for (final s in values) {
      if (elapsed >= s.start) stage = s;
    }
    return stage;
  }

  /// The stages a fast of [target] reaches, the one starting right at the
  /// target included.
  static List<FastingStage> within(Duration target) =>
      [for (final s in values) if (s.start <= target) s];

  /// How far into this stage [elapsed] is, 0 to 1; 1 for the last stage
  /// once reached.
  double progressAt(Duration elapsed) {
    final following = next;
    if (elapsed < start) return 0;
    if (following == null) return 1;
    final span = following.start - start;
    return ((elapsed - start).inSeconds / span.inSeconds).clamp(0.0, 1.0);
  }

  String title(S s) => switch (this) {
    digesting => s.fastingStageDigesting,
    storedSugar => s.fastingStageStoredSugar,
    switchingToFat => s.fastingStageSwitchingToFat,
    fatBurning => s.fastingStageFatBurning,
    deeperFast => s.fastingStageDeeperFast,
    longFast => s.fastingStageLongFast,
  };

  String description(S s) => switch (this) {
    digesting => s.fastingStageDigestingBody,
    storedSugar => s.fastingStageStoredSugarBody,
    switchingToFat => s.fastingStageSwitchingToFatBody,
    fatBurning => s.fastingStageFatBurningBody,
    deeperFast => s.fastingStageDeeperFastBody,
    longFast => s.fastingStageLongFastBody,
  };
}
