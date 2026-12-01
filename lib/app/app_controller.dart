/// App state: who is signed in, the latest grades, and refresh status.
library;

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../data/credential_store.dart';
import '../data/demo_data.dart';
import '../data/grades_repository.dart';
import '../data/settings_store.dart';
import '../data/snapshot_store.dart';
import '../ta/models.dart';
import '../ta/parsers.dart';
import '../ta/session.dart';
import '../ta/ta_client.dart';

enum AuthState { loading, signedOut, signedIn }

/// Turns background checks on or off (WorkManager). Injected for tests.
typedef BackgroundScheduler = Future<void> Function({required bool enabled});

class AppController extends ChangeNotifier {
  AppController({
    required this.credentials,
    required this.snapshots,
    required this.settingsStore,
    this.httpClient,
    this.scheduleBackground,
  });

  final CredentialStore credentials;
  final SnapshotStore snapshots;
  final SettingsStore settingsStore;
  final http.Client? httpClient;
  final BackgroundScheduler? scheduleBackground;

  AuthState auth = AuthState.loading;
  AppSettings settings = const AppSettings();
  GradesSnapshot? snapshot;
  Map<String, List<MarkPoint>> history = const {};
  bool refreshing = false;

  /// A problem with the last refresh, shown as a banner over cached data.
  String? refreshError;

  /// TA ended the session and we can't log back in silently.
  bool needsLogin = false;
  String? loginMessage;

  String? savedUsername;
  bool passwordRemembered = false;

  TaSession? _session;
  GradesRepository? _repo;

  bool get isDemo => settings.demoMode;

  // -------------------------------------------------------------------------
  // Startup
  // -------------------------------------------------------------------------

  Future<void> init() async {
    settings = await settingsStore.load();
    savedUsername = await credentials.username();
    passwordRemembered = await credentials.hasPassword();

    if (settings.demoMode) {
      snapshot = demoSnapshot();
      auth = AuthState.signedIn;
      notifyListeners();
      return;
    }

    snapshot = await snapshots.load();
    history = await snapshots.history();
    final (cookies, studentId) = await credentials.loadSession();
    _buildSession(cookies: cookies, studentId: studentId);

    final hasSession = cookies.isNotEmpty || passwordRemembered;
    auth = (snapshot != null || hasSession) && savedUsername != null
        ? AuthState.signedIn
        : AuthState.signedOut;
    notifyListeners();

    if (auth == AuthState.signedIn) {
      await _syncBackground();
      // Refresh in the background; cached marks are already on screen.
      refresh();
    }
  }

  void _buildSession({Map<String, String>? cookies, String? studentId}) {
    _session?.client.close();
    final client = TaClient(httpClient: httpClient, cookies: CookieStore(cookies));
    _session = TaSession(
      client: client,
      baseUri: Uri.parse(settings.serverUrl),
      loadCredentials: credentials.load,
      studentId: studentId,
    );
    _repo = GradesRepository(session: _session!, store: snapshots);
  }

  // -------------------------------------------------------------------------
  // Login / logout
  // -------------------------------------------------------------------------

  /// Logs in. Throws a [TaException] with a user-facing message on failure.
  Future<void> login(String username, String password, {required bool remember}) async {
    if (settings.demoMode) await _setSettings(settings.copyWith(demoMode: false));
    _buildSession();
    await _session!.login(username, password);
    await credentials.save(username, password, rememberPassword: remember);
    savedUsername = username.trim();
    passwordRemembered = remember;
    needsLogin = false;
    loginMessage = null;
    await _persistSession();

    // The login response is already the course list; fetch reports too.
    // Keep the password in memory for this app session so a mid-session
    // timeout can still re-login even when "Remember me" is off.
    _session = TaSession(
      client: _session!.client,
      baseUri: _session!.baseUri,
      studentId: _session!.studentId,
      loadCredentials: () async => Credentials(username.trim(), password),
    );
    _repo = GradesRepository(session: _session!, store: snapshots);

    auth = AuthState.signedIn;
    notifyListeners();
    await refresh();
    await _syncBackground();
  }

  Future<void> startDemo() async {
    await _setSettings(settings.copyWith(demoMode: true));
    snapshot = demoSnapshot();
    history = const {};
    auth = AuthState.signedIn;
    notifyListeners();
  }

  Future<void> signOut() async {
    if (!settings.demoMode) {
      await _session?.logout();
    }
    await scheduleBackground?.call(enabled: false);
    await credentials.clearAll();
    await snapshots.clear();
    await _setSettings(settings.copyWith(demoMode: false));
    snapshot = null;
    history = const {};
    savedUsername = null;
    passwordRemembered = false;
    needsLogin = false;
    refreshError = null;
    auth = AuthState.signedOut;
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Refresh
  // -------------------------------------------------------------------------

  Future<void> refresh() async {
    if (settings.demoMode) {
      snapshot = demoSnapshot();
      notifyListeners();
      return;
    }
    if (refreshing || _repo == null) return;
    refreshing = true;
    refreshError = null;
    notifyListeners();
    try {
      final result = await _repo!.refresh();
      snapshot = result.snapshot;
      history = await snapshots.history();
      needsLogin = false;
      if (result.warnings.isNotEmpty) {
        refreshError = "Some courses couldn't be read: ${result.warnings.first}";
      }
      await _persistSession();
    } on TaSessionExpired {
      needsLogin = true;
      loginMessage = 'Your TeachAssist session ended. Log in again to refresh your marks.';
    } on TaInvalidCredentials {
      await credentials.forgetPassword();
      passwordRemembered = false;
      needsLogin = true;
      loginMessage =
          "Your saved password didn't work. If you changed it, log in with the new one.";
      await _syncBackground();
    } on TaNetworkException catch (e) {
      refreshError = e.message;
    } on TaException catch (e) {
      refreshError = e.message;
    } on TaParseException catch (e) {
      refreshError = '$e. TeachAssist may have changed; the app may need an update.';
    } catch (e) {
      refreshError = 'Something went wrong: $e';
    } finally {
      refreshing = false;
      notifyListeners();
    }
  }

  Future<void> _persistSession() async {
    final s = _session;
    if (s == null) return;
    await credentials.saveSession(s.client.cookies.toJson(), s.studentId);
  }

  // -------------------------------------------------------------------------
  // Settings
  // -------------------------------------------------------------------------

  Future<void> updateSettings(AppSettings next) async {
    final serverChanged = next.serverUrl != settings.serverUrl;
    await _setSettings(next);
    if (serverChanged) _buildSession();
    await _syncBackground();
  }

  Future<void> _setSettings(AppSettings next) async {
    settings = next;
    await settingsStore.save(next);
    notifyListeners();
  }

  Future<void> _syncBackground() async {
    final enabled = !settings.demoMode &&
        settings.notifyNewMarks &&
        passwordRemembered &&
        auth == AuthState.signedIn;
    try {
      await scheduleBackground?.call(enabled: enabled);
    } catch (_) {
      // Background scheduling is best effort.
    }
  }

  ThemeMode get themeMode => switch (settings.themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  // -------------------------------------------------------------------------
  // Derived data for the UI
  // -------------------------------------------------------------------------

  CourseReport? reportFor(Course c) => snapshot?.reports[c.key];
}
