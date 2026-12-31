import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/settings/domain/export_import_failure.dart';

/// A JSON backup as one piece of text, to copy and paste: the files of the
/// zip in one JSON object, compressed. Photos stay out, they would make it
/// far too long.
class BackupText {
  static const prefix = 'ONTX1:';

  /// The longest text handed to the clipboard. Android passes it on in one
  /// go of at most 1 MB, at two bytes a character and with others' share.
  static const maxLength = 300000;

  /// The longest text to share as a message. Chat apps cut off what is
  /// longer (WhatsApp at 65,536), so that goes as a file.
  static const maxMessageLength = 60000;

  static String encode(Archive archive) {
    final json = jsonEncode({
      for (final file in archive.files)
        if (file.isFile && UserImageStorage.sanitizeRelative(file.name) == null)
          file.name: utf8.decode(file.content as List<int>),
    });
    final bytes = GZipCodec(level: 9).encode(utf8.encode(json));
    return '$prefix${base64Url.encode(bytes)}';
  }

  /// The archive [text] was made from. Throws an [ExportImportFailure] for
  /// any other text, and for one that lost a part on its way: half a backup
  /// must not be taken for a whole one.
  static Archive decode(String text) => ExportImportFailure.guardSync(
    ExportImportFailureReason.unreadableText,
    'Not a backup text',
    () {
      // Mail and chat apps may break the long line.
      final s = text.replaceAll(RegExp(r'\s'), '');
      if (!s.startsWith(prefix)) throw const FormatException('No prefix');
      final bytes = gzip.decode(base64Url.decode(s.substring(prefix.length)));
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final archive = Archive();
      for (final MapEntry(:key, :value) in json.entries) {
        final content = utf8.encode(value as String);
        archive.addFile(ArchiveFile(key, content.length, content));
      }
      return archive;
    },
  );
}
