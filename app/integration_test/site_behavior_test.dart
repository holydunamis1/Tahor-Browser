import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// JavaScript on or off and the mobile or desktop version, per site, on a real
/// web view. The fixture page puts what it saw in its title: `js <layout width> <desktop>`, or "Static" when JavaScript did not run.
///
/// Every page here is plain http on the loopback, so these tests also show
/// that HTTPS-only mode (on by default) leaves such addresses alone.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const String host = '127.0.0.1';
  late FixtureServer server;
  late PlatformServices platform;

  setUpAll(() async {
    server = await FixtureServer.start();
    platform = await LiveApp.platformServices();
  });

  tearDownAll(() => server.close());

  setUp(() => LiveApp.resetStorage(platform));

  /// What the page reported for the page with query [query] ("-" for none),
  /// or null while it has not reported (JavaScript off, still loading, or a
  /// title left from another page).
  ({int width, bool desktop})? reported(
    TabsProvider tabs, [
    String query = '-',
  ]) {
    final String? title = tabs.activeTab.title;
    if (title == null ||
        !title.startsWith('js ') ||
        tabs.value.activeRuntime.isLoading) {
      return null;
    }
    final List<String> parts = title.split(' ');
    if (parts.length != 4 || parts[3] != query) {
      return null;
    }
    return (width: int.parse(parts[1]), desktop: parts[2] == 'true');
  }

  Future<void> setSite(LiveApp app, SiteSetting Function(SiteSetting) change) =>
      app.deps.siteSettings.update(host, change);

  testWidgets('JavaScript can be turned off for a site and back on', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate(server.uri('/behavior').toString());
      await pumpUntil(
        tester,
        () => reported(tabs) != null,
        what: 'the page to run its script',
      );

      await setSite(app, (SiteSetting s) => s.copyWith(jsEnabled: false));
      await pumpUntil(
        tester,
        () =>
            tabs.activeTab.title == 'Static' &&
            !tabs.value.activeRuntime.isLoading,
        what: 'the page to reload without JavaScript',
      );

      await setSite(app, (SiteSetting s) => s.copyWith(jsEnabled: true));
      await pumpUntil(
        tester,
        () => reported(tabs) != null,
        what: 'the script to run again',
      );
    } finally {
      await setSite(app, (SiteSetting s) => s.copyWith(jsEnabled: true));
    }
    await app.shutDown(tester);
  });

  testWidgets('a site can be shown as desktop, and the choice is remembered', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate(server.uri('/behavior').toString());
      await pumpUntil(
        tester,
        () => reported(tabs) != null,
        what: 'the mobile page',
      );
      final ({int width, bool desktop}) mobile = reported(tabs)!;
      expect(mobile.desktop, isFalse);
      expect(mobile.width, lessThan(700));

      await setSite(app, (SiteSetting s) => s.copyWith(desktopMode: true));
      await pumpUntil(
        tester,
        () => reported(tabs)?.desktop == true,
        what: 'the page to reload as desktop',
      );
      expect(reported(tabs)!.width, inInclusiveRange(900, 1100));

      // A new navigation to the same site starts as desktop: the choice is
      // remembered for the site, not for the page.
      tabs.navigate(server.uri('/behavior?again=1').toString());
      await pumpUntil(
        tester,
        () => reported(tabs, '?again=1')?.desktop == true,
        what: 'the next page to be desktop at once',
      );
      expect(reported(tabs, '?again=1')!.width, inInclusiveRange(900, 1100));

      await setSite(app, (SiteSetting s) => s.copyWith(desktopMode: false));
      await pumpUntil(
        tester,
        () => reported(tabs, '?again=1')?.desktop == false,
        what: 'the page to reload as mobile',
      );
      expect(reported(tabs, '?again=1')!.width, lessThan(700));
    } finally {
      await setSite(app, (SiteSetting s) => s.copyWith(desktopMode: false));
    }
    await app.shutDown(tester);
  });
}
