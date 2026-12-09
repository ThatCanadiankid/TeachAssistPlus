/// Where the student number and (optionally) the password live.
///
/// Uses flutter_secure_storage: values are encrypted with a key held in the
/// Android Keystore, so they can't be read off the device's storage.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ta/session.dart';

class CredentialStore {
  CredentialStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _kUser = 'ta_username';
  static const _kPass = 'ta_password';
  static const _kCookies = 'ta_cookies';
  static const _kStudentId = 'ta_student_id';
  static const _kAiKey = 'ai_api_key';

  Future<String?> username() => _storage.read(key: _kUser);

  /// Saved credentials, or null if the user didn't choose "Remember me".
  Future<Credentials?> load() async {
    final user = await _storage.read(key: _kUser);
    final pass = await _storage.read(key: _kPass);
    if (user == null || pass == null) return null;
    return Credentials(user, pass);
  }

  Future<bool> hasPassword() async => (await _storage.read(key: _kPass)) != null;

  /// Always remembers the student number (for prefilling the login form);
  /// remembers the password only when [rememberPassword] is true.
  Future<void> save(String username, String password, {required bool rememberPassword}) async {
    await _storage.write(key: _kUser, value: username);
    if (rememberPassword) {
      await _storage.write(key: _kPass, value: password);
    } else {
      await _storage.delete(key: _kPass);
    }
  }

  Future<void> forgetPassword() => _storage.delete(key: _kPass);

  /// The TA session cookie, so reopening the app doesn't require a new login
  /// while TeachAssist still considers the session valid.
  Future<void> saveSession(Map<String, String> cookies, String? studentId) async {
    await _storage.write(
      key: _kCookies,
      value: cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
    );
    if (studentId != null) await _storage.write(key: _kStudentId, value: studentId);
  }

  Future<(Map<String, String>, String?)> loadSession() async {
    final raw = await _storage.read(key: _kCookies) ?? '';
    final cookies = <String, String>{
      for (final part in raw.split(';'))
        if (part.contains('='))
          part.split('=').first.trim(): part.substring(part.indexOf('=') + 1).trim(),
    };
    return (cookies, await _storage.read(key: _kStudentId));
  }

  /// The AI provider API key (bring-your-own-key mode), encrypted like the
  /// TeachAssist password.
  Future<String?> aiKey() => _storage.read(key: _kAiKey);
  Future<void> saveAiKey(String key) => _storage.write(key: _kAiKey, value: key.trim());
  Future<void> deleteAiKey() => _storage.delete(key: _kAiKey);

  /// Signing out: forget everything.
  Future<void> clearAll() async {
    for (final k in [_kUser, _kPass, _kCookies, _kStudentId, _kAiKey]) {
      await _storage.delete(key: k);
    }
  }
}
