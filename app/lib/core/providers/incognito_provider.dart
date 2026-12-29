import 'dart:async';

import '../models/tab_model.dart';
import '../services/incognito_cleanup_service.dart';
import 'tabs_provider.dart';

/// Watches the private tabs: every site they show is noted, and when the last
/// one closes, what they left is erased.
class IncognitoProvider {
  IncognitoProvider(
    this._tabs,
    this._cleanup, {
    this.settle = const Duration(seconds: 1),
  }) {
    _tabs.addListener(_changed);
    _changed();
  }

  final TabsProvider _tabs;
  final IncognitoCleanupService _cleanup;

  /// Time for a closed tab's web view to finish writing before the erasing.
  final Duration settle;
  Timer? _timer;
  bool _open = false;

  bool get hasPrivateTabs => _open;

  void _changed() {
    bool open = false;
    for (final TabModel tab in _tabs.value.tabs) {
      if (!tab.isIncognito) {
        continue;
      }
      open = true;
      final Uri? uri = Uri.tryParse(tab.url);
      if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
        unawaited(_cleanup.note(uri.host));
      }
    }
    if (open) {
      _timer?.cancel();
    } else if (_open) {
      _timer = Timer(settle, () => unawaited(_cleanup.clean()));
    }
    _open = open;
  }

  void dispose() {
    _timer?.cancel();
    _tabs.removeListener(_changed);
  }
}
