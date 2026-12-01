import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/ta/grade_math.dart';
import 'package:teach_assist_plus/ta/models.dart';
import 'package:teach_assist_plus/ta/parsers.dart';

void main() {
  // Real (redacted) report: K 20%, T 15%, C 10%, A 20%,
  // Final Culminating 25% (not marked), Attendance and Participation 10% (not marked).
  final report = parseCourseReport(File('test/fixtures/report_mhf4u.html').readAsStringSync());
  final cats = categoryOutlook(report);

  test('categories are classified', () {
    expect(cats.map((c) => c.key), ['K', 'T', 'C', 'A', 'F', 'P']);
    expect(cats.firstWhere((c) => c.key == 'F').isFinalCandidate, isTrue);
    expect(cats.firstWhere((c) => c.key == 'P').isParticipation, isTrue);
    expect(cats.firstWhere((c) => c.key == 'P').isFinalCandidate, isFalse);
    expect(defaultFinalKeys(cats), {'F'});
  });

  test('needed final mark accounts for participation', () {
    // Term so far: 0.2·89.615 + 0.15·75 + 0.1·89.773 + 0.2·82.589 = 54.668
    // With participation at 100%: + 0.1·100 = 64.668. Final is 25%.
    // 85 = 64.668 + 0.25·f  →  f = 81.33
    final f = neededOnFinal(cats, finalKeys: {'F'}, target: 85, expected: {'P': 100})!;
    expect(f, closeTo(81.33, 0.01));

    // Lower participation means a higher final is needed.
    final f80 = neededOnFinal(cats, finalKeys: {'F'}, target: 85, expected: {'P': 80})!;
    expect(f80, closeTo(81.33 + 0.1 * 20 / 0.25, 0.01)); // +8 points
  });

  test('without a participation estimate it is left out, like TeachAssist', () {
    // Weights renormalise over K,T,C,A,F (0.9 total).
    final f = neededOnFinal(cats, finalKeys: {'F'}, target: 85)!;
    expect(f, closeTo((85 * 0.9 - 54.668) / 0.25, 0.01));
  });

  test('projection matches the current mark when the final isn\'t counted', () {
    expect(projectedCourseMark(cats, finalKeys: const {}, finalMark: 0)!.toStringAsFixed(1), '84.1');
    expect(projectedCourseMark(cats, finalKeys: {'F'}, finalMark: 100, expected: {'P': 100})!,
        closeTo(64.668 + 25, 0.01));
  });

  test('out of reach and already guaranteed', () {
    expect(neededOnFinal(cats, finalKeys: {'F'}, target: 99, expected: {'P': 100})!, greaterThan(100));
    expect(neededOnFinal(cats, finalKeys: {'F'}, target: 60, expected: {'P': 100})!, lessThan(0));
    expect(neededOnFinal(cats, finalKeys: const {}, target: 85), isNull);
  });

  group('placeholder rows', () {
    Course c(String code, {String name = '', double? mark}) =>
        Course(code: code, name: name, currentMark: mark);

    test('spares, lunch and fillers are hidden', () {
      for (final code in ['SHAL1-36', 'LUNCH-1', 'NOCOURSE-9', 'SPARE-2', 'STUDY1-1', 'XYZ-1']) {
        expect(c(code).isPlaceholder, isTrue, reason: code);
      }
    });

    test('real courses are kept, even with no name or mark', () {
      for (final code in ['CLN4U1-1', 'MHF4U1-3', 'ESLAO1-1', 'COP3X1-1', 'MAT1L1-1']) {
        expect(c(code).isPlaceholder, isFalse, reason: code);
      }
      expect(c('SHAL1-36', mark: 80).isPlaceholder, isFalse); // has a mark: show it
    });
  });
}
