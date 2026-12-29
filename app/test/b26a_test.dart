import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/models/bookmark.dart';
import 'package:tahorbrowser/core/models/history_entry.dart';
import 'package:tahorbrowser/core/models/tab_model.dart';
import 'package:tahorbrowser/core/services/suggestion_service.dart';
import 'package:tahorbrowser/widgets/browser/address_bar.dart';
import 'package:tahorbrowser/widgets/browser/suggestion_list.dart';

import 'support/test_app.dart';

void main() {
  const SuggestionService service = SuggestionService();
  final DateTime at = DateTime(2026, 12, 29);

  HistoryEntry visit(String url, [String title = '']) => HistoryEntry(
    id: url,
    url: url,
    title: title,
    host: Uri.parse(url).host,
    visitedAt: at,
  );

  List<Suggestion> ask(
    String typed, {
    List<HistoryEntry> history = const <HistoryEntry>[],
    List<TabModel> tabs = const <TabModel>[],
  }) => service.suggest(
    typed,
    bookmarks: <Bookmark>[
      Bookmark(
        id: 'b',
        url: 'https://docs.example/news',
        title: 'Docs news',
        createdAt: at,
        position: 0,
      ),
    ],
    history: history,
    tabs: tabs,
  );

  test('a host that starts with the text comes before a title match', () {
    final List<Suggestion> got = ask(
      'new',
      history: <HistoryEntry>[visit('https://www.news.example/')],
    );
    expect(got.map((Suggestion s) => s.url), <String>[
      'https://www.news.example/',
      'https://docs.example/news',
    ]);
  });

  test('at most six, each address once, private tabs never', () {
    final List<Suggestion> got = ask(
      'https://site',
      history: <HistoryEntry>[
        for (int i = 0; i < 9; i++) visit('https://site$i.example/'),
      ],
      tabs: const <TabModel>[
        TabModel(id: 't', url: 'https://site0.example/'),
        TabModel(
          id: 'p',
          url: 'https://site-private.example/',
          isIncognito: true,
        ),
      ],
    );
    expect(got, hasLength(SuggestionService.limit));
    expect(got.first.tabId, 't');
    expect(got.map((Suggestion s) => s.url).toSet(), hasLength(6));
    expect(got.any((Suggestion s) => s.url.contains('private')), isFalse);
    expect(ask('   '), isEmpty);
  });

  test('completes a known host and keeps what was typed', () {
    const List<String> urls = <String>['https://www.example.org/a'];
    expect(service.complete('Exam', urls), 'Example.org');
    expect(service.complete('www.ex', urls), 'www.example.org');
    expect(service.complete('example.org', urls), isNull);
    expect(service.complete('ex am', urls), isNull);
  });

  appTest('typing offers history, and none once history is off', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    await app.deps.history.record(
      Uri.parse('https://news.example/'),
      title: 'Daily',
    );
    final Finder field = find.descendant(
      of: find.byType(AddressBar),
      matching: find.byType(EditableText),
    );
    String text() => tester.widget<EditableText>(field).controller.text;

    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, 'ne');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.byType(SuggestionList), findsOneWidget);
    expect(find.text('Daily'), findsOneWidget);
    expect(text(), 'news.example');

    await app.deps.settings.setHistoryEnabled(false);
    await tester.enterText(field, 'new');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.byType(SuggestionList), findsNothing);
    expect(text(), 'new');
  });

  appTest('tapping a suggestion opens it and closes the list', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    await app.deps.history.record(
      Uri.parse('https://news.example/today'),
      title: 'Daily',
    );
    final Finder field = find.descendant(
      of: find.byType(AddressBar),
      matching: find.byType(EditableText),
    );
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, 'dai');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Daily'));
    await tester.pumpAndSettle();
    expect(app.deps.tabs.value.activeTab.url, 'https://news.example/today');
    expect(find.byType(SuggestionList), findsNothing);
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse);
  });
}
