import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:image_picker/image_picker.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/data_source/custom_meal_data_source.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/core/utils/image_decode_size.dart';
import 'package:opennutritracker/core/data/dbo/intake_type_dbo.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/meal_value_unit_text.dart';
import 'package:opennutritracker/core/presentation/widgets/image_full_screen.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/demo/unsplash_attribution.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/presentation/log_tray.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/presentation/widgets/favourite_toggle_button.dart';
import 'package:opennutritracker/features/edit_meal/presentation/edit_meal_screen.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/daily_kcal_overview.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_detail_bottom_sheet.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_detail_macro_nutrients.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_detail_nutriments_table.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_info_button.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_placeholder.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_title_expanded.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/off_disclaimer.dart';
import 'package:opennutritracker/features/meal_detail/util/meal_quantity_converter.dart';
import 'package:opennutritracker/generated/l10n.dart';

class MealDetailScreen extends StatefulWidget {
  const MealDetailScreen({super.key});

  /// Takes or picks a photo for a logged entry and stores it under
  /// [ownerId]; completes with its relative path, or null when the user
  /// backed out. Swapped in tests, which have no camera.
  @visibleForTesting
  static EntryPhotoPicker pickEntryPhoto = _pickAndStoreEntryPhoto;

  @override
  State<MealDetailScreen> createState() => _MealDetailScreenState();
}

class _MealDetailScreenState extends State<MealDetailScreen> {
  static const _containerSize = 350.0;

  static const String _initialQuantityMetric = '100';
  static const String _initialQuantityImperial = '1';

  final log = Logger('ItemDetailScreen');

  late MealDetailBloc _mealDetailBloc;
  final _scrollController = ScrollController();

  late MealEntity meal;
  late DateTime _day;
  late IntakeTypeEntity intakeTypeEntity;

  final quantityTextController = TextEditingController();
  late bool _usesImperialUnits;
  LogTray? _logTray;

  /// Set when the screen was opened from an entry already logged: it is
  /// pre-filled with that entry, and the button saves the change back
  /// instead of logging the food again.
  IntakeEntity? _editingIntake;

  /// The logged entry's photo as it stands in the editor: the one it was
  /// logged with until the user adds, replaces or removes it.
  String? _entryPhoto;

  /// Photos stored while this editor was open, and the one that was saved
  /// with the entry, if any; the rest are deleted when the screen closes.
  final List<String> _pickedPhotos = [];
  String? _savedPhoto;
  bool _pickingPhoto = false;

  /// The entry's name while editing a Quick add entry, which (unlike a
  /// food from a database or the custom food library) has no other place
  /// its name comes from; null when the name is not editable.
  TextEditingController? _nameController;
  bool _showMicronutrients = false;
  // #1126: preloaded from `ConfigEntity.defaultToRawFoodUnits`. False keeps
  // the pre-existing "serving wins whenever one exists" default; true
  // steers `_applyInitialSelection` to grams/oz (or ml/fl oz) instead.
  bool _defaultToRawFoodUnits = false;

  String _initialUnit = "";
  String _initialQuantity = "";

  // Set on the first didChangeDependencies pass, which is the only one that
  // reads the route arguments and requests hydration (see there).
  bool _argumentsRead = false;
  bool _userChangedSelection = false;

  /// True while `_applyInitialSelection` is running. The bottom sheet's
  /// text-change listener echoes every write to `quantityTextController`
  /// back through [onQuantityOrUnitChanged], including the ones this
  /// method makes itself, and its `widget.selectedUnit` is the last
  /// rendered value — not the unit we're currently switching to. Without
  /// this guard the echo would (a) dispatch a stale-unit UpdateKcalEvent
  /// on top of the explicit one below, (b) flip [_userChangedSelection]
  /// to true although nobody touched anything, and (c) call
  /// `_scrollToCalorieText` on open — enough scroll to collapse the app
  /// bar and push the product image out of view.
  bool _applyingInitialSelection = false;

