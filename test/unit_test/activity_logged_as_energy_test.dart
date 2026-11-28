import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/features/home/domain/entity/shared_activity_payload.dart';

import '../fixture/physical_activity_entity_fixtures.dart';

UserActivityEntity _activity({
  required double duration,
  required double burnedKcal,
  double? userKcal,
  String? externalId,
}) => UserActivityEntity(
  'ua-1',
  duration,
  burnedKcal,
  DateTime(2026, 11, 28),
  PhysicalActivityFixtures.vigorousRunning,
  userKcal: userKcal,
  externalId: externalId,
);

void main() {
  group('loggedAsEnergy', () {
    test('a run logged by minutes is not', () {
      expect(_activity(duration: 30, burnedKcal: 300).loggedAsEnergy, isFalse);
    });

    test('a run logged by the kcal typed in is', () {
      expect(
        _activity(duration: 0, burnedKcal: 420, userKcal: 420).loggedAsEnergy,
        isTrue,
      );
    });

    test('an imported workout is not, whatever its fields say', () {
      expect(
        _activity(
          duration: 0,
          burnedKcal: 420,
          userKcal: 420,
          externalId: 'health-1',
        ).loggedAsEnergy,
        isFalse,
      );
    });
  });

  group('activity QR share', () {
    test('carries the typed kcal of an activity logged by energy', () {
      final item = SharedActivityItem.fromUserActivityEntity(
        _activity(duration: 0, burnedKcal: 420, userKcal: 420),
      );
      final back = SharedActivityItem.fromArray(item.toArray());
      expect(back.kcal, 420);
      expect(back.duration, 0);
    });

    test('a minutes-logged activity sends the original two fields', () {
      final item = SharedActivityItem.fromUserActivityEntity(
        _activity(duration: 30, burnedKcal: 300),
      );
      expect(item.toArray(), hasLength(2));
      expect(SharedActivityItem.fromArray(item.toArray()).kcal, isNull);
    });

    test('a code from the original app without kcal still reads', () {
      final item = SharedActivityItem.fromArray(['02020', 45]);
      expect(item.duration, 45);
      expect(item.kcal, isNull);
    });
  });
}
