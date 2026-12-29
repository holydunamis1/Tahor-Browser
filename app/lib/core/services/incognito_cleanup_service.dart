import 'dart:convert';

import '../contracts/browser_engine.dart';
import '../contracts/local_database.dart';
import '../storage/persistence_guard.dart';

/// Remembers which sites private tabs went to, and erases what they left.
///
/// The list is stored, so that what a killed app left behind is erased at the
/// next start.
class IncognitoCleanupService {
  IncognitoCleanupService(this._db, this._guard, this._engine);

  static const String _key = 'private_hosts';

  final LocalDatabase _db;
  final PersistenceGuard _guard;
  final BrowserEngine _engine;
  final Set<String> _hosts = <String>{};

  Set<String> get hosts => Set<String>.unmodifiable(_hosts);

  Future<void> load() async {
    final List<DbRow> rows = await _guard.run<List<DbRow>>(
      'private tabs',
      () => _db.query('SELECT value FROM meta WHERE key = ?', <Object?>[_key]),
      fallback: () => const <DbRow>[],
    );
    if (rows.isEmpty || rows.first['value'] is! String) {
      return;
    }
    try {
      final Object? list = jsonDecode(rows.first['value']! as String);
      if (list is List) {
        _hosts.addAll(list.whereType<String>());
      }
    } on FormatException {
      // An unreadable list names nothing to erase.
    }
  }

  Future<void> note(String host) async {
    if (host.isEmpty || !_hosts.add(host)) {
      return;
    }
    await _save();
  }

  /// Erases what the noted sites stored. A site that could not be erased stays
  /// on the list, to be tried again.
  Future<void> clean() async {
    if (_hosts.isEmpty) {
      return;
    }
    final Set<String> batch = <String>{..._hosts};
    try {
      await _engine.clearIncognitoData(batch);
    } on Exception {
      return;
    }
    _hosts.removeAll(batch);
    await _save();
  }

  Future<void> _save() => _guard.run<void>(
    'private tabs',
    () => _db.execute(
      'INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)',
      <Object?>[_key, jsonEncode(_hosts.toList())],
    ),
    fallback: () {},
  );
}
