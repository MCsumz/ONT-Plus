/// One paragraph of news. The text may still hold **bold** and *italic*.
/// [depth] is 1 for a point below another one.
typedef NoteLine = ({String text, bool bullet, bool heading, int depth});

/// One version out of CHANGELOG.md.
typedef ReleaseChange = ({
  String version,
  DateTime? date,
  List<NoteLine> lines,
});

final _heading = RegExp(r'^(?:#+\s*(.+)|\*\*([^*]+)\*\*)$');
final _bullet = RegExp(r'^[-*]\s+(.+)$');
final _link = RegExp(r'\[([^\]]+)\]\([^)]*\)');
final _checksums = RegExp(r'^#+ *Checksums', multiLine: true);
final _section = RegExp(r'^## +(.*)$', multiLine: true);
final _version = RegExp(r'^\[?v?(\d+\.\d+\.\d+)\b');
final _date = RegExp(r'\d{4}-\d{2}-\d{2}');

/// Markdown as it is used in the release notes. Links only keep their words,
/// and what follows the checksums is for downloads by hand.
List<NoteLine> noteLines(String markdown) {
  final out = <NoteLine>[];
  for (final raw in markdown.split(_checksums).first.split('\n')) {
    final line = raw
        .trim()
        .replaceAll('`', '')
        .replaceAllMapped(_link, (m) => m[1]!);
    if (line.isEmpty) continue;
    final heading = _heading.firstMatch(line);
    final bullet = heading == null ? _bullet.firstMatch(line) : null;
    out.add((
      text: heading?[1] ?? heading?[2] ?? bullet?[1] ?? line,
      bullet: bullet != null,
      heading: heading != null,
      depth: bullet != null && raw.startsWith(RegExp(r'\s{2}|\t')) ? 1 : 0,
    ));
  }
  return out;
}

/// The versions in the order they are in. Each starts with a line such as
/// `## 2.8.53 - 2026-12-31`; any other `##` section is left out.
List<ReleaseChange> parseChangelog(String markdown) {
  final heads = _section.allMatches(markdown).toList();
  return [
    for (final (i, head) in heads.indexed)
      if (_version.firstMatch(head[1]!) case final version?)
        (
          version: version[1]!,
          date: DateTime.tryParse(_date.firstMatch(head[1]!)?[0] ?? ''),
          lines: noteLines(
            markdown.substring(
              head.end,
              i + 1 < heads.length ? heads[i + 1].start : null,
            ),
          ),
        ),
  ];
}
