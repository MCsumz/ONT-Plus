import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/glow.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/extensions.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:table_calendar/table_calendar.dart';

class DiaryTableCalendar extends StatefulWidget {
  final Function(DateTime, Map<String, TrackedDayEntity>) onDateSelected;
  final Duration calendarDurationDays;
  final DateTime focusedDate;
  final DateTime currentDate;
  final DateTime selectedDate;

  final Map<String, TrackedDayEntity> trackedDaysMap;

  /// The keys of the days with at least one entry logged. Only these are
  /// marked: a row can outlive its day's entries, kept for its goals.
  final Set<String> daysWithEntries;

  const DiaryTableCalendar({
    super.key,
    required this.onDateSelected,
    required this.calendarDurationDays,
    required this.focusedDate,
    required this.currentDate,
    required this.selectedDate,
    required this.trackedDaysMap,
    required this.daysWithEntries,
  });

  @override
  State<DiaryTableCalendar> createState() => _DiaryTableCalendarState();
}

/// What one line of [style] actually needs at the current text scale.
///
/// Measured rather than scaled from the package's 16.0: that constant only
/// equals a heading's height by coincidence — it is `labelSmall`'s line
/// height today — and scaling it lands fractionally short at some scales
/// (20.8 against the 21.0 wanted at 1.3x), which clips just as surely.
double _weekdayRowHeight(BuildContext context, TextStyle style) =>
    (TextPainter(
      // Any single line measures the same: the height comes from the font's
      // metrics, not from which glyphs are in it.
      text: TextSpan(text: 'Mon', style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout())
        .height;

class _DiaryTableCalendarState extends State<DiaryTableCalendar> {
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final accent = Theme.of(context).colorScheme.primary;
    final textTheme = Theme.of(context).textTheme;
    final weekdayStyle =
        textTheme.labelSmall?.copyWith(color: palette.textMuted) ??
            const TextStyle();

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing8,
        Dimens.spacing16,
        Dimens.spacing4,
      ),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(
          Dimens.spacing8,
          Dimens.spacing12,
          Dimens.spacing8,
          Dimens.spacing12,
        ),
        child: TableCalendar(
          // Without this, `table_calendar` falls back to `en_US` and the
          // month header, day-of-week headings and selected-day label stay
          // English while the rest of the Diary follows the app locale
          // (#1442). `GlobalMaterialLocalizations` is wired in `main.dart`,
          // so the intl date symbols for every supported locale are already
          // loaded by the time this builds.
          locale: Localizations.localeOf(context).toLanguageTag(),
          headerStyle: HeaderStyle(
            titleCentered: true,
            formatButtonVisible: false,
            titleTextStyle: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: palette.textStrong,
                ) ??
                const TextStyle(),
            leftChevronIcon: Icon(
              Icons.chevron_left_rounded,
              color: palette.textMuted,
              size: 26,
              semanticLabel: S.of(context).calendarPreviousMonthLabel,
            ),
            rightChevronIcon: Icon(
              Icons.chevron_right_rounded,
              color: palette.textMuted,
              size: 26,
              semanticLabel: S.of(context).calendarNextMonthLabel,
            ),
            headerPadding: const EdgeInsets.symmetric(vertical: Dimens.spacing8),
          ),
          daysOfWeekStyle: DaysOfWeekStyle(
            weekdayStyle: weekdayStyle,
            weekendStyle: weekdayStyle,
          ),
          // The package default is a flat 16.0, and `labelSmall` is 11sp on a
          // 1.45 line height — exactly 16 logical pixels. So the row has no
          // slack at all at the default text size, and every step above it
          // cuts the headings: 21px of text in 16 at 1.3x, 32 in 16 at 2x.
          //
          // Nothing throws and no overflow stripes appear, because each
          // heading sits in a `SizedBox` of this height, and a tight
          // constraint squeezes its child rather than overflowing (#766).
          daysOfWeekHeight: _weekdayRowHeight(context, weekdayStyle),
          // Taller than the package's 52 so each logged day has room for its
          // net +/- value under the date, clear of the day's circle.
          rowHeight: 66,
          focusedDay: widget.focusedDate,
          // The package marks DateTime.now() as today unless told
          // otherwise; the Diary's today is the logical day (#1360).
          currentDay: widget.currentDate,
          firstDay: widget.currentDate.subtract(widget.calendarDurationDays),
          lastDay: widget.currentDate.add(widget.calendarDurationDays),
          startingDayOfWeek: StartingDayOfWeek.monday,
          onDaySelected: (selectedDay, focusedDay) {
            widget.onDateSelected(selectedDay, widget.trackedDaysMap);
          },
          calendarStyle: CalendarStyle(
            markersMaxCount: 1,
            // Circles sit in the upper part of the row, the net value in
            // the band the bottom margin leaves under them.
            cellMargin: _cellMargin,
            defaultTextStyle: textTheme.bodyMedium?.copyWith(color: palette.textStrong) ?? const TextStyle(),
            weekendTextStyle: textTheme.bodyMedium?.copyWith(color: palette.textStrong) ?? const TextStyle(),
            outsideTextStyle: textTheme.bodyMedium?.copyWith(color: palette.textMuted) ?? const TextStyle(),
            todayTextStyle: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: accent,
                ) ??
                const TextStyle(),
            todayDecoration: BoxDecoration(
              border: Border.all(color: accent, width: 2.0),
              shape: BoxShape.circle,
            ),
            selectedTextStyle: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onPrimary,
                ) ??
                const TextStyle(),
            selectedDecoration: BoxDecoration(
              color: accent,
              shape: BoxShape.circle,
            ),
          ),
          selectedDayPredicate: (day) => isSameDay(widget.selectedDate, day),
          calendarBuilders: CalendarBuilders(
            // A logged day is filled green or red by its calories, so a
            // month reads at a glance; other days keep the package's cells.
            prioritizedBuilder: (context, date, focusedDay) {
              final key = date.toParsedDay();
              final trackedDay = widget.trackedDaysMap[key];
              if (trackedDay == null || !widget.daysWithEntries.contains(key)) {
                return null;
              }
              return _RatedDayCell(
                day: date,
                isOver: isOverGoal(context, trackedDay),
                isToday: isSameDay(date, widget.currentDate),
                isSelected: isSameDay(date, widget.selectedDate),
                isOutside: date.month != focusedDay.month,
                wave: _waveOf(date, focusedDay),
              );
            },
            // Today with nothing logged yet looks as the package draws it,
            // and breathes like a logged one.
            todayBuilder: (context, date, _) =>
                _EmptyToday(day: date, isSelected: false),
            selectedBuilder: (context, date, _) =>
                isSameDay(date, widget.currentDate)
                    ? _EmptyToday(day: date, isSelected: true)
                    : null,
            markerBuilder: (context, date, events) {
              final key = date.toParsedDay();
              final trackedDay = widget.trackedDaysMap[key];
              // A day with nothing logged gets no marker, even with a row
              // that keeps its goals (#1440). Asked of the entries, not the
              // row's totals: a zero-calorie entry still counts as logged,
              // and a deleted entry can leave a rounding residue behind.
              if (trackedDay != null && widget.daysWithEntries.contains(key)) {
                return _NetKcalMarker(trackedDay: trackedDay);
              } else {
                return const SizedBox();
              }
            },
          ),
        ),
      ),
    );
  }
}

