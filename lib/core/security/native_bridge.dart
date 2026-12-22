import 'dart:io';
import 'package:flutter/services.dart';
import '../logging/app_logger.dart';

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
    } catch (e) {
      AppLogger.warn('NativeBridge', 'setShakeDetectorEnabled failed', e);
    }
  }

  static Future<void> setFlagSecure(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setFlagSecure', {'enabled': enabled});
    } catch (e) {
      AppLogger.warn('NativeBridge', 'setFlagSecure failed', e);
    }
  }

  static Future<void> updateHomeWidget({
    required String name,
    required String wealth,
    required String perf,
    required String updated,
    String daily = '',
    List<double> sparkline = const [],
    bool discreet = false,
    bool? isPerfNegative,
    bool? isDailyNegative,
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
        'perfNegative': ?isPerfNegative,
        'dailyNegative': ?isDailyNegative,
      });
    } catch (e) {
      AppLogger.warn('NativeBridge', 'updateHomeWidget failed', e);
    }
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
    } catch (e) {
      AppLogger.warn('NativeBridge', 'showLocalNotification failed', e);
    }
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

  /// Opens Android Storage Access Framework (SAF) document picker with persistent
  /// read/write URI permission (works with Syncthing, Nextcloud, Drive, Proton Drive, etc.
  /// without needing any OAuth scope!).
  static Future<({String uri, String name, Uint8List bytes})?> openSafDocument() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('openSafDocument');
      if (res == null) return null;
      final uri = res['uri'] as String?;
      final name = res['name'] as String? ?? 'portfolio.portfolio';
      final bytes = res['bytes'] as Uint8List?;
      if (uri == null || bytes == null) return null;
      return (uri: uri, name: name, bytes: bytes);
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> readSafUri(String uri) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('readSafUri', {'uri': uri});
    } catch (e) {
      AppLogger.error('NativeBridge', 'readSafUri failed', e);
      rethrow;
    }
  }

  static Future<bool> writeSafUri(String uri, Uint8List bytes) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('writeSafUri', {
        'uri': uri,
        'bytes': bytes,
      });
      return ok ?? false;
    } catch (e) {
      AppLogger.error('NativeBridge', 'writeSafUri failed', e);
      rethrow;
    }
  }

  static Future<void> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('scheduleBackgroundAlerts', {
        'alertsJson': alertsJson,
        'dcaJson': dcaJson,
        'lang': lang,
      });
    } catch (e) {
      AppLogger.warn('NativeBridge', 'scheduleBackgroundAlerts failed', e);
    }
  }
}
