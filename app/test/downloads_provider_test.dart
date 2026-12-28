import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/providers/downloads_provider.dart';
import 'package:tahorbrowser/core/storage/migrations.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';

import 'support/fakes.dart';

void main() {
  late FakeDownloadsDatabase db;
  late PersistenceGuard guard;
  late DownloadsProvider provider;

  DownloadItem make(
    String id, {
    int minute = 0,
    DownloadStatus status = DownloadStatus.completed,
    DownloadTier tier = DownloadTier.background,
    String? name,
  }) => DownloadItem(
    id: id,
    url: 'https://e.com/$id',
    fileName: name ?? '$id.zip',
    tier: tier,
    status: status,
    createdAt: DateTime.utc(2026, 12, 14, 10, minute),
  );

  setUp(() {
    db = FakeDownloadsDatabase();
    guard = PersistenceGuard();
    provider = DownloadsProvider(db, guard);
  });

  tearDown(() => provider.dispose());

  test('the table is the third migration step', () {
    expect(DatabaseMigrations.app.steps.map((m) => m.toVersion), <int>[
      2,
      3,
      4,
      5,
    ]);
    expect(DownloadsProvider.createTable, contains('downloads'));
  });

  test('downloads are listed newest first and stored', () async {
    await provider.put(make('a', minute: 1));
    await provider.put(make('b', minute: 3));
    await provider.put(make('c', minute: 2));
    expect(provider.value.map((DownloadItem i) => i.id), <String>[
      'b',
      'c',
      'a',
    ]);
    expect(db.rows.keys, <String>{'a', 'b', 'c'});
  });

  test('putting an item again replaces it', () async {
    await provider.put(make('a', status: DownloadStatus.running));
    await provider.put(make('a'));
    expect(provider.value, hasLength(1));
    expect(provider.byId('a')!.status, DownloadStatus.completed);
    expect(db.rows['a']!['status'], 'completed');
  });

  test('what is stored comes back after a restart', () async {
    await provider.put(
      make('a').copyWith(
        savedPath: '/x/a.zip',
        totalBytes: 10,
        receivedBytes: 10,
        resumable: true,
      ),
    );
    final DownloadsProvider again = DownloadsProvider(db, guard);
    addTearDown(again.dispose);
    await again.load();
    expect(again.byId('a')!.savedPath, '/x/a.zip');
    expect(again.byId('a')!.resumable, isTrue);
    expect(again.byId('a')!.totalBytes, 10);
  });

  test('a row that is not valid is ignored', () async {
    db.rows['bad'] = <String, Object?>{'id': 'bad', 'status': 'weird'};
    db.rows['ok'] = make('ok').toRow();
    await provider.load();
    expect(provider.value.map((DownloadItem i) => i.id), <String>['ok']);
  });

  test(
    'a download only the app can continue is failed on the next start',
    () async {
      db.rows['f'] = make(
        'f',
        status: DownloadStatus.running,
        tier: DownloadTier.foreground,
      ).toRow();
      db.rows['b'] = make(
        'b',
        status: DownloadStatus.queued,
        tier: DownloadTier.blob,
      ).toRow();
      db.rows['g'] = make('g', status: DownloadStatus.running).toRow();
      await provider.load();
      expect(provider.byId('f')!.failure, DownloadFailure.interrupted);
      expect(provider.byId('b')!.status, DownloadStatus.failed);
      expect(
        provider.byId('g')!.status,
        DownloadStatus.running,
        reason: 'the engine reports on background downloads',
      );
      expect(db.rows['f']!['status'], 'failed');
    },
  );

  test('file names in use are known', () async {
    await provider.put(make('a', name: 'one.pdf'));
    await provider.put(make('b', name: 'two.pdf'));
    expect(provider.fileNames, <String>{'one.pdf', 'two.pdf'});
  });

  test('progress has its own notifier and leaves the list alone', () async {
    await provider.put(make('a', status: DownloadStatus.running));
    int listChanges = 0;
    provider.addListener(() => listChanges++);
    final ValueListenable<DownloadProgress> progress = provider.progressOf('a');
    expect(progress.value.receivedBytes, 0);
    provider.reportProgress('a', 50, 200);
    provider.reportProgress('a', 100, null);
    expect(progress.value.receivedBytes, 100);
    expect(progress.value.fraction, 0.5);
    expect(listChanges, 0);
    expect(
      db.rows['a']!['received_bytes'],
      0,
      reason: 'stored on state changes',
    );
  });

  test('finishing a download drops its progress notifier', () async {
    await provider.put(make('a', status: DownloadStatus.running));
    provider.reportProgress('a', 5, 10);
    await provider.put(make('a'));
    expect(provider.progressOf('a').value.receivedBytes, 0);
  });

  test('remove takes it out of the list and the table', () async {
    await provider.put(make('a'));
    await provider.put(make('b'));
    await provider.remove('a');
    expect(provider.value.map((DownloadItem i) => i.id), <String>['b']);
    expect(db.rows.keys, <String>{'b'});
  });

  test('clearing the finished keeps what is still going', () async {
    await provider.put(make('done'));
    await provider.put(make('bad', status: DownloadStatus.failed));
    await provider.put(make('gone', status: DownloadStatus.canceled));
    await provider.put(make('run', status: DownloadStatus.running));
    await provider.put(make('wait', status: DownloadStatus.paused));
    final List<DownloadItem> removed = await provider.clearFinished();
    expect(
      removed.map((DownloadItem i) => i.id),
      unorderedEquals(<String>['done', 'bad', 'gone']),
    );
    expect(provider.value.map((DownloadItem i) => i.id).toSet(), <String>{
      'run',
      'wait',
    });
    expect(provider.hasActive, isTrue);
  });

  test(
    'a database that fails does not stop the list, and the guard is told',
    () async {
      db.failWrites = true;
      await provider.put(make('a'));
      expect(provider.byId('a'), isNotNull);
      expect(guard.failedAreas.value, contains('downloads'));
      db.failWrites = false;
      db.failReads = true;
      final DownloadsProvider again = DownloadsProvider(db, guard);
      addTearDown(again.dispose);
      await again.load();
      expect(again.value, isEmpty);
    },
  );
}
