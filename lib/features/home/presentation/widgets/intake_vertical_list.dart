import 'dart:async';

import 'package:opennutritracker/core/presentation/widgets/animated_rows.dart';
import 'package:opennutritracker/core/utils/haptics.dart';
import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/features/meal_detail/meal_detail_screen.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/move_intake_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/copy_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/copy_to_profile_sheet.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_all_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/drag_auto_scroller.dart';
import 'package:opennutritracker/core/presentation/widgets/entry_drag.dart';
import 'package:opennutritracker/core/presentation/widgets/intake_card.dart';
import 'package:opennutritracker/core/presentation/widgets/placeholder_card.dart';
import 'package:opennutritracker/core/presentation/widgets/share_qr_dialog.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/vertical_list_popup_menu_selections.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_screen.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_sort_type.dart';
import 'package:opennutritracker/features/home/domain/entity/shared_meal_payload.dart';
import 'package:opennutritracker/features/home/presentation/widgets/copy_from_day_sheet.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/screens/import_meal_scanner_screen.dart';
import 'package:opennutritracker/features/home/presentation/widgets/shared_meal_import_dialogs.dart';
import 'package:opennutritracker/features/home/presentation/widgets/shared_meal_importer.dart';
import 'package:opennutritracker/generated/l10n.dart';

class IntakeVerticalList extends StatefulWidget {
  final DateTime day;
  final String title;
  final IconData listIcon;
  final AddMealType addMealType;
  final List<IntakeEntity> intakeList;
  final bool usesImperialUnits;
  final bool showMealMacros;
  final Function(IntakeEntity intake, TrackedDayEntity? trackedDayEntity)
  onDeleteIntakeCallback;

  /// For one swiped away; [onDeleteIntakeCallback] if null.
  final void Function(IntakeEntity intake)? onSwipeDeleteCallback;
  final Function(BuildContext, IntakeEntity)? onItemLongPressedCallback;
  final Function(bool)? onItemDragCallback;
  final Function(BuildContext, IntakeEntity, bool)? onItemTappedCallback;

  /// ⋮ → Edit on a Quick add entry (see [isQuickAddEntry]); other entries
  /// have no Edit in their menu.
  final Function(BuildContext, IntakeEntity, bool)? onEditQuickAddCallback;
  final Function(
    IntakeEntity intake,
    TrackedDayEntity? trackedDayEntity,
    AddMealType? type,
  )?
  onCopyIntakeCallback;
  final TrackedDayEntity? trackedDayEntity;
  // #150: optional recommended kcal target for this meal section. When
  // supplied and > 0, the section header shows "consumed / target kcal" so
  // someone scanning the day can see at a glance whether breakfast (or any
  // other meal) sat inside the share they had planned for it.
  final double? mealKcalTarget;

  /// Current sort applied to [intakeList]. When non-null (and
  /// [onSortTypeChanged] is also provided), a small sort menu is rendered in
  /// the section header. Callers are responsible for sorting [intakeList]
  /// before it reaches the widget — this field only drives the menu's
  /// highlighted selection.
  final DiarySortType? sortType;

  /// Called when the user picks a new sort option from the section header.
  /// When null, the sort menu is hidden.
  final ValueChanged<DiarySortType>? onSortTypeChanged;

  const IntakeVerticalList({
    super.key,
    required this.day,
    required this.title,
    required this.listIcon,
    required this.addMealType,
    required this.intakeList,
    required this.usesImperialUnits,
    this.showMealMacros = true,
    required this.onDeleteIntakeCallback,
    this.onSwipeDeleteCallback,
    this.onItemLongPressedCallback,
    this.onItemDragCallback,
    this.onItemTappedCallback,
    this.onEditQuickAddCallback,
    this.onCopyIntakeCallback,
    this.trackedDayEntity,
    this.mealKcalTarget,
    this.sortType,
    this.onSortTypeChanged,
  });

  /// Whether a meal section is rendered on Home and in the Diary. A 0 % share
  /// hides an empty section the user opted out of (OMAD, two-meal), but one
  /// that already holds intakes always shows: otherwise those entries count
  /// toward the day's totals with no way to see, edit or delete them (#1305).
  static bool isShown({
    required int sharePct,
    required List<IntakeEntity> intakes,
  }) => sharePct > 0 || intakes.isNotEmpty;

