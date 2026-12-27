import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/add_meal/presentation/bloc/favourite_toggle_bloc.dart';
import 'package:opennutritracker/features/add_meal/presentation/log_tray.dart';
import 'package:opennutritracker/features/add_meal/presentation/widgets/log_tray_widgets.dart';
import 'package:opennutritracker/features/add_meal/presentation/widgets/meal_item_card.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';

import '../../../helpers/fake_favourites.dart';

// A food with the user's own photo showed it on the detail screen but only
// the fork-and-knife icon in the add-food lists.

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

const _photo = 'meal_images/skyr.webp';

final _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
  'hgGAWjR9awAAAABJRU5ErkJggg==',
);

MealEntity _meal({String? photo, String? thumbnailUrl}) => MealEntity(
  code: '1',
  name: 'Skyr Müsli',
  url: null,
  thumbnailImageUrl: thumbnailUrl,
  mealQuantity: '100',
  mealUnit: 'g',
  servingQuantity: null,
  servingUnit: null,
  servingSize: null,
  nutriments: MealNutrimentsEntity.empty(),
  source: MealSourceEntity.custom,
  localImagePath: photo,
);

void main() {
  final getIt = GetIt.instance;
  late FakeFavourites favourites;
  late Directory documents;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('ont_list_photo_');
    PathProviderPlatform.instance = _FakePathProvider(documents.path);
    favourites = FakeFavourites();
    getIt.registerFactory<FavouriteToggleBloc>(
      () => FavouriteToggleBloc(favourites.get, favourites.toggle),
    );
  });

  tearDown(() async {
    await getIt.reset();
    await favourites.dispose();
    documents.deleteSync(recursive: true);
  });

  void storePhoto() => File('${documents.path}/$_photo')
    ..createSync(recursive: true)
    ..writeAsBytesSync(_onePixelPng);

  Widget card(MealEntity meal) => MealItemCard(
    day: DateTime(2026, 12, 27),
    mealEntity: meal,
    addMealType: AddMealType.lunchType,
    usesImperialUnits: false,
  );

  Widget trayRow(MealEntity meal) => LogTrayList(
    tray: LogTray()
      ..add(
        LogTrayItem(meal: meal, unit: 'g', amount: 100, amountLabel: '100 g'),
      ),
  );

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => EnergyUnitProvider(usesKilojoules: false),
        child: MaterialApp(
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: S.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );
    // Reading and decoding the file is real work, outside the fake clock.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  final icon = find.byIcon(Icons.restaurant_rounded);
  final shownPhoto = find.byWidgetPredicate(
    (widget) => widget is RawImage && widget.image != null,
  );

  for (final (name, build) in [
    ('the food card', card),
    ('the To-log row', trayRow),
  ]) {
    testWidgets('$name shows the user\'s photo', (tester) async {
      storePhoto();
      await pump(tester, build(_meal(photo: _photo)));

      expect(shownPhoto, findsOneWidget);
      expect(icon, findsNothing);
    });

    testWidgets('$name keeps the icon when the file is missing', (
      tester,
    ) async {
      await pump(tester, build(_meal(photo: _photo)));

      expect(tester.takeException(), isNull);
      expect(shownPhoto, findsNothing);
      expect(icon, findsOneWidget);
    });

    testWidgets('$name keeps the icon without a photo', (tester) async {
      await pump(tester, build(_meal()));

      expect(icon, findsOneWidget);
    });
  }

  // Home sync applies an entry before it downloads the entry's photo.
  testWidgets('a photo that arrives after the food shows when the list is '
      'opened again', (tester) async {
    await pump(tester, card(_meal(photo: _photo)));
    expect(icon, findsOneWidget);

    await pump(tester, const SizedBox());
    storePhoto();
    await pump(tester, card(_meal(photo: _photo)));

    expect(shownPhoto, findsOneWidget);
  });

  testWidgets('the user\'s photo wins over the database picture', (
    tester,
  ) async {
    storePhoto();
    await pump(
      tester,
      card(_meal(photo: _photo, thumbnailUrl: 'https://example.com/a.jpg')),
    );

    expect(shownPhoto, findsOneWidget);
  });
}
