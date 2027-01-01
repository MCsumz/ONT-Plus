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

  static final _tag = RegExp(r'^v(\d{1,4}\.\d{1,4}\.\d{1,4})-plus\.\d{1,4}$');
  static final _page = RegExp(r'/releases/tag/([^/]+)$');

  /// The version of the release whose page is at [address].
  static String? versionOfPage(String address) {
    final tag = _page.firstMatch(address)?.group(1);
    return tag == null ? null : _tag.firstMatch(tag)?.group(1);
  }

  /// Its tag, "v2.8.19-plus.1", as the address of its APK has it.
  String? get tag {
    final path = apk?.url.pathSegments ?? const [];
    final tag = path.length < 2 ? null : path[path.length - 2];
    return tag != null && _tag.hasMatch(tag) ? tag : null;
  }

  static final _digest = RegExp(r'^sha256:([0-9a-f]{64})$');

  /// Far more than ONT+ will ever be: nothing larger is downloaded.
  static const _maxSize = 500 * 1024 * 1024;

  /// The release GitHub's API describes in [json]. Anything unexpected is no
  /// release: a draft, a preview, another kind of tag. Its APK is only taken
  /// under the name ONT+ publishes it by, from [downloads], this
  /// repository's own releases, and with a checksum to hold it to.
  static AppUpdate? fromRelease(Object? json, String downloads) {
    if (json is! Map || json['draft'] == true || json['prerelease'] == true) {
      return null;
    }
    final tag = json['tag_name'];
    final version = tag is String ? _tag.firstMatch(tag)?.group(1) : null;
    if (version == null) return null;
    final notes = json['body'];
    return AppUpdate(
      version: version,
      notes: notes is String ? notes : '',
      apk: _apkIn(json['assets'], '$downloads$tag/', version),
    );
  }

  static AppUpdateFile? _apkIn(Object? assets, String folder, String version) {
    if (assets is! List) return null;
    final name = 'ONT-Plus-$version-plus.apk';
    for (final asset in assets) {
      if (asset is! Map || asset['name'] != name) continue;
      final size = asset['size'];
      final digest = asset['digest'];
      final sha256 =
          digest is String ? _digest.firstMatch(digest)?.group(1) : null;
      if (sha256 == null || size is! int || size <= 0 || size > _maxSize) {
        return null;
      }
      final url = '$folder$name';
      if (asset['browser_download_url'] != url) return null;
      return AppUpdateFile(url: Uri.parse(url), size: size, sha256: sha256);
    }
    return null;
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