  @override
  State<IntakeVerticalList> createState() => _IntakeVerticalListState();
}

class _IntakeVerticalListState extends State<IntakeVerticalList> {
  /// Entries on their way to another meal: they are not deleted, whichever
  /// section they leave.
  static final Set<String> _movedIds = {};

  final _rowsKey = GlobalKey<AnimatedRowsState<IntakeEntity>>();

  static final _drag = EntryDrag.instance;

  /// Entries that changed section in this very frame.
  static final Set<String> _carriedIds = {};

  /// Each row, to know how high it is.
  final _rowKeys = <String, GlobalKey>{};

  /// Swiped away and still closing. They keep their key: with a new one the
  /// card would be back in its place for the rest of the way.
  final _swiped = <String>{};

  /// The order entries were just put in, shown until the reload brings it;
  /// [_arrived] among them when it came from another section.
  List<String>? _order;
  IntakeEntity? _arrived;
  bool _stored = false;

  /// Entries carried to another section, until the reload drops them.
  final _sent = <String>{};

  /// The row let go last, and how far from its place.
  ({String id, Offset from})? _landing;

  /// The entries as shown: what is loaded, with what was just rearranged.
  List<IntakeEntity> get _shown {
    final left = {
      for (final intake in widget.intakeList)
        if (!_sent.contains(intake.id)) intake.id: intake,
    };
    if (_arrived case final arrived?) {
      left.putIfAbsent(arrived.id, () => arrived);
    }
    return [
      for (final id in _order ?? const <String>[]) ?left.remove(id),
      ...left.values,
    ];
  }

  @override
  void didUpdateWidget(covariant IntakeVerticalList old) {
    super.didUpdateWidget(old);
    final ids = [for (final intake in widget.intakeList) intake.id];
    if (!DateUtils.isSameDay(widget.day, old.day)) {
      _sent.clear();
      _forgetOrder();
    } else {
      _sent.removeWhere((id) => !ids.contains(id));
      if (_order case final order?) {
        final changed = !listEquals(widget.intakeList, old.intakeList);
        if (listEquals(ids, order) || (_stored && changed)) _forgetOrder();
      }
    }
    _rowKeys.removeWhere(
      (id, _) =>
          !ids.contains(id) && id != _arrived?.id && !_swiped.contains(id),
    );
  }

  void _forgetOrder() {
    _order = null;
    _arrived = null;
    _stored = false;
  }

  /// The rows other than the carried one.
  List<IntakeEntity> get _others => [
    for (final intake in _shown)
      if (intake.id != _drag.entry?.id) intake,
  ];

  double _heightOf(IntakeEntity intake) =>
      _rowKeys[intake.id]?.currentContext?.size?.height ?? _drag.size.height;

