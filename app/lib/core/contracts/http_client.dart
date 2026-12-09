import 'dart:typed_data';

/// What a GET returned.
class HttpResult {
  const HttpResult(this.status, this.bytes);

  final int status;
  final Uint8List bytes;

  bool get isOk => status >= 200 && status < 300;
}

/// Fetches a URL. Implementations time out, retry a small fixed number of
/// times, and raise an `AppError` when the network fails; a server that answers
/// with an error status is a result, not an exception.
abstract interface class HttpClient {
  Future<HttpResult> get(
    Uri url, {
    Map<String, String> headers = const <String, String>{},
    Duration timeout = const Duration(seconds: 20),
  });
}

/// A download that went over its size limit. Nothing is kept.
class DownloadTooLarge implements Exception {
  const DownloadTooLarge(this.limitBytes);

  final int limitBytes;

  @override
  String toString() => 'DownloadTooLarge(limit $limitBytes bytes)';
}

/// A client that can also report progress and stop a body that is too large.
abstract interface class ProgressHttpClient implements HttpClient {
  /// Like [get], reading the body as it arrives. [onProgress] gets the bytes
  /// received so far and the total when the server says it. Throws
  /// [DownloadTooLarge] as soon as the body is known to pass [maxBytes], from
  /// the length header or from what has arrived. There is no retry, since a
  /// retry would restart the progress; [timeout] applies to the connection
  /// and to each wait for more data.
  Future<HttpResult> getWithProgress(
    Uri url, {
    Map<String, String> headers = const <String, String>{},
    Duration timeout = const Duration(seconds: 20),
    int? maxBytes,
    void Function(int received, int? total)? onProgress,
  });
}
