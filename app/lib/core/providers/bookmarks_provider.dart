import 'package:flutter/foundation.dart';

import '../models/bookmark.dart';
import '../models/bookmark_folder.dart';
import '../services/bookmark_service.dart';

/// Bookmarks and folders for the screens. Listeners hear of every change.
class BookmarksProvider extends ChangeNotifier {
  BookmarksProvider(this._service);

  final BookmarkService _service;
  bool _disposed = false;

  @override
  void notifyListeners() {
    // A write can finish after the app has let go of the provider.
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  List<Bookmark> get bookmarks => _service.bookmarks;
  List<BookmarkFolder> get folders => _service.folders;

  Bookmark? byUrl(String url) => _service.byUrl(url);

  bool isBookmarked(String url) => byUrl(url) != null;

  Future<Bookmark> add(
    String url, {
    String title = '',
    String? faviconUrl,
  }) async {
    final Future<Bookmark> added = _service.add(
      url,
      title: title,
      faviconUrl: faviconUrl,
    );
    notifyListeners();
    return added;
  }

  Future<void> update(Bookmark bookmark) => _changed(_service.update(bookmark));

  Future<void> remove(String id) => _changed(_service.remove(id));

  Future<BookmarkFolder?> createFolder(String name) async {
    final BookmarkFolder? folder = await _service.createFolder(name);
    notifyListeners();
    return folder;
  }

  Future<void> renameFolder(String id, String name) =>
      _changed(_service.renameFolder(id, name));

  Future<void> deleteFolder(String id) => _changed(_service.deleteFolder(id));

  // Memory is changed before the first await, so listeners can be told at once
  // and again when the write is done.
  Future<void> _changed(Future<void> write) async {
    notifyListeners();
    await write;
    notifyListeners();
  }
}