/// Room around every day's circle: the bottom keeps the net value clear
/// of it.
const _cellMargin = EdgeInsets.fromLTRB(6, 3, 6, 19);

/// The step of the wave, from the top left to the bottom right, at which
/// [date] pops up on the page of [month].
int _waveOf(DateTime date, DateTime month) {
  final first = DateTime.utc(month.year, month.month);
  // Weeks start on Monday, as set above.
  final cell = DateTime.utc(date.year, date.month, date.day)
          .difference(first)
          .inDays +
      first.weekday -
      1;
  return (cell ~/ 7 + cell % 7).clamp(0, 11);
}

/// Whether the day went over its goal, as the net value under it shows it:
/// rounded in the energy unit, so "−0" never appears red.
bool isOverGoal(BuildContext context, TrackedDayEntity day) =>
    EnergyDisplay.displayValue(context, day.calorieGoal - day.caloriesTracked) <
    0;

/// Green for a logged day at or under its goal, red for one over it.
Color ratedDayColor(BuildContext context, {required bool isOver}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (isOver) return dark ? const Color(0xFFEF4444) : const Color(0xFFDC2626);
  return dark ? const Color(0xFF22C55E) : const Color(0xFF16A34A);
}

/// A logged day's date in a filled circle of [ratedDayColor]. The selected
/// day gets a ring in the text colour around it, today one in the accent.
class _RatedDayCell extends StatelessWidget {
  final DateTime day;
  final bool isOver;
  final bool isToday;
  final bool isSelected;
  final bool isOutside;

