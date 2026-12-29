import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/history_entry.dart';
import '../models/tab_model.dart';
import '../services/suggestion_service.dart';
import 'bookmarks_provider.dart';
import 'history_provider.dart';
import 'tabs_provider.dart';

/// The suggestions for what is in the address bar.
class SuggestionProvider extends ValueNotifier<List<Suggestion>> {
  SuggestionProvider({
    required this._bookmarks,
    required this._history,
    required this._tabs,
    required this._historyEnabled,
    this._service = const SuggestionService(),
  }) : super(const <Suggestion>[]);

  /// How long typing has to pause before the list is worked out.
  static const Duration pause = Duration(milliseconds: 100);

  final BookmarksProvider _bookmarks;
  final HistoryProvider _history;
  final TabsProvider _tabs;
  final bool Function() _historyEnabled;
  final SuggestionService _service;
  Timer? _timer;

  List<HistoryEntry> get _visits =>
      _historyEnabled() ? _history.value : const <HistoryEntry>[];

  void query(String typed) {
    _timer?.cancel();
    _timer = Timer(pause, () {
      value = _service.suggest(
        typed,
        bookmarks: _bookmarks.bookmarks,
        history: _visits,
        tabs: _tabs.value.tabs,
        currentTabId: _tabs.value.activeTab.id,
      );
    });
  }

  /// [typed] completed to a host the person knows.
  String? complete(String typed) => _service.complete(typed, <String>[
    for (final b in _bookmarks.bookmarks) b.url,
    for (final HistoryEntry h in _visits) h.url,
    for (final TabModel t in _tabs.value.tabs)
      if (!t.isIncognito) t.url,
  ]);

  void clear() {
    _timer?.cancel();
    value = const <Suggestion>[];
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
