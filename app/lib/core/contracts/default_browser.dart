/// What happened when the person asked to make this the default browser.
enum DefaultBrowserOutcome {
  /// A system screen was opened, where the person chooses.
  askedSystem,

  /// This app already is the default browser; nothing was opened.
  alreadyDefault,

  /// The system screen could not be opened.
  failed,
}

/// Making this app the device's default browser.
abstract interface class DefaultBrowser {
  /// False where the platform does not offer the choice to this app yet.
  bool get isSupported;

  /// Opens the system's choice of default browser.
  Future<DefaultBrowserOutcome> requestDefault();
}
