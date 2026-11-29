import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart' as sql;
import 'package:tahorbrowser/core/contracts/local_database.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/services/site_settings_service.dart';
import 'package:tahorbrowser/core/storage/migrations.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';
import 'package:tahorbrowser/platform/common/sqflite_local_database.dart';

/// The real SQL of the site settings table, on a real SQLite: creating it,
/// upgrading a version 1 database to version 2, and reading rows back.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late String path;
  late PersistenceGuard guard;

  setUp(() async {
    path = '${await sql.getDatabasesPath()}/integration_site_settings.db';
    await sql.deleteDatabase(path);
    guard = PersistenceGuard();
  });

  tearDown(() => sql.deleteDatabase(path));

  SqfliteLocalDatabase open() =>
      SqfliteLocalDatabase(pathProvider: () async => path);

  testWidgets('settings are stored and read back from a new database', (
    WidgetTester tester,
  ) async {
    final SqfliteLocalDatabase db = open();
    await db.open(DatabaseMigrations.app.toSchema());
    final SiteSettingsService service = SiteSettingsService(
      db,
      guard,
      clock: () => DateTime.utc(2026, 11, 23, 8),
    );
    await service.load();
    await service.save(
      SiteSetting.defaultsFor('Example.com').copyWith(
        adblockEnabled: false,
        desktopMode: true,
        camera: SitePermission.allow,
        location: SitePermission.deny,
      ),
    );
    await service.save(
      SiteSetting.defaultsFor('b.org').copyWith(jsEnabled: false),
    );
    await db.close();

    // A new connection, as after a restart.
    final SqfliteLocalDatabase again = open();
    await again.open(DatabaseMigrations.app.toSchema());
    final SiteSettingsService reloaded = SiteSettingsService(again, guard);
    await reloaded.load();

    expect(reloaded.overrides.map((SiteSetting s) => s.host), <String>[
      'b.org',
      'example.com',
    ]);
    final SiteSetting example = reloaded.get('example.com');
    expect(example.adblockEnabled, isFalse);
    expect(example.desktopMode, isTrue);
    expect(example.camera, SitePermission.allow);
    expect(example.location, SitePermission.deny);
    expect(example.microphone, SitePermission.ask);
    expect(example.updatedAt, DateTime.utc(2026, 11, 23, 8));
    expect(reloaded.get('b.org').jsEnabled, isFalse);
    expect(reloaded.get('b.org').desktopMode, isNull);
    expect(guard.isDegraded, isFalse);
    await again.close();
  });

  testWidgets('a version 1 database is upgraded and then works', (
    WidgetTester tester,
  ) async {
    // The database as the first release left it: version 1, no site table.
    final SqfliteLocalDatabase old = open();
    await old.open(
      DatabaseMigrations(const <Migration<SqlExecutor>>[]).toSchema(),
    );
    await old.execute("INSERT INTO meta (key, value) VALUES ('kept', 'yes')");
    await old.close();

    final SqfliteLocalDatabase upgraded = open();
    await upgraded.open(DatabaseMigrations.app.toSchema());
    final SiteSettingsService service = SiteSettingsService(upgraded, guard);
    await service.load();
    await service.save(
      SiteSetting.defaultsFor('a.com').copyWith(adblockEnabled: false),
    );

    expect(guard.isDegraded, isFalse, reason: 'every statement ran');
    final List<Map<String, Object?>> meta = await upgraded.query(
      "SELECT value FROM meta WHERE key = 'kept'",
    );
    expect(meta.single['value'], 'yes', reason: 'upgrading kept old data');
    expect(service.get('a.com').adblockEnabled, isFalse);
    await upgraded.close();
  });

  testWidgets('removing a site and clearing all delete the rows', (
    WidgetTester tester,
  ) async {
    final SqfliteLocalDatabase db = open();
    await db.open(DatabaseMigrations.app.toSchema());
    final SiteSettingsService service = SiteSettingsService(db, guard);
    for (final String host in <String>['a.com', 'b.com', 'c.com']) {
      await service.save(
        SiteSetting.defaultsFor(host).copyWith(adblockEnabled: false),
      );
    }
    await service.remove('WWW.b.com');
    expect(
      (await db.query('SELECT host FROM site_settings ORDER BY host'))
          .map((Map<String, Object?> r) => r['host']),
      <Object?>['a.com', 'c.com'],
    );
    // Saving the defaults again deletes the row too.
    await service.save(SiteSetting.defaultsFor('a.com'));
    expect(
      (await db.query('SELECT host FROM site_settings')).single['host'],
      'c.com',
    );
    await service.clear();
    expect(await db.query('SELECT host FROM site_settings'), isEmpty);
    expect(guard.isDegraded, isFalse);
    await db.close();
  });
}
