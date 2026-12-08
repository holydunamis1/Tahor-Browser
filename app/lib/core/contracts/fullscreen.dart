/// Immersive mode for full-screen page video. The web view puts the video
/// on screen itself; this keeps the app's own system bars and orientation in
/// step, and gives them back.
abstract interface class FullscreenController {
  /// Hides the system bars.
  Future<void> enter();

  /// Shows the system bars again and releases any orientation lock.
  Future<void> exit();

  /// True between [enter] and [exit].
  bool get isFullscreen;
}
