import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart' as sql;
import 'package:tahorbrowser/core/contracts/local_database.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/providers/downloads_provider.dart';
import 'package:tahorbrowser/core/storage/migrations.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';
import 'package:tahorbrowser/platform/common/sqflite_local_database.dart';

/// The real SQL of the downloads table, on a real SQLite: creating it,
/// upgrading a version 2 database to version 3, and reading rows back.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late String path;
  late PersistenceGuard guard;

  setUp(() async {
    path = '${await sql.getDatabasesPath()}/integration_downloads.db';
    await sql.deleteDatabase(path);
    guard = PersistenceGuard();
  });

  tearDown(() => sql.deleteDatabase(path));

  SqfliteLocalDatabase open() =>
      SqfliteLocalDatabase(pathProvider: () async => path);

  DownloadItem item(
    String id, {
    required int minute,
    DownloadStatus status = DownloadStatus.completed,
    DownloadTier tier = DownloadTier.background,
  }) => DownloadItem(
    id: id,
    url: 'https://example.com/$id.zip',
    fileName: '$id.zip',
    tier: tier,
    status: status,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      1765700000000 + minute * 60000,
    ),
    mimeType: 'application/zip',
    totalBytes: 1000,
    receivedBytes: 1000,
    savedPath: '/storage/emulated/0/Download/$id.zip',
    resumable: true,
    referer: 'https://example.com/page',
  );

  testWidgets('downloads are stored and read back from a new database', (
    WidgetTester tester,
  ) async {
    final SqfliteLocalDatabase db = open();
    await db.open(DatabaseMigrations.app.toSchema());
    final DownloadsProvider provider = DownloadsProvider(db, guard);
    await provider.load();
    await provider.put(item('a', minute: 1));
    await provider.put(item('b', minute: 3));
    await provider.put(
      item('c', minute: 2).copyWith(
        status: DownloadStatus.failed,
        failure: DownloadFailure.http,
        savedPath: null,
        mimeType: null,
      ),
    );
    await db.close();
    provider.dispose();

    // A new connection, as after a restart.
    final SqfliteLocalDatabase again = open();
    await again.open(DatabaseMigrations.app.toSchema());
    final DownloadsProvider reloaded = DownloadsProvider(again, guard);
    await reloaded.load();
    expect(reloaded.value.map((DownloadItem i) => i.id), <String>[
      'b',
      'c',
      'a',
    ]);
    expect(reloaded.byId('a'), item('a', minute: 1));
    final DownloadItem failed = reloaded.byId('c')!;
    expect(failed.failure, DownloadFailure.http);
    expect(failed.savedPath, isNull);
    expect(failed.mimeType, isNull);
    expect(guard.isDegraded, isFalse);
    reloaded.dispose();
    await again.close();
  });

  testWidgets('a version 2 database is upgraded and keeps its data', (
    WidgetTester tester,
  ) async {
    final SqfliteLocalDatabase old = open();
    await old.open(
      DatabaseMigrations(<Migration<SqlExecutor>>[
        DatabaseMigrations.app.steps.first,
      ]).toSchema(),
    );
    await old.execute("INSERT INTO meta (key, value) VALUES ('kept', 'yes')");
    await old.close();

    final SqfliteLocalDatabase upgraded = open();
    await upgraded.open(DatabaseMigrations.app.toSchema());
    final DownloadsProvider provider = DownloadsProvider(upgraded, guard);
    await provider.load();
    await provider.put(item('a', minute: 1));
    expect(guard.isDegraded, isFalse, reason: 'every statement ran');
    final List<Map<String, Object?>> meta = await upgraded.query(
      "SELECT value FROM meta WHERE key = 'kept'",
    );
    expect(meta.single['value'], 'yes', reason: 'upgrading kept old data');
    expect(provider.byId('a'), isNotNull);
    provider.dispose();
    await upgraded.close();
  });

  testWidgets('removing and clearing delete the rows', (
    WidgetTester tester,
  ) async {
    final SqfliteLocalDatabase db = open();
    await db.open(DatabaseMigrations.app.toSchema());
    final DownloadsProvider provider = DownloadsProvider(db, guard);
    await provider.put(item('a', minute: 1));
    await provider.put(item('b', minute: 2, status: DownloadStatus.running));
    await provider.put(item('c', minute: 3, status: DownloadStatus.failed));
    await provider.remove('a');
    expect(
      (await db.query('SELECT id FROM downloads ORDER BY id'))
          .map((Map<String, Object?> r) => r['id']),
      <Object?>['b', 'c'],
    );
    await provider.clearFinished();
    expect(
      (await db.query('SELECT id FROM downloads')).single['id'],
      'b',
      reason: 'the running download stays',
    );
    expect(guard.isDegraded, isFalse);
    provider.dispose();
    await db.close();
  });
}
