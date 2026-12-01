/// Plain data models for what TeachAssist shows. Pure Dart: no Flutter.
///
/// Every model can round-trip through JSON so snapshots can be cached on disk.
library;

double? _toDouble(Object? v) => v == null ? null : (v as num).toDouble();
DateTime? _toDate(Object? v) => v == null ? null : DateTime.parse(v as String);

/// One row of the "Student Reports" (home) page.
class Course {
  const Course({
    required this.code,
    required this.name,
    this.block,
    this.room,
    this.startDate,
    this.endDate,
    this.currentMark,
    this.currentMarkText,
    this.midtermMark,
    this.finalMark,
    this.subjectId,
    this.reportUrl,
  });

  /// e.g. `MHF4U1-3` (includes TA's section suffix).
  final String code;

  /// e.g. `Advanced Functions`. Can be empty (lunch, spares...).
  final String name;

  /// e.g. `P2`.
  final String? block;

  /// e.g. `353`.
  final String? room;

  final DateTime? startDate;
  final DateTime? endDate;

  /// Current mark in percent, when TA reports a number.
  final double? currentMark;

  /// The mark exactly as TA printed it (e.g. `84.1%` or `Level 4-`).
  final String? currentMarkText;

  final double? midtermMark;
  final double? finalMark;

  /// TA's id for this class, used to fetch the report.
  final String? subjectId;

  /// Absolute URL of the detailed report, when TA links one.
  final String? reportUrl;

  /// TA hides the mark ("Please see teacher...") when there is no report link.
  bool get hasReport => reportUrl != null;

  /// Course code without TA's `-N` section suffix: `MHF4U1-3` → `MHF4U1`.
  String get baseCode {
    final i = code.lastIndexOf('-');
    return i > 0 ? code.substring(0, i) : code;
  }

  /// Lunch, spares (e.g. `SHAL1`) and other timetable fillers that are not
  /// real courses.
  ///
  /// Real Ontario course codes are three letters, a grade digit (1-4, or O
  /// for open/ESL) and a pathway letter: `MHF4U`, `CLN4U`, `ESLAO`. Anything
  /// else with no mark attached is a timetable filler.
  bool get isPlaceholder {
    if (hasReport || currentMark != null || midtermMark != null || finalMark != null) {
      return false;
    }
    final c = baseCode.toUpperCase();
    const fillers = ['LUNCH', 'NOCOURSE', 'SPARE', 'STUDY', 'SHAL'];
    if (fillers.any(c.startsWith)) return true;
    final realCourse = RegExp(r'^[A-Z]{3}[1-4O][A-Z]').hasMatch(c) ||
        RegExp(r'^(ESL|ELD)[A-E]O').hasMatch(c);
    return !realCourse;
  }

  /// A stable key for caching and history: subject id when known, else code.
  String get key => subjectId ?? code;

  String get displayName => name.isNotEmpty ? name : baseCode;

  Map<String, Object?> toJson() => {
        'code': code,
        'name': name,
        'block': block,
        'room': room,
        'startDate': startDate?.toIso8601String(),
        'endDate': endDate?.toIso8601String(),
        'currentMark': currentMark,
        'currentMarkText': currentMarkText,
        'midtermMark': midtermMark,
        'finalMark': finalMark,
        'subjectId': subjectId,
        'reportUrl': reportUrl,
      };

  factory Course.fromJson(Map<String, Object?> j) => Course(
        code: j['code'] as String,
        name: j['name'] as String,
        block: j['block'] as String?,
        room: j['room'] as String?,
        startDate: _toDate(j['startDate']),
        endDate: _toDate(j['endDate']),
        currentMark: _toDouble(j['currentMark']),
        currentMarkText: j['currentMarkText'] as String?,
        midtermMark: _toDouble(j['midtermMark']),
        finalMark: _toDouble(j['finalMark']),
        subjectId: j['subjectId'] as String?,
        reportUrl: j['reportUrl'] as String?,
      );
}

/// Everything parsed from the "Student Reports" page.
class StudentHome {
  const StudentHome({
    required this.courses,
    this.studentNumber,
    this.studentId,
    this.schoolId,
    this.schoolName,
    this.dayCycle,
  });

  final List<Course> courses;

  /// The student number shown in the page heading.
  final String? studentNumber;

  /// TA's internal student id (from links).
  final String? studentId;
  final String? schoolId;
  final String? schoolName;

