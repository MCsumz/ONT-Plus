import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/settings/domain/backup_text.dart';
import 'package:opennutritracker/features/settings/domain/export_import_failure.dart';

Archive _archive() {
  final archive = Archive();
  void add(String name, List<int> bytes) =>
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
  add(
    'user_intake.json',
    utf8.encode(
      jsonEncode([
        for (var i = 0; i < 200; i++)
          {'id': '$i', 'name': 'Müsli 🥣 "extra" $i', 'kcal': i * 1.5},
      ]),
    ),
  );
  add('weight_log.json', utf8.encode('[]'));
  add('meal_images/a.webp', [0xff, 0x00, 0xfe]);
  return archive;
}

String _content(Archive archive, String name) =>
    utf8.decode(archive.findFile(name)!.content as List<int>);

final _unreadable = throwsA(
  isA<ExportImportFailure>().having(
    (f) => f.reason,
    'reason',
    ExportImportFailureReason.unreadableText,
  ),
);

void main() {
  test('gives every file back as it was, without the photos', () {
    final archive = _archive();
    final back = BackupText.decode(BackupText.encode(archive));

    expect(back.files.map((f) => f.name), [
      'user_intake.json',
      'weight_log.json',
    ]);
    for (final file in back.files) {
      expect(_content(back, file.name), _content(archive, file.name));
    }
  });

  test('is one compressed word', () {
    final archive = _archive();
    final text = BackupText.encode(archive);
    expect(text, matches(RegExp(r'^ONTX1:[A-Za-z0-9_=-]+$')));
    expect(text.length, lessThan(_content(archive, 'user_intake.json').length));
  });

  test('line breaks and spaces from a mail do not matter', () {
    final text = BackupText.encode(_archive());
    final broken = StringBuffer('\n ');
    for (var i = 0; i < text.length; i += 76) {
      broken.writeln(
        text.substring(i, i + 76 > text.length ? text.length : i + 76),
      );
    }
    expect(BackupText.decode('$broken').files, hasLength(2));
  });

  test('a text that lost its end is refused, wherever it was cut', () {
    final text = BackupText.encode(_archive());
    // The last characters are the checksum and length of the compressed
    // data, so a cut there leaves the backup itself whole.
    for (var end = 0; end < text.length - 16; end += 7) {
      expect(
        () => BackupText.decode(text.substring(0, end)),
        _unreadable,
        reason: 'cut at $end of ${text.length}',
      );
    }
  });

  test('any other text is refused', () {
    for (final other in ['', 'hello', 'CTX1:abc', 'ONTX1:', 'ONTX1:%%%']) {
      expect(() => BackupText.decode(other), _unreadable, reason: other);
    }
  });
}
