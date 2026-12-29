import 'dart:async';
import '../../../fixture/user_entity_fixtures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/presentation/widgets/glass_nav_bar.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_bmi_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/probe_ai_endpoint_usecase.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/run_ai_endpoint_probe_usecase.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/profile_page.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/settings/settings_screen.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';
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

class _DrivenSettingsBloc extends Fake implements SettingsBloc {
  final _controller = StreamController<SettingsState>.broadcast();
  final List<SettingsEvent> events = [];

  SettingsState _state = _loaded();

  @override
  SettingsState get state => _state;

  @override
  Stream<SettingsState> get stream => _controller.stream;

  @override
  void add(SettingsEvent event) {
    events.add(event);
    Future.microtask(() { push(SettingsLoadingState()); Future.microtask(() => push(_loaded())); });
  }

  void push(SettingsState state) {
    _state = state;
    _controller.add(state);
  }

  Future<void> dispose() => _controller.close();
}

SettingsLoadedState _loaded() =>
    const SettingsLoadedState('1.0.0', false, AppThemeEntity.system, false);


class _FakeHomeBloc extends Fake implements HomeBloc {}

class _FakeDiaryBloc extends Fake implements DiaryBloc {}

class _FakeCalendarDayBloc extends Fake implements CalendarDayBloc {}

class _FakeTrendsBloc extends Fake implements TrendsBloc {}

class _EmptyStorage implements FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProber extends Fake implements AiEndpointProber {}


void main() {
  testWidgets('open settings stay open and built when scrolled out of sight', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1220, 2712);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    addTearDown(GetIt.instance.reset);
    final p = _FakeProfileBloc(ProfileLoadedState(
        userBMI: const UserBMIEntity(bmiValue: 24.7, nutritionalStatus: UserNutritionalStatus.normalWeight),
        userEntity: UserEntityFixtures.youngSedentaryMaleWantingToMaintainWeight,
        bodyWeightUnit: BodyWeightUnit.kg, usesImperialHeightUnits: false, effectiveWaterGoalMl: 2000));
    final getIt = GetIt.instance;
    final settings = _DrivenSettingsBloc();
    getIt.registerSingleton<ProfileBloc>(p);
    getIt.registerSingleton<GetProfilesUsecase>(_SingleProfileGetProfilesUsecase());
    getIt.registerSingleton<SettingsBloc>(settings);
    getIt.registerSingleton<HomeBloc>(_FakeHomeBloc());
    getIt.registerSingleton<DiaryBloc>(_FakeDiaryBloc());
    getIt.registerSingleton<CalendarDayBloc>(_FakeCalendarDayBloc());
    getIt.registerSingleton<TrendsBloc>(_FakeTrendsBloc());
    final credentials = AiCredentialStorage(_EmptyStorage());
    getIt.registerSingleton<AiCredentialStorage>(credentials);
    getIt.registerSingleton<AiEndpointProbeRunner>(AiEndpointProbeRunner(credentials, _FakeProber()));
    await tester.pumpWidget(_hostedLikeMainScreen());
    await tester.pumpAndSettle();
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    // Built a few per frame, in the end all of them.
    expect(find.text('Sources & References'), findsOneWidget);
    final settingsState = tester.state(find.byType(SettingsScreen));

    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(SettingsScreen)), same(settingsState));
  });
}
