import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/data/stats.dart';
import 'package:teach_assist_plus/ta/models.dart';
import 'package:teach_assist_plus/ta/ta_client.dart';

import 'fake_ta_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late FakeTaServer server;
  final scheduled = <bool>[];

  setUp(() async {
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('tap_ctrl');
    server = FakeTaServer();
    scheduled.clear();
    // These tests are about a user who has finished setup.
    await SettingsStore(dir).save(const AppSettings(onboardingVersion: AppSettings.currentOnboardingVersion));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  AppController controller() => AppController(
        credentials: CredentialStore(),
        snapshots: SnapshotStore(dir),
        settingsStore: SettingsStore(dir),
        httpClient: server.client,
        scheduleBackground: ({required bool enabled}) async => scheduled.add(enabled),
      );

  test('login with Remember me: data loads, password saved, background on', () async {
    final app = controller();
    await app.init();
    expect(app.auth, AuthState.signedOut);

    await app.login('123456789', 'secret', remember: true);
    expect(app.auth, AuthState.signedIn);
    expect(app.snapshot!.home.courses, hasLength(10));
    expect(app.snapshot!.reports, hasLength(3));
    expect(app.passwordRemembered, isTrue);
    expect(await CredentialStore().load(), isNotNull);
    expect(scheduled.last, isTrue);
  });

  test('without Remember me: password not stored, background off', () async {
    final app = controller();
    await app.init();
    await app.login('123456789', 'secret', remember: false);
    expect(await CredentialStore().load(), isNull);
    expect(await CredentialStore().username(), '123456789');
    expect(scheduled.last, isFalse);

    // Within the same app session a dropped TA session is still recovered.
    server.expireSession();
    await app.refresh();
    expect(app.needsLogin, isFalse);
    expect(app.refreshError, isNull);
  });

  test('restart without Remember me after TA drops the session → asks to log in, keeps cache', () async {
    final first = controller();
    await first.init();
    await first.login('123456789', 'secret', remember: false);

    server.expireSession();
    final app = controller();
    await app.init(); // shows cached marks, then refreshes in the background
    expect(app.auth, AuthState.signedIn);
    expect(app.snapshot, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    while (app.refreshing) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(app.needsLogin, isTrue);
    expect(app.snapshot, isNotNull); // cached marks still visible
  });

  test('restart with Remember me after TA drops the session → silent re-login', () async {
    final first = controller();
    await first.init();
    await first.login('123456789', 'secret', remember: true);

    server.expireSession();
    final app = controller();
    await app.init();
    while (app.refreshing) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await app.refresh();
    expect(app.needsLogin, isFalse);
    expect(server.loginCount, greaterThanOrEqualTo(2));
  });

  test('saved password stops working → forgotten, user asked to log in, no loop', () async {
    final app = controller();
    await app.init();
    await app.login('123456789', 'secret', remember: true);

    server
      ..expireSession()
      ..password = 'new-password';
    final before = server.loginCount;
    await app.refresh();
    expect(app.needsLogin, isTrue);
    expect(app.passwordRemembered, isFalse);
    expect(await CredentialStore().load(), isNull);
    expect(server.loginCount - before, 1);
  });

  test('wrong password at login surfaces a clear error', () async {
    final app = controller();
    await app.init();
    await expectLater(app.login('123456789', 'nope', remember: true), throwsA(isA<TaInvalidCredentials>()));
    expect(app.auth, AuthState.signedOut);
    expect(await CredentialStore().load(), isNull);
  });

  test('sign out wipes everything', () async {
    final app = controller();
    await app.init();
    await app.login('123456789', 'secret', remember: true);
    await app.signOut();
    expect(app.auth, AuthState.signedOut);
    expect(await CredentialStore().username(), isNull);
    expect(await SnapshotStore(dir).load(), isNull);
    expect(scheduled.last, isFalse);
  });

  test('demo mode needs no network', () async {
    final app = controller();
    await app.init();
    await app.startDemo();
    expect(app.auth, AuthState.signedIn);
    expect(app.snapshot!.home.courses, isNotEmpty);
    expect(server.requestCount, 0);
  });

  group('setup flow', () {
    setUp(() async => SettingsStore(dir).save(const AppSettings()));

    test('new install starts in setup; login keeps setup open until finished', () async {
      final app = controller();
      await app.init();
      expect(app.needsOnboarding, isTrue);
      expect(app.auth, AuthState.signedOut);

      await app.login('123456789', 'secret', remember: true);
      expect(app.auth, AuthState.signedIn);
      expect(app.needsOnboarding, isTrue);
      expect(scheduled.where((e) => e), isEmpty); // no background checks during setup

      await app.completeOnboarding();
      expect(app.needsOnboarding, isFalse);
      expect(scheduled.last, isTrue);
      expect((await SettingsStore(dir).load()).onboardingVersion, AppSettings.currentOnboardingVersion);
    });

    Future<AppController> existingUser() async {
      // An install from before setup existed: logged in, with mark history.
      await SettingsStore(dir).save(const AppSettings(onboardingVersion: 1));
      final c = controller();
      await c.init();
      await c.login('123456789', 'secret', remember: true);
      expect(c.snapshot, isNotNull);
      await SettingsStore(dir).save(const AppSettings()); // predates setup
      return controller();
    }

    test('existing users are signed out and redo setup, history is kept', () async {
      final app = await existingUser();
      final before = await SnapshotStore(dir).history();
      expect(before[averageHistoryKey], isNotEmpty);

      await app.init();
      expect(app.needsOnboarding, isTrue);
      expect(app.auth, AuthState.signedOut);
      expect(await CredentialStore().load(), isNull); // must log in again
      expect(app.previousUsername, '123456789'); // prefilled
      expect(app.history[averageHistoryKey], isNotEmpty); // graph data kept

      await app.login('123456789', 'secret', remember: true);
      expect((await SnapshotStore(dir).history())[averageHistoryKey], isNotEmpty);
    });

    test('a different student logging in during setup starts a fresh history', () async {
      final app = await existingUser();
      await app.init();
      server
        ..username = '999999999'
        ..password = 'other';
      await app.login('999999999', 'other', remember: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      while (app.refreshing) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final h = await SnapshotStore(dir).history();
      // Only points recorded after this login: one per course, one average.
      expect(h[averageHistoryKey], hasLength(1));
    });

    test('goals are saved', () async {
      final app = controller();
      await app.init();
      await app.setAverageGoal(90);
      final c = Course(code: 'MHF4U1-1', name: 'x', subjectId: '42');
      await app.setCourseGoal(c, 88);
      var s = await SettingsStore(dir).load();
      expect(s.averageGoal, 90);
      expect(s.courseGoals, {'42': 88.0});
      await app.setAverageGoal(null);
      await app.setCourseGoal(c, null);
      s = await SettingsStore(dir).load();
      expect(s.averageGoal, isNull);
      expect(s.courseGoals, isEmpty);
    });
  });
}
