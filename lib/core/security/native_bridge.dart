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
}
