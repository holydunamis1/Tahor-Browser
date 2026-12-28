import '../contracts/local_database.dart';
import '../models/bookmark.dart';
import '../models/bookmark_folder.dart';
import '../storage/persistence_guard.dart';

/// Bookmarks and their folders, stored and kept in memory.
class BookmarkService {
  BookmarkService(this._db, this._guard, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// Database migration step 5.
  static const List<String> createStatements = <String>[
    'CREATE TABLE IF NOT EXISTS bookmarks ('
        'id TEXT PRIMARY KEY NOT NULL, '
        'url TEXT NOT NULL, '
        'title TEXT NOT NULL DEFAULT \'\', '
        'favicon_url TEXT, '
        'created_at INTEGER NOT NULL, '
        'position INTEGER NOT NULL DEFAULT 0, '
        'folder_id TEXT)',
    'CREATE TABLE IF NOT EXISTS bookmark_folders ('
        'id TEXT PRIMARY KEY NOT NULL, '
        'name TEXT NOT NULL, '
        'position INTEGER NOT NULL DEFAULT 0)',
  ];

  final LocalDatabase _db;
  final PersistenceGuard _guard;
  final DateTime Function() _clock;
  int _sequence = 0;

  final List<Bookmark> _bookmarks = <Bookmark>[];
  final List<BookmarkFolder> _folders = <BookmarkFolder>[];

  List<Bookmark> get bookmarks => List<Bookmark>.unmodifiable(_bookmarks);
  List<BookmarkFolder> get folders =>
      List<BookmarkFolder>.unmodifiable(_folders);

  Future<void> load() async {
    final List<DbRow> marks = await _query(
      'SELECT * FROM bookmarks ORDER BY position',
    );
    final List<DbRow> groups = await _query(
      'SELECT * FROM bookmark_folders ORDER BY position',
    );
    _bookmarks
      ..clear()
      ..addAll(marks.map(Bookmark.fromRow).nonNulls);
    _folders
      ..clear()
      ..addAll(groups.map(BookmarkFolder.fromRow).nonNulls);
  }

  Bookmark? byUrl(String url) {
    for (final Bookmark b in _bookmarks) {
      if (b.url == url) {
        return b;
      }
    }
    return null;
  }

  /// Saves a page. One already saved is returned as it is.
  Future<Bookmark> add(
    String url, {
    String title = '',
    String? faviconUrl,
    String? folderId,
  }) async {
    final Bookmark? existing = byUrl(url);
    if (existing != null) {
      return existing;
    }
    final Bookmark bookmark = Bookmark(
      id: _newId(),
      url: url,
      title: title,
      faviconUrl: faviconUrl,
      createdAt: _clock(),
      position: _bookmarks.isEmpty ? 0 : _bookmarks.last.position + 1,
      folderId: folderId,
    );
    _bookmarks.add(bookmark);
    await _write(bookmark);
    return bookmark;
  }

  Future<void> update(Bookmark bookmark) async {
    final int i = _bookmarks.indexWhere((Bookmark b) => b.id == bookmark.id);
    if (i < 0) {
      return;
    }
    _bookmarks[i] = bookmark;
    await _write(bookmark);
  }

  Future<void> remove(String id) async {
    _bookmarks.removeWhere((Bookmark b) => b.id == id);
    await _run('DELETE FROM bookmarks WHERE id = ?', <Object?>[id]);
  }

  /// Null when the name is blank.
  Future<BookmarkFolder?> createFolder(String name) async {
    if (name.trim().isEmpty) {
      return null;
    }
    final BookmarkFolder folder = BookmarkFolder(
      id: _newId(),
      name: name.trim(),
      position: _folders.isEmpty ? 0 : _folders.last.position + 1,
    );
    _folders.add(folder);
    await _writeFolder(folder);
    return folder;
  }

  Future<void> renameFolder(String id, String name) async {
    final int i = _folders.indexWhere((BookmarkFolder f) => f.id == id);
    if (i < 0 || name.trim().isEmpty) {
      return;
    }
    _folders[i] = BookmarkFolder(
      id: id,
      name: name.trim(),
      position: _folders[i].position,
    );
    await _writeFolder(_folders[i]);
  }

  /// Removes a folder. Its bookmarks are kept, outside any folder.
  Future<void> deleteFolder(String id) async {
    for (final Bookmark b in bookmarks) {
      if (b.folderId == id) {
        await update(b.copyWith(folderId: null));
      }
    }
    _folders.removeWhere((BookmarkFolder f) => f.id == id);
    await _run('DELETE FROM bookmark_folders WHERE id = ?', <Object?>[id]);
  }

  String _newId() => '${_clock().microsecondsSinceEpoch}-${_sequence++}';

  Future<void> _write(Bookmark b) => _run(
    'INSERT OR REPLACE INTO bookmarks (id, url, title, favicon_url, '
    'created_at, position, folder_id) VALUES (?, ?, ?, ?, ?, ?, ?)',
    <Object?>[
      b.id,
      b.url,
      b.title,
      b.faviconUrl,
      b.createdAt.millisecondsSinceEpoch,
      b.position,
      b.folderId,
    ],
  );

  Future<void> _writeFolder(BookmarkFolder f) => _run(
    'INSERT OR REPLACE INTO bookmark_folders (id, name, position) '
    'VALUES (?, ?, ?)',
    <Object?>[f.id, f.name, f.position],
  );

  Future<List<DbRow>> _query(String sql) => _guard.run<List<DbRow>>(
    'bookmarks',
    () => _db.query(sql),
    fallback: () => const <DbRow>[],
  );

  Future<void> _run(String sql, List<Object?> args) => _guard.run<void>(
    'bookmarks',
    () => _db.execute(sql, args),
    fallback: () {},
  );
}
