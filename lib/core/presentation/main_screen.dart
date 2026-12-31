import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/core/utils/frame_watch.dart';
import 'package:opennutritracker/core/utils/phone_setting.dart';
import 'package:opennutritracker/core/utils/haptics.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/drop_menu.dart';
import 'package:opennutritracker/core/presentation/widgets/add_item_bottom_sheet.dart';
import 'package:opennutritracker/core/presentation/widgets/demo_mode_banner.dart';
import 'package:opennutritracker/core/utils/health_rationale_service.dart';
import 'package:opennutritracker/core/presentation/widgets/active_profile_builder.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_avatar.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/diary/diary_page.dart';
import 'package:opennutritracker/core/presentation/widgets/home_appbar.dart';
import 'package:opennutritracker/features/home/home_page.dart';
import 'package:opennutritracker/core/presentation/widgets/main_appbar.dart';
import 'package:opennutritracker/core/presentation/widgets/motion.dart';
import 'package:opennutritracker/core/presentation/widgets/glass_nav_bar.dart';
import 'package:opennutritracker/core/presentation/widgets/sliding_tabs.dart';
import 'package:opennutritracker/features/profile/profile_page.dart';
import 'package:opennutritracker/features/sync/presentation/home_sync_pull_to_sync.dart';
import 'package:opennutritracker/features/trends/presentation/trends_page.dart';
import 'package:opennutritracker/features/updates/domain/app_update_watch.dart';
import 'package:opennutritracker/features/updates/domain/app_updater.dart';
import 'package:opennutritracker/features/updates/presentation/app_update_sheet.dart';
import 'package:opennutritracker/generated/l10n.dart';

class MainScreen extends StatefulWidget {
  /// The tab with the profile, its settings and the switcher.
  static const youTab = 3;

  /// Which tab it opens on; Home unless said otherwise.
  final int initialTab;

  const MainScreen({super.key, this.initialTab = 0});

  /// The main route, opened on the tab its arguments name. That comes in
  /// place of the same page, for another profile, so it only fades over.
  static Route<void> route(RouteSettings settings) {
    final tab = settings.arguments;
    if (tab is! int) {
      return MaterialPageRoute(
        settings: settings,
        builder: (_) => const MainScreen(),
      );
    }
    return PageRouteBuilder(
      settings: settings,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => MainScreen(initialTab: tab),
      transitionsBuilder: (context, animation, _, child) => motionOff(context)
          ? child
          : FadeTransition(opacity: animation, child: child),
    );
  }

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  late int _selectedPageIndex = widget.initialTab;

  /// Where [TrendsPage] sits in [_bodyPages].
  static const _trendsPageIndex = 2;
  static const _tabNames = ['Home', 'Diary', 'Trends', 'You'];
  bool _isDemoData = false;

  /// Lets the pages move with the lens of the bar.
  final _drag = TabDrag();

  /// Guards against two lifecycle events asking the platform at once. The
  /// platform side clears the flag on read, so a race would not open the
  /// screen twice — but it would spend two channel round trips finding out.
  bool _checkingHealthRationale = false;
  bool _checkingForUpdate = false;
  late final _updateWatch = AppUpdateWatch(_maybeOfferUpdate);