  // Scroll distance from expandedHeight down to the collapsed SliverAppBar
  // (toolbar + bottom bar): 268-124 with the DailyKcalOverview bottom bar,
  // 200-56 without it — always 144 either way, so no need to key it off
  // dayKcalGoal.
  static const double _collapseScrollThreshold = 144.0;
  bool _showAppBarTitle = false;

  @override
  void initState() {
    _mealDetailBloc = locator<MealDetailBloc>();
    _loadDetailPreferences();
    _scrollController.addListener(_handleScroll);
    super.initState();
  }

  @override
  void dispose() {
    // Photos picked here and not saved with the entry (backed out, or
    // replaced again before saving) would otherwise stay on the phone.
    for (final photo in _pickedPhotos) {
      if (photo != _savedPhoto) UserImageStorage.delete(photo);
    }
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    quantityTextController.dispose();
    _nameController?.dispose();
    super.dispose();
  }

  void _handleScroll() {
    final show = _scrollController.offset >= _collapseScrollThreshold - 4;
    if (show != _showAppBarTitle) {
      setState(() => _showAppBarTitle = show);
    }
  }

  Future<void> _loadDetailPreferences() async {
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!mounted) return;
    final wasSelectionInitialised = _initialUnit != "";
    setState(() {
      _showMicronutrients = config.showMicronutrients;
      _defaultToRawFoodUnits = config.defaultToRawFoodUnits;
    });
    // #1126: the config read is async, so `_applyInitialSelection` may have
    // already run with the fallback default of "prefer serving". Re-pick
    // if the user hasn't touched selection yet, so opting into raw units
    // still switches the very first render's dropdown to grams/oz.
    if (wasSelectionInitialised &&
        _defaultToRawFoodUnits &&
        !_userChangedSelection) {
      _initialUnit = "";
      _initialQuantity = "";
      _applyInitialSelection();
    }
  }

  @override
  void didChangeDependencies() {
    // `ModalRoute.of` re-runs this whenever a route is pushed over or popped
    // off this screen — the unit dropdown's own menu included — so the
    // arguments are read once. Re-reading `meal` on every pass handed the
    // thin search hit back to the sheet the moment the dropdown opened,
    // after hydration had already swapped in the full record: the serving
    // entry the user then tapped was no longer in the rebuilt list and the
    // button went blank (#1216).
    if (!_argumentsRead) {
      final args =
          ModalRoute.of(context)?.settings.arguments
              as MealDetailScreenArguments;
      meal = args.mealEntity;
      _day = args.day;
      intakeTypeEntity = args.intakeTypeEntity;
      _usesImperialUnits = args.usesImperialUnits;
      _logTray = args.logTray;
      _editingIntake = args.editingIntake;
      _entryPhoto = args.editingIntake?.meal.localImagePath;
      if (args.editingIntake != null && args.canRename) {
        _nameController = TextEditingController(
          text: args.editingIntake!.meal.name ?? '',
        );
      }
      _argumentsRead = true;

      // Thin OFF search results get hydrated to the full product record
      // (serving fields + micronutrients) once, in the background; the
      // listener in build() swaps the displayed meal in when it arrives.
      // Not for a logged entry: its totals come from the food as it was
      // logged, so the screen has to show those same values.
      if (_editingIntake == null) {
        _mealDetailBloc.add(HydrateMealEvent(meal));
      }
    }

    _mealDetailBloc.add(LoadDailyTotalsEvent(_day));

    _applyInitialSelection();

    super.didChangeDependencies();
  }

  /// Pick the default unit and quantity from the meal's shape. Serving-based
  /// meals default to 1 serving; otherwise to 100 g/ml (or 1 oz/fl oz in
  /// imperial). Guarded so it only runs while the user hasn't chosen yet, and
  /// re-run after hydration reveals serving values.
  void _applyInitialSelection() {
    // #1126: when the user has opted into raw units in Settings, the
    // scalable-serving branch is skipped so grams/oz (or ml/fl oz)
    // becomes the very first render's default. `hasScalableServing`
    // stays the classifier — a record with no parseable serving still
    // falls through to weight/volume the same way it always did.
    final preferServing =
        meal.scalableServingQuantity != null && !_defaultToRawFoodUnits;

    final editing = _editingIntake;
    if (editing != null) {
      _applyEditingSelection(editing);
      return;
    }

    _applyingInitialSelection = true;
    try {
      if (_initialUnit == "") {
        // `scalableServingQuantity`, not `hasServingValues` (#629): the latter
        // is true for a record whose serving is unparseable text, and nothing
        // can scale those — they defaulted to "1 serving" and logged 1 g.
        if (preferServing) {
          _initialUnit = UnitDropdownItem.serving.toString();
        } else if (meal.isLiquid) {
          _initialUnit = _usesImperialUnits
              ? UnitDropdownItem.flOz.toString()
              : UnitDropdownItem.ml.toString();
        } else if (meal.isSolid) {
          _initialUnit = _usesImperialUnits
              ? UnitDropdownItem.oz.toString()
              : UnitDropdownItem.g.toString();
        } else {
          _initialUnit = UnitDropdownItem.gml.toString();
        }
        _mealDetailBloc.add(
          UpdateKcalEvent(meal: meal, selectedUnit: _initialUnit),
        );
      }

      if (_initialQuantity == "") {
        // Gated the same way as the unit above, so a bare "1" can never end
        // up beside a weight unit.
        if (preferServing) {
          _initialQuantity = "1";
          quantityTextController.text = "1";
        } else if (_usesImperialUnits) {
          _initialQuantity = _initialQuantityImperial;
          quantityTextController.text = _initialQuantityImperial;
        } else {
          _initialQuantity = _initialQuantityMetric;
          quantityTextController.text = _initialQuantityMetric;
        }
        // The unit rides along, not just the quantity: on the re-pick after
        // hydration the bottom sheet is already listening to the controller,
        // and the write above echoes back through onQuantityOrUnitChanged
        // with the unit the sheet last rendered (#1216). That echo is also
        // what `_applyingInitialSelection` makes `onQuantityOrUnitChanged`
        // ignore, so neither the stale unit nor the phantom
        // `_userChangedSelection` flip nor the scroll reaches the screen.
        _mealDetailBloc.add(
          UpdateKcalEvent(
            meal: meal,
            totalQuantity: quantityTextController.text,
            selectedUnit: _initialUnit,
          ),
        );
      }
    } finally {
      _applyingInitialSelection = false;
    }
  }

  /// Pre-fills the logged entry: its amount, in the unit it was logged in
  /// when the dropdown offers that unit, otherwise in grams or millilitres.
  void _applyEditingSelection(IntakeEntity editing) {
    if (_initialUnit != "") return;
    _applyingInitialSelection = true;
    try {
      final unit = _offeredUnits().contains(editing.unit)
          ? editing.unit
          : _baseUnitForMeal();
      final quantity = convertBaseUnitToQuantity(editing.amount, unit, meal);
      _initialUnit = unit;
      _initialQuantity = _formatQuantity(quantity);
      quantityTextController.text = _initialQuantity;
      _mealDetailBloc.add(
        UpdateKcalEvent(
          meal: meal,
          totalQuantity: _initialQuantity,
          selectedUnit: _initialUnit,
        ),
      );
    } finally {
      _applyingInitialSelection = false;
    }
  }

  /// The units the bottom sheet's dropdown lists for [meal]; kept in step
  /// with `MealDetailBottomSheet`'s item list.
  Set<String> _offeredUnits() {
    final neither = !meal.isLiquid && !meal.isSolid;
    return {
      if (meal.scalableServingQuantity != null)
        UnitDropdownItem.serving.toString(),
      if (meal.isSolid || neither) ...[
        UnitDropdownItem.g.toString(),
        UnitDropdownItem.oz.toString(),
      ],
      if (meal.isLiquid || neither) ...[
        UnitDropdownItem.ml.toString(),
        UnitDropdownItem.flOz.toString(),
      ],
      UnitDropdownItem.gml.toString(),
    };
  }

  String _baseUnitForMeal() {
    if (meal.isLiquid) {
      return _usesImperialUnits
          ? UnitDropdownItem.flOz.toString()
          : UnitDropdownItem.ml.toString();
    }
    if (meal.isSolid) {
      return _usesImperialUnits
          ? UnitDropdownItem.oz.toString()
          : UnitDropdownItem.g.toString();
    }
    return UnitDropdownItem.gml.toString();
  }

  /// Up to two decimals, as the quantity field accepts, without trailing
  /// zeros: 100 rather than 100.00, 1.5 rather than 1.50.
  static String _formatQuantity(double value) {
    final rounded = (value * 100).round() / 100;
    if (rounded == rounded.roundToDouble()) {
      return rounded.toInt().toString();
    }
    return rounded.toString();
  }

  /// Hands the edit back to the screen that opened this one, which stores
  /// it and adjusts that day's totals. An amount and unit left as they were
  /// keep the stored amount exactly, rather than one rounded for display.
  void _onSaveEdit(IntakeTypeEntity type) {
    final editing = _editingIntake;
    if (editing == null) return;
    final state = _mealDetailBloc.state;
    final photo = _entryPhoto;
    final photoChanged = photo != editing.meal.localImagePath;
    if (photoChanged) _savedPhoto = photo;
    // Cleared, it falls back to the name Quick add gives an untitled entry.
    final nameController = _nameController;
    String? name;
    if (nameController != null) {
      final typed = nameController.text.trim();
      final newName = typed.isEmpty ? S.of(context).quickAddDefaultName : typed;
      if (newName != editing.meal.name) name = newName;
    }
    final unchanged =
        quantityTextController.text == _initialQuantity &&
        state.selectedUnit == _initialUnit;
    Navigator.of(context).pop(
      LoggedIntakeEdit(
        amount: unchanged
            ? editing.amount
            : double.parse(state.totalQuantityConverted.replaceAll(',', '.')),
        unit: unchanged ? editing.unit : state.selectedUnit,
        type: type,
        photoChanged: photoChanged,
        localImagePath: photo,
        name: name,
      ),
    );
  }

  /// The Quick add entry's name, editable as it was when it was added.
  Widget _buildEntryNameField(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing8,
        Dimens.spacing16,
        0,
      ),
      child: Semantics(
        identifier: 'meal-detail-entry-name',
        child: TextField(
          controller: _nameController,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: S.of(context).quickAddTitleHint,
            hintText: S.of(context).quickAddDefaultName,
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.edit_outlined),
          ),
        ),
      ),
    );
  }

  /// Takes or picks a new photo for the entry being edited. A fresh file
  /// name every time, so a phone that already has the old picture still
  /// receives the new one through phone sync.
  Future<void> _pickEntryPhoto(ImageSource source) async {
    final editing = _editingIntake;
    if (editing == null || _pickingPhoto) return;
    setState(() => _pickingPhoto = true);
    try {
      final stored = await MealDetailScreen.pickEntryPhoto(
        source,
        'entry_${editing.id}_${IdGenerator.getUniqueID()}',
      );
      if (stored == null) return;
      _pickedPhotos.add(stored);
      if (mounted) setState(() => _entryPhoto = stored);
    } catch (e, st) {
      log.warning('Entry photo failed', e, st);
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  /// Takes the photo off the entry. The file itself goes only when this
  /// editor made it: a photo the entry came with may be shared with a copy
  /// of the entry or with the custom food it was logged from.
  void _removeEntryPhoto() {
    final photo = _entryPhoto;
    if (photo == null) return;
    setState(() => _entryPhoto = null);
    if (_pickedPhotos.remove(photo)) UserImageStorage.delete(photo);
  }

  /// Add, replace or remove the logged entry's photo, below the picture.
  Widget _buildEntryPhotoRow(BuildContext context) {
    final s = S.of(context);
    final hasPhoto = _entryPhoto != null;
    return Padding(
      padding: const EdgeInsets.only(top: Dimens.spacing8),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: Dimens.spacing8,
        children: [
          Semantics(
            identifier: 'meal-detail-entry-take-photo',
            child: TextButton.icon(
              onPressed: _pickingPhoto
                  ? null
                  : () => _pickEntryPhoto(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(s.mealImageTakePhoto),
            ),
          ),
          Semantics(
            identifier: 'meal-detail-entry-choose-photo',
            child: TextButton.icon(
              onPressed: _pickingPhoto
                  ? null
                  : () => _pickEntryPhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(s.mealImagePickFromGallery),
            ),
          ),
          if (hasPhoto)
            Semantics(
              identifier: 'meal-detail-entry-remove-photo',
              child: TextButton.icon(
                onPressed: _pickingPhoto ? null : _removeEntryPhoto,
                icon: const Icon(Icons.delete_outline_rounded),
                label: Text(s.mealImageRemove),
              ),
            ),
        ],
      ),
    );
  }

  /// Apply the hydrated full product to the screen. If the user hasn't touched
  /// the quantity/unit yet, re-pick the defaults (so serving becomes the
  /// default now that serving data exists); otherwise just recompute totals
  /// against the fuller nutriments while keeping the user's selection.
  void _onMealHydrated(MealEntity full) {
    setState(() => meal = full);
    if (_userChangedSelection) {
      _mealDetailBloc.add(
        UpdateKcalEvent(
          meal: meal,
          totalQuantity: quantityTextController.text,
          selectedUnit: _mealDetailBloc.state.selectedUnit,
        ),
      );
    } else {
      _initialUnit = "";
      _initialQuantity = "";
      _applyInitialSelection();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<MealDetailBloc, MealDetailState>(
      bloc: _mealDetailBloc,
      listenWhen: (prev, curr) =>
          curr.hydratedMeal != null && curr.hydratedMeal != prev.hydratedMeal,
      listener: (context, state) => _onMealHydrated(state.hydratedMeal!),
      child: SafeArea(
        child: Scaffold(
          backgroundColor:
              (Theme.of(context).brightness == Brightness.dark
                      ? AppPalette.dark
                      : AppPalette.light)
                  .canvas,
          body: BlocBuilder<MealDetailBloc, MealDetailState>(
            bloc: _mealDetailBloc,
            builder: (context, state) {
              if (state is MealDetailInitial) {
                return _getLoadedContent(
                  context,
                  state.totalQuantityConverted,
                  state.totalKcal,
                  state.totalCarbs,
                  state.totalFat,
                  state.totalProtein,
                  state.selectedUnit,
                  state.dayKcalConsumed,
                  state.dayKcalGoal,
                  state.isHydrating,
                );
              }
              return const Center(child: CircularProgressIndicator());
            },
          ),
          bottomSheet: BlocSelector<MealDetailBloc, MealDetailState, String>(
            bloc: _mealDetailBloc,
            selector: (state) => state.selectedUnit,
            builder: (context, selectedUnit) {
              return MealDetailBottomSheet(
                product: meal,
                day: _day,
                intakeTypeEntity: intakeTypeEntity,
                selectedUnit: selectedUnit,
                usesImperialUnits: _usesImperialUnits,
                mealDetailBloc: _mealDetailBloc,
                quantityTextController: quantityTextController,
                onQuantityOrUnitChanged: onQuantityOrUnitChanged,
                logTray: _logTray,
                editMealType: _editingIntake?.type,
                onSaveEdit: _editingIntake == null ? null : _onSaveEdit,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _getLoadedContent(
    BuildContext context,
    String totalQuantity,
    double totalKcal,
    double totalCarbs,
    double totalFat,
    double totalProtein,
    String selectedUnit,
    double dayKcalConsumed,
    double dayKcalGoal,
    bool isHydrating,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    return CustomScrollView(
      controller: _scrollController,
      slivers: [
        SliverAppBar(
          pinned: true,
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          expandedHeight: dayKcalGoal > 0 ? 268 : 200,
          // The real toolbar title slot, not FlexibleSpaceBar.title: that
          // widget bottom-anchors itself within the whole flexible-space
          // stack (which includes the `bottom` bar's height), so with the
          // DailyKcalOverview bottom bar present it renders underneath that
          // bar instead of in the visible toolbar row.
          title: AnimatedOpacity(
            opacity: _showAppBarTitle || _editingIntake != null ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            child: Text(
              _showAppBarTitle || _editingIntake == null
                  ? meal.name ?? ''
                  : S.of(context).editLoggedEntryTitle,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          bottom: PreferredSize(
            preferredSize: Size.fromHeight(dayKcalGoal > 0 ? 68 : 0),
            child: DailyKcalOverview(
              // The day's total already holds the entry being edited; it is
              // shown as the live selection instead, not counted twice.
              dayKcalConsumed: _editingIntake == null
                  ? dayKcalConsumed
                  : (dayKcalConsumed - _editingIntake!.totalKcal).clamp(
                      0.0,
                      double.infinity,
                    ),
              dayKcalGoal: dayKcalGoal,
              currentSelectionKcal: totalKcal,
            ),
          ),
          flexibleSpace: FlexibleSpaceBar(
            background: Padding(
              padding: EdgeInsets.only(bottom: dayKcalGoal > 0 ? 68 : 0),
              child: MealTitleExpanded(
                meal: meal,
                usesImperialUnits: _usesImperialUnits,
              ),
            ),
          ),
          actions: [
            FavouriteToggleButton(
              meal: meal,
              semanticsIdentifier: 'meal-detail-favourite',
            ),
            // Editing the food itself would log it anew; not from an entry.
            if (_editingIntake == null)
              Semantics(
                identifier: 'meal-detail-edit',
                child: IconButton(
                  onPressed: () {
                    Navigator.of(context).pushNamed(
                      NavigationOptions.editMealRoute,
                      arguments: EditMealScreenArguments(
                        _day,
                        meal,
                        intakeTypeEntity,
                        _usesImperialUnits,
                        logTray: _logTray,
                      ),
                    );
                  },
                  icon: const Icon(Icons.edit_rounded),
                ),
              ),
          ],
        ),
        SliverList(
          delegate: SliverChildListDelegate([
            const SizedBox(height: 16),
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(80),
                // A photo taken on the phone (Quick add, a custom food) is
                // shown from the phone; others come from the food database.
                child: _shownLocalPhoto != null
                    ? _LocalMealPhoto(
                        key: ValueKey(_shownLocalPhoto),
                        relativePath: _shownLocalPhoto!,
                      )
                    : GestureDetector(
                        child: Hero(
                          tag: ImageFullScreen.fullScreenHeroTag,
                          child: CachedNetworkImage(
                            width: 250,
                            height: 250,
                            memCacheWidth: decodeWidthFor(context, 250),
                            cacheManager: locator<CacheManager>(),
                            imageUrl: meal.mainImageUrl ?? "",
                            fit: BoxFit.cover,
                            placeholder: (context, string) =>
                                const MealPlaceholder(),
                            errorWidget: (context, url, error) =>
                                const MealPlaceholder(),
                          ),
                        ),
                        onTap: () {
                          Navigator.of(context).pushNamed(
                            NavigationOptions.imageFullScreenRoute,
                            arguments: ImageFullScreenArguments(
                              meal.mainImageUrl ?? "",
                            ),
                          );
                        },
                      ),
              ),
            ),
            if (_editingIntake != null) _buildEntryPhotoRow(context),
            if (_nameController != null) _buildEntryNameField(context),
            UnsplashCreditLine(imageUrl: meal.mainImageUrl),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(
                        // A value the food lacks shows as missing, not as
                        // the bloc's 0 (#1474).
                        meal.nutriments.energyKcal100 == null
                            ? missingNutrientPlaceholder
                            : EnergyDisplay.formatWithUnit(context, totalKcal),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      MealValueUnitText(
                        value: double.parse(totalQuantity),
                        meal: meal,
                        displayUnit:
                            selectedUnit == UnitDropdownItem.serving.toString()
                            ? meal.servingUnit
                            : selectedUnit,
                        usesImperialUnits: _usesImperialUnits,
                        textStyle: Theme.of(context).textTheme.bodyMedium,
                        prefix: ' / ',
                      ),
                    ],
                  ),
                  const SizedBox(height: Dimens.spacing16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      MealDetailMacroNutrients(
                        typeString: S.of(context).carbsLabel,
                        value: meal.nutriments.carbohydrates100 == null
                            ? null
                            : totalCarbs,
                        color: palette.carbs,
                      ),
                      MealDetailMacroNutrients(
                        typeString: S.of(context).fatLabel,
                        value: meal.nutriments.fat100 == null ? null : totalFat,
                        color: palette.fat,
                      ),
                      MealDetailMacroNutrients(
                        typeString: S.of(context).proteinLabel,
                        value: meal.nutriments.proteins100 == null
                            ? null
                            : totalProtein,
                        color: palette.protein,
                      ),
                    ],
                  ),
                  const SizedBox(height: Dimens.spacing24),
                  Divider(color: palette.border, height: Dimens.hairline),
                  const SizedBox(height: Dimens.spacing24),
                  if (isHydrating)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 16.0),
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                  MealDetailNutrimentsTable(
                    product: meal,
                    usesImperialUnits: _usesImperialUnits,
                    servingQuantity: meal.servingQuantity,
                    servingUnit: meal.servingUnit,
                    showMicronutrients: _showMicronutrients,
                  ),
                  const SizedBox(height: 32.0),
                  MealInfoButton(
                    url: meal.url,
                    source: meal.source,
                    backendSource: meal.backendSource,
                  ),
                  meal.source == MealSourceEntity.off
                      ? const Column(
                          children: [SizedBox(height: 32), OffDisclaimer()],
                        )
                      : const SizedBox(),
                  const SizedBox(height: 200.0), // height added to scroll
                ],
              ),
            ),
          ]),
        ),
      ],
    );
  }

  /// The photo stored on the phone to show at the top: while editing a
  /// logged entry, the entry's photo as edited so far.
  String? get _shownLocalPhoto =>
      _editingIntake != null ? _entryPhoto : meal.localImagePath;

  void onQuantityOrUnitChanged(String? quantityString, String? unit) {
    if (quantityString == null || unit == null) {
      return;
    }
    if (_applyingInitialSelection) {
      // Echo from `_applyInitialSelection`'s own controller.text write;
      // that method dispatches an authoritative UpdateKcalEvent itself.
      // Treating this as a user edit would collapse the app bar on open
      // via `_scrollToCalorieText` and record a phantom selection.
      return;
    }
    _userChangedSelection = true;
    _mealDetailBloc.add(
      UpdateKcalEvent(
        meal: meal,
        totalQuantity: quantityString,
        selectedUnit: unit,
      ),
    );
    _scrollToCalorieText();
  }

  void _scrollToCalorieText() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _containerSize - 50,
        duration: const Duration(seconds: 1),
        curve: Curves.easeInOut,
      );
    }
  }
}

