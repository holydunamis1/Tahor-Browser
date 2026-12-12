import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// What a page can ask of the browser, answered on a real web view. Alerts,
/// confirms, prompts, `target=_blank` links and certificate errors are in
/// `dialogs_windows_test.dart`; find in page, history and long press are in
/// `page_tools_test.dart`. This adds `window.open` from a script and the
/// full-screen request.
///
/// Not run here: a file input and `window.print()` open the system's own
/// screens (the file picker and the print preview), which cover the app and
/// cannot be closed from a test (D-132).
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

  String describe(TabsProvider tabs) => tabs.value.tabs
      .map(
        (t) =>
            '${t.id}[${t.url}|${t.title}|active=${t.id == tabs.activeTab.id}]',
      )
      .join(', ');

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
    await pumpFor(tester, const Duration(seconds: 1));
  }

  testWidgets('window.open from a tap opens the page as a tab', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      await load(tester, tabs, '/script-open');
      await tester.tapAt(tester.getCenter(find.byType(InAppWebView).first));
      // What the tab list looked like, each time it changed, for the failure
      // message: a lost window shows up as a tab that appears and goes.
      final List<String> timeline = <String>[];
      final Stopwatch clock = Stopwatch()..start();
      String last = '';
      bool opened = false;
      while (clock.elapsed < const Duration(seconds: 30) && !opened) {
        await tester.pump(const Duration(milliseconds: 100));
        final String now = describe(tabs);
        if (now != last) {
          last = now;
          timeline.add('${clock.elapsedMilliseconds}ms $now');
        }
        opened =
            tabs.value.tabs.length == 2 && tabs.activeTab.title == 'Page A';
      }
      if (!opened) {
        for (final String line in timeline) {
          // ignore: avoid_print
          print('error: window-diag $line');
        }
        // ignore: avoid_print
        print('error: window-diag requested ${server.requested}');
        for (final t in tabs.value.tabs.skip(1)) {
          final Object? shown = await app.deps.engine.evaluate(
            t.id,
            'location.href + " | " + document.title + " | " + document.readyState',
          );
          // ignore: avoid_print
          print('error: window-diag view of ${t.id} shows $shown');
        }
      }
      expect(opened, isTrue, reason: 'the new window loaded its page');
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('window.open without a tap is refused', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      await load(tester, tabs, '/a');
      await app.deps.engine.evaluate(tabs.activeTab.id, 'window.open("/b"); 1');
      await pumpFor(tester, const Duration(seconds: 3));
      expect(tabs.value.tabs.length, 1);
      expect(server.requested, isNot(contains('/b')));
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a full-screen request takes the screen and gives it back', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      await load(tester, tabs, '/fullscreen');
      expect(platform.fullscreen.isFullscreen, isFalse);
      await tester.tapAt(tester.getCenter(find.byType(InAppWebView).first));
      await pumpUntil(
        tester,
        () => platform.fullscreen.isFullscreen,
        what: 'the page to go full screen',
      );
      await app.deps.engine.evaluate(
        tabs.activeTab.id,
        'document.exitFullscreen(); 1',
      );
      await pumpUntil(
        tester,
        () => !platform.fullscreen.isFullscreen,
        what: 'the screen to come back',
      );
    } finally {
      await app.shutDown(tester);
    }
  });
}
