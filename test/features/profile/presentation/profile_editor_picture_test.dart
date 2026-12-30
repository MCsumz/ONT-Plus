import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
// Comes with image_picker.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/screens/profile_editor_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  final String path;
  _Paths(this.path);

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

class _Picker extends ImagePickerPlatform {
  final String path;
  _Picker(this.path);

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile(path);
}

class _Saves implements UpdateProfileUsecase {
  ProfileEntity? last;

  @override
  Future<void> updateProfile(ProfileEntity profile) async => last = profile;
}

// The screens keep a picture by its file: one that replaced another under
// the same name only showed after a restart.
void main() {
  late Directory root;
  late _Saves saves;
  final before = ProfileEntity(
    id: 'p1',
    name: 'Anna',
    imagePath: 'profile_images/p1.webp',
    createdAt: DateTime(2026),
    boxSuffix: '',
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('ont_picture');
    PathProviderPlatform.instance = _Paths(root.path);
    Directory('${root.path}/profile_images').createSync();
    File('${root.path}/profile_images/p1.webp').writeAsBytesSync([1]);
    final chosen = File('${root.path}/chosen.jpg')..writeAsBytesSync([2]);
    ImagePickerPlatform.instance = _Picker(chosen.path);
    locator.registerSingleton<UpdateProfileUsecase>(saves = _Saves());
  });
  tearDown(() async {
    await locator.reset();
    root.deleteSync(recursive: true);
  });

  List<String> pictures() => [
    for (final file in Directory('${root.path}/profile_images').listSync())
      'profile_images/${file.uri.pathSegments.last}',
  ];

  /// Lets files be read and written between the frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
    // The test's "pictures" cannot be shown.
    while (tester.takeException() != null) {}
  }

  /// Files go in the background once the editor is left, which takes longer
  /// on a busy computer.
  Future<void> untilLeft(WidgetTester tester, int count) async {
    for (var i = 0; i < 100 && pictures().length != count; i++) {
      await settle(tester);
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) => ProfileEditorScreen(profile: before),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, IconData row) async {
    await tester.tap(find.byIcon(Icons.edit_rounded).hitTestable().first);
    await settle(tester);
    await tester.tap(find.byIcon(row));
    await settle(tester);
  }

  testWidgets('a new picture gets a file of its own, the old one goes', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, Icons.photo_library_rounded);
    await choose(tester, Icons.photo_library_rounded);
    await tester.tap(find.text('Save'));
    await settle(tester);
    final path = saves.last!.imagePath;
    expect(path, isNot(before.imagePath));
    await untilLeft(tester, 1);
    expect(pictures(), [path]);
  });

  testWidgets('leaving without saving keeps the old one', (tester) async {
    await open(tester);
    await choose(tester, Icons.photo_library_rounded);
    expect(pictures(), hasLength(2));
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await untilLeft(tester, 1);
    expect(saves.last, isNull);
    expect(pictures(), [before.imagePath]);
  });

  testWidgets('taking it off waits for saving, too', (tester) async {
    await open(tester);
    await choose(tester, Icons.delete_outline_rounded);
    expect(pictures(), [before.imagePath]);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(saves.last!.imagePath, isNull);
    await untilLeft(tester, 0);
    expect(pictures(), isEmpty);
  });
}
