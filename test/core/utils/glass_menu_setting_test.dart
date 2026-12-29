import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/glass_menu_setting.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('ont_glass'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('on by default, and off stays off', () async {
    final first = GlassMenuSetting(folder: () async => dir);
    await first.load();
    expect(first.value, isTrue);
    await first.set(false);
    expect(first.value, isFalse);

    final next = GlassMenuSetting(folder: () async => dir);
    await next.load();
    expect(next.value, isFalse);
  });

  test('a broken file counts as on', () async {
    File('${dir.path}/ont_look.json').writeAsStringSync('{nope');
    final setting = GlassMenuSetting(folder: () async => dir);
    await setting.load();
    expect(setting.value, isTrue);
  });
}
