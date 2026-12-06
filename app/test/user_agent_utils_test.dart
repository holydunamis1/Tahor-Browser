import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/utils/user_agent_utils.dart';

void main() {
  // What an Android WebView sends: the device, the `wv` marker, a Version
  // token and a full Chrome version.
  const String androidWebView =
      'Mozilla/5.0 (Linux; Android 14; Pixel 7 Build/UP1A.231105.001; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
      'Chrome/120.0.6099.230 Mobile Safari/537.36';

  group('desktopUserAgent', () {
    test('is Chrome\'s desktop string for the same major version', () {
      expect(
        desktopUserAgent(androidWebView),
        'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like '
        'Gecko) Chrome/120.0.0.0 Safari/537.36',
      );
    });

    test('carries nothing of the device', () {
      final String ua = desktopUserAgent(androidWebView);
      expect(ua, isNot(contains('Pixel')));
      expect(ua, isNot(contains('Android')));
      expect(ua, isNot(contains('wv')));
      expect(ua, isNot(contains('Mobile')));
      expect(ua, isNot(contains('Version/')));
    });

    test('follows the web view\'s Chrome version', () {
      expect(
        desktopUserAgent(
          'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36',
        ),
        contains('Chrome/143.0.0.0'),
      );
      expect(
        desktopUserAgent(
          'Mozilla/5.0 (Linux; Android 11; sdk_gphone Build/RSR1; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/83.0.4103.106 Mobile Safari/537.36',
        ),
        contains('Chrome/83.0.0.0'),
      );
    });

    test('a web view that is not Chrome-based is left as it is', () {
      const String other = 'Mozilla/5.0 (Something) Gecko/20100101';
      expect(desktopUserAgent(other), other);
      expect(desktopUserAgent(''), '');
    });
  });

  group('chromeMajorVersion', () {
    test('reads the major version', () {
      expect(chromeMajorVersion(androidWebView), '120');
    });

    test('is null when there is none', () {
      expect(chromeMajorVersion('Mozilla/5.0'), isNull);
    });

    test('does not mistake another token for Chrome', () {
      expect(chromeMajorVersion('Mozilla/5.0 Chromium/99.0 Safari/1'), isNull);
    });
  });

  group('keepsOwnUserAgent', () {
    test('is true for Google\'s sign-in host in any case', () {
      expect(keepsOwnUserAgent('accounts.google.com'), isTrue);
      expect(keepsOwnUserAgent('Accounts.Google.com'), isTrue);
    });

    test('is false for other hosts, including other Google ones', () {
      expect(keepsOwnUserAgent('www.google.com'), isFalse);
      expect(keepsOwnUserAgent('example.com'), isFalse);
      expect(keepsOwnUserAgent('accounts.google.com.evil.net'), isFalse);
    });
  });
}
