/// Minimal HTTP layer for TeachAssist: cookies, manual redirects, timeouts.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException, HandshakeException, HttpException;

import 'package:http/http.dart' as http;

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

sealed class TaException implements Exception {
  const TaException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// TeachAssist said "Invalid Login".
class TaInvalidCredentials extends TaException {
  const TaInvalidCredentials()
      : super('TeachAssist rejected that student number or password.');
}

/// The session ended and we have no saved password to log back in with.
class TaSessionExpired extends TaException {
  const TaSessionExpired()
      : super('Your TeachAssist session ended. Please log in again.');
}

/// Couldn't talk to TeachAssist at all (offline, timeout, blocked network).
class TaNetworkException extends TaException {
  const TaNetworkException(super.message, {this.isTimeout = false, this.cause});
  final bool isTimeout;
  final Object? cause;
}

/// TeachAssist answered with something we didn't expect.
class TaUnexpectedResponse extends TaException {
  const TaUnexpectedResponse(super.message);
}

// ---------------------------------------------------------------------------
// Cookies
// ---------------------------------------------------------------------------

/// Tiny cookie jar. TA only uses a couple of host cookies
/// (`session_token`, `student_id`), so paths/domains aren't tracked.
class CookieStore {
  CookieStore([Map<String, String>? initial]) : _values = {...?initial};

  final Map<String, String> _values;

  Map<String, String> get values => Map.unmodifiable(_values);
  bool get isEmpty => _values.isEmpty;

  /// Value for the `Cookie:` request header, or null when there are none.
  String? get header => _values.isEmpty
      ? null
      : _values.entries.map((e) => '${e.key}=${e.value}').join('; ');

  void clear() => _values.clear();

  /// Absorbs a (possibly comma-joined) `Set-Cookie` header value.
  void absorb(String? setCookieHeader) {
    if (setCookieHeader == null || setCookieHeader.isEmpty) return;
    // package:http joins repeated headers with ","; cookie `expires=` dates
    // also contain commas, so only split where a new `name=` begins.
    final parts = setCookieHeader.split(RegExp(r',(?=\s*[^;,\s]+=)'));
    for (final raw in parts) {
      final segments = raw.split(';');
      final pair = segments.first.trim();
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      final value = pair.substring(eq + 1).trim();
      final attrs = segments.skip(1).map((s) => s.trim().toLowerCase());
      final expired = value.isEmpty ||
          value == 'deleted' ||
          attrs.any((a) => a == 'max-age=0' || a.startsWith('max-age=-')) ||
          attrs.any((a) => a.startsWith('expires=') && a.contains('1970'));
      if (expired) {
        _values.remove(name);
      } else {
        _values[name] = value;
      }
    }
  }

  Map<String, String> toJson() => Map.of(_values);
}

// ---------------------------------------------------------------------------
// Client
// ---------------------------------------------------------------------------

class TaResponse {
  const TaResponse({required this.url, required this.statusCode, required this.body});

  /// Final URL after following redirects.
  final Uri url;
  final int statusCode;
  final String body;
}

class TaClient {
  TaClient({
    http.Client? httpClient,
    CookieStore? cookies,
    this.timeout = const Duration(seconds: 20),
  })  : _http = httpClient ?? http.Client(),
        cookies = cookies ?? CookieStore();

  final http.Client _http;
  final CookieStore cookies;
  final Duration timeout;

  static const _maxRedirects = 10;
  static const userAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/124.0 Mobile Safari/537.36 TeachAssistPlus/1.0';

  Future<TaResponse> get(Uri url) => _send('GET', url);

  Future<TaResponse> postForm(Uri url, Map<String, String> fields) =>
      _send('POST', url, fields: fields);

  Future<TaResponse> _send(String method, Uri url, {Map<String, String>? fields}) async {
    var current = url;
    var currentMethod = method;
    Map<String, String>? body = fields;

    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final req = http.Request(currentMethod, current)
        ..followRedirects = false
        ..headers['User-Agent'] = userAgent
        ..headers['Accept'] = 'text/html,application/xhtml+xml';
      final cookie = cookies.header;
      if (cookie != null) req.headers['Cookie'] = cookie;
      if (body != null) req.bodyFields = body; // sets form content type

      final http.Response res;
      try {
        final streamed = await _http.send(req).timeout(timeout);
        res = await http.Response.fromStream(streamed).timeout(timeout);
      } on TimeoutException catch (e) {
        throw TaNetworkException(
          'TeachAssist took too long to answer.',
          isTimeout: true,
          cause: e,
        );
      } on SocketException catch (e) {
        throw TaNetworkException(_offlineMessage, cause: e);
      } on HandshakeException catch (e) {
        throw TaNetworkException(_blockedMessage, cause: e);
      } on HttpException catch (e) {
        throw TaNetworkException(_blockedMessage, cause: e);
      } on http.ClientException catch (e) {
        throw TaNetworkException(_offlineMessage, cause: e);
      }

      cookies.absorb(res.headers['set-cookie']);

      if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
        final location = res.headers['location'];
        if (location == null) {
          throw const TaUnexpectedResponse('TeachAssist sent a redirect without a target.');
        }
        current = current.resolve(location);
        // 301/302/303 after a POST become a GET (what browsers do).
        if (res.statusCode != 307 && res.statusCode != 308) {
          currentMethod = 'GET';
          body = null;
        }
        continue;
      }

      if (res.statusCode >= 500) {
        throw TaUnexpectedResponse('TeachAssist is having trouble (error ${res.statusCode}).');
      }
      if (res.statusCode >= 400) {
        throw TaUnexpectedResponse('TeachAssist refused the request (error ${res.statusCode}).');
      }

      return TaResponse(
        url: current,
        statusCode: res.statusCode,
        body: utf8.decode(res.bodyBytes, allowMalformed: true),
      );
    }
    throw const TaUnexpectedResponse('TeachAssist redirected too many times.');
  }

  void close() => _http.close();

  static const _offlineMessage =
      "Couldn't reach TeachAssist. Check your internet connection.";
  static const _blockedMessage =
      "Couldn't connect to TeachAssist. If you're using a VPN, try turning it off.";
}
