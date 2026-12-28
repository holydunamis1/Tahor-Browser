import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../constants/app_constants.dart';
import '../contracts/browser_engine.dart';
import '../error/error_taxonomy.dart';
import '../models/session_snapshot.dart';
import '../models/tab_model.dart';
import '../utils/url_utils.dart';

const Object _keep = Object();

/// What is happening in a tab right now. It is not saved.
@immutable
class TabRuntime {
  const TabRuntime({
    this.progress = 0,
    this.isLoading = false,
    this.canGoBack = false,
    this.canGoForward = false,
    this.error,
  });

  /// Load progress from 0 to 1.
  final double progress;
  final bool isLoading;
  final bool canGoBack;
  final bool canGoForward;

  /// The error that stopped the page from loading, if any.
  final AppError? error;

  TabRuntime copyWith({
    double? progress,
    bool? isLoading,
    bool? canGoBack,
    bool? canGoForward,
    Object? error = _keep,
  }) {
    return TabRuntime(
      progress: progress ?? this.progress,
      isLoading: isLoading ?? this.isLoading,
      canGoBack: canGoBack ?? this.canGoBack,
      canGoForward: canGoForward ?? this.canGoForward,
      error: identical(error, _keep) ? this.error : error as AppError?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TabRuntime &&
      other.progress == progress &&
      other.isLoading == isLoading &&
      other.canGoBack == canGoBack &&
      other.canGoForward == canGoForward &&
      other.error == error;

  @override
  int get hashCode =>
      Object.hash(progress, isLoading, canGoBack, canGoForward, error);
}

/// Something the browser offers about the page in a tab.
@immutable
sealed class TabSuggestion {
  const TabSuggestion();
}

/// The secure version of an address would not load. [httpUri] is the address
/// that was typed or tapped; the person may continue over plain HTTP.
final class HttpsUnavailable extends TabSuggestion {
  const HttpsUnavailable(this.httpUri);

  final Uri httpUri;

  @override
  bool operator ==(Object other) =>
      other is HttpsUnavailable && other.httpUri == httpUri;

  @override
  int get hashCode => Object.hash(HttpsUnavailable, httpUri);
}

/// The site's certificate was refused and the page did not load. The person
/// may continue to [url]'s host anyway, for this session.
final class CertificateProblem extends TabSuggestion {
  const CertificateProblem(this.url, this.detail);

  final Uri url;
  final String detail;

  @override
  bool operator ==(Object other) =>
      other is CertificateProblem && other.url == url && other.detail == detail;

  @override
  int get hashCode => Object.hash(CertificateProblem, url, detail);
}

/// The site refuses embedded web views (Google's sign-in): the person may
/// open [uri] in the system browser.
final class UseSystemBrowser extends TabSuggestion {
  const UseSystemBrowser(this.uri);

  final Uri uri;

  @override
  bool operator ==(Object other) =>
      other is UseSystemBrowser && other.uri == uri;

  @override
  int get hashCode => Object.hash(UseSystemBrowser, uri);
}

/// The open tabs, which one is showing, and what each is doing.
@immutable
class TabsState {
  const TabsState({
    required this.tabs,
    required this.activeIndex,
    this.runtime = const <String, TabRuntime>{},
    this.live = const <String>[],
    this.suggestions = const <String, TabSuggestion>{},
  });

  final List<TabModel> tabs;
  final int activeIndex;
  final Map<String, TabRuntime> runtime;

  /// The tabs that have a web view right now, least recently used first. The
  /// rest are hibernated: saved to disk and released.
  final List<String> live;

  /// What the browser offers about the page in each tab, if anything.
  final Map<String, TabSuggestion> suggestions;

  TabSuggestion? suggestionOf(String tabId) => suggestions[tabId];

  bool isLive(String tabId) => live.contains(tabId);

  TabsState copyWith({
    List<TabModel>? tabs,
    int? activeIndex,
    Map<String, TabRuntime>? runtime,
    List<String>? live,
    Map<String, TabSuggestion>? suggestions,
  }) => TabsState(
    tabs: tabs ?? this.tabs,
    activeIndex: activeIndex ?? this.activeIndex,
    runtime: runtime ?? this.runtime,
    live: live ?? this.live,
    suggestions: suggestions ?? this.suggestions,
  );

  TabModel get activeTab => tabs[activeIndex];

  TabRuntime runtimeOf(String tabId) => runtime[tabId] ?? const TabRuntime();

  TabRuntime get activeRuntime => runtimeOf(activeTab.id);

  @override
  bool operator ==(Object other) =>
      other is TabsState &&
      other.activeIndex == activeIndex &&
      listEquals(other.tabs, tabs) &&
      listEquals(other.live, live) &&
      mapEquals(other.runtime, runtime) &&
      mapEquals(other.suggestions, suggestions);

  @override
  int get hashCode => Object.hash(
    activeIndex,
    Object.hashAll(tabs),
    Object.hashAll(live),
    Object.hashAll(runtime.entries.map((e) => Object.hash(e.key, e.value))),
    Object.hashAll(suggestions.entries.map((e) => Object.hash(e.key, e.value))),
  );
}

typedef TabIdGenerator = String Function();

/// Owns the tab list and the active index. The engine owns the live web
/// views and reports what happens in them as events, which this consumes.
/// There is always at least one tab.
class TabsProvider extends ValueNotifier<TabsState> {
  TabsProvider({
    required this._engine,
    required this._searchEngine,
    TabIdGenerator? idGenerator,
    this._takePendingUpgrade,
    this._needsSystemBrowser,
    this._isEmbeddedBlock,
  }) : _newId = idGenerator ?? _sequentialIds(),
       super(const TabsState(tabs: <TabModel>[], activeIndex: 0)) {
    final TabModel first = TabModel(id: _newId());
    value = TabsState(
      tabs: <TabModel>[first],
      activeIndex: 0,
      live: <String>[first.id],
    );
  }

  final BrowserEngine _engine;
  final SearchEngine Function() _searchEngine;
  final TabIdGenerator _newId;
  final Uri? Function(String tabId)? _takePendingUpgrade;
  final bool Function(Uri url)? _needsSystemBrowser;
  final bool Function(Uri url, int status)? _isEmbeddedBlock;

  /// Hosts whose "open in the system browser" offer was dismissed, for this
  /// session.
  final Set<String> _dismissedHosts = <String>{};

  /// Told of each page that finished loading, and of a title that arrives
  /// for it; set where history is kept.
  void Function(Uri url, String? title, {required bool private})? onVisit;
  void Function(Uri url, String title)? onVisitTitle;

  /// Told of an address that turned out to be a file, not a page.
  void Function(Uri url)? onNotAPage;

  /// The page each tab last finished, and the one before it.
  final Map<String, (String, String?)> _lastPages =
      <String, (String, String?)>{};
  final Map<String, (String, String?)> _earlierPages =
      <String, (String, String?)>{};

  /// Addresses a navigation turned into a download. A web view reports them
  /// as pages, before or after it says they are files.
  final Set<String> _files = <String>{};

  /// A navigation in [id] to [url] became a download: the tab goes back to the
  /// page it shows, or to blank when there is none. Returns that page's
  /// address.
  Uri? downloadStarted(String id, Uri url) {
    final String file = url.toString();
    _files.add(file);
    if (_lastPages[id]?.$1 == file) {
      final (String, String?)? earlier = _earlierPages[id];
      if (earlier == null) {
        _lastPages.remove(id);
      } else {
        _lastPages[id] = earlier;
      }
    }
    onNotAPage?.call(url);
    final (String, String?)? page = _lastPages[id];
    if (_tabWith(id)?.url == file) {
      _apply(
        id,
        tab: (TabModel t) => t.copyWith(url: page?.$1 ?? '', title: page?.$2),
        runtime: (TabRuntime r) => r.copyWith(isLoading: false, progress: 1),
      );
    }
    return page == null ? null : Uri.tryParse(page.$1);
  }

  /// Told how a find-in-page search stands; set by the find provider.
  void Function(FindResult result)? onFindResult;

  /// Tabs closed this session, newest last, for Reopen closed tab. Private
  /// tabs are never kept.
  final List<TabModel> _closed = <TabModel>[];

  /// How many closed tabs are remembered.
  static const int closedTabLimit = 10;

  bool get canReopenClosed => _closed.isNotEmpty;

  /// Saved state waiting for a tab's view to be built; each is used once.
  final Map<String, Uint8List> _pendingRestore = <String, Uint8List>{};

  /// Windows pages opened: the engine's handle, waiting for the tab's view to
  /// be built (used once, like [_pendingRestore]).
  final Map<String, int> _pendingWindows = <String, int>{};

  /// Tabs a page opened with `window.open`; only these may close themselves.
  final Set<String> _openedByPage = <String>{};

  /// How many times each tab's view was rebuilt after its renderer was lost.
  /// Part of the view's key, so a new number mounts a new view.
  final Map<String, int> _generations = <String, int>{};

  static TabIdGenerator _sequentialIds() {
    final String base = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    int next = 0;
    return () => '$base-${next++}';
  }

  TabModel get activeTab => value.activeTab;

  /// Opens a tab and returns its id, or null when [AppConstants.maxTabs] tabs
  /// are already open.
  String? openTab({Uri? url, bool isIncognito = false, bool select = true}) {
    if (value.tabs.length >= AppConstants.maxTabs) {
      return null;
    }
    final TabModel tab = TabModel(
      id: _newId(),
      url: url?.toString() ?? '',
      isIncognito: isIncognito,
    );
    final List<TabModel> tabs = <TabModel>[...value.tabs, tab];
    value = value.copyWith(
      tabs: tabs,
      activeIndex: select ? tabs.length - 1 : value.activeIndex,
      live: <String>[...value.live, tab.id],
    );
    return tab.id;
  }

  /// Opens the tab for a window a page asked for. The tab's view is built as
  /// that window. Null when [AppConstants.maxTabs] tabs are open or [opener]
  /// is unknown. A window opened from a private tab is private.
  String? openWindowTab({
    required String openerTabId,
    required int windowId,
    Uri? url,
  }) {
    final int openerIndex = value.tabs.indexWhere(
      (TabModel t) => t.id == openerTabId,
    );
    if (openerIndex < 0) {
      return null;
    }
    if (value.tabs.length >= AppConstants.maxTabs) {
      return null;
    }
    final TabModel tab = TabModel(
      id: _newId(),
      url: url?.toString() ?? '',
      isIncognito: value.tabs[openerIndex].isIncognito,
    );
    // Recorded before the tab exists in the state, so the first build of its
    // view already knows it is a window.
    _pendingWindows[tab.id] = windowId;
    _openedByPage.add(tab.id);
    final List<TabModel> tabs = <TabModel>[...value.tabs, tab];
    value = value.copyWith(
      tabs: tabs,
      activeIndex: tabs.length - 1,
      live: <String>[...value.live, tab.id],
    );
    return tab.id;
  }

  /// True while [tabId] is a window waiting for its view. Such a tab has no
  /// address yet but is not a blank tab.
  bool hasPendingWindow(String tabId) => _pendingWindows.containsKey(tabId);

  /// True for a tab a page opened as a window, for as long as it exists. Its
  /// view must stay mounted even while the tab has no address: the window's
  /// first reports can be about progress or the title, before any page start,
  /// and a view that is unmounted at that point is lost for good.
  bool isWindowTab(String tabId) => _openedByPage.contains(tabId);

  /// The page in [tabId] closed itself. Only a tab a page opened is closed.
  void closeWindowTab(String tabId) {
    if (_openedByPage.contains(tabId)) {
      closeTab(tabId);
    }
  }

  void _forgetWindow(String tabId) {
    _pendingWindows.remove(tabId);
    _openedByPage.remove(tabId);
    _generations.remove(tabId);
  }

  /// How many times the view of [tabId] was rebuilt after losing its renderer.
  int generationOf(String tabId) => _generations[tabId] ?? 0;

  /// Throws away the view of [tabId] and builds a new one, which loads
  /// [restoredState] if there is any and the tab's address if not. For a
  /// view whose renderer is gone.
  void remountView(String tabId, {Uint8List? restoredState}) {
    if (!value.tabs.any((TabModel t) => t.id == tabId)) {
      return;
    }
    _pendingWindows.remove(tabId);
    _pendingRestore.remove(tabId);
    if (restoredState != null) {
      _pendingRestore[tabId] = restoredState;
    }
    _generations[tabId] = generationOf(tabId) + 1;
    if (!value.isLive(tabId)) {
      value = value.copyWith(live: <String>[...value.live, tabId]);
      return;
    }
    notifyListeners();
  }

  /// The page at [url] in [tabId] was refused for its certificate.
  void showCertificateProblem(String tabId, Uri url, String detail) =>
      _suggest(tabId, CertificateProblem(url, detail));

  /// Closes a tab. Closing the last one leaves a new blank tab. Closing the
  /// showing tab shows the one that takes its place.
  void closeTab(String id) {
    final int index = value.tabs.indexWhere((TabModel t) => t.id == id);
    if (index < 0) {
      return;
    }
    unawaited(_engine.dispose(id));
    _pendingRestore.remove(id);
    _forgetWindow(id);
    _remember(value.tabs[index]);
    final List<String> live = <String>[...value.live]..remove(id);
    final List<TabModel> tabs = <TabModel>[...value.tabs]..removeAt(index);
    final Map<String, TabRuntime> runtime = <String, TabRuntime>{
      ...value.runtime,
    }..remove(id);
    final Map<String, TabSuggestion> suggestions = <String, TabSuggestion>{
      ...value.suggestions,
    }..remove(id);
    if (tabs.isEmpty) {
      final TabModel fresh = TabModel(id: _newId());
      value = TabsState(
        tabs: <TabModel>[fresh],
        activeIndex: 0,
        runtime: runtime,
        live: <String>[fresh.id],
      );
      return;
    }
    int active = value.activeIndex;
    if (index < active) {
      active -= 1;
    } else if (index == active) {
      active = math.min(active, tabs.length - 1);
    }
    value = TabsState(
      tabs: tabs,
      activeIndex: active,
      runtime: runtime,
      live: live,
      suggestions: suggestions,
    );
  }

  void _remember(TabModel tab) {
    if (tab.isIncognito || tab.isBlank) {
      return;
    }
    _closed.add(tab);
    while (_closed.length > closedTabLimit) {
      _closed.removeAt(0);
    }
  }

  /// Closes every tab and leaves one new blank tab. The tabs closed are
  /// remembered for [reopenClosedTab], newest last.
  void closeAllTabs() {
    for (final TabModel tab in value.tabs) {
      unawaited(_engine.dispose(tab.id));
      _remember(tab);
    }
    _pendingRestore.clear();
    _pendingWindows.clear();
    _openedByPage.clear();
    final TabModel fresh = TabModel(id: _newId());
    value = TabsState(
      tabs: <TabModel>[fresh],
      activeIndex: 0,
      live: <String>[fresh.id],
    );
  }

  /// Brings back the tab closed last and shows it. Returns its id, or null when
  /// there is none or [AppConstants.maxTabs] tabs are open.
  String? reopenClosedTab() {
    if (_closed.isEmpty || value.tabs.length >= AppConstants.maxTabs) {
      return null;
    }
    final TabModel tab = _closed.removeLast();
    // A tab that is the only blank one is replaced, so reopening after Close
    // all does not leave an empty tab behind.
    final bool replaceBlank =
        value.tabs.length == 1 && value.tabs.first.isBlank;
    final List<TabModel> tabs = replaceBlank
        ? <TabModel>[tab]
        : <TabModel>[...value.tabs, tab];
    if (replaceBlank) {
      unawaited(_engine.dispose(value.tabs.first.id));
    }
    value = TabsState(
      tabs: tabs,
      activeIndex: tabs.length - 1,
      runtime: replaceBlank ? const <String, TabRuntime>{} : value.runtime,
      live: <String>[if (!replaceBlank) ...value.live, tab.id],
      suggestions: replaceBlank
          ? const <String, TabSuggestion>{}
          : value.suggestions,
    );
    return tab.id;
  }

  void selectTab(String id) {
    final int index = value.tabs.indexWhere((TabModel t) => t.id == id);
    if (index < 0 || index == value.activeIndex) {
      return;
    }
    final String chosen = value.tabs[index].id;
    value = value.copyWith(
      activeIndex: index,
      // A tab that is already live becomes the most recently used. A
      // hibernated one is woken by the lifecycle service, which then calls
      // [markLive], so its view is never built without its saved state.
      live: value.isLive(chosen)
          ? <String>[...value.live.where((String t) => t != chosen), chosen]
          : value.live,
    );
  }

  /// Opens what was typed in the showing tab: a page, or a search. Returns
  /// the decision so the caller can explain a refusal.
  ResolvedInput navigate(String text) {
    final ResolvedInput resolved = resolveInput(text, _searchEngine());
    final Uri? uri = resolved.uri;
    if (resolved.kind == InputKind.refused || uri == null) {
      return resolved;
    }
    final TabModel tab = value.activeTab;
    if (tab.isBlank) {
      // No web view exists yet; it is built with this address.
      _apply(tab.id, tab: (TabModel t) => t.copyWith(url: uri.toString()));
    } else {
      unawaited(_engine.load(tab.id, uri));
    }
    return resolved;
  }

  void goBack() => unawaited(_engine.goBack(value.activeTab.id));
  void goForward() => unawaited(_engine.goForward(value.activeTab.id));
  void reload() => unawaited(_engine.reload(value.activeTab.id));
  void stop() => unawaited(_engine.stop(value.activeTab.id));

  /// What a tab's web view is created from. Saved state given to [markLive]
  /// stays available until the view reports its first event, so a build that
  /// is thrown away before the view exists cannot lose it.
  TabViewConfig configFor(TabModel tab) {
    return TabViewConfig(
      tabId: tab.id,
      initialUrl: tab.isBlank ? null : Uri.tryParse(tab.url),
      isIncognito: tab.isIncognito,
      viewMode: tab.viewMode,
      restoredState: _pendingRestore[tab.id],
      restoreScrollY: tab.scrollY,
      windowId: _pendingWindows[tab.id],
    );
  }

  /// Gives a tab a web view, optionally restored from [restoredState]. Ignored
  /// for unknown tabs.
  void markLive(String tabId, {Uint8List? restoredState}) {
    if (!value.tabs.any((TabModel t) => t.id == tabId)) {
      return;
    }
    if (restoredState != null) {
      _pendingRestore[tabId] = restoredState;
    }
    if (value.isLive(tabId)) {
      return;
    }
    value = value.copyWith(live: <String>[...value.live, tabId]);
  }

  /// Releases a tab's view; its saved state stays on disk. The showing tab
  /// cannot be hibernated.
  void markHibernated(String tabId) {
    if (!value.isLive(tabId) || value.activeTab.id == tabId) {
      return;
    }
    _pendingRestore.remove(tabId);
    value = value.copyWith(live: <String>[...value.live]..remove(tabId));
  }

  /// Records where a tab was scrolled to, and the key of its saved state.
  void recordSaved(String tabId, {double? scrollY, String? stateKey}) {
    _apply(
      tabId,
      tab: (TabModel t) =>
          t.copyWith(scrollY: scrollY, stateKey: stateKey ?? t.stateKey),
    );
  }

  /// Replaces every tab with the ones in [snapshot]. Only the showing tab gets
  /// a view; the rest wake when selected. An empty snapshot changes nothing.
  void restore(SessionSnapshot snapshot) {
    if (snapshot.isEmpty) {
      return;
    }
    for (final TabModel old in value.tabs) {
      unawaited(_engine.dispose(old.id));
    }
    _pendingRestore.clear();
    _pendingWindows.clear();
    _openedByPage.clear();
    _generations.clear();
    final List<TabModel> tabs = snapshot.tabs.length > AppConstants.maxTabs
        ? snapshot.tabs.sublist(0, AppConstants.maxTabs)
        : snapshot.tabs;
    final int active = math.min(snapshot.activeIndex, tabs.length - 1);
    value = TabsState(
      tabs: tabs,
      activeIndex: active,
      live: <String>[tabs[active].id],
    );
  }

  /// The widget that shows [tab], reporting back to this provider.
  Widget buildView(TabModel tab) =>
      _engine.buildTab(configFor(tab), handleEvent);

  /// Applies something that happened in a tab. Unknown tabs are ignored.
  TabModel? _tabWith(String id) =>
      value.tabs.where((TabModel t) => t.id == id).firstOrNull;

  void handleEvent(TabEvent event) {
    // The view exists, so it has used any saved state it was given.
    _pendingRestore.remove(event.tabId);
    _pendingWindows.remove(event.tabId);
    switch (event) {
      case PageStarted(:final Uri url):
        // Going there again is a new navigation.
        _files.remove(url.toString());
        _apply(
          event.tabId,
          tab: (TabModel t) => t.copyWith(url: url.toString()),
          runtime: (TabRuntime r) =>
              r.copyWith(isLoading: true, progress: 0, error: null),
        );
        _suggest(
          event.tabId,
          (_needsSystemBrowser?.call(url) ?? false) &&
                  !_dismissedHosts.contains(url.host.toLowerCase())
              ? UseSystemBrowser(url)
              : null,
        );
      case ProgressChanged(:final double progress):
        _apply(
          event.tabId,
          runtime: (TabRuntime r) =>
              r.copyWith(progress: progress.clamp(0.0, 1.0).toDouble()),
        );
      case PageFinished(:final Uri url):
        // The secure version loaded: forget that it was an upgrade.
        _takePendingUpgrade?.call(event.tabId);
        if (_files.contains(url.toString())) {
          _apply(
            event.tabId,
            runtime: (TabRuntime r) =>
                r.copyWith(isLoading: false, progress: 1),
          );
          return;
        }
        _apply(
          event.tabId,
          tab: (TabModel t) => t.copyWith(url: url.toString()),
          runtime: (TabRuntime r) => r.copyWith(isLoading: false, progress: 1),
        );
        final TabModel? done = _tabWith(event.tabId);
        // A page that failed to load was not visited.
        if (done != null && value.runtimeOf(event.tabId).error == null) {
          final (String, String?)? last = _lastPages[event.tabId];
          if (last != null && last.$1 != done.url) {
            _earlierPages[event.tabId] = last;
          }
          _lastPages[event.tabId] = (done.url, done.title);
          onVisit?.call(url, done.title, private: done.isIncognito);
        }
      case TitleChanged(:final String? title):
        _apply(event.tabId, tab: (TabModel t) => t.copyWith(title: title));
        final TabModel? named = _tabWith(event.tabId);
        final Uri? at = named == null || named.isIncognito
            ? null
            : Uri.tryParse(named.url);
        if (at != null && title != null) {
          onVisitTitle?.call(at, title);
        }
      case FaviconChanged(:final String? faviconUrl):
        _apply(
          event.tabId,
          tab: (TabModel t) => t.copyWith(faviconUrl: faviconUrl),
        );
      case NavigationStateChanged(
        :final bool canGoBack,
        :final bool canGoForward,
        :final Uri? url,
      ):
        _apply(
          event.tabId,
          tab: url == null || _files.contains(url.toString())
              ? null
              : (TabModel t) => t.copyWith(url: url.toString()),
          runtime: (TabRuntime r) =>
              r.copyWith(canGoBack: canGoBack, canGoForward: canGoForward),
        );
      case ErrorOccurred(:final AppError error, :final bool isMainFrame):
        if (isMainFrame) {
          _apply(
            event.tabId,
            runtime: (TabRuntime r) =>
                r.copyWith(isLoading: false, error: error),
          );
          final Uri? upgraded = _takePendingUpgrade?.call(event.tabId);
          // With no network at all the secure version is not the problem.
          if (upgraded != null && error.code != 'network.offline') {
            _suggest(event.tabId, HttpsUnavailable(upgraded));
          }
        }
      case FindResult():
        onFindResult?.call(event);
      case HttpErrorReceived(
        :final Uri url,
        :final int statusCode,
        :final bool isMainFrame,
      ):
        if (isMainFrame &&
            (_isEmbeddedBlock?.call(url, statusCode) ?? false) &&
            !_dismissedHosts.contains(url.host.toLowerCase())) {
          _suggest(event.tabId, UseSystemBrowser(url));
        }
    }
  }

  /// Sets or clears what is offered about the page in [tabId].
  void _suggest(String tabId, TabSuggestion? suggestion) {
    if (!value.tabs.any((TabModel t) => t.id == tabId)) {
      return;
    }
    if (value.suggestions[tabId] == suggestion) {
      return;
    }
    final Map<String, TabSuggestion> next = <String, TabSuggestion>{
      ...value.suggestions,
    };
    if (suggestion == null) {
      next.remove(tabId);
    } else {
      next[tabId] = suggestion;
    }
    value = value.copyWith(suggestions: next);
  }

  /// The person closed the offer in [tabId]. An offer to use the system
  /// browser is not made again for that site in this session.
  void dismissSuggestion(String tabId) {
    final TabSuggestion? current = value.suggestions[tabId];
    if (current is UseSystemBrowser) {
      _dismissedHosts.add(current.uri.host.toLowerCase());
    }
    _suggest(tabId, null);
  }

  /// Changes one tab and its runtime state in a single notification.
  void _apply(
    String tabId, {
    TabModel Function(TabModel)? tab,
    TabRuntime Function(TabRuntime)? runtime,
  }) {
    final int index = value.tabs.indexWhere((TabModel t) => t.id == tabId);
    if (index < 0) {
      return;
    }
    List<TabModel> tabs = value.tabs;
    if (tab != null) {
      final TabModel changed = tab(value.tabs[index]);
      if (changed != value.tabs[index]) {
        tabs = <TabModel>[...value.tabs]..[index] = changed;
      }
    }
    Map<String, TabRuntime> states = value.runtime;
    if (runtime != null) {
      final TabRuntime before = value.runtimeOf(tabId);
      final TabRuntime after = runtime(before);
      if (after != before) {
        states = <String, TabRuntime>{...value.runtime, tabId: after};
      }
    }
    if (identical(tabs, value.tabs) && identical(states, value.runtime)) {
      return;
    }
    value = value.copyWith(tabs: tabs, runtime: states);
  }
}
