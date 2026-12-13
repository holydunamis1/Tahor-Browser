import 'package:flutter/services.dart';

import '../../core/contracts/default_browser.dart';

/// Asks Android to make this app the default browser: the system's role
/// request on Android 10 and later, the default apps settings before that.
/// The native side is `DefaultBrowserChannel.kt`.
class AndroidDefaultBrowser implements DefaultBrowser {
  AndroidDefaultBrowser([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('tahorbrowser/default_browser');

  final MethodChannel _channel;

  @override
  bool get isSupported => true;

  @override
  Future<DefaultBrowserOutcome> requestDefault() async {
    try {
      final String? result = await _channel.invokeMethod<String>('request');
      return switch (result) {
        'asked' => DefaultBrowserOutcome.askedSystem,
        'already' => DefaultBrowserOutcome.alreadyDefault,
        _ => DefaultBrowserOutcome.failed,
      };
    } on PlatformException {
      return DefaultBrowserOutcome.failed;
    } on MissingPluginException {
      return DefaultBrowserOutcome.failed;
    }
  }
}
