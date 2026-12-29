import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/contracts/browser_engine.dart';
import '../../core/scripts/viewport_script.dart';
import '../../core/utils/user_agent_utils.dart';
import '../common/inappwebview_engine_base.dart';

/// The Android web view: mixed content is handled the way Chrome does, and
/// Safe Browsing (Android 8 and later) follows the shared switch.
class AndroidBrowserEngine extends InAppWebViewEngineBase {
  AndroidBrowserEngine({required super.launcher, super.safeBrowsingEnabled});

  static const MethodChannel _privateData = MethodChannel(
    'tahorbrowser/private_data',
  );

  @override
  Future<void> clearIncognitoData(Set<String> hosts) async {
    for (final String host in hosts) {
      await _privateData.invokeMethod<bool>('clear', host);
    }
  }

  @override
  void configureSettings(InAppWebViewSettings settings, TabViewConfig config) {
    settings.mixedContentMode =
        MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE;
    settings.domStorageEnabled = true;
    if (config.isIncognito) {
      // Nothing to erase later: no cache, and no other site's cookies.
      settings.cacheEnabled = false;
      settings.thirdPartyCookiesEnabled = false;
    }
  }

  /// The desktop version is the desktop user agent plus a 980 px layout: the
  /// web view has no switch for the second, so a script sets it.
  @override
  Future<void> configureDesktop(
    InAppWebViewSettings settings,
    bool desktop,
  ) async {
    final String own = await defaultUserAgent();
    settings.userAgent = desktop ? desktopUserAgent(own) : own;
  }

  @override
  String? get desktopScript => desktopViewportScript;
}