/// What the detail screen hands back when it edited a logged entry.
class LoggedIntakeEdit {
  /// In grams or millilitres, as entries are stored.
  final double amount;
  final String unit;
  final IntakeTypeEntity type;

  /// The entry's new name, when a Quick add entry was renamed.
  final String? name;

  /// True when a photo was added to the entry, replaced or removed; then
  /// [localImagePath] is the entry's photo from now on, null for none.
  final bool photoChanged;
  final String? localImagePath;

  const LoggedIntakeEdit({
    required this.amount,
    required this.unit,
    required this.type,
    this.photoChanged = false,
    this.localImagePath,
    this.name,
  });

  Map<String, dynamic> toUpdateFields() => {
    'amount': amount,
    'unit': unit,
    'type': IntakeTypeDBO.fromIntakeTypeEntity(type),
    if (photoChanged) 'localImagePath': localImagePath,
    if (name != null) 'name': name,
  };
}

/// See [MealDetailScreen.pickEntryPhoto].
typedef EntryPhotoPicker =
    Future<String?> Function(ImageSource source, String ownerId);

/// The camera or gallery, then stored and compressed like a Quick add or
/// custom food photo.
Future<String?> _pickAndStoreEntryPhoto(
  ImageSource source,
  String ownerId,
) async {
  final picked = await ImagePicker().pickImage(source: source);
  if (picked == null) return null;
  return UserImageStorage.importFrom(
    kind: UserImageKind.meal,
    ownerId: ownerId,
    sourcePath: picked.path,
  );
}

