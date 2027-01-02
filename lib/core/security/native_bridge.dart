import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import '../logging/app_logger.dart';

/// Injectable interface abstracting native OS capabilities & feature availability
/// so controllers, settings, and sync services never depend directly on static
/// `Platform.isAndroid` / `MethodChannel` calls and never silently fake unsupported toggles.
abstract interface class PlatformBridge {
  bool get supportsScreenshotProtection;
  bool get supportsShakeToDiscreet;
  bool get supportsLocalNotifications;
  bool get supportsBackgroundAlerts;
  bool get supportsHomeWidget;
  bool get supportsSaf;
  bool get supportsApkInstall;
  bool get supportsBackupExclusion;

  bool get shouldDispatchHomeWidgetUpdate;
  bool get shouldDispatchHomeWidgetClear;

  void registerShakeListener(VoidCallback? callback);
  Future<bool> setShakeDetectorEnabled(bool enabled);
  Future<bool> setFlagSecure(bool enabled);

  Future<bool> updateHomeWidget({
    required String name,
    required String wealth,
    required String perf,
    required String updated,
    String daily = '',
    List<double> sparkline = const [],
    bool discreet = false,
    bool? isPerfNegative,
    bool? isDailyNegative,
  });

  Future<bool> clearHomeWidget();

  Future<bool> hasNotificationPermission();
  Future<bool> requestNotificationPermission();

  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String lang = '',
  });

  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  });

  Future<bool> isIosGoogleSignInConfigured();
  Future<String> getDeviceAbi();
  Future<bool> verifyApkMatchesInstalledSignature(
    String filePath, {
    String? expectedCertSha256,
  });
  Future<void> installApk(String filePath, {String? expectedCertSha256});
  Future<String?> getAppVersion();
  Future<String?> extractPdfText(Uint8List pdfBytes);
  Future<({String uri, String name, Uint8List bytes})?> openSafDocument();
  Future<Uint8List?> readSafUri(String uri);
  Future<bool> writeSafUri(String uri, Uint8List bytes);
  Future<bool> excludeFromBackup(String path);
}

/// Default [PlatformBridge] backed by the `com.portfoliopulse/native` MethodChannel.
class MethodChannelPlatformBridge implements PlatformBridge {
  static const MethodChannel _channel = MethodChannel('com.portfoliopulse/native');
  VoidCallback? _onShakeCallback;
  bool _handlerRegistered = false;

  MethodChannelPlatformBridge();

  @override
  bool get supportsScreenshotProtection => Platform.isAndroid || Platform.isIOS;

  @override
  bool get supportsShakeToDiscreet => Platform.isAndroid;

  @override
  bool get supportsLocalNotifications => Platform.isAndroid;

  @override
  bool get supportsBackgroundAlerts => Platform.isAndroid;

  @override
  bool get supportsHomeWidget => Platform.isAndroid;

  @override
  bool get supportsSaf => Platform.isAndroid;

  @override
  bool get supportsApkInstall => Platform.isAndroid;

  @override
  bool get supportsBackupExclusion => Platform.isIOS;

  @override
  bool get shouldDispatchHomeWidgetUpdate =>
      supportsHomeWidget || NativeBridge.debugOnUpdateHomeWidget != null;

  @override
  bool get shouldDispatchHomeWidgetClear =>
      supportsHomeWidget || NativeBridge.debugOnClearHomeWidget != null;

