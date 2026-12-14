import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teach_assist_plus/app/app_controller.dart';
import 'package:teach_assist_plus/data/credential_store.dart';
import 'package:teach_assist_plus/data/settings_store.dart';
import 'package:teach_assist_plus/data/snapshot_store.dart';
import 'package:teach_assist_plus/update/updates.dart';

Map<String, Object?> releaseJson({String tag = 'v1.2.0-57', String body = '- Faster login\n- Fixed a crash'}) => {
      'tag_name': tag,
      'draft': false,
      'prerelease': false,
      'html_url': 'https://github.com/ThatCanadiankid/TeachAssistPlus/releases/tag/$tag',
      'body': '## What changed\n$body\n',
      'assets': [
        {'name': 'teach-assist-plus.apk', 'browser_download_url': 'https://github.com/x/y/releases/download/$tag/teach-assist-plus.apk'},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('versions and releases', () {
    test('AppVersion compares numerically', () {
      expect(AppVersion.tryParse('1.10.0')! > AppVersion.tryParse('1.9.3')!, isTrue);
      expect(AppVersion.tryParse('v2.0')!, AppVersion.tryParse('2.0.0'));
      expect(AppVersion.tryParse('junk'), isNull);
    });

    test('parseRelease reads tag, notes and APK link', () {
      final r = parseRelease(releaseJson())!;
      expect(r.version, '1.2.0');
      expect(r.build, 57);
      expect(r.notes, ['Faster login', 'Fixed a crash']);
      expect(r.apkUrl.path, endsWith('.apk'));
    });

    test('parseRelease ignores foreign tags and releases without an APK', () {
      expect(parseRelease(releaseJson(tag: 'nightly')), isNull);
      expect(parseRelease({...releaseJson(), 'assets': <Object>[]}), isNull);
      expect(parseRelease({...releaseJson(), 'prerelease': true}), isNull);
    });

    test('test builds are only read when asked for', () {
      final dev = {...releaseJson(tag: 'dev-1.5.0-63', body: '- Assistant: fix follow-ups'), 'prerelease': true};
      expect(parseRelease(dev), isNull);
      final r = parseRelease(dev, allowTestBuilds: true)!;
      expect(r.isTestBuild, isTrue);
      expect(r.version, '1.5.0');
      expect(r.build, 63);
      expect(r.label, 'test build 63');
      expect(r.notes, ['Assistant: fix follow-ups']);
      // A normal release still parses on the test channel.
      expect(parseRelease(releaseJson(), allowTestBuilds: true)!.isTestBuild, isFalse);
    });

    test('bundled whats_new.json is valid and covers the pubspec version', () {
      final entries = parseWhatsNew(File('assets/whats_new.json').readAsStringSync());
      final pubspecVersion = RegExp(r'^version:\s*([\d.]+)', multiLine: true)
          .firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;
      expect(entries.map((e) => e.version), contains(pubspecVersion),
          reason: 'Add a whats_new.json entry for every new version.');
      expect(entries.every((e) => e.changes.isNotEmpty), isTrue);
    });

    test('entriesSince picks versions after the last seen, newest first', () {
      final all = parseWhatsNew(jsonEncode([
        {'version': '1.3.0', 'changes': ['c']},
        {'version': '1.2.0', 'changes': ['b']},
        {'version': '1.1.0', 'changes': ['a']},
      ]));
      expect(entriesSince(all, '1.1.0', '1.3.0').map((e) => e.version), ['1.3.0', '1.2.0']);
      expect(entriesSince(all, '1.3.0', '1.3.0'), isEmpty);
    });
  });

  group('controller', () {
    late Directory dir;
    setUp(() {
      // ignore: invalid_use_of_visible_for_testing_member
      FlutterSecureStorage.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('tap_upd');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    const whatsNew = '[{"version":"1.1.0","changes":["Update prompts"]},'
        '{"version":"1.0.0","changes":["First release"]}]';

    AppController make({required String version, required int build, Map<String, Object?>? latest}) =>
        AppController(
          credentials: CredentialStore(),
          snapshots: SnapshotStore(dir),
          settingsStore: SettingsStore(dir),
          versionLoader: () async => (version, build),
          whatsNewLoader: () async => whatsNew,
          updates: UpdateService(
            client: MockClient((req) async => latest == null
                ? http.Response('{}', 404)
                : http.Response(jsonEncode(latest), 200)),
          ),
        );

    test('fresh install: no "What\'s new"', () async {
      final app = make(version: '1.1.0', build: 10);
      await app.init();
      expect(app.whatsNew, isEmpty);
      expect((await SettingsStore(dir).load()).lastSeenVersion, '1.1.0');
    });

    test('after an update: summary shown once', () async {
      await SettingsStore(dir).save(const AppSettings(lastSeenVersion: '1.0.0'));
      final app = make(version: '1.1.0', build: 12);
      await app.init();
      expect(app.whatsNew.map((e) => e.version), ['1.1.0']);
      await app.dismissWhatsNew();

      final again = make(version: '1.1.0', build: 12);
      await again.init();
      expect(again.whatsNew, isEmpty);
    });

    test('upgrading from 1.0.0 (no version recorded) still shows the summary', () async {
      await CredentialStore().save('123', 'pw', rememberPassword: false);
      final app = make(version: '1.1.0', build: 12);
      await app.init();
      expect(app.whatsNew.map((e) => e.version), ['1.1.0']);
    });

    test('newer build on GitHub → update offered; "Later" stops the pop-up', () async {
      final app = make(version: '1.1.0', build: 12, latest: releaseJson(tag: 'v1.2.0-57'));
      await app.init();
      await app.checkForUpdates(force: true);
      expect(app.availableUpdate?.build, 57);
      expect(app.shouldPromptUpdate, isTrue);
      await app.postponeUpdate();
      expect(app.shouldPromptUpdate, isFalse);
      expect(app.availableUpdate, isNotNull); // banner stays
    });

    test('test channel: newest build of any kind; off: only normal releases', () async {
      final releases = [
        {...releaseJson(tag: 'dev-1.5.0-63'), 'prerelease': true},
        releaseJson(tag: 'v1.4.1-60'),
        {...releaseJson(tag: 'dev-1.5.0-61'), 'prerelease': true},
      ];
      final asked = <String>[];
      final app = AppController(
        credentials: CredentialStore(),
        snapshots: SnapshotStore(dir),
        settingsStore: SettingsStore(dir),
        versionLoader: () async => ('1.5.0', 58),
        whatsNewLoader: () async => whatsNew,
        updates: UpdateService(
          client: MockClient((req) async {
            asked.add(req.url.path);
            return req.url.path.endsWith('/releases/latest')
                ? http.Response(jsonEncode(releases[1]), 200)
                : http.Response(jsonEncode(releases), 200);
          }),
        ),
      );
      await app.init();
      expect(app.testBuildsOn, isFalse); // not a dev build
      expect(app.showTestBuildsSwitch, isFalse);
      await app.checkForUpdates(force: true);
      expect(app.availableUpdate?.build, 60);
      expect(asked.last, endsWith('/releases/latest'));

      await app.setTestBuilds(true);
      expect(app.showTestBuildsSwitch, isTrue);
      expect(app.availableUpdate?.build, 63);
      expect(app.availableUpdate?.isTestBuild, isTrue);
      expect(asked.last, endsWith('/releases'));

      await app.setTestBuilds(false);
      expect(app.availableUpdate?.build, 60);
      expect(app.showTestBuildsSwitch, isTrue); // stays visible once found
    });

    group('test-build notes', () {
      Map<String, Object?> dev(int build, String note) =>
          {...releaseJson(tag: 'dev-1.5.0-$build', body: '- $note'), 'prerelease': true};
      final releases = [
        dev(37, 'Basic mode'),
        dev(36, 'History fix'),
        releaseJson(tag: 'v1.4.1-27', body: '- Bug fixes.'),
        dev(35, 'Lite fixes'),
      ];

      AppController testApp({required int build, bool online = true, bool testBuild = true}) => AppController(
            credentials: CredentialStore(),
            snapshots: SnapshotStore(dir),
            settingsStore: SettingsStore(dir),
            versionLoader: () async => ('1.5.0', build),
            whatsNewLoader: () async => '[{"version":"1.5.0","changes":["AI assistant"]}]',
            testBuildApp: testBuild,
            updates: UpdateService(
              client: MockClient((req) async => !online
                  ? http.Response('', 503)
                  : req.url.path.endsWith('/latest')
                      ? http.Response(jsonEncode(releases[2]), 200)
                      : http.Response(jsonEncode(releases), 200)),
            ),
          );

      test('every build since the last one seen, newest first', () async {
        await SettingsStore(dir).save(const AppSettings(lastSeenVersion: '1.5.0', lastSeenBuild: 34));
        final app = testApp(build: 37);
        await app.init();
        await pumpEventQueue();
        expect(app.whatsNew.map((e) => e.heading), ['Test build 37', 'Test build 36', 'Test build 35']);
        expect(app.whatsNew.first.name, 'Test build 37');
        expect(app.whatsNew.map((e) => e.changes.single), ['Basic mode', 'History fix', 'Lite fixes']);

        await app.dismissWhatsNew();
        final again = testApp(build: 37);
        await again.init();
        await pumpEventQueue();
        expect(again.whatsNew, isEmpty);
      });

      test('the first time, just this build\'s notes', () async {
        await SettingsStore(dir).save(const AppSettings(lastSeenVersion: '1.5.0'));
        final app = testApp(build: 36);
        await app.init();
        await pumpEventQueue();
        expect(app.whatsNew.map((e) => e.heading), ['Test build 36']);
      });

      test('offline: shown next time instead', () async {
        await SettingsStore(dir).save(const AppSettings(lastSeenVersion: '1.5.0', lastSeenBuild: 36));
        final offline = testApp(build: 37, online: false);
        await offline.init();
        await pumpEventQueue();
        expect(offline.whatsNew, isEmpty);
        expect((await SettingsStore(dir).load()).lastSeenBuild, 36);

        final online = testApp(build: 37);
        await online.init();
        await pumpEventQueue();
        expect(online.whatsNew.map((e) => e.heading), ['Test build 37']);
      });

      test('normal builds don\'t look for test-build notes', () async {
        await SettingsStore(dir).save(const AppSettings(lastSeenVersion: '1.5.0', lastSeenBuild: 30));
        final app = testApp(build: 40, testBuild: false);
        await app.init();
        await pumpEventQueue();
        expect(app.whatsNew, isEmpty);
        expect((await SettingsStore(dir).load()).lastSeenBuild, 40);
      });
    });

    test('same or older build → nothing offered', () async {
      final app = make(version: '1.1.0', build: 57, latest: releaseJson(tag: 'v1.1.0-57'));
      await app.init();
      await app.checkForUpdates(force: true);
      expect(app.availableUpdate, isNull);
    });

    test('GitHub unreachable → no error, nothing offered', () async {
      final app = make(version: '1.1.0', build: 12);
      await app.init();
      await app.checkForUpdates(force: true);
      expect(app.availableUpdate, isNull);
      expect(app.refreshError, isNull);
    });
  });
}
