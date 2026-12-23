import 'package:flutter/foundation.dart';

import '../models/history_entry.dart';
import '../services/history_service.dart';

/// The history list, newest first, for the screen.
class HistoryProvider extends ValueNotifier<List<HistoryEntry>> {
  HistoryProvider(this._service) : super(_service.entries);

  final HistoryService _service;

  Future<void> record(Uri url, {String? title, bool private = false}) async {
    if (await _service.record(url, title: title, private: private)) {
      value = _service.entries;
    }
  }

  Future<void> retitle(Uri url, String title) async {
    if (await _service.retitle(url, title)) {
      value = _service.entries;
    }
  }

  List<HistoryEntry> search(String query) => _service.search(query);

  Future<void> delete(String id) async {
    await _service.delete(id);
    value = _service.entries;
  }

  Future<void> clear() async {
    await _service.clear();
    value = _service.entries;
  }
}
