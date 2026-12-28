import '../contracts/local_database.dart';
import '../models/history_entry.dart';
import '../storage/persistence_guard.dart';

/// The visited pages: the `history` table, kept in memory as well.
///
/// Nothing is recorded unless the person has turned history on, and nothing
/// from a private tab ever is.
class HistoryService {
  HistoryService(
    this._db,
    this._guard, {
    required this._enabled,
    this.rowCap = 5000,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Database migration step 4.
  static const List<String> createStatements = <String>[
    'CREATE TABLE IF NOT EXISTS history ('
        'id TEXT PRIMARY KEY NOT NULL, '
        'url TEXT NOT NULL, '
        'title TEXT NOT NULL DEFAULT \'\', '
        'host TEXT NOT NULL DEFAULT \'\', '
        'visited_at INTEGER NOT NULL)',
    'CREATE INDEX IF NOT EXISTS history_visited_at ON history (visited_at)',
  ];

  /// The same address again within this long is the same visit.
  static const Duration repeatWindow = Duration(minutes: 30);

  final LocalDatabase _db;
  final PersistenceGuard _guard;
  final bool Function() _enabled;
  final int rowCap;
  final DateTime Function() _clock;
  int _sequence = 0;

  /// Newest first.
  final List<HistoryEntry> _entries = <HistoryEntry>[];

  List<HistoryEntry> get entries => List<HistoryEntry>.unmodifiable(_entries);

  Future<void> load() async {
    final List<DbRow> rows = await _guard.run<List<DbRow>>(
      'history',
      () => _db.query(
        'SELECT * FROM history ORDER BY visited_at DESC LIMIT $rowCap',
      ),
      fallback: () => const <DbRow>[],
    );
    _entries
      ..clear()
      ..addAll(rows.map(HistoryEntry.fromRow).nonNulls);
  }

  /// Records a visit. False when nothing was recorded.
  Future<bool> record(Uri url, {String? title, bool private = false}) async {
    if (private ||
        !_enabled() ||
        !(url.isScheme('http') || url.isScheme('https'))) {
      return false;
    }
    // A name and password written into an address are never kept.
    final String address = url.replace(userInfo: '').toString();
    final DateTime now = _clock();
    final HistoryEntry entry;
    if (_entries.isNotEmpty &&
        _entries.first.url == address &&
        now.difference(_entries.first.visitedAt) < repeatWindow) {
      entry = _entries.removeAt(0).copyWith(title: title, visitedAt: now);
    } else {
      entry = HistoryEntry(
        id: '${now.microsecondsSinceEpoch}-${_sequence++}',
        url: address,
        title: title ?? '',
        host: url.host,
        visitedAt: now,
      );
    }
    _entries.insert(0, entry);
    await _write(entry);
    while (_entries.length > rowCap) {
      await delete(_entries.last.id);
    }
    return true;
  }

  /// A title that arrived after its page was recorded.
  Future<bool> retitle(Uri url, String title) async {
    final String address = url.replace(userInfo: '').toString();
    if (!_enabled() ||
        title.isEmpty ||
        _entries.isEmpty ||
        _entries.first.url != address ||
        _entries.first.title == title) {
      return false;
    }
    _entries.first = _entries.first.copyWith(title: title);
    await _write(_entries.first);
    return true;
  }

  /// Removes the newest entry when it is [url].
  Future<bool> forgetLatest(Uri url) async {
    final String address = url.replace(userInfo: '').toString();
    if (_entries.isEmpty || _entries.first.url != address) {
      return false;
    }
    await delete(_entries.first.id);
    return true;
  }

  List<HistoryEntry> search(String query) {
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return entries;
    }
    return <HistoryEntry>[
      for (final HistoryEntry e in _entries)
        if (e.title.toLowerCase().contains(q) ||
            e.url.toLowerCase().contains(q))
          e,
    ];
  }

  Future<void> delete(String id) async {
    _entries.removeWhere((HistoryEntry e) => e.id == id);
    await _run('DELETE FROM history WHERE id = ?', <Object?>[id]);
  }

  /// Removes visits from [from] up to and including [to].
  Future<void> deleteRange(DateTime from, DateTime to) async {
    _entries.removeWhere(
      (HistoryEntry e) =>
          !e.visitedAt.isBefore(from) && !e.visitedAt.isAfter(to),
    );
    await _run(
      'DELETE FROM history WHERE visited_at >= ? AND visited_at <= ?',
      <Object?>[from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    );
  }

  Future<void> clear() async {
    _entries.clear();
    await _run('DELETE FROM history');
  }

  Future<void> _write(HistoryEntry e) => _run(
    'INSERT OR REPLACE INTO history (id, url, title, host, visited_at) '
    'VALUES (?, ?, ?, ?, ?)',
    <Object?>[e.id, e.url, e.title, e.host, e.visitedAt.millisecondsSinceEpoch],
  );

  Future<void> _run(String sql, [List<Object?> args = const <Object?>[]]) =>
      _guard.run<void>(
        'history',
        () => _db.execute(sql, args),
        fallback: () {},
      );
}
