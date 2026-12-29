import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/test_app.dart';

/// The native erase behind private tabs, on the device's real cookie store.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('erasing a site removes its cookie and no one else\'s', (
    WidgetTester tester,
  ) async {
    final PlatformServices platform = await LiveApp.platformServices();
    final CookieManager cookies = CookieManager.instance();
    final WebUri gone = WebUri('https://private.example/');
    final WebUri kept = WebUri('https://other.test/');
    for (final WebUri url in <WebUri>[gone, kept]) {
      await cookies.setCookie(url: url, name: 'session', value: 'ok');
    }
    expect(await cookies.getCookie(url: gone, name: 'session'), isNotNull);

    await platform.engine.clearIncognitoData(<String>{'private.example'});

    expect(await cookies.getCookie(url: gone, name: 'session'), isNull);
    expect(await cookies.getCookie(url: kept, name: 'session'), isNotNull);
    await cookies.deleteAllCookies();
  });
}
