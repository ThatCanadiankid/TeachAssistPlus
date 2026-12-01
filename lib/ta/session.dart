/// Logging in to TeachAssist and staying logged in.
library;

import 'dart:async';

import 'parsers.dart';
import 'ta_client.dart';

class Credentials {
  const Credentials(this.username, this.password);
  final String username;
  final String password;
}

/// Supplies saved credentials for silent re-login, or null when the user
/// didn't choose "Remember me".
typedef CredentialsLoader = Future<Credentials?> Function();

class TaSession {
  TaSession({
    required this.client,
    Uri? baseUri,
    this.loadCredentials,
    this.studentId,
    DateTime Function()? clock,
  })  : baseUri = baseUri ?? defaultBaseUri,
        _now = clock ?? DateTime.now;

  static final defaultBaseUri = Uri.parse('https://ta.yrdsb.ca');

  final TaClient client;
  final Uri baseUri;
  final CredentialsLoader? loadCredentials;
  final DateTime Function() _now;

  /// TA's internal student id, learned at login. Lets us build the home URL.
  String? studentId;

  DateTime? lastLoginAt;

  Future<void>? _reloginInFlight;

  Uri get loginUri => baseUri.resolve('/live/index.php');

  Uri? get homeUri => studentId == null
      ? null
      : baseUri.resolve('/live/students/listReports.php?student_id=$studentId');

  /// Logs in and returns the Student Reports page that TA lands on.
  ///
  /// Throws [TaInvalidCredentials] when TA says "Invalid Login".
  Future<TaResponse> login(String username, String password) async {
    client.cookies.clear();
    final res = await client.postForm(loginUri, {
      'username': username.trim(),
      'password': password,
      'submit': 'Login',
    });
    if (isInvalidLogin(res.body, url: res.url)) {
      throw const TaInvalidCredentials();
    }
    if (!isStudentReportsPage(res.body)) {
      throw const TaUnexpectedResponse(
        "Logged in, but TeachAssist didn't show the course list.",
      );
    }
    studentId = res.url.queryParameters['student_id'] ??
        RegExp(r'student_id=(\d+)').firstMatch(res.body)?.group(1) ??
        client.cookies.values['student_id'];
    lastLoginAt = _now();
    return res;
  }

  /// GETs a page that needs a session, logging back in once if TA has
  /// dropped the session (it does so roughly daily).
  Future<TaResponse> getAuthenticated(Uri url) async {
    TaResponse res;
    try {
      res = await client.get(url);
    } on TaNetworkException catch (e) {
      // TA has been seen hanging on requests with an expired session. If our
      // login is old, a fresh login is worth one more try.
      if (!e.isTimeout || !_loginLooksStale || loadCredentials == null) rethrow;
      await relogin();
      return _getOrExpire(url);
    }
    if (!isLoginPage(res.body)) return res;

    await relogin();
    return _getOrExpire(url);
  }

  Future<TaResponse> _getOrExpire(Uri url) async {
    final res = await client.get(url);
    if (isLoginPage(res.body)) throw const TaSessionExpired();
    return res;
  }

  bool get _loginLooksStale {
    final last = lastLoginAt;
    return last == null || _now().difference(last) > const Duration(minutes: 30);
  }

  /// Logs in again with saved credentials. Concurrent callers share one
  /// attempt, so a burst of expired requests causes a single login.
  ///
  /// Throws [TaSessionExpired] when there are no saved credentials and
  /// [TaInvalidCredentials] when the saved password no longer works.
  Future<void> relogin() {
    return _reloginInFlight ??= _doRelogin().whenComplete(() {
      _reloginInFlight = null;
    });
  }

  Future<void> _doRelogin() async {
    final creds = await loadCredentials?.call();
    if (creds == null) throw const TaSessionExpired();
    await login(creds.username, creds.password);
  }

  /// Fetches the Student Reports page, logging in first if needed.
  Future<TaResponse> fetchHome() async {
    final home = homeUri;
    if (home == null) {
      final creds = await loadCredentials?.call();
      if (creds == null) throw const TaSessionExpired();
      return login(creds.username, creds.password);
    }
    return getAuthenticated(home);
  }

  /// Ends the session on TA's side too (best effort).
  Future<void> logout() async {
    try {
      await client.get(baseUri.resolve('/live/students/logout.php'));
    } catch (_) {
      // Ignore: we're forgetting the session locally either way.
    }
    client.cookies.clear();
    studentId = null;
    lastLoginAt = null;
  }
}
