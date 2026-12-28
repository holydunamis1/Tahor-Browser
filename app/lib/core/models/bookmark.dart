import 'package:flutter/foundation.dart';

import '../contracts/local_database.dart';

const Object _keep = Object();

/// A saved page. A null [folderId] means it is not in a folder.
@immutable
class Bookmark {
  const Bookmark({
    required this.id,
    required this.url,
    required this.title,
    required this.createdAt,
    required this.position,
    this.faviconUrl,
    this.folderId,
  });

  final String id;
  final String url;
  final String title;
  final String? faviconUrl;
  final DateTime createdAt;
  final int position;
  final String? folderId;

  String get label => title.isEmpty ? url : title;

  Bookmark copyWith({
    String? url,
    String? title,
    int? position,
    Object? folderId = _keep,
  }) => Bookmark(
    id: id,
    url: url ?? this.url,
    title: title ?? this.title,
    faviconUrl: faviconUrl,
    createdAt: createdAt,
    position: position ?? this.position,
    folderId: identical(folderId, _keep) ? this.folderId : folderId as String?,
  );

  static Bookmark? fromRow(DbRow row) {
    final Object? id = row['id'];
    final Object? url = row['url'];
    final Object? title = row['title'];
    final Object? favicon = row['favicon_url'];
    final Object? created = row['created_at'];
    final Object? position = row['position'];
    final Object? folder = row['folder_id'];
    if (id is! String || url is! String) {
      return null;
    }
    return Bookmark(
      id: id,
      url: url,
      title: title is String ? title : '',
      faviconUrl: favicon is String ? favicon : null,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        created is int ? created : 0,
      ),
      position: position is int ? position : 0,
      folderId: folder is String ? folder : null,
    );
  }
}
