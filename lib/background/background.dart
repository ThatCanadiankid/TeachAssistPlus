/// Background "any new marks?" check, run by Android WorkManager about every
/// 30 minutes between 7 AM and 11 PM, even when the app is closed.
///
/// To stay light on TeachAssist it fetches only the Student Reports page
/// (one request, plus a login when the session has expired) and compares
/// the course marks shown there. The detailed reports are fetched when the
/// user opens the app.
///
/// Only runs when the user chose "Remember me" (it has to log in by itself)
/// and kept notifications on.
library;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import '../data/changes.dart';
import '../data/credential_store.dart';
import '../data/settings_store.dart';
import '../data/snapshot_store.dart';
import '../ta/parsers.dart';
import '../ta/session.dart';
import '../ta/ta_client.dart';

/// Renamed from the old 2-hourly job so existing installs switch over.
const _uniqueName = 'ta-plus-home-check';
const _oldUniqueName = 'ta-plus-mark-check';
const _taskName = 'checkForNewMarks';

const checkInterval = Duration(minutes: 30);

/// No checks overnight: teachers rarely post then, and it saves battery.
bool isQuietHours(DateTime t) => t.hour < 7 || t.hour >= 23;

/// Entry point WorkManager calls in a background isolate.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await checkForNewMarks();
    } catch (_) {
      // Never crash the worker; the next run will try again.
    }
    return true;
  });
}

Future<void> initBackground() async {
  await Workmanager().initialize(callbackDispatcher);
  await Notifications.init();
}

/// Turns the periodic check on or off. Registering again keeps the existing
/// schedule, so opening the app never postpones the next check.
Future<void> scheduleBackground({required bool enabled}) async {
  await Workmanager().cancelByUniqueName(_oldUniqueName);
  if (!enabled) {
    await Workmanager().cancelByUniqueName(_uniqueName);
    return;
  }
  await Workmanager().registerPeriodicTask(
    _uniqueName,
    _taskName,
    frequency: checkInterval,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}

/// One background check on a real device.
Future<void> checkForNewMarks() async {
  final now = DateTime.now();
  if (isQuietHours(now)) return;

  final dir = await getApplicationSupportDirectory();
  final settings = await SettingsStore(dir).load();
  if (settings.demoMode || !settings.notifyNewMarks || settings.needsOnboarding) return;

  final creds = CredentialStore();
  if (!await creds.hasPassword()) return;

  final (cookies, studentId) = await creds.loadSession();
  final session = TaSession(
    client: TaClient(cookies: CookieStore(cookies)),
    baseUri: Uri.parse(settings.serverUrl),
    loadCredentials: creds.load,
    studentId: studentId,
  );

  try {
    final changes = await runHomeCheck(session: session, store: SnapshotStore(dir), now: now);
    await creds.saveSession(session.client.cookies.toJson(), session.studentId);
    await Notifications.init();
    await Notifications.showChanges(changes);
  } on TaInvalidCredentials {
    // Password changed: stop trying, the app will ask on next open.
    await creds.forgetPassword();
  } finally {
    session.client.close();
  }
}

/// Fetches the course list, compares it with the newest one we know about,
/// saves it, and returns what changed. Platform-free, so it can be tested.
Future<List<MarkChange>> runHomeCheck({
  required TaSession session,
  required SnapshotStore store,
  required DateTime now,
}) async {
  final res = await session.fetchHome();
  final home = parseStudentHome(res.body, pageUrl: res.url);
  session.studentId ??= home.studentId;
  final baseline = await store.latestHome();
  await store.saveBackgroundHome(home, now);
  // First check ever: nothing to compare with, so nothing is "new".
  if (baseline == null) return const [];
  return diffHomes(baseline.$1, home);
}

class Notifications {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static const _channel = AndroidNotificationDetails(
    'new_marks',
    'New marks',
    channelDescription: 'When a new mark shows up on TeachAssist',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
  );

  static Future<void> init() async {
    if (_ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_notify'),
      ),
    );
    _ready = true;
  }

  /// Asks for notification permission (Android 13+). True when allowed.
  static Future<bool> requestPermission() async {
    await init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return false;
    return await android.requestNotificationsPermission() ?? await allowed();
  }

  static Future<bool> allowed() async {
    await init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    return await android?.areNotificationsEnabled() ?? false;
  }

  /// One notification per course, so a busy day doesn't spam.
  static Future<void> showChanges(List<MarkChange> changes) async {
    if (changes.isEmpty) return;
    final byCourse = <String, List<MarkChange>>{};
    for (final c in changes) {
      byCourse.putIfAbsent(c.courseKey, () => []).add(c);
    }
    for (final entry in byCourse.entries) {
      final list = entry.value;
      final course = list.first.courseName;
      final title = list.any((c) => c.kind == ChangeKind.finalPosted)
          ? 'Final mark posted in $course'
          : list.any((c) => c.kind == ChangeKind.midtermPosted)
              ? 'Midterm mark posted in $course'
              : 'New mark in $course';
      final body = '${list.map((c) => c.summary).join('\n')}\nOpen the app to see what changed.';
      await _plugin.show(
        id: entry.key.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(android: _channel),
      );
    }
  }
}
