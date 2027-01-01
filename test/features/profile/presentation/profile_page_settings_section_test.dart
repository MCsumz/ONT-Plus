import '../../../fixture/settings_fakes.dart';
import '../../../fixture/user_entity_fixtures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/fold_group.dart';
import 'package:opennutritracker/core/presentation/widgets/glass_nav_bar.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_bmi_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/profile_switcher_header.dart';
import 'package:opennutritracker/features/profile/profile_page.dart';
import 'package:opennutritracker/features/settings/settings_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';
class _FakeProfileBloc extends Bloc<ProfileEvent, ProfileState>
    implements ProfileBloc {
  _FakeProfileBloc(super.initialState) {
    on<LoadProfileEvent>((event, emit) => emit(state));
  }

  @override
  Future<UserEntity> getUser() async =>
      (state as ProfileLoadedState).userEntity;

  @override
  Future<void> setCaloriesTaperEnabled(bool enabled) async {}

  @override
  Future<void> updateUser(UserEntity userEntity) async {}
}

class _SingleProfileGetProfilesUsecase implements GetProfilesUsecase {
  static final _profile = ProfileEntity(
    id: 'p1',
    name: 'Me',
    createdAt: DateTime(2026, 1, 1),
    boxSuffix: '',
  );

  @override
  List<ProfileEntity> getProfiles() => [_profile];

  @override
  String get activeProfileId => 'p1';

  @override
  ProfileEntity? getActiveProfile() => _profile;
}

/// The You tab as MainScreen hosts it: running on under the glass bar.
Widget _hostedLikeMainScreen() => MaterialApp(
  localizationsDelegates: const [
    S.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: S.supportedLocales,
  home: Scaffold(
    extendBody: true,
    body: const ProfilePage(),
    bottomNavigationBar: GlassNavBar(
      selectedIndex: 3,
      onSelected: (_) {},
      button: FloatingActionButton(
        onPressed: () {},
        child: const Icon(Icons.add, size: 30),
      ),
      items: [
        for (final label in ['Home', 'Diary', 'Trends', 'You'])
          GlassNavItem(
            id: label,
            icon: Icons.circle_outlined,
            selectedIcon: Icons.circle,
            label: label,
          ),
      ],
    ),
  ),
);




Finder _byId(String id) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.identifier == id,
);

/// A group of the tab, even if it is scrolled out of sight.
Finder _group(String id) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.identifier == 'you-$id',
  skipOffstage: false,
);

