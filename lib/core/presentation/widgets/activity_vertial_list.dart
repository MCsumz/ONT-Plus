import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_dialog.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/activity_card.dart';
import 'package:opennutritracker/core/presentation/widgets/placeholder_card.dart';
import 'package:opennutritracker/core/presentation/widgets/share_qr_dialog.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_activity/presentation/add_activity_screen.dart';
import 'package:opennutritracker/features/home/domain/entity/shared_activity_payload.dart';
import 'package:opennutritracker/generated/l10n.dart';

enum _ActivityPopupMenuSelection { onCopy, onShare, onImport }

class ActivityVerticalList extends StatefulWidget {
  final DateTime day;
  final String title;
  final List<UserActivityEntity> userActivityList;
  final Function(BuildContext, UserActivityEntity) onItemLongPressedCallback;
  final Function(BuildContext, UserActivityEntity)? onItemTappedCallback;
  final Function(bool isDragging)? onItemDragCallback;
  final Function(UserActivityEntity)? onCopyActivityCallback;

  /// Deletes an activity swiped left and confirmed; null turns swiping off.
  final Future<void> Function(UserActivityEntity)? onSwipeDeleteCallback;

  const ActivityVerticalList({
    super.key,
    required this.day,
    required this.title,
    required this.userActivityList,
    required this.onItemLongPressedCallback,
    this.onItemTappedCallback,
    this.onItemDragCallback,
    this.onCopyActivityCallback,
    this.onSwipeDeleteCallback,
  });

  @override
  State<ActivityVerticalList> createState() => _ActivityVerticalListState();
}

class _ActivityVerticalListState extends State<ActivityVerticalList> {
  /// Rows swiped away and confirmed, hidden until the reload drops them.
  final Set<String> _swipedIds = {};

  @override
  void didUpdateWidget(covariant ActivityVerticalList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final listed = widget.userActivityList.map((a) => a.id).toSet();
    _swipedIds.removeWhere((id) => !listed.contains(id));
  }

  /// Swiping an activity left asks to delete it, as for foods; the row
  /// only goes once confirmed.
  Widget _swipeToDelete(UserActivityEntity activity, Widget child) {
    final onDelete = widget.onSwipeDeleteCallback;
    if (onDelete == null) return child;
    final colorScheme = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey('swipe-activity-${activity.id}'),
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
            color: colorScheme.errorContainer,
            borderRadius: Dimens.borderRadiusM,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                S.of(context).swipeToDeleteLabel,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: colorScheme.onErrorContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: Dimens.spacing8),
              Icon(Icons.delete_rounded, color: colorScheme.onErrorContainer),
            ],
          ),
        ),
      ),
      confirmDismiss: (_) async {
        // The callback as it was when the swipe began: the Diary can move
        // on to another day while the dialog is open (#1360).
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => const DeleteDialog(),
        );
        if (confirmed != true) return false;
        await onDelete(activity);
        return true;
      },
      onDismissed: (_) {
        if (mounted) setState(() => _swipedIds.add(activity.id));
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(
              Dimens.spacing16, Dimens.spacing16, Dimens.spacing16, Dimens.spacing8),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Icon(
                UserActivityEntity.getIconData(),
                size: 24,
                color: Theme.of(context).colorScheme.onSurface,
              ),
              const SizedBox(width: Dimens.spacing8),
              Expanded(
                child: AutoSizeText(
                  widget.title,
                  maxLines: 1,
                  minFontSize: 14,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(width: Dimens.spacing8),
              PopupMenuButton<_ActivityPopupMenuSelection>(
                onSelected: (_ActivityPopupMenuSelection selection) async {
                  switch (selection) {
                    case _ActivityPopupMenuSelection.onCopy:
                      for (final activity in widget.userActivityList) {
                        widget.onCopyActivityCallback!(activity);
                      }
                    case _ActivityPopupMenuSelection.onShare:
                      if (context.mounted) {
                        final code = SharedActivityPayload
                                .fromUserActivityList(widget.userActivityList)
                            .toJsonString();
                        await showDialog(
                          context: context,
                          builder: (_) => ShareQrDialog(
                            title: S.of(context).shareActivityLabel,
                            code: code,
                            fileBaseName: 'workout_qr',
                          ),
                        );
                      }
                    case _ActivityPopupMenuSelection.onImport:
                      if (context.mounted) {
                        Navigator.of(context).pushNamed(
                          NavigationOptions.importActivityScannerRoute,
                        );
                      }
                  }
                },
                itemBuilder: (BuildContext context) =>
                    <PopupMenuEntry<_ActivityPopupMenuSelection>>[
                  if (widget.onCopyActivityCallback != null &&
                      widget.userActivityList.isNotEmpty)
                    PopupMenuItem<_ActivityPopupMenuSelection>(
                      value: _ActivityPopupMenuSelection.onCopy,
                      child: Text(S.of(context).dialogCopyLabel),
                    ),
                  if (widget.userActivityList.isNotEmpty)
                    PopupMenuItem<_ActivityPopupMenuSelection>(
                      value: _ActivityPopupMenuSelection.onShare,
                      child: Text(S.of(context).shareActivityLabel),
                    ),
                  PopupMenuItem<_ActivityPopupMenuSelection>(
                    value: _ActivityPopupMenuSelection.onImport,
                    child: Text(S.of(context).importActivityLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
        Column(
          children: [
            for (final userActivity in widget.userActivityList)
              if (!_swipedIds.contains(userActivity.id))
                _swipeToDelete(
                  userActivity,
                  ActivityCard(
                    activityEntity: userActivity,
                    onItemLongPressed: widget.onItemLongPressedCallback,
                    onItemTapped: widget.onItemTappedCallback,
                    onItemDragCallback: widget.onItemDragCallback,
                    firstListElement: false,
                  ),
                ),
            PlaceholderCard(
              day: widget.day,
              onTap: () => _onPlaceholderCardTapped(context),
              firstListElement: true,
              semanticIdentifier: 'add-activity-placeholder',
              label: S.of(context).addToSectionLabel(widget.title),
            ),
          ],
        ),
      ],
    );
  }

  void _onPlaceholderCardTapped(BuildContext context) {
    Navigator.of(context).pushNamed(
      NavigationOptions.addActivityRoute,
      arguments: AddActivityScreenArguments(day: widget.day),
    );
  }
}
