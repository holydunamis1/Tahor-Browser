/// Opens things outside the app.
abstract interface class ExternalLauncher {
  /// Opens [uri] in the system browser. False when nothing could open it.
  Future<bool> openInSystemBrowser(Uri uri);

  /// Opens [uri] in the app that handles it (phone, mail, a store, another
  /// app). False when no app can.
  Future<bool> openExternalApp(Uri uri);

  /// Opens the file at [path] in an app that can show it, given its
  /// [mimeType] when that is known. False when nothing could.
  Future<bool> openFile(String path, {String? mimeType});
}
