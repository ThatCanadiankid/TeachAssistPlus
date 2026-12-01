/// Periodic "any new marks?" check, run by Android WorkManager about every
/// two hours, even when the app is closed. Only runs when the user chose
/// "Remember me" (it needs to log in by itself) and kept notifications on.
library;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import '../data/changes.dart';
import '../data/credential_store.dart';
import '../data/grades_repository.dart';
import '../data/settings_store.dart';
import '../data/snapshot_store.dart';
import '../ta/session.dart';
import '../ta/ta_client.dart';

const _uniqueName = 'ta-plus-mark-check';
const _taskName = 'checkForNewMarks';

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

/// Turns the periodic check on or off.
Future<void> scheduleBackground({required bool enabled}) async {
  if (!enabled) {
    await Workmanager().cancelByUniqueName(_uniqueName);
    return;
  }
  await Notifications.requestPermission();
  await Workmanager().registerPeriodicTask(
    _uniqueName,
    _taskName,
    frequency: const Duration(hours: 2),
    initialDelay: const Duration(minutes: 30),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
  );
}

/// One check: log in if needed, refresh, notify about anything new.
Future<void> checkForNewMarks() async {
  final dir = await getApplicationSupportDirectory();
  final settings = await SettingsStore(dir).load();
  if (settings.demoMode || !settings.notifyNewMarks) return;

  final creds = CredentialStore();
  if (!await creds.hasPassword()) return;

  final (cookies, studentId) = await creds.loadSession();
  final session = TaSession(
    client: TaClient(cookies: CookieStore(cookies)),
    baseUri: Uri.parse(settings.serverUrl),
    loadCredentials: creds.load,
    studentId: studentId,
  );
  final repo = GradesRepository(session: session, store: SnapshotStore(dir));

  try {
    final result = await repo.refresh();
    await creds.saveSession(session.client.cookies.toJson(), session.studentId);
    await Notifications.init();
    await Notifications.showChanges(result.changes);
  } on TaInvalidCredentials {
    // Password changed: stop trying, the app will ask on next open.
    await creds.forgetPassword();
  } finally {
    session.client.close();
  }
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

  static Future<void> requestPermission() async {
    await init();
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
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
      final newMarks = list.where((c) => c.kind == ChangeKind.newMark).toList();
      final markChange = list.where((c) => c.kind != ChangeKind.newMark).firstOrNull;
      final title = newMarks.isEmpty
          ? 'Mark update in $course'
          : newMarks.length == 1
              ? 'New mark in $course'
              : '${newMarks.length} new marks in $course';
      final body = [
        if (newMarks.isNotEmpty) newMarks.map((c) => c.assessmentName).join(', '),
        if (markChange != null) markChange.summary,
      ].join('\n');
      await _plugin.show(
        id: entry.key.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(android: _channel),
      );
    }
  }
}
