import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_pulse/core/config/build_config.dart';
import 'package:portfolio_pulse/core/security/native_bridge.dart';
import 'package:portfolio_pulse/data/sync/google_drive_sync_service.dart'
    show kGoogleDriveSupportedBuild;
import 'package:portfolio_pulse/features/settings/settings_and_sync_screen.dart';

void main() {
  group('Cross-platform SAF URI shared vector suite (Dart <-> Kotlin parity)', () {
    test('NativeBridge.isValidSafUri matches every vector in test/fixtures/saf_uri_vectors.json', () {
      final raw = File('test/fixtures/saf_uri_vectors.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final packageName = decoded['packageName'] as String;
      final vectors = (decoded['vectors'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(vectors, isNotEmpty);

      for (final v in vectors) {
        final label = v['label'] as String;
        final uri = v['uri'] as String;
        final expected = v['valid'] as bool;
        expect(
          NativeBridge.isValidSafUri(uri, packageName: packageName),
          expected,
          reason: 'Vector failed ($label): $uri',
        );
      }
    });
  });

  group('Build & CI Gate invariants (FOSS unification & iOS Info.plist URL schemes)', () {
    test('FOSS_BUILD detection is unified across settings and updater', () {
      expect(SettingsAndSyncScreen.isFossBuild, kIsFossBuild);
      if (!kGoogleDriveSupportedBuild) {
        expect(kIsFossBuild, isTrue);
      }
    });

    test('iOS xcconfig + Info.plist never expand CFBundleURLSchemes to an empty string', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('<key>GIDClientID</key>'));
      expect(plist, contains('<key>CFBundleURLTypes</key>'));
      expect(plist, contains('<string>\$(REVERSED_GID_CLIENT_ID)</string>'));

      final schemeRegex = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*$');
      for (final configPath in [
        'ios/Flutter/Debug.xcconfig',
        'ios/Flutter/Release.xcconfig',
      ]) {
        final content = File(configPath).readAsStringSync();
        final match = RegExp(
          r'^\s*REVERSED_GID_CLIENT_ID\s*=\s*(.*)$',
          multiLine: true,
        ).firstMatch(content);
        expect(match, isNotNull, reason: '$configPath must define REVERSED_GID_CLIENT_ID');
        final value = match!.group(1)!.trim();
        expect(
          value,
          isNotEmpty,
          reason: '$configPath must not leave REVERSED_GID_CLIENT_ID empty (breaks Info.plist CFBundleURLSchemes)',
        );
        expect(
          schemeRegex.hasMatch(value),
          isTrue,
          reason: '$configPath REVERSED_GID_CLIENT_ID ("$value") must be a valid RFC-3986 URL scheme',
        );
      }
    });
  });
}
