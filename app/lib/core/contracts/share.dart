/// The system share sheet.
abstract interface class Share {
  Future<void> shareUrl(Uri url, {String? title});

  /// Shares the file at [path].
  Future<void> shareFile(String path, {String? mimeType});
}
