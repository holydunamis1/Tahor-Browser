import 'dart:typed_data';

import '../contracts/http_client.dart';

/// Why a PDF could not be fetched (other than the network failing, which
/// raises a `NetworkError`).
enum PdfFetchFailure {
  /// Larger than [PdfFetchService.maxBytes].
  tooLarge,

  /// The server answered with an error status.
  http,

  /// It answered, but what came back is not a PDF.
  notPdf,
}

class PdfFetchException implements Exception {
  const PdfFetchException(this.failure, {this.status});

  final PdfFetchFailure failure;

  /// The status, for [PdfFetchFailure.http].
  final int? status;

  @override
  String toString() => 'PdfFetchException($failure, status: $status)';
}

/// Fetches a PDF into memory with progress. Nothing is written to disk (see
/// D-127): a cached copy would go stale, and a private browser should not
/// leave a person's documents behind.
class PdfFetchService {
  PdfFetchService(this._http);

  /// The most a PDF may be. A larger one is refused instead of filling the
  /// phone's memory; it can be opened in the system browser.
  static const int maxBytes = 64 * 1024 * 1024;

  final ProgressHttpClient _http;

  Future<Uint8List> fetch(
    Uri url, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final HttpResult result;
    try {
      result = await _http.getWithProgress(
        url,
        maxBytes: maxBytes,
        onProgress: onProgress,
        timeout: const Duration(seconds: 30),
      );
    } on DownloadTooLarge {
      throw const PdfFetchException(PdfFetchFailure.tooLarge);
    }
    if (!result.isOk) {
      throw PdfFetchException(PdfFetchFailure.http, status: result.status);
    }
    if (!looksLikePdf(result.bytes)) {
      throw const PdfFetchException(PdfFetchFailure.notPdf);
    }
    return result.bytes;
  }

  /// True when `%PDF-` starts the file or appears in its first kilobyte, which
  /// is where the PDF specification allows the header to be.
  static bool looksLikePdf(Uint8List bytes) {
    const List<int> magic = <int>[0x25, 0x50, 0x44, 0x46, 0x2d];
    final int end = bytes.length < 1024 ? bytes.length : 1024;
    for (int i = 0; i + magic.length <= end; i++) {
      bool match = true;
      for (int j = 0; j < magic.length; j++) {
        if (bytes[i + j] != magic[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        return true;
      }
    }
    return false;
  }
}