  @override
  void registerShakeListener(VoidCallback? callback) {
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

  @override
  Future<bool> setShakeDetectorEnabled(bool enabled) async {
    if (!supportsShakeToDiscreet) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'setShakeDetectorEnabled',
        {'enabled': enabled},
      );
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'setShakeDetectorEnabled failed', e);
      return false;
    }
  }

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    if (!supportsScreenshotProtection) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'setFlagSecure',
        {'enabled': enabled},
      );
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'setFlagSecure failed', e);
      return false;
    }
  }

  @override
  Future<bool> updateHomeWidget({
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
    if (NativeBridge.debugOnUpdateHomeWidget != null) {
      NativeBridge.debugOnUpdateHomeWidget!(
        name: name,
        wealth: wealth,
        perf: perf,
        daily: daily,
        discreet: discreet,
      );
      return true;
    }
    if (!supportsHomeWidget) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('updateHomeWidget', {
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
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'updateHomeWidget failed', e);
      return false;
    }
  }

  @override
  Future<bool> clearHomeWidget() async {
    if (NativeBridge.debugOnClearHomeWidget != null) {
      NativeBridge.debugOnClearHomeWidget!();
      return true;
    }
    if (!supportsHomeWidget) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('clearHomeWidget');
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'clearHomeWidget failed', e);
      return false;
    }
  }

  @override
  Future<bool> hasNotificationPermission() async {
    if (!supportsLocalNotifications) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('hasNotificationPermission');
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'hasNotificationPermission failed', e);
      return false;
    }
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (!supportsLocalNotifications) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('requestNotificationPermission');
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'requestNotificationPermission failed', e);
      return false;
    }
  }

  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String lang = '',
  }) async {
    if (!supportsLocalNotifications) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('showLocalNotification', {
        'id': id,
        'title': title,
        'body': body,
        'lang': lang,
      });
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'showLocalNotification failed', e);
      return false;
    }
  }

  @override
  Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) async {
    if (NativeBridge.debugOnScheduleBackgroundAlerts != null) {
      NativeBridge.debugOnScheduleBackgroundAlerts!(
        alertsJson: alertsJson,
        dcaJson: dcaJson,
        lang: lang,
      );
      return true;
    }
    if (!supportsBackgroundAlerts) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('scheduleBackgroundAlerts', {
        'alertsJson': alertsJson,
        'dcaJson': dcaJson,
        'lang': lang,
        'requestPermission': requestPermission,
      });
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'scheduleBackgroundAlerts failed', e);
      return false;
    }
  }

  @override
  Future<bool> isIosGoogleSignInConfigured() async {
    if (!Platform.isIOS) return Platform.isAndroid;
    try {
      final ok = await _channel.invokeMethod<bool>('isGoogleSignInConfigured');
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'isIosGoogleSignInConfigured check failed', e);
      return false;
    }
  }

  @override
  Future<String> getDeviceAbi() async {
    if (!Platform.isAndroid) return 'universal';
    try {
      final abi = await _channel.invokeMethod<String>('getDeviceAbi');
      return abi ?? 'arm64-v8a';
    } catch (_) {
      return 'arm64-v8a';
    }
  }

  @override
  Future<bool> verifyApkMatchesInstalledSignature(
    String filePath, {
    String? expectedCertSha256,
  }) async {
    if (!supportsApkInstall) return false;
    final args = <String, dynamic>{'path': filePath};
    if (expectedCertSha256 != null && expectedCertSha256.isNotEmpty) {
      args['expectedCertSha256'] = expectedCertSha256;
    }
    final ok = await _channel.invokeMethod<bool>(
      'verifyApkMatchesInstalledSignature',
      args,
    );
    return ok == true;
  }

  @override
  Future<void> installApk(String filePath, {String? expectedCertSha256}) async {
    if (!supportsApkInstall) {
      throw UnsupportedError('L\'installation APK directe est disponible sur Android.');
    }
    final args = <String, dynamic>{'path': filePath};
    if (expectedCertSha256 != null && expectedCertSha256.isNotEmpty) {
      args['expectedCertSha256'] = expectedCertSha256;
    }
    await _channel.invokeMethod('installApk', args);
  }

  @override
  Future<String?> getAppVersion() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getAppVersion');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> extractPdfText(Uint8List pdfBytes) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('extractPdfText', {'bytes': pdfBytes});
    } catch (_) {
      return null;
    }
  }

  @override
  Future<({String uri, String name, Uint8List bytes})?> openSafDocument() async {
    if (!supportsSaf) return null;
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

  @override
  Future<Uint8List?> readSafUri(String uri) async {
    if (!NativeBridge.isValidSafUri(uri)) {
      throw ArgumentError.value(uri, 'uri', 'Only external content:// SAF URIs are permitted');
    }
    if (!supportsSaf) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('readSafUri', {'uri': uri});
    } catch (e) {
      AppLogger.error('NativeBridge', 'readSafUri failed', e);
      rethrow;
    }
  }

  @override
  Future<bool> writeSafUri(String uri, Uint8List bytes) async {
    if (!NativeBridge.isValidSafUri(uri)) {
      throw ArgumentError.value(uri, 'uri', 'Only external content:// SAF URIs are permitted');
    }
    if (!supportsSaf) return false;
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

  @override
  Future<bool> excludeFromBackup(String path) async {
    if (!supportsBackupExclusion) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('excludeFromBackup', {
        'path': path,
        'excluded': true,
      });
      return ok ?? false;
    } catch (e) {
      AppLogger.warn('NativeBridge', 'excludeFromBackup failed', e);
      return false;
    }
  }
}

/// Static convenience facade delegating to [bridge] ([MethodChannelPlatformBridge]).
/// New services and controllers should depend on [PlatformBridge] via DI rather than
/// calling static methods directly.
class NativeBridge {
  static PlatformBridge bridge = MethodChannelPlatformBridge();

  @visibleForTesting
  static void Function({
    required String name,
    required String wealth,
    required String perf,
    required String daily,
    required bool discreet,
  })? debugOnUpdateHomeWidget;

  @visibleForTesting
  static VoidCallback? debugOnClearHomeWidget;

  @visibleForTesting
  static void Function({
    required String alertsJson,
    required String dcaJson,
    required String lang,
  })? debugOnScheduleBackgroundAlerts;

  static bool get supportsScreenshotProtection => bridge.supportsScreenshotProtection;
  static bool get supportsShakeToDiscreet => bridge.supportsShakeToDiscreet;
  static bool get supportsLocalNotifications => bridge.supportsLocalNotifications;
  static bool get supportsBackgroundAlerts => bridge.supportsBackgroundAlerts;
  static bool get supportsHomeWidget => bridge.supportsHomeWidget;
  static bool get supportsSaf => bridge.supportsSaf;

  static void registerShakeListener(VoidCallback? callback) =>
      bridge.registerShakeListener(callback);

