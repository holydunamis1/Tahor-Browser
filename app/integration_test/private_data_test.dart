import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/models/tab_model.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// What private tabs leave behind, on the device's real stores.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FixtureServer server;
  late PlatformServices platform;
  final CookieManager cookies = CookieManager.instance();

  setUpAll(() async {
    server = await FixtureServer.start();
    platform = await LiveApp.platformServices();
  });
  setUp(() => LiveApp.resetStorage(platform));
  tearDown(() => cookies.deleteAllCookies());

  testWidgets('erasing a site removes its cookie and no one else\'s', (
    WidgetTester tester,
  ) async {
    final WebUri gone = WebUri('https://private.example/');
    final WebUri kept = WebUri('https://other.test/');
    for (final WebUri url in <WebUri>[gone, kept]) {
      await cookies.setCookie(url: url, name: 'session', value: 'ok');
    }
    expect(await cookies.getCookie(url: gone, name: 'session'), isNotNull);

    await platform.engine.clearIncognitoData(<String>{'private.example'});

    expect(await cookies.getCookie(url: gone, name: 'session'), isNull);
    expect(await cookies.getCookie(url: kept, name: 'session'), isNotNull);
  });

  testWidgets('a site\'s local storage goes where the web view can erase it', (
    WidgetTester tester,
  ) async {
    Future<Object?> onPage(String script) async {
      bool loaded = false;
      final HeadlessInAppWebView view = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(url: WebUri.uri(server.uri('/a'))),
        onLoadStop: (_, _) => loaded = true,
      );
      await view.run();
      await pumpUntil(tester, () => loaded, what: 'the headless page');
      final Object? result = await view.webViewController!.evaluateJavascript(
        source: script,
      );
      await view.dispose();
      return result;
    }

    const String read = "localStorage.getItem('left')";
    await onPage("localStorage.setItem('left', 'behind')");
    expect(await onPage(read), 'behind');

    // True when this web view can erase everything a site stored.
    final bool? full = await const MethodChannel('tahorbrowser/private_data')
        .invokeMethod<bool>('clear', server.uri('/a').host);
    final Object? after = await onPage(read);
    debugPrint('PRIVATE-ERASE full=$full local storage after=$after');

    if (full ?? false) {
      expect(after, isNull);
    } else {
      // The documented limit of an older web view (D-145).
      expect(after, 'behind');
      await onPage('localStorage.clear()');
    }
  });

  testWidgets('a private visit is erased at the next start', (
    WidgetTester tester,
  ) async {
    final Uri page = server.uri('/a');
    final WebUri url = WebUri.uri(page);
    LiveApp app = await LiveApp.launch(tester, platform: platform);
    app.deps.tabs.openTab(url: page, isIncognito: true);
    await pumpUntil(
      tester,
      () => app.deps.tabs.value.activeTab.title == 'Page A',
      what: 'the private page',
    );
    await cookies.setCookie(url: url, name: 'private', value: 'visit');
    await pumpFor(tester, const Duration(seconds: 1));
    // Closed with the private tab still open, as when the app is killed.
    await app.goToBackground();
    await app.shutDown(tester);
    expect(await cookies.getCookie(url: url, name: 'private'), isNotNull);

    app = await LiveApp.launch(tester, platform: platform);
    try {
      expect(await cookies.getCookie(url: url, name: 'private'), isNull);
      expect(
        app.deps.tabs.value.tabs.where((TabModel t) => t.isIncognito),
        isEmpty,
      );
    } finally {
      await app.shutDown(tester);
    }
  });
}
