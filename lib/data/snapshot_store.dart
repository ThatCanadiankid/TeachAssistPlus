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
    await _appendHistory(snapshot);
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

  Future<void> _appendHistory(GradesSnapshot s) async {
    final h = await history();
    var changed = false;
    for (final c in s.home.courses) {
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
    final avg = semesterAverage(s);
    if (avg != null) {
      final points = h.putIfAbsent(averageHistoryKey, () => []);
      if (points.isEmpty || (points.last.mark - avg).abs() >= 0.05) {
        points.add(MarkPoint(s.fetchedAt, avg));
        changed = true;
      }
    }
    if (!changed) return;
    await _historyFile.writeAsString(jsonEncode({
      for (final e in h.entries) e.key: [for (final p in e.value) p.toJson()],
    }));
  }

  Future<void> clear() async {
    for (final f in [_snapshotFile, _historyFile]) {
      if (await f.exists()) await f.delete();
    }
  }
}
