import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/incoming_link_service.dart';

import 'support/fakes.dart';

void main() {
  late FakeBrowserEngine engine;
  late TabsProvider tabs;
  late FakeIncomingLinks links;
  late DateTime clock;
  late IncomingLinkService service;
  int ids = 0;

  IncomingLinkService make({Uri? initial}) {
    links = FakeIncomingLinks(initial: initial);
    return IncomingLinkService(links: links, tabs: tabs, now: () => clock);
  }

  setUp(() {
    ids = 0;
    clock = DateTime(2026, 12, 12, 12);
    engine = FakeBrowserEngine();
    tabs = TabsProvider(
      engine: engine,
      searchEngine: () => AppConstants.engineById('duckduckgo'),
      idGenerator: () => 't${ids++}',
    );
    service = make();
  });

  tearDown(() => service.dispose());

  /// Gives the first tab a page, so a link does not reuse it.
  void showPage() =>
      tabs.handleEvent(PageStarted('t0', Uri.parse('https://a.example/')));

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  test('a link while running opens in a new tab and selects it', () async {
    showPage();
    await service.start();
    links.send(Uri.parse('https://example.com/page'));
    await flush();
    expect(tabs.value.tabs, hasLength(2));
    expect(tabs.activeTab.url, 'https://example.com/page');
    expect(service.opened.value, 1);
  });

  test('only http and https are opened', () async {
    showPage();
    await service.start();
    for (final String text in <String>[
      'javascript:alert(1)',
      'file:///data/secret',
      'content://media/1',
      'intent://scan/#Intent;scheme=zxing;end',
      'mailto:a@example.com',
      'data:text/html,hi',
      'tahorbrowser://settings',
      'https:///nohost',
    ]) {
      links.send(Uri.parse(text));
    }
    await flush();
    expect(tabs.value.tabs, hasLength(1));
    expect(service.opened.value, 0);
  });

  test('an address that is not a link a person followed is ignored', () async {
    showPage();
    await service.start();
    links.send(
      Uri.parse('https://example.com/${'a' * IncomingLinkService.maxLength}'),
    );
    await flush();
    expect(tabs.value.tabs, hasLength(1));
  });

  test(
    'the link the app was started with opens once the service starts',
    () async {
      showPage();
      service.dispose();
      service = make(initial: Uri.parse('https://cold.example/'));
      expect(tabs.value.tabs, hasLength(1));
      await service.start();
      expect(tabs.value.tabs, hasLength(2));
      expect(tabs.activeTab.url, 'https://cold.example/');
    },
  );

  test(
    'a cold-start link is added to restored tabs, not replacing them',
    () async {
      // Two tabs are already there, as after a restore.
      showPage();
      tabs.openTab(url: Uri.parse('https://b.example/'));
      service.dispose();
      service = make(initial: Uri.parse('https://cold.example/'));
      await service.start();
      expect(tabs.value.tabs.map((t) => t.url), <String>[
        'https://a.example/',
        'https://b.example/',
        'https://cold.example/',
      ]);
    },
  );

  test('the start page takes the link instead of being left empty', () async {
    await service.start();
    links.send(Uri.parse('https://example.com/'));
    await flush();
    expect(tabs.value.tabs, hasLength(1));
    expect(tabs.activeTab.url, 'https://example.com/');
    expect(service.opened.value, 1);
  });

  test('a private blank tab is not used for a link', () async {
    tabs.openTab(isIncognito: true);
    tabs.closeTab('t0');
    expect(tabs.value.tabs, hasLength(1));
    await service.start();
    links.send(Uri.parse('https://example.com/'));
    await flush();
    expect(tabs.value.tabs, hasLength(2));
    expect(tabs.value.tabs.last.isIncognito, isFalse);
  });

  test('the same link delivered twice in a moment opens one tab', () async {
    showPage();
    await service.start();
    links.send(Uri.parse('https://example.com/'));
    await flush();
    clock = clock.add(const Duration(milliseconds: 500));
    links.send(Uri.parse('https://example.com/'));
    await flush();
    expect(tabs.value.tabs, hasLength(2));
    expect(service.opened.value, 1);
  });

  test('the same link again later, or another link, opens a tab', () async {
    showPage();
    await service.start();
    links.send(Uri.parse('https://example.com/'));
    await flush();
    clock = clock.add(IncomingLinkService.duplicateWindow);
    links.send(Uri.parse('https://example.com/'));
    await flush();
    links.send(Uri.parse('https://other.example/'));
    await flush();
    expect(tabs.value.tabs, hasLength(4));
  });

  test('a full set of tabs opens nothing and does not step aside', () async {
    showPage();
    while (tabs.openTab() != null) {}
    final int before = tabs.value.tabs.length;
    await service.start();
    links.send(Uri.parse('https://example.com/'));
    await flush();
    expect(tabs.value.tabs, hasLength(before));
    expect(service.opened.value, 0);
  });

  test('a failing start-up read does not stop later links', () async {
    showPage();
    service.dispose();
    service = IncomingLinkService(
      links: _FailingInitial(),
      tabs: tabs,
      now: () => clock,
    );
    await service.start();
    expect(tabs.value.tabs, hasLength(1));
  });
}

class _FailingInitial extends FakeIncomingLinks {
  @override
  Future<Uri?> initialLink() async => throw Exception('no channel');
}
