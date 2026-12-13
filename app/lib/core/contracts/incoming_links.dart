/// Web links that other apps open in this one.
abstract interface class IncomingLinks {
  /// The link the app was started with, or null when it was started some
  /// other way. Answers once: a second call returns null.
  Future<Uri?> initialLink();

  /// Links opened while the app is running.
  Stream<Uri> get links;
}
