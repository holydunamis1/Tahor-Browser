import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// Links from other apps, through the real `tahorbrowser/links` channel into
/// the real app and a real web view. The message is the one the native side
/// sends, so the Kotlin that reads the launch intent at start-up runs here
/// (and answers that there was none); an Android view intent itself, and the
/// iPhone side, are not started from a test.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FixtureServer server;
  late PlatformServices platform;

  setUpAll(() async {
    server = await FixtureServer.start();
    platform = await LiveApp.platformServices();
  });

  tearDownAll(() => server.close());

  setUp(() => LiveApp.resetStorage(platform));

  /// What the native side does when another app opens a link.
  Future<void> fromAnotherApp(WidgetTester tester, String link) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'tahorbrowser/links',
      const StandardMethodCodec().encodeMethodCall(MethodCall('link', link)),
      (_) {},
    );
  }

  Future<void> load(WidgetTester tester, TabsProvider tabs, String path) async {
    tabs.navigate(server.uri(path).toString());
    await pumpUntil(
      tester,
      () =>
          tabs.activeTab.url == server.uri(path).toString() &&
          !tabs.value.activeRuntime.isLoading &&
          (tabs.activeTab.title ?? '').isNotEmpty,
      what: '$path to load',
    );
  }

  testWidgets('a link opens in a new tab and the page loads', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      await load(tester, tabs, '/a');
      await fromAnotherApp(tester, server.uri('/b').toString());
      await pumpUntil(
        tester,
        () => tabs.value.tabs.length == 2 && tabs.activeTab.title == 'Page B',
        what: () =>
            'the link to open as a tab; tabs: ${tabs.value.tabs.map((t) => '${t.url}|${t.title}')}',
      );
      expect(tabs.value.tabs.first.title, 'Page A');
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('on the start page the link takes the empty tab', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      expect(tabs.value.tabs, hasLength(1));
      await fromAnotherApp(tester, server.uri('/b').toString());
      await pumpUntil(
        tester,
        () => tabs.activeTab.title == 'Page B',
        what: 'the link to load in the start page tab',
      );
      expect(tabs.value.tabs, hasLength(1));
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('links that are not web pages are ignored', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      await load(tester, tabs, '/a');
      for (final String link in <String>[
        'javascript:document.title="x"',
        'file:///data/local/tmp/x',
        'content://media/external/file/1',
      ]) {
        await fromAnotherApp(tester, link);
      }
      await pumpFor(tester, const Duration(seconds: 2));
      expect(tabs.value.tabs, hasLength(1));
      expect(tabs.activeTab.title, 'Page A');
    } finally {
      await app.shutDown(tester);
    }
  });
}
