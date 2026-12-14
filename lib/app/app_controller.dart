/// App state: who is signed in, the latest grades, and refresh status.
library;

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../assistant/assistant_controller.dart';
import '../data/credential_store.dart';
import '../data/demo_data.dart';
import '../data/grades_repository.dart';
import '../data/settings_store.dart';
import '../data/snapshot_store.dart';
import '../ta/models.dart';
import '../ta/parsers.dart';
import '../ta/session.dart';
import '../ta/ta_client.dart';
import '../system/system_bridge.dart';
import '../update/updates.dart';

enum AuthState { loading, signedOut, signedIn }

/// Turns background checks on or off (WorkManager). Injected for tests.
typedef BackgroundScheduler = Future<void> Function({required bool enabled});

/// Reads the installed app's version name and build number.
typedef VersionLoader = Future<(String, int)> Function();

class AppController extends ChangeNotifier {
  AppController({
    required this.credentials,
    required this.snapshots,
    required this.settingsStore,
    this.httpClient,
    this.scheduleBackground,
    this.updates,
    this.versionLoader,
    this.whatsNewLoader,
    this.system = const SystemBridge(),
    bool? testBuildApp,
  }) : isTestBuild = testBuildApp ?? isTestBuildApp;

  final CredentialStore credentials;
  final SnapshotStore snapshots;
  final SettingsStore settingsStore;
  final http.Client? httpClient;
  final BackgroundScheduler? scheduleBackground;
  final UpdateService? updates;
  final VersionLoader? versionLoader;

  /// Loads `assets/whats_new.json`.
  final Future<String> Function()? whatsNewLoader;

  /// Notification / battery permissions.
  final SystemBridge system;

  /// This app was built from `dev` (overridable in tests).
  final bool isTestBuild;

  /// The AI assistant (set up after construction; null in some tests).
  AssistantController? assistant;

  /// Student number of the account that was signed in before setup was
  /// (re)started. If someone else logs in, the old mark history is dropped.
  String? previousUsername;

  bool get needsOnboarding => settings.needsOnboarding;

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

  /// Installed version, e.g. `1.1.0` and build `42`.
  String? appVersion;
  int? appBuild;

  /// A newer release on GitHub, if there is one.
  ReleaseInfo? availableUpdate;

  /// Changes to show once after an update (empty when there's nothing new).
  List<WhatsNewEntry> whatsNew = const [];

  TaSession? _session;
  GradesRepository? _repo;
  DateTime? _lastUpdateCheck;

  bool get isDemo => settings.demoMode;

  // -------------------------------------------------------------------------
  // Startup
  // -------------------------------------------------------------------------

