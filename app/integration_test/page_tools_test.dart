import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/models/js_dialog.dart';
import 'package:tahorbrowser/core/models/permission_decision.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/engine_host_service.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// Records what a long press reported.
class HoldPresenter implements HostPresenter {
  @override
  Future<bool> askDownload(DownloadPrompt prompt) async => true;

  @override
  void showDownloadProgress(String id) {}

  final List<LongPressTarget> held = <LongPressTarget>[];

  @override
  void showPressMenu(LongPressTarget target) => held.add(target);

  @override
  Future<JsDialogResult?> showJsDialog({
    required JsDialogKind kind,
    required String host,
    required String message,
    required String? defaultValue,
    required bool offerPrevent,
  }) async => null;

  @override
  Future<PermissionDecision?> askPermission({
    required String host,
    required SitePermissionKind kind,
  }) async => null;

  @override
  void showPdf(Uri url) {}

  @override
  void pageRecovered() {}

  final List<(DownloadNotice, String?)> notices = <(DownloadNotice, String?)>[];

  @override
  void showDownloadNotice(DownloadNotice notice, {String? fileName}) =>
      notices.add((notice, fileName));

  /// What the person answers when asked whether a form may be sent again.
  bool resendAnswer = true;

  @override
  Future<bool> askResendForm({required String host, String? fileName}) async =>
      resendAnswer;
}

/// Find in page, the back/forward list and long press, on a real web view.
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

  Future<void> load(TabsProvider tabs, String path, WidgetTester tester) async {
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

  testWidgets('find in page counts the matches and moves between them', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    try {
      await load(app.deps.tabs, '/words', tester);
      app.deps.find.open();
      app.deps.find.search('cat');
      await pumpUntil(
        tester,
        () => app.deps.find.value.totalMatches == 3,
        what: 'three matches',
      );
      expect(app.deps.find.value.activeMatch, 0);
      app.deps.find.next();
      await pumpUntil(
        tester,
        () => app.deps.find.value.activeMatch == 1,
        what: 'the second match',
      );
      app.deps.find.close();
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a page that was visited is in History', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    try {
      await load(app.deps.tabs, '/a', tester);
      // History is on unless the person turns it off.
      await pumpUntil(
        tester,
        () => app.deps.history.value.any(
          (e) => e.url == server.uri('/a').toString() && e.title == 'Page A',
        ),
        what: 'Page A to be recorded',
      );
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('the history list jumps to an earlier page', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      await load(tabs, '/a', tester);
      await load(tabs, '/b', tester);
      final String tab = tabs.activeTab.id;
      final List<HistoryEntry> entries = await app.deps.engine.backForwardList(
        tab,
      );
      expect(entries.map((HistoryEntry e) => e.title), <String>[
        'Page A',
        'Page B',
      ]);
      expect(entries.last.isCurrent, isTrue);
      await app.deps.engine.goToIndex(tab, entries.first.index);
      await pumpUntil(
        tester,
        () => tabs.activeTab.title == 'Page A',
        what: 'the first page again',
      );
    } finally {
      await app.shutDown(tester);
    }
  });

  Future<LongPressTarget> hold(WidgetTester tester, String path) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final HoldPresenter presenter = HoldPresenter();
    try {
      await load(app.deps.tabs, path, tester);
      app.deps.engineHost.attachPresenter(presenter);
      // A press that lands while the emulator is still busy drawing the page
      // can be lost, so a press is repeated, a few times at most.
      for (int attempt = 0; attempt < 3 && presenter.held.isEmpty; attempt++) {
        await tester.longPressAt(
          tester.getCenter(find.byType(InAppWebView).first),
        );
        final DateTime end = DateTime.now().add(const Duration(seconds: 8));
        while (presenter.held.isEmpty && DateTime.now().isBefore(end)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      expect(presenter.held, isNotEmpty, reason: 'a long press on $path');
      return presenter.held.first;
    } finally {
      await app.shutDown(tester);
    }
  }

  testWidgets('Open in private tab opens the held link privately', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    try {
      await load(app.deps.tabs, '/hold-link', tester);
      final Finder row = find.text('Open in private tab');
      // As below: a press on a busy emulator can be lost.
      for (int attempt = 0; attempt < 3 && row.evaluate().isEmpty; attempt++) {
        await tester.longPressAt(
          tester.getCenter(find.byType(InAppWebView).first),
        );
        await pumpFor(tester, const Duration(seconds: 4));
      }
      await tester.tap(row);
      await pumpUntil(
        tester,
        () =>
            app.deps.tabs.activeTab.isIncognito &&
            app.deps.tabs.activeTab.url == server.uri('/a').toString() &&
            app.deps.tabs.activeTab.title == 'Page A',
        what: 'the link in a private tab',
      );
    } finally {
      await app.shutDown(tester);
    }
  });

  testWidgets('a held link reports its address', (WidgetTester tester) async {
    final LongPressTarget target = await hold(tester, '/hold-link');
    expect(target.link, server.uri('/a'));
    expect(target.image, isNull);
  });

  testWidgets('a held linked image reports both addresses', (
    WidgetTester tester,
  ) async {
    final LongPressTarget target = await hold(tester, '/hold-image');
    expect(target.link, server.uri('/a'));
    expect(target.image, server.uri('/p/held.gif'));
  });
}