  late List<Widget> _bodyPages;
  late List<PreferredSizeWidget> _appbarPages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FrameWatch.instance.tab = _tabNames[_selectedPageIndex];
    _loadConfigDrivenUi();
  }

  @override
  void dispose() {
    _drag.dispose();
    _updateWatch.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // The activity is singleTop, so Health Connect reaching a process that is
    // already running never rebuilds this screen — a resume is the only signal
    // that an intent arrived.
    if (_updater case final updater?) {
      unawaited(updater.setInFront(state == AppLifecycleState.resumed));
    }
    _updateWatch.setInFront(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) _maybeOpenHealthRationale();
  }

  // Checked once per screen instance rather than kept live — leaving demo mode
  // always replaces this whole screen with the onboarding route (see
  // DemoModeBanner), so there is no in-place transition to react to.
  //
  // The policy-change notice #887 specified is deliberately **not** shown for
  // revision 1. #887's reasoning stands on the record and was not refuted —
  // the corrections name recipients that were always receiving data, so users
  // were under-informed for the whole time rather than recently — but the call
  // was made not to spend a first-launch dialog on it. The mechanism itself is
  // kept, not deleted: `URLConst.policyRevision`, the seeding in
  // `OnboardingBloc.saveOnboardingData` and `PolicyChangeDialog` are all still
  // live and tested, so a future revision that does warrant telling people can
  // restore this by calling the dialog again. What is gone is one call, not
  // the ability to notify.
  Future<void> _loadConfigDrivenUi() async {
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!mounted) return;
    setState(() => _isDemoData = config.isDemoData);
    await _maybeOpenHealthRationale();
    // An update asked for before ONT+ was closed goes on.
    unawaited(_updater?.setInFront(true));
    // Gone to the background or closed meanwhile, that is for later.
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted || (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    _updateWatch.setInFront(true);
  }

  /// Null where ONT+ is updated by hand: on an iPhone, from Settings.
  AppUpdater? get _updater =>
      defaultTargetPlatform == TargetPlatform.android &&
          locator.isRegistered<AppUpdater>()
      ? locator<AppUpdater>()
      : null;

  /// Brings up a new ONT+ version, unless it was put off or skipped or
  /// something else is open.
  Future<void> _maybeOfferUpdate() async {
    final updater = _updater;
    if (_checkingForUpdate || updater == null) return;
    _checkingForUpdate = true;
    try {
      final offer = await updater.checkIfDue();
      if (!offer || !mounted) return;
      // Not over something else, nor while typing: the next look is soon.
      if (ModalRoute.of(context)?.isCurrent != true ||
          View.of(context).viewInsets.bottom > 0) {
        return;
      }
      await AppUpdateSheet.show(context, updater);
      // Closed without an answer, it comes back with the next start.
      updater.closed();
    } finally {
      _checkingForUpdate = false;
    }
  }

  /// Opens the health-sync screen when Health Connect asked the app to explain
  /// what it wants health data for (#927).
  ///
  /// Health Connect starts the app rather than rendering anything itself, so
  /// without this the user is dropped on the diary having asked a question
  /// nothing answered. The screen names the data, says what it is used for,
  /// and links the privacy policy.
  Future<void> _maybeOpenHealthRationale() async {
    if (_checkingHealthRationale) return;
    _checkingHealthRationale = true;
    final bool requested;
    try {
      requested = await HealthRationaleService.consumePendingRequest();
    } finally {
      _checkingHealthRationale = false;
    }
    if (!requested || !mounted) return;
    await Navigator.of(context).pushNamed(NavigationOptions.healthSyncRoute);
  }

  @override
  void didChangeDependencies() {
    _bodyPages = [
      const HomePage(),
      const DiaryPage(),
      const TrendsPage(),
      const ProfilePage(),
    ];
    _appbarPages = [
      const HomeAppbar(),
      MainAppbar(title: S.of(context).diaryLabel, iconData: Icons.book),
      MainAppbar(title: S.of(context).trendsLabel, iconData: Icons.insights),
      const _ProfileAppbar(),
    ];
    super.didChangeDependencies();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // The page runs on under the glass bar.
      extendBody: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        // Changes as soon as more of the next page is in view.
        child: ListenableBuilder(
          listenable: Listenable.merge([_drag, _drag.passing]),
          builder: (context, _) =>
              _appbarPages[(_drag.at ?? _drag.passing.value)?.round().clamp(
                    0,
                    3,
                  ) ??
                  _selectedPageIndex],
        ),
      ),
      body: Column(
        children: [
          if (_isDemoData) const DemoModeBanner(),
          Expanded(
            child: HomeSyncPullToSync(
              child: SlidingTabs(
                index: _selectedPageIndex,
                drag: _drag,
                children: _bodyPages,
              ),
            ),
          ),
        ],
      ),
      // The profile's own name and picture once set; "You" and the generic
      // icon for the unnamed default profile.
      bottomNavigationBar: ActiveProfileBuilder(
        builder: (context, profile) => ValueListenableBuilder(
          valueListenable: GlassMenuSetting.instance,
          builder: (context, glass, _) => GlassNavBar(
          glass: glass,
          selectedIndex: _selectedPageIndex,
          onSelected: _setPage,
          onReselected: _onOpenTabTapped,
          drag: _drag,
          button: Semantics(
            identifier: 'fab-add-item',
            child: SizedBox.square(
              key: _addButton,
              dimension: 52,
              child: FloatingActionButton(
                onPressed: () => _onFabPressed(context),
                tooltip: S.of(context).addLabel,
                child: const Icon(Icons.add, size: 30),
              ),
            ),
          ),
          items: [
            GlassNavItem(
              id: 'nav-home',
              icon: Icons.home_outlined,
              selectedIcon: Icons.home_rounded,
              label: S.of(context).homeLabel,
            ),
            GlassNavItem(
              id: 'nav-diary',
              icon: Icons.book_outlined,
              selectedIcon: Icons.book_rounded,
              label: S.of(context).diaryLabel,
            ),
            GlassNavItem(
              id: 'nav-trends',
              icon: Icons.insights_outlined,
              selectedIcon: Icons.insights_rounded,
              label: S.of(context).trendsLabel,
            ),
            GlassNavItem(
              id: 'nav-you',
              icon: Icons.account_circle_outlined,
              selectedIcon: Icons.account_circle_rounded,
              leading: profile?.imagePath == null
                  ? null
                  : ProfileAvatar(profile: profile!, radius: 13),
              label: ActiveProfileBuilder.nameOf(profile) ??
                  S.of(context).youLabel,
            ),
          ],
        ),
      ),
  ),
    );
  }

  void _setPage(int selectedIndex) {
    // Trends stays mounted beside the other tabs and loads once, so entries logged
    // since would be missing; opening the tab refreshes it quietly.
    if (selectedIndex == _trendsPageIndex &&
        _selectedPageIndex != _trendsPageIndex) {
      locator<TrendsBloc>().add(const RefreshTrendsEvent(quiet: true));
    }
    // Back before Home was out of view, where it returns to today by itself.
    if (selectedIndex == 0 &&
        _selectedPageIndex != 0 &&
        locator<HomeBloc>().viewedDay != null) {
      locator<HomeBloc>().add(const ChangeHomeDayEvent(null));
    }
    if (selectedIndex != _selectedPageIndex) Haptics.tick();
    FrameWatch.instance.tab = _tabNames[selectedIndex];
    setState(() {
      _selectedPageIndex = selectedIndex;
    });
  }

  /// Home tapped while it is open goes back to today, as from another tab.
  void _onOpenTabTapped(int index) {
    if (index != 0 || locator<HomeBloc>().viewedDay == null) return;
    Haptics.tick();
    locator<HomeBloc>().add(const ChangeHomeDayEvent(null));
  }

  final _addButton = GlobalKey();

  Future<void> _onFabPressed(BuildContext context) async {
    final config = await locator<GetConfigUsecase>().getConfig();
    final button = _addButton.currentContext?.findRenderObject();
    if (!context.mounted || button is! RenderBox) return;
    showDropMenu<void>(
      context: context,
      button: button.localToGlobal(Offset.zero) & button.size,
      builder: (BuildContext context) {
        return AddItemBottomSheet(
          // From Home, the day it shows: a browsed day, past or planned.
          day: (_selectedPageIndex == 0
                  ? locator<HomeBloc>().viewedDay
                  : null) ??
              DateTime.now(),
          showActivityTracking: config.showActivityTracking,
          usesImperialUnits: config.usesImperialFoodUnits,
          suggestedType: MealTypeSuggester.suggestFromTime(
            DateTime.now(),
            mealSharesPct: config.mealKcalSharesPct,
          ),
        );
      },
    );
  }
}

/// The Profile tab's title: the profile's name and picture once set.
class _ProfileAppbar extends StatelessWidget implements PreferredSizeWidget {
  const _ProfileAppbar();

  @override
  Widget build(BuildContext context) {
    return ActiveProfileBuilder(
      builder: (context, profile) => MainAppbar(
        title: ActiveProfileBuilder.nameOf(profile) ?? S.of(context).youLabel,
        iconData: Icons.account_circle,
        leading: profile?.imagePath == null
            ? null
            : ProfileAvatar(profile: profile!, radius: 18),
      ),
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}
