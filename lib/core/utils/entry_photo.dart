import 'package:image_picker/image_picker.dart';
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

  /// A fresh file name for every new photo of an entry (see
  /// [UserImageStorage.newOwnerId]).
  static String newOwnerId(String intakeId) =>
      UserImageStorage.newOwnerId('entry_$intakeId');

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
