/// App updates: finding newer releases on GitHub and the "What's new" notes.
///
/// How releases work: every push to `main` makes CI build a signed APK and
/// publish a GitHub Release tagged `v<version>-<build>` (e.g. `v1.1.0-42`),
/// with notes taken from `assets/whats_new.json`. The app asks GitHub for the
/// latest release and offers it when its build number is higher.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Where releases are published.
const releaseRepo = 'ThatCanadiankid/TeachAssistPlus';

/// A semantic version like `1.2.3` (anything after `-`/`+` is ignored).
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  static AppVersion? tryParse(String? s) {
    if (s == null) return null;
    final m = RegExp(r'^v?(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(s.trim());
    if (m == null) return null;
    return AppVersion(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3] ?? '0'));
  }

  @override
  int compareTo(AppVersion other) => major != other.major
      ? major.compareTo(other.major)
      : minor != other.minor
          ? minor.compareTo(other.minor)
          : patch.compareTo(other.patch);

  bool operator >(AppVersion o) => compareTo(o) > 0;
  bool operator <=(AppVersion o) => compareTo(o) <= 0;

  @override
  bool operator ==(Object other) => other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

/// A published release, as far as the app cares.
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.build,
    required this.notes,
    required this.apkUrl,
    this.pageUrl,
    this.sha256,
    this.size,
  });

  final String version;
  final int build;

  /// Bullet points from the release notes.
  final List<String> notes;
  final Uri apkUrl;
  final Uri? pageUrl;

  /// Hex SHA-256 of the APK as published by GitHub, used to check the
  /// download before installing it.
  final String? sha256;

  /// APK size in bytes, for download progress.
  final int? size;
}

final _tagRe = RegExp(r'^v?(\d+\.\d+(?:\.\d+)?)-(\d+)$');

/// Reads GitHub's `releases/latest` JSON. Returns null if it isn't a release
/// this app understands (wrong tag format, no APK attached).
ReleaseInfo? parseRelease(Map<String, Object?> json) {
  final tag = json['tag_name'] as String? ?? '';
  final m = _tagRe.firstMatch(tag);
  if (m == null) return null;
  if (json['draft'] == true || json['prerelease'] == true) return null;

  Uri? apk;
  String? sha;
  int? size;
  for (final a in (json['assets'] as List?) ?? const []) {
    final asset = (a as Map).cast<String, Object?>();
    final name = asset['name'] as String? ?? '';
    if (name.endsWith('.apk')) {
      apk = Uri.tryParse(asset['browser_download_url'] as String? ?? '');
      final digest = asset['digest'] as String? ?? '';
      if (digest.startsWith('sha256:')) sha = digest.substring(7).toLowerCase();
      size = (asset['size'] as num?)?.toInt();
      break;
    }
  }
  if (apk == null) return null;

  return ReleaseInfo(
    version: m[1]!,
    build: int.parse(m[2]!),
    notes: bulletLines(json['body'] as String? ?? ''),
    apkUrl: apk,
    pageUrl: Uri.tryParse(json['html_url'] as String? ?? ''),
    sha256: sha,
    size: size,
  );
}

/// `- item` / `* item` lines from Markdown, without the bullet.
List<String> bulletLines(String markdown) => [
      for (final line in const LineSplitter().convert(markdown))
        if (RegExp(r'^\s*[-*]\s+').hasMatch(line)) line.replaceFirst(RegExp(r'^\s*[-*]\s+'), '').trim(),
    ];

class UpdateService {
  UpdateService({http.Client? client, this.repo = releaseRepo}) : _http = client ?? http.Client();

  final http.Client _http;
  final String repo;

  /// The latest published release, or null if there is none / GitHub is
  /// unreachable. Only asks GitHub for public release info; nothing about the
  /// user is sent.
  Future<ReleaseInfo?> latest() async {
    try {
      final res = await _http.get(
        Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
        headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'TeachAssistPlus'},
      ).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      return parseRelease((jsonDecode(res.body) as Map).cast<String, Object?>());
    } catch (_) {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// What's new
// ---------------------------------------------------------------------------

class WhatsNewEntry {
  const WhatsNewEntry({required this.version, required this.changes, this.date});
  final String version;
  final String? date;
  final List<String> changes;
}

List<WhatsNewEntry> parseWhatsNew(String json) => [
      for (final e in jsonDecode(json) as List)
        WhatsNewEntry(
          version: (e as Map)['version'] as String,
          date: e['date'] as String?,
          changes: [for (final c in e['changes'] as List) c as String],
        ),
    ];

/// Entries newer than [lastSeen] and not newer than [current], newest first.
List<WhatsNewEntry> entriesSince(List<WhatsNewEntry> all, String lastSeen, String current) {
  final from = AppVersion.tryParse(lastSeen);
  final to = AppVersion.tryParse(current);
  if (from == null || to == null) return const [];
  final out = [
    for (final e in all)
      if (AppVersion.tryParse(e.version) case final v? when v > from && v <= to) e,
  ];
  out.sort((a, b) => AppVersion.tryParse(b.version)!.compareTo(AppVersion.tryParse(a.version)!));
  return out;
}
