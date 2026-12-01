/// Downloads an update and installs it in place, so users don't have to find
/// and open the APK themselves.
///
/// Android always has the final say: the user allows this app to "install
/// unknown apps" once, and the system may ask them to confirm. An update must
/// be signed with the same key as the installed app or Android refuses it.
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'updates.dart';

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What the system installer reported.
enum InstallStatus { confirming, success, cancelled, failed }

class UpdateInstaller {
  UpdateInstaller({http.Client? client, MethodChannel? channel})
      : _http = client ?? http.Client(),
        _channel = channel ?? const MethodChannel('teachassistplus/updater') {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onInstallStatus') return;
      final args = (call.arguments as Map).cast<String, Object?>();
      final status = InstallStatus.values.asNameMap()[args['status']] ?? InstallStatus.failed;
      _status.add((status, args['message'] as String?));
    });
  }

  final http.Client _http;
  final MethodChannel _channel;
  final _status = StreamController<(InstallStatus, String?)>.broadcast();

  /// Results from the system installer (cancelled, failed, ...).
  Stream<(InstallStatus, String?)> get statuses => _status.stream;

  /// Whether the user has allowed this app to install updates.
  Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;

  /// Opens the system page where the user allows installing updates.
  Future<void> openInstallSettings() => _channel.invokeMethod('openInstallSettings');

  /// Downloads the release's APK into [dir], reporting progress (0–1, or
  /// null when the size is unknown), and checks its SHA-256 when GitHub
  /// published one.
  Future<File> download(ReleaseInfo release, Directory dir, {void Function(double?)? onProgress}) async {
    await dir.create(recursive: true);
    // Clear out older downloads.
    for (final f in dir.listSync().whereType<File>()) {
      if (f.path.endsWith('.apk')) f.deleteSync();
    }
    final file = File('${dir.path}/teach-assist-plus-${release.build}.apk');

    final http.StreamedResponse res;
    try {
      res = await _http.send(http.Request('GET', release.apkUrl)).timeout(const Duration(seconds: 30));
    } catch (_) {
      throw const UpdateException("Couldn't download the update. Check your connection.");
    }
    if (res.statusCode != 200) {
      throw UpdateException("Couldn't download the update (error ${res.statusCode}).");
    }

    final total = res.contentLength ?? release.size;
    var received = 0;
    final sink = file.openWrite();
    final hashSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(hashSink);
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        onProgress?.call(total == null || total == 0 ? null : received / total);
      }
    } catch (_) {
      await sink.close();
      throw const UpdateException('The download was interrupted. Try again.');
    }
    await sink.close();
    hasher.close();

    final expected = release.sha256;
    if (expected != null && hashSink.value.toString() != expected) {
      await file.delete();
      throw const UpdateException("The download didn't check out (it may be corrupted). Try again.");
    }
    return file;
  }

  /// Hands the APK to Android's installer. The app usually closes while
  /// Android replaces it.
  Future<void> install(File apk) async {
    try {
      await _channel.invokeMethod('install', {'path': apk.path});
    } on PlatformException catch (e) {
      throw UpdateException("Couldn't start the install: ${e.message ?? e.code}");
    }
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;
  Digest get value => _value!;
  @override
  void add(Digest data) => _value = data;
  @override
  void close() {}
}