void main() {
  late ScrollPosition scroll;

  /// About is built once near, and makes the list longer.
  Future<void> toEnd(WidgetTester tester) async {
    for (var end = -1.0; end != scroll.maxScrollExtent;) {
      end = scroll.maxScrollExtent;
      scroll.jumpTo(end);
      await tester.pumpAndSettle();
    }
  }

  Future<void> pumpYou(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1220, 2712);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    addTearDown(GetIt.instance.reset);
    final p = _FakeProfileBloc(ProfileLoadedState(
        userBMI: const UserBMIEntity(bmiValue: 24.7, nutritionalStatus: UserNutritionalStatus.normalWeight),
        userEntity: UserEntityFixtures.youngSedentaryMaleWantingToMaintainWeight,
        bodyWeightUnit: BodyWeightUnit.kg, usesImperialHeightUnits: false, effectiveWaterGoalMl: 2000));
    GetIt.instance.registerSingleton<ProfileBloc>(p);
    GetIt.instance.registerSingleton<GetProfilesUsecase>(_SingleProfileGetProfilesUsecase());
    registerSettingsFakes();
    await tester.pumpWidget(_hostedLikeMainScreen());
    await tester.pumpAndSettle();
    scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    await toEnd(tester);
  }

  /// Opens one of the tab's groups.
  Future<void> open(WidgetTester tester, String id) async {
    await tester.ensureVisible(_group(id));
    await tester.pumpAndSettle();
    await tester.tap(_group(id));
    await tester.pumpAndSettle();
  }

  testWidgets('three closed groups, and the signature below them', (
    tester,
  ) async {
    await pumpYou(tester);
    for (final id in ['profile', 'settings', 'about']) {
      expect(_group(id), findsOneWidget, reason: id);
    }
    expect(_byId('you-units'), findsNothing);
    // Only with a home server.
    expect(_group('sync'), findsNothing);
    // Closed, nothing of them shows.
    expect(_byId('profile-height'), findsNothing);
    expect(_byId('settings-food-units'), findsNothing);
    expect(find.text('Sources & References'), findsNothing);
    expect(find.textContaining('Marcell Marko'), findsOneWidget);
    expect(_byId('about-report'), findsOneWidget);
    expect(_byId('about-donate'), findsOneWidget);
  });

  testWidgets('Profile holds the goal, the weight and the body together', (
    tester,
  ) async {
    await pumpYou(tester);
    await open(tester, 'profile');
    for (final id in [
      'profile-weight',
      'profile-water-goal',
      'profile-height',
      'profile-recipes',
    ]) {
      expect(_byId(id), findsOneWidget, reason: id);
    }
    // And closes again.
    await open(tester, 'profile');
    expect(_byId('profile-height'), findsNothing);
  });

  testWidgets('each part of Settings opens on its own', (tester) async {
    await pumpYou(tester);
    await open(tester, 'settings');
    await open(tester, 'units');
    expect(_byId('settings-food-units'), findsOneWidget);
    // Without a heading of its own: the group's title is it.
    expect(find.text('Units & energy'), findsOneWidget);
    // The others stay closed.
    expect(_byId('settings-nutrient-goals'), findsNothing);
    expect(_byId('settings-app-lock'), findsNothing);

    await open(tester, 'security');
    expect(_byId('settings-app-lock'), findsOneWidget);
    // And closes again.
    await open(tester, 'units');
    expect(_byId('settings-food-units'), findsNothing);
  });

  testWidgets('Settings holds its groups below its card, and keeps them', (
    tester,
  ) async {
    await pumpYou(tester);
    await open(tester, 'settings');
    for (final part in SettingsPart.values) {
      expect(_group(part.name), findsOneWidget, reason: part.name);
    }
    // No card in a card.
    expect(
      find.ancestor(of: _group('units'), matching: find.byType(AppCard)),
      findsOneWidget,
    );
    await open(tester, 'units');
    await open(tester, 'settings');
    expect(_byId('you-units'), findsNothing);
    // About stays beside it.
    expect(_group('about'), findsOneWidget);
    await open(tester, 'settings');
    expect(_byId('settings-food-units'), findsOneWidget, reason: 'still open');
  });

  testWidgets('a group turns round on its way', (tester) async {
    await pumpYou(tester);
    await open(tester, 'settings');
    await tester.ensureVisible(_group('units'));
    await tester.pumpAndSettle();
    await tester.tap(_group('units'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    double end() => tester.getTopLeft(_group('goals')).dy;
    final half = end();
    await tester.tap(_group('units'));
    await tester.pump();
    expect(end(), closeTo(half, 1), reason: 'without a jump');
    await tester.pumpAndSettle();
    expect(end(), lessThan(half));
    expect(_byId('settings-food-units'), findsNothing);
  });

  testWidgets('in a group the rows have no frame of their own', (tester) async {
    await pumpYou(tester);
    await open(tester, 'settings');
    await open(tester, 'units');
    final row = _byId('settings-food-units');
    expect(
      find.ancestor(of: row, matching: find.byType(AppCard)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.byType(RowIcon)),
      findsOneWidget,
    );
  });

  testWidgets('About opens above the signature, which stays the end', (
    tester,
  ) async {
    await pumpYou(tester);
    await open(tester, 'about');
    expect(find.text('Sources & References'), findsOneWidget);
    expect(_byId('settings-support'), findsOneWidget);
    await toEnd(tester);
    // Once: About itself leaves it to the signature below.
    expect(find.textContaining('Marcell Marko'), findsOneWidget);
    expect(_byId('about-report'), findsOneWidget);
    expect(_byId('about-donate'), findsOneWidget);
    // The last thing on the tab.
    final list = tester.getRect(find.byType(Scrollable).first);
    expect(
      tester.getRect(_byId('about-donate')).bottom,
      greaterThan(list.bottom - 300),
    );
  });

  testWidgets('open settings stay open and built when scrolled out of sight', (
    tester,
  ) async {
    await pumpYou(tester);
    await open(tester, 'profile');
    await open(tester, 'settings');
    await open(tester, 'data');
    final data = find.byWidgetPredicate(
      (w) => w is SettingsScreen && w.parts?.single == SettingsPart.data,
    );
    final settingsState = tester.state(data);
    final at = scroll.pixels;

    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(data, findsNothing);
    scroll.jumpTo(at);
    await tester.pumpAndSettle();
    expect(tester.state(data), same(settingsState));
  });

  testWidgets('what is in a closed group is built ahead, once it is in sight', (
    tester,
  ) async {
    await pumpYou(tester);
    await open(tester, 'settings');
    for (final part in SettingsPart.values) {
      expect(
        find.byWidgetPredicate(
          (w) => w is SettingsScreen && w.parts?.single == part,
          skipOffstage: false,
        ),
        findsOneWidget,
        reason: part.name,
      );
    }
    expect(_byId('settings-food-units'), findsNothing, reason: 'still closed');
  });

  testWidgets('scrolling through open settings builds nothing again', (
    tester,
  ) async {
    await pumpYou(tester);
    await open(tester, 'settings');
    await open(tester, 'data');
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    final header = tester.element(
      find.byType(ProfileSwitcherHeader, skipOffstage: false),
    );
    expect(scroll.maxScrollExtent, greaterThan(600), reason: 'long enough');

    await toEnd(tester);
    // On a slow phone, building the top anew on the way back stuttered.
    expect(header.mounted, isTrue);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(
      tester.element(find.byType(ProfileSwitcherHeader)),
      same(header),
    );
  });
}
