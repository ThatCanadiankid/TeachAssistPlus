/// Android permissions the app asks for: notifications, and freedom from
/// battery optimization so background checks run on time.
library;

import 'package:flutter/services.dart';

import '../assistant/device_check.dart';
import '../background/background.dart';

class SystemBridge {
  const SystemBridge();

  static const _channel = MethodChannel('teachassistplus/system');

  Future<bool> notificationsAllowed() async {
    try {
      return await Notifications.allowed();
    } catch (_) {
      return false;
    }
  }

  /// Shows Android's notification permission prompt (Android 13+).
  Future<bool> requestNotifications() async {
    try {
      return await Notifications.requestPermission();
    } catch (_) {
      return false;
    }
  }

  /// Whether Android lets the app run background checks on schedule.
  Future<bool> backgroundUnrestricted() async {
    try {
      return await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Shows Android's "Let app always run in background?" prompt.
  Future<void> requestBackgroundUnrestricted() async {
    try {
      await _channel.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {
      // Not available: nothing to do.
    }
  }

  /// RAM, free storage, Android version and CPU, for the on-device AI check.
  /// Null when unavailable (not Android, or the call failed).
  Future<DeviceInfo?> deviceInfo() async {
    try {
      final m = await _channel.invokeMethod<Map<Object?, Object?>>('deviceInfo');
      return m == null ? null : DeviceInfo.fromMap(m);
    } catch (_) {
      return null;
    }
  }
}
