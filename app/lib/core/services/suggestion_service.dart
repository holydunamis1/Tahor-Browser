import '../models/bookmark.dart';
import '../models/history_entry.dart';
import '../models/tab_model.dart';

enum SuggestionKind { bookmark, tab, history }

/// One page offered under the address bar.
class Suggestion {
  const Suggestion({
    required this.url,
    required this.title,
    required this.host,
    required this.kind,
    this.tabId,
  });

  final String url;
  final String title;
  final String host;
  final SuggestionKind kind;

  /// Set for an open tab, which is switched to rather than loaded again.
  final String? tabId;
}

/// Matches what is typed against what is already on the device. Nothing typed
/// leaves it.
class SuggestionService {
  const SuggestionService();

  static const int limit = 6;

  static String _bare(String host) =>
      host.startsWith('www.') ? host.substring(4) : host;

  /// The typed text as the start of a host or address.
  static String _needle(String typed) {
    String q = typed.trim().toLowerCase();
    for (final String scheme in <String>['https://', 'http://']) {
      if (q.startsWith(scheme)) {
        q = q.substring(scheme.length);
      }
    }
    return q;
  }

  /// [history] is newest first, and empty when history is off. Private tabs
  /// among [tabs] are never offered.
  List<Suggestion> suggest(
    String typed, {
    required List<Bookmark> bookmarks,
    required List<HistoryEntry> history,
    required List<TabModel> tabs,
    String? currentTabId,
  }) {
    final String q = _needle(typed);
    if (q.isEmpty) {
      return const <Suggestion>[];
    }
    // Sources in order of preference; an address is offered once.
    final Map<String, Suggestion> found = <String, Suggestion>{};
    void offer(String url, String title, SuggestionKind kind, [String? tab]) {
      final Uri? uri = Uri.tryParse(url);
      if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
        return;
      }
      found.putIfAbsent(
        url,
        () => Suggestion(
          url: url,
          title: title,
          host: uri.host,
          kind: kind,
          tabId: tab,
        ),
      );
    }

    for (final Bookmark b in bookmarks) {
      offer(b.url, b.title, SuggestionKind.bookmark);
    }
    for (final TabModel t in tabs) {
      if (!t.isIncognito && t.id != currentTabId) {
        offer(t.url, t.title ?? '', SuggestionKind.tab, t.id);
      }
    }
    for (final HistoryEntry h in history) {
      offer(h.url, h.title, SuggestionKind.history);
    }

    // A host that starts with the text, then a title, then anywhere in the
    // address; within each, the order above.
    int? rank(Suggestion s) {
      if (s.host.startsWith(q) || _bare(s.host).startsWith(q)) {
        return 0;
      }
      if (s.title.toLowerCase().contains(q)) {
        return 1;
      }
      return s.url.toLowerCase().contains(q) ? 2 : null;
    }

    final List<List<Suggestion>> ranked = <List<Suggestion>>[
      <Suggestion>[],
      <Suggestion>[],
      <Suggestion>[],
    ];
    for (final Suggestion s in found.values) {
      final int? r = rank(s);
      if (r != null) {
        ranked[r].add(s);
      }
    }
    return ranked.expand((List<Suggestion> l) => l).take(limit).toList();
  }

  /// [typed] completed to a known host, keeping what was typed as it is; null
  /// when no host starts with it.
  String? complete(String typed, Iterable<String> urls) {
    final String q = typed.toLowerCase();
    if (q.isEmpty || q.contains(' ') || q.contains('/')) {
      return null;
    }
    for (final String url in urls) {
      final String host = Uri.tryParse(url)?.host ?? '';
      for (final String candidate in <String>[host, _bare(host)]) {
        if (candidate.length > q.length && candidate.startsWith(q)) {
          return typed + candidate.substring(q.length);
        }
      }
    }
    return null;
  }
}
