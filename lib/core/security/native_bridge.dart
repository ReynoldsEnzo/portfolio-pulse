import 'dart:io';
import 'package:flutter/services.dart';

/// Bridge to native Android capabilities (FLAG_SECURE screenshot protection,
/// Home Screen AppWidget updates, and local notifications).
class NativeBridge {
  static const _channel = MethodChannel('com.portfoliopulse/native');

  static Future<void> setFlagSecure(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setFlagSecure', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<void> updateHomeWidget({
    required String name,
    required String wealth,
    required String perf,
    required String updated,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('updateHomeWidget', {
        'name': name,
        'wealth': wealth,
        'perf': perf,
        'updated': updated,
      });
    } catch (_) {}
  }

  static Future<void> showLocalNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('showLocalNotification', {
        'id': id,
        'title': title,
        'body': body,
      });
    } catch (_) {}
  }

  static Future<String> getDeviceAbi() async {
    if (!Platform.isAndroid) return 'universal';
    try {
      final abi = await _channel.invokeMethod<String>('getDeviceAbi');
      return abi ?? 'arm64-v8a';
    } catch (_) {
      return 'arm64-v8a';
    }
  }

  static Future<void> installApk(String filePath) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('L\'installation APK directe est disponible sur Android.');
    }
    await _channel.invokeMethod('installApk', {'path': filePath});
  }
}
