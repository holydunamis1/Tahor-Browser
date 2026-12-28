import 'package:flutter/foundation.dart';

import '../models/history_entry.dart';
import '../services/history_service.dart';

/// The history list, newest first, for the screen.
class HistoryProvider extends ValueNotifier<List<HistoryEntry>> {
  HistoryProvider(this._service) : super(_service.entries);

  final HistoryService _service;
  bool _disposed = false;

  // A write can outlive the screen tree; there is then nobody left to tell.
  void _publish() {
    if (!_disposed) {
      value = _service.entries;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> record(Uri url, {String? title, bool private = false}) async {
    if (await _service.record(url, title: title, private: private)) {
      _publish();
    }
  }

  Future<void> retitle(Uri url, String title) async {
    if (await _service.retitle(url, title)) {
      _publish();
    }
  }

  /// Takes back a visit just recorded for an address that was a file.
  Future<void> forget(Uri url) async {
    if (await _service.forgetLatest(url)) {
      _publish();
    }
  }

  List<HistoryEntry> search(String query) => _service.search(query);

  Future<void> delete(String id) async {
    await _service.delete(id);
    _publish();
  }

  Future<void> clear() async {
    await _service.clear();
    _publish();
  }
}
