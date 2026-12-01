/// Parsers for TeachAssist HTML pages. Pure functions: HTML in, models out.
///
/// The selectors here follow the real pages in `test/fixtures/`. They match on
/// page structure, text and TA's category colours rather than brittle
/// `nth-child` chains, so small layout changes don't break everything.
library;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'models.dart';

/// Thrown when a page doesn't look like what we expected.
class TaParseException implements Exception {
  TaParseException(this.page, this.message);
  final String page;
  final String message;
  @override
  String toString() => 'Could not read the $page page: $message';
}

// ---------------------------------------------------------------------------
// Page detection
// ---------------------------------------------------------------------------

/// The login form is shown: either the login page or an expired session.
bool isLoginPage(String html) {
  final lower = html.toLowerCase();
  return lower.contains('name="loginform"') ||
      (lower.contains('type="password"') && lower.contains('name="username"'));
}

/// TA rejected the student number / password.
bool isInvalidLogin(String html, {Uri? url}) {
  if (url != null && url.queryParameters['error_message'] == '3') return true;
  return isLoginPage(html) && html.contains('Invalid Login');
}

bool isStudentReportsPage(String html) =>
    html.contains('Student Reports for') ||
    html.contains('<title>Student Reports</title>');

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

final _ws = RegExp(r'\s+');

/// Text with whitespace (and &nbsp;) collapsed.
String _clean(String? s) =>
    (s ?? '').replaceAll(' ', ' ').replaceAll(_ws, ' ').trim();

/// Element text, with `<br>` turned into newlines so lines can be split.
String _textWithBreaks(Element e) {
  final b = StringBuffer();
  void walk(Node n) {
    if (n is Text) {
      b.write(n.text);
    } else if (n is Element) {
      if (n.localName == 'br') {
        b.write('\n');
      } else {
        n.nodes.forEach(walk);
      }
    }
  }

  e.nodes.forEach(walk);
  return b.toString();
}

List<String> _lines(Element e) => _textWithBreaks(e)
    .split('\n')
    .map(_clean)
    .where((l) => l.isNotEmpty)
    .toList();

double? _num(String? s) => s == null ? null : double.tryParse(s.trim());

String? _match(RegExp re, String s, [int group = 1]) =>
    re.firstMatch(s)?.group(group);

int? _color(String? bgcolor) {
  if (bgcolor == null) return null;
  final hex = bgcolor.replaceAll('#', '').trim();
  if (hex.length != 6) return null;
  return int.tryParse(hex, radix: 16);
}

/// `<tr>`s that belong to [table] itself, not to tables nested inside it.
List<Element> _rows(Element table) {
  final rows = <Element>[];
  for (final child in table.children) {
    if (child.localName == 'tr') {
      rows.add(child);
    } else if (const {'tbody', 'thead', 'tfoot'}.contains(child.localName)) {
      rows.addAll(child.children.where((e) => e.localName == 'tr'));
    }
  }
  return rows;
}

List<Element> _cells(Element row) =>
    row.children.where((e) => e.localName == 'td' || e.localName == 'th').toList();

final _dateRe = RegExp(r'(\d{4})-(\d{2})-(\d{2})');

