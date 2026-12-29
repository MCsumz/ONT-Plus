import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/probe_ai_endpoint_usecase.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/run_ai_endpoint_probe_usecase.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';

/// What Settings needs in the locator besides the [ProfileBloc], for the You
/// tab, whose About part is built with it: a settings bloc that loads at
/// once, and the rest as fakes nothing is asked of.
DrivenSettingsBloc registerSettingsFakes() {
  final getIt = GetIt.instance;
  final settings = DrivenSettingsBloc();
  getIt.registerSingleton<SettingsBloc>(settings);
  getIt.registerSingleton<HomeBloc>(_FakeHomeBloc());
  getIt.registerSingleton<DiaryBloc>(_FakeDiaryBloc());
  getIt.registerSingleton<CalendarDayBloc>(_FakeCalendarDayBloc());
  getIt.registerSingleton<TrendsBloc>(_FakeTrendsBloc());
  final credentials = AiCredentialStorage(_EmptyStorage());
  getIt.registerSingleton<AiCredentialStorage>(credentials);
  getIt.registerSingleton<AiEndpointProbeRunner>(
    AiEndpointProbeRunner(credentials, _FakeProber()),
  );
  return settings;
}

/// Loads as the real one does: loading first, then loaded.
class DrivenSettingsBloc extends Fake implements SettingsBloc {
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
    Future.microtask(() {
      push(SettingsLoadingState());
      Future.microtask(() => push(_loaded()));
    });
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
