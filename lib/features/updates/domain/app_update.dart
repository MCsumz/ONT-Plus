/// One file of a release, with what GitHub says it must look like.
class AppUpdateFile {
  final Uri url;
  final int size;

  /// Lower-case hex SHA-256.
  final String sha256;

  const AppUpdateFile({
    required this.url,
    required this.size,
    required this.sha256,
  });

  Map<String, dynamic> toJson() => {
    'url': url.toString(),
    'size': size,
    'sha256': sha256,
  };

  static AppUpdateFile? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = Uri.tryParse(json['url'] as String? ?? '');
    final size = json['size'];
    final sha256 = json['sha256'];
    if (url == null || size is! int || sha256 is! String) return null;
    return AppUpdateFile(url: url, size: size, sha256: sha256);
  }
}

/// A release of ONT+ on GitHub.
class AppUpdate {
  /// "2.8.19".
  final String version;
  final String notes;
  final AppUpdateFile? apk;

  const AppUpdate({
    required this.version,
    this.notes = '',
    this.apk,
  });

  /// The release GitHub's API describes in [json], or null when it isn't one
  /// with a version. Files are only taken from [downloads], this
  /// repository's own releases, and only with a checksum to hold them to.
  static AppUpdate? fromRelease(Map<String, dynamic> json, String downloads) {
    final version = versionIn(json['tag_name'] as String? ?? '');
    if (version == null) return null;
    AppUpdateFile? apk() {
      for (final asset in json['assets'] as List? ?? const []) {
        if (asset is! Map) continue;
        final name = asset['name'] as String? ?? '';
        final url = asset['browser_download_url'] as String? ?? '';
        final size = asset['size'];
        final digest = RegExp(
          r'^sha256:([0-9a-f]{64})$',
        ).firstMatch((asset['digest'] as String? ?? '').toLowerCase());
        if (name.endsWith('.apk') &&
            url.startsWith(downloads) &&
            size is int &&
            digest != null) {
          return AppUpdateFile(
            url: Uri.parse(url),
            size: size,
            sha256: digest.group(1)!,
          );
        }
      }
      return null;
    }

    return AppUpdate(
      version: version,
      notes: json['body'] as String? ?? '',
      apk: apk(),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'notes': notes,
    'apk': apk?.toJson(),
  };

  static AppUpdate? fromJson(Object? json) {
    if (json is! Map) return null;
    final version = json['version'];
    if (version is! String) return null;
    return AppUpdate(
      version: version,
      notes: json['notes'] as String? ?? '',
      apk: AppUpdateFile.fromJson(json['apk']),
    );
  }

  /// The "2.8.19" of "v2.8.19-plus.1" or "2.8.19-plus".
  static String? versionIn(String text) =>
      RegExp(r'^v?(\d+\.\d+\.\d+)').firstMatch(text)?.group(1);

  /// Whether [version] comes after [other], number by number.
  static bool isNewer(String version, String other) {
    final a = versionIn(version)?.split('.').map(int.parse).toList();
    final b = versionIn(other)?.split('.').map(int.parse).toList();
    if (a == null || b == null) return false;
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }

  /// What is new as plain lines: the notes without their markup, up to the
  /// checksums, which are for people downloading by hand.
  List<String> get noteLines {
    final lines = <String>[];
    for (final raw in notes.split('\n')) {
      if (raw.startsWith('#') && raw.toLowerCase().contains('checksum')) break;
      final line = raw
          .replaceFirst(RegExp(r'^#+\s*'), '')
          .replaceFirst(RegExp(r'^\s*[-*]\s+'), '\u2022 ')
          .replaceAllMapped(
            RegExp(r'\[([^\]]+)\]\([^)]*\)'),
            (match) => match.group(1)!,
          )
          .replaceAll(RegExp(r'\*\*|`'), '')
          .replaceAllMapped(
            RegExp(r'\*([^*]+)\*'),
            (match) => match.group(1)!,
          )
          .trim();
      if (line.isNotEmpty) lines.add(line);
    }
    return lines;
  }
}