DateTime? _date(String s) {
  final m = _dateRe.firstMatch(s);
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

// ---------------------------------------------------------------------------
// Student Reports (home) page
// ---------------------------------------------------------------------------

final _studentNumberRe = RegExp(r'Student Reports? for\s+(\d+)');
final _studentIdRe = RegExp(r'student_id=(\d+)');
final _schoolIdRe = RegExp(r'school_id=(\d+)');
final _subjectIdRe = RegExp(r'subject_id=(\d+)');
final _midtermRe = RegExp(r'MIDTERM MARK:\s*([\d.]+)\s*%', caseSensitive: false);
final _finalRe = RegExp(r'FINAL MARK:\s*([\d.]+)\s*%', caseSensitive: false);
final _currentMarkRe = RegExp(r'current mark\s*=\s*(.+)', caseSensitive: false);
final _percentRe = RegExp(r'(-?\d+(?:\.\d+)?)\s*%');
final _blockRe = RegExp(r'Block:\s*([^-\s]*)\s*(?:-\s*rm\.\s*(.*))?', caseSensitive: false);

/// Parses `listReports.php`. [pageUrl] resolves relative report links.
StudentHome parseStudentHome(String html, {Uri? pageUrl}) {
  final doc = html_parser.parse(html);
  final body = doc.body;
  if (body == null) throw TaParseException('Student Reports', 'empty page');

  Element? table = doc.querySelector('table[width="85%"]');
  table ??= doc.querySelectorAll('table').cast<Element?>().firstWhere(
        (t) => t!.querySelectorAll('th').any((th) => _clean(th.text) == 'Course Name'),
        orElse: () => null,
      );
  if (table == null) {
    throw TaParseException('Student Reports', 'course table not found');
  }

  final courses = <Course>[];
  for (final row in _rows(table)) {
    final cells = row.children.where((e) => e.localName == 'td').toList();
    if (cells.length < 3) continue; // header row uses <th>

    // Cell 1: "CODE : Name" / "Block: P1 - rm. 123"
    final lines = _lines(cells[0]);
    if (lines.isEmpty) continue;
    final first = lines.first;
    final colon = first.indexOf(':');
    final code = _clean(colon >= 0 ? first.substring(0, colon) : first);
    final name = colon >= 0 ? _clean(first.substring(colon + 1)) : '';
    String? block, room;
    for (final l in lines.skip(1)) {
      final m = _blockRe.firstMatch(l);
      if (m != null) {
        block = _clean(m[1]);
        room = _clean(m[2]);
        if (block.isEmpty) block = null;
        if (room.isEmpty) room = null;
      }
    }

    // Cell 2: "2026-09-08 ~ 2027-02-02"
    final dates = _dateRe.allMatches(cells[1].text).toList();
    final start = dates.isNotEmpty ? _date(dates[0][0]!) : null;
    final end = dates.length > 1 ? _date(dates[1][0]!) : null;

    // Cell 3: midterm/final badges and the "current mark" link (if any).
    final markCell = cells[2];
    final markText = _clean(markCell.text);
    final midterm = _num(_match(_midtermRe, markText));
    final finalMark = _num(_match(_finalRe, markText));

    String? reportUrl, subjectId, currentText;
    double? current;
    final link = markCell.querySelectorAll('a').cast<Element?>().firstWhere(
          (a) => (a!.attributes['href'] ?? '').contains('viewReport'),
          orElse: () => null,
        );
    if (link != null) {
      final href = link.attributes['href']!;
      reportUrl = pageUrl != null ? pageUrl.resolve(href).toString() : href;
      subjectId = _match(_subjectIdRe, href);
      final linkText = _clean(link.text);
      currentText = _clean(_match(_currentMarkRe, linkText) ?? linkText);
      current = _num(_match(_percentRe, currentText));
    }

    courses.add(Course(
      code: code,
      name: name,
      block: block,
      room: room,
      startDate: start,
      endDate: end,
      currentMark: current,
      currentMarkText: currentText,
      midtermMark: midterm,
      finalMark: finalMark,
      subjectId: subjectId,
      reportUrl: reportUrl,
    ));
  }

  // School calendar: the <td> whose <i> says "today".
  String? dayCycle;
  for (final td in doc.querySelectorAll('td')) {
    final label = td.querySelector('i');
    if (label != null && _clean(label.text).toLowerCase() == 'today') {
      final box = td.querySelector('div');
      final t = _clean(box?.text);
      if (t.isNotEmpty) dayCycle = t;
      break;
    }
  }

  final schoolName = _clean(doc.querySelector('div.red_border_message h2')?.text);

  return StudentHome(
    courses: courses,
    studentNumber: _match(_studentNumberRe, _clean(doc.querySelector('h1')?.text)),
    studentId: _match(_studentIdRe, html),
    schoolId: _match(_schoolIdRe, html),
    schoolName: schoolName.isEmpty ? null : schoolName,
    dayCycle: dayCycle,
  );
}

// ---------------------------------------------------------------------------
// Course report page
// ---------------------------------------------------------------------------

/// Well-known category names → TA's one-letter keys.
const _knownKeys = <String, String>{
  'knowledge': 'K',
  'thinking': 'T',
  'communication': 'C',
  'application': 'A',
  'other': 'O',
  'final': 'F',
  'culminating': 'F',
};

final _weightRe = RegExp(r'weight\s*=\s*([\d.]+)', caseSensitive: false);
final _noWeightRe = RegExp(r'no\s+weight', caseSensitive: false);
final _scoreRe = RegExp(r'^\s*([^/:=]*?)\s*/\s*([\d.]+)');
final _generatedRe = RegExp(r'report generated on (\d{4})/(\d{1,2})/(\d{1,2})\s+(\d{1,2}):(\d{2})');
final _avgRowRe = RegExp(r'^\s*([A-Za-z0-9]+)\s*:\s*(.+?)\s*$');

/// Parses `viewReport.php` (and, best-effort, `viewReportOE.php`).
CourseReport parseCourseReport(String html, {Uri? pageUrl}) {
  final doc = html_parser.parse(html);
  final isOe = (pageUrl?.path.contains('viewReportOE') ?? false) ||
      doc.querySelectorAll('th').any((th) => _clean(th.text).contains('Overall Expectation'));
  if (isOe) return _parseOeReport(doc, html);

  final courseCode = _clean(doc.querySelector('div.green_border_message h2')?.text);

  // --- Assessment table: header row starts with <th>Assignment</th>.
  Element? table;
  Element? header;
  for (final t in doc.querySelectorAll('table')) {
    final rows = _rows(t);
    if (rows.isEmpty) continue;
    final firstCells = _cells(rows.first);
    if (firstCells.isNotEmpty && _clean(firstCells.first.text) == 'Assignment') {
      table = t;
      header = rows.first;
      break;
    }
  }
  if (table == null || header == null) {
    throw TaParseException('course report', 'assessment table not found');
  }

  // --- Categories, in column order.
  final headerCells = _cells(header).skip(1).toList();
  final averages = _parseCategoryAverages(doc);
  final weights = _parseRoseWeights(doc) ?? _parseWeightingTable(doc);
  final usedKeys = <String>{};
  final categories = <Category>[];
  for (final cell in headerCells) {
    final name = _clean(cell.text);
    var key = averages.keyForName(name) ?? _guessKey(name);
    // Keep keys unique even for odd custom categories.
    var unique = key;
    var n = 2;
    while (usedKeys.contains(unique)) {
      unique = '$key$n';
      n++;
    }
    usedKeys.add(unique);
    categories.add(Category(
      key: unique,
      name: name,
      color: _color(cell.attributes['bgcolor']),
      weight: weights?[unique] ?? weights?[name.toLowerCase()],
      reportedAverage: averages.averageFor(unique, name),
    ));
  }

  // --- Assessments: a row with the name (rowspan=2), then a feedback row.
  final assessments = <Assessment>[];
  final rows = _rows(table).skip(1).toList();
  for (var i = 0; i < rows.length; i++) {
    final cells = _cells(rows[i]);
    if (cells.isEmpty) continue;
    final nameCell = cells.first;
    final isAssessmentRow = nameCell.attributes.containsKey('rowspan') ||
        cells.length == categories.length + 1;
    if (!isAssessmentRow) continue;

    final marks = <CategoryMark>[];
    final markCells = cells.skip(1).toList();
    for (var c = 0; c < markCells.length && c < categories.length; c++) {
      final m = _parseMarkCell(markCells[c], categories[c].key);
      if (m != null) marks.add(m);
    }

    String? feedback;
    if (i + 1 < rows.length) {
      final next = _cells(rows[i + 1]);
      if (next.length == 1 && next.first.attributes.containsKey('colspan')) {
        final lines = _lines(next.first);
        final text = lines.join('\n').trim();
        if (text.isNotEmpty) feedback = text;
        i++;
      }
    }

    assessments.add(Assessment(
      name: _clean(nameCell.text),
      marks: marks,
      feedback: feedback,
    ));
  }

  // --- Course mark: the big number next to the word "Course".
  String? markText;
  for (final tr in doc.querySelectorAll('tr')) {
    final cells = _cells(tr);
    if (cells.length >= 2 && _clean(cells[1].text) == 'Course') {
      markText = _clean(cells[0].text);
      break;
    }
  }
  markText ??= _match(RegExp(r'(\d+(?:\.\d+)?\s*%)\s*Course\b'), _clean(doc.body?.text));

  return CourseReport(
    courseCode: courseCode.isEmpty ? null : courseCode,
    categories: categories,
    assessments: assessments,
    reportedMark: _num(_match(_percentRe, markText ?? '')),
    reportedMarkText: (markText == null || markText.isEmpty) ? null : markText,
    generatedAt: _parseGenerated(html),
  );
}

CategoryMark? _parseMarkCell(Element cell, String key) {
  final text = _clean(cell.text);
  if (text.isEmpty) return null; // not assessed in this category

  final bg = (cell.attributes['bgcolor'] ?? '').replaceAll('#', '').toLowerCase();
  var status = switch (bg) {
    'ffaaaa' => MarkStatus.pending,
    '999999' => MarkStatus.noMark,
    _ => MarkStatus.counted,
  };

  final scoreMatch = _scoreRe.firstMatch(text);
  final scoreText = _clean(scoreMatch?.group(1));
  final outOf = _num(scoreMatch?.group(2));
  var score = _num(scoreText);
  String? level;
  if (score == null && scoreText.isNotEmpty) level = scoreText;

  double weight;
  final w = _weightRe.firstMatch(text);
  if (w != null) {
    weight = double.parse(w[1]!);
  } else if (_noWeightRe.hasMatch(text)) {
    weight = 0;
  } else {
    weight = 1;
  }

  if (status == MarkStatus.counted && score == null && level == null) {
    status = MarkStatus.pending;
  }
  if (scoreMatch == null && status == MarkStatus.counted) return null;

  return CategoryMark(
    categoryKey: key,
    status: status,
    score: score,
    outOf: outOf,
    weight: weight,
    levelText: level,
  );
}

class _Averages {
  final byKey = <String, double?>{};
  final keyByName = <String, String>{};

  String? keyForName(String name) => keyByName[name.toLowerCase()];

  double? averageFor(String key, String name) =>
      byKey[key] ?? byKey[keyByName[name.toLowerCase()]];
}

/// "Category Averages" table: `K : Knowledge/Understanding | 89.6%`.
_Averages _parseCategoryAverages(Document doc) {
  final result = _Averages();
  for (final t in doc.querySelectorAll('table')) {
    final rows = _rows(t);
    if (rows.isEmpty || !_clean(rows.first.text).contains('Category Averages')) continue;
    for (final r in rows.skip(1)) {
      final cells = _cells(r);
      if (cells.length < 2) continue;
      final m = _avgRowRe.firstMatch(_clean(cells[0].text));
      if (m == null) continue;
      final key = m[1]!;
      result.keyByName[m[2]!.toLowerCase()] = key;
      result.byKey[key] = _num(_match(_percentRe, _clean(cells[1].text)));
    }
    break;
  }
  return result;
}

/// Category weights from the rose chart image URL:
/// `rose_custom.php?category[]=K&weight[]=0.2&...`.
Map<String, double>? _parseRoseWeights(Document doc) {
  for (final img in doc.querySelectorAll('img')) {
    final src = img.attributes['src'] ?? '';
    if (!src.contains('rose')) continue;
    final q = src.contains('?') ? src.substring(src.indexOf('?') + 1) : '';
    final cats = <String>[];
    final ws = <double>[];
    for (final part in q.split('&')) {
      final eq = part.indexOf('=');
      if (eq < 0) continue;
      final k = Uri.decodeQueryComponent(part.substring(0, eq));
      final v = Uri.decodeQueryComponent(part.substring(eq + 1));
      if (k == 'category[]') cats.add(v);
      if (k == 'weight[]') ws.add(double.tryParse(v) ?? 0);
    }
    if (cats.isEmpty || cats.length != ws.length) continue;
    return {for (var i = 0; i < cats.length; i++) cats[i]: ws[i]};
  }
  return null;
}

/// Older layout: a table with a "Course Weighting" column, percentages.
Map<String, double>? _parseWeightingTable(Document doc) {
  for (final t in doc.querySelectorAll('table')) {
    final text = _clean(t.text).toLowerCase();
    if (!text.contains('course weighting')) continue;
    final out = <String, double>{};
    for (final r in _rows(t)) {
      final cells = _cells(r);
      if (cells.length < 2) continue;
      final name = _clean(cells[0].text).toLowerCase();
      final pcts = _percentRe.allMatches(_clean(r.text)).map((m) => double.parse(m[1]!)).toList();
      if (pcts.isEmpty || name.isEmpty) continue;
      final value = (pcts.length > 1 ? pcts[1] : pcts[0]) / 100;
      out[name] = value;
      final key = _guessKey(name);
      out.putIfAbsent(key, () => value);
    }
    if (out.isNotEmpty) return out;
  }
  return null;
}

String _guessKey(String name) {
  final lower = name.toLowerCase();
  for (final e in _knownKeys.entries) {
    if (lower.startsWith(e.key) || lower.contains('${e.key} ')) return e.value;
  }
  final letter = RegExp(r'[A-Za-z]').firstMatch(name)?.group(0);
  return (letter ?? '?').toUpperCase();
}

DateTime? _parseGenerated(String html) {
  final m = _generatedRe.firstMatch(html);
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!),
      int.parse(m[4]!), int.parse(m[5]!));
}

