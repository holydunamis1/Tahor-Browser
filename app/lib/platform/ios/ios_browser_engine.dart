import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/contracts/browser_engine.dart';
import '../common/inappwebview_engine_base.dart';

/// The iOS web view: edge-swipe history, picture in picture, AirPlay for
/// web video, and the fraudulent-website warning (shared switch).
class IosBrowserEngine extends InAppWebViewEngineBase {
  IosBrowserEngine({required super.launcher, super.safeBrowsingEnabled});

  /// Network rules stay off on iPhone until a WebKit compile test has passed
  /// (D-109). Element hiding still works through the page script.
  static const bool contentRulesProven = false;

  @override
  bool get applyContentRules => contentRulesProven;

  @override
  Future<void> clearIncognitoData(Set<String> hosts) async {}

  @override
  void configureSettings(InAppWebViewSettings settings, TabViewConfig config) {
    settings.allowsBackForwardNavigationGestures = true;
    settings.allowsPictureInPictureMediaPlayback = true;
    settings.allowsAirPlayForMediaPlayback = true;
    // The app shows its own menu for a held link or image.
    settings.disableLongPressContextMenuOnLinks = true;
    settings.allowsLinkPreview = false;
    // A store of its own that is never written to disk.
    settings.incognito = config.isIncognito;
  }

  /// WebKit's desktop content mode sets the user agent and the layout
  /// together, for each navigation.
  @override
  Future<void> configureDesktop(
    InAppWebViewSettings settings,
    bool desktop,
  ) async {
    settings.preferredContentMode = desktop
        ? UserPreferredContentMode.DESKTOP
        : UserPreferredContentMode.MOBILE;
  }
}
