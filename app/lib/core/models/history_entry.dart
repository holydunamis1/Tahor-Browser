import 'package:flutter/foundation.dart';

import '../contracts/local_database.dart';

/// One visited page.
@immutable
class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.url,
    required this.title,
    required this.host,
    required this.visitedAt,
  });

  final String id;
  final String url;

  /// Empty when the page has none.
  final String title;
  final String host;
  final DateTime visitedAt;

  String get label => title.isEmpty ? url : title;

  HistoryEntry copyWith({String? title, DateTime? visitedAt}) => HistoryEntry(
    id: id,
    url: url,
    title: title ?? this.title,
    host: host,
    visitedAt: visitedAt ?? this.visitedAt,
  );

  /// Null when the row is not usable.
  static HistoryEntry? fromRow(DbRow row) {
    final Object? id = row['id'];
    final Object? url = row['url'];
    final Object? title = row['title'];
    final Object? host = row['host'];
    final Object? at = row['visited_at'];
    if (id is! String || url is! String || at is! int) {
      return null;
    }
    return HistoryEntry(
      id: id,
      url: url,
      title: title is String ? title : '',
      host: host is String ? host : '',
      visitedAt: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}
