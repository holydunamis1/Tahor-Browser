import 'dart:async';

import 'package:flutter/foundation.dart';

import '../contracts/incoming_links.dart';
import '../providers/tabs_provider.dart';

/// Opens the links other apps send to this one. Only `http` and `https`
/// links are opened; anything else is ignored.
class IncomingLinkService {
  IncomingLinkService({
    required IncomingLinks links,
    required TabsProvider tabs,
    DateTime Function()? now,
  }) : _links = links,
       _tabs = tabs,
       _now = now ?? DateTime.now;

  final IncomingLinks _links;
  final TabsProvider _tabs;
  final DateTime Function() _now;

  /// How long a repeat of the same link is taken for the system delivering
  /// it twice (a launch intent can arrive both at start and as a new intent).
  static const Duration duplicateWindow = Duration(seconds: 2);

  /// Longest address opened. Longer ones are not links a person followed.
  static const int maxLength = 8192;

  /// Counts the links opened, so the screens can step aside for the page.
  final ValueNotifier<int> opened = ValueNotifier<int>(0);

  StreamSubscription<Uri>? _subscription;
  String? _lastLink;
  DateTime? _lastAt;

  /// Starts listening and opens the link the app was started with. Call it
  /// once the previous session has been restored, so that the link's tab is
  /// added to the restored tabs rather than replaced by them.
  Future<void> start() async {
    _subscription ??= _links.links.listen(_open);
    Uri? first;
    try {
      first = await _links.initialLink();
    } on Exception {
      first = null;
    }
    if (first != null) {
      _open(first);
    }
  }

  void _open(Uri link) {
    if (!(link.isScheme('http') || link.isScheme('https')) ||
        link.host.isEmpty ||
        link.toString().length > maxLength) {
      return;
    }
    final String text = link.toString();
    final DateTime now = _now();
    final DateTime? lastAt = _lastAt;
    if (text == _lastLink &&
        lastAt != null &&
        now.difference(lastAt) < duplicateWindow) {
      return;
    }
    _lastLink = text;
    _lastAt = now;
    final TabsState state = _tabs.value;
    // A start page that nothing has been done with takes the link itself
    // rather than being left behind as an empty tab.
    final bool reuseBlank =
        state.tabs.length == 1 &&
        state.activeTab.isBlank &&
        !state.activeTab.isIncognito;
    if (reuseBlank) {
      _tabs.navigate(text);
    } else if (_tabs.openTab(url: link) == null) {
      return;
    }
    opened.value++;
  }

  void dispose() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    opened.dispose();
  }
}
