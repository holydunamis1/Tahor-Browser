import 'package:flutter/foundation.dart';

import '../contracts/local_database.dart';
import '../models/download_item.dart';
import '../storage/persistence_guard.dart';

/// The downloads, newest first, kept in the `downloads` table and in memory.
///
/// The list changes when a download is added, ends or is removed. Progress
/// does not change the list: each download has its own [progressOf]
/// notifier, so a row's progress bar moves without the whole list rebuilding.
class DownloadsProvider extends ValueNotifier<List<DownloadItem>> {
  DownloadsProvider(this._db, this._guard) : super(const <DownloadItem>[]);

  /// The statement that creates the table; database migration step 3.
  static const String createTable =
      'CREATE TABLE IF NOT EXISTS downloads ('
      'id TEXT PRIMARY KEY NOT NULL, '
      'url TEXT NOT NULL, '
      'file_name TEXT NOT NULL, '
      'mime_type TEXT, '
      'total_bytes INTEGER, '
      'received_bytes INTEGER NOT NULL DEFAULT 0, '
      'status TEXT NOT NULL, '
      'tier TEXT NOT NULL, '
      'saved_path TEXT, '
      'created_at INTEGER NOT NULL, '
      'failure TEXT, '
      'resumable INTEGER NOT NULL DEFAULT 0, '
      'referer TEXT)';

  static const String _insert =
      'INSERT OR REPLACE INTO downloads '
      '(id, url, file_name, mime_type, total_bytes, received_bytes, status, '
      'tier, saved_path, created_at, failure, resumable, referer) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)';

  static const String _columns =
      'id, url, file_name, mime_type, total_bytes, received_bytes, status, '
      'tier, saved_path, created_at, failure, resumable, referer';

  final LocalDatabase _db;
  final PersistenceGuard _guard;
  final Map<String, ValueNotifier<DownloadProgress>> _progress =
      <String, ValueNotifier<DownloadProgress>>{};

  /// Reads the stored downloads. A foreground or blob download that was
  /// running when the app closed cannot go on without it, so it is marked
  /// failed; a background one is left as it was, for the engine to report on.
  Future<void> load() async {
    final List<DbRow> rows = await _guard.run<List<DbRow>>(
      'downloads',
      () => _db.query('SELECT $_columns FROM downloads'),
      fallback: () => const <DbRow>[],
    );
    final List<DownloadItem> items = <DownloadItem>[];
    final List<DownloadItem> changed = <DownloadItem>[];
    for (final DbRow row in rows) {
      DownloadItem? item = DownloadItem.fromRow(row);
      if (item == null) {
        continue;
      }
      if (item.isActive && item.tier != DownloadTier.background) {
        item = item.copyWith(
          status: DownloadStatus.failed,
          failure: DownloadFailure.interrupted,
        );
        changed.add(item);
      }
      items.add(item);
    }
    _sort(items);
    value = List<DownloadItem>.unmodifiable(items);
    for (final DownloadItem item in changed) {
      await _store(item);
    }
  }

  /// The download with [id], or null.
  DownloadItem? byId(String id) {
    for (final DownloadItem item in value) {
      if (item.id == id) {
        return item;
      }
    }
    return null;
  }

  /// The names in use, to keep a new download from taking one.
  Set<String> get fileNames => <String>{
    for (final DownloadItem item in value) item.fileName,
  };

  /// Whether any download is queued, running or paused.
  bool get hasActive => value.any((DownloadItem item) => item.isActive);

  /// Adds [item], or replaces the one with the same id, and stores it.
  Future<void> put(DownloadItem item) async {
    final List<DownloadItem> items = <DownloadItem>[
      for (final DownloadItem existing in value)
        if (existing.id != item.id) existing,
      item,
    ];
    _sort(items);
    value = List<DownloadItem>.unmodifiable(items);
    if (!item.isActive) {
      _forgetProgress(item.id);
    }
    await _store(item);
  }

  /// Removes the download with [id] from the list and the table.
  Future<void> remove(String id) async {
    value = List<DownloadItem>.unmodifiable(<DownloadItem>[
      for (final DownloadItem item in value)
        if (item.id != id) item,
    ]);
    _forgetProgress(id);
    await _guard.run<void>(
      'downloads',
      () => _db.execute('DELETE FROM downloads WHERE id = ?', <Object?>[id]),
      fallback: () {},
      write: true,
    );
  }

  /// Removes every download that is not queued, running or paused.
  Future<List<DownloadItem>> clearFinished() async {
    final List<DownloadItem> finished = <DownloadItem>[
      for (final DownloadItem item in value)
        if (!item.isActive) item,
    ];
    for (final DownloadItem item in finished) {
      await remove(item.id);
    }
    return finished;
  }

  /// The progress of a running download. It starts from what is stored and
  /// moves as the engine reports.
  ValueListenable<DownloadProgress> progressOf(String id) =>
      _progress.putIfAbsent(
        id,
        () => ValueNotifier<DownloadProgress>(
          byId(id)?.progress ?? const DownloadProgress(0, null),
        ),
      );

  /// Records how far a download has come. Does not change the list or the
  /// table: what is stored is updated when the download changes state.
  void reportProgress(String id, int receivedBytes, int? totalBytes) {
    final ValueNotifier<DownloadProgress>? notifier = _progress[id];
    // A size once known stays known when a later report leaves it out.
    final DownloadProgress progress = DownloadProgress(
      receivedBytes,
      totalBytes ?? notifier?.value.totalBytes ?? byId(id)?.totalBytes,
    );
    if (notifier == null) {
      _progress[id] = ValueNotifier<DownloadProgress>(progress);
    } else {
      notifier.value = progress;
    }
  }

  void _forgetProgress(String id) {
    final ValueNotifier<DownloadProgress>? notifier = _progress.remove(id);
    if (notifier != null) {
      // Disposed after the frame: a row that is going away may still listen.
      Future<void>.microtask(notifier.dispose);
    }
  }

  Future<void> _store(DownloadItem item) => _guard.run<void>(
    'downloads',
    () {
      final Map<String, Object?> row = item.toRow();
      return _db.execute(_insert, <Object?>[
        row['id'],
        row['url'],
        row['file_name'],
        row['mime_type'],
        row['total_bytes'],
        row['received_bytes'],
        row['status'],
        row['tier'],
        row['saved_path'],
        row['created_at'],
        row['failure'],
        row['resumable'],
        row['referer'],
      ]);
    },
    fallback: () {},
    write: true,
  );

  static void _sort(List<DownloadItem> items) => items.sort(
    (DownloadItem a, DownloadItem b) => b.createdAt.compareTo(a.createdAt),
  );

  @override
  void dispose() {
    for (final ValueNotifier<DownloadProgress> notifier in _progress.values) {
      notifier.dispose();
    }
    _progress.clear();
    super.dispose();
  }
}
