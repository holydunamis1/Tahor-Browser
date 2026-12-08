import 'package:flutter/services.dart';

import '../../core/contracts/fullscreen.dart';

/// [FullscreenController] over `SystemChrome`.
///
/// On Android the web view plugin already puts the video on screen and
/// restores the system bars it changed when the video ends; this follows
/// with the app's own bars and orientation, so a lock a page asked for
/// cannot outlive the video.
class SystemChromeFullscreen implements FullscreenController {
  bool _fullscreen = false;

  @override
  bool get isFullscreen => _fullscreen;

  @override
  Future<void> enter() async {
    _fullscreen = true;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  Future<void> exit() async {
    _fullscreen = false;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // An empty list gives the orientation back to the system.
    await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]);
  }
}
