import 'dart:async';

import '../blocklist/cosmetic_filter.dart';
import '../contracts/browser_engine.dart';
import '../providers/adblock_provider.dart';
import '../providers/site_settings_provider.dart';
import '../providers/tabs_provider.dart';

/// Which compiler's output the web views take.
enum RuleTarget { android, ios }

/// Keeps the web views' blocking rules and element hiding in step with the
/// ad-blocking settings: the global switch, the sites it is off on, and the
/// list in use.
///
/// Compiling happens off the UI isolate (the provider's runner). When the
/// person turns blocking off or on, or exempts a site, the showing page is
/// reloaded so the change is visible at once; a new list never reloads
/// anything.
class AdblockEngineBinding {
  AdblockEngineBinding({
    required this.engine,
    required this.adblock,
    required this.tabs,
    required this.target,
  }) {
    engine.setPageScripts(_pageScript);
    adblock.addListener(_changed);
    _changed();
  }

  final BrowserEngine engine;
  final AdblockProvider adblock;
  final TabsProvider tabs;
  final RuleTarget target;

  bool _disposed = false;
  int _generation = 0;
  String? _appliedKey;
  String? _behaviour;

  /// The script that hides elements on [url]; null where nothing applies.
  String? _pageScript(Uri url) {
    if (!(url.scheme == 'http' || url.scheme == 'https') || url.host.isEmpty) {
      return null;
    }
    final String? host = SiteSettingsProvider.hostOf(url.toString());
    if (host == null) {
      return null;
    }
    return CosmeticFilter.styleScript(adblock.selectorsFor(host));
  }

  void _changed() => unawaited(_apply());

  Future<void> _apply() async {
    final int generation = ++_generation;
    final bool on = adblock.enabled;
    final String key = on ? adblock.cacheKey : 'off';
    if (key == _appliedKey) {
      return;
    }
    try {
      ContentRules rules = ContentRules.none;
      if (on && engine.appliesContentRules && adblock.rules.isNotEmpty) {
        rules = target == RuleTarget.android
            ? ContentRules((await adblock.androidSet()).entries)
            : ContentRules((await adblock.iosSingle()).entries);
      }
      if (_disposed || generation != _generation) {
        return;
      }
      await engine.setContentRules(rules);
      _appliedKey = key;
      // Only what the person chose reloads the page: the switch and the sites.
      final String behaviour = '$on ${adblock.exceptionHosts.join(',')}';
      final bool chosen = _behaviour != null && _behaviour != behaviour;
      _behaviour = behaviour;
      if (chosen) {
        final String id = tabs.activeTab.id;
        if (tabs.value.live.contains(id) && tabs.activeTab.url.isNotEmpty) {
          unawaited(engine.reload(id));
        }
      }
    } on Object {
      // Rules that cannot be applied leave the browser working, unblocked.
    }
  }

  void dispose() {
    _disposed = true;
    adblock.removeListener(_changed);
    engine.setPageScripts(null);
  }
}
