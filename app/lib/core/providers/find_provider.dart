import 'dart:async';

import 'package:flutter/foundation.dart';

import '../contracts/browser_engine.dart';
import '../models/tab_model.dart';
import 'tabs_provider.dart';

/// Where find in page stands.
@immutable
class FindState {
  const FindState({
    this.tabId,
    this.query = '',
    this.activeMatch = 0,
    this.totalMatches = 0,
    this.counted = false,
  });

  /// The tab being searched; null while the find bar is closed.
  final String? tabId;
  final String query;

  /// The highlighted match, counted from zero.
  final int activeMatch;
  final int totalMatches;

  /// True once the web view has reported on [query].
  final bool counted;

  bool get isOpen => tabId != null;

  @override
  bool operator ==(Object other) =>
      other is FindState &&
      other.tabId == tabId &&
      other.query == query &&
      other.activeMatch == activeMatch &&
      other.totalMatches == totalMatches &&
      other.counted == counted;

  @override
  int get hashCode =>
      Object.hash(tabId, query, activeMatch, totalMatches, counted);
}

/// Find in page for the showing tab. It closes itself when another tab is
/// shown or the page's address changes.
class FindProvider extends ValueNotifier<FindState> {
  FindProvider({required this._engine, required this._tabs})
    : super(const FindState()) {
    _tabs.onFindResult = _onResult;
    _tabs.addListener(_onTabs);
  }

  final BrowserEngine _engine;
  final TabsProvider _tabs;

  /// The address that was showing when the bar opened.
  String _url = '';

  /// Opens the bar over the showing page. A blank tab has nothing to search.
  void open() {
    final TabModel tab = _tabs.activeTab;
    if (tab.isBlank) {
      return;
    }
    _url = tab.url;
    value = FindState(tabId: tab.id);
  }

  void search(String query) {
    final String? tabId = value.tabId;
    if (tabId == null || query == value.query) {
      return;
    }
    value = FindState(tabId: tabId, query: query);
    unawaited(_engine.findAll(tabId, query));
  }

  void next() => _move(forward: true);

  void previous() => _move(forward: false);

  void _move({required bool forward}) {
    final String? tabId = value.tabId;
    if (tabId != null && value.totalMatches > 0) {
      unawaited(_engine.findNext(tabId, forward: forward));
    }
  }

  /// Closes the bar and removes the highlights.
  void close() {
    final String? tabId = value.tabId;
    if (tabId == null) {
      return;
    }
    value = const FindState();
    unawaited(_engine.clearMatches(tabId));
  }

  void _onResult(FindResult result) {
    // A late report for a closed bar or an emptied field changes nothing.
    if (result.tabId != value.tabId || value.query.isEmpty) {
      return;
    }
    value = FindState(
      tabId: value.tabId,
      query: value.query,
      activeMatch: result.activeMatch,
      totalMatches: result.totalMatches,
      counted: result.isDone || result.totalMatches > 0,
    );
  }

  void _onTabs() {
    if (value.isOpen &&
        (_tabs.activeTab.id != value.tabId || _tabs.activeTab.url != _url)) {
      close();
    }
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabs);
    _tabs.onFindResult = null;
    super.dispose();
  }
}