/// Opens [intake] in the food detail screen to change its amount, unit and
/// meal. Completes with the change, or null when the user backed out.
Future<LoggedIntakeEdit?> openLoggedIntakeEditor(
  BuildContext context,
  IntakeEntity intake,
  DateTime day,
  bool usesImperialUnits,
) async {
  // Untyped: the app's `routes` table builds `MaterialPageRoute<dynamic>`,
  // which a typed pushNamed would fail to cast.
  final result = await Navigator.of(context).pushNamed(
    NavigationOptions.mealDetailRoute,
    arguments: MealDetailScreenArguments(
      intake.meal,
      intake.type,
      day,
      usesImperialUnits,
      editingIntake: intake,
      canRename: isQuickAddEntry(intake),
    ),
  );
  return result is LoggedIntakeEdit ? result : null;
}

/// True for an entry made with Quick add: a food of the user's own that is
/// not in the custom food library. Such an entry's name is its own, so it
/// can be changed on the entry; a library food's name is changed in the
/// library, which renames its entries with it.
bool isQuickAddEntry(IntakeEntity intake) {
  final meal = intake.meal;
  if (meal.source != MealSourceEntity.custom) return false;
  if (!locator.isRegistered<CustomMealDataSource>()) return true;
  return !locator<CustomMealDataSource>().getAllCustomMeals().any(
    (food) => food.code == meal.code,
  );
}

