import 'package:permission_handler/permission_handler.dart';

import '../../core/contracts/default_browser.dart';

/// On iPhone the choice is made in the app's own page in system Settings,
/// where "Default Browser App" appears once Apple has granted the app the
/// web-browser entitlement. Until then the choice is not offered
/// ([isSupported] is false), so the app never sends anyone to a page that
/// has nothing to choose.
class IosDefaultBrowser implements DefaultBrowser {
  const IosDefaultBrowser({required this.entitlementGranted});

  /// Whether `com.apple.developer.web-browser` is in the signed app.
  final bool entitlementGranted;

  @override
  bool get isSupported => entitlementGranted;

  @override
  Future<DefaultBrowserOutcome> requestDefault() async {
    if (!entitlementGranted) {
      return DefaultBrowserOutcome.failed;
    }
    return await openAppSettings()
        ? DefaultBrowserOutcome.askedSystem
        : DefaultBrowserOutcome.failed;
  }
}
