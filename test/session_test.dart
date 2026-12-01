import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/ta/session.dart';
import 'package:teach_assist_plus/ta/ta_client.dart';

import 'fake_ta_server.dart';

void main() {
  late FakeTaServer server;
  late TaClient client;

  setUp(() {
    server = FakeTaServer();
    client = TaClient(httpClient: server.client, timeout: const Duration(seconds: 1));
  });

  TaSession session({Credentials? saved}) => TaSession(
        client: client,
        loadCredentials: () async => saved,
      );

  test('login POSTs the form, follows redirects and keeps cookies', () async {
    final s = session();
    final res = await s.login('123456789', 'secret');
    expect(res.url.path, '/live/students/listReports.php');
    expect(s.studentId, '100001');
    expect(client.cookies.values, {'session_token': 'tok1', 'student_id': '100001'});
    expect(server.loginBodies.single,
        {'username': '123456789', 'password': 'secret', 'submit': 'Login'});
    // Password never ends up in a URL.
    expect(server.requestedPaths.every((p) => !p.contains('secret')), isTrue);
  });

  test('wrong password throws TaInvalidCredentials', () async {
    await expectLater(session().login('123456789', 'nope'),
        throwsA(isA<TaInvalidCredentials>()));
  });

  test('expired session: silent re-login with saved credentials', () async {
    final s = session(saved: const Credentials('123456789', 'secret'));
    await s.login('123456789', 'secret');
    server.expireSession();

    final res = await s.getAuthenticated(s.homeUri!);
    expect(res.body, contains('Student Reports for'));
    expect(server.loginCount, 2);
  });

  test('expired session without saved credentials → TaSessionExpired', () async {
    final s = session();
    await s.login('123456789', 'secret');
    server.expireSession();
    await expectLater(s.getAuthenticated(s.homeUri!), throwsA(isA<TaSessionExpired>()));
    expect(server.loginCount, 1);
  });

  test('changed password: re-login fails once and stops (no retry loop)', () async {
    final s = session(saved: const Credentials('123456789', 'secret'));
    await s.login('123456789', 'secret');
    server
      ..expireSession()
      ..password = 'changed';
    await expectLater(s.getAuthenticated(s.homeUri!), throwsA(isA<TaInvalidCredentials>()));
    expect(server.loginCount, 2);
  });

  test('concurrent expired requests share a single re-login', () async {
    final s = session(saved: const Credentials('123456789', 'secret'));
    await s.login('123456789', 'secret');
    server.expireSession();

    final urls = [
      Uri.parse('https://ta.yrdsb.ca/live/students/viewReport.php?subject_id=700001&student_id=100001'),
      Uri.parse('https://ta.yrdsb.ca/live/students/viewReport.php?subject_id=700002&student_id=100001'),
      Uri.parse('https://ta.yrdsb.ca/live/students/viewReport.php?subject_id=700003&student_id=100001'),
    ];
    final results = await Future.wait(urls.map(s.getAuthenticated));
    expect(results.every((r) => r.body.contains('Assignment')), isTrue);
    expect(server.loginCount, 2); // initial + exactly one re-login
  });

  test('fetchHome logs in first when there is no session yet', () async {
    final s = session(saved: const Credentials('123456789', 'secret'));
    final res = await s.fetchHome();
    expect(res.body, contains('Student Reports for'));
    expect(s.studentId, '100001');
  });

  test('timeouts surface as a network error', () async {
    final s = session();
    server.hang = true;
    await expectLater(s.login('123456789', 'secret'),
        throwsA(isA<TaNetworkException>().having((e) => e.isTimeout, 'isTimeout', true)));
  });

  test('cookie store handles deletion and comma-joined headers', () {
    final jar = CookieStore()
      ..absorb('a=1; path=/, b=2; expires=Thu, 01-Jan-2099 00:00:00 GMT; path=/');
    expect(jar.values, {'a': '1', 'b': '2'});
    jar.absorb('a=deleted; expires=Thu, 01-Jan-1970 00:00:01 GMT');
    expect(jar.values, {'b': '2'});
    jar.absorb('b=3; Max-Age=0');
    expect(jar.isEmpty, isTrue);
  });
}
