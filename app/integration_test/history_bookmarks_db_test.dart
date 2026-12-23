import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/contracts/local_database.dart';
import 'package:tahorbrowser/core/models/bookmark_folder.dart';
import 'package:tahorbrowser/core/services/bookmark_service.dart';
import 'package:tahorbrowser/core/services/history_service.dart';
import 'package:tahorbrowser/core/storage/migrations.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';
import 'package:tahorbrowser/platform/common/sqflite_local_database.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('b26db');
  });
  tearDown(() => directory.delete(recursive: true));

  SqfliteLocalDatabase open() => SqfliteLocalDatabase(
    pathProvider: () async => '${directory.path}/app.db',
  );

  testWidgets('a version 3 database gains history and bookmarks', (
    WidgetTester tester,
  ) async {
    final SqfliteLocalDatabase old = open();
    await old.open(
      DatabaseMigrations(DatabaseMigrations.app.steps.take(2).toList())
          .toSchema(),
    );
    await old.execute("INSERT INTO meta (key, value) VALUES ('kept', 'yes')");
    await old.close();

    final PersistenceGuard guard = PersistenceGuard();
    final SqfliteLocalDatabase db = open();
    await db.open(DatabaseMigrations.app.toSchema());
    final HistoryService history = HistoryService(
      db,
      guard,
      enabled: () => true,
    );
    final BookmarkService bookmarks = BookmarkService(db, guard);
    await history.record(Uri.parse('https://a.example/x'), title: 'A');
    final BookmarkFolder folder = (await bookmarks.createFolder('Work'))!;
    await bookmarks.add('https://b.example/', folderId: folder.id);
    await db.close();

    final SqfliteLocalDatabase again = open();
    await again.open(DatabaseMigrations.app.toSchema());
    final HistoryService h = HistoryService(again, guard, enabled: () => true);
    final BookmarkService b = BookmarkService(again, guard);
    await h.load();
    await b.load();
    expect(h.entries.single.title, 'A');
    expect(b.folders.single.name, 'Work');
    expect(b.bookmarks.single.folderId, folder.id);
    await h.clear();
    await b.deleteFolder(folder.id);
    await h.load();
    await b.load();
    expect(h.entries, isEmpty);
    expect(b.folders, isEmpty);
    expect(b.bookmarks.single.folderId, isNull);
    final List<DbRow> meta = await again.query('SELECT value FROM meta');
    expect(meta.single['value'], 'yes');
    await again.close();
  });
}