// ---------------------------------------------------------------------------
// OE ("By Overall Expectation") report. Best-effort: no real sample yet.
// ---------------------------------------------------------------------------

final _expectationRe = RegExp(r'^([A-Z]\d+(?:\.\d+)?)\.?\s*:?\s*(.*)$', dotAll: true);
final _totalWeightRe = RegExp(r'total weight:\s*([\d.]+)', caseSensitive: false);

CourseReport _parseOeReport(Document doc, String html) {
  final expectations = <Expectation>[];
  final assessmentsByName = <String, List<CategoryMark>>{};
  final feedbackByName = <String, String>{};
  final order = <String>[];

  for (final t in doc.querySelectorAll('table')) {
    final rows = _rows(t);
    if (rows.isEmpty) continue;
    final head = _cells(rows.first).map((c) => _clean(c.text)).toList();

    if (head.isNotEmpty && head.first.contains('Overall Expectation')) {
      String? strand;
      for (final r in rows.skip(1)) {
        final cells = _cells(r);
        if (cells.length == 1) {
          strand = _clean(cells.first.text);
          continue;
        }
        if (cells.length < 3) continue;
        final m = _expectationRe.firstMatch(_clean(cells[0].text));
        if (m == null) continue;
        final markText = _clean(cells.last.text);
        expectations.add(Expectation(
          code: m[1]!,
          description: _clean(m[2]),
          percent: _num(_match(_percentRe, markText)),
          totalWeight: _num(_match(_totalWeightRe, markText)),
          strand: strand,
        ));
      }
    } else if (head.length >= 5 && head[0] == 'Task Name' && head[1] == 'Expectation') {
      for (final r in rows.skip(1)) {
        final cells = _cells(r);
        if (cells.length < 5) continue;
        final name = _clean(cells[0].text);
        final code = _clean(cells[1].text).replaceAll(RegExp(r'\.$'), '');
        final score = _num(_clean(cells[2].text));
        final outOf = _num(_clean(cells[3].text).replaceAll('/', ''));
        final weight = _num(_clean(cells[4].text)) ?? 1;
        if (!assessmentsByName.containsKey(name)) order.add(name);
        assessmentsByName.putIfAbsent(name, () => []).add(CategoryMark(
              categoryKey: code,
              status: score == null ? MarkStatus.pending : MarkStatus.counted,
              score: score,
              outOf: outOf,
              weight: weight,
            ));
        if (cells.length > 5) {
          final fb = _clean(cells[5].text);
          if (fb.isNotEmpty) feedbackByName[name] = fb;
        }
      }
    }
  }

  if (expectations.isEmpty && assessmentsByName.isEmpty) {
    throw TaParseException('course report', 'unrecognised Overall Expectations layout');
  }

  final courseCode = _clean(doc.querySelector('h2')?.text ?? doc.querySelector('h1')?.text);
  return CourseReport(
    courseCode: courseCode.isEmpty ? null : courseCode,
    isOverallExpectations: true,
    expectations: expectations,
    categories: [
      for (final e in expectations)
        Category(key: e.code, name: e.description, reportedAverage: e.percent),
    ],
    assessments: [
      for (final n in order)
        Assessment(name: n, marks: assessmentsByName[n]!, feedback: feedbackByName[n]),
    ],
    generatedAt: _parseGenerated(html),
  );
}