  static Future<bool> setShakeDetectorEnabled(bool enabled) =>
      bridge.setShakeDetectorEnabled(enabled);

  static Future<bool> setFlagSecure(bool enabled) => bridge.setFlagSecure(enabled);

  static bool get shouldDispatchHomeWidgetUpdate => bridge.shouldDispatchHomeWidgetUpdate;

  static bool get shouldDispatchHomeWidgetClear => bridge.shouldDispatchHomeWidgetClear;

  static Future<bool> updateHomeWidget({
    required String name,
    required String wealth,
    required String perf,
    required String updated,
    String daily = '',
    List<double> sparkline = const [],
    bool discreet = false,
    bool? isPerfNegative,
    bool? isDailyNegative,
  }) =>
      bridge.updateHomeWidget(
        name: name,
        wealth: wealth,
        perf: perf,
        updated: updated,
        daily: daily,
        sparkline: sparkline,
        discreet: discreet,
        isPerfNegative: isPerfNegative,
        isDailyNegative: isDailyNegative,
      );

  static Future<bool> clearHomeWidget() => bridge.clearHomeWidget();

  static Future<bool> hasNotificationPermission() => bridge.hasNotificationPermission();

  static Future<bool> requestNotificationPermission() => bridge.requestNotificationPermission();

  static Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String lang = '',
  }) =>
      bridge.showLocalNotification(id: id, title: title, body: body, lang: lang);

  static Future<String> getDeviceAbi() => bridge.getDeviceAbi();

  static Future<bool> verifyApkMatchesInstalledSignature(
    String filePath, {
    String? expectedCertSha256,
  }) =>
      bridge.verifyApkMatchesInstalledSignature(
        filePath,
        expectedCertSha256: expectedCertSha256,
      );

  static Future<void> installApk(String filePath, {String? expectedCertSha256}) =>
      bridge.installApk(filePath, expectedCertSha256: expectedCertSha256);

  static Future<String?> getAppVersion() => bridge.getAppVersion();

  static Future<String?> extractPdfText(Uint8List pdfBytes) => bridge.extractPdfText(pdfBytes);

  static Future<({String uri, String name, Uint8List bytes})?> openSafDocument() =>
      bridge.openSafDocument();

  static const String _androidPackageName = 'com.portfoliopulse.portfolio_pulse';

  static bool _hasUnsafeSafAuthorityChars(String authority) {
    if (authority.isEmpty) return true;
    for (final codeUnit in authority.codeUnits) {
      if (codeUnit < 0x21 || codeUnit > 0x7E) return true;
      switch (codeUnit) {
        case 0x40: // @
        case 0x25: // %
        case 0x5C: // \
        case 0x3A: // :
        case 0x2F: // /
        case 0x3F: // ?
        case 0x23: // #
          return true;
      }
    }
    return false;
  }

  /// Validates that [uri] is a well-formed external Android `content://` SAF URI.
  /// Mirrors Kotlin `SafUriValidator.isValidSafUriString` strictly: rejects non-`content`
  /// schemes, control characters, whitespace, percent-encoding / user-ID smuggling
  /// (`0@`, `0%40`, `0%2540`), explicit ports (`:`), backslashes (`\`), non-ASCII
  /// authority bytes, and this app's own provider namespace.
  static bool isValidSafUri(String uri, {String packageName = _androidPackageName}) {
    if (uri.isEmpty || uri != uri.trim()) return false;
    for (final codeUnit in uri.codeUnits) {
      if (codeUnit < 0x20 || codeUnit == 0x7F) return false;
    }
    const prefix = 'content://';
    if (!uri.startsWith(prefix)) return false;
    final rest = uri.substring(prefix.length);
    final delimIdx = rest.indexOf(RegExp(r'[/?#\\]'));
    if (delimIdx >= 0 && rest.codeUnitAt(delimIdx) == 0x5C) return false;
    final authority = delimIdx < 0 ? rest : rest.substring(0, delimIdx);
    if (_hasUnsafeSafAuthorityChars(authority)) return false;
    final lowerAuth = authority.toLowerCase();
    final lowerPkg = packageName.trim().toLowerCase();
    if (lowerPkg.isNotEmpty &&
        (lowerAuth == lowerPkg || lowerAuth.startsWith('$lowerPkg.'))) {
      return false;
    }
    return true;
  }

  static Future<Uint8List?> readSafUri(String uri) => bridge.readSafUri(uri);

  static Future<bool> writeSafUri(String uri, Uint8List bytes) => bridge.writeSafUri(uri, bytes);

  static Future<bool> scheduleBackgroundAlerts({
    required String alertsJson,
    required String dcaJson,
    String lang = '',
    bool requestPermission = false,
  }) =>
      bridge.scheduleBackgroundAlerts(
        alertsJson: alertsJson,
        dcaJson: dcaJson,
        lang: lang,
        requestPermission: requestPermission,
      );

  static Future<bool> isIosGoogleSignInConfigured() => bridge.isIosGoogleSignInConfigured();

  static Future<bool> excludeFromBackup(String path) => bridge.excludeFromBackup(path);
}
