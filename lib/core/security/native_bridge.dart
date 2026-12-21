import 'dart:io';
import 'package:flutter/services.dart';

/// Bridge to native Android capabilities (FLAG_SECURE screenshot protection,
/// Home Screen AppWidget updates with sparkline, local notifications, APK install,
/// and accelerometer shake detection for smart discreet mode).
class NativeBridge {
  static const _channel = MethodChannel('com.portfoliopulse/native');
  static VoidCallback? _onShakeCallback;
  static bool _handlerRegistered = false;

  static void registerShakeListener(VoidCallback? callback) {
    _onShakeCallback = callback;
    if (!_handlerRegistered) {
      _handlerRegistered = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onShake') {
          _onShakeCallback?.call();
        }
      });
    }
  }

  static Future<void> setShakeDetectorEnabled(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setShakeDetectorEnabled', {'enabled': enabled});
    } catch (_) {}
  }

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
    String daily = '',
    List<double> sparkline = const [],
    bool discreet = false,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('updateHomeWidget', {
        'name': name,
        'wealth': wealth,
        'perf': perf,
        'daily': daily,
        'updated': updated,
        'sparkline': sparkline.map((v) => v.toStringAsFixed(4)).join(','),
        'discreet': discreet,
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

  static Future<String?> getAppVersion() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getAppVersion');
    } catch (_) {
      return null;
    }
  }

  static Future<String?> extractPdfText(Uint8List pdfBytes) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('extractPdfText', {'bytes': pdfBytes});
    } catch (_) {
      return null;
    }
  }
}
