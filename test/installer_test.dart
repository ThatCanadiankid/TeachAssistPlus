import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teach_assist_plus/update/installer.dart';
import 'package:teach_assist_plus/update/updates.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('teachassistplus/updater');
  final apkBytes = List<int>.generate(300000, (i) => i % 251);
  final apkSha = sha256.convert(apkBytes).toString();

  late Directory dir;
  final calls = <MethodCall>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('tap_inst');
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'canInstall') return true;
      return null;
    });
  });
  tearDown(() {
    dir.deleteSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  ReleaseInfo release({String? sha}) => ReleaseInfo(
        version: '1.3.0',
        build: 70,
        notes: const [],
        apkUrl: Uri.parse('https://example.test/app.apk'),
        sha256: sha,
        size: apkBytes.length,
      );

  UpdateInstaller installer({int status = 200, List<int>? body}) => UpdateInstaller(
        client: MockClient.streaming((req, _) async => http.StreamedResponse(
              Stream.fromIterable([
                for (var i = 0; i < (body ?? apkBytes).length; i += 65536)
                  (body ?? apkBytes).sublist(i, (i + 65536).clamp(0, (body ?? apkBytes).length)),
              ]),
              status,
              contentLength: (body ?? apkBytes).length,
            )),
      );

  test('parseRelease picks up GitHub\'s SHA-256 digest and size', () {
    final r = parseRelease({
      'tag_name': 'v1.3.0-70',
      'body': '- x',
      'assets': [
        {
          'name': 'teach-assist-plus.apk',
          'browser_download_url': 'https://example.test/app.apk',
          'digest': 'sha256:ABCDEF',
          'size': 123,
        },
      ],
    })!;
    expect(r.sha256, 'abcdef');
    expect(r.size, 123);
  });

  test('downloads with progress and a matching checksum, then installs', () async {
    final progress = <double?>[];
    final ins = installer();
    final file = await ins.download(release(sha: apkSha), dir, onProgress: progress.add);
    expect(file.readAsBytesSync(), apkBytes);
    expect(progress.last, 1.0);
    expect(progress.length, greaterThan(2));

    expect(await ins.canInstall(), isTrue);
    await ins.install(file);
    expect(calls.last.method, 'install');
    expect((calls.last.arguments as Map)['path'], file.path);
  });

  test('a corrupted download is rejected and deleted', () async {
    final ins = installer();
    await expectLater(
      ins.download(release(sha: '0' * 64), dir),
      throwsA(isA<UpdateException>()),
    );
    expect(dir.listSync().whereType<File>(), isEmpty);
  });

  test('HTTP errors become a friendly message', () async {
    await expectLater(
      installer(status: 404, body: utf8.encode('nope')).download(release(), dir),
      throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('404'))),
    );
  });

  test('older downloads are cleaned up', () async {
    File('${dir.path}/teach-assist-plus-60.apk').writeAsBytesSync([1, 2, 3]);
    await installer().download(release(), dir);
    expect(dir.listSync().map((f) => f.uri.pathSegments.last), ['teach-assist-plus-70.apk']);
  });

  test('installer results from Android reach Dart', () async {
    final ins = installer();
    final next = ins.statuses.first;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onInstallStatus', {'status': 'cancelled', 'message': null}),
      ),
      (_) {},
    );
    expect((await next).$1, InstallStatus.cancelled);
  });
}
