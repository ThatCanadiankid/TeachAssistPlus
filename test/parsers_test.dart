import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/ta/grade_math.dart';
import 'package:teach_assist_plus/ta/models.dart';
import 'package:teach_assist_plus/ta/parsers.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

void main() {
  group('page detection', () {
    test('login page is recognised, not as invalid', () {
      final html = fixture('login_page.html');
      expect(isLoginPage(html), isTrue);
      expect(isInvalidLogin(html), isFalse);
      expect(isStudentReportsPage(html), isFalse);
    });

    test('invalid login is recognised from HTML and from URL', () {
      final html = fixture('login_invalid.html');
      expect(isLoginPage(html), isTrue);
      expect(isInvalidLogin(html), isTrue);
      expect(
        isInvalidLogin('', url: Uri.parse('https://ta.yrdsb.ca/live/index.php?error_message=3')),
        isTrue,
      );
    });

    test('student reports page is not a login page', () {
      final html = fixture('student_reports.html');
      expect(isLoginPage(html), isFalse);
      expect(isStudentReportsPage(html), isTrue);
    });
  });

  group('parseStudentHome', () {
    final pageUrl = Uri.parse('https://ta.yrdsb.ca/live/students/listReports.php?student_id=100001');
    late StudentHome home;
    setUpAll(() => home = parseStudentHome(fixture('student_reports.html'), pageUrl: pageUrl));

    test('student and school info', () {
      expect(home.studentNumber, '123456789');
      expect(home.studentId, '100001');
      expect(home.schoolId, '1');
      expect(home.schoolName, 'Example Secondary School');
      expect(home.dayCycle, 'Day 1');
    });

    test('all course rows are read', () {
      expect(home.courses.map((c) => c.code), [
        'SHAL1-36', 'MHF4U1-3', 'LUNCH-1', 'ENG4U1-2', 'HSB4U1-1',
        'CHY4U1-1', 'HZT4U1-1', 'LUNCH-3', 'NOCOURSE-9', 'CLN4U1-1',
      ]);
    });

    test('course with a mark', () {
      final c = home.courses[1];
      expect(c.code, 'MHF4U1-3');
      expect(c.baseCode, 'MHF4U1');
      expect(c.name, 'Advanced Functions');
      expect(c.block, 'P2');
      expect(c.room, '353');
      expect(c.startDate, DateTime(2026, 9, 8));
      expect(c.endDate, DateTime(2027, 2, 2));
      expect(c.currentMark, 84.1);
      expect(c.currentMarkText, '84.1%');
      expect(c.midtermMark, 81);
      expect(c.finalMark, isNull);
      expect(c.subjectId, '700001');
      expect(c.reportUrl,
          'https://ta.yrdsb.ca/live/students/viewReport.php?subject_id=700001&student_id=100001');
      expect(c.hasReport, isTrue);
    });

    test('100% course', () {
      final c = home.courses[4];
      expect(c.name, 'Challenge and Change');
      expect(c.currentMark, 100.0);
      expect(c.midtermMark, 100);
    });

    test('hidden mark and empty names', () {
      final shal = home.courses[0];
      expect(shal.name, '');
      expect(shal.displayName, 'SHAL1');
      expect(shal.room, 'CAF');
      expect(shal.hasReport, isFalse);
      expect(shal.currentMark, isNull);
      expect(shal.isPlaceholder, isTrue); // spare period
      expect(home.courses[2].isPlaceholder, isTrue); // LUNCH
      expect(home.courses[9].isPlaceholder, isFalse); // CLN4U1: real course, no name yet
      expect(home.courses[8].isPlaceholder, isTrue); // NOCOURSE
      expect(home.courses[5].isPlaceholder, isFalse);
      expect(home.courses[5].startDate, DateTime(2027, 2, 3));
    });

    test('JSON round trip', () {
      final again = StudentHome.fromJson(home.toJson());
      expect(again.toJson(), home.toJson());
    });
  });

  group('parseCourseReport (MHF4U)', () {
    late CourseReport r;
    setUpAll(() => r = parseCourseReport(fixture('report_mhf4u.html')));

    test('header', () {
      expect(r.courseCode, 'MHF4U1-3');
      expect(r.reportedMark, 84.1);
      expect(r.generatedAt, DateTime(2026, 12, 1, 10, 15));
      expect(r.isOverallExpectations, isFalse);
    });

    test('categories come from the table header, with keys and weights', () {
      expect(r.categories.map((c) => c.key), ['K', 'T', 'C', 'A', 'F', 'P']);
      expect(r.categories.map((c) => c.name), [
        'Knowledge/Understanding', 'Thinking', 'Communication', 'Application',
        'Final Culminating', 'Attendance and Participation',
      ]);
      expect(r.categories.map((c) => c.weight), [0.2, 0.15, 0.1, 0.2, 0.25, 0.1]);
      expect(r.category('K')!.color, 0xffffaa);
      expect(r.category('K')!.reportedAverage, 89.6);
      expect(r.category('T')!.reportedAverage, 75);
      expect(r.category('F')!.reportedAverage, isNull);
    });

    test('assessments and marks', () {
      expect(r.assessments, hasLength(11));
      final first = r.assessments.first;
      expect(first.name, 'U1 Quiz - Polynomial Functions');
      expect(first.marks.map((m) => m.categoryKey), ['K', 'T', 'A']);
      final k = first.markFor('K')!;
      expect(k.score, 9.5);
      expect(k.outOf, 11);
      expect(k.weight, 11);
      expect(k.status, MarkStatus.counted);
      expect(first.feedback, isNull);

      final radian = r.assessments.firstWhere((a) => a.name == 'Radian Craft');
      expect(radian.marks.map((m) => m.categoryKey), ['C', 'A']);
    });

    test('not-handed-in mark is pending and does not count', () {
      final bonus = r.assessments.last;
      expect(bonus.name, 'Bonus Identity');
      final t = bonus.markFor('T')!;
      expect(t.status, MarkStatus.pending);
      expect(t.score, isNull);
      expect(t.outOf, 4);
      expect(t.countsTowardMark, isFalse);
      expect(bonus.isPending, isTrue);
    });

    test('our maths reproduces TA exactly', () {
      expect(categoryAverage(r.assessments, 'K')!, closeTo(89.615, 0.001));
      expect(categoryAverage(r.assessments, 'T')!, closeTo(75.0, 0.001));
      expect(categoryAverage(r.assessments, 'C')!, closeTo(89.773, 0.001));
      expect(categoryAverage(r.assessments, 'A')!, closeTo(82.589, 0.001));
      expect(categoryAverage(r.assessments, 'F'), isNull);
      expect(courseMark(r.categories, r.assessments)!.toStringAsFixed(1), '84.1');
    });

    test('JSON round trip', () {
      final again = CourseReport.fromJson(r.toJson());
      expect(again.toJson(), r.toJson());
    });
  });

  group('synthetic variants', () {
    test('feedback, no-mark and levels are handled', () {
      final r = parseCourseReport(fixture('report_synthetic_feedback.html'));
      final a = r.assessments.first;
      expect(a.feedback, 'Great work on the proofs.\nWatch your units.');
      expect(a.markFor('K')!.status, MarkStatus.noMark);
      expect(a.markFor('K')!.countsTowardMark, isFalse);
      final lvl = r.assessments[1].markFor('T')!;
      expect(lvl.levelText, '4-');
      expect(lvl.outOf, 4);
      expect(r.assessments[1].markFor('A')!.weight, 0); // "no weight"
      expect(r.reportedMarkText, 'Level 4-');
    });

    test('OE report (best effort)', () {
      final r = parseCourseReport(
        fixture('report_synthetic_oe.html'),
        pageUrl: Uri.parse('https://ta.yrdsb.ca/live/students/viewReportOE.php?subject_id=1'),
      );
      expect(r.isOverallExpectations, isTrue);
      expect(r.expectations.map((e) => e.code), ['B1', 'B2', 'C1']);
      expect(r.expectations.first.percent, 81.5);
      expect(r.expectations.first.totalWeight, 3);
      expect(r.expectations.first.strand, 'Listening');
      expect(r.assessments.map((a) => a.name), ['Dialogue', 'Reading Quiz']);
      expect(r.assessments.first.marks, hasLength(2));
      expect(r.assessments.last.feedback, 'Bien fait!');
    });
  });

  group('levels', () {
    test('conversion', () {
      expect(levelForPercent(84.1), '4-');
      expect(levelForPercent(95), '4+');
      expect(levelForPercent(79.9), '3+');
      expect(levelForPercent(42), 'R');
      expect(parseLevel('Level 4-')!.label, '4-');
      expect(parseLevel('3+')!.label, '3+');
      expect(looksLikeLevel('Level 3'), isTrue);
      expect(looksLikeLevel('84.1%'), isFalse);
    });
  });
}
