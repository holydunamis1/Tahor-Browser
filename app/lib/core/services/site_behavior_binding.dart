import 'dart:async';

import '../contracts/browser_engine.dart';
import '../providers/site_settings_provider.dart';
import '../providers/tabs_provider.dart';
import '../utils/user_agent_utils.dart';

/// Tells the engine how each site is to be treated, from the per-site
/// settings, and keeps the open tabs in step when those change: JavaScript on
/// or off, and the mobile or desktop version.
///
/// The choice is remembered per site, so a site opened later in any tab comes
/// up the way it was last set. A change made to the showing site reloads its
/// page; the engine does that only when the answer for that page changed.
class SiteBehaviorBinding {
  SiteBehaviorBinding({
    required this.engine,
    required this.siteSettings,
    required this.tabs,
  }) {
    engine.setSiteBehaviorResolver(behaviorFor);
    siteSettings.addListener(_changed);
  }

  final BrowserEngine engine;
  final SiteSettingsProvider siteSettings;
  final TabsProvider tabs;

  /// How the site at [url] is to be treated.
  SiteBehavior behaviorFor(Uri url) {
    if (url.scheme != 'http' && url.scheme != 'https') {
      return const SiteBehavior();
    }
    final String? host = SiteSettingsProvider.hostOf(url.toString());
    if (host == null) {
      return const SiteBehavior();
    }
    final site = siteSettings.forHost(host);
    return SiteBehavior(
      javaScript: site.jsEnabled,
      // Sign-in pages keep the web view's own user agent (see
      // keepsOwnUserAgent), so they are never shown as desktop.
      desktop: (site.desktopMode ?? false) && !keepsOwnUserAgent(host),
    );
  }

  void _changed() {
    for (final String id in tabs.value.live) {
      unawaited(engine.refreshSiteBehavior(id));
    }
  }

  void dispose() {
    siteSettings.removeListener(_changed);
    engine.setSiteBehaviorResolver(null);
  }
}