  /// Today's entry from the school calendar box, e.g. `Day 1`.
  final String? dayCycle;

  Map<String, Object?> toJson() => {
        'courses': [for (final c in courses) c.toJson()],
        'studentNumber': studentNumber,
        'studentId': studentId,
        'schoolId': schoolId,
        'schoolName': schoolName,
        'dayCycle': dayCycle,
      };

  factory StudentHome.fromJson(Map<String, Object?> j) => StudentHome(
        courses: [
          for (final c in j['courses'] as List)
            Course.fromJson((c as Map).cast<String, Object?>()),
        ],
        studentNumber: j['studentNumber'] as String?,
        studentId: j['studentId'] as String?,
        schoolId: j['schoolId'] as String?,
        schoolName: j['schoolName'] as String?,
        dayCycle: j['dayCycle'] as String?,
      );
}

/// A marking category of a course (Knowledge, Thinking, ... or custom ones
/// such as "Attendance and Participation").
class Category {
  const Category({
    required this.key,
    required this.name,
    this.color,
    this.weight,
    this.reportedAverage,
  });

  /// Short key TA uses, e.g. `K`, `T`, `C`, `A`, `O`, `F`, `P`.
  final String key;

  /// Full name, e.g. `Knowledge/Understanding`.
  final String name;

  /// TA's colour for the category as 0xRRGGBB.
  final int? color;

  /// Weight of this category in the course mark (fraction, sums to ~1).
  final double? weight;

  /// Category average as printed by TA, in percent.
  final double? reportedAverage;

  Category copyWith({double? weight, double? reportedAverage, String? key}) =>
      Category(
        key: key ?? this.key,
        name: name,
        color: color,
        weight: weight ?? this.weight,
        reportedAverage: reportedAverage ?? this.reportedAverage,
      );

  Map<String, Object?> toJson() => {
        'key': key,
        'name': name,
        'color': color,
        'weight': weight,
        'reportedAverage': reportedAverage,
      };

  factory Category.fromJson(Map<String, Object?> j) => Category(
        key: j['key'] as String,
        name: j['name'] as String,
        color: j['color'] as int?,
        weight: _toDouble(j['weight']),
        reportedAverage: _toDouble(j['reportedAverage']),
      );
}

enum MarkStatus {
  /// Marked and used in the calculation.
  counted,

  /// Pink cell: not handed in, or not marked yet. Not counted.
  pending,

  /// Grey cell: teacher entered "No Mark". Not counted.
  noMark,
}

/// One assessment's mark in one category.
class CategoryMark {
  const CategoryMark({
    required this.categoryKey,
    required this.status,
    this.score,
    this.outOf,
    this.weight = 0,
    this.levelText,
  });

  final String categoryKey;
  final MarkStatus status;

  /// Points earned (e.g. 9.5). Null when not marked.
  final double? score;

  /// Points possible (e.g. 11).
  final double? outOf;

  /// Weight of this mark inside its category. 0 for "no weight".
  final double weight;

  /// When a teacher reports levels, the raw level text (e.g. `4-`).
  final String? levelText;

  double? get fraction =>
      (score != null && outOf != null && outOf! > 0) ? score! / outOf! : null;

  double? get percent => fraction == null ? null : fraction! * 100;

  bool get countsTowardMark =>
      status == MarkStatus.counted && fraction != null && weight > 0;

  Map<String, Object?> toJson() => {
        'categoryKey': categoryKey,
        'status': status.name,
        'score': score,
        'outOf': outOf,
        'weight': weight,
        'levelText': levelText,
      };

  factory CategoryMark.fromJson(Map<String, Object?> j) => CategoryMark(
        categoryKey: j['categoryKey'] as String,
        status: MarkStatus.values.byName(j['status'] as String),
        score: _toDouble(j['score']),
        outOf: _toDouble(j['outOf']),
        weight: _toDouble(j['weight']) ?? 0,
        levelText: j['levelText'] as String?,
      );
}

class Assessment {
  const Assessment({
    required this.name,
    required this.marks,
    this.feedback,
  });

  final String name;

  /// Only the categories this assessment was evaluated in.
  final List<CategoryMark> marks;

  final String? feedback;

  CategoryMark? markFor(String key) {
    for (final m in marks) {
      if (m.categoryKey == key) return m;
    }
    return null;
  }

