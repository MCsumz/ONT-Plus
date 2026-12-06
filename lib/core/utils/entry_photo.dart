import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';

/// Takes or picks a photo and stores it under `ownerId`; completes with its
/// relative path, or null when the user backed out.
typedef EntryPhotoPick =
    Future<String?> Function(ImageSource source, String ownerId);

/// A photo added to a logged entry after it was logged, from the food
/// screen or the Quick add editor.
class EntryPhoto {
  EntryPhoto._();

  /// Takes or picks the photo. Swapped in tests, which have no camera.
  static EntryPhotoPick pick = _pickAndStore;

  /// A fresh file name for every new photo of an entry, so a phone that
  /// already has the old picture still receives the new one through phone
  /// sync, which only copies files it does not have.
  static String newOwnerId(String intakeId) =>
      'entry_${intakeId}_${IdGenerator.getUniqueID()}';

  /// The camera or gallery, then compressed and stored like a Quick add or
  /// custom food photo.
  static Future<String?> _pickAndStore(
    ImageSource source,
    String ownerId,
  ) async {
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null) return null;
    return UserImageStorage.importFrom(
      kind: UserImageKind.meal,
      ownerId: ownerId,
      sourcePath: picked.path,
    );
  }
}
