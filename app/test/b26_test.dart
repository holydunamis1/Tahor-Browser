import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/route_names.dart';
import 'package:tahorbrowser/core/models/bookmark_folder.dart';
import 'package:tahorbrowser/core/providers/bookmarks_provider.dart';
import 'package:tahorbrowser/core/providers/history_provider.dart';
import 'package:tahorbrowser/core/services/bookmark_service.dart';
import 'package:tahorbrowser/core/services/history_service.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';
import 'package:tahorbrowser/screens/browser_screen.dart';

import 'support/fakes.dart';
import 'support/test_app.dart';

void main() {
  group('history', () {
    DateTime now = DateTime(2026, 12, 23, 10);
    bool enabled = true;
    late FakeLocalDatabase db;
    late HistoryService history;

    setUp(() {
      now = DateTime(2026, 12, 23, 10);
      enabled = true;
      db = FakeLocalDatabase();
      history = HistoryService(
        db,
        PersistenceGuard(),
        enabled: () => enabled,
        rowCap: 3,
        clock: () => now,
      );
    });

    test('records nothing while off, or from a private tab', () async {
      enabled = false;
      expect(await history.record(Uri.parse('https://a.example/')), isFalse);
      enabled = true;
      expect(
        await history.record(Uri.parse('https://a.example/'), private: true),
        isFalse,
      );
      expect(await history.record(Uri.parse('about:blank')), isFalse);
      expect(history.entries, isEmpty);
      expect(db.statements, isEmpty);
    });

    test('collapses a repeat, drops passwords and prunes', () async {
      await history.record(Uri.parse('https://u:p@a.example/x'));
      now = now.add(const Duration(minutes: 1));
      await history.record(Uri.parse('https://a.example/x'), title: 'A');
      expect(history.entries.single.title, 'A');
      expect(history.entries.single.url, 'https://a.example/x');
      for (final String p in <String>['b', 'c', 'd']) {
        now = now.add(const Duration(hours: 1));
        await history.record(Uri.parse('https://$p.example/'));
      }
      expect(history.entries.map((e) => e.host), <String>[
        'd.example',
        'c.example',
        'b.example',
      ]);
      expect(history.search('C.EX').single.host, 'c.example');
      await history.deleteRange(now, now);
      expect(history.entries, hasLength(2));
      await history.clear();
      expect(history.entries, isEmpty);
    });
  });

  test(
    'a write that ends after disposal tells nobody and does not fail',
    () async {
      final HistoryProvider history = HistoryProvider(
        HistoryService(
          FakeLocalDatabase(),
          PersistenceGuard(),
          enabled: () => true,
        ),
      );
      final Future<void> pending = history.record(
        Uri.parse('https://a.example/'),
      );
      history.dispose();
      await pending;

      final BookmarksProvider marks = BookmarksProvider(
        BookmarkService(FakeLocalDatabase(), PersistenceGuard()),
      );
      final Future<Object?> added = marks.add('https://a.example/');
      marks.dispose();
      await added;
    },
  );

  test('deleting a folder keeps its bookmarks', () async {
    final BookmarkService service = BookmarkService(
      FakeLocalDatabase(),
      PersistenceGuard(),
    );
    expect(await service.createFolder('  '), isNull);
    final BookmarkFolder folder = (await service.createFolder('Work'))!;
    await service.add('https://a.example/', folderId: folder.id);
    await service.add('https://a.example/');
    expect(service.bookmarks, hasLength(1));
    await service.deleteFolder(folder.id);
    expect(service.folders, isEmpty);
    expect(service.bookmarks.single.folderId, isNull);
  });

  Future<void> open(WidgetTester tester, String route) async {
    unawaited(
      Navigator.of(tester.element(find.byType(BrowserScreen)))
          .pushNamed<void>(route),
    );
    await tester.pumpAndSettle();
  }

  appTest('history is on from the start and can be turned off', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    await open(tester, RouteNames.history);
    expect(app.deps.settings.value.historyEnabled, isTrue);
    await app.deps.history.record(
      Uri.parse('https://a.example/'),
      title: 'Page A',
    );
    await tester.pumpAndSettle();
    // Section headers are shown in capitals.
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('Page A'), findsOneWidget);
    await tester.tap(find.text('Save history'));
    await tester.pumpAndSettle();
    expect(app.deps.settings.value.historyEnabled, isFalse);
  });

  appTest('a bookmark is listed and is a shortcut on a new tab', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    await app.deps.bookmarks.add('https://a.example/', title: 'Page A');
    await tester.pumpAndSettle();
    expect(find.text('Page A'), findsOneWidget);
    await open(tester, RouteNames.bookmarks);
    expect(find.text('https://a.example/'), findsOneWidget);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit bookmark'), findsOneWidget);
  });
}
