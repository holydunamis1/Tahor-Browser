/// Decides whether a page may show another JavaScript dialog.
///
/// A page gets [freeDialogs] dialogs with no question asked. From the next one
/// the dialog offers "prevent this page from showing more dialogs"; once the
/// person has ticked that, further dialogs are answered with their default and
/// never shown. The count starts again when the tab opens a new page.
///
/// A key is whatever identifies the page in the caller's terms (a tab id).
class JsDialogGate {
  JsDialogGate({this.freeDialogs = 2});

  final int freeDialogs;
  final Map<String, int> _shown = <String, int>{};
  final Set<String> _suppressed = <String>{};

  /// True when dialogs from [key] are no longer shown.
  bool isSuppressed(String key) => _suppressed.contains(key);

  /// True when the next dialog should carry the "prevent more" switch.
  bool offersPrevent(String key) => (_shown[key] ?? 0) >= freeDialogs;

  /// Counts a dialog that was shown.
  void recordShown(String key) => _shown[key] = (_shown[key] ?? 0) + 1;

  /// Stops all further dialogs from [key].
  void suppress(String key) => _suppressed.add(key);

  /// Starts again for [key], when its tab opens a new page.
  void reset(String key) {
    _shown.remove(key);
    _suppressed.remove(key);
  }
}
