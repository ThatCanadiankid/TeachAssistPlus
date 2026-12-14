import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

/// A fake TeachAssist that behaves like the real one, built from fixtures.
class FakeTaServer {
  FakeTaServer({this.username = '123456789', this.password = 'secret'});

  String username;
  String password;

  /// The currently valid session token (null = everyone is logged out).
  String? validToken;
  int loginCount = 0;
  int requestCount = 0;
  final List<String> requestedPaths = [];
  final List<Map<String, String>> loginBodies = [];

  /// When true, requests hang (to simulate TA's slow expired sessions).
  bool hang = false;

  /// Replaces the Student Reports page (e.g. with a changed mark).
  String? homeHtml;

  /// Replaces a course report, by subject id.
  final Map<String, String> reportHtml = {};

  void expireSession() => validToken = null;

  late final MockClient client = MockClient(_handle);

  Future<http.Response> _handle(http.Request req) async {
    requestCount++;
    requestedPaths.add(req.url.path);
    if (hang) await Future<void>.delayed(const Duration(seconds: 5));

    final cookies = _parseCookies(req.headers['Cookie']);
    final loggedIn = validToken != null && cookies['session_token'] == validToken;
    final path = req.url.path;

    if (path == '/live/index.php' && req.method == 'POST') {
      loginCount++;
      final body = req.bodyFields;
      loginBodies.add(body);
      if (body['username'] == username && body['password'] == password) {
        validToken = 'tok$loginCount';
        return http.Response('', 302, headers: {
          'location': '/live/students/listReports.php?student_id=100001',
          // Two cookies, comma-joined like package:http does for real.
          'set-cookie': 'session_token=$validToken; path=/, '
              'student_id=100001; expires=Thu, 01-Jan-2099 00:00:00 GMT; path=/',
        });
      }
      return http.Response('', 302, headers: {
        'location': 'https://ta.yrdsb.ca/live/index.php?error_message=3',
      });
    }

    if (path == '/live/index.php') {
      final invalid = req.url.queryParameters['error_message'] == '3';
      return _html(fixture(invalid ? 'login_invalid.html' : 'login_page.html'));
    }

    if (path == '/live/students/listReports.php') {
      if (!loggedIn) return _html(fixture('login_page.html'));
      return _html(homeHtml ?? fixture('student_reports.html'));
    }

    if (path == '/live/students/viewReport.php') {
      if (!loggedIn) return _html(fixture('login_page.html'));
      final id = req.url.queryParameters['subject_id'];
      if (reportHtml[id] case final html?) return _html(html);
      if (id == '700001') return _html(fixture('report_mhf4u.html'));
      return _html(fixture('report_synthetic_feedback.html'));
    }

    if (path == '/live/students/logout.php') {
      validToken = null;
      return http.Response('', 302, headers: {'location': '/live/index.php'});
    }

    return http.Response('not found', 404);
  }

  static http.Response _html(String body) => http.Response(body, 200,
      headers: {'content-type': 'text/html; charset=UTF-8'});

  static Map<String, String> _parseCookies(String? header) {
    if (header == null) return {};
    return {
      for (final part in header.split(';'))
        if (part.contains('='))
          part.split('=').first.trim(): part.substring(part.indexOf('=') + 1).trim(),
    };
  }
}