class MealDetailScreenArguments {
  final MealEntity mealEntity;
  final IntakeTypeEntity intakeTypeEntity;
  final DateTime day;
  final bool usesImperialUnits;

  /// The add-food screen's "To log" list. With one, the button adds the food
  /// to it and returns there instead of logging.
  final LogTray? logTray;

  /// A logged entry to edit rather than a food to log.
  final IntakeEntity? editingIntake;

  /// Whether the entry's name can be changed (see [isQuickAddEntry]).
  final bool canRename;

  MealDetailScreenArguments(
    this.mealEntity,
    this.intakeTypeEntity,
    this.day,
    this.usesImperialUnits, {
    this.logTray,
    this.editingIntake,
    this.canRename = false,
  });
}

/// A food's photo stored on the phone, at the detail screen's 250 pt size.
class _LocalMealPhoto extends StatefulWidget {
  final String relativePath;

  const _LocalMealPhoto({super.key, required this.relativePath});

  @override
  State<_LocalMealPhoto> createState() => _LocalMealPhotoState();
}

class _LocalMealPhotoState extends State<_LocalMealPhoto> {
  late final Future<String> _path = UserImageStorage.absolutePath(
    widget.relativePath,
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 250,
      height: 250,
      child: FutureBuilder<String>(
        future: _path,
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const MealPlaceholder();
          final path = snapshot.data!;
          // Tap to open it full screen and zoom in, as with database
          // pictures.
          return Semantics(
            identifier: 'meal-detail-local-photo',
            button: true,
            child: GestureDetector(
              onTap: () => Navigator.of(context).pushNamed(
                NavigationOptions.imageFullScreenRoute,
                arguments: ImageFullScreenArguments('', localPath: path),
              ),
              child: Hero(
                tag: ImageFullScreen.fullScreenHeroTag,
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: decodeWidthFor(context, 250),
                  errorBuilder: (context, error, stack) =>
                      const MealPlaceholder(),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
