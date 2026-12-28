import 'dart:io';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/core/utils/serving_label_localizer.dart';
import 'package:opennutritracker/core/utils/image_decode_size.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/meal_value_unit_text.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_sort_type.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// A logged intake, rendered as a full-width row: a rounded thumbnail, the meal
/// name and amount, and the energy on the trailing edge. Replaces the old
/// 120x120 tile so a day's meals read as a clean scannable list.
class IntakeCard extends StatelessWidget {
  static const double thumbSize = 52;

  final IntakeEntity intake;
  final Function(BuildContext, IntakeEntity)? onItemLongPressed;
  final Function(BuildContext, IntakeEntity, bool)? onItemTapped;
  final VoidCallback? onShare;
  final VoidCallback? onMove;
  final VoidCallback? onCopy;

  /// ⋮ → Edit; given for Quick add entries only, whose name, calories and
  /// macros are their own. Others open in their food screen on a tap.
  final VoidCallback? onEdit;
  final bool firstListElement;
  final bool usesImperialUnits;
  final DiarySortType? sortType;

  const IntakeCard({
    required super.key,
    required this.intake,
    this.onItemLongPressed,
    this.onItemTapped,
    this.onShare,
    this.onMove,
    this.onCopy,
    this.onEdit,
    required this.firstListElement,
    required this.usesImperialUnits,
    this.sortType,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(Dimens.radiusM);
    final s = S.of(context);
    final macro = switch (sortType) {
      DiarySortType.protein => (intake.totalProteinsGram, s.proteinLabel),
      DiarySortType.carbs => (intake.totalCarbsGram, s.carbsLabel),
      DiarySortType.fat => (intake.totalFatsGram, s.fatLabel),
      _ => null,
    };
    final macroValue = macro == null
        ? null
        : NumberFormat.decimalPatternDigits(
            locale: Localizations.localeOf(context).toString(),
            decimalDigits: 1,
          ).format(macro.$1);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Dimens.spacing16,
        vertical: Dimens.spacing4,
      ),
      child: PressScale(child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: onItemTapped != null
              ? () => onTappedItem(context, usesImperialUnits)
              : null,
          onLongPress: onItemLongPressed != null
              ? () => onLongPressedItem(context)
              : null,
          child: AppCard(
            borderRadius: Dimens.radiusM,
            padding: const EdgeInsets.all(Dimens.spacing12),
            child: Row(
              children: [
                _Thumbnail(intake: intake, palette: palette),
                const SizedBox(width: Dimens.spacing12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AutoSizeText(
                        intake.meal.name ?? "?",
                        style: textTheme.titleSmall?.copyWith(color: palette.textStrong),
                        maxLines: 1,
                        minFontSize: 11,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      MealValueUnitText(
                        value: intake.amount,
                        meal: intake.meal,
                        // Logged in servings: the count first, "2 slices ·
                        // 76 g", not only the weight.
                        prefix: _servingsPrefix(s),
                        usesImperialUnits: usesImperialUnits,
                        textStyle: textTheme.bodySmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.4,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (macro != null)
                        Text(
                          '$macroValue ${s.gramUnit} ${macro.$2}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelMedium?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      Text(
                        EnergyDisplay.formatWithUnit(context, intake.totalKcal),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: macro == null
                            ? textTheme.labelMedium?.copyWith(
                                color: palette.textStrong,
                                fontWeight: FontWeight.w700,
                              )
                            : textTheme.bodySmall?.copyWith(
                                color: palette.textMuted,
                              ),
                      ),
                    ],
                  ),
                ),
                if (onEdit != null ||
                    onShare != null ||
                    onMove != null ||
                    onCopy != null)
                  Semantics(
                    identifier: 'intake-item-menu',
                    container: true,
                    child: PopupMenuButton<void>(
                      icon: Icon(
                        Icons.more_vert_rounded,
                        color: palette.textMuted,
                      ),
                      shape: Dimens.shapeM,
                      itemBuilder: (_) => [
                        if (onEdit != null)
                          PopupMenuItem<void>(
                            onTap: onEdit,
                            child: Semantics(
                              identifier: 'intake-edit-food',
                              child: Text(s.editEntryLabel),
                            ),
                          ),
                        if (onMove != null)
                          PopupMenuItem<void>(
                            onTap: onMove,
                            child: Semantics(
                              identifier: 'intake-move-food',
                              child: Text(s.moveToMealLabel),
                            ),
                          ),
                        if (onCopy != null)
                          PopupMenuItem<void>(
                            onTap: onCopy,
                            child: Semantics(
                              identifier: 'intake-copy-food',
                              child: Text(s.dialogCopyLabel),
                            ),
                          ),
                        if (onShare != null)
                          PopupMenuItem<void>(
                            onTap: onShare,
                            child: Semantics(
                              identifier: 'intake-share-food',
                              child: Text(s.shareFoodLabel),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      )),
    );
  }

  /// "2 slices · " for an entry logged in servings; empty otherwise, or
  /// for a named portion, whose weight a stored entry no longer knows.
  String _servingsPrefix(S s) {
    if (intake.unit != UnitDropdownItem.serving.toString()) return '';
    final perServing = intake.meal.scalableServingQuantity;
    if (perServing == null || perServing <= 0) return '';
    final count = intake.amount / perServing;
    return '${servingCountLabel(s, intake.meal.servingSize, count)} · ';
  }

  void onLongPressedItem(BuildContext context) {
    onItemLongPressed?.call(context, intake);
  }

  void onTappedItem(BuildContext context, bool usesImperialUnits) {
    onItemTapped?.call(context, intake, usesImperialUnits);
  }
}

/// The leading thumbnail: a user photo, the remote OFF/FDC image, or a soft
/// fallback chip with a food icon — clipped to a rounded square.
class _Thumbnail extends StatelessWidget {
  final IntakeEntity intake;
  final AppPalette palette;

  const _Thumbnail({required this.intake, required this.palette});

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (intake.meal.localImagePath != null) {
      content = _LocalMealImage(relativePath: intake.meal.localImagePath!);
    } else if (intake.meal.mainImageUrl != null) {
      content = CachedNetworkImage(
        cacheManager: locator<CacheManager>(),
        memCacheWidth: decodeWidthFor(context, IntakeCard.thumbSize),
        imageUrl: intake.meal.mainImageUrl ?? "",
        fit: BoxFit.cover,
        errorWidget: (context, url, error) => _fallback(),
        placeholder: (context, url) => _fallback(),
      );
    } else {
      content = _fallback();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(Dimens.radiusS),
      child: SizedBox(
        width: IntakeCard.thumbSize,
        height: IntakeCard.thumbSize,
        child: content,
      ),
    );
  }

  Widget _fallback() => Container(
        color: palette.surfaceMuted,
        child: Icon(Icons.restaurant_rounded, color: palette.textMuted, size: 24),
      );
}

class _LocalMealImage extends StatefulWidget {
  final String relativePath;

  const _LocalMealImage({required this.relativePath});

  @override
  State<_LocalMealImage> createState() => _LocalMealImageState();
}

class _LocalMealImageState extends State<_LocalMealImage> {
  // Resolved once, not on every rebuild of the row: a new future each
  // build made the photo blink out and back on every Home refresh.
  late Future<String> _path = UserImageStorage.absolutePath(
    widget.relativePath,
  );

  @override
  void didUpdateWidget(covariant _LocalMealImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.relativePath != widget.relativePath) {
      _path = UserImageStorage.absolutePath(widget.relativePath);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _path,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        // A missing file shows nothing, through the decoder's own error
        // path rather than a blocking existsSync on the UI thread.
        return Image.file(
          File(snapshot.data!),
          fit: BoxFit.cover,
          cacheWidth: decodeWidthFor(context, IntakeCard.thumbSize),
          errorBuilder: (context, error, stack) => const SizedBox.shrink(),
        );
      },
    );
  }
}
