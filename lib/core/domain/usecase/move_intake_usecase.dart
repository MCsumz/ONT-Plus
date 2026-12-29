import 'package:opennutritracker/core/data/dbo/intake_type_dbo.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';

/// Moves a logged entry to another meal section of the same day, or puts a
/// section's entries in another order.
///
/// Only the entry's meal type changes. Its day, amount and nutrients stay
/// as they are, so the day's tracked totals are already right and are left
/// alone — unlike re-adding the entry and deleting the original, which
/// debits whichever day the delete resolves to.
class MoveIntakeUsecase {
  final IntakeRepository _intakeRepository;

  MoveIntakeUsecase(this._intakeRepository);

  /// [order], the target section's entries with this one among them, says
  /// where it goes; without it, last.
  Future<IntakeEntity?> moveIntake(
    IntakeEntity intake,
    IntakeTypeEntity targetType, {
    List<String>? order,
  }) async {
    if (intake.type == targetType && order == null) return intake;
    return withTrackedDayLockOnProfile<IntakeEntity?>(() async {
      final moved = intake.type == targetType
          ? intake
          : await _intakeRepository.updateIntake(intake.id, {
              'type': IntakeTypeDBO.fromIntakeTypeEntity(targetType),
            });
      if (moved != null && order != null) {
        await _intakeRepository.arrange(order);
      }
      return moved;
    });
  }
}