  bool get isPending =>
      marks.isNotEmpty && marks.every((m) => m.status != MarkStatus.counted);

  Map<String, Object?> toJson() => {
        'name': name,
        'marks': [for (final m in marks) m.toJson()],
        'feedback': feedback,
      };

  factory Assessment.fromJson(Map<String, Object?> j) => Assessment(
        name: j['name'] as String,
        marks: [
          for (final m in j['marks'] as List)
            CategoryMark.fromJson((m as Map).cast<String, Object?>()),
        ],
        feedback: j['feedback'] as String?,
      );
}

/// "By Overall Expectation" row of an OE-style report.
class Expectation {
  const Expectation({
    required this.code,
    required this.description,
    this.percent,
    this.totalWeight,
    this.strand,
  });

  final String code;
  final String description;
  final double? percent;
  final double? totalWeight;
  final String? strand;

  Map<String, Object?> toJson() => {
        'code': code,
        'description': description,
        'percent': percent,
        'totalWeight': totalWeight,
        'strand': strand,
      };

  factory Expectation.fromJson(Map<String, Object?> j) => Expectation(
        code: j['code'] as String,
        description: j['description'] as String,
        percent: _toDouble(j['percent']),
        totalWeight: _toDouble(j['totalWeight']),
        strand: j['strand'] as String?,
      );
}

/// A detailed course report (`viewReport.php` / `viewReportOE.php`).
class CourseReport {
  const CourseReport({
    required this.categories,
    required this.assessments,
    this.courseCode,
    this.reportedMark,
    this.reportedMarkText,
    this.generatedAt,
    this.isOverallExpectations = false,
    this.expectations = const [],
  });

  final String? courseCode;
  final List<Category> categories;
  final List<Assessment> assessments;

  /// Course mark as TA printed it, in percent.
  final double? reportedMark;

  /// Course mark text exactly as printed (may be a level).
  final String? reportedMarkText;

  final DateTime? generatedAt;

  final bool isOverallExpectations;
  final List<Expectation> expectations;

  Category? category(String key) {
    for (final c in categories) {
      if (c.key == key) return c;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'courseCode': courseCode,
        'categories': [for (final c in categories) c.toJson()],
        'assessments': [for (final a in assessments) a.toJson()],
        'reportedMark': reportedMark,
        'reportedMarkText': reportedMarkText,
        'generatedAt': generatedAt?.toIso8601String(),
        'isOverallExpectations': isOverallExpectations,
        'expectations': [for (final e in expectations) e.toJson()],
      };

  factory CourseReport.fromJson(Map<String, Object?> j) => CourseReport(
        courseCode: j['courseCode'] as String?,
        categories: [
          for (final c in j['categories'] as List)
            Category.fromJson((c as Map).cast<String, Object?>()),
        ],
        assessments: [
          for (final a in j['assessments'] as List)
            Assessment.fromJson((a as Map).cast<String, Object?>()),
        ],
        reportedMark: _toDouble(j['reportedMark']),
        reportedMarkText: j['reportedMarkText'] as String?,
        generatedAt: _toDate(j['generatedAt']),
        isOverallExpectations: j['isOverallExpectations'] as bool? ?? false,
        expectations: [
          for (final e in (j['expectations'] as List?) ?? const [])
            Expectation.fromJson((e as Map).cast<String, Object?>()),
        ],
      );
}

/// Everything we know at one point in time. This is what gets cached.
class GradesSnapshot {
  const GradesSnapshot({
    required this.fetchedAt,
    required this.home,
    required this.reports,
  });

  final DateTime fetchedAt;
  final StudentHome home;

  /// Keyed by [Course.key].
  final Map<String, CourseReport> reports;

  Map<String, Object?> toJson() => {
        'fetchedAt': fetchedAt.toIso8601String(),
        'home': home.toJson(),
        'reports': {
          for (final e in reports.entries) e.key: e.value.toJson(),
        },
      };

  factory GradesSnapshot.fromJson(Map<String, Object?> j) => GradesSnapshot(
        fetchedAt: DateTime.parse(j['fetchedAt'] as String),
        home: StudentHome.fromJson((j['home'] as Map).cast<String, Object?>()),
        reports: {
          for (final e in (j['reports'] as Map).entries)
            e.key as String: CourseReport.fromJson(
              (e.value as Map).cast<String, Object?>(),
            ),
        },
      );
}