  /// Its turn when the month's days pop up.
  final int wave;

  const _RatedDayCell({
    required this.day,
    required this.isOver,
    required this.isToday,
    required this.isSelected,
    required this.isOutside,
    required this.wave,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final fill = ratedDayColor(context, isOver: isOver)
        .withValues(alpha: isOutside ? 0.45 : 1);
    final ring = isSelected
        ? palette.textStrong
        : isToday
            ? Theme.of(context).colorScheme.primary
            : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        // The same room around the circle as the package's own cells, so
        // logged and empty days line up.
        final width = constraints.maxWidth - _cellMargin.horizontal;
        final height = constraints.maxHeight - _cellMargin.vertical;
        final size = (width < height ? width : height).clamp(20.0, 40.0);
        final still = motionOff(context);
        return Container(
          padding: _cellMargin,
          alignment: Alignment.center,
          // The month's days pop up in a wave when it shows; a rebuild does
          // not replay it, only a new month's cells do.
          child: Reveal(
            awaitScroll: false,
            // Again each time the Diary is opened.
            replays: true,
            delay: const Duration(milliseconds: 45) * wave,
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutBack,
            builder: (context, t) => ScaleTransition(
              scale: t,
              child: BreathingHalo(
                on: isToday,
                color: fill,
                child: Container(
            key: ValueKey('rated-day-${day.year}-${day.month}-${day.day}'),
            width: size,
            height: size,
            padding: EdgeInsets.all(ring == null ? 0 : 2.5),
            decoration: ring == null
                ? null
                : BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: ring, width: 2.5),
                  ),
            // Slides between green and red when the day's total changes.
            child: AnimatedContainer(
              duration:
                  still ? Duration.zero : const Duration(milliseconds: 260),
              curve: Curves.easeOut,
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Text(
                '${day.day}',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      // The same on green and red: white on the deeper
                      // light-theme fills, dark on the brighter dark ones.
                      color: (isDark ? const Color(0xFF111111) : Colors.white)
                          .withValues(alpha: isOutside ? 0.7 : 1),
                    ),
              ),
            ),
          ),
              ),
          ),
          ),
        );
      },
    );
  }
}

/// Today while nothing is logged: a ring in the accent colour, filled when
/// it is the selected day.
class _EmptyToday extends StatelessWidget {
  final DateTime day;
  final bool isSelected;

  const _EmptyToday({required this.day, required this.isSelected});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: _cellMargin,
      child: BreathingHalo(
        on: true,
        color: colors.primary,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? colors.primary : null,
            border: isSelected
                ? null
                : Border.all(color: colors.primary, width: 2),
            shape: BoxShape.circle,
          ),
          child: Text(
            '${day.day}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: isSelected ? colors.onPrimary : colors.primary,
                ),
          ),
        ),
      ),
    );
  }
}

/// The day's net balance under its date: "+350" still left under the goal,
/// "\u2212200" over it. The goal already includes that day's activities.
class _NetKcalMarker extends StatelessWidget {
  final TrackedDayEntity trackedDay;

  const _NetKcalMarker({required this.trackedDay});

  @override
  Widget build(BuildContext context) {
    final net = EnergyDisplay.displayValue(
      context,
      trackedDay.calorieGoal - trackedDay.caloriesTracked,
    );
    final isOver = net < 0;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Lighter than the fills on a dark card, so the small figure reads.
    final color = dark
        ? (isOver ? const Color(0xFFFF8A8A) : const Color(0xFF6EE7A0))
        : ratedDayColor(context, isOver: isOver);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '${isOver ? '\u2212' : '+'}${net.abs()}',
          maxLines: 1,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontSize: 10.5,
                height: 1.0,
                fontWeight: FontWeight.w800,
                color: color,
              ),
        ),
      ),
    );
  }
}
