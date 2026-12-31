import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/updates/domain/app_update_watch.dart';

void main() {
  testWidgets('looks when it gets in front, and again while it stays there',
      (tester) async {
    var looks = 0;
    final watch = AppUpdateWatch(() async => looks++);
    addTearDown(watch.dispose);
    await tester.pump(const Duration(minutes: 5));
    expect(looks, 0);

    watch.setInFront(true);
    expect(looks, 1);
    // Told twice, it is still one.
    watch.setInFront(true);
    expect(looks, 1);
    await tester.pump(const Duration(minutes: 1));
    expect(looks, 2);
    await tester.pump(const Duration(minutes: 1));
    expect(looks, 3);

    watch.setInFront(false);
    await tester.pump(const Duration(hours: 1));
    expect(looks, 3);
    watch.setInFront(true);
    expect(looks, 4);
    watch.dispose();
    await tester.pump(const Duration(hours: 1));
    expect(looks, 4);
  });
}