  Offset? get _rowsOrigin {
    final box = _rowsKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero)
        : null;
  }

  void _onCarriedOver(DragTargetDetails<IntakeEntity> details) {
    if (!mounted) return;
    final origin = _rowsOrigin;
    if (_drag.entry == null || origin == null) return;
    _drag.moveOver(
      this,
      EntryDrag.slotAt(
        details.offset.dy + _drag.size.height / 2 - origin.dy,
        [for (final intake in _others) _heightOf(intake)],
        _drag.size.height,
      ),
      () => _onCarriedOver(details),
    );
  }

  /// How far [offset], where a row was let go, is from place [slot].
  ({String id, Offset from})? _landingAt(int slot, Offset offset) {
    final origin = _rowsOrigin;
    if (origin == null) return null;
    final above = _others
        .take(slot)
        .fold(0.0, (sum, intake) => sum + _heightOf(intake));
    return (
      id: _drag.entry!.id,
      from: offset - origin - Offset(0, above),
    );
  }

  void _onDropped(DragTargetDetails<IntakeEntity> details) {
    final entry = details.data;
    final slot = _drag.gapIn(this);
    if (slot == null) {
      // Not carried here by hand.
      if (entry.type != widget.addMealType.getIntakeType()) {
        _moveIntake(entry, widget.addMealType);
      }
      return;
    }
    final before = [for (final intake in _shown) intake.id];
    final order = [for (final intake in _others) intake.id]
      ..insert(slot, entry.id);
    final landing = _landingAt(slot, details.offset);
    final from = _drag.from;
    final here = identical(from, this);
    Haptics.saved();
    setState(() {
      _landing = landing;
      if (!here || !listEquals(order, before)) {
        _order = order;
        _stored = false;
        if (!here) _arrived = entry;
      }
    });
    if (!here) {
      _carriedIds.add(entry.id);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _carriedIds.remove(entry.id),
      );
      if (from is _IntakeVerticalListState && from.mounted) {
        from._send(entry.id);
      }
    }
    _drag.end();
    if (_order != null && identical(_order, order)) {
      // Placed by hand, so no longer sorted by something else.
      if (widget.sortType case final sort?
          when sort != DiarySortType.timeAdded) {
        widget.onSortTypeChanged?.call(DiarySortType.timeAdded);
      }
      unawaited(_moveIntake(entry, widget.addMealType, order: order));
    }
  }

  void _send(String id) => setState(() => _sent.add(id));

  /// Let go over no section: it goes back to where it was.
  void _onNotDropped(Offset offset) {
    if (mounted && identical(_drag.from, this)) {
      final landing = _landingAt(_drag.home, offset);
      setState(() => _landing = landing);
    }
    _drag.end();
  }

  double get totalKcal {
    return widget.intakeList.fold(
      0,
      (previousValue, element) => previousValue + element.totalKcal,
    );
  }

  double get totalCarbsGram {
    return widget.intakeList.fold(
      0,
      (previousValue, element) => previousValue + element.totalCarbsGram,
    );
  }

  double get totalFatsGram {
    return widget.intakeList.fold(
      0,
      (previousValue, element) => previousValue + element.totalFatsGram,
    );
  }

  double get totalProteinsGram {
    return widget.intakeList.fold(
      0,
      (previousValue, element) => previousValue + element.totalProteinsGram,
    );
  }

  // #150: only show a header when we have something to say — either some
  // food was logged, or a recommended target exists so the section can read
  // "0 / 600 kcal" before anything is logged.
  bool get _hasMealKcalTarget =>
      widget.mealKcalTarget != null && widget.mealKcalTarget! > 0;

  bool get _shouldShowHeaderSummary => totalKcal > 0 || _hasMealKcalTarget;

  String _buildHeaderSummary(BuildContext context) {
    final consumed = EnergyDisplay.formatValue(context, totalKcal);
    final kcalLine = _hasMealKcalTarget
        ? S
              .of(context)
              .diaryMealKcalConsumedOfTarget(
                consumed,
                EnergyDisplay.formatValue(context, widget.mealKcalTarget!),
              )
        : EnergyDisplay.formatWithUnit(context, totalKcal);
    if (widget.showMealMacros && totalKcal > 0) {
      return '$kcalLine\n'
          '${totalCarbsGram.round()} ${S.of(context).carbsLabelShort}  '
          '${totalFatsGram.round()} ${S.of(context).fatLabelShort}  '
          '${totalProteinsGram.round()} ${S.of(context).proteinLabelShort}';
    }
    return kcalLine;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final accent = Theme.of(context).colorScheme.primary;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(
            Dimens.spacing16,
            Dimens.spacing20,
            Dimens.spacing12,
            Dimens.spacing8,
          ),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(Dimens.spacing8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: Dimens.borderRadiusS,
                ),
                child: Icon(widget.listIcon, size: 20, color: accent),
              ),
              const SizedBox(width: Dimens.spacing12),
              Expanded(
                child: AutoSizeText(
                  widget.title,
                  maxLines: 1,
                  minFontSize: 14,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleLarge?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: Dimens.spacing8),
              if (_shouldShowHeaderSummary)
                // All of its share, so the menu is at the edge everywhere.
                Expanded(
                  child: Text(
                    _buildHeaderSummary(context),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: palette.textMuted,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                    textAlign: TextAlign.end,
                  ),
                ),
              if (widget.onSortTypeChanged != null && totalKcal > 0)
                _buildSortMenu(context),
              Semantics(
                identifier: 'intake-section-menu',
                // Tight bounds: without this the node inherits the flex
                // Row's full-width box and coordinate taps miss the button.
                container: true,
                child: PopupMenuButton<VerticalListPopupMenuSelections>(
                  icon: Icon(Icons.more_vert_rounded, color: palette.textMuted),
                  shape: Dimens.shapeM,
                  onSelected:
                      (VerticalListPopupMenuSelections selection) async {
                        // The section as it was when the menu was used: the
                        // Diary can move on to another day while a dialog is
                        // open (#1360), rebuilding this list for that day.
                        final intakes = widget.intakeList;
                        final onDeleteIntake = widget.onDeleteIntakeCallback;
                        final trackedDay = widget.trackedDayEntity;
                        switch (selection) {
                          case VerticalListPopupMenuSelections.onCopy:
                            final copyDialog = CopyDialog(
                              initialValue: widget.addMealType,
                            );
                            final selectedMealType =
                                await showDialog<AddMealType>(
                                  context: context,
                                  builder: (context) => copyDialog,
                                );
                            if (selectedMealType != null) {
                              for (IntakeEntity intake in intakes) {
                                widget.onCopyIntakeCallback!(
                                  intake,
                                  null,
                                  selectedMealType,
                                );
                              }
                            }
                            break;
                          case VerticalListPopupMenuSelections.onCopyFromDay:
                            await _copyFromDay(context);
                          case VerticalListPopupMenuSelections.onDelete:
                            final shouldDeleteIntakes = await showDialog<bool>(
                              context: context,
                              builder: (context) => const DeleteAllDialog(),
                            );
                            if (shouldDeleteIntakes != null) {
                              for (IntakeEntity intake in intakes) {
                                onDeleteIntake(intake, trackedDay);
                              }
                              break;
                            }
                          case VerticalListPopupMenuSelections.onShare:
                            if (context.mounted) {
                              await _shareIntakes(
                                intakes,
                                title: S.of(context).shareMealLabel,
                                fileBaseName: 'meal_qr',
                              );
                            }
                          case VerticalListPopupMenuSelections.onImport:
                            if (context.mounted) {
                              Navigator.of(context).pushNamed(
                                NavigationOptions.importMealScannerRoute,
                                arguments: ImportMealScannerArguments(
                                  widget.addMealType.getIntakeType(),
                                  widget.addMealType,
                                  widget.day,
                                ),
                              );
                            }
                          case VerticalListPopupMenuSelections.onImportCode:
                            final payload = await showDialog<SharedMealPayload>(
                              context: context,
                              builder: (_) => const SharedMealCodeDialog(),
                            );
                            if (payload != null && context.mounted) {
                              final imported = await SharedMealImporter(
                                context,
                                widget.addMealType.getIntakeType(),
                                widget.addMealType,
                                widget.day,
                              ).importPayload(payload);
                              if (imported && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      S.of(context).importMealSuccessLabel,
                                    ),
                                  ),
                                );
                              }
                            }
                        }
                      },
                  itemBuilder: (BuildContext context) =>
                      <PopupMenuEntry<VerticalListPopupMenuSelections>>[
                        if (widget.onCopyIntakeCallback != null &&
                            totalKcal > 0)
                          PopupMenuItem<VerticalListPopupMenuSelections>(
                            value: VerticalListPopupMenuSelections.onCopy,
                            child: Text(S.of(context).dialogCopyLabel),
                          ),
                        PopupMenuItem<VerticalListPopupMenuSelections>(
                          value: VerticalListPopupMenuSelections.onCopyFromDay,
                          child: Semantics(
                            identifier: 'intake-copy-from-day',
                            child: Text(S.of(context).copyFromDayLabel),
                          ),
                        ),
                        if (totalKcal > 0)
                          PopupMenuItem<VerticalListPopupMenuSelections>(
                            value: VerticalListPopupMenuSelections.onDelete,
                            child: Text(S.of(context).deleteAllLabel),
                          ),
                        if (totalKcal > 0)
                          PopupMenuItem<VerticalListPopupMenuSelections>(
                            value: VerticalListPopupMenuSelections.onShare,
                            child: Text(S.of(context).shareMealLabel),
                          ),
                        PopupMenuItem<VerticalListPopupMenuSelections>(
                          value: VerticalListPopupMenuSelections.onImport,
                          child: Text(S.of(context).importMealLabel),
                        ),
                        PopupMenuItem<VerticalListPopupMenuSelections>(
                          value: VerticalListPopupMenuSelections.onImportCode,
                          child: Semantics(
                            identifier: 'intake-import-meal-code',
                            child: Text(S.of(context).pasteCodeLabel),
                          ),
                        ),
                      ],
                ),
              ),
            ],
          ),
        ),
        DragTarget<IntakeEntity>(
          // On its own section an entry only changes place. Asked before the
          // drag has told [EntryDrag] about itself.
          onWillAcceptWithDetails: (details) =>
              details.data.type != widget.addMealType.getIntakeType() ||
              _shown.any((intake) => intake.id == details.data.id),
          onMove: _onCarriedOver,
          onLeave: (_) => _drag.leave(this),
          onAcceptWithDetails: _onDropped,
          builder: (context, candidateData, rejectedData) {
            final isDropTarget = candidateData.any(
              (intake) => intake?.type != widget.addMealType.getIntakeType(),
            );
            return AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: const EdgeInsets.symmetric(horizontal: Dimens.spacing8),
              decoration: BoxDecoration(
                color: isDropTarget
                    ? accent.withValues(alpha: 0.08)
                    : Colors.transparent,
                borderRadius: Dimens.borderRadiusM,
                border: Border.all(
                  color: isDropTarget ? accent : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Column(
                children: [
                  ListenableBuilder(
                    listenable: _drag,
                    builder: (context, _) => _buildRows(context, palette),
                  ),
                  PlaceholderCard(
                    day: widget.day,
                    onTap: () => _onPlaceholderCardTapped(context),
                    firstListElement: true,
                    semanticIdentifier: 'add-meal-placeholder',
                    label: S.of(context).addToSectionLabel(widget.title),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildRows(BuildContext context, AppPalette palette) {
    final gap = _drag.gapIn(this);
    final others = [for (final intake in _others) intake.id];
    return Column(
      children: [
        AnimatedRows<IntakeEntity>(
          key: _rowsKey,
          items: _shown,
          idOf: (intake) => intake.id,
          day: widget.day,
          wasMoved: _movedIds.remove,
          wasCarried: _carriedIds.contains,
          builder: (context, intake) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EntryGap(open: gap != null && others.indexOf(intake.id) == gap),
              EntryPlace(
                carried: intake.id == _drag.entry?.id,
                child: KeyedSubtree(
                  key: _rowKeys.putIfAbsent(intake.id, GlobalKey.new),
                  child: EntryLanding(
                    from: _landing?.id == intake.id ? _landing!.from : null,
                    onLanded: () => setState(() => _landing = null),
                    child: _buildSwipeToDelete(
                      context,
                      palette,
                      intake,
                      _buildDraggableIntake(context, intake),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        EntryGap(open: gap == others.length),
      ],
    );
  }

  /// Swiping a row left deletes it.
  Widget _buildSwipeToDelete(
    BuildContext context,
    AppPalette palette,
    IntakeEntity intakeEntity,
    Widget child,
  ) {
    final errorScheme = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey('swipe-${intakeEntity.id}'),
      direction: DismissDirection.endToStart,
      background: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Dimens.spacing16,
          vertical: Dimens.spacing4,
        ),
        child: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: Dimens.spacing20),
          decoration: BoxDecoration(
            color: errorScheme.errorContainer,
            borderRadius: Dimens.borderRadiusM,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                S.of(context).swipeToDeleteLabel,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: errorScheme.onErrorContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: Dimens.spacing8),
              Icon(Icons.delete_rounded, color: errorScheme.onErrorContainer),
            ],
          ),
        ),
      ),
      confirmDismiss: (_) async {
        Haptics.removed();
        _swiped.add(intakeEntity.id);
        final onSwipeDelete = widget.onSwipeDeleteCallback;
        if (onSwipeDelete != null) {
          onSwipeDelete(intakeEntity);
        } else {
          widget.onDeleteIntakeCallback(intakeEntity, widget.trackedDayEntity);
        }
        // Slides out right away: the list itself only drops the entry once
        // the delete is stored and the page reloads.
        await _rowsKey.currentState?.leave(intakeEntity.id);
        _swiped.remove(intakeEntity.id);
        return true;
      },
      child: child,
    );
  }

  /// Long-press picks a row up; the others make way for it, in its own meal
  /// section or another. The page scrolls while the row is held near the top
  /// or bottom.
  Widget _buildDraggableIntake(
    BuildContext context,
    IntakeEntity intakeEntity,
  ) {
    final carried = _drag.entry?.id == intakeEntity.id;
    return LongPressDraggable<IntakeEntity>(
      key: ValueKey(intakeEntity.id),
      data: intakeEntity,
      // One at a time, whichever section it is in.
      maxSimultaneousDrags: _drag.entry == null || carried ? 1 : 0,
      onDragStarted: () {
        _drag.start(
          intakeEntity,
          this,
          _shown.indexWhere((intake) => intake.id == intakeEntity.id),
          _rowKeys[intakeEntity.id]?.currentContext?.size ??
              Size(MediaQuery.sizeOf(context).width, 76),
        );
        DragAutoScroller.instance.start(context, onTick: _drag.lookAgain);
        widget.onItemDragCallback?.call(true);
      },
      onDragUpdate: (details) {
        _drag.sideways.value = details.delta.dx;
        DragAutoScroller.instance.update(details.globalPosition);
      },
      // Not onDragEnd: that is skipped once this row has been scrolled away
      // and disposed mid-drag, and the scrolling would never stop.
      onDragCompleted: () {
        DragAutoScroller.instance.stop();
        _drag.end();
        widget.onItemDragCallback?.call(false);
      },
      onDraggableCanceled: (_, offset) {
        DragAutoScroller.instance.stop();
        _onNotDropped(offset);
        widget.onItemDragCallback?.call(false);
      },
      feedback: Material(
        color: Colors.transparent,
        child: Builder(
          // As wide as the row it was, so that it lifts straight off it.
          builder: (context) => SizedBox(
            width: _drag.size.width,
            child: CarriedEntry(
              child: IntakeCard(
                key: ValueKey('fb-${intakeEntity.id}'),
                intake: intakeEntity,
                // Only so that it keeps its menu button, and its look.
                onMove: () {},
                firstListElement: false,
                usesImperialUnits: widget.usesImperialUnits,
                sortType: widget.sortType,
              ),
            ),
          ),
        ),
      ),
      // Closed by [EntryPlace]; the gap shows where it would land.
      childWhenDragging: SizedBox(
        height: carried ? _drag.size.height : null,
        width: double.infinity,
      ),
      child: IntakeCard(
        key: ValueKey(intakeEntity.id),
        intake: intakeEntity,
        onItemLongPressed: widget.onItemLongPressedCallback,
        onItemTapped: widget.onItemTappedCallback,
        onEdit: _quickAddEditFor(context, intakeEntity),
        onMove: () => _pickMealAndMove(context, intakeEntity),
        onCopy: widget.onCopyIntakeCallback == null
            ? null
            : () => _pickMealAndCopy(context, intakeEntity),
        onShare: () => _shareIntakes(
          [intakeEntity],
          title: S.of(context).shareFoodLabel,
          fileBaseName: 'food_qr',
        ),
        firstListElement: false,
        usesImperialUnits: widget.usesImperialUnits,
        sortType: widget.sortType,
      ),
    );
  }

  VoidCallback? _quickAddEditFor(BuildContext context, IntakeEntity intake) {
    final edit = widget.onEditQuickAddCallback;
    if (edit == null || !isQuickAddEntry(intake)) return null;
    return () => edit(context, intake, widget.usesImperialUnits);
  }

  Future<void> _pickMealAndMove(
    BuildContext context,
    IntakeEntity intakeEntity,
  ) async {
    final target = await showDialog<AddMealType>(
      context: context,
      builder: (context) => CopyDialog(
        initialValue: widget.addMealType,
        title: S.of(context).moveDialogTitle,
      ),
    );
    if (target != null && target != widget.addMealType) {
      await _moveIntake(intakeEntity, target);
    }
  }

  Future<void> _pickMealAndCopy(
    BuildContext context,
    IntakeEntity intakeEntity,
  ) async {
    final onCopy = widget.onCopyIntakeCallback;
    final target = await showDialog<AddMealType>(
      context: context,
      builder: (context) => CopyDialog(initialValue: widget.addMealType),
    );
    if (target != null && onCopy != null) {
      onCopy(intakeEntity, null, target);
    }
  }

  Future<void> _shareIntakes(
    List<IntakeEntity> intakes, {
    required String title,
    required String fileBaseName,
  }) async {
    final code = SharedMealPayload.fromIntakeList(
      intakes,
      recipeRepository: locator<RecipeRepository>(),
    ).toJsonString();
    final hasOtherProfiles =
        locator<GetProfilesUsecase>().getProfiles().length > 1;
    await showDialog(
      context: context,
      builder: (_) => ShareQrDialog(
        title: title,
        code: code,
        fileBaseName: fileBaseName,
        onCopyToProfile: hasOtherProfiles
            ? () => showCopyToProfileSheet(context, intakes)
            : null,
      ),
    );
  }

  Widget _buildSortMenu(BuildContext context) {
    final current = widget.sortType ?? DiarySortType.timeAdded;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    return Semantics(
      identifier: 'diary-section-sort-menu',
      child: PopupMenuButton<DiarySortType>(
        tooltip: S.of(context).diarySortByLabel,
        icon: Icon(Icons.sort_rounded, color: palette.textMuted),
        shape: Dimens.shapeM,
        initialValue: current,
        onSelected: (sort) => widget.onSortTypeChanged?.call(sort),
        itemBuilder: (context) => <PopupMenuEntry<DiarySortType>>[
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.timeAdded,
            checked: current == DiarySortType.timeAdded,
            child: Text(S.of(context).diarySortByTime),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.kcal,
            checked: current == DiarySortType.kcal,
            child: Text(S.of(context).diarySortByKcal),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.protein,
            checked: current == DiarySortType.protein,
            child: Text(S.of(context).diarySortByProtein),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.carbs,
            checked: current == DiarySortType.carbs,
            child: Text(S.of(context).diarySortByCarbs),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.fat,
            checked: current == DiarySortType.fat,
            child: Text(S.of(context).diarySortByFat),
          ),
        ],
      ),
    );
  }

  /// ⋮ → Copy from another day: the entries picked are logged again on
  /// the day this section shows, which stays the day it was opened on
  /// should the Diary move on meanwhile (#1360).
  Future<void> _copyFromDay(BuildContext context) async {
    final day = widget.day;
    final copies = await CopyFromDaySheet.show(
      context,
      targetDay: day,
      mealType: widget.addMealType,
      usesImperialUnits: widget.usesImperialUnits,
    );
    if (!context.mounted) return;
    await logCopies(
      context,
      day: day,
      copies: copies,
      done: (s) => s.copyFromDayDone(copies.length),
    );
  }

  void _onPlaceholderCardTapped(BuildContext context) {
    Navigator.pushNamed(
      context,
      NavigationOptions.addMealRoute,
      arguments: AddMealScreenArguments(widget.addMealType, widget.day),
    );
  }

  /// Moves [entity] to meal [target], or with its own only to another
  /// place in [order].
  Future<void> _moveIntake(
    IntakeEntity entity,
    AddMealType target, {
    List<String>? order,
  }) async {
    final elsewhere = entity.type != target.getIntakeType();
    // Only the entry's meal changes, in place: its day and that day's totals
    // stay as they are. The old add-then-delete debited the delete from
    // today's totals even for an entry on a past Diary day.
    if (elsewhere) _movedIds.add(entity.id);
    final moved = await locator<MoveIntakeUsecase>().moveIntake(
      entity,
      target.getIntakeType(),
      order: order,
    );

    if (moved == null) _movedIds.remove(entity.id);
    if (order != null && mounted && identical(order, _order)) {
      // Not stored, such as deleted meanwhile on another phone: as it was.
      setState(() => moved == null ? _forgetOrder() : _stored = true);
    }

    locator<HomeBloc>().add(const LoadItemsEvent());
    locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());

    if (elsewhere && moved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            S.of(context).itemMovedSnackbar(target.getTypeName(context)),
          ),
        ),
      );
    }
  }
}
