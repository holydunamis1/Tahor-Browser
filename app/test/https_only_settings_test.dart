import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/models/app_settings.dart';

void main() {
  group('httpsOnly', () {
    test('is on by default', () {
      expect(const AppSettings().httpsOnly, isTrue);
    });

    test('a value saved before the setting existed reads as on', () {
      final AppSettings old = AppSettings.fromJson(<String, Object?>{
        'v': 1,
        'themeMode': 'dark',
        'adblockEnabled': false,
      });
      expect(old.httpsOnly, isTrue);
      expect(old.themeMode, AppThemeMode.dark);
      expect(old.adblockEnabled, isFalse);
    });

    test('a saved off stays off', () {
      final AppSettings s = AppSettings.fromJson(<String, Object?>{
        'v': 1,
        'httpsOnly': false,
      });
      expect(s.httpsOnly, isFalse);
    });

    test('a value of the wrong type becomes the default', () {
      expect(
        AppSettings.fromJson(<String, Object?>{'httpsOnly': 'no'}).httpsOnly,
        isTrue,
      );
    });

    test('survives a round trip', () {
      final AppSettings off = const AppSettings().copyWith(httpsOnly: false);
      expect(AppSettings.fromJson(off.toJson()).httpsOnly, isFalse);
      expect(AppSettings.fromJson(off.toJson()), off);
    });

    test('takes part in equality', () {
      expect(const AppSettings(), isNot(const AppSettings(httpsOnly: false)));
      expect(
        const AppSettings().hashCode,
        isNot(const AppSettings(httpsOnly: false).hashCode),
      );
    });

    test('changing it leaves the other settings alone', () {
      final AppSettings s = const AppSettings(
        themeMode: AppThemeMode.light,
        adblockEnabled: false,
      ).copyWith(httpsOnly: false);
      expect(s.themeMode, AppThemeMode.light);
      expect(s.adblockEnabled, isFalse);
      expect(s.httpsOnly, isFalse);
    });
  });
}
