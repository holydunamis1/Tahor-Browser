import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/contracts/engine_host.dart';
import 'package:tahorbrowser/core/providers/find_provider.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/platform/common/inappwebview_engine_base.dart';
import 'package:tahorbrowser/widgets/browser/find_bar.dart';
import 'package:tahorbrowser/widgets/core/icon_chip.dart';

import 'support/fakes.dart';
import 'support/test_app.dart';

void main() {
  Finder chip(String label) => find.byWidgetPredicate(
    (Widget w) => w is IconChip && w.semanticLabel == label,
  );

  group('find provider', () {
    late FakeBrowserEngine engine;
    late TabsProvider tabs;
    late FindProvider finder;
    int ids = 0;

    setUp(() {
      ids = 0;
      engine = FakeBrowserEngine();
      tabs = TabsProvider(
        engine: engine,
        searchEngine: () => AppConstants.engineById('duckduckgo'),
        idGenerator: () => 't${ids++}',
      );
      finder = FindProvider(engine: engine, tabs: tabs);
      tabs.handleEvent(PageStarted('t0', Uri.parse('https://a.example/')));
    });

    tearDown(() => finder.dispose());

    FindResult result(String tab, int active, int total, {bool done = true}) =>
        FindResult(tab, activeMatch: active, totalMatches: total, isDone: done);

    test('a blank tab has nothing to search', () {
      tabs.openTab();
      finder.open();
      expect(finder.value.isOpen, isFalse);
    });

    test('searching asks the engine and takes its count', () {
      finder.open();
      finder.search('cat');
      expect(engine.calls, contains('findAll t0 cat'));
      expect(finder.value.counted, isFalse);
      tabs.handleEvent(result('t0', 2, 12));
      expect(finder.value.activeMatch, 2);
      expect(finder.value.totalMatches, 12);
      expect(finder.value.counted, isTrue);
    });

    test('next and previous move only when there are matches', () {
      finder.open();
      finder.search('cat');
      finder.next();
      expect(
        engine.calls.where((String c) => c.startsWith('findNext')),
        isEmpty,
      );
      tabs.handleEvent(result('t0', 0, 3));
      finder.next();
      finder.previous();
      expect(
        engine.calls,
        containsAll(<String>['findNext t0 true', 'findNext t0 false']),
      );
    });

    test('a report for another tab or an emptied field is ignored', () {
      finder.open();
      finder.search('cat');
      tabs.handleEvent(result('other', 0, 9));
      expect(finder.value.totalMatches, 0);
      finder.search('');
      tabs.handleEvent(result('t0', 0, 9));
      expect(finder.value.totalMatches, 0);
    });

    test('close removes the highlights', () {
      finder.open();
      finder.close();
      expect(finder.value.isOpen, isFalse);
      expect(engine.calls, contains('clearMatches t0'));
    });

    test('showing another tab closes it', () {
      finder.open();
      tabs.openTab();
      expect(finder.value.isOpen, isFalse);
      expect(engine.calls, contains('clearMatches t0'));
    });

    test('going to another page closes it', () {
      finder.open();
      tabs.handleEvent(PageStarted('t0', Uri.parse('https://b.example/')));
      expect(finder.value.isOpen, isFalse);
    });
  });

  group('what a long press landed on', () {
    Future<LongPressTarget?> target(
      InAppWebViewHitTestResultType type,
      String? extra, {
      String? href,
    }) => longPressTargetFor(
      't0',
      InAppWebViewHitTestResult(type: type, extra: extra),
      () async => href == null ? null : Uri.parse(href),
    );

    test('a link', () async {
      final LongPressTarget? t = await target(
        InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE,
        'https://a.example/page',
      );
      expect(t?.link, Uri.parse('https://a.example/page'));
      expect(t?.image, isNull);
    });

    test('an image that is a link has both', () async {
      final LongPressTarget? t = await target(
        InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE,
        'https://a.example/i.png',
        href: 'https://a.example/page',
      );
      expect(t?.link, Uri.parse('https://a.example/page'));
      expect(t?.image, Uri.parse('https://a.example/i.png'));
    });

    test('text, and addresses that are not web pages, offer nothing', () async {
      expect(
        await target(InAppWebViewHitTestResultType.UNKNOWN_TYPE, null),
        isNull,
      );
      expect(
        await target(
          InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE,
          'javascript:alert(1)',
        ),
        isNull,
      );
      expect(
        await target(
          InAppWebViewHitTestResultType.IMAGE_TYPE,
          'data:image/png;base64,AAAA',
        ),
        isNull,
      );
    });
  });

  test('history entries keep their positions and mark the showing one', () {
    final List<HistoryEntry> entries = historyEntriesFor(
      WebHistory(
        currentIndex: 1,
        list: <WebHistoryItem>[
          WebHistoryItem(url: WebUri('https://a.example/'), title: 'A'),
          WebHistoryItem(url: WebUri('https://b.example/')),
        ],
      ),
    );
    expect(entries.map((HistoryEntry e) => e.index), <int>[0, 1]);
    expect(entries.map((HistoryEntry e) => e.isCurrent), <bool>[false, true]);
    expect(entries.last.title, '');
    expect(historyEntriesFor(null), isEmpty);
  });

  group('closing and reopening keep other tabs\' warnings', () {
    appTest('closing one tab leaves another tab\'s warning', (
      WidgetTester tester,
    ) async {
      final TestApp app = await TestApp.pump(tester);
      final TabsProvider tabs = app.deps.tabs;
      final String first = tabs.activeTab.id;
      tabs.handleEvent(PageStarted(first, Uri.parse('https://a.example/')));
      final String second = tabs.openTab(url: Uri.parse('https://b.example/'))!;
      tabs.showCertificateProblem(
        first,
        Uri.parse('https://a.example/'),
        'expired',
      );
      tabs.closeTab(second);
      expect(tabs.value.suggestionOf(first), isA<CertificateProblem>());
      tabs.reopenClosedTab();
      expect(tabs.value.suggestionOf(first), isA<CertificateProblem>());
      tabs.closeTab(first);
      expect(tabs.value.suggestions, isEmpty);
    });
  });

  group('on the browser screen', () {
    Future<TestApp> page(WidgetTester tester) async {
      final TestApp app = await TestApp.pump(tester);
      app.deps.tabs.handleEvent(
        PageStarted(
          app.deps.tabs.activeTab.id,
          Uri.parse('https://example.com/'),
        ),
      );
      app.deps.tabs.handleEvent(
        PageFinished(
          app.deps.tabs.activeTab.id,
          Uri.parse('https://example.com/'),
        ),
      );
      await tester.pumpAndSettle();
      return app;
    }

    appTest('Find in page opens the bar, counts and closes', (
      WidgetTester tester,
    ) async {
      final TestApp app = await page(tester);
      final String tab = app.deps.tabs.activeTab.id;
      await tester.tap(chip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find in page'));
      await tester.pumpAndSettle();
      expect(find.byType(FindBar), findsOneWidget);
      expect(chip('Menu'), findsNothing);
      expect(tester.testTextInput.hasAnyClients, isTrue);

      await tester.enterText(
        find.descendant(
          of: find.byType(FindBar),
          matching: find.byType(EditableText),
        ),
        'cat',
      );
      app.deps.tabs.handleEvent(
        FindResult(tab, activeMatch: 2, totalMatches: 12, isDone: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 of 12'), findsOneWidget);
      await tester.tap(chip('Next match'));
      expect(app.engine.calls, contains('findNext $tab true'));

      await tester.tap(chip('Close find bar'));
      await tester.pumpAndSettle();
      expect(find.byType(FindBar), findsNothing);
      expect(chip('Menu'), findsOneWidget);
    });

    appTest('Back closes the find bar before moving the page', (
      WidgetTester tester,
    ) async {
      final TestApp app = await page(tester);
      app.deps.find.open();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(app.deps.find.value.isOpen, isFalse);
      expect(
        app.engine.calls.where((String c) => c.startsWith('back ')),
        isEmpty,
      );
    });

    appTest('the menu prints the page', (WidgetTester tester) async {
      final TestApp app = await page(tester);
      await tester.tap(chip('Menu'));
      await tester.pumpAndSettle();
      // Lower in the menu than a short screen shows.
      await tester.ensureVisible(find.text('Print or save as PDF'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Print or save as PDF'));
      await tester.pumpAndSettle();
      expect(app.engine.calls, contains('print ${app.deps.tabs.activeTab.id}'));
    });

    appTest('holding Back lists the history and jumps', (
      WidgetTester tester,
    ) async {
      final TestApp app = await page(tester);
      final String tab = app.deps.tabs.activeTab.id;
      app.engine.history = <HistoryEntry>[
        HistoryEntry(
          index: 0,
          url: Uri.parse('https://first.example/'),
          title: 'First page',
          isCurrent: false,
        ),
        HistoryEntry(
          index: 1,
          url: Uri.parse('https://example.com/'),
          title: 'Second page',
          isCurrent: true,
        ),
      ];
      app.deps.tabs.handleEvent(
        NavigationStateChanged(tab, canGoBack: true, canGoForward: false),
      );
      await tester.pumpAndSettle();
      await tester.longPress(chip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('History in this tab'), findsOneWidget);
      await tester.tap(find.text('First page'));
      await tester.pumpAndSettle();
      expect(app.engine.calls, contains('goToIndex $tab 0'));
    });

    appTest('a held linked image offers both, and opens a new tab', (
      WidgetTester tester,
    ) async {
      final TestApp app = await page(tester);
      app.deps.engineHost.longPressed(
        LongPressTarget(
          tabId: app.deps.tabs.activeTab.id,
          link: Uri.parse('https://link.example/page'),
          image: Uri.parse('https://img.example/a.png'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Copy link'), findsOneWidget);
      expect(find.text('Copy image link'), findsOneWidget);
      await tester.tap(find.text('Open link in new tab'));
      await tester.pumpAndSettle();
      expect(app.deps.tabs.value.tabs.length, 2);
      expect(app.deps.tabs.activeTab.url, 'https://link.example/page');
    });

    appTest('a long press from a hidden tab shows nothing', (
      WidgetTester tester,
    ) async {
      final TestApp app = await page(tester);
      app.deps.engineHost.longPressed(
        LongPressTarget(
          tabId: 'someone-else',
          link: Uri.parse('https://link.example/'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Open link'), findsNothing);
    });
  });
}