  Future<void> init() async {
    settings = await settingsStore.load();
    savedUsername = await credentials.username();
    passwordRemembered = await credentials.hasPassword();
    await _loadVersionAndWhatsNew();
    unawaited(_loadTestBuildNotes());
    unawaited(checkForUpdates(force: true));

    if (settings.needsOnboarding) {
      await _startOnboarding();
      return;
    }

    if (settings.demoMode) {
      snapshot = demoSnapshot();
      history = demoHistory(snapshot!);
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

  /// Everyone goes through setup once (again). Existing users are signed out
  /// and log in again, but their mark history is kept.
  Future<void> _startOnboarding() async {
    final hadAccount = savedUsername != null || settings.demoMode || await snapshots.load() != null;
    if (hadAccount) {
      previousUsername = savedUsername;
      try {
        await scheduleBackground?.call(enabled: false);
      } catch (_) {}
      await credentials.clearAll();
      await snapshots.clearSnapshot();
      await _setSettings(settings.copyWith(demoMode: false));
      passwordRemembered = false;
    }
    snapshot = null;
    history = await snapshots.history();
    _buildSession();
    auth = AuthState.signedOut;
    notifyListeners();
  }

  /// Setup finished: show the app and start background checks.
  Future<void> completeOnboarding() async {
    previousUsername = null;
    await _setSettings(settings.copyWith(onboardingVersion: AppSettings.currentOnboardingVersion));
    await _syncBackground();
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
    final prev = previousUsername;
    if (prev != null && prev != username.trim()) {
      // A different student: their history isn't this one's.
      await snapshots.clear();
      history = const {};
    }
    previousUsername = null;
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
    if (settings.needsOnboarding) {
      // Let setup carry on while the marks load.
      unawaited(refresh());
    } else {
      await refresh();
    }
    await _syncBackground();
  }

  Future<void> startDemo() async {
    await _setSettings(settings.copyWith(demoMode: true));
    snapshot = demoSnapshot();
    history = demoHistory(snapshot!);
    auth = AuthState.signedIn;
    notifyListeners();
  }

  Future<void> signOut() async {
    if (!settings.demoMode) {
      await _session?.logout();
    }
    await scheduleBackground?.call(enabled: false);
    await assistant?.onSignOut();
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
      history = demoHistory(snapshot!);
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
        !settings.needsOnboarding &&
        settings.notifyNewMarks &&
        passwordRemembered &&
        auth == AuthState.signedIn;
    try {
      await scheduleBackground?.call(enabled: enabled);
    } catch (_) {
      // Background scheduling is best effort.
    }
  }

  // -------------------------------------------------------------------------
  // Goals
  // -------------------------------------------------------------------------

  Future<void> setAverageGoal(double? goal) => _setSettings(settings.copyWith(averageGoal: goal));

  double? courseGoal(Course c) => settings.courseGoals[c.key];

  Future<void> setCourseGoal(Course c, double? goal) {
    final goals = {...settings.courseGoals};
    if (goal == null) {
      goals.remove(c.key);
    } else {
      goals[c.key] = goal;
    }
    return _setSettings(settings.copyWith(courseGoals: goals));
  }

  ThemeMode get themeMode => switch (settings.themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  // -------------------------------------------------------------------------
  // App updates
  // -------------------------------------------------------------------------

  Future<void> _loadVersionAndWhatsNew() async {
    final load = versionLoader;
    if (load == null) return;
    try {
      final (v, b) = await load();
      appVersion = v;
      appBuild = b;
    } catch (_) {
      return;
    }
    // People who installed 1.0.0 (before versions were recorded) still have
    // their data, so count them as upgrading from 1.0.0.
    final hadApp = savedUsername != null || settings.demoMode || await snapshots.load() != null;
    final last = settings.lastSeenVersion ?? (hadApp ? '1.0.0' : null);
    final current = AppVersion.tryParse(appVersion);
    final seen = AppVersion.tryParse(last);
    if (current == null) return;
    if (seen == null || !(current > seen)) {
      // Fresh install (nothing to announce) or no newer version.
      if (settings.lastSeenVersion != appVersion) {
        await _setSettings(settings.copyWith(lastSeenVersion: appVersion));
      }
      return;
    }
    try {
      final all = parseWhatsNew(await whatsNewLoader!());
      whatsNew = entriesSince(all, last!, appVersion!);
    } catch (_) {
      whatsNew = const [];
    }
    if (whatsNew.isEmpty) await _setSettings(settings.copyWith(lastSeenVersion: appVersion));
  }

  /// Test builds all share a version number, so their notes come from
  /// GitHub by build: every build since the last one seen (including ones
  /// skipped). Runs after startup so it doesn't slow it down.
  Future<void> _loadTestBuildNotes() async {
    final build = appBuild;
    final service = updates;
    if (build == null) return;
    final seen = settings.lastSeenBuild;
    if (!isTestBuild || service == null || (seen != null && seen >= build)) {
      if (seen != build) await _setSettings(settings.copyWith(lastSeenBuild: build));
      return;
    }
    // First time (no build recorded yet): just this build's notes.
    final releases = await service.releasesBetween(after: seen ?? build - 1, upTo: build);
    if (releases == null) return; // offline: try again next time
    final entries = [
      for (final r in releases)
        if (r.notes.isNotEmpty)
          WhatsNewEntry(
            version: r.version,
            title: r.isTestBuild ? 'Test build ${r.build}' : null,
            changes: r.notes,
          ),
    ];
    if (entries.isEmpty) {
      await _setSettings(settings.copyWith(lastSeenBuild: build));
      return;
    }
    whatsNew = [...entries, ...whatsNew];
    notifyListeners();
  }

  /// The user has read the "What's new" summary.
  Future<void> dismissWhatsNew() async {
    whatsNew = const [];
    await _setSettings(settings.copyWith(lastSeenVersion: appVersion, lastSeenBuild: appBuild));
  }

  /// Asks GitHub whether a newer build exists. Without [force], at most
  /// every 6 hours (used when the app comes back to the foreground).
  /// Built from the `dev` branch (CI passes `--dart-define=TAP_TEST_BUILD=true`).
  static const isTestBuildApp = bool.fromEnvironment('TAP_TEST_BUILD');

  /// Whether this app updates to test builds.
  bool get testBuildsOn => settings.testBuilds ?? isTestBuild;

  /// Whether Settings shows the "Test builds" switch.
  bool get showTestBuildsSwitch => isTestBuild || settings.testBuilds != null;

  Future<void> setTestBuilds(bool on) async {
    await _setSettings(settings.copyWith(testBuilds: on));
    if (!on && (availableUpdate?.isTestBuild ?? false)) {
      availableUpdate = null;
      notifyListeners();
    }
    await checkForUpdates(force: true);
  }

  Future<void> checkForUpdates({bool force = false}) async {
    final service = updates;
    final build = appBuild;
    if (service == null || build == null) return;
    final now = DateTime.now();
    // Test builds come often, so look more often.
    final every = testBuildsOn ? const Duration(minutes: 10) : const Duration(hours: 6);
    if (!force && _lastUpdateCheck != null && now.difference(_lastUpdateCheck!) < every) {
      return;
    }
    _lastUpdateCheck = now;
    final latest = await service.latest(testBuilds: testBuildsOn);
    final newer = latest != null && latest.build > build ? latest : null;
    if (newer?.build != availableUpdate?.build) {
      availableUpdate = newer;
      notifyListeners();
    }
  }

  /// Whether to pop up the update dialog (not after "Later" for this build).
  bool get shouldPromptUpdate =>
      availableUpdate != null && settings.dismissedUpdateBuild != availableUpdate!.build;

  Future<void> postponeUpdate() async {
    final u = availableUpdate;
    if (u != null) await _setSettings(settings.copyWith(dismissedUpdateBuild: u.build));
  }

  // -------------------------------------------------------------------------
  // Derived data for the UI
  // -------------------------------------------------------------------------

  CourseReport? reportFor(Course c) => snapshot?.reports[c.key];
}
