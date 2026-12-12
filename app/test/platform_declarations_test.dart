import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The permissions the app declares, read from the files that ship. The same
/// lists are enforced by `tool/ci_checks.sh`; this keeps the failure next to
/// the other tests.
void main() {
  String stripComments(String xml) =>
      xml.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

  group('AndroidManifest.xml', () {
    final String manifest = stripComments(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );

    test('declares exactly the permissions the features need', () {
      final Set<String> declared = RegExp(
        r'<uses-permission[^>]*android:name="([^"]+)"',
      ).allMatches(manifest).map((RegExpMatch m) => m.group(1)!).toSet();
      expect(declared, <String>{
        'android.permission.INTERNET',
        'android.permission.CAMERA',
        'android.permission.RECORD_AUDIO',
        'android.permission.MODIFY_AUDIO_SETTINGS',
        'android.permission.ACCESS_FINE_LOCATION',
        'android.permission.ACCESS_COARSE_LOCATION',
      });
    });

    test('never requires the hardware those permissions imply', () {
      final Map<String, String> features = <String, String>{
        for (final RegExpMatch m in RegExp(
          r'<uses-feature\b[^>]*>',
        ).allMatches(manifest))
          RegExp(r'android:name="([^"]+)"').firstMatch(m.group(0)!)!.group(1)!:
              RegExp(r'android:required="([^"]+)"')
                  .firstMatch(m.group(0)!)
                  ?.group(1) ??
              'true',
      };
      expect(features.keys.toSet(), <String>{
        'android.hardware.camera',
        'android.hardware.camera.autofocus',
        'android.hardware.microphone',
        'android.hardware.location',
        'android.hardware.location.gps',
        'android.hardware.location.network',
      });
      expect(features.values.toSet(), <String>{'false'});
    });
  });

  group('Info.plist', () {
    final String plist = File('ios/Runner/Info.plist').readAsStringSync();
    final Set<String> keys = RegExp(r'<key>([^<]+)</key>')
        .allMatches(plist)
        .map((RegExpMatch m) => m.group(1)!)
        .toSet();

    test('has a usage description for each of the three, and no other', () {
      expect(
        keys.where((String k) => k.endsWith('UsageDescription')).toSet(),
        <String>{
          'NSCameraUsageDescription',
          'NSMicrophoneUsageDescription',
          'NSLocationWhenInUseUsageDescription',
        },
      );
    });

    test('each description is a sentence about the feature', () {
      for (final String key in <String>[
        'NSCameraUsageDescription',
        'NSMicrophoneUsageDescription',
        'NSLocationWhenInUseUsageDescription',
      ]) {
        final String? text = RegExp(
          '<key>$key</key>\\s*<string>([^<]*)</string>',
        ).firstMatch(plist)?.group(1);
        expect(text, isNotNull, reason: key);
        expect(text!.length, greaterThan(40), reason: key);
        expect(text.endsWith('.'), isTrue, reason: key);
      }
    });

    test('has none of the keys Apple rejects with the browser entitlement', () {
      expect(
        keys.intersection(<String>{
          'NSPhotoLibraryUsageDescription',
          'NSLocationAlwaysUsageDescription',
          'NSLocationAlwaysAndWhenInUseUsageDescription',
          'NSHomeKitUsageDescription',
          'NSBluetoothAlwaysUsageDescription',
          'NSHealthShareUsageDescription',
          'NSHealthUpdateUsageDescription',
        }),
        isEmpty,
      );
    });
  });
}
