/// On-device cache of the last good data, plus a small mark history.
///
/// Plain JSON files in the app's private storage directory. Grades are not
/// secrets in the same way the password is, and the app's private directory
/// isn't readable by other apps.
library;

import 'dart:convert';
import 'dart:io';

import '../ta/models.dart';
import 'changes.dart';
import 'stats.dart';

class MarkPoint {
  const MarkPoint(this.at, this.mark);
  final DateTime at;
  final double mark;

  Map<String, Object?> toJson() => {'t': at.toIso8601String(), 'm': mark};
  factory MarkPoint.fromJson(Map<String, Object?> j) =>
      MarkPoint(DateTime.parse(j['t'] as String), (j['m'] as num).toDouble());
}

class SnapshotStore {
  SnapshotStore(this.directory);

  final Directory directory;

  File get _snapshotFile => File('${directory.path}/snapshot.json');
  File get _historyFile => File('${directory.path}/history.json');
  File get _bgHomeFile => File('${directory.path}/bg_home.json');

  /// Exists once the history recorded by older versions has been cleaned.
  File get _cleanedMarker => File('${directory.path}/history_cleaned_v1');

  Future<GradesSnapshot?> load() async {
    try {
      if (!await _snapshotFile.exists()) return null;
      final json = jsonDecode(await _snapshotFile.readAsString());
      return GradesSnapshot.fromJson((json as Map).cast<String, Object?>());
    } catch (_) {
      return null; // corrupt or from an incompatible version: start fresh
    }
  }

  Future<void> save(GradesSnapshot snapshot) async {
    await directory.create(recursive: true);
    final tmp = File('${_snapshotFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
    await tmp.rename(_snapshotFile.path);
    await appendHistory(snapshot, full: true);
  }

  /// Course key → mark over time. The semester average is stored under
  /// [averageHistoryKey].
  Future<Map<String, List<MarkPoint>>> history() async {
    try {
      if (!await _historyFile.exists()) return {};
      final json = (jsonDecode(await _historyFile.readAsString()) as Map);
      return {
        for (final e in json.entries)
          e.key as String: [
            for (final p in e.value as List)
              MarkPoint.fromJson((p as Map).cast<String, Object?>()),
          ],
      };
    } catch (_) {
      return {};
    }
  }

  /// The newest course list we know about (from the last full refresh or the
  /// last background check), used as the baseline for "what changed".
  Future<(StudentHome, DateTime)?> latestHome() async {
    final full = await load();
    (StudentHome, DateTime)? bg;
    try {
      if (await _bgHomeFile.exists()) {
        final j = (jsonDecode(await _bgHomeFile.readAsString()) as Map).cast<String, Object?>();
        bg = (
          StudentHome.fromJson((j['home'] as Map).cast<String, Object?>()),
          DateTime.parse(j['fetchedAt'] as String),
        );
      }
    } catch (_) {
      bg = null;
    }
    if (full == null) return bg;
    if (bg == null || !bg.$2.isAfter(full.fetchedAt)) return (full.home, full.fetchedAt);
    return bg;
  }

  /// Saves the course list from a background check (the full snapshot is
  /// left alone until the app refreshes). [reports] are the courses whose
  /// report the check fetched because their mark changed; only those get a
  /// new history point.
  Future<void> saveBackgroundHome(
    StudentHome home,
    DateTime at, {
    Map<String, CourseReport> reports = const {},
  }) async {
    await directory.create(recursive: true);
    await _bgHomeFile.writeAsString(jsonEncode({'fetchedAt': at.toIso8601String(), 'home': home.toJson()}));
    await appendHistory(GradesSnapshot(fetchedAt: at, home: home, reports: reports));
  }

  /// Drops cached marks but keeps mark history.
  Future<void> clearSnapshot() async {
    for (final f in [_snapshotFile, _bgHomeFile]) {
      if (await f.exists()) await f.delete();
    }
  }

  /// Records marks that changed. Only the app's own calculation from a
  /// course's report is recorded: TeachAssist's course-list number is
  /// rounded differently, and mixing the two made the history zig-zag. A
  /// course with a report that isn't in [s] gets no point. [full]: a
  /// complete refresh (every report fetched).
  Future<void> appendHistory(GradesSnapshot s, {bool full = false}) async {
    final h = await history();
    var changed = false;
    for (final c in s.home.courses) {
      if (c.hasReport && s.reports[c.key] == null) continue;
      final mark = courseMarkOf(c, s.reports[c.key]);
      if (mark == null) continue;
      final points = h.putIfAbsent(c.key, () => []);
      if (points.isEmpty || (points.last.mark - mark).abs() >= 0.05) {
        points.add(MarkPoint(s.fetchedAt, mark));
        changed = true;
      }
    }

    // Semester average. Installs that recorded courses before the average
    // was tracked get it rebuilt from the course history once.
    if (!h.containsKey(averageHistoryKey)) {
      final seeded = backfillAverage(h, s.home.courses);
      if (seeded.isNotEmpty) {
        h[averageHistoryKey] = seeded;
        changed = true;
      }
    }
    // From each course's latest recorded mark, so it's consistent even when
    // only some reports were fetched.
    final avg = averageFromHistory(h, s.home.courses, s.fetchedAt);
    if (avg != null) {
      final points = h.putIfAbsent(averageHistoryKey, () => []);
      if (points.isEmpty || (points.last.mark - avg).abs() >= 0.05) {
        points.add(MarkPoint(s.fetchedAt, avg));
        changed = true;
      }
    }
    // Once, after a full refresh (so the newest point is the app's own):
    // smooth out the zig-zags older versions recorded.
    if (full && !await _cleanedMarker.exists()) {
      for (final e in h.entries.toList()) {
        h[e.key] = removeZigZags(e.value);
      }
      changed = true;
      await _historyFile.parent.create(recursive: true);
      await _cleanedMarker.writeAsString('1');
    }
    if (!changed) return;
    await _historyFile.writeAsString(jsonEncode({
      for (final e in h.entries) e.key: [for (final p in e.value) p.toJson()],
    }));
  }

  Future<void> clear() async {
    for (final f in [_snapshotFile, _historyFile, _bgHomeFile]) {
      if (await f.exists()) await f.delete();
    }
  }
}
