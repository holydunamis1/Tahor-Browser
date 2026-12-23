import 'package:flutter/foundation.dart';

import '../contracts/local_database.dart';

/// A named group of bookmarks. Folders do not nest.
@immutable
class BookmarkFolder {
  const BookmarkFolder({
    required this.id,
    required this.name,
    required this.position,
  });

  final String id;
  final String name;
  final int position;

  static BookmarkFolder? fromRow(DbRow row) {
    final Object? id = row['id'];
    final Object? name = row['name'];
    final Object? position = row['position'];
    if (id is! String || name is! String) {
      return null;
    }
    return BookmarkFolder(
      id: id,
      name: name,
      position: position is int ? position : 0,
    );
  }
}
